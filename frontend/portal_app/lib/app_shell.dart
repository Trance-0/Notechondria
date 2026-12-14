part of notechondria_frontend;

/// Root application widget that configures theme state and launches the shell.
class NotechondriaApp extends StatefulWidget {
  const NotechondriaApp({
    super.key,
    this.client,
    this.initialIndex = 0,
    this.title = 'Notechondria',
    this.visibleIndices = const <int>[0, 1, 2, 4],
    this.localFolder,
  });

  final NotechondriaClient? client;
  final int initialIndex;
  final String title;
  final List<int> visibleIndices;

  /// Test seam (local folder design 2.7, 8.5): a controller over
  /// `MemoryFolderPlatform`. Production builds pass none.
  final LocalFolderController? localFolder;

  @override
  State<NotechondriaApp> createState() => _NotechondriaAppState();
}

class _NotechondriaAppState extends State<NotechondriaApp> {
  String _themePreset = 'teal';
  ThemeMode _themeMode = ThemeMode.system;

  /// Resolved app locale. `null` follows the device locale (the
  /// `system` setting); a non-null value is the user's explicit
  /// Language choice. Driven from `_localSettings['locale']` via
  /// `onLocaleChanged`, mirroring the theme plumbing.
  Locale? _locale;

  /// See editor_app/lib/app_shell.dart for the full write-up. Short
  /// version: constructing `HttpNotechondriaClient()` inline in
  /// `build()` made every `setState` (e.g. theme change) replace the
  /// client with a fresh one at the compile-time default URL, wiping
  /// the `_loadLocalState.updateBaseUrl(...)` that had pointed it at
  /// the user's saved API URL. Cache once here instead.
  ///
  /// The local folder controller is created first (design 2.5, 2.7): its
  /// `StorageModeClient` routes every request to the folder in folder
  /// mode and to the network otherwise. Every shell route and the note
  /// route share it.
  late final LocalFolderController _localFolder = widget.localFolder ??
      LocalFolderController.forApp('portal', log: _PortalFolder.log);
  late final NotechondriaClient _client = widget.client ??
      HttpNotechondriaClient(httpClient: _localFolder.httpClient);

  @override
  void initState() {
    super.initState();
    _PortalFolder.current = _localFolder;
    // The controller is shared by stacked routes. One callback keeps a
    // previous route up to date when Settings is popped.
    _localFolder.onExternalChange = () async {
      for (final key in _shells.toList()) {
        final shell = key.currentState;
        if (shell != null && shell.mounted && shell._hasFolderSession) {
          await shell._reloadFolderContents();
        }
      }
    };
  }

  @override
  void dispose() {
    if (identical(_PortalFolder.current, _localFolder)) {
      _PortalFolder.current = null;
    }
    _localFolder.onExternalChange = null;
    if (widget.localFolder == null) _localFolder.dispose();
    super.dispose();
  }

  void _handleThemeChanged(String preset, String mode) {
    setState(() {
      _themePreset = preset;
      _themeMode = _themeModeFromSetting(mode);
    });
  }

  void _handleLocaleChanged(String locale) {
    setState(() {
      _locale = resolveLocale(locale);
    });
  }

