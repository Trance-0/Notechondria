import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../local_folder/folder_layout.dart' show decodeJsonObject;
import '../local_folder/handlers/attachments.dart'
    show sanitizeFileName, uniqueFileName;
import '../local_folder/secret_denylist.dart';
import 'local_attachment_store.dart' show LocalAttachmentStore;
import 'local_data_ownership.dart';
import 'log_redaction.dart' show redactLogText;

/// Current `.nchron` package format version. Bumped only for
/// incompatible layout changes; additive changes (extra optional
/// files, new keys inside existing objects) keep this at 1.
const int kLocalArchivePackageVersion = 1;

/// Which frontend app produced or is consuming an archive. Used by
/// the importer to decide which optional files to expect and to
/// label exports.
enum LocalArchiveApp { editor, planner, portal }

extension LocalArchiveAppTag on LocalArchiveApp {
  String get tag {
    switch (this) {
      case LocalArchiveApp.editor:
        return 'editor';
      case LocalArchiveApp.planner:
        return 'planner';
      case LocalArchiveApp.portal:
        return 'portal';
    }
  }

  static LocalArchiveApp? fromTag(String value) {
    switch (value) {
      case 'editor':
        return LocalArchiveApp.editor;
      case 'planner':
        return LocalArchiveApp.planner;
      case 'portal':
        return LocalArchiveApp.portal;
    }
    return null;
  }
}

/// Strongly-typed payload an app hands the shared archive writer.
/// Only the first four buckets are mandatory; the app-specific ones
/// default to sensible empties for apps that don't use them.
class LocalArchiveInput {
  LocalArchiveInput({
    required this.app,
    required this.appVersion,
    required this.profile,
    required this.settings,
    required this.localSettings,
    required this.stats,
    required this.cache,
    required this.courses,
    required this.drafts,
    required this.logs,
    this.plannerEvents = const <Map<String, dynamic>>[],
    this.calendarFeeds = const <Map<String, dynamic>>[],
    this.activityWeek = const <String, dynamic>{},
    this.frontPage = const <String, dynamic>{},
  });

  /// Only the identity fields needed to recognize an archive.
  static Map<String, dynamic> profileFields(
          Map<String, dynamic>? profile, Map<String, dynamic>? settings) =>
      {
        for (final key in [
          'username',
          'email',
          'first_name',
          'last_name',
          'image_url'
        ])
          if (profile?[key] != null) key: profile![key],
        for (final key in ['motto', 'social_link'])
          if (settings?[key] != null) key: settings![key],
      };

  final LocalArchiveApp app;

  /// App's semver from `VERSION`, e.g. `"0.1.38"`. Diagnostic only.
  final String appVersion;

  /// Read-only profile fields. Tokens and API key prefixes must be
  /// stripped by the caller before handing to this constructor.
  final Map<String, dynamic> profile;

  final Map<String, dynamic> settings;
  final Map<String, dynamic> localSettings;
  final Map<String, dynamic> stats;
  final Map<String, dynamic> cache;
  final List<Map<String, dynamic>> courses;
  final List<Map<String, dynamic>> drafts;
  final List<String> logs;
  final List<Map<String, dynamic>> plannerEvents;
  final List<Map<String, dynamic>> calendarFeeds;
  final Map<String, dynamic> activityWeek;
  final Map<String, dynamic> frontPage;
}

/// Everything the caller gets back from reading an archive. A zero
/// `packageVersion` signals a failed parse; check [errorMessage] for
/// the §1.7-shaped cause before using any other field.
class LocalArchiveOutput {
  LocalArchiveOutput({
    required this.packageVersion,
    required this.manifestApp,
    required this.manifestAppVersion,
    required this.exportedAt,
    required this.counts,
    required this.profile,
    required this.settings,
    required this.localSettings,
    required this.stats,
    required this.cache,
    required this.courses,
    required this.drafts,
    required this.logs,
    required this.plannerEvents,
    required this.calendarFeeds,
    required this.activityWeek,
    required this.frontPage,
    this.errorMessage,
  });

