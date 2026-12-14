import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:file_selector/file_selector.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, listEquals, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';

import '../components/copyable_feedback.dart';
import '../components/navigation.dart';
import '../l10n/app_localizations.dart';
import '../utils/archive_drafts.dart';
import '../utils/file_types.dart';
import '../utils/format_bytes.dart';
import '../utils/local_archive.dart';
import 'folder_fs.dart';
import 'folder_index.dart';
import 'folder_journal.dart';
import 'folder_layout.dart';
import 'folder_lock.dart';
import 'folder_pick_flow.dart';
import 'folder_scanner.dart';
import 'handlers/attachments.dart';
import 'handlers/auth_settings.dart';
import 'handlers/records.dart';
import 'local_folder_controller.dart';
import 'note_codec.dart';
import 'secret_denylist.dart';

final _assetPath = RegExp(
    r'^assets/(avatar\.[^/]+|notes/[a-f0-9]{32}/(cover\.[^/]+|attachments\.json|attachments/[^/]+))$');
final _versionPath = RegExp(r'^history/[a-f0-9]{32}/(index\.json|\d+\.md)$');

/// Only files belonging to the selected library travel with it. In
/// particular, do not include a cloned repository's .git metadata, the
/// folder's locks/journal, arbitrary files in the root, or hidden files.
bool _managed(String path) {
  final segments = splitFolderPath(path, operation: 'archive');
  if (segments.isEmpty ||
      !isIndexedPath(path) ||
      segments.any((part) =>
          part.startsWith('.') ||
          isSwapFileName(part) ||
          part.contains(':') ||
          part.contains('\x00'))) {
    return false;
  }
  if (kScanRootFiles.contains(path)) return true;
  // A private calendar link acts as a credential. Keep subscriptions
  // and downloaded calendar files only in the original folder.
  if (path.toLowerCase().endsWith('.ics')) return false;
  if (segments.first == kAssetsDir) return _assetPath.hasMatch(path);
  if (segments.first == kHistoryDir) return _versionPath.hasMatch(path);
  if (segments.first == kProfileDir) {
    return const {kProfileCreatorPath, kProfileSettingsPath, kProfileSkillPath}
        .contains(path);
  }
  if (segments.first == kPlannerDir) {
    return const {kPlannerEventsPath, kPlannerSessionsPath, kPlannerHeatmapPath}
        .contains(path);
  }
  return isNoteBodyPath(path) ||
      isSidecarPath(path) ||
      (folderPathParent(path) == kCoursesDir && path.endsWith('.json'));
}

Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));

/// Keep safe JSON byte-for-byte, including user formatting.
Uint8List _clean(String path, Uint8List bytes) {
  if (!path.toLowerCase().endsWith('.json')) return bytes;
  final value = jsonDecode(utf8.decode(bytes));
  final clean = stripSecrets(value);
  return jsonEncode(value) == jsonEncode(clean)
      ? bytes
      : _bytes(encodeFolderJson(clean));
}

// A folder snapshot carries both the v1 device queue and the original
// asset index. Check the latter before offering to restore the folder.
List<Map<String, Object?>> _attachments(
    Map<String, Uint8List> files, String index) {
  final data = files[index];
  if (data == null) return const [];
  final json = jsonDecode(utf8.decode(data));
  final rows = json is Map ? json[recordListKeyOf(json)] : json;
  const invalid =
      FormatException('Archive rejected: Shared.LocalFolder/archive — '
          'missing or invalid attachment data.');
  if (rows is! List) throw invalid;
  final names = <String>{};
  final directory = folderPathParent(index);
  for (final row in rows) {
    if (row is! Map) throw invalid;
    final name = jsonString(row['filename']);
    final bytes = files['$directory/attachments/$name'];
    if (name == null ||
        name != folderPathBasename(name) ||
        !names.add(name.toLowerCase()) ||
        bytes == null ||
        bytes.isEmpty ||
        (row['size_bytes'] != null && row['size_bytes'] != bytes.length)) {
      throw invalid;
    }
  }
  return rows.cast<Map<String, Object?>>();
}

