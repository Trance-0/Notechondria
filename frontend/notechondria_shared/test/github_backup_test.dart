import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notechondria_shared/notechondria_shared.dart';

void main() {
  test('installation uses the public API origin and preserves its port', () {
    const card = GithubSyncExperimentalCard(
      apiBaseUrl: 'https://notes.example:8443/api/v1',
    );
    const invalid = GithubSyncExperimentalCard(apiBaseUrl: 'file:///tmp');
    expect(card.callbackOrigin, 'https://notes.example:8443');
    expect(const GithubSyncExperimentalCard().callbackOrigin, isNull);
    expect(invalid.callbackOrigin, isNull);
  });

  testWidgets('native clients explain how to authorize on the web',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: GithubSyncExperimentalCard(
          onLoadStatus: () async => {
            'connected': false,
            'install_url': 'https://github.com/apps/example/installations/new',
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('sign in to the web app'), findsOneWidget);
    expect(find.text('Install Notechondria GitHub App'), findsNothing);
  }, skip: kIsWeb);

  testWidgets(
      'backup picker keeps verified ID and offers private repositories only',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Map<String, dynamic>? choice;
    await tester.pumpWidget(MaterialApp(
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: SingleChildScrollView(
          child: GithubSyncExperimentalCard(
            onLoadStatus: () async => {
              'connected': true,
              'installation_id': '12345',
              'repo_full_name': choice?['repo_full_name'] ?? '',
              'repo_default_branch': 'trunk',
            },
            onListRepos: () async => [
              {'full_name': 'owner/public', 'private': false},
              {
                'full_name': 'owner/backup',
                'private': true,
                'default_branch': 'trunk'
              },
            ],
            onConnect: (payload) async {
              choice = payload;
              return {'connected': true};
            },
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final picker = find.byType(DropdownButton<String>);
    await tester.ensureVisible(picker);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    expect(find.text('owner/public'), findsNothing);
    await tester.tap(find.text('owner/backup').last);
    await tester.pumpAndSettle();
    expect(
        choice, {'installation_id': '12345', 'repo_full_name': 'owner/backup'});
    expect(tester.takeException(), isNull);
  });
}