  final int packageVersion;
  final LocalArchiveApp? manifestApp;
  final String manifestAppVersion;
  final DateTime? exportedAt;
  final Map<String, int> counts;
  final Map<String, dynamic> profile;
  final Map<String, dynamic> settings;
  final Map<String, dynamic> localSettings;
  final Map<String, dynamic> stats;
  final Map<String, dynamic> cache;
  final List<Map<String, dynamic>> courses;
  final List<Map<String, dynamic>> drafts;
  final List<String> logs;
  final List<Map<String, dynamic>> plannerEvents;
  final List<Map<String, dynamic>> calendarFeeds;
  final Map<String, dynamic> activityWeek;
  final Map<String, dynamic> frontPage;
  final String? errorMessage;

  bool get ok => errorMessage == null;

  /// An archive is content, not authorization to redirect the device's
  /// session. Keep the live endpoint and reconcile the original owner
  /// before changing any local bucket or writing attachment bytes.
  Map<String, dynamic> deviceSettings(
      Map<String, dynamic> current, String? username,
      {Map<String, dynamic>? retained}) {
    // Null means signed out. A live or retained session lacking a profile
    // cannot safely claim any imported data.
    final saved = retained?['profile'];
    final user =
        username ?? (saved is Map ? saved['username'] as String? : null);
    if ((username != null || retained != null) && (user ?? '').trim().isEmpty) {
      throw StateError('Archive not restored: Shared.LocalArchive/owner — '
          'sign in again or sign out before restoring.');
    }
    // The profile identifies older backups made before the owner stamp.
    // A foreign-data stamp takes precedence over the exporting account.
    final owner = [
      localSettings['foreign_local_data_owner'],
      localSettings['local_data_owner'],
      profile['username'],
    ].whereType<String>().where((name) => name.trim().isNotEmpty).firstOrNull;
    final decision =
        resolveLocalDataOwner(recordedOwner: owner, currentUser: user ?? '');
    if (decision.isForeign) {
      throw StateError('Archive not restored: Shared.LocalArchive/owner — '
          'these drafts belong to another account. Sign out before restoring.');
    }
    return {
      for (final entry in localSettings.entries)
        if (entry.key != 'api_base_url') entry.key: entry.value,
      if (current.containsKey('api_base_url'))
        'api_base_url': current['api_base_url'],
      'local_data_owner': decision.owner,
      'foreign_local_data_owner': '',
    };
  }

  static String legacyEndpoint(Map<String, String> legacy,
      {required bool signedIn}) {
    if (signedIn) {
      throw StateError('Server address unchanged: Shared.LocalArchive/config — '
          'sign out before importing a server address.');
    }
    final address = legacy['API_BASE_URL']?.trim() ?? '';
    final uri = Uri.tryParse(address);
    if (uri == null ||
        address.contains(RegExp(r'[\s\\]')) ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException(
          'Invalid server address: Shared.LocalArchive/config — '
          'use a full HTTP or HTTPS address without credentials.');
    }
    return uri.toString();
  }
}