/// Count what will actually be written after validation and conversion.
/// Device imports may expand queued media into additional files.
Future<bool> _previewFolder(
    BuildContext context, String from, String to, Map<String, Uint8List> files,
    {required bool importing}) async {
  final notes = files.keys.where(isNoteBodyPath).length;
  final courses = files.keys
      .where((path) =>
          folderPathParent(path) == kCoursesDir && path.endsWith('.json'))
      .length;
  final media = files.keys
      .where((path) =>
          path.startsWith('$kAssetsDir/notes/') &&
          path.contains('/attachments/'))
      .length;
  final size = formatBytes(
      files.values.fold<int>(0, (total, file) => total + file.length));
  return _preview(context, from, to, notes, courses, media, size,
      importing: importing);
}

Future<bool> _preview(BuildContext context, String from, String to, int notes,
    int courses, int media, String size,
    {bool importing = false, bool device = false}) async {
  if (!context.mounted) return false;
  final strings = AppLocalizations.of(context);
  return await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          scrollable: true,
          title: Text(strings.localFolderArchivePreview),
          content: SizedBox(
            width: 440,
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('$from → $to',
                      style: Theme.of(dialog).textTheme.titleSmall),
                  const SizedBox(height: 12),
                  Text(
                      '${strings.localFolderArchiveCounts(notes, courses, media)} · $size',
                      style: Theme.of(dialog).textTheme.bodyLarge),
                  const SizedBox(height: 16),
                  Text(strings.localFolderArchivePrivacy),
                  const SizedBox(height: 10),
                  Text(
                      device
                          ? strings.localDeviceArchiveExclusions
                          : strings.localFolderArchiveExclusions,
                      style: Theme.of(dialog).textTheme.bodySmall),
                ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: Text(strings.commonCancel)),
            FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(importing
                    ? strings.localFolderArchiveImport
                    : strings.localFolderArchiveExport)),
          ],
        ),
      ) ??
      false;
}

Future<void> saveFolderArchive(LocalFolderController controller,
    {required BuildContext context}) async {
  final source = controller.folder;
  final snapshot = await _readSnapshot(controller);
  if (!context.mounted || controller.folder != source) return;
  final name = 'notechondria-${sanitizeFileName(controller.folderName)}.nchron';
  if (!await _previewFolder(
          context, controller.folderName, name, snapshot.files,
          importing: false) ||
      !context.mounted ||
      controller.folder != source) {
    return;
  }
  final bytes =
      writeLocalArchive(snapshot.buckets, folderFiles: snapshot.files);
  await saveKnowledgeFile(bytes, name, 'application/zip', _archiveType);
}

const _archiveType = XTypeGroup(
    label: 'Notechondria',
    extensions: ['nchron', 'zip'],
    uniformTypeIdentifiers: ['public.data']);

/// A cancelled preview never opens a picker. Return the saved size for
/// the host's confirmation, or null if the user backed out.
Future<int?> saveDeviceArchive(
    BuildContext context, LocalArchiveInput input, String name) async {
  final bytes = writeLocalArchive(input);
  var media = 0;
  for (final draft in input.drafts) {
    final metadata = decodeJsonObject(textField(draft['metadata_json']));
    media += jsonList(metadata?['queued_attachments']).length;
  }
  final source = AppLocalizations.of(context).settingsLocalDataTitle;
  if (!await _preview(context, source, name, input.drafts.length,
          input.courses.length, media, formatBytes(bytes.length),
          device: true) ||
      !context.mounted) {
    return null;
  }
  return await saveKnowledgeFile(bytes, name, 'application/zip', _archiveType)
      ? bytes.length
      : null;
}

