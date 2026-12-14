import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../http/http_client_internals_mixin.dart';
import '../local_folder/local_folder_boot.dart';
import '../local_folder/local_folder_controller.dart';
import '../startup/startup_budget.dart';
import '../utils/log_redaction.dart';
import 'note_topics.dart' show isShortPost;

typedef LibraryNote = Map<String, dynamic>;

enum LibraryError { load, store, sync }

/// One library per app and identity. Only bookmarks on a cloud note sync.
/// A device never sends reading history or a local folder id to a server.
class KnowledgeLibrary extends ChangeNotifier {
  KnowledgeLibrary._(this._key, this._client, this._token, this._offline)
      : _base = _client?.baseUrl {
    ready = _restore();
    unawaited(refresh());
  }

  static final _sessions = Expando<KnowledgeLibrary>();

  factory KnowledgeLibrary.forSession({
    required String app,
    LibraryNote? profile,
    String? token,
    LocalFolderController? folder,
    Object? client,
    String? apiBaseUrl,
    bool offline = false,
  }) {
    final local = folder?.storageMode == StorageMode.folder ||
        profile?['is_local_folder'] == true;
    final http = client is HttpClientInternalsMixin ? client : null;
    final account = profile?['id'] ?? profile?['username'];
    final signedIn = !local && account != null && (token ?? '').isNotEmpty;
    final base =
        (http?.baseUrl.isNotEmpty == true ? http!.baseUrl : apiBaseUrl) ?? '';
    final origin = Uri.tryParse(
      base,
    )?.replace(userInfo: '', query: '', fragment: '');
    final scope = local
        ? 'folder.${folder?.record?.folderId ?? 'unavailable'}'
        : '$origin.${signedIn ? 'user.$account' : 'guest'}';
    final prefix = 'notechondria.$app.library.v1';
    final key = '$prefix.$scope';
    final host = client ?? folder;
    final existing = host == null ? null : _sessions[host];
    if (existing != null && existing._key == key) {
      final resume = existing._offline && !offline;
      existing._offline = offline;
      if (signedIn) existing._token = token;
      if (resume) unawaited(existing.refresh());
      return existing;
    }
    // Only the previous guest on this app and origin can be a source of
    // promoted drafts. Do not retain prior signed-in sessions or tokens.
    existing?._token = null;
    existing?._guest = null;
    final library = KnowledgeLibrary._(
      key,
      signedIn ? http : null,
      signedIn ? token : null,
      offline,
    );
    if ((signedIn || local) && existing?._key == '$prefix.$origin.guest') {
      library._guest = existing;
    }
    if (host != null) _sessions[host] = library;
    return library;
  }

  final String _key;
  KnowledgeLibrary? _guest;
  String? _unreadable;
  final HttpClientInternalsMixin? _client;
  final String? _base;
  String? _token;
  bool _offline;
  bool _syncing = false;
  bool _paused = false;
  late final Future<void> ready;
  SharedPreferences? _prefs;
  LibraryError? error;

  // Keep the most recent view first. Pending changes survive offline restarts.
  final _views = <LibraryNote>[];
  final _saved = <LibraryNote>[];
  final _pending = <int, bool>{};

  bool get paused => _paused;
  bool get hasPending => _pending.isNotEmpty;
  bool get deviceOnly => _client == null;
  List<LibraryNote> get history => List.unmodifiable(_views);
  List<LibraryNote> get bookmarks => List.unmodifiable(_saved);

  static bool isDraft(LibraryNote note) =>
      note['is_local_draft'] == true || ((note['id'] as num?) ?? 0) < 0;

  static String keyOf(LibraryNote note) {
    final draft = note['client_draft_id']?.toString() ?? '';
    if (isDraft(note) && draft.isNotEmpty) return 'draft:$draft';
    final uuid = note['uuid']?.toString() ?? '';
    return uuid.isNotEmpty ? uuid : 'id:${note['id']}';
  }

  bool isBookmarked(LibraryNote note) => _index(_saved, note) >= 0;

  int _index(List<LibraryNote> rows, LibraryNote note) =>
      rows.indexWhere((row) => keyOf(row) == keyOf(note));

