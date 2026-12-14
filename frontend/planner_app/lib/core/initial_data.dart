part of notechondria_frontend;

/// Cold-boot + post-auth data loading orchestrator.
extension _AppShellInitialDataX on _AppShellState {
  Future<void> _loadInitialData() async {
    _isLoading = true;
    _errorMessage = null;
    refreshState();
    final generation = ++_loadGeneration;
    final token = _token;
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

    bool current() =>
        mounted && generation == _loadGeneration && _token == token;
    if (!_offline) {
      if (!inFolderMode && !_signedIn) unawaited(_probeCasdoor(generation));
      Future<void> load(String name, Future<void> Function() fetch) async {
        try {
          await timed('Planner.Startup/initial_data.$name', fetch);
        } catch (error) {
          errors.add(error);
        }
      }

      // Fetch independent lists together. Course detail stays lazy.
      await Future.wait([
        load('getCourses', () async {
          final courses = await widget.client.getCourses(token: token);
          if (!current()) return;
          _courses = courses.map(decorateRemoteCourse).toList(growable: false);
          if (token == null) await _persistLocalCache();
        }),
        load('listNotes', () => _fetchNotePage(reset: true)),
        if (token != null)
          load('getDeletedNotes', () async {
            final deleted = await widget.client.getDeletedNotes(token);
            if (current()) _deletedNotes = deleted;
          }),
      ]);
    }
    if (!current()) return;
    // A single transient rejection should not end a new session.
    final rejected = _signedIn &&
        !inFolderMode &&
        errors.where(isSessionRejected).length >= 2;
    if (rejected) {
      _token = null;
      _profile = null;
      _settings = null;
      _deletedNotes = const [];
      clearAppSpecificSessionFields();
    }
    // Preserve the original timeout and startup step for the localized
    // load banner and its copyable details.
    final error = errors.firstOrNull;
    _errorMessage = switch (error) {
      null => null,
      BackendStartupTimeout() => redactLogText(error.toString()),
      _ => describeRequestFailure(error),
    };
    _isLoading = false;
    _showSplash = false;
    _splashTimer?.cancel();
    refreshState();
    final source = _offline
        ? 'Local'
        : inFolderMode
            ? 'Folder'
            : 'Cloud';
    log(
      source: 'Planner.Startup/initial_data',
      level: errors.isEmpty ? DebugLogLevel.info : DebugLogLevel.warning,
      message: errors.isEmpty
          ? '$source data loaded: Planner.Startup/initial_data — '
              '${_courses.length} courses, ${_learnerNotes.length} notes.'
          : rejected
              ? 'Signed out: Planner.Session/reject — the session expired or was revoked. Please sign in again.'
              : 'Initial load used offline fallback: Planner.Startup/initial_data — $_errorMessage.',
    );
    if (errors.isEmpty && !_offline && !_maybeShowOnboarding()) {
      unawaited(runOutsideStartupBudget(_maybeShowWhatsNew));
      _maybeShowInstallBanner();
    }
  }

  Future<void> _probeCasdoor(int generation) async {
    try {
      final config = await widget.client.getCasdoorConfig();
      final configured = config['configured'] == true;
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
          generation == _loadGeneration &&
          (configured != _casdoorConfigured ||
              orgLoginUrl != _casdoorOrgLoginUrl)) {
        _casdoorConfigured = configured;
        _casdoorOrgLoginUrl = orgLoginUrl;
        refreshState();
      }
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      final baseUrl = _httpClient?.baseUrl ?? '<unresolved>';
      final probedUrl = baseUrl.endsWith('/')
          ? '${baseUrl}auth/casdoor/config/'
          : '$baseUrl/auth/casdoor/config/';
      log(
        level: DebugLogLevel.warning,
        source: 'Planner.Auth/casdoor.config.probe',
        message: 'Casdoor SSO surface unavailable: '
            'Planner.Auth/casdoor.config.probe — '
            '${describeRequestFailure(error)} '
            '(probed ${redactLogText(probedUrl)}).',
      );
    }
  }
}
