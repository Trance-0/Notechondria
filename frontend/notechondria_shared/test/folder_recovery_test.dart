import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notechondria_shared/notechondria_shared.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('legacy planner recovery is scoped, explicit and idempotent', () async {
    final now = DateTime.now().toUtc();
    Map<String, dynamic> batch(String folder, int days, int id) => {
          'folder_id': folder,
          'pushed_at': now.subtract(Duration(days: days)).toIso8601String(),
          'feeds': [
            {'id': id}
          ],
          'events': [
            {'id': id, 'title': 'Legacy'}
          ],
        };
    const prefix = 'notechondria.planner';
    final cache = {
      'courses': [
        {'id': -1}
      ],
      'planner_events': [
        {'id': -1, 'title': 'Newer'}
      ],
    };
    SharedPreferences.setMockInitialValues({
      '$prefix.local_cache': jsonEncode(cache),
      '$prefix.pushed_to_folder': jsonEncode([
        batch('home', 1, -1),
        batch('home', 2, -2),
        batch('away', 2, -3),
        batch('home', 32, -4),
        batch('home', -1, -5),
      ]),
    });
    final prefs = await SharedPreferences.getInstance();
    final recovery = await recoverFolderPlannerData('planner', 'home');
    expect(recovery.count, 4);
    expect(prefs.getString('$prefix.local_cache'), jsonEncode(cache));
    expect(prefs.getString('$prefix.local_calendar_feeds'), isNull);
    await recovery.restore();
    await recovery.restore();
    final saved = jsonDecode(prefs.getString('$prefix.local_cache')!) as Map;
    expect(saved['courses'], cache['courses']);
    expect(saved['planner_events'], [
      {'id': -1, 'title': 'Newer'},
      {'id': -2, 'title': 'Legacy'},
    ]);
    expect(jsonDecode(prefs.getString('$prefix.local_calendar_feeds')!), [
      {'id': -1},
      {'id': -2},
    ]);
  });

  test('portal archive export retains imported feed metadata and one old batch',
      () async {
    const prefix = 'notechondria.portal';
    SharedPreferences.setMockInitialValues({
      '$prefix.local_events': jsonEncode([
        {'id': -1}
      ]),
      '$prefix.local_cache': jsonEncode({
        'local_calendar_feeds': [
          {'id': -4}
        ],
      }),
      '$prefix.pushed_to_folder': jsonEncode({
        'folder_id': 'home',
        'pushed_at': DateTime.now().toUtc().toIso8601String(),
        'events': [
          {'id': -2}
        ],
      }),
    });
    final exported = await localArchivePlannerData('portal', {
      'local_calendar_feeds': [
        {'id': -3},
        {'id': -4}
      ],
    });
    expect(exported.events.map((r) => r['id']), [-1, -2]);
    expect(exported.feeds.map((r) => r['id']), [-3, -4]);
  });

  test('a damaged push log cannot prevent disconnect or be overwritten',
      () async {
    const key = 'notechondria.planner.pushed_to_folder';
    SharedPreferences.setMockInitialValues({key: '['});
    final recovery = await recoverFolderPlannerData('planner', 'home');
    expect(recovery.count, 0);
    await recovery.restore();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(key), '[');
  });
}