  /// Keep just enough to reopen a result outside the currently loaded page.
  /// Never copy full Markdown, arbitrary metadata, signed URLs or credentials.
  static LibraryNote _summary(LibraryNote note) {
    final author = note['author'];
    final course = note['course'];
    final preview = redactLogText((note['excerpt'] ??
            note['description'] ??
            note['content'] ??
            note['markdown'] ??
            '')
        .toString());
    return {
      for (final key in const [
        'id',
        'uuid',
        'title',
        'name',
        'course_id',
        'module',
        'note_type',
        'last_edit',
        'date_created',
        'is_public',
        'is_local_draft',
        'client_draft_id',
        'source_note_uuid',
      ])
        if (note[key] != null) key: note[key],
      if (note['tags'] is String) 'tags': note['tags'],
      if (note['tags'] is List)
        'tags': (note['tags'] as List).whereType<String>().toList(),
      if (isShortPost(note))
        'format': 'post'
      else if (note['format'] != null)
        'format': note['format'],
      if (author is Map)
        'author': {
          for (final key in const ['id', 'display_name', 'username'])
            if (author[key] != null) key: author[key],
        },
      if (course is Map)
        'course': {'id': course['id'], 'title': course['title']},
      if (preview.isNotEmpty)
        'excerpt': preview.length <= 220 ? preview : preview.substring(0, 220),
    };
  }

  Future<void> _restore() async {
    String? raw;
    try {
      final prefs = await SharedPreferences.getInstance();
      raw = prefs.getString(_key);
      _prefs = prefs;
      if (raw == null) return;
      final data = jsonDecode(raw) as Map;
      _paused = data['paused'] == true;
      _views.addAll((data['history'] as List).cast<LibraryNote>().take(100));
      _saved.addAll((data['bookmarks'] as List).cast<LibraryNote>());
      for (final entry in (data['pending'] as Map).entries) {
        _pending[int.parse(entry.key)] = entry.value as bool;
      }
    } catch (_) {
      // Never replay a partially decoded queue or silently resume tracking.
      _saved.clear();
      _views.clear();
      _pending.clear();
      _paused = true;
      _unreadable = raw;
      error = LibraryError.load;
    } finally {
      notifyListeners();
    }
  }

  Future<bool> _save({bool fromSync = false}) async {
    notifyListeners();
    final prefs = _prefs;
    final raw = _unreadable;
    if (prefs == null || (fromSync && raw != null)) return false;
    try {
      // An automatic refresh must leave the original bytes untouched. On
      // the first explicit change, keep a recovery copy before replacing it.
      if (raw != null) {
        final backup = '$_key.unreadable';
        final previous = prefs.getString(backup);
        if (previous != raw &&
            (previous != null || !await prefs.setString(backup, raw))) {
          throw StateError('recovery copy unavailable');
        }
        _unreadable = null;
      }
      final ok = await prefs.setString(
        _key,
        jsonEncode({
          'paused': _paused,
          'history': _views,
          'bookmarks': _saved.map(_summary).toList(),
          'pending': {for (final e in _pending.entries) '${e.key}': e.value},
        }),
      );
      if (!ok) throw StateError('storage unavailable');
      if (error == LibraryError.store || error == LibraryError.load) {
        error = null;
        notifyListeners();
      }
      return true;
    } catch (_) {
      error = LibraryError.store;
      notifyListeners();
      return false;
    }
  }

  Future<void> recordView(LibraryNote note) async {
    await ready;
    if (_paused || note['id'] == null) return;
    _views.removeWhere((row) => keyOf(row) == keyOf(note));
    _views.insert(0, {
      ..._summary(note),
      'viewed_at': DateTime.now().toUtc().toIso8601String(),
    });
    if (_views.length > 100) _views.removeLast();
    await _save();
  }

  Future<void> pauseHistory(bool value) async {
    await ready;
    _paused = value;
    await _save();
  }

  Future<void> clearHistory([LibraryNote? note]) async {
    await ready;
    _views.removeWhere((row) => note == null || keyOf(row) == keyOf(note));
    await _save();
  }