  @override
  Widget build(BuildContext context) {
    final seedColor = _themeSeed(_themePreset);
    return MaterialApp(
      title: widget.title,
      onGenerateTitle: (context) => AppLocalizations.of(context).appNamePortal,
      debugShowCheckedModeBanner: false,
      // Shared widgets localize via AppLocalizations. `_locale` is the
      // user's Language choice (null = follow device).
      locale: _locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      themeMode: _themeMode,
      theme: ThemeData(
        fontFamilyFallback: const ['Notechondria CJK'],
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFFAF8F1),
      ),
      darkTheme: ThemeData(
        fontFamilyFallback: const ['Notechondria CJK'],
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: Brightness.dark,
        ),
      ),
      onGenerateRoute: _generateRoute,
      onGenerateInitialRoutes: _generateInitialRoutes,
    );
  }

  // A cold note URL opens over a shell. Resolve the active shell only
  // after its session is restored, so private and folder deep links use
  // the same identity, reading library and API endpoint as the feed.
  final _shells = <GlobalKey<_AppShellState>>[];

  _AppShellState? _currentShell() =>
      _shells.reversed.map((key) => key.currentState).nonNulls.firstOrNull;

  Route<dynamic> _generateRoute(RouteSettings settings) {
    final name = settings.name ?? '/';
    final segments = Uri.parse(name)
        .pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList(growable: false);
    // `/note/<uuid>` — the routed note page, pushed on top of the shell.
    if (segments.length == 2 && segments.first == 'note') {
      final args = settings.arguments is Map
          ? Map<String, dynamic>.from(settings.arguments as Map)
          : const <String, dynamic>{};
      return MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => _NoteRoutePage(
          localFolder: _localFolder,
          noteUuid: segments[1],
          shell: _currentShell,
          preloaded: args['note'] is Map
              ? Map<String, dynamic>.from(args['note'] as Map)
              : null,
        ),
      );
    }
    // Tab / course-detail routes resolve to the shell.
    var tab = widget.initialIndex;
    var feedTab = KnowledgeTab.feed;
    String? courseSlug;
    String? moduleKey;
    if (segments.isNotEmpty) {
      switch (segments.first) {
        case 'notes':
          tab = 1;
          break;
        case 'courses':
          tab = 2;
          if (segments.length >= 2) {
            courseSlug = segments[1];
          }
          if (segments.length >= 4 && segments[2] == 'm') {
            moduleKey = segments[3];
          }
          break;
        case 'topics':
        case 'history':
        case 'bookmarks':
          tab = 0;
          feedTab = KnowledgeTab.values.byName(segments.first);
          break;
        case 'settings':
          tab = 4;
          break;
        default:
          tab = 0;
      }
    }
    final key = GlobalKey<_AppShellState>();
    final route = MaterialPageRoute<void>(
      settings: settings,
      builder: (_) => AppShell(
        key: key,
        client: _client,
        localFolder: _localFolder,
        onThemeChanged: _handleThemeChanged,
        onLocaleChanged: _handleLocaleChanged,
        initialIndex: tab,
        initialTab: feedTab,
        initialCourseSlug: courseSlug,
        initialModuleKey: moduleKey,
        appTitle: widget.title,
        visibleIndices: widget.visibleIndices,
      ),
    );
    _shells.add(key);
    route.completed.whenComplete(() => _shells.remove(key));
    return route;
  }

  List<Route<dynamic>> _generateInitialRoutes(String initialRoute) {
    final segments = Uri.parse(initialRoute)
        .pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList(growable: false);
    if (segments.length == 2 && segments.first == 'note') {
      // Cold-start note deep link: put the shell underneath so Back (and
      // the viewer's close button) lands inside the app, not on a blank
      // page.
      return <Route<dynamic>>[
        _generateRoute(const RouteSettings(name: '/')),
        _generateRoute(RouteSettings(name: initialRoute)),
      ];
    }
    return <Route<dynamic>>[_generateRoute(RouteSettings(name: initialRoute))];
  }
}