/// Serializes a [LocalArchiveInput] into a `.nchron` ZIP byte
/// payload. Promotes any `queued_attachments` `bytes_base64` fields
/// inside drafts to real files under `attachments/<draft-client-id>/`
/// and rewrites the draft entry to carry a `path` pointer instead.
Uint8List writeLocalArchive(
  LocalArchiveInput input, {
  Map<String, Uint8List> folderFiles = const {},
}) {
  final archive = Archive();

  for (final entry in folderFiles.entries) {
    archive.addFile(
        ArchiveFile('folder/${entry.key}', entry.value.length, entry.value));
  }

  // VERSION + manifest.
  _addFile(archive, 'VERSION', '$kLocalArchivePackageVersion');

  final prepared = _mapAttachments(input.drafts, (entry, path) {
    final bytes = _attachmentBytes(entry, null);
    if (archive.findFile(path) != null) {
      throw const FormatException('Duplicate attachment path.');
    }
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
    entry.remove('bytes_base64');
    entry['path'] = path;
  });

  final manifest = <String, dynamic>{
    'app': input.app.tag,
    'exported_at': DateTime.now().toUtc().toIso8601String(),
    'app_version': input.appVersion,
    'package_version': '$kLocalArchivePackageVersion',
    'counts': <String, int>{
      'drafts': prepared.drafts.length,
      'courses': input.courses.length,
      'logs': input.logs.length,
      'planner_events': input.plannerEvents.length,
      'calendar_feeds': input.calendarFeeds.length,
      'queued_attachments': prepared.media,
    },
    'profile': input.profile,
  };

  _addFile(archive, 'manifest.json', jsonEncode(stripSecrets(manifest)));
  _addFile(archive, 'settings.json', _settingsJson(input.settings));
  _addFile(archive, 'local_settings.json', _settingsJson(input.localSettings));
  _addFile(archive, 'stats.json', jsonEncode(stripSecrets(input.stats)));
  _addFile(
      archive,
      'cache.json',
      jsonEncode(stripSecrets({...input.cache}
        ..remove('calendar_feeds')
        ..remove('local_calendar_feeds'))));
  _addFile(archive, 'courses.json', jsonEncode(stripSecrets(input.courses)));
  _addFile(archive, 'drafts.json', jsonEncode(stripSecrets(prepared.drafts)));
  _addFile(
      archive, 'logs.json', jsonEncode(input.logs.map(redactLogText).toList()));

  // Optional app-specific files. Always emit when the caller has
  // non-empty data so a planner export carries its events regardless
  // of which app imports it later.
  if (input.plannerEvents.isNotEmpty || input.app == LocalArchiveApp.planner) {
    _addFile(archive, 'planner_events.json',
        jsonEncode(stripSecrets(input.plannerEvents)));
  }
  if (input.calendarFeeds.isNotEmpty || input.app == LocalArchiveApp.planner) {
    _addFile(archive, 'calendar_feeds.json',
        jsonEncode(_calendarMetadata(input.calendarFeeds)));
  }
  if (input.activityWeek.isNotEmpty || input.app == LocalArchiveApp.planner) {
    _addFile(archive, 'activity_week.json',
        jsonEncode(stripSecrets(input.activityWeek)));
  }
  if (input.frontPage.isNotEmpty || input.app == LocalArchiveApp.portal) {
    _addFile(
        archive, 'front_page.json', jsonEncode(stripSecrets(input.frontPage)));
  }

  return Uint8List.fromList(ZipEncoder().encode(archive) ?? const []);
}

/// Parses a `.nchron` ZIP payload. Returns a [LocalArchiveOutput]
/// with a non-null `errorMessage` on failure; inspects [ok] before
/// reading the bucket fields.
///
/// The caller is responsible for choosing whether to delete the
/// existing local state before applying the parsed data — this
/// function does not touch `_LocalAppStore`.
LocalArchiveOutput readLocalArchive(
  Uint8List bytes, {
  Map<String, Uint8List>? folderFiles,
}) {
  try {
    return _readArchive(bytes, folderFiles);
  } catch (_) {
    return _errorOutput('Archive rejected: Shared.LocalArchive/read — '
        'invalid or incomplete file. The original library is unchanged.');
  }
}