/// Validate the complete bundle and confirm the replacement before any
/// host replaces its buckets. A retained session also protects its server
/// address when a cold-start request timed out.
Future<
    ({
      LocalArchiveOutput parsed,
      Map<String, dynamic> settings,
      List<Map<String, dynamic>> drafts,
      String summary,
    })?> pickDeviceArchive(
  BuildContext context, {
  required Map<String, dynamic> currentSettings,
  required String? username,
  required bool Function() sessionUnchanged,
  required Future<void> Function(Map<String, dynamic>) applySettings,
  Future<Map<String, dynamic>?> Function()? loadSession,
}) async {
  final labels = AppLocalizations.of(context);
  final file = await openFile(
    acceptedTypeGroups: deviceArchiveTypes(labels.localArchiveTypeLabel),
  );
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  final retained = username == null ? await loadSession?.call() : null;
  if (!context.mounted || !sessionUnchanged()) return null;
  Future<bool> sameSession() async {
    if (!sessionUnchanged()) return false;
    if (username == null && loadSession != null) {
      final latest = await loadSession();
      if (latest?['token'] != retained?['token']) return false;
    }
    return sessionUnchanged();
  }

  final legacy = tryReadLegacyEnvConfig(bytes);
  if (legacy != null) {
    final endpoint = LocalArchiveOutput.legacyEndpoint(legacy,
        signedIn: username != null || retained != null);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmWithDelayDialog(
        title: labels.settingsApiTitle,
        message: '${labels.settingsApiBaseTooltip}\n\n$endpoint',
        confirmLabel: labels.commonOk,
      ),
    );
    if (confirmed == true && await sameSession()) {
      await applySettings({'api_base_url': endpoint});
      if (context.mounted) showCopyableSnackBar(context, labels.commonDone);
    }
    return null;
  }

  final parsed = readLocalArchive(bytes);
  if (!parsed.ok) throw FormatException(parsed.errorMessage!);
  final settings =
      parsed.deviceSettings(currentSettings, username, retained: retained);
  final source = [parsed.manifestApp?.tag, file.name, formatBytes(bytes.length)]
      .whereType<String>()
      .join(' · ');
  final summary = labels.localFolderArchiveCounts(parsed.drafts.length,
      parsed.courses.length, parsed.counts['queued_attachments'] ?? 0);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (_) => ConfirmWithDelayDialog(
      title: labels.localDeviceRestoreTitle,
      message: '$source → ${labels.settingsLocalDataTitle}\n$summary\n\n'
          '${labels.localDeviceRestoreWarning}',
      confirmLabel: labels.localDeviceReplace,
      delaySeconds: 5,
    ),
  );
  if (confirmed != true || !await sameSession()) return null;
  final drafts = await restoreArchiveDrafts(parsed.drafts);
  if (!await sameSession()) return null;
  return (parsed: parsed, settings: settings, drafts: drafts, summary: summary);
}

/// The browser owns the download destination. Native desktop saves use
/// the platform picker and can be cancelled before writing any bytes.
Future<bool> saveKnowledgeFile(
    Uint8List bytes, String name, String mimeType, XTypeGroup group) async {
  final safeName = sanitizeFileName(name);
  // file_selector provides no save dialog on mobile.
  if (!kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS)) {
    final result = await FlutterFileDialog.saveFile(
        params: SaveFileDialogParams(data: bytes, fileName: safeName));
    return result != null;
  }
  var path = safeName;
  if (!kIsWeb) {
    final location = await getSaveLocation(
        suggestedName: safeName, acceptedTypeGroups: [group]);
    if (location == null) return false;
    path = location.path;
  }
  await XFile.fromData(bytes, name: safeName, mimeType: mimeType).saveTo(path);
  return true;
}

/// Read a verified snapshot in bounded shared holds. A file changed
/// between scan and read invalidates this backup rather than mixing
/// metadata and content from different edits.
Future<Uint8List> writeFolderArchive(LocalFolderController controller) async {
  final snapshot = await _readSnapshot(controller);
  return writeLocalArchive(snapshot.buckets, folderFiles: snapshot.files);
}