/// Main application shell that owns loading, navigation, and shared app state.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.client,
    this.onThemeChanged,
    this.onLocaleChanged,
    this.initialIndex = 0,
    this.initialTab = KnowledgeTab.feed,
    this.initialCourseSlug,
    this.initialModuleKey,
    this.appTitle = 'Notechondria',
    this.visibleIndices = const <int>[0, 1, 2, 4],
    this.localFolder,
  });

  final NotechondriaClient client;

  /// Owned by `_NotechondriaAppState` (local folder design 2.7).
  final LocalFolderController? localFolder;
  final void Function(String preset, String mode)? onThemeChanged;

  /// Called with the persisted `app_settings['locale']` value so the
  /// root `MaterialApp` can rebuild with the chosen locale.
  final void Function(String locale)? onLocaleChanged;
  final int initialIndex;

  final KnowledgeTab initialTab;

  /// Deep-link target from a `#/courses/<slug>` URL: after boot, the shell
  /// opens this course on the Course tab (best-effort — unknown slugs just
  /// land on the course list).
  final String? initialCourseSlug;

  /// Optional module deep link (`#/courses/<slug>/m/<key>`): once the
  /// course's notes load, the matching module opens.
  final String? initialModuleKey;
  final String appTitle;
  final List<int> visibleIndices;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell>
    with
        AppShellLogMixin<AppShell>,
        AppShellLocalPersistMixin<AppShell>,
        AppShellCourseHelpersMixin<AppShell>,
        AppShellDraftHelpersMixin<AppShell>,
        AppShellAuthActionsMixin<AppShell>,
        AppShellOAuthMixin<AppShell>,
        AppShellSessionMixin<AppShell> {
  @override
  final List<String> uiLogs = <String>[];
  @override
  final DebugLogController logController = DebugLogController();
  @override
  AuthClient get authClient => widget.client;
  @override
  String get logAppTag => 'Portal';
  @override
  LocalFolderController? get localFolder => widget.localFolder;

  /// Folder bookkeeping for `core/local_folder_connect.dart`.
  final _FolderSessionState _folderSession = _FolderSessionState();
  @override
  String? get token => _token;
  @override
  ValueNotifier<String> get splashStatus => _splashStatus;
  // AppShellLocalPersistMixin wiring.
  @override
  Map<String, dynamic> get localSettings => _localSettings;
  @override
  List<Map<String, dynamic>> get localDrafts => _localDrafts;
  @override
  List<Map<String, dynamic>> get localCourses => _localCourses;
  @override
  Map<String, dynamic> get localStats => _localStats;
  @override
  List<String> get persistedUiLogs => uiLogs;
  @override
  Future<void> saveLocalSettings(Map<String, dynamic> v) =>
      _LocalAppStore.saveSettings(v);
  @override
  Future<void> saveLocalDrafts(List<Map<String, dynamic>> v) =>
      _LocalAppStore.saveDrafts(v);
  @override
  Future<void> saveLocalCourses(List<Map<String, dynamic>> v) =>
      _LocalAppStore.saveCourses(v);
  @override
  Future<void> saveLocalStats(Map<String, dynamic> v) =>
      _LocalAppStore.saveStats(v);
  @override
  // Gated until `_loadLocalState` has merged the persisted history:
  // startup records logged before it must not overwrite that history.
  Future<void> saveLocalLogs(List<String> v) =>
      _localLogsLoaded ? _LocalAppStore.saveLogs(v) : Future<void>.value();
  // AppShellCourseHelpersMixin wiring (localCourses already provided
  // above for AppShellLocalPersistMixin).
  @override
  String? get currentUsername => _profile?['username']?.toString();
  // AppShellDraftHelpersMixin wiring.
  @override
  set localDrafts(List<Map<String, dynamic>> value) => _localDrafts = value;
  @override
  set localStats(Map<String, dynamic> value) => _localStats = value;
  @override
  Map<String, dynamic> decodeNoteMetadata(String raw) =>
      _decodeNoteMetadata(raw);
  @override
  Map<String, dynamic> buildLocalDraft({
    required String title,
    required String content,
    String description = '',
    String editorMode = 'P',
    String? clientDraftId,
    String? createdAt,
    int? id,
    String metadataJson = '{}',
  }) =>
      _buildLocalDraft(
        title: title,
        content: content,
        description: description,
        editorMode: editorMode,
        clientDraftId: clientDraftId,
        createdAt: createdAt,
        id: id,
        metadataJson: metadataJson,
      );
  // AppShellSessionMixin wiring. 0.1.182: the portal now persists the
  // session like the editor — previously every page reload signed the
  // user out (token was memory-only), which surfaced as "logged in but
  // no login info shown / no subscribed courses / no course filter".
  @override
  Future<void> persistSession(String token, Map<String, dynamic> user) =>
      _LocalAppStore.saveSession(token, user);
  @override
  Future<void> clearPersistedSession() => _LocalAppStore.clearSession();
  @override
  set token(String? value) => _token = value;
  @override
  Map<String, dynamic>? get profile => _profile;
  @override
  set profile(Map<String, dynamic>? value) => _profile = value;
  @override
  Map<String, dynamic>? get settings => _settings;
  @override
  set settings(Map<String, dynamic>? value) => _settings = value;
  @override
  List<Map<String, dynamic>> get deletedNotes => _deletedNotes;
  @override
  set deletedNotes(List<Map<String, dynamic>> value) => _deletedNotes = value;
  @override
  Map<String, dynamic> currentAppSettingsPayload({
    String? themePreset,
    String? themeMode,
    String? apiBaseUrl,
  }) =>
      _currentAppSettingsPayload(
        themePreset: themePreset,
        themeMode: themeMode,
        apiBaseUrl: apiBaseUrl,
      );
  @override
  Future<void> applyLocalAppSettings(
    Map<String, dynamic> settings, {
    bool persist = true,
  }) =>
      _applyLocalAppSettings(settings, persist: persist);
  @override
  Future<void> loadInitialData() => _loadInitialData();
  @override
  Future<void> syncAllLocalCourses() => _syncAllLocalCourses();
  @override
  Future<void> syncAllLocalDrafts() => _syncAllLocalDrafts();
  @override
  void clearAppSpecificSessionFields() => _clearFolderSessionFields();

  // Session metadata hooks default to no-ops post-Casdoor cutover —
  // session lifecycle lives on the Casdoor side now.

  int _selectedIndex = 0;
  bool _isLoading = true;
  bool _showSplash = true;
  String? _errorMessage;
  String? _sessionRestoreError;

  /// Cause of a startup step that threw; while set, `build` shows the
  /// shared `StartupFailureView` instead of the shell.
  String? _startupFailure;
  String? _token;
  Map<String, dynamic>? _profile;
  Map<String, dynamic>? _settings;
  // True once /auth/casdoor/config/ has confirmed CASDOOR_* env vars
  // are set on the backend. Probed once on _loadInitialData; drives
  // whether `_SettingsPage`'s AuthHub renders the Casdoor SSO button.
  bool _casdoorConfigured = false;

  /// Casdoor org-login URL derived from the `endpoint` + `organization`
  /// fields returned by `/api/v1/auth/casdoor/config/`. Threads through
  /// to `_SettingsPage` -> `AuthHub` so the signed-out card can render
  /// the "Login via third party" + "Sign up via Casdoor" CTAs.
  String? _casdoorOrgLoginUrl;
  Map<String, dynamic>? _frontPage;
  List<Map<String, dynamic>> _courses = const [];
  List<Map<String, dynamic>> _localCourses = const [];
  List<Map<String, dynamic>> _courseNotes = const [];
  // Lazy course-notes paging (0.1.185): first page loads with the course,
  // further pages stream in on scroll. `_courseNotesLoading` gates the
  // course view behind a progress bar so stale/placeholder content never
  // renders before real data.
  bool _courseNotesLoading = false;
  bool _courseNotesHasMore = false;
  int _courseNotesOffset = 0;
  bool _courseNotesLoadingMore = false;
  final _discover = _PortalFeed(scope: 'all');
  final _mine = _PortalFeed(scope: 'personal');
  late KnowledgeTab _activeTab = widget.initialTab;
  final _readerReady = Completer<void>();
  bool _composing = false;
  String _pendingPost = '';
  int _loadGeneration = 0;
  int _courseGeneration = 0;
  bool _courseOpen = false;
  List<Map<String, dynamic>> _localDrafts = const [];
  List<Map<String, dynamic>> _deletedNotes = const [];
  // Client-side recycle bin; see editor_app for the contract.
  List<Map<String, dynamic>> _localTrashedDrafts = const [];
  List<Map<String, dynamic>> _localTrashedCourses = const [];
  Map<String, dynamic>? _selectedCourse;
  Map<String, dynamic>? _selectedNote;
  Map<String, dynamic> _localSettings = _LocalAppStore.defaultSettings();
  Map<String, dynamic> _localStats = _LocalAppStore.defaultStats();
  Map<String, dynamic> _localCache = _LocalAppStore.defaultCache();
  bool _coursePanelExpanded = true;
  bool _whatsNewPromptShown = false;
  Timer? _splashTimer;

  /// True once `_loadLocalState` merged the persisted debug log (0.1.199).
  bool _localLogsLoaded = false;

  /// Result of the startup handshake (`core/bootstrap.dart`); null when it
  /// was skipped or startup failed first. Version-banner probes during
  /// startup and in the minute after it (the banner is rebuilt when the
  /// splash closes) reuse it instead of sending another handshake.
  final Completer<HandshakeResult?> _startupHandshake =
      Completer<HandshakeResult?>();
  DateTime? _startupHandshakeReuseUntil;
  final ValueNotifier<String> _splashStatus =
      ValueNotifier<String>('Starting portal');
  HttpNotechondriaClient? get _httpClient =>
      widget.client is HttpNotechondriaClient
          ? widget.client as HttpNotechondriaClient
          : null;

  static const _tabs = {
    0: (Icons.explore_outlined, '/'),
    1: (Icons.menu_book_outlined, '/notes'),
    2: (Icons.school_outlined, '/courses'),
    4: (Icons.settings_outlined, '/settings'),
  };

  String _navTitle(AppLocalizations l10n, int index) => switch (index) {
        0 => l10n.navFrontPage,
        1 => l10n.navLearner,
        2 => l10n.navCourse,
        _ => l10n.navSettings,
      };

  List<int> get _visibleIndices {
    final visible = widget.visibleIndices.where(_tabs.containsKey).toSet();
    return (visible.isEmpty ? _tabs.keys : visible).toList(growable: false);
  }

  void _syncTabUrl() {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final path = _selectedIndex == 0 && _activeTab != KnowledgeTab.feed
        ? '/${_activeTab.name}'
        : _tabs[_selectedIndex]!.$2;
    url_strategy.replaceBrowserPath(path);
  }

  void _selectActualIndex(int index) {
    setState(() {
      if (index == 0 && _selectedIndex == 0) _activeTab = KnowledgeTab.feed;
      if (index == 2) _courseOpen = false;
      _selectedIndex = index;
    });
    _syncTabUrl();
    if (index == 0 || index == 1) {
      final feed = index == 0 ? _discover : _mine;
      if (!feed.loaded && !feed.loading) unawaited(_loadFeed(feed));
    }
  }

  @override
  void initState() {
    super.initState();
    _selectedIndex = _visibleIndices.contains(widget.initialIndex)
        ? widget.initialIndex
        : _visibleIndices.first;
    // Route the HTTP client's per-request DEBUG logs into the shared
    // DebugLogController so every request/response pair is visible in
    // the Debug log card.
    _httpClient?.setLogger((level, source, message) {
      if (!mounted) return;
      log(level: level, source: source, message: message);
    });
    _attachLocalFolder();
    _bootstrapApp();
  }

  // `_bootstrapApp`, `_restoreSession`, the keep-offline choice, the
  // course deep link, and the startup recovery actions live in
  // `core/bootstrap.dart`.

  // ---------------------------------------------------------------------------
  // OAuth helpers
  // ---------------------------------------------------------------------------

  @override
  void dispose() {
    _detachLocalFolder();
    _splashTimer?.cancel();
    _splashStatus.dispose();
    logController.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _localNotesForCourse(Map<String, dynamic> course) {
    final localId = (course['id'] as num?)?.toInt();
    final syncedId = (course['synced_course_id'] as num?)?.toInt();
    return _localDrafts
        .where((draft) {
          final metadata =
              _decodeNoteMetadata(draft['metadata_json']?.toString() ?? '{}');
          final courseId = (metadata['course_id'] as num?)?.toInt() ??
              (draft['course_id'] as num?)?.toInt();
          return courseId == localId ||
              (syncedId != null && courseId == syncedId);
        })
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final startupFailure = _startupFailure;
    if (startupFailure != null) {
      return StartupFailureView(
        source: 'Portal.Startup/bootstrap',
        cause: startupFailure,
        onRetry: _retryBootstrap,
        onContinue: _continueAfterBootstrapFailure,
      );
    }
    final scaffold = _withFolderBanner(_folderGateView() ??
        LayoutBuilder(
          builder: (context, constraints) {
            final isWideLayout = constraints.maxWidth >= 960;
            if (isWideLayout) {
              return _buildWideScaffold(context);
            }
            return _buildCompactScaffold(context);
          },
        ));
    if (_showSplash) {
      // A user-chosen startup image (Preferences → Startup image; local
      // upload or remote URL) replaces the default reactor splash. It
      // spans the screen with a fixed aspect ratio (BoxFit.cover).
      final splashLocal =
          _localSettings['splash_image_local']?.toString() ?? '';
      final splashUrl = inFolderMode
          ? ''
          : _localSettings['splash_image_url']?.toString() ?? '';
      final useCustomSplash = splashLocal.isNotEmpty || splashUrl.isNotEmpty;
      return Stack(
        children: [
          scaffold,
          Positioned.fill(
            child: useCustomSplash
                ? _CustomSplashOverlay(
                    appTitle: l10n.appNamePortal,
                    appVersion: _kAppVersion,
                    localImageUrl: splashLocal,
                    remoteImageUrl: splashUrl,
                    loadingStatus: _splashStatus,
                    onFinished: () {
                      setState(() {
                        _showSplash = false;
                        if (_isLoading) _isLoading = false;
                      });
                    },
                  )
                : SplashScreen(
                    appTitle: l10n.appNamePortal,
                    appVersion: _kAppVersion,
                    loadingStatus: _splashStatus,
                    apiBaseUrl: _localSettings['api_base_url']?.toString(),
                    onFinished: () {
                      setState(() {
                        _showSplash = false;
                        if (_isLoading) _isLoading = false;
                      });
                    },
                  ),
          ),
        ],
      );
    }
    return scaffold;
  }

  Widget _buildCompactScaffold(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final visible = _visibleIndices;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 52,
        titleSpacing: 16,
        title: Text(
          _selectedIndex == 0
              ? l10n.appNamePortal
              : _navTitle(l10n, _selectedIndex),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
        ),
        actions: [
          if (_selectedIndex == 0 || _selectedIndex == 1) ...[
            IconButton(
              tooltip: l10n.feedImportMarkdown,
              icon: const Icon(Icons.file_upload_outlined),
              onPressed: _importMarkdownNote,
            ),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: IconButton.filled(
                key: const Key('learner-add-note-fab'),
                tooltip: l10n.feedComposerCreate,
                onPressed: _composing ? null : _composeNote,
                icon: Icon(Icons.edit_outlined,
                    color: Theme.of(context).colorScheme.onPrimary),
              ),
            ),
          ],
        ],
      ),
      body: SafeArea(
          top: false, bottom: visible.length == 1, child: _buildBody()),
      bottomNavigationBar:
          visible.length < 2 || MediaQuery.viewInsetsOf(context).bottom > 0
              ? null
              : NavigationBar(
                  height: 64,
                  labelBehavior: MediaQuery.sizeOf(context).width < 350 ||
                          MediaQuery.textScalerOf(context).scale(12) > 16
                      ? NavigationDestinationLabelBehavior.onlyShowSelected
                      : NavigationDestinationLabelBehavior.alwaysShow,
                  selectedIndex: visible.indexOf(_selectedIndex),
                  onDestinationSelected: (index) =>
                      _selectActualIndex(visible[index]),
                  destinations: [
                    for (final index in visible)
                      NavigationDestination(
                        icon: Icon(_tabs[index]!.$1),
                        label: _navTitle(l10n, index),
                      ),
                  ],
                ),
    );
  }

  Widget _buildWideScaffold(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final subscribedCourses =
        _courses.where((course) => course['is_subscribed'] == true).toList();
    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            Container(
              width: 240,
              decoration: BoxDecoration(
                color: colorScheme.surface,
                border: Border(
                  right: BorderSide(color: colorScheme.outlineVariant),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.appNamePortal,
                          style: Theme.of(context)
                              .textTheme
                              .headlineSmall
                              ?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                      ],
                    ),
                  ),
                  if (_visibleIndices.contains(1)) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 8),
                      child: FilledButton.icon(
                        key: const Key('learner-add-note-fab'),
                        icon: const Icon(Icons.edit_outlined),
                        label: Text(l10n.feedComposerCreate),
                        onPressed: _composing ? null : _composeNote,
                      ),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.file_upload_outlined),
                      label: Text(l10n.feedImportMarkdown),
                      onPressed: _importMarkdownNote,
                    ),
                  ],
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Column(
                        children: [
                          for (final index
                              in _visibleIndices.where((index) => index != 4))
                            SidebarItem(
                              icon: _tabs[index]!.$1,
                              label: _navTitle(l10n, index),
                              selected: _selectedIndex == index,
                              onTap: () => _selectActualIndex(index),
                            ),
                          if (subscribedCourses.isNotEmpty &&
                              _visibleIndices.contains(2)) ...[
                            const SizedBox(height: 12),
                            Flexible(
                              child: WideCourseSidebarSection(
                                expanded: _coursePanelExpanded,
                                courses: subscribedCourses,
                                selectedCourseId:
                                    (_selectedCourse?['id'] as num?)?.toInt(),
                                onToggleExpanded: () {
                                  setState(() {
                                    _coursePanelExpanded =
                                        !_coursePanelExpanded;
                                  });
                                },
                                onSelectCourse: (course) {
                                  setState(() {
                                    _selectedIndex = 2;
                                  });
                                  _selectCourse(course);
                                },
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (_visibleIndices.contains(4))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                      child: SidebarItem(
                        icon: Icons.settings_outlined,
                        label: l10n.navSettings,
                        selected: _selectedIndex == 4,
                        onTap: () => _selectActualIndex(4),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_selectedIndex == 4)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                      child: Text(
                        _navTitle(l10n, _selectedIndex),
                        style:
                            Theme.of(context).textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                      ),
                    ),
                  Expanded(child: _buildBody()),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        VersionUpdateBanner(
          frontendVersion: _kAppVersion,
          probe: _probeBackendVersion,
        ),
        // Never under the splash: one loading surface at a time.
        if (_isLoading &&
            !_showSplash &&
            !_discover.loading &&
            !_mine.loading &&
            !_courseNotesLoading)
          const LinearProgressIndicator(minHeight: 2),
        if (_errorMessage != null)
          LoadErrorBanner(
            message: _errorMessage!,
            source: 'Portal.Startup/initial_data',
            onWorkOffline:
                !inFolderMode && _localSettings['offline_mode'] != true
                    ? _workOffline
                    : null,
            onRetry: _retryStartup,
            onDismiss: () => setState(() => _errorMessage = null),
          ),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 140),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            child: KeyedSubtree(
              key: ValueKey<int>(_selectedIndex),
              child: _buildPage(),
            ),
          ),
        ),
      ],
    );
  }
}
