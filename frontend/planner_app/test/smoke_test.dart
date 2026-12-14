import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notechondria_shared/notechondria_shared.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:planner_app/main.dart' as app;

import 'local_folder_smoke.dart';

/// Fake backend for the startup-fallback tests: never answers (an
/// unresponsive server), refuses every connection, or answers every
/// request with one public note and a valid handshake.
class _Backend {
  bool hang = true;
  bool refuse = false;
  final paths = <String>[];
  int requests = 0;
  int handshakes = 0;

  static Future<http.Response> _json(Object body, [int status = 200]) =>
      Future.value(http.Response(jsonEncode(body), status,
          headers: {'content-type': 'application/json'}));

  Future<http.Response> handle(http.Request request) {
    requests++;
    if (refuse) {
      return Future.error(
          http.ClientException('Connection refused', request.url));
    }
    if (hang) return Completer<http.Response>().future;
    final path = request.url.path;
    final isGet = request.method == 'GET';
    paths.add(path);
    const note = {
      'id': 19,
      'title': 'Volcanoes',
      'content': '# Volcanoes\n\nA basalt plateau.',
      'is_public': true,
      'author': {'username': 'sam'},
    };
    if (path.endsWith('/notes/'))
      return _json({
        'results': [note],
        'has_more': false
      });
    if (path.endsWith('/notes/19/')) return _json(note);
    if (path.endsWith('/handshake/')) {
      handshakes++;
      // 0.1.204 = the test build's APP_VERSION, so no update banner.
      return Future.value(http.Response(
          jsonEncode({
            'service': 'notechondria-backend',
            'api_version': 'v1',
            'version': '0.1.204',
            'min_frontend_version': '',
          }),
          200,
          headers: {'content-type': 'application/json'}));
    }
    final isList = isGet && path.endsWith('/courses/');
    return Future.value(http.Response(isList ? '[]' : '{}', 200,
        headers: {'content-type': 'application/json'}));
  }
}

/// Captures `Clipboard.setData`; reset after the test.
List<String> _mockClipboard(WidgetTester tester) {
  final writes = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      writes.add((call.arguments as Map)['text'] as String);
    }
    return null;
  });
  addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return writes;
}

/// First-run overlays (tour, what's new) would cover the shell.
Map<String, Object> _seenFirstRun([Map<String, Object> extra = const {}]) => {
      'notechondria.planner.local_stats':
          jsonEncode({'onboarding_seen': true, 'install_hint_dismissed': true}),
      ...extra,
    };

Future<void> _pumpPlanner(WidgetTester tester, _Backend backend,
    {int initialIndex = 1}) {
  return tester.pumpWidget(app.NotechondriaApp(
    client: app.HttpNotechondriaClient(httpClient: MockClient(backend.handle)),
    initialIndex: initialIndex,
    title: 'Notechondria Library',
    visibleIndices: const <int>[0, 1, 2, 3],
  ));
}

