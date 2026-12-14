import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notechondria_shared/local_folder_testing.dart';
import 'package:notechondria_shared/src/local_folder/folder_archive_bridge.dart';
import 'package:notechondria_shared/src/local_folder/folder_layout.dart';
import 'package:notechondria_shared/src/local_folder/folder_pick_flow.dart';
import 'package:notechondria_shared/src/local_folder/handlers/records.dart';
import 'package:notechondria_shared/src/local_folder/local_folder_controller.dart';
import 'package:notechondria_shared/src/local_folder/note_codec.dart';
import 'package:notechondria_shared/src/utils/folder_recovery.dart';
import 'package:notechondria_shared/src/utils/local_archive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backend_harness.dart';
import 'folder_fixtures.dart';

final _now = DateTime.utc(2026, 12, 14);

Future<ConnectPick> _import(MemoryFolderFs target, Uint8List archive) async =>
    (await importFolderArchive(target, archive,
        archiveName: 'sample.nchron',
        locks: MemoryFolderLocks(),
        appVersion: 'test',
        now: _now))!;

LocalArchiveInput _input({List<Map<String, dynamic>> drafts = const []}) =>
    LocalArchiveInput(
      app: LocalArchiveApp.portal,
      appVersion: 'test',
      profile: const {'username': 'Ada', 'api_key_hash': 'sensitive'},
      settings: const {
        'app_settings': {'access_token': 'sensitive', 'theme': 'blue'}
      },
      localSettings: const {},
      stats: const {},
      cache: const {},
      logs: const [],
      courses: const [
        {'id': -2, 'title': 'Plants', 'slug': 'plants'}
      ],
      drafts: drafts,
      plannerEvents: const [
        {'id': 'old', 'course_id': -2}
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('declining the verified preview writes no files or progress marker',
      () async {
    final target = MemoryFolderFs();
    final archive = writeLocalArchive(_input(drafts: [
      {'title': 'Preview', 'content': 'Private'}
    ]));
    final result = await importFolderArchive(target, archive,
        archiveName: 'sample.nchron',
        locks: MemoryFolderLocks(),
        appVersion: 'test',
        now: _now, confirm: (files) async {
      expect(files.keys.where(isNoteBodyPath), hasLength(1));
      expect(await target.list(''), isEmpty);
      return false;
    });
    expect(result, isNull);
    expect(await target.list(''), isEmpty);
  });
  test(
      'folder export has portable v1 notes, queued media and a managed snapshot',
      () async {
    final (c, fs) = await folderApp();
    final note = await createNote(c, title: 'Moss', content: 'Body');
    final path = '/notes/${note['id']}';
    final upload = await callMultipart(c, 'POST', '$path/attachments/', files: {
      'file': ('one.txt', [1, 2, 3])
    });
    expect(upload.statusCode, anyOf(200, 201));
    final url = mapOf(upload)['url'];
    final update = await callApi(c, 'PATCH', '$path/', json: {
      'content': 'Body\n\n[attachment]($url)',
      'metadata_json': '{"format":"post","client_secret":"sensitive"}',
    });
    expect(update.statusCode, 200);
    fs.externalEdit('private.txt', 'sensitive');
    fs.externalEdit('assets/private.txt', 'sensitive');
    fs.externalEdit('history/private.md', 'sensitive');
    fs.externalEdit(
        'profile/creator.json',
        jsonEncode({
          'username': 'Ada',
          'nested': [
            {
              'Token': 'sensitive',
              'user_PASSWORD': 'sensitive',
              'developer_key': 'sensitive',
              'credentials': 'sensitive',
              'path': 'keep',
              'git_path': 'keep',
              'source_path': 'keep',
              'tokens_used': 12,
              'patch': true,
              'pattern': 'keep',
              'keyboard_layout': 'keep',
            }
          ],
        }));
    fs.externalEdit('notes/a.md.crswap', 'sensitive');
    fs.externalEdit('.git/config', 'sensitive');
    fs.externalEdit(
        'planner/feeds.json', '{"feeds":[{"id":4,"source_url":"sensitive"}]}');
    fs.externalEdit('planner/feeds/4.ics', 'sensitive');
    final archive = await writeFolderArchive(c);
    final files = <String, Uint8List>{};
    final read = readLocalArchive(archive, folderFiles: files);
    expect(read.ok, isTrue);
    expect(read.calendarFeeds, isEmpty);
    expect(files.keys, isNot(contains('assets/private.txt')));
    expect(files.keys, isNot(contains('history/private.md')));
    expect(files.keys.any((p) => p == kPlannerFeedsPath || p.endsWith('.ics')),
        isFalse);
    expect(fs.textOf(kPlannerFeedsPath), contains('sensitive'));
    expect(fs.textOf('planner/feeds/4.ics'), 'sensitive');
    expect(read.drafts.single['client_draft_id'],
        'fld_${uuidHex(note['uuid'] as String)}');
    expect(read.drafts.single['is_local_draft'], isTrue);
    expect(read.drafts.single['is_public'], isFalse);
    final metadata = jsonDecode(read.drafts.single['metadata_json'] as String);
    expect(metadata['queued_attachments'].single['bytes_base64'], 'AQID');
    expect(metadata['format'], 'post');
    expect(jsonEncode(metadata), isNot(contains('sensitive')));
    expect(jsonEncode(read.profile), isNot(contains('sensitive')));
    expect((read.profile['nested'] as List).single, hasLength(7));
    expect(
        files.keys.any((p) =>
            p.startsWith('.') || p.endsWith('.crswap') || p == 'private.txt'),
        isFalse);
    expect(utf8.decode(files['profile/creator.json']!),
        isNot(contains('sensitive')));
    final target = MemoryFolderFs();
    final picked = await _import(target, archive);
    expect(picked.manifest!.folderId, isNot(kTestFolderId));
    expect(picked.manifest!.restoredFromFolderId, kTestFolderId);
    expect(target.exists(kImportProgressPath), isFalse);
    for (final path in files.keys.where((p) => p != kManifestPath)) {
      expect(await target.readBytes(path), files[path], reason: path);
    }
  });

  test(
      'plain v1 import remaps courses and attachments and resumes after interruption',
      () async {
    final data = writeLocalArchive(_input(drafts: [
      {
        'id': -8,
        'title': 'Fern',
        'client_draft_id': 'device-draft',
        'content': '![leaf](local://fern/leaf.png)',
        'metadata_json': jsonEncode({
          'course_id': -2,
          'queued_attachments': [
            {
              'filename': 'leaf.png',
              'bytes_base64': 'AQID',
              'local_url': 'local://fern/leaf.png',
              'content_type': 'image/png'
            }
          ]
        }),
      },
    ]));
    final target = MemoryFolderFs()..crashAfterWrites(3);
    await expectLater(_import(target, data), throwsA(isA<MemoryFolderCrash>()));
    expect(target.exists(kManifestPath), isFalse);
    expect(
        (await inspectConnectPick(target)).interruptedArchive, 'sample.nchron');
    final result = await _import(target, data);
    expect(result.manifest!.counter('course'), 1);
    expect(result.manifest!.counter('attachment'), 1);
    expect(result.manifest!.counter('event'), 1);
    final path = target.paths
        .singleWhere((p) => p.startsWith('notes/') && p.endsWith('.md'));
    final note = (await readNoteAt(target, path))!;
    expect(note.sidecar.clientDraftId, 'device-draft');
    expect(note.frontmatter.courseSlug, 'plants');
    expect(note.note.body, contains('nc-folder:///assets/notes/'));
    expect(note.note.body, isNot(contains('local://')));
    expect(target.textOf('profile/creator.json'), isNot(contains('sensitive')));
    expect(
        target.textOf('profile/settings.json'), isNot(contains('sensitive')));
    await expectLater(_import(target, data), throwsStateError);
  });

  test('unsafe paths and partial folder archives never write a manifest',
      () async {
    final target = MemoryFolderFs();
    final bad = writeLocalArchive(_input(), folderFiles: {
      'manifest.json': Uint8List.fromList(utf8.encode(FolderManifest.create(
              folderId: kTestFolderId, appVersion: 'test', now: _now)
          .encode())),
      'notes/../other.txt': Uint8List(3),
    });
    await expectLater(_import(target, bad), throwsA(anything));
    expect(target.paths, isEmpty);
    final missing =
        writeLocalArchive(_input(), folderFiles: {'notes/x.md': Uint8List(3)});
    await expectLater(_import(target, missing), throwsFormatException);
    expect(target.paths, isEmpty);
  });

  test('a missing folder attachment stops import before the preview', () async {
    final target = MemoryFolderFs();
    final archive = writeLocalArchive(_input(), folderFiles: {
      kManifestPath: Uint8List.fromList(utf8.encode(FolderManifest.create(
              folderId: kTestFolderId, appVersion: 'test', now: _now)
          .encode())),
      attachmentsIndexPath(uuidHex(kTestFolderId)): Uint8List.fromList(
          utf8.encode('{"attachments":[{"filename":"missing.jpg"}]}')),
    });
    await expectLater(
        importFolderArchive(target, archive,
            archiveName: 'sample.nchron',
            locks: MemoryFolderLocks(),
            appVersion: 'test',
            now: _now,
            confirm: (_) async => fail('A broken folder cannot be confirmed')),
        throwsFormatException);
    expect(target.paths, isEmpty);
  });

  test('a confirmed GitHub clone keeps server IDs and raises folder counters',
      () async {
    SharedPreferences.setMockInitialValues({});
    final fs = MemoryFolderFs();
    final uuid = newUuidV4();
    final path = noteBodyPath(uuidHex(uuid));
    fs.externalEdit(
        kManifestPath,
        jsonEncode({
          'schema_version': 1,
          'creator_username': 'Ada',
          'exported_at': '2026-10-01T00:00:00Z',
          'files': [path],
        }));
    fs.externalEdit(
        'courses/trees.json', '{"id":71,"slug":"trees","title":"Trees"}');
    fs.externalEdit(path, noteText(uuid, 'Elm', 'Body'));
    fs.externalEdit(
        sidecarPathForBody(path), NoteSidecar(id: 203, uuid: uuid).encode());
    fs.externalEdit(kPlannerEventsPath, '{"events":[{"id":34}]}');
    fs.externalEdit(kPlannerFeedsPath, '{"feeds":[{"id":9}]}');
    final pick = await inspectConnectPick(fs);
    expect(pick.refusal, isNull);
    expect(pick.syncManifest, isNotNull);
    final c = LocalFolderController.forTest(
        app: 'portal', platform: MemoryFolderPlatform());
    addTearDown(c.dispose);
    await expectLater(c.connectPicked(pick, remember: false), throwsStateError);
    await c.connectPicked(pick, remember: false, confirmedEntryCount: true);
    expect(c.state, LocalFolderState.active);
    final manifest = (await readFolderManifest(fs))!;
    expect(manifest.counter('note'), 203);
    expect(manifest.counter('course'), 71);
    expect(manifest.counter('event'), 34);
    expect(manifest.counter('feed'), 9);
    expect((await readNoteAt(fs, path))!.id, 203);
    expect((await createNote(c))['id'], 204);
    expect(manifest.extra['github_sync_manifest'], isA<Map>());
  });

  test('recovery only restores unexpired entries for the disconnected folder',
      () async {
    final now = DateTime.now().toUtc();
    Map<String, dynamic> batch(String folder, int days) => {
          'pushed_at': now.subtract(Duration(days: days)).toIso8601String(),
          'folder_id': folder,
          'events': [
            {'id': '$folder-$days'}
          ],
        };
    SharedPreferences.setMockInitialValues({
      'notechondria.portal.pushed_to_folder': jsonEncode([
        batch('home', 2),
        batch('home', 32),
        batch('elsewhere', 4),
      ]),
    });
    final recovery = await recoverFolderPlannerData('portal', 'home');
    expect(recovery.count, 1);
    await recovery.restore();
    await recovery.restore();
    final prefs = await SharedPreferences.getInstance();
    final saved =
        jsonDecode(prefs.getString('notechondria.portal.local_events')!);
    expect(saved.single['id'], 'home-2');
  });
}
