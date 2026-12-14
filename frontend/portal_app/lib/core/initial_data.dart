part of notechondria_frontend;

/// Initial data orchestrator.
extension _AppShellInitialDataX on _AppShellState {
  // Preserve the request budget and source for the localized Retry banner.
  String _loadFailure(Object error) => error is BackendStartupTimeout
      ? error.toString()
      : describeRequestFailure(error);

  Future<void> _loadInitialData() async {
    _isLoading = true;
    _errorMessage = null;
    refreshState();
    final errors = <Object>[];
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

    final generation = ++_loadGeneration;
    final token = _token;
    bool stale() =>
        !mounted || generation != _loadGeneration || token != _token;
    if (_offline) {
      _isLoading = false;
      _showSplash = false;
      refreshState();
      return;
    }
    var updatedCache = false;

    // Phase-3 Casdoor probe — fire-and-forget. Drives the SSO pill
    // visibility on the AuthHub; failures fall through to the
    // legacy Google / GitHub buttons. See
    // docs/integrations/casdoor-migration.md.
    if (!inFolderMode) {
      unawaited(runOutsideStartupBudget(() async {
        try {
          final config = await widget.client.getCasdoorConfig();
          final configured = config['configured'] == true;
          // Derive the Casdoor login URL from the same payload so
          // AuthHub's "Sign up via Casdoor" CTA can navigate the
          // browser to the hosted org-themed login page at
          // `${endpoint}/login/${organization}`. Prefer the backend's
          // `signin_url` when present so the URL stays in lockstep
          // with the backend's view; the local synthesis is only a
          // fallback for very old backend images that pre-date the
          // `signin_url` field.
          final endpoint = (config['endpoint']?.toString() ?? '')
              .replaceAll(RegExp(r'/+$'), '');
          final orgName = config['organization']?.toString() ?? '';
          final backendSigninUrl = config['signin_url']?.toString() ?? '';
          final orgLoginUrl = !configured
              ? null
              : (backendSigninUrl.isNotEmpty
                  ? backendSigninUrl
                  : (endpoint.isNotEmpty && orgName.isNotEmpty
                      ? '$endpoint/login/$orgName'
                      : null));
          if (!stale() &&
              (configured != _casdoorConfigured ||
                  orgLoginUrl != _casdoorOrgLoginUrl)) {
            _casdoorConfigured = configured;
            _casdoorOrgLoginUrl = orgLoginUrl;
            refreshState();
          }
        } catch (error) {
          log(
            level: DebugLogLevel.warning,
            source: 'Portal.Auth/casdoor.config.probe',
            message: 'Casdoor SSO surface unavailable: '
                'Portal.Auth/casdoor.config.probe — '
                '${describeRequestFailure(error)}.',
          );
        }
      }));
    }

    // Keep the initial pass small. Course details are paged on demand.
    // Signing in and disconnecting can both race a request in flight.
    try {
      final payload = await timed(
        'Portal.Startup/initial_data.getFrontPage',
        () => widget.client.getFrontPage(token: token),
      );
      if (stale()) return;
      _frontPage = {
        for (final key in [
          'default_course',
          'carousel_courses',
          'recent_notes',
          'recommended_notes'
        ])
          if (payload.containsKey(key)) key: payload[key],
      };
      updatedCache = true;
    } catch (error) {
      errors.add(error);
    }
    if (stale()) return;
    try {
      final rows = await timed(
        'Portal.Startup/initial_data.getCourses',
        () => widget.client.getCourses(token: token),
      );
      if (stale()) return;
      _courses = rows.map(decorateRemoteCourse).toList(growable: false);
      final currentId = _courseOpen ? (_selectedCourse?['id']) : null;
      final visibleLocal = _showDeviceContent ? _localCourses : const <Map<String, dynamic>>[];
      _selectedCourse = [...visibleLocal, ..._courses]
          .where((course) => currentId != null && currentId == course['id'])
          .firstOrNull ?? _chooseDefaultCourse(
        remoteCourses: _courses,
        localCourses: visibleLocal,
        frontPage: _frontPage,
      );
      updatedCache = true;
    } catch (error) {
      errors.add(error);
    }
    if (stale()) return;
    if (_selectedIndex == 0 || _selectedIndex == 1) {
      await _loadFeed(_selectedIndex == 0 ? _discover : _mine, errors: errors);
    }
    if (stale()) return;
    if (token != null && token.isNotEmpty) {
      try {
        final rows = await timed(
          'Portal.Startup/initial_data.getDeletedNotes',
          () => widget.client.getDeletedNotes(token),
        );
        if (stale()) return;
        _deletedNotes = rows;
      } catch (error) {
        errors.add(error);
      }
    }
    if (stale()) return;

    // One rejected endpoint can be transient. Preserve the two independent
    // rejection threshold and never treat a folder fault as an auth error.
    final rejected = !inFolderMode &&
        token != null &&
        errors.where(isSessionRejected).length >= 2;
    if (rejected) {
      _token = null;
      _profile = null;
      _settings = null;
      _deletedNotes = const [];
      _clearFolderSessionFields();
      await clearPersistedSession();
    }
    _errorMessage = errors.isNotEmpty
        ? _loadFailure(errors.first)
        : (_token == null ? _sessionRestoreError : null);
    _isLoading = false;
    _showSplash = false;
    if (!mounted) return;
    refreshState();
    if (updatedCache && !rejected) await _persistLocalCache();
    if (!mounted) return;
    log(
      source: 'Portal.Startup/initial_data',
      level: errors.isEmpty ? DebugLogLevel.info : DebugLogLevel.warning,
      message: errors.isEmpty
          ? 'Library loaded: Portal.Startup/initial_data — '
              '${_courses.length} courses from ${inFolderMode ? 'the folder' : 'the cloud'}.'
          : rejected
              ? 'Signed out: Portal.Session/reject — the server rejected '
                  'multiple requests. Please sign in again.'
              : 'Some content unavailable: Portal.Startup/initial_data — ${_loadFailure(errors.first)}.',
    );
    if (!rejected &&
        ModalRoute.of(context)?.isCurrent == true &&
        !_maybeShowOnboarding()) {
      unawaited(runOutsideStartupBudget(_maybeShowWhatsNew));
      _maybeShowInstallBanner();
    }
  }
}
