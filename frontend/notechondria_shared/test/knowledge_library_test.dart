import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notechondria_shared/notechondria_shared.dart';
import 'package:notechondria_shared/src/knowledge/note_topics.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/test_http_client.dart';

const note = <String, dynamic>{
  'id': 12,
  'title': 'Graphene layers',
  'uuid': 'uuid12',
  'excerpt': 'A [carbon](url) lattice #Materials',
  'content': 'Uncached body',
  'metadata_json': '{"token":"private"}',
  'course': {'id': 1, 'title': 'Physics'},
  'author': {'display_name': 'Lee', 'image_url': 'signed-image'},
};
const post = <String, dynamic>{
  'id': 13,
  'title': 'Graphene at scale',
  'format': 'post',
  'excerpt': '短文 #材料',
};
const draft = <String, dynamic>{
  'id': -5,
  'client_draft_id': 'session-one',
  'title': 'Scratch',
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
      'history is bounded, private, ordered, resumable and independent of bookmarks',
      () async {
    KnowledgeLibrary open([int id = 1]) => KnowledgeLibrary.forSession(
          app: 'portal',
          profile: {'id': id},
          token: 'secret',
          offline: true,
        );
    final lib = open();
    for (var i = 0; i < 101; i++) {
      await lib.recordView({'id': i});
    }
    expect(lib.history, hasLength(100));
    expect(lib.history.last['id'], 1);
    await lib.clearHistory();
    await lib.recordView(note);
    await lib.recordView(post);
    await lib.recordView(note);
    await lib.toggleBookmark(note);
    await lib.pauseHistory(true);
    await lib.recordView(draft);
    final prefs = await SharedPreferences.getInstance();
    final serialized = prefs.getKeys().map(prefs.getString).join();
    for (final value in [
      'Uncached body',
      'signed-image',
      'secret',
      'private'
    ]) {
      expect(serialized, isNot(contains(value)));
    }
    final other = open(2);
    await other.ready;
    expect(other.history, isEmpty);
    expect(other.bookmarks, isEmpty);
    final restored = open();
    await restored.ready;
    expect(restored.paused, isTrue);
    expect(restored.history.map((n) => n['id']), [12, 13]);
    await restored.clearHistory(note);
    expect(restored.history.single['id'], 13);
    await restored.clearHistory();
    expect(restored.isBookmarked(note), isTrue);
    await restored.forget(note);
    expect(restored.bookmarks, isEmpty);
  });

  test(
      'draft promotion preserves status and never mistakes a recycled local id for the same note',
      () async {
    final library = KnowledgeLibrary.forSession(app: 'editor');
    await library.recordView(draft);
    await library.toggleBookmark(draft);
    expect(
        library.isBookmarked({...draft, 'client_draft_id': 'other'}), isFalse);
    await library.replaceNote(draft, note);
    expect(library.isBookmarked(note), isTrue);
    expect(library.isBookmarked(draft), isFalse);
    expect(library.history.single['title'], 'Graphene layers');
  });

  for (final folder in [false, true]) {
    test(
        'only the promoted guest draft moves to a ${folder ? "folder" : "cloud account"}',
        () async {
      final client =
          TestHttpClient(MockClient((_) async => throw StateError('offline')));
      KnowledgeLibrary open([int? id]) => KnowledgeLibrary.forSession(
            app: 'planner',
            client: client,
            token: id == null ? null : 'token-$id',
            profile: id == null
                ? null
                : {'id': id, 'is_local_folder': folder && id == 1},
            offline: true,
          );
      final guest = open();
      final other = {...draft, 'client_draft_id': 'another-draft'};
      await guest.recordView(other);
      await guest.toggleBookmark(other);
      await guest.recordView(draft);
      await guest.toggleBookmark(draft);
      final timestamp = guest.history.first['viewed_at'];
      final destination = open(1);
      await destination.replaceNote(draft, note);
      expect(destination.bookmarks.single['id'], note['id']);
      expect(destination.history.single['viewed_at'], timestamp);
      expect(destination.hasPending, !folder);
      expect(guest.isBookmarked(draft), isFalse);
      expect(guest.isBookmarked(other), isTrue);
      expect(guest.history.single['client_draft_id'], 'another-draft');
      await destination.toggleBookmark(other);
      final switched = open(2);
      await switched.replaceNote(other, post);
      expect(switched.history, isEmpty);
      expect(switched.bookmarks, isEmpty);
      expect(switched.hasPending, isFalse);
      expect(destination.isBookmarked(other), isTrue);
    });
  }

  test(
      'malformed storage survives automatic refresh and partial changes never replay',
      () async {
    final requests = <String>[];
    KnowledgeLibrary open(bool offline) => KnowledgeLibrary.forSession(
          app: 'editor',
          token: 'account-token',
          profile: {'id': 1},
          offline: offline,
          client: TestHttpClient(MockClient((request) async {
            requests.add(request.method);
            return http.Response(jsonEncode([note]), 200);
          })),
        );
    await open(true).recordView(note);
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getKeys().single;
    const broken =
        '{"history":[],"bookmarks":[],"pending":{"1":false,"invalid":true}}';
    await prefs.setString(key, broken);
    final restored = open(false);
    await restored.ready;
    await Future<void>.delayed(Duration.zero);
    expect(requests, ['GET']);
    expect(restored.paused, isTrue);
    expect(restored.isBookmarked(note), isTrue);
    expect(restored.hasPending, isFalse);
    expect(prefs.getString(key), broken);
    await restored.pauseHistory(false);
    expect(prefs.getString('$key.unreadable'), broken);
    expect(jsonDecode(prefs.getString(key)!)['paused'], isFalse);
  });

  test('short posts survive restart without persisting arbitrary metadata',
      () async {
    const row = {
      'id': 27,
      'metadata_json': '{"format":"post","private":"never-store"}'
    };
    KnowledgeLibrary open() => KnowledgeLibrary.forSession(app: 'portal');
    final library = open();
    await library.recordView(row);
    await library.toggleBookmark(row);
    final reopened = open();
    await reopened.ready;
    expect(isShortPost(reopened.history.single), isTrue);
    expect(isShortPost(reopened.bookmarks.single), isTrue);
    expect(jsonEncode(reopened.bookmarks), isNot(contains('never-store')));
  });

  test('offline changes replay once and a tap during a request wins', () async {
    final pending = Completer<void>();
    final started = Completer<void>();
    final finished = Completer<void>();
    final requests = <http.Request>[];
    final client = TestHttpClient(MockClient((request) async {
      requests.add(request);
      if (requests.length == 1) {
        started.complete();
        await pending.future;
        return http.Response(jsonEncode([note]), 200);
      }
      finished.complete();
      return http.Response('[]', 200);
    }));
    KnowledgeLibrary open(bool offline) => KnowledgeLibrary.forSession(
          app: 'editor',
          client: client,
          token: 'redact-me',
          profile: {'id': 1},
          offline: offline,
        );
    final library = open(true);
    await library.toggleBookmark(draft);
    await library.toggleBookmark(note);
    await library.recordView(post);
    expect(requests, isEmpty);
    expect(open(false), same(library));
    await started.future;
    await library.toggleBookmark(note);
    pending.complete();
    await finished.future;
    await Future<void>.delayed(Duration.zero);
    expect(requests.map((r) => r.method), ['PATCH', 'PATCH']);
    expect(jsonDecode(requests.first.body), {
      'add': [12],
      'remove': []
    });
    expect(jsonDecode(requests.last.body), {
      'add': [],
      'remove': [12]
    });
    expect(client.debugHistory.value.every((row) => row.bodyPreview.isEmpty),
        isTrue);
    expect(library.hasPending, isFalse);
    expect(library.bookmarks.single['id'], -5);
    expect(library.history.single['id'], 13);
  });

  test('a summary can be grouped without mutating the original note', () {
    final index = NoteTopics([note, post]);
    expect(
        index.forNote(note), containsAll(['Physics', 'Materials', 'Graphene']));
    expect(index.forNote(post), contains('材料'));
    expect(index.count('Graphene'), 2);
    expect(notePreview(note), 'A carbon lattice #Materials');
    expect(note.containsKey('tags'), isFalse);
    final mapped = NoteTopics([
      {
        ...note,
        'module': {'title': 'Matter'},
        'tags': [
          'Carbon',
          {'key': 'hidden'}
        ]
      }
    ]);
    expect(mapped.labels, containsAll(['Matter', 'Carbon']));
    expect(mapped.labels.join(), isNot(contains('hidden')));
  });

  for (final lang in ['en', 'zh']) {
    testWidgets(
        '$lang phone feed supports search, bookmark and history controls',
        (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final library = KnowledgeLibrary.forSession(app: 'portal');
      final queries = <String>[];
      await tester.pumpWidget(MaterialApp(
        locale: Locale(lang),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
            body: KnowledgeFeed(
          library: library,
          notes: const [note, post],
          onOpenNote: library.recordView,
          onSearchChanged: queries.add,
        )),
      ));
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
      }

      await tester.pump();
      final l = AppLocalizations.of(tester.element(find.byType(KnowledgeFeed)));
      final field = find.byKey(const Key('library-search'));
      await tester.enterText(field, 'graph');
      await tester.enterText(field, 'graphene');
      await tester.pump(const Duration(milliseconds: 300));
      expect(queries, ['graphene']);
      await tap(find.text('Graphene layers'));
      await tap(find.byTooltip(l.libraryBookmark).first);
      await tap(find.text(l.libraryBookmarks));
      expect(find.text('Graphene layers'), findsOneWidget);
      expect(find.text('短文 #材料'), findsNothing);
      await tap(find.text(l.libraryHistory));
      expect(find.text(l.libraryToday), findsOneWidget);
      await tap(find.text(l.libraryPauseHistory));
      expect(library.paused, isTrue);
      await tap(find.text(l.libraryClearHistory));
      await tap(find.widgetWithText(FilledButton, l.libraryClearHistory));
      expect(library.history, isEmpty);
      expect(library.bookmarks, hasLength(1));
      await tap(find.text(l.libraryTopics));
      await tap(find.text('Materials  1'));
      expect(find.text('短文 #材料'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