  void _queue(LibraryNote note, bool saved) {
    final id = note['id'];
    if (_client != null && id is int && id > 0 && !isDraft(note)) {
      _pending[id] = saved;
    }
  }

  Future<void> toggleBookmark(LibraryNote note) async {
    await ready;
    final index = _index(_saved, note);
    if (index < 0) {
      _saved.insert(0, _summary(note));
    } else {
      _saved.removeAt(index);
    }
    _queue(note, index < 0);
    await _save();
    if (hasPending) unawaited(refresh());
  }

  Future<void> forget(LibraryNote note) async {
    await ready;
    if (isBookmarked(note)) await toggleBookmark(note);
    await clearHistory(note);
  }

  /// A draft can acquire a server id. Carry over both lists without
  /// counting the save itself as a view.
  Future<void> replaceNote(LibraryNote oldNote, LibraryNote newNote) async {
    await ready;
    final id = newNote['id'];
    final guest = isDraft(oldNote) &&
            keyOf(oldNote).startsWith('draft:') &&
            !isDraft(newNote) &&
            id is int &&
            id > 0
        ? _guest
        : null;
    if (guest != null) {
      await guest.ready;
      if (!identical(guest, _guest)) return;
    }
    final saved = _index(_saved, oldNote);
    final viewed = _index(_views, oldNote);
    final carryBookmark = guest?.isBookmarked(oldNote) ?? false;
    final carryView = guest == null ? -1 : guest._index(guest._views, oldNote);
    if (saved < 0 && viewed < 0 && !carryBookmark && carryView < 0) return;
    final next = _summary(newNote);
    if (saved >= 0) {
      _saved[saved] = next;
      if (keyOf(oldNote) != keyOf(newNote)) {
        _queue(oldNote, false);
        _queue(newNote, true);
      }
    } else if (carryBookmark && !isBookmarked(newNote)) {
      _saved.insert(0, next);
      _queue(newNote, true);
    }
    if (viewed >= 0) {
      _views[viewed] = {...next, 'viewed_at': _views[viewed]['viewed_at']};
    } else if (carryView >= 0 && _index(_views, newNote) < 0) {
      _views.add({...next, 'viewed_at': guest!._views[carryView]['viewed_at']});
      _views.sort((a, b) => '${b['viewed_at']}'.compareTo('${a['viewed_at']}'));
      if (_views.length > 100) _views.removeLast();
    }
    if (await _save() && (carryBookmark || carryView >= 0)) {
      await guest!.forget(oldNote);
    }
    if (hasPending) unawaited(refresh());
  }

  Future<void> refresh() => runOutsideStartupBudget(() async {
        await ready;
        final client = _client;
        if (_syncing || client == null) return;
        _syncing = true;
        try {
          do {
            final token = _token;
            if (_offline || token == null || client.baseUrl != _base) return;
            final sent = Map.fromEntries(_pending.entries.take(500));
            final response = await client
                .requestJson(
                  sent.isEmpty ? 'GET' : 'PATCH',
                  '/bookmarks/',
                  token,
                  data: sent.isEmpty
                      ? null
                      : {
                          'add': sent.keys.where((id) => sent[id]!).toList(),
                          'remove':
                              sent.keys.where((id) => !sent[id]!).toList(),
                        },
                )
                .timeout(const Duration(seconds: 15));
            if (_token != token || client.baseUrl != _base) return;
            final rows = (response as List).cast<LibraryNote>().toList();
            // Preserve any newer tap made while the request was in flight.
            sent.forEach((id, add) {
              if (_pending[id] == add) _pending.remove(id);
            });
            _saved.removeWhere(
              (note) => !isDraft(note) && !_pending.containsKey(note['id']),
            );
            _saved.addAll(
                rows.where((note) => !_pending.containsKey(note['id'])));
            if (error == LibraryError.sync) error = null;
            await _save(fromSync: true);
          } while (hasPending);
        } catch (_) {
          error = LibraryError.sync;
          notifyListeners();
        } finally {
          _syncing = false;
        }
      });
}