LocalArchiveOutput _readArchive(
    Uint8List bytes, Map<String, Uint8List>? folderFiles) {
  if (bytes.isEmpty) {
    return _errorOutput(
      'Archive rejected: Shared.LocalArchive/read \u2014 '
      'file is empty.',
    );
  }

  final decoder = ZipDecoder();
  final archive = decoder.decodeBytes(bytes);
  final files = {for (final file in archive.files) file.name: file};
  // Archive.addFile replaces duplicates, so count the original ZIP entries.
  if (files.length != decoder.directory.fileHeaders.length) {
    throw const FormatException('Duplicate archive paths.');
  }

  final versionFile = files['VERSION'];
  if (versionFile == null) {
    return _errorOutput(
      'Archive rejected: Shared.LocalArchive/read \u2014 '
      'no VERSION file at archive root (expected "1").',
    );
  }
  final versionStr = utf8.decode(_checkedBytes(versionFile)).trim();
  final parsedVersion = int.tryParse(versionStr);
  if (parsedVersion == null || parsedVersion < 1) {
    return _errorOutput(
      'Archive rejected: Shared.LocalArchive/read \u2014 '
      'VERSION file must contain a positive integer.',
    );
  }
  if (parsedVersion > kLocalArchivePackageVersion) {
    return _errorOutput(
      'Archive rejected: Shared.LocalArchive/read \u2014 '
      'package format version $parsedVersion is ahead of this '
      "build's supported version $kLocalArchivePackageVersion.",
    );
  }

  // Missing required buckets must never look like an empty library.
  for (final name in [
    'manifest',
    'settings',
    'local_settings',
    'stats',
    'cache',
    'courses',
    'drafts',
    'logs'
  ]) {
    if (files['$name.json']?.isFile != true) {
      throw const FormatException('Missing archive bucket.');
    }
  }
  if (folderFiles != null) {
    for (final f in archive.files) {
      if (!f.isFile || !f.name.startsWith('folder/')) continue;
      final path = f.name.substring('folder/'.length);
      if (folderFiles.containsKey(path)) {
        return _errorOutput(
            'Archive rejected: Shared.LocalArchive/read — duplicate file.');
      }
      folderFiles[path] = Uint8List.fromList(_checkedBytes(f));
    }
  }
  final manifestRaw = _readJson(files['manifest.json']!);
  if (manifestRaw is! Map) throw const FormatException('Missing manifest.');
  final manifest = Map<String, dynamic>.from(manifestRaw);
  final manifestApp =
      LocalArchiveAppTag.fromTag(manifest['app']?.toString() ?? '');
  if (manifestApp == null ||
      manifest['package_version']?.toString() != parsedVersion.toString()) {
    throw const FormatException('Unrecognized archive manifest.');
  }
  final appVersion = manifest['app_version']?.toString() ?? '';
  DateTime? exportedAt;
  final exportedAtStr = manifest['exported_at']?.toString();
  if (exportedAtStr != null) {
    try {
      exportedAt = DateTime.parse(exportedAtStr).toUtc();
    } catch (_) {}
  }
  final profile = manifest['profile'] is Map
      ? Map<String, dynamic>.from(manifest['profile'] as Map)
      : <String, dynamic>{};

  // Read drafts and rehydrate any archived queued attachments back
  // into their base64 form so the host's existing sync path promotes
  // them without any special-case code.
  final prepared =
      _mapAttachments(_readJsonList(files['drafts.json']), (entry, _) {
    final bytes = _attachmentBytes(entry, files);
    entry.remove('path');
    entry['bytes_base64'] = base64Encode(bytes);
  });

  final courses = _readJsonList(files['courses.json']);
  final logs = _readStringList(files['logs.json']).map(redactLogText).toList();
  final events = _readJsonList(files['planner_events.json']);
  final feeds = _calendarMetadata(_readJsonList(files['calendar_feeds.json']));
  return LocalArchiveOutput(
    packageVersion: parsedVersion,
    manifestApp: manifestApp,
    manifestAppVersion: appVersion,
    exportedAt: exportedAt,
    // An import preview describes decoded data, never untrusted totals.
    counts: {
      'drafts': prepared.drafts.length,
      'courses': courses.length,
      'logs': logs.length,
      'queued_attachments': prepared.media,
      'planner_events': events.length,
      'calendar_feeds': feeds.length,
    },
    profile: profile,
    settings: _readJsonMap(files['settings.json']),
    localSettings: _readJsonMap(files['local_settings.json']),
    stats: _readJsonMap(files['stats.json']),
    cache: _readJsonMap(files['cache.json'])
      ..remove('local_calendar_feeds')
      ..remove('calendar_feeds'),
    courses: courses,
    drafts: prepared.drafts,
    logs: logs,
    plannerEvents: events,
    calendarFeeds: feeds,
    activityWeek: _readJsonMap(files['activity_week.json']),
    frontPage: _readJsonMap(files['front_page.json']),
  );
}

