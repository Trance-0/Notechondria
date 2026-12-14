part of notechondria_frontend;

/// Root application widget that configures theme state and launches the shell.
class NotechondriaApp extends StatefulWidget {
  const NotechondriaApp({
    super.key,
    this.client,
    this.initialIndex = 0,
    this.title = 'Notechondria',
    this.visibleIndices = const <int>[0, 1, 3],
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
  /// `build()` makes every `setState` (e.g. theme change) replace the
  /// client with a fresh one at the compile-time default URL, wiping
  /// the `_loadLocalState.updateBaseUrl(...)` that had pointed it at
  /// the user's saved API URL. Cache once here instead.
  ///
  /// The local folder controller is created first (design 2.5, 2.7): its
  /// `StorageModeClient` routes every request to the folder in folder
  /// mode and to the network otherwise.
  late final LocalFolderController _localFolder = widget.localFolder ??
      LocalFolderController.forApp('planner', log: _PlannerFolder.log);
  late final NotechondriaClient _client = widget.client ??
      HttpNotechondriaClient(httpClient: _localFolder.httpClient);

  @override
  void dispose() {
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
      onGenerateTitle: (context) => AppLocalizations.of(context).appNamePlanner,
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
      ),
      darkTheme: ThemeData(
        fontFamilyFallback: const ['Notechondria CJK'],
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: Brightness.dark,
        ),
      ),
      home: AppShell(
        client: _client,
        localFolder: _localFolder,
        onThemeChanged: _handleThemeChanged,
        onLocaleChanged: _handleLocaleChanged,
        initialIndex: widget.initialIndex,
        appTitle: widget.title,
        visibleIndices: widget.visibleIndices,
      ),
    );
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
    this.appTitle = 'Notechondria',
    this.visibleIndices = const <int>[0, 1, 3],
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
  String get logAppTag => 'Planner';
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
  // AppShellSessionMixin wiring. Planner has no multi-device UI
  // and doesn't persist the session client-side, so the metadata
  // and persistSession hooks fall through to the mixin defaults.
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
  void clearAppSpecificSessionFields() {
    // Invalidate old responses before the next account or storage mode
    // takes over. No folder rows should reach the browser cache.
    _loadGeneration++;
    _notesGeneration++;
    _courseRequest++;
    _loadingCourse = false;
    _courses = const [];
    _courseNotes = const [];
    _learnerNotes = const [];
    _selectedNote = null;
    _selectedCourse = null;
    _learnerSearchQuery = '';
    _isLoadingMoreNotes = false;
    _hasMoreLearnerNotes = false;
    _learnerNotesOffset = 0;
  }

  // Session metadata hooks are no-ops post-Casdoor cutover: Casdoor
  // owns session lifecycle, so the SPA no longer tracks per-device
  // ids / multi-device flags / other-session counts locally.

  int _selectedIndex = 0;
  bool _isLoading = true;
  bool _showSplash = true;
  String? _errorMessage;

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
  List<Map<String, dynamic>> _courses = const [];
  List<Map<String, dynamic>> _localCourses = const [];
  List<Map<String, dynamic>> _courseNotes = const [];
  List<Map<String, dynamic>> _learnerNotes = const [];
  List<Map<String, dynamic>> _localDrafts = const [];
  List<Map<String, dynamic>> _deletedNotes = const [];
  // Client-side recycle bin: drafts / courses moved here after a
  // successful cloud sync so the user can restore. See editor_app
  // for the rationale + auto-prune policy.
  List<Map<String, dynamic>> _localTrashedDrafts = const [];
  List<Map<String, dynamic>> _localTrashedCourses = const [];
  // Legacy imports are retained solely for .nchron export.
  List<Map<String, dynamic>> _localCalendarFeeds = const [];
  Map<String, dynamic>? _selectedCourse;
  Map<String, dynamic>? _selectedNote;
  Map<String, dynamic> _localSettings = _LocalAppStore.defaultSettings();
  Map<String, dynamic> _localStats = _LocalAppStore.defaultStats();
  Map<String, dynamic> _localCache = _LocalAppStore.defaultCache();
  int _loadGeneration = 0;
  int _notesGeneration = 0;
  int _courseRequest = 0;
  String? _moduleFilter;
  bool _loadingCourse = false;
  bool _openingNote = false;
  KnowledgeTab _tab = KnowledgeTab.feed;
  bool get _offline => !inFolderMode && _localSettings['offline_mode'] == true;
  bool get _signedIn => _token?.isNotEmpty ?? false;
  bool get _ownsLocalData =>
      (_localSettings['foreign_local_data_owner']?.toString() ?? '').isEmpty;
  bool get _showLocalData =>
      !_signedIn ||
      (_ownsLocalData && (!inFolderMode || canMoveBrowserDataToFolder));
  List<Map<String, dynamic>> get _visibleDrafts =>
      _showLocalData ? _localDrafts : const [];
  List<Map<String, dynamic>> get _visibleLocalCourses =>
      _showLocalData ? _localCourses : const [];
  bool _hasMoreLearnerNotes = false;
  bool _isLoadingMoreNotes = false;
  bool _coursePanelExpanded = true;
  bool _whatsNewPromptShown = false;
  int _learnerNotesOffset = 0;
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
      ValueNotifier<String>('Starting library');
  String _learnerSearchQuery = '';

