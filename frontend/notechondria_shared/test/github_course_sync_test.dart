import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notechondria_shared/notechondria_shared.dart';
import 'package:notechondria_shared/src/settings/github_course_sync.dart';

import 'support/test_http_client.dart';

const _repo = 'example/course-files';
const _branch = 'trunk';
const _course = <String, dynamic>{
  'id': 42,
  'title': 'Observations',
  'git': {'is_bound': false},
};
const _bound = <String, dynamic>{
  'id': 42,
  'title': 'Observations',
  'git': {
    'is_bound': true,
    'repo': _repo,
    'branch': _branch,
    'sync_enabled': false,
    'sync_timeout_minutes': 15,
  },
};
const _git = '/courses/42/git/';
const _preview = '${_git}import/';

class _Workspace {
  _Workspace(this.tester);

  final WidgetTester tester;
  final requests = <http.Request>[];
  int reloads = 0;
  int previews = 0;
  bool changed = true;
  bool stale = false;

  Iterable<String> get operations => requests.map((request) =>
      '${request.method} ${request.url.path.substring('/api/v1'.length)}');

  Future<http.Response> _handle(http.Request request) async {
    requests.add(request);
    http.Response json(Object data, [int status = 200]) =>
        http.Response(jsonEncode(data), status, headers: {
          'content-type': 'application/json; charset=utf-8',
        });
    switch ((request.method, request.url.path.substring('/api/v1'.length))) {
      case ('POST', '/courses/'):
        return json(
            {..._course, 'title': jsonDecode(request.body)['title']}, 201);
      case ('GET', '/integrations/github/repos/'):
        return json({
          'repositories': [
            {'full_name': _repo, 'default_branch': _branch}
          ]
        });
      case ('PUT', _git):
        return json({'is_bound': true, ...jsonDecode(request.body) as Map});
      case ('DELETE', _git):
        return json({'is_bound': false});
      case ('GET', _preview):
        return json({
          'repo': _repo,
          'branch': _branch,
          'sections': ['Basics', 'Systems'],
          'created': changed ? 2 : 0,
          'updated': changed ? 1 : 0,
          'revision': 'revision-${++previews}',
        });
      case ('POST', _preview):
        return stale ? json({'detail': 'Preview expired'}, 409) : json({});
      default:
        return json({'detail': 'Unexpected request'}, 404);
    }
  }