/// Detects whether the provided payload looks like a legacy
/// `.env`-style config file produced by Notechondria builds before
/// 0.1.38. Returns the parsed key/value map when recognized;
/// otherwise null.
Map<String, String>? tryReadLegacyEnvConfig(Uint8List bytes) {
  if (bytes.isEmpty) return null;
  // ZIP magic bytes start with 0x50 0x4B (PK). A legacy .env starts
  // with text; short-circuit on the common ZIP prefix.
  if (bytes.length >= 2 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
    return null;
  }
  String text;
  try {
    text = utf8.decode(bytes, allowMalformed: true);
  } catch (_) {
    return null;
  }
  final out = <String, String>{};
  final lineRe = RegExp(r'^\s*([A-Z0-9_]+)\s*=\s*(.*)$', multiLine: true);
  for (final match in lineRe.allMatches(text)) {
    final key = match.group(1)!;
    final value = match.group(2)!.trim();
    out[key] = value;
  }
  if (out.isEmpty) return null;
  // At minimum a legacy file carries API_BASE_URL or API_KEY_PREFIX.
  if (!(out.containsKey('API_BASE_URL') || out.containsKey('API_KEY_PREFIX'))) {
    return null;
  }
  return out;
}

// ---------------------------------------------------------------------------
// Internals
// ---------------------------------------------------------------------------

String _settingsJson(Map<String, dynamic> settings) {
  final endpoint = settings['api_base_url'];
  return jsonEncode(stripSecrets({
    ...settings,
    if (endpoint is String) 'api_base_url': redactLogText(endpoint),
  }));
}

void _addFile(Archive archive, String name, String body) {
  final bytes = utf8.encode(body);
  archive.addFile(ArchiveFile(name, bytes.length, bytes));
}

List<Map<String, dynamic>> _calendarMetadata(
        List<Map<String, dynamic>> feeds) =>
    [
      for (final feed in feeds)
        {
          for (final field in [
            'id',
            'title',
            'course_id',
            'is_enabled',
            'client_local_id'
          ])
            if (feed.containsKey(field)) field: feed[field],
        },
    ];

List<int> _checkedBytes(ArchiveFile file) {
  if (!file.isFile) throw const FormatException('Expected a regular file.');
  final bytes = file.content as List<int>;
  if (bytes.length != file.size || getCrc32(bytes) != file.crc32) {
    throw const FormatException('Invalid archive checksum.');
  }
  return bytes;
}

dynamic _readJson(ArchiveFile file) =>
    stripSecrets(jsonDecode(utf8.decode(_checkedBytes(file))));

Map<String, dynamic> _readJsonMap(ArchiveFile? file) => file == null
    ? <String, dynamic>{}
    : Map<String, dynamic>.from(_readJson(file) as Map);

List<Map<String, dynamic>> _readJsonList(ArchiveFile? file) => file == null
    ? const []
    : [
        for (final item in _readJson(file) as List)
          Map<String, dynamic>.from(item as Map)
      ];

List<String> _readStringList(ArchiveFile? file) =>
    file == null ? const [] : List<String>.from(_readJson(file) as List);