Future<void> _pumpSeconds(WidgetTester tester, int seconds) async {
  for (var i = 0; i < seconds; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

Future<void> _pumpShort(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

void main() {
  testWidgets(
      'Library lists public notes without activity tracking or sample tasks',
      (tester) async {
    SharedPreferences.setMockInitialValues(_seenFirstRun());
    final backend = _Backend()..hang = false;
    await _pumpPlanner(tester, backend, initialIndex: 0);
    await _pumpSeconds(tester, 2);
    expect(find.text('Activity'), findsNothing);
    expect(find.text('Volcanoes'), findsWidgets);
    expect(find.text('Starter planning course'), findsNothing);
    await tester.tap(find.text('Volcanoes').first);
    await _pumpShort(tester);
    expect(find.byType(KnowledgeReader), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(
        backend.paths.where((p) =>
            RegExp(r'activity|planner-events|calendar-feeds|note-sessions')
                .hasMatch(p)),
        isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpSeconds(tester, 12);
  });

  testWidgets(
      'phone: course capture, autosave, bookmark and reading history survive a restart',
      (tester) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(_seenFirstRun({
      'notechondria.planner.local_settings':
          jsonEncode({'offline_mode': true, 'theme_mode': 'D'}),
    }));
    final backend = _Backend();
    await _pumpPlanner(tester, backend);
    await _pumpSeconds(tester, 2);
    await tester.tap(find.byKey(const Key('course-create')));
    await _pumpShort(tester);
    await tester.enterText(find.byKey(const Key('course-title')), 'Materials');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await _pumpShort(tester);
    await tester.tap(find.byKey(const Key('learner-add-note-fab')));
    await _pumpShort(tester);
    await tester.enterText(
        find.byKey(const Key('note-editor-title')), 'Graphene');
    await tester.enterText(
        find.byKey(const Key('note-editor-body')), 'Hexagonal lattice');
    await _pumpSeconds(tester, 3);
    await tester.tap(find.byType(KnowledgeBookmarkButton).last);
    await _pumpShort(tester);
    await tester.tap(find.byType(BackButton).last);
    await _pumpShort(tester);
    expect(find.text('Graphene'), findsWidgets);
    final prefs = await SharedPreferences.getInstance();
    final drafts =
        jsonDecode(prefs.getString('notechondria.planner.local_drafts')!)
            as List;
    expect(drafts.single['course_id'], lessThan(0));
    expect(drafts.single['content'], contains('Hexagonal lattice'));
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpPlanner(tester, backend, initialIndex: 0);
    await _pumpSeconds(tester, 2);
    for (final name in ['Bookmarks', 'History']) {
      await tester.ensureVisible(find.text(name).first);
      await tester.tap(find.text(name).first);
      await _pumpShort(tester);
      expect(find.text('Graphene'), findsWidgets);
    }
    expect(backend.requests, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpSeconds(tester, 12);
  });

  testWidgets(
      'narrow settings and full desktop sidebar show the knowledge workspace',
      (tester) async {
    tester.view.physicalSize = const Size(320, 684);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(_seenFirstRun({
      'notechondria.planner.local_settings':
          jsonEncode({'offline_mode': true, 'locale': 'zh'}),
    }));
    final backend = _Backend();
    await _pumpPlanner(tester, backend, initialIndex: 3);
    await _pumpSeconds(tester, 2);
    expect(find.text('设置'), findsWidgets);
    await tester.scrollUntilVisible(find.byType(AppPreferencesCard), 200,
        scrollable: find.byType(Scrollable).first);
    await _pumpShort(tester);
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(1280, 900);
    await _pumpShort(tester);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('知识库'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpSeconds(tester, 12);
  });

  group('startup fallbacks (0.1.198)', () {
    testWidgets(
        'unresponsive backend shows the backend-unavailable banner over '
        'local planner data, and Retry recovers', (tester) async {
      SharedPreferences.setMockInitialValues(_seenFirstRun());
      final backend = _Backend();
      await _pumpPlanner(tester, backend);
      await _pumpSeconds(tester, 12);
      expect(find.byKey(const Key('course-create')), findsOneWidget);
      final banner = find.byType(LoadErrorBanner);
      expect(banner, findsOneWidget);
      expect(
          find.descendant(
              of: banner,
              matching: find.textContaining(
                  'Planner.Startup/bootstrap — the server did not respond '
                  'within 10s')),
          findsOneWidget);

      final before = backend.requests;
      backend.hang = false;
      await tester
          .tap(find.descendant(of: banner, matching: find.text('Retry')));
      await _pumpSeconds(tester, 2);
      expect(backend.requests, greaterThan(before));
      expect(find.byType(LoadErrorBanner), findsNothing);
      // Let the version-banner handshake probe that started while the
      // backend hung reach its own 8s timeout (no pending timers).
      await _pumpSeconds(tester, 8);
    });

    testWidgets('a bootstrap exception renders the startup failure screen',
        (tester) async {
      // A corrupt local cache makes _loadLocalState throw a TypeError.
      SharedPreferences.setMockInitialValues(_seenFirstRun({
        'notechondria.planner.local_cache': jsonEncode({'courses': 'corrupt'}),
      }));
      final backend = _Backend()..hang = false;
      await _pumpPlanner(tester, backend);
      await _pumpSeconds(tester, 1);
      expect(find.text('The app could not finish starting'), findsOneWidget);
      expect(find.textContaining('Planner.Startup/bootstrap'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      await tester.tap(find.text('Continue anyway'));
      await _pumpSeconds(tester, 1);
      expect(find.text('The app could not finish starting'), findsNothing);
    });
  });

  group('startup logs and loading surface (0.1.199)', () {
    testWidgets(
        'a hanging backend: one loading surface at a time, then startup '
        'records with durations and the timeout cause', (tester) async {
      SharedPreferences.setMockInitialValues(_seenFirstRun());
      final clipboard = _mockClipboard(tester);
      final backend = _Backend();
      await _pumpPlanner(tester, backend);
      var sawStepStatus = false;
      for (var i = 0; i < 48; i++) {
        await tester.pump(const Duration(milliseconds: 250));
        final surfaces = find.byType(SplashScreen).evaluate().length +
            find.byType(CircularProgressIndicator).evaluate().length +
            find.byType(LinearProgressIndicator).evaluate().length;
        expect(surfaces, lessThanOrEqualTo(1), reason: 'frame $i');
        if (find
            .descendant(
                of: find.byType(SplashScreen),
                matching: find.textContaining('Planner.Startup/'))
            .evaluate()
            .isNotEmpty) {
          sawStepStatus = true;
        }
      }
      expect(sawStepStatus, isTrue);
      expect(find.byType(SplashScreen), findsNothing);
      final banner = find.byType(LoadErrorBanner);
      expect(banner, findsOneWidget);

      final prefs = await SharedPreferences.getInstance();
      final logs =
          (jsonDecode(prefs.getString('notechondria.planner.local_logs')!)
                  as List<dynamic>)
              .cast<String>();
      bool has(String pattern) => logs.any((l) => l.contains(pattern));
      expect(has('Planner.Startup/local_state'), isTrue);
      expect(has('API base resolved: Planner.Startup/config'), isTrue);
      expect(
          logs.any((l) =>
              l.contains('Backend not reachable: Planner.Startup/handshake') &&
              l.contains('timeout after 10s')),
          isTrue,
          reason: logs.join('\n'));
      expect(has('Planner.Startup/initial_data'), isTrue);
      expect(
          logs.any((l) =>
              l.contains('Planner.HTTP/request_failed') && l.contains('ms: ')),
          isTrue);
      for (final step in [
        'local_state',
        'handshake',
        'oauth_callback',
        'initial_data'
      ]) {
        expect(
            logs.any((l) =>
                l.contains('] Planner.Startup/$step — ') &&
                !l.contains('Startup step started') &&
                l.endsWith('ms)')),
            isTrue,
            reason: 'outcome line with duration for $step');
      }

      await tester.tap(find.descendant(
          of: banner, matching: find.byTooltip('Copy message')));
      await tester.pump();
      expect(clipboard, hasLength(1));
      expect(clipboard.single, contains('Planner.Startup/bootstrap'));
      await _pumpSeconds(tester, 8);
    });

    testWidgets('a responsive backend logs the reachable handshake',
        (tester) async {
      SharedPreferences.setMockInitialValues(_seenFirstRun());
      final backend = _Backend()..hang = false;
      await _pumpPlanner(tester, backend);
      await _pumpSeconds(tester, 3);
      expect(find.byType(SplashScreen), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      final logs = prefs.getString('notechondria.planner.local_logs')!;
      expect(logs, contains('Backend reachable: Planner.Startup/handshake'));
      // The version banner reuses the startup handshake (also after the
      // splash closes and the banner is rebuilt).
      expect(backend.handshakes, 1);
      expect(logs, contains('notechondria-backend v0.1.204'));
      expect(
          logs, contains('No saved session: Planner.Startup/session_restore'));
      expect(
          logs,
          contains('Startup step finished: '
              'Planner.Startup/initial_data — every cloud request answered.'));
      expect(find.byType(VersionUpdateBanner), findsOneWidget);
      expect(find.textContaining('A new version is available'), findsNothing);
    });

    testWidgets(
        'a refused backend: the initial_data outcome reports the fallback',
        (tester) async {
      SharedPreferences.setMockInitialValues(_seenFirstRun());
      final backend = _Backend()
        ..hang = false
        ..refuse = true;
      await _pumpPlanner(tester, backend);
      await _pumpSeconds(tester, 3);
      final prefs = await SharedPreferences.getInstance();
      final logs =
          (jsonDecode(prefs.getString('notechondria.planner.local_logs')!)
                  as List<dynamic>)
              .cast<String>();
      final outcome = logs.where((l) =>
          l.contains('] Planner.Startup/initial_data — ') && l.endsWith('ms)'));
      expect(outcome, hasLength(1), reason: logs.join('\n'));
      expect(
          outcome.single,
          contains('[W] Planner.Startup/initial_data — Startup finished '
              'on local data only: Planner.Startup/initial_data — '));
      expect(
          logs.any((l) => l.contains('Startup step finished: '
              'Planner.Startup/initial_data — done.')),
          isFalse);
      await _pumpSeconds(tester, 8);
    });

    testWidgets(
        'a start that fails while loading local data still persists its '
        'log lines next to the earlier history', (tester) async {
      const earlier = '[2026-10-15T10:00:00.000Z] [I] Planner.UI/feedback '
          '— Earlier session line: Planner.UI/feedback — kept.';
      // A corrupt cached value makes _loadLocalState throw right after
      // the store load.
      SharedPreferences.setMockInitialValues(_seenFirstRun({
        'notechondria.planner.local_cache': jsonEncode({'courses': 'corrupt'}),
        'notechondria.planner.local_logs': jsonEncode([earlier]),
      }));
      final backend = _Backend()..hang = false;
      await _pumpPlanner(tester, backend);
      await _pumpSeconds(tester, 1);
      expect(find.text('The app could not finish starting'), findsOneWidget);

      final prefs = await SharedPreferences.getInstance();
      final logs =
          (jsonDecode(prefs.getString('notechondria.planner.local_logs')!)
                  as List<dynamic>)
              .cast<String>();
      expect(logs, contains(earlier));
      expect(
          logs.any((l) => l.contains(
              'Local planner data not loaded: Planner.Startup/local_state')),
          isTrue,
          reason: logs.join('\n'));
      expect(
          logs.any((l) => l.contains(
              'Planner cannot finish starting: Planner.Startup/bootstrap')),
          isTrue);
      await tester.tap(find.text('Continue anyway'));
      await _pumpSeconds(tester, 1);
    });
  });
  registerLocalFolderSmokeTests();
}