Future<({LocalArchiveInput buckets, Map<String, Uint8List> files})>
    _readSnapshot(LocalFolderController controller) async {
  final scan = await controller.rescan();
  final fs = controller.folder;
  final journal = controller.journal;
  if (scan == null || fs == null || journal == null) {
    throw StateError(
        'Archive not exported: Shared.LocalFolder/export — reconnect the folder.');
  }
  final files = <String, Uint8List>{};
  final entries =
      scan.index.files.values.where((f) => _managed(f.path)).toList();
  var next = 0;
  while (next < entries.length) {
    await readWithJournalCheck<void>(
      locks: controller.locks,
      lockName: controller.lockName,
      journal: journal,
      read: (skip) async {
        final watch = Stopwatch()..start();
        for (var n = 0; n < 48 && next < entries.length; n++) {
          final entry = entries[next++];
          final stat = await fs.stat(entry.path);
          if (skip.contains(entry.path) ||
              controller.folder != fs ||
              stat == null ||
              !stat.sameAs(entry.size, entry.lastModified)) {
            throw StateError(
                'Archive not exported: Shared.LocalFolder/export — '
                'the library changed during export. Try again.');
          }
          files[entry.path] =
              _clean(entry.path, await fs.readBytes(entry.path));
          if (watch.elapsed >= kFolderLockHoldTarget) break;
        }
      },
    );
  }
  if (controller.folder != fs || !files.containsKey(kManifestPath)) {
    throw StateError(
        'Archive not exported: Shared.LocalFolder/export — folder unavailable.');
  }
  String? text(String path) =>
      files[path] == null ? null : utf8.decode(files[path]!);
  Map<String, Object?> obj(String path) =>
      decodeJsonObject(text(path) ?? '') ?? {};
  List<Map<String, Object?>> records(String path) =>
      recordListOf(decodeJsonValue(text(path) ?? '')) ?? const [];

  final profile = FolderProfile(
    creator: obj(kProfileCreatorPath),
    settings: obj(kProfileSettingsPath),
    skill: text(kProfileSkillPath) ?? '',
    folderName: fs.name,
  );
  final courses = CourseLookup([
    for (final path in files.keys)
      if (folderPathParent(path) == kCoursesDir &&
          jsonInt(obj(path)['id']) != null)
        CourseRecord(path, obj(path)),
  ]);
  final drafts = <Map<String, dynamic>>[];
  for (final entry in entries) {
    final path = entry.path;
    if (entry.kind != IndexedKind.note) continue;
    final raw = text(path)!;
    final sidecar = decodeSidecar(text(sidecarPathForBody(path)) ?? '');
    if (sidecar?.id == null) {
      throw StateError(
          'Archive not exported: Shared.LocalFolder/export — rescan $path.');
    }
    final note = NoteRecord(
      path: path,
      text: raw,
      note: decodeNoteFile(raw, path: path),
      stat: FolderStat(size: entry.size, lastModified: entry.lastModified),
      sidecar: sidecar!,
    );
    final detail = noteDetail(note, courses, profile.author);
    final hex = uuidHex(note.uuid);
    final id = 'fld_$hex';
    final courseId = courses.bySlug[note.frontmatter.courseSlug]?.id;
    final metadata =
        decodeJsonObject(textField(note.sidecar.metadataJson)) ?? {};
    var body = note.note.body;
    final queue = <Map<String, dynamic>>[];
    for (final item in _attachments(files, attachmentsIndexPath(hex))) {
      final filename = item['filename'] as String;
      final asset = 'assets/notes/$hex/attachments/$filename';
      final bytes = files[asset]!;
      final localUrl = 'local://$id/$filename';
      body = body.replaceAll(folderFileUrl(asset), localUrl);
      queue.add({
        'filename': filename,
        'local_url': localUrl,
        'bytes_base64': base64Encode(bytes),
        'content_type': item['content_type'],
        'size_bytes': bytes.length,
        'queued_at': item['created_at'],
      });
    }
    drafts.add({
      ...detail,
      'id': -note.id,
      'client_draft_id': id,
      'is_local_draft': true,
      'is_public': false,
      'content': body,
      'course_id': courseId == null ? null : -courseId,
      if (courseId != null)
        'course': {...courses.byId[courseId]!.json, 'id': -courseId},
      'metadata_json': jsonEncode({
        ...metadata,
        'course_id': courseId == null ? null : -courseId,
        'is_public': false,
        if (queue.isNotEmpty) 'queued_attachments': queue,
      }),
    }..remove('uuid'));
  }
  List<Map<String, dynamic>> localRecords(String path) => [
        for (final row in records(path))
          {
            ...row,
            if (row['course_id'] is int) 'course_id': -(row['course_id'] as int)
          },
      ];
  final buckets = LocalArchiveInput(
    app: LocalArchiveAppTag.fromTag(controller.app) ?? LocalArchiveApp.editor,
    appVersion: controller.appVersion,
    profile: profile.creator,
    settings: settingsPayload(profile),
    localSettings: const {},
    stats: const {},
    cache: const {},
    logs: const [],
    courses: [
      for (final course in courses.byId.values)
        {
          ...course.json,
          'id': -course.id!,
          'is_local_course': true,
          'is_owned': true,
          'client_course_id':
              course.clientCourseId ?? 'fld_${scan.index.folderId}_${course.id}'
        },
    ],
    drafts: drafts,
    plannerEvents: localRecords(kPlannerEventsPath),
  );
  return (buckets: buckets, files: files);
}

