// Legacy folder calendar imports remain local, including URL-backed records.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notechondria_shared/src/local_folder/folder_layout.dart';
import 'package:notechondria_shared/src/local_folder/folder_messages.dart';

import 'backend_harness.dart';

final DateTime _noon = DateTime.utc(2026, 10, 19, 12);

const String _ics = 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\n'
    'BEGIN:VEVENT\r\nUID:a\r\nSUMMARY:Seminar\r\nDTSTART:20261021T150000Z\r\n'
    'DTEND:20261021T160000Z\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n';

const Set<String> _feedKeys = {
  'id',
  'title',
  'source_kind',
  'source_url',
  'is_enabled',
  'course_id',
  'last_sync',
  'date_created',
  'last_edit',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('import raw_ical: the text goes to planner/feeds/<id>.ics', () async {
    final (c, fs) = await folderApp(now: () => _noon);
    final r = await callApi(c, 'POST', '/calendar-feeds/',
        json: {'title': ' Seminars ', 'source_kind': 'I', 'raw_ical': _ics});
    expect(r.statusCode, 201, reason: r.body);
    final feed = mapOf(r);
    expect(feed.keys.toSet(), {..._feedKeys, 'import_summary'});
    expect(feed['title'], 'Seminars');
    expect(feed['source_url'], '');
    expect(feed['import_summary'], {
      'ok': true,
      'count': 1,
      'events': [
        {'title': 'Seminar', 'starts_at': '2026-10-21T15:00:00.000Z'}
      ],
      'error': null,
    });
    expect(fs.textOf('planner/feeds/${feed['id']}.ics'), _ics);
    final stored = jsonDecode(fs.textOf(kPlannerFeedsPath)!) as Map;
    expect(((stored['feeds'] as List).single as Map).containsKey('raw_ical'),
        isFalse);

    final empty = mapOf(await callApi(c, 'POST', '/calendar-feeds/', json: {
      'title': 'Empty',
      'raw_ical': 'BEGIN:VCALENDAR\nEND:VCALENDAR'
    }));
    expect((empty['import_summary'] as Map)['ok'], isFalse);
    expect((empty['import_summary'] as Map)['error'],
        'No calendar events were found in the imported data.');
  });

  test('list, toggle, edit, and delete (F41)', () async {
    final (c, fs) = await folderApp(now: () => _noon);
    final b = mapOf(await callApi(c, 'POST', '/calendar-feeds/',
        json: {'title': 'B', 'raw_ical': _ics}));
    final a = mapOf(await callApi(c, 'POST', '/calendar-feeds/',
        json: {'title': 'A', 'raw_ical': _ics}));
    final listed = listOf(await callApi(c, 'GET', '/calendar-feeds/'));
    expect([for (final f in listed) f['title']], ['A', 'B']);
    expect(listed.first.keys.toSet(), _feedKeys);
    final off = await callApi(c, 'PATCH', '/calendar-feeds/${b['id']}/',
        json: {'is_enabled': false, 'title': 'B2'});
    expect(off.statusCode, 200, reason: off.body);
    expect(mapOf(off)['is_enabled'], isFalse);
    expect(mapOf(off)['title'], 'B2');
    final week =
        mapOf(await callApi(c, 'GET', '/activity/week/?start_date=2026-10-19'));
    final wed = ((week['days'] as List)[2] as Map)['events'] as List;
    expect([for (final e in wed) (e as Map)['source_id']], [a['id']]);

    final replaced = await callApi(c, 'PATCH', '/calendar-feeds/${a['id']}/',
        json: {'raw_ical': _ics.replaceAll('Seminar', 'Talk')});
    expect(replaced.statusCode, 200);
    expect(fs.textOf('planner/feeds/${a['id']}.ics'), contains('Talk'));

    final gone = await callApi(c, 'DELETE', '/calendar-feeds/${a['id']}/');
    expect(gone.statusCode, 204);
    expect(fs.exists('planner/feeds/${a['id']}.ics'), isFalse);
    expect([
      for (final f in listOf(await callApi(c, 'GET', '/calendar-feeds/')))
        f['id']
    ], [
      b['id']
    ]);
    final missing = await callApi(c, 'DELETE', '/calendar-feeds/${a['id']}/');
    expect(missing.statusCode, 404);
    expect(detailOf(missing), LocalFolderMessages.feedNotFound(a['id'] as int));
    final noCourse = await callApi(c, 'POST', '/calendar-feeds/',
        json: {'title': 'C', 'raw_ical': _ics, 'course_id': 77});
    expect(noCourse.statusCode, 404);
    final bad = await callApi(c, 'POST', '/calendar-feeds/',
        json: {'title': 'C', 'source_url': 'webcal://example.com/a.ics'});
    expect(bad.statusCode, 400);
    final creds = await callApi(c, 'POST', '/calendar-feeds/',
        json: {'title': 'C', 'source_url': 'https://u:p@example.com/a.ics'});
    expect(creds.statusCode, 400);
    expect(fs.textOf(kPlannerFeedsPath), isNot(contains('u:p@')));
  });

  test('a repeated client_local_id push changes nothing (7.1)', () async {
    final (c, fs) = await folderApp(now: () => _noon);
    final body = {
      'title': 'Pushed',
      'raw_ical': _ics,
      'client_local_id': 'planner:feed-3'
    };
    final first = await callApi(c, 'POST', '/calendar-feeds/', json: body);
    expect(first.statusCode, 201);
    final feeds = fs.textOf(kPlannerFeedsPath);
    final manifest = fs.textOf(kManifestPath);
    final again = await callApi(c, 'POST', '/calendar-feeds/',
        json: {...body, 'title': 'Other title'});
    expect(again.statusCode, 200, reason: again.body);
    expect(mapOf(again)['id'], mapOf(first)['id']);
    expect(mapOf(again)['title'], 'Pushed');
    expect(fs.textOf(kPlannerFeedsPath), feeds);
    expect(fs.textOf(kManifestPath), manifest);
  });

  test(
      'subscriptions and refreshes cannot contact the network or alter cached calendars',
      () async {
    final (c, fs) = await folderApp(now: () => _noon);
    final calls = <Uri>[];
    final network = MockClient((request) async {
      calls.add(request.url);
      return http.Response(_ics, 200);
    });
    await http.runWithClient(() async {
      final feed = mapOf(await callApi(c, 'POST', '/calendar-feeds/',
          json: {'title': 'Seminars', 'raw_ical': _ics}));
      final path = '/calendar-feeds/${feed['id']}/';
      final records = jsonDecode(fs.textOf(kPlannerFeedsPath)!) as Map;
      for (final url in [
        'https://calendar.example.org/sub.ics',
        'https://notechondria.trance-0.com./sub.ics',
        'https://user:password@notechondria.trance-0.com/sub.ics',
        'http://127.0.0.1/',
        'https://[bad',
      ]) {
        final record = (records['feeds'] as List).single as Map;
        record['source_url'] = url;
        final snapshot = jsonEncode(records);
        fs.externalEdit(kPlannerFeedsPath, snapshot);
        final added = await callApi(c, 'POST', '/calendar-feeds/',
            json: {'title': 'Remote', 'source_kind': 'S', 'source_url': url});
        expect(added.statusCode, 400);
        final changed =
            await callApi(c, 'PATCH', path, json: {'source_url': url});
        expect(changed.statusCode, 400);
        final refreshed =
            await callApi(c, 'PATCH', path, json: {'refresh': true});
        expect(refreshed.statusCode, 400);
        expect(detailOf(refreshed), contains('URL downloads are disabled'));
        expect(fs.textOf(kPlannerFeedsPath), snapshot);
        expect(fs.textOf('planner/feeds/${feed['id']}.ics'), _ics);
        final listed = listOf(await callApi(c, 'GET', '/calendar-feeds/'));
        expect(listed.single['source_url'], url);
      }
    }, () => network);
    expect(calls, isEmpty);
  });
}