  HttpNotechondriaClient? get _httpClient =>
      widget.client is HttpNotechondriaClient
          ? widget.client as HttpNotechondriaClient
          : null;

  // Keep existing settings IDs stable across installed builds.
  static const _paths = {0: '/', 1: '/courses', 3: '/settings'};
  static const _icons = {
    0: Icons.auto_stories_outlined,
    1: Icons.collections_bookmark_outlined,
    3: Icons.settings_outlined,
  };

  String _title(int index) => switch (index) {
        0 => context.words('Library', '知识库'),
        1 => context.words('Courses', '课程'),
        _ => AppLocalizations.of(context).navSettings,
      };

  List<int> get _visibleIndices {
    final visible = widget.visibleIndices.where(_paths.containsKey).toSet();
    return visible.isEmpty ? _paths.keys.toList() : visible.toList();
  }

  String get _feedPath => _tab == KnowledgeTab.feed ? '/' : '/${_tab.name}';

  void _selectActualIndex(int index) {
    if (!_visibleIndices.contains(index)) return;
    if (_selectedIndex == 1 && index == 1) _closeCourse();
    setState(() => _selectedIndex = index);
    url_strategy.replaceBrowserPath(index == 0 ? _feedPath : _paths[index]!);
  }

  @override
  void initState() {
    super.initState();
    final fragment = Uri.base.fragment;
    final path = fragment.startsWith('/') ? fragment : '/$fragment';
    _tab = KnowledgeTab.values.firstWhere(
      (tab) => path == '/${tab.name}',
      orElse: () => KnowledgeTab.feed,
    );
    final initial = _tab != KnowledgeTab.feed
        ? 0
        : _paths.keys.firstWhere(
            (i) => fragment.isNotEmpty && _paths[i] == path,
            orElse: () => widget.initialIndex);
    _selectedIndex =
        _visibleIndices.contains(initial) ? initial : _visibleIndices.first;
    _httpClient?.setLogger((level, source, message) {
      if (mounted) log(level: level, source: source, message: message);
    });
    _attachLocalFolder();
    _bootstrapApp();
  }