/// Only available from the empty-folder step. Opening the picker is the
/// first browser action, preserving its transient user activation.
Future<ConnectPick?> pickFolderArchive(
    LocalFolderController controller, ConnectPick pick,
    {required BuildContext context}) async {
  final file = await openFile(acceptedTypeGroups: const [_archiveType]);
  if (file == null) return null;
  return importFolderArchive(pick.folder, await file.readAsBytes(),
      archiveName: file.name,
      confirm: (files) => _previewFolder(
          context, file.name, pick.folder.name, files,
          importing: true),
      locks: controller.locks,
      appVersion: controller.appVersion,
      now: controller.now());
}

/// No manifest means no live library. A crash at any point before the
/// final write leaves a marker for an idempotent restart of the same ZIP.
Future<ConnectPick?> importFolderArchive(
  FolderFs fs,
  Uint8List bytes, {
  required String archiveName,
  Future<bool> Function(Map<String, Uint8List> files)? confirm,
  required FolderLocks locks,
  required String appVersion,
  required DateTime now,
}) async {
  final files = <String, Uint8List>{};
  final buckets = readLocalArchive(bytes, folderFiles: files);
  if (!buckets.ok || buckets.packageVersion != kLocalArchivePackageVersion) {
    throw FormatException(
        buckets.errorMessage ?? 'Unrecognized archive version.');
  }
  final fingerprint = getCrc32(bytes);
  final progress =
      decodeJsonObject(await readTextOrNull(fs, kImportProgressPath) ?? '');
  final folderId = jsonString(progress?['folder_id']) ?? newUuidV4();
  final createdAt =
      jsonString(progress?['created_at']) ?? now.toUtc().toIso8601String();
  if (progress != null &&
      (progress['archive'] != archiveName ||
          progress['checksum'] != fingerprint ||
          !isUuid(folderId))) {
    throw StateError('Folder not restored: Shared.LocalFolder/import — '
        'choose the original archive to resume.');
  }
  final FolderManifest manifest;
  if (files.isNotEmpty) {
    final source = files.remove(kManifestPath);
    if (source == null) {
      throw const FormatException('Folder manifest is missing.');
    }
    final old =
        decodeFolderManifest(utf8.decode(_clean(kManifestPath, source)));
    manifest = old.withFolderId(folderId, restoredFrom: old.folderId);
  } else {
    manifest = _mapBuckets(buckets, files,
        folderId: folderId, appVersion: appVersion, createdAt: createdAt);
  }
  final names = <String>{};
  for (final path in files.keys.toList()) {
    if (!_managed(path) ||
        !names.add(path.toLowerCase()) ||
        path.toLowerCase() == kManifestPath) {
      throw FormatException(
          'Unrecognized or duplicate file in folder archive: $path');
    }
    files[path] = _clean(path, files[path]!);
  }
  for (final path in files.keys) {
    if (path.startsWith('$kAssetsDir/notes/') &&
        path.endsWith('/attachments.json')) {
      _attachments(files, path);
    }
  }
  if (confirm != null && !await confirm(files)) return null;
  final marker = {
    'archive': archiveName,
    'checksum': fingerprint,
    'created_at': createdAt,
    'folder_id': folderId,
    'files': files.length,
  };
  final paths = files.keys.toList();
  Future<T> locked<T>(Future<T> Function() run) => locks.run(
      'notechondria.folder.import.${fs.name}', FolderLockMode.exclusive, run);
  var done = 0;
  await locked(() async {
    final entries = await fs.list('');
    if (await fs.stat(kManifestPath) != null ||
        (progress == null && entries.isNotEmpty)) {
      throw StateError(
          'Folder not restored: Shared.LocalFolder/import — choose an empty folder.');
    }
    await fs.writeText(
        kImportProgressPath, encodeFolderJson({...marker, 'done': 0}));
  });
  while (done < paths.length) {
    await locked(() async {
      final watch = Stopwatch()..start();
      for (var n = 0; n < 48 && done < paths.length; n++) {
        final path = paths[done];
        if (await fs.stat(path) != null) {
          if (!listEquals(await fs.readBytes(path), files[path])) {
            throw StateError('Folder not restored: Shared.LocalFolder/import — '
                '$path changed during import. Choose a fresh empty folder.');
          }
        } else {
          await fs.writeBytes(path, files[path]!);
        }
        done++;
        if (watch.elapsed >= kFolderLockHoldTarget) break;
      }
      await fs.writeText(
          kImportProgressPath, encodeFolderJson({...marker, 'done': done}));
    });
  }
  await locked(() async {
    if (await fs.stat(kManifestPath) != null) {
      throw StateError(
          'Folder not restored: Shared.LocalFolder/import — already connected.');
    }
    await fs.writeText(kManifestPath, manifest.encode());
    await removeIfPresent(fs, kImportProgressPath);
  });
  return inspectConnectPick(fs);
}