LocalArchiveOutput _errorOutput(String message) {
  return LocalArchiveOutput(
    packageVersion: 0,
    manifestApp: null,
    manifestAppVersion: '',
    exportedAt: null,
    counts: const {},
    profile: const {},
    settings: const {},
    localSettings: const {},
    stats: const {},
    cache: const {},
    courses: const [],
    drafts: const [],
    logs: const [],
    plannerEvents: const [],
    calendarFeeds: const [],
    activityWeek: const {},
    frontPage: const {},
    errorMessage: message,
  );
}

// Both directions must agree on filenames. Validate before writing the ZIP
// or presenting a restore that could overwrite local attachment bytes.
({List<Map<String, dynamic>> drafts, int media}) _mapAttachments(
  List<Map<String, dynamic>> drafts,
  void Function(Map<String, dynamic> entry, String path) convert,
) {
  final result = <Map<String, dynamic>>[];
  final owners = <String>{};
  var media = 0;
  for (final draft in drafts) {
    final raw = draft['metadata_json'] as String?;
    if (raw == null || raw.trim().isEmpty) {
      result.add(draft);
      continue;
    }
    final metadata = decodeJsonObject(raw);
    if (metadata == null) {
      throw const FormatException('Invalid draft metadata.');
    }
    final queued = metadata['queued_attachments'] as List? ?? const [];
    if (queued.isEmpty) {
      result.add(draft);
      continue;
    }
    final uuid = draft['uuid'] as String? ?? '';
    final client =
        (draft['client_draft_id'] ?? draft['id'] ?? 'draft').toString();
    final owner = uuid.isEmpty ? 'local-$client' : uuid;
    if (!_safeSegment(owner) || !owners.add(owner.toLowerCase())) {
      throw const FormatException('Invalid or duplicate attachment owner.');
    }
    final prefix = 'attachments/${sanitizeFileName(client)}/';
    final names = <String>{};
    for (final entry in queued.cast<Map<String, dynamic>>()) {
      final filename = entry['filename'] as String?;
      if (filename == null || !_safeSegment(filename)) {
        throw const FormatException('Invalid attachment filename.');
      }
      final name = uniqueFileName(sanitizeFileName(filename), names);
      names.add(name);
      entry['filename'] = name;
      convert(entry, '$prefix$name');
      media++;
    }
    result.add({...draft, 'metadata_json': jsonEncode(metadata)});
  }
  return (drafts: result, media: media);
}

bool _safeSegment(String name) =>
    name.trim() == name &&
    name.isNotEmpty &&
    name != '.' &&
    name != '..' &&
    !name.contains(RegExp(r'[/\\:\x00-\x1f]'));

List<int> _attachmentBytes(
    Map<String, dynamic> entry, Map<String, ArchiveFile>? files) {
  const limit = LocalAttachmentStore.maxBytesPerAttachment;
  final path = entry['path'] as String?;
  final inline = entry['bytes_base64'] as String?;
  final List<int> bytes;
  if (path == null &&
      inline != null &&
      inline.length <= ((limit + 2) ~/ 3) * 4) {
    try {
      bytes = base64Decode(inline);
    } on FormatException {
      throw const FormatException('Invalid inline attachment.');
    }
  } else if (path != null && inline == null) {
    final parts = path.split('/');
    final file = files?.remove(path);
    if (parts.length != 3 ||
        parts.first != 'attachments' ||
        !parts.every(_safeSegment) ||
        file == null ||
        file.size > limit) {
      throw const FormatException('Missing or invalid attachment file.');
    }
    bytes = _checkedBytes(file);
  } else {
    throw const FormatException('Invalid attachment source.');
  }
  final size = entry['size_bytes'];
  if (bytes.isEmpty ||
      bytes.length > limit ||
      (size != null && size != bytes.length)) {
    throw const FormatException('Invalid attachment size.');
  }
  return bytes;
}