  @override
  void dispose() {
    _detachLocalFolder();
    _splashTimer?.cancel();
    _splashStatus.dispose();
    logController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final startupFailure = _startupFailure;
    if (startupFailure != null) {
      return StartupFailureView(
        source: 'Planner.Startup/bootstrap',
        cause: startupFailure,
        onRetry: _retryBootstrap,
        onContinue: _continueAfterBootstrapFailure,
      );
    }
    final scaffold = _withFolderBanner(_folderGateView() ??
        LayoutBuilder(
            builder: (context, constraints) =>
                _buildScaffold(wide: constraints.maxWidth >= 960)));
    if (_showSplash) {
      // Folder sign-in can finish before the first content frame. Keep a
      // scaffold registered to receive its status messages during startup.
      return Scaffold(
        body: SplashScreen(
          appTitle: l10n.appNamePlanner,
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
      );
    }
    return scaffold;
  }

  Widget _buildScaffold({required bool wide}) {
    final indices = _visibleIndices;
    final inCourse = _selectedIndex == 1 && _selectedCourse != null;
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !inCourse,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && inCourse) _closeCourse();
      },
      child: Scaffold(
        body: SafeArea(
          bottom: wide,
          child: Row(
            children: [
              if (wide) ...[
                _buildSidebar(indices),
                VerticalDivider(width: 1, color: colors.outlineVariant),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: 56,
                      child: Row(
                        children: [
                          if (inCourse)
                            BackButton(onPressed: _closeCourse)
                          else
                            const SizedBox(width: 18),
                          Expanded(
                            child: Text(
                              _title(_selectedIndex),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          if (_selectedIndex == 0)
                            IconButton(
                              tooltip: l10n.feedImportMarkdown,
                              icon: const Icon(Icons.file_upload_outlined),
                              onPressed: _importMarkdownNote,
                            ),
                          if (_selectedIndex == 1 &&
                              !inCourse &&
                              (_signedIn || _showLocalData))
                            IconButton(
                              key: const Key('course-create'),
                              tooltip: context.words('Create course', '创建课程'),
                              icon:
                                  const Icon(Icons.create_new_folder_outlined),
                              onPressed: () => _editCourse(),
                            ),
                          if (_selectedIndex == 0 ||
                              inCourse && _selectedCourse?['is_owned'] == true)
                            IconButton.filled(
                              key: const Key('learner-add-note-fab'),
                              tooltip: l10n.feedComposerCreate,
                              onPressed: () => _composeNote(
                                  course: inCourse ? _selectedCourse : null),
                              icon: const Icon(Icons.add),
                            ),
                          const SizedBox(width: 10),
                        ],
                      ),
                    ),
                    if (!_offline && !inFolderMode && !_showSplash)
                      VersionUpdateBanner(
                        frontendVersion: _kAppVersion,
                        probe: _probeBackendVersion,
                      ),
                    if ((_isLoading || _loadingCourse || _openingNote) &&
                        !_showSplash)
                      const LinearProgressIndicator(minHeight: 2),
                    if (_errorMessage != null)
                      ConstrainedBox(
                        constraints: BoxConstraints(
                            maxHeight: MediaQuery.sizeOf(context).height * .28),
                        child: SingleChildScrollView(
                            child: LoadErrorBanner(
                          message: _errorMessage!,
                          source: 'Planner.Startup/initial_data',
                          onWorkOffline:
                              cloudOnly(_offline ? null : _workOffline),
                          onRetry: _retryStartup,
                          onDismiss: () => setState(() => _errorMessage = null),
                        )),
                      ),
                    Expanded(
                      child: switch (_selectedIndex) {
                        0 => _buildLibrary(),
                        1 => _buildCourses(),
                        _ => _buildSettings(),
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: wide ||
                indices.length < 2 ||
                MediaQuery.viewInsetsOf(context).bottom > 0
            ? null
            : NavigationBar(
                height: 64,
                selectedIndex: indices.indexOf(_selectedIndex),
                onDestinationSelected: (i) => _selectActualIndex(indices[i]),
                destinations: [
                  for (final index in indices)
                    NavigationDestination(
                        icon: Icon(_icons[index]), label: _title(index)),
                ],
              ),
      ),
    );
  }

  Widget _buildSidebar(List<int> indices) {
    final courses = [
      ..._visibleLocalCourses,
      ..._courses
          .where((c) => c['is_owned'] == true || c['is_subscribed'] == true),
    ];
    Widget item(int index) => SidebarItem(
          icon: _icons[index]!,
          label: _title(index),
          selected: _selectedIndex == index,
          onTap: () => _selectActualIndex(index),
        );
    return SizedBox(
      width: 240,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 4, 20),
              child: Text('Notechondria',
                  style: Theme.of(context)
                      .textTheme
                      .titleLarge
                      ?.copyWith(fontWeight: FontWeight.w800)),
            ),
            for (final i in indices.where((i) => i != 3)) item(i),
            const SizedBox(height: 12),
            Expanded(
              child: indices.contains(1) && courses.isNotEmpty
                  ? WideCourseSidebarSection(
                      expanded: _coursePanelExpanded,
                      courses: courses,
                      selectedCourseId: _selectedIndex == 1
                          ? (_selectedCourse?['id'] as int?)
                          : null,
                      onToggleExpanded: () => setState(
                          () => _coursePanelExpanded = !_coursePanelExpanded),
                      onSelectCourse: _selectCourse,
                    )
                  : const SizedBox.shrink(),
            ),
            if (indices.contains(3)) item(3),
          ],
        ),
      ),
    );
  }
}
