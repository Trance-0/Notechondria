import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

typedef _Rows = List<Map<String, dynamic>>;
typedef _PlannerData = ({_Rows events, _Rows feeds});

Object? _read(SharedPreferences prefs, String key) {
  final value = prefs.getString(key);
  if (value == null || value.isEmpty) return null;
  return jsonDecode(value);
}

_Rows _merge(Iterable<Object?> lists) {
  final seen = <Object>{};
  return [
    for (final list in lists.whereType<List>())
      for (final row in list.whereType<Map>())
        if (seen.add(row['id'] ?? jsonEncode(row)))
          Map<String, dynamic>.from(row),
  ];
}

/// Portal saved one migration batch. The library saved a list. Only the
/// last 30 days are recoverable. Never send this browser data to a folder.
_PlannerData _recoverable(
  SharedPreferences prefs,
  String app, [
  String? folderId,
]) {
  final Object? raw;
  try {
    raw = _read(prefs, 'notechondria.$app.pushed_to_folder');
  } on FormatException {
    // A damaged migration log cannot be restored, but must not trap this
    // tab in folder mode. Leave the original value intact.
    return (events: const [], feeds: const []);
  }
  final now = DateTime.now().toUtc();
  final cutoff = now.subtract(const Duration(days: 30));
  final batches = (raw is List ? raw : [raw]).whereType<Map>().where((batch) {
    if (folderId != null && batch['folder_id'] != folderId) return false;
    final time = DateTime.tryParse('${batch['pushed_at']}')?.toUtc();
    return time != null && time.isAfter(cutoff) && !time.isAfter(now);
  });
  return (
    events: _merge(batches.map((b) => b['events'])),
    feeds: _merge(batches.map((b) => b['feeds'])),
  );
}

/// Explicit archive export includes historical records, even if the last
/// browser session has not reloaded since a recovery.
Future<_PlannerData> localArchivePlannerData(
  String app,
  Map<String, dynamic> cache, {
  _Rows feeds = const [],
}) async {
  final prefs = await SharedPreferences.getInstance();
  final recovery = _recoverable(prefs, app);
  final prefix = 'notechondria.$app';
  final saved = _read(prefs, '$prefix.local_cache');
  return (
    events: _merge([
      if (app == 'portal') _read(prefs, '$prefix.local_events'),
      cache['planner_events'],
      if (saved is Map) saved['planner_events'],
      recovery.events,
    ]),
    feeds: _merge([
      feeds,
      cache['local_calendar_feeds'],
      if (saved is Map) saved['local_calendar_feeds'],
      _read(prefs, '$prefix.local_calendar_feeds'),
      recovery.feeds,
    ]),
  );
}

/// Disconnect offers this action when a previous version pushed browser
/// events. Existing records win and repeat restores do not add duplicates.
Future<({int count, Future<void> Function() restore})> recoverFolderPlannerData(
  String app,
  String folderId,
) async {
  final prefs = await SharedPreferences.getInstance();
  final rows = _recoverable(prefs, app, folderId);
  final prefix = 'notechondria.$app';
  Future<void> write(String key, Object value) async {
    if (!await prefs.setString('$prefix.$key', jsonEncode(value))) {
      throw StateError('Shared.LocalFolder/recovery — $key was not saved.');
    }
  }

  Future<void> restore() async {
    if (rows.events.isNotEmpty) {
      if (app == 'portal') {
        await write(
          'local_events',
          _merge([_read(prefs, '$prefix.local_events') as List?, rows.events]),
        );
      } else {
        final cache = _read(prefs, '$prefix.local_cache') as Map? ?? const {};
        await write('local_cache', {
          ...cache,
          'planner_events': _merge([
            cache['planner_events'] as List?,
            rows.events,
          ]),
        });
      }
    }
    if (rows.feeds.isNotEmpty) {
      await write(
        'local_calendar_feeds',
        _merge([
          _read(prefs, '$prefix.local_calendar_feeds') as List?,
          rows.feeds,
        ]),
      );
    }
  }

  return (count: rows.events.length + rows.feeds.length, restore: restore);
}