/// Plain v1 buckets are device drafts. Rebuild local course associations
/// before materializing any note and move queued media into real files.
/// The per-import seed gives a restarted import the same paths.
FolderManifest _mapBuckets(
  LocalArchiveOutput source,
  Map<String, Uint8List> files, {
  required String folderId,
  required String appVersion,
  required String createdAt,
}) {
  final random = Random(int.parse(folderId.substring(0, 8), radix: 16));
  final counters = {for (final kind in kIdKinds) kind: 0};
  int issue(String kind) => counters[kind] = counters[kind]! + 1;
  void write(String path, Object? json) =>
      files[path] = _bytes(encodeFolderJson(stripSecrets(json)));
  files[kReadmePath] = _bytes(kFolderReadmeText);
  if (source.profile.isNotEmpty) write(kProfileCreatorPath, source.profile);
  final settings = Map<String, dynamic>.from(source.settings)
    ..removeWhere((key, _) => kPerDeviceSettingKeys.contains(key));
  final skill = settings.remove('mcp_skill_md');
  if (skill is String && skill.isNotEmpty) {
    files[kProfileSkillPath] = _bytes(skill);
  }
  if (settings.isNotEmpty) write(kProfileSettingsPath, settings);

  final courses = <Object, ({String slug, int id})>{};
  final slugs = <String>{};
  for (final row in source.courses) {
    final id = issue('course');
    final slug = uniqueFileName(
      sanitizeFileName(
          jsonString(row['slug']) ?? jsonString(row['title']) ?? 'course-$id'),
      slugs,
    );
    slugs.add(slug.toLowerCase());
    final oldId = row['id'];
    if (oldId != null) courses[oldId] = (slug: slug, id: id);
    write('$kCoursesDir/$slug.json', {
      'schema_version': kFolderSchemaVersion,
      'id': id,
      'slug': slug,
      for (final key in [
        'client_course_id',
        'title',
        'description',
        'sort_order',
        'cover_image_url',
        'color_hue',
        'icon'
      ])
        if (row.containsKey(key)) key: row[key],
    });
  }

  for (final draft in source.drafts) {
    final uuid = newUuidV4(random);
    final hex = uuidHex(uuid);
    final path = noteBodyPath(hex);
    final metadata = decodeJsonObject(textField(draft['metadata_json'])) ?? {};
    final course = courses[metadata['course_id'] ?? draft['course_id']];
    metadata['course_id'] = course?.id;
    final queue = metadata.remove('queued_attachments');
    var body = textField(draft['content']);
    final attachments = <Map<String, Object?>>[];
    final names = <String>{};
    for (final item in jsonList(queue).whereType<Map>()) {
      final encoded = jsonString(item['bytes_base64']);
      if (encoded == null) {
        throw const FormatException(
            'This archive is missing a queued attachment.');
      }
      final bytes = base64Decode(encoded);
      final filename =
          uniqueFileName(sanitizeFileName(jsonString(item['filename'])), names);
      names.add(filename.toLowerCase());
      final type =
          jsonString(item['content_type']) ?? 'application/octet-stream';
      final asset = 'assets/notes/$hex/attachments/$filename';
      files[asset] = bytes;
      final url = folderFileUrl(asset);
      final local = jsonString(item['local_url']);
      if (local != null && local.startsWith('local://')) {
        body = body.replaceAll(local, url);
      }
      body = body.replaceAll('data:$type;base64,$encoded', url);
      attachments.add({
        'id': issue('attachment'),
        'uuid': newUuidV4(random),
        'filename': filename,
        'original_filename': item['filename'] ?? filename,
        'content_type': type,
        'size_bytes': bytes.length,
        'created_at': item['queued_at'] ?? createdAt,
      });
    }
    if (attachments.isNotEmpty) {
      write(attachmentsIndexPath(hex), {
        'schema_version': kFolderSchemaVersion,
        'attachments': attachments,
      });
    }
    final fm = NoteFrontmatter(
      uuid: uuid,
      title: jsonString(draft['title']) ?? 'Untitled',
      courseSlug: course?.slug,
      editorMode: jsonString(draft['editor_mode']) ?? 'P',
      dateCreated: jsonString(draft['date_created']) ?? createdAt,
      lastEdit: jsonString(draft['last_edit']) ?? createdAt,
    );
    files[path] = _bytes(encodeNoteFile(fm, body, path: path));
    final sidecar = NoteSidecar(
      id: issue('note'),
      uuid: uuid,
      metadataJson: jsonEncode(metadata),
      customMeta: draft['custom_meta'],
      description: jsonString(draft['description']),
      clientDraftId: jsonString(draft['client_draft_id']),
      noteType: draft['note_type'] ?? 'N',
      wordCount: wordCountOf(body),
      coverImageUrl: jsonString(draft['cover_image_url']) ?? '',
    );
    files[sidecarPathForBody(path)] = _bytes(sidecar.encode());
  }

  void records(List<Map<String, dynamic>> rows, String kind, String path) {
    if (rows.isEmpty) return;
    write(path, {
      'schema_version': kFolderSchemaVersion,
      '${kind}s': [
        for (final row in rows)
          {
            ...row,
            'id': issue(kind),
            'course_id': courses[row['course_id']]?.id,
            if (row['id'] != null)
              'client_local_id':
                  '${source.manifestApp?.tag ?? 'archive'}:${row['id']}',
          }
      ],
    });
  }

  records(source.plannerEvents, 'event', kPlannerEventsPath);
  return FolderManifest(
    folderId: folderId,
    createdByAppVersion: appVersion,
    createdAt: createdAt,
    idCounters: counters,
  );
}