  Future<AppLocalizations> open(List<Map<String, dynamic>> courses,
      {String locale = 'en'}) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = TestHttpClient(MockClient(_handle));
    addTearDown(client.httpClient.close);
    await tester.pumpWidget(MaterialApp(
      locale: Locale(locale),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: SingleChildScrollView(
          child: GithubCourseSync(
            client: client,
            token: 'test-session',
            courses: courses,
            reload: () async {
              reloads++;
            },
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final l =
        AppLocalizations.of(tester.element(find.byType(GithubCourseSync)));
    await tap(l.courseFilesTitle);
    expect(requests, isEmpty);
    return l;
  }

  Future<void> tap(String text) async {
    final target = find.text(text).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets('phone template creation is explicit and uses the chosen locale',
      (tester) async {
    final w = _Workspace(tester);
    final l = await w.open([
      {'id': 7, 'title': 'A subscription'}
    ], locale: 'zh');
    expect(find.text(l.courseSyncList), findsNothing);
    await w.tap(l.courseFilesCreate);
    expect(find.textContaining('notechondria.course.yaml'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '  ');
    await tester.pump();
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull);
    await w.tap(l.commonCancel);
    expect(w.requests, isEmpty);

    await w.tap(l.courseFilesCreate);
    await tester.enterText(find.byType(TextField), '  地质  ');
    await w.tap(l.commonCreate);
    expect(w.operations, ['POST /courses/']);
    final request = w.requests.single;
    expect(request.headers['Authorization'], 'Token test-session');
    expect(jsonDecode(request.body), {
      'title': '地质',
      'from_template': true,
      'template_locale': 'zh',
    });
    expect(w.reloads, 1);
    expect(find.text(l.courseSyncList), findsOneWidget);
    expect(find.text('A subscription'), findsNothing);
  });

  testWidgets('binding is read-only and only a confirmed preview imports',
      (tester) async {
    final w = _Workspace(tester);
    final l = await w.open([_course]);
    await w.tap(l.courseSyncList);
    await w.tap(_repo);
    await w.tap(l.commonCancel);
    expect(w.operations, ['GET /integrations/github/repos/']);

    await w.tap(_repo);
    final picker = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(DropdownButtonFormField<int>));
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await w.tap('Observations');
    expect(find.byType(SwitchListTile), findsNothing);
    await w.tap(l.commonSave);
    expect(w.operations, ['GET /integrations/github/repos/', 'PUT $_git']);
    expect(jsonDecode(w.requests.last.body), {
      'repo': _repo,
      'branch': _branch,
      'sync_enabled': false,
      'sync_timeout_minutes': 15,
    });
    expect(w.reloads, 1);

    await w.tap(l.courseSyncPreview);
    expect(find.text('Basics · Systems'), findsOneWidget);
    expect(find.text('${l.courseSyncCreated}  2'), findsOneWidget);
    expect(find.text('${l.courseSyncUpdated}  1'), findsOneWidget);
    await w.tap(l.commonClose);
    expect(w.operations.skip(2), ['GET $_preview']);
    expect(w.reloads, 1);

    await w.tap(l.courseSyncPreview);
    expect(w.operations.skip(2), ['GET $_preview', 'GET $_preview']);
    await w.tap(l.courseSyncImport);
    expect(w.operations.skip(4), ['POST $_preview']);
    expect(jsonDecode(w.requests.last.body), {'revision': 'revision-2'});
    expect(w.reloads, 2);
    expect(find.text(l.courseSyncDone), findsOneWidget);
  });

  testWidgets('unchanged or stale previews cannot apply silently',
      (tester) async {
    final w = _Workspace(tester)..changed = false;
    final l = await w.open([_bound]);
    await w.tap(l.courseSyncPreview);
    expect(find.text(l.courseSyncNoChanges), findsOneWidget);
    expect(find.text(l.courseSyncImport), findsNothing);
    await w.tap(l.commonClose);
    w.changed = true;
    w.stale = true;
    await w.tap(l.courseSyncPreview);
    await w.tap(l.courseSyncImport);
    expect(find.text(l.courseSyncFailure), findsOneWidget);
    expect(w.operations, ['GET $_preview', 'GET $_preview', 'POST $_preview']);
    expect(w.reloads, 0);
  });

  testWidgets('write access and a valid delay require a separate save',
      (tester) async {
    final w = _Workspace(tester);
    final l = await w.open([_bound]);
    await w.tap('$_repo @ $_branch');
    final field = find.byType(TextFormField);
    await tester.enterText(field, '1441');
    await tester.pump();
    expect(find.text(l.courseSyncInvalid), findsOneWidget);
    final save = find.ancestor(
        of: find.text(l.commonSave), matching: find.byType(FilledButton));
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.enterText(field, '30');
    await w.tap(l.courseSyncEnabled);
    expect(w.requests, isEmpty);
    await w.tap(l.commonSave);
    expect(w.operations, ['PUT $_git']);
    expect(jsonDecode(w.requests.single.body), {
      'repo': _repo,
      'branch': _branch,
      'sync_enabled': true,
      'sync_timeout_minutes': 30,
    });
    await w.tap('$_repo @ $_branch');
    await w.tap(l.courseSyncUnlink);
    expect(w.operations, ['PUT $_git', 'DELETE $_git']);
    expect(w.reloads, 2);
    expect(find.text(l.courseSyncPreview), findsNothing);
  });
}
