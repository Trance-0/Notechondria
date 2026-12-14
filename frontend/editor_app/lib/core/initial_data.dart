part of notechondria_frontend;

/// Load the library for the active storage mode. Each note page already
/// contains the card summaries, including for a selected category.
extension _AppShellInitialDataX on _AppShellState {
  Future<void> _loadInitialData() async {
    _isLoading = true;
    _errorMessage = null;
    _listGeneration++;
    _isLoadingMoreNotes = false;
    refreshState();
    final errors = <String>[];
    _httpClient?.updateBaseUrl(
      _localSettings['api_base_url']?.toString() ?? _defaultApiBaseUrl(),
    );
    widget.onThemeChanged?.call(
      _localSettings['theme_preset']?.toString() ?? 'teal',
      _localSettings['theme_mode']?.toString() ?? 'S',
    );
    widget.onLocaleChanged?.call(
      _localSettings['locale']?.toString() ?? 'system',
    );

    var courses = List<Map<String, dynamic>>.from(_courses);
    var learnerNotes = List<Map<String, dynamic>>.from(_learnerNotes);
    var deletedNotes = List<Map<String, dynamic>>.from(_deletedNotes);
    Map<String, dynamic> notePage = {
      'results': learnerNotes,
      'has_more': _hasMoreLearnerNotes,
    };
    var updatedCache = false;

    if (!inFolderMode && !_offline) {
      unawaited(
        runOutsideStartupBudget(() async {
          try {
            final config = await widget.client.getCasdoorConfig();
            final configured = config['configured'] == true;
            // The login URL backs the "Sign up via Casdoor" link in the
            // signed-out account card. Casdoor's hosted org-themed login
            // page lives at `${endpoint}/login/${organization}` —
            // env-driven on the backend (`CASDOOR_ENDPOINT`,
            // `CASDOOR_ORG_NAME`), no client-side hard-coding. Prefer
            // `signin_url` from the backend response when present so the
            // URL stays in lockstep with the backend's view; the local
            // synthesis is only a fallback for very old backend images
            // that pre-date the `signin_url` field.
            final endpoint = (config['endpoint']?.toString() ?? '').replaceAll(
              RegExp(r'/+$'),
              '',
            );
            final orgName = config['organization']?.toString() ?? '';
            final backendSigninUrl = config['signin_url']?.toString() ?? '';
            final orgLoginUrl = !configured
                ? null
                : (backendSigninUrl.isNotEmpty
                    ? backendSigninUrl
                    : (endpoint.isNotEmpty && orgName.isNotEmpty
                        ? '$endpoint/login/$orgName'
                        : null));
            if (mounted &&
                (configured != _casdoorConfigured ||
                    orgLoginUrl != _casdoorOrgLoginUrl)) {
              _casdoorConfigured = configured;
              _casdoorOrgLoginUrl = orgLoginUrl;
              refreshState();
            }
          } catch (error) {
            // 0.1.104: surface the failure as a debug-log line instead
            // of a silent swallow. The previous catch-all hid stale-
            // deploy bugs (e.g. backend running pre-0.1.96 returns 404
            // on /auth/casdoor/config/) — the SSO pill silently failed
            // to appear with no breadcrumb in the UI debug log. Logged
            // at warning so the operator can grep without flagging
            // shadow-mode setups (which return `{configured: false}` as
            // a 200 response, not an exception).
            // 0.1.101: include the resolved request URL in the log line
            // so the operator can tell which backend host returned 404.
            // Without it the bare "API route not found" was useless —
            // the same string appears whether you're hitting prod, a
            // stale Render deploy, or `localhost` with the wrong port.
            final baseUrl = _httpClient?.baseUrl ?? '<unresolved>';
            final probedUrl = baseUrl.endsWith('/')
                ? '${baseUrl}auth/casdoor/config/'
                : '$baseUrl/auth/casdoor/config/';
            log(
              level: DebugLogLevel.warning,
              source: 'Editor.Auth/casdoor.config.probe',
              message: 'Casdoor SSO surface unavailable: '
                  'Editor.Auth/casdoor.config.probe — '
                  '${describeRequestFailure(error)} '
                  '(probed $probedUrl).',
            );
          }
        }),
      );
    }

    // Folder mode ignores offline_mode (local folder 2.7): the folder is
    // read in the page, so skipping it would only hide local data.
    if (_offline) {
      _learnerNotes = const [];
      _hasMoreLearnerNotes = false;
      _learnerNotesOffset = 0;
      _errorMessage = null;
      _isLoading = false;
      _showSplash = false;
      refreshState();
      log(
        source: 'Editor.Startup/initial_data',
        level: DebugLogLevel.info,
        message: 'Cloud data not requested: Editor.Startup/initial_data '
            '\u2014 offline mode is on; rendered from local cache.',
      );
      return;
    }

    _splashStatus.value = 'Loading categories: Editor.Startup/initial_data';
    try {
      courses = (await timed(
        'Editor.Startup/initial_data.getCourses',
        () => widget.client.getCourses(token: _token),
      ))
          .map(decorateRemoteCourse)
          .toList(growable: false);
      updatedCache = true;
    } catch (error) {
      errors
          .add(redactLogText(error.toString().replaceFirst('Exception: ', '')));
    }

    Map<String, dynamic>? selectedCourse;
    if (_uncategorizedSelected) {
      selectedCourse = buildUncategorizedFolder();
    } else if (_selectedCategoryId != null) {
      selectedCourse = [
        ..._localCourses,
        ...courses,
      ].where((entry) => entry['id'] == _selectedCategoryId).firstOrNull;
      if (selectedCourse == null) _selectedCategoryId = null;
    }
    _selectedCourse = selectedCourse;
    if (_token != null && _token!.isNotEmpty) {
      try {
        deletedNotes = await widget.client.getDeletedNotes(_token!);
      } catch (error) {
        errors.add(
            redactLogText(error.toString().replaceFirst('Exception: ', '')));
      }
    } else {
      deletedNotes = const [];
    }
    _splashStatus.value =
        'Loading notes: Editor.Startup/initial_data';
    final isAuthd = _token != null && _token!.isNotEmpty;
    // #30 (reopen): anonymous / offline users land on the Inbox — their
    // local drafts plus the intro note — NOT the platform's public
    // discovery feed. Public notes stay one click away via "All notes".
    if (!isAuthd && !isLocalCourse(_selectedCourse)) {
      _uncategorizedSelected = true;
      selectedCourse = buildUncategorizedFolder();
      _selectedCategoryId = null;
    }
    final scope = _scope;
    // Skip the cloud fetch for the frontend-only 'local' scope AND for
    // the anonymous Inbox default: an unauthenticated user has no cloud
    // identity, so there is nothing to list, and pulling the public feed
    // here is exactly what made Inbox show public notes (#30 reopen).
    final anonymousInbox = !isAuthd && _uncategorizedSelected;
    if (anonymousInbox || scope == 'local') {
      learnerNotes = const [];
      notePage = {'has_more': false};
    }
    if (scope != 'local' && !anonymousInbox) {
      try {
        notePage = await timed(
          'Editor.Startup/initial_data.listNotes',
          () => widget.client.listNotes(
            token: isAuthd ? _token : null,
            limit: 20,
            offset: 0,
            scope: scope,
            courseId: _selectedCategoryId,
            uncategorizedOnly: _uncategorizedSelected,
            query: _learnerSearchQuery,
          ),
        );
        learnerNotes = (notePage['results'] as List<dynamic>? ?? const [])
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList(growable: false);
      } catch (error) {
        errors.add(
            redactLogText(error.toString().replaceFirst('Exception: ', '')));
      }
    }

    // Detect a rejected DRF token (revoked server-side, or signed by a
    // different SECRET_KEY after a deploy) and clear the local session
    // so the user sees the auth UI instead of silently dropping into
    // offline mode with a stale identity.
    //
    // Threshold: require AT LEAST TWO authenticated endpoints to fail
    // with a 401-shaped error before we nuke the session. A single
    // flaky 401 (rate limit / server glitch / post-login race where
    // one endpoint lags the token commit) used to wipe a freshly-issued
    // session and kick the user back to the login dialog.
    final authFailureCount = errors.where((message) {
      final lower = message.toLowerCase();
      return lower.contains('invalid token') ||
          lower.contains('authentication credentials were not provided') ||
          lower.contains('token_not_valid') ||
          lower.contains('session rejected:');
    }).length;
    final sessionRejected = !inFolderMode && _signedIn && authFailureCount >= 2;
    if (sessionRejected) {
      await _LocalAppStore.clearSession();
    }

    if (sessionRejected) {
      _token = null;
      _profile = null;
      _settings = null;
      learnerNotes = const [];
      deletedNotes = const [];
      _selectedCategoryId = null;
      _uncategorizedSelected = true;
      selectedCourse = buildUncategorizedFolder();
      courses = const [];
    }
    _courses = courses;
    _selectedCourse = selectedCourse;
    _learnerNotes = learnerNotes;
    _deletedNotes = deletedNotes;
    _hasMoreLearnerNotes = notePage['has_more'] == true;
    _learnerNotesOffset = learnerNotes.length;
    _errorMessage = errors.isEmpty
        ? (_signedIn || inFolderMode ? null : _sessionRestoreWarning)
        : errors.first;
    _isLoading = false;
    _showSplash = false;
    refreshState();
    if (updatedCache) {
      await _persistLocalCache();
    }
    log(
      source: 'Editor.Startup/initial_data',
      level: errors.isEmpty ? DebugLogLevel.info : DebugLogLevel.warning,
      message: errors.isEmpty
          ? '${inFolderMode ? "Folder" : "Cloud"} data loaded: Editor.Startup/initial_data \u2014 '
              '${courses.length} categories, ${learnerNotes.length} notes.'
          : sessionRejected
              ? 'Signed out: Editor.Session/reject \u2014 at least two '
                  'authenticated requests were rejected (expired or revoked '
                  'session). Please sign in again.'
              : 'Initial load used offline fallback: '
                  'Editor.Startup/initial_data \u2014 ${errors.first}.',
    );
    if (!sessionRejected && errors.isEmpty && !inFolderMode) {
      unawaited(runOutsideStartupBudget(_autoMigrateLegacyInbox));
    }
    if (!sessionRejected && _parseNoteUuidFromUrl() == null) {
      if (!_maybeShowOnboarding()) {
        unawaited(runOutsideStartupBudget(_maybeShowWhatsNew));
        _maybeShowInstallBanner();
      }
    }
  }
}
