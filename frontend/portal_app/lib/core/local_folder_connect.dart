part of '../main.dart';

/// Local folder mode in the portal (design `docs/development/local_folder_mode.md`
/// 2.7 "Portal note route"; `local_folder_mode/modes_and_migration.md` 2.9,
/// 2.10, 7.1; design review 3 T1). `_NotechondriaAppState` owns the
/// controller and passes it to every shell and to `_NoteRoutePage`; this
/// file holds the `Portal.Startup/local_folder` step, the folder session
/// with the connect-time push, the settings widgets, and the reconnect view
/// that replaces the shell while the folder is pending.

/// The app's folder controller, for the code outside a shell's state: the
/// image call sites read `nc-folder:` URLs through it (3.6), and the
/// controller's log lines go to the debug log of the shell that attached
/// last (the controller exists before any shell, 2.7).
class _PortalFolder {
  static LocalFolderController? current;
  static Object? logOwner;
  static void Function(LocalFolderLogLevel level, String message)? logTarget;

  /// The controller whose `open()` a shell already started: the portal
  /// builds one shell per route, and only the first one opens the folder.
  static final opening = Expando<Future<void>>();

  static void log(LocalFolderLogLevel level, String message) =>
      logTarget?.call(level, message);
}

/// Per-shell folder bookkeeping (extensions cannot declare fields).
class _FolderSessionState {
  String? movedItemsMessage;

  /// The `local_folder` step of this shell finished; from then on the shell
  /// starts the folder session itself when the folder becomes active (T1).
  bool stepDone = false;

  /// This shell saw the folder pending (Reconnect or Choose again).
  bool sawPending = false;

  /// A cold `#/courses/<slug>` that arrived while the folder was pending.
  bool pendingCourseLink = false;

  /// The 2.10 rule 2 notice was shown in this start.
  bool precedenceShown = false;

  /// A folder session start is running.
  Completer<void>? opening;
  bool get starting => opening != null;
}

final RegExp _folderLogSource = RegExp(r'Shared\.LocalFolder(?:\.\w+)?/[\w.]+');

const Set<LocalFolderState> _kFolderPendingStates = {
  LocalFolderState.needsPick,
  LocalFolderState.needsPermission,
  LocalFolderState.error,
};

extension _AppShellLocalFolderX on _AppShellState {
  LocalFolderController? get _folder => widget.localFolder;

  /// Folder mode with the folder waiting for Reconnect or Choose again
  /// (2.9 step 4, 6.3): the reconnect view replaces the shell.
  bool get _folderPending {
    final folder = _folder;
    return folder != null &&
        folder.storageMode == StorageMode.folder &&
        _kFolderPendingStates.contains(folder.state);
  }

  bool get _hasFolderSession => _profile?['is_local_folder'] == true;

  void _attachLocalFolder() {
    final folder = _folder;
    if (folder == null) return;
    _PortalFolder.current = folder;
    _PortalFolder.logOwner = this;
    _PortalFolder.logTarget = (level, message) {
      if (!mounted) return;
      log(
        level: switch (level) {
          LocalFolderLogLevel.info => DebugLogLevel.info,
          LocalFolderLogLevel.warning => DebugLogLevel.warning,
          LocalFolderLogLevel.error => DebugLogLevel.error,
        },
        source: _folderLogSource.firstMatch(message)?.group(0) ??
            'Shared.LocalFolder',
        message: message,
      );
    };
    folder.addListener(_onLocalFolderChanged);
  }

  void _detachLocalFolder() {
    _folder?.removeListener(_onLocalFolderChanged);
    if (identical(_PortalFolder.logOwner, this)) {
      _PortalFolder.logOwner = null;
      _PortalFolder.logTarget = null;
    }
  }

  /// T1: the shell owns step 3. A shell in folder mode without a folder
  /// session starts it once the folder becomes active, wherever the click
  /// happened (this shell's reconnect view, `_NoteRoutePage`'s, or the
  /// status card).
  void _onLocalFolderChanged() {
    if (!mounted) return;
    final folder = _folder!;
    // Disconnect runs the mixin callback only on its initiating route.
    // Drop stale identity and rows from every other mounted route too.
    if (folder.state == LocalFolderState.disconnected &&
        (_hasFolderSession || _token == kLocalFolderToken)) {
      _token = null;
      _profile = null;
      _settings = null;
      _deletedNotes = const [];
      _clearFolderSessionFields();
    }
    if (inFolderMode && _kFolderPendingStates.contains(folder.state)) {
      _folderSession.sawPending = true;
    }
    if (inFolderMode &&
        folder.state == LocalFolderState.active &&
        _folderSession.stepDone &&
        !_hasFolderSession &&
        !_folderSession.starting) {
      unawaited(_startFolderSession(restore: _folderSession.sawPending));
    }
    refreshState();
  }

  Future<void> _reloadFolderContents() async {
    final courseId = _courseOpen ? (_selectedCourse?['id']) : null;
    _discover.loaded = _mine.loaded = false;
    await _loadInitialData();
    if (!mounted || !inFolderMode || !_courseOpen || courseId == null) return;
    final selected = _selectedCourse;
    if (selected == null || selected['id'] != courseId) {
      _courseOpen = false;
      _courseNotes = const [];
      refreshState();
      return;
    }
    if (_selectedIndex == 2) await _selectCourse(selected);
  }

  // --- startup (2.9) ---

  /// The `Portal.Startup/local_folder` step, after `local_state` and before
  /// `config`. Makes no network request.
  Future<void> _runLocalFolderStep() async {
    final bootFailure = LocalFolderBoot.preloadFailureMessage('portal');
    if (bootFailure != null) {
      log(
        level: DebugLogLevel.warning,
        source: 'Portal.Startup/local_folder',
        message: bootFailure,
      );
    }
    final folder = _folder;
    if (folder == null || folder.storageMode != StorageMode.folder) {
      _folderSession.stepDone = true;
      return;
    }
    try {
      await startupStep<void>(
        'Portal.Startup/local_folder',
        () => _openFolderAtStartup(folder),
        status: _splashStatus,
        label: "Opening folder '${folder.folderName}'",
        failureConsequence: 'Folder not opened',
        outcome: (_) => folder.state == LocalFolderState.active
            ? (
                level: DebugLogLevel.info,
                message: 'Folder opened: Portal.Startup/local_folder \u2014 '
                    "'${folder.folderName}' is open; every request is "
                    'answered in this page.',
              )
            : (
                level: DebugLogLevel.warning,
                message: 'Folder not open yet: Portal.Startup/local_folder '
                    '\u2014 the folder is ${folder.state.name}, so startup '
                    'shows the reconnect view and loads no data until '
                    'Reconnect or Choose again.',
              ),
      );
    } finally {
      _folderSession.stepDone = true;
    }
  }

  /// Steps 2 to 5 through the controller; the splash shows scan progress
  /// and each report re-arms its timer. Step 3 ends with the session. A
  /// later shell (another route) finds the folder already opening or open:
  /// it waits for that and only applies the payload (T1).
  Future<void> _openFolderAtStartup(LocalFolderController folder) async {
    void progress() {
      final p = folder.progress;
      if (folder.state != LocalFolderState.scanning || p == null) return;
      _splashStatus.value =
          LocalFolderMessages.scanProgress(folder.folderName, p.done, p.total);
      _armSplashTimer();
    }

    folder.addListener(progress);
    try {
      await (_PortalFolder.opening[folder] ??= folder.open());
    } finally {
      folder.removeListener(progress);
    }
    if (folder.state == LocalFolderState.active) {
      await _startFolderSession(restore: true);
    } else if (_kFolderPendingStates.contains(folder.state)) {
      _folderSession.sawPending = true;
    }
  }

  /// 2.9 step 3: after the startup pass, outside its budget, a verification
  /// rescan compares the stored index with the disk; the data reloads when
  /// the rescan changed it.
  Future<void> _verifyFolderAfterStartup() async {
    final folder = _folder;
    if (folder == null ||
        !inFolderMode ||
        folder.state != LocalFolderState.active) {
      return;
    }
    String fingerprint() {
      final files = folder.index?.files;
      if (files == null) return '';
      return [
        for (final f in files.values) '${f.path}:${f.size}:${f.lastModified}',
      ].join('|');
    }

    final before = fingerprint();
    final result = await folder.rescan();
    if (result == null || !mounted || fingerprint() == before) return;
    await _loadInitialData();
  }

  /// The pass ends with the folder pending: no session, no data load; the
  /// splash closes and the reconnect view shows (2.9 step 4).
  void _finishStartupWithFolderPending() {
    _isLoading = false;
    _showSplash = false;
    refreshState();
    log(
      level: DebugLogLevel.info,
      source: 'Portal.Startup/initial_data',
      message: 'Folder data not loaded yet: Portal.Startup/initial_data '
          '\u2014 the folder is waiting for Reconnect or Choose again; '
          'session_restore, oauth_callback, and initial_data were skipped.',
    );
  }

  /// In folder mode session_restore and oauth_callback are skipped (2.9).
  void _logFolderSkipsSignIn() {
    if (!Uri.base.queryParameters.containsKey('code')) return;
    log(
      level: DebugLogLevel.warning,
      source: 'Portal.Startup/oauth_callback',
      message: 'Sign-in not completed: Portal.Startup/oauth_callback \u2014 '
          'this app is in folder mode; disconnect the folder to sign in to '
          'the cloud.',
    );
  }

  /// 2.10 rule 2: a saved cloud session won over the connected folder.
  /// Shown once per start; the status card repeats it.
  void _noteCloudSessionPrecedence() {
    final folder = _folder;
    final token = _token;
    if (folder == null ||
        !folder.cloudSessionWins ||
        _folderSession.precedenceShown ||
        token == null ||
        token.isEmpty) {
      return;
    }
    _folderSession.precedenceShown = true;
    final message = LocalFolderMessages.cloudSessionWins(
        'Portal', _cloudUserLabel, folder.folderName);
    log(
      level: DebugLogLevel.info,
      source: 'Portal.Startup/local_folder',
      message: message,
    );
    showMessage(message);
  }

  String get _cloudUserLabel =>
      currentUsername ?? _profile?['email']?.toString() ?? 'user';

  // --- the folder session (2.9 step 3, 7.1) ---

  /// Session setup owns course and draft migration, including its
  /// account ownership guard. Legacy items stay in the browser archive.
  Future<void> _startFolderSession({required bool restore}) async {
    final folder = _folder;
    final record = folder?.record;
    if (folder == null ||
        record == null ||
        folder.state != LocalFolderState.active ||
        _folderSession.starting ||
        (!restore && _hasFolderSession)) {
      return;
    }
    _folderSession.opening = Completer<void>();
    try {
      final drafts = _localDrafts.length;
      final courses = _localCourses.length;
      final session = await widget.client.checkSession(kLocalFolderToken);
      if (!mounted || !inFolderMode || folder.record != record) return;
      if (!_hasFolderSession) _clearFolderSessionFields();
      await applyAuthPayload({
        ...session,
        'token': kLocalFolderToken,
        'folder_session': restore ? 'restore' : 'pick',
      });
      if (!mounted || !inFolderMode) return;
      final movedDrafts = drafts - _localDrafts.length;
      final movedCourses = courses - _localCourses.length;
      if (movedDrafts > 0 || movedCourses > 0) {
        final message = 'Browser data moved: Shared.LocalFolder/connect — '
            "$movedDrafts drafts and $movedCourses courses moved to '${record.folderName}'. "
            'The local recycle bin keeps copies for 30 days.';
        _folderSession.movedItemsMessage = message;
        log(
            level: DebugLogLevel.info,
            source: 'Shared.LocalFolder/connect',
            message: message);
        showMessage(message);
      }
    } catch (error) {
      if (!_hasFolderSession) _token = null;
      log(
        level: DebugLogLevel.warning,
        source: 'Shared.LocalFolder/connect',
        message: 'Folder session not started: Shared.LocalFolder/connect '
            "\u2014 '${folder.folderName}' answered "
            '${describeRequestFailure(error)}.',
      );
      refreshState();
      return;
    } finally {
      _folderSession.opening?.complete();
      _folderSession.opening = null;
    }
    if (mounted && _hasFolderSession) refreshState();
    if (_folderSession.pendingCourseLink && mounted) {
      _folderSession.pendingCourseLink = false;
      await _openInitialCourseDeepLink();
    }
  }

  // --- widgets ---

  /// The reconnect view in place of the shell while the folder is pending.
  Widget? _folderGateView() {
    final folder = _folder;
    if (folder == null || !_folderPending || _hasFolderSession) return null;
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          child: LocalFolderReconnectView(
            controller: folder,
            onUseBrowserLocal: disconnectFolder,
            onOpened: () => _startFolderSession(restore: true),
          ),
        ),
      ),
    );
  }

  /// The 2.10 rule 5 banners (other tabs) above the shell, web builds only.
  Widget _withFolderBanner(Widget child) {
    final folder = _folder;
    if (folder == null ||
        !folder.platform.isWeb ||
        (!inFolderMode && _token != null)) {
      return child;
    }
    return Column(
      children: [
        if (_folderPending && _hasFolderSession)
          LocalFolderSessionBanner(
            controller: folder,
            onUseBrowserLocal: disconnectFolder,
            onOpened: () => _startFolderSession(restore: true),
          ),
        Material(child: LocalFolderChangeBanner(controller: folder)),
        Expanded(child: child),
      ],
    );
  }

  /// "Use a local folder (no account)" in the signed-out AuthHub (1.3), on
  /// web builds only.
  Widget? _folderSignInOption() {
    final folder = _folder;
    if (folder == null || !folder.platform.isWeb) return null;
    return LocalFolderSignInOption(
      controller: folder,
      onConnected: () => _startFolderSession(restore: false),
    );
  }

  /// The status card: in folder mode it replaces the account rows; with a
  /// cloud session that took precedence it repeats the 2.10 rule 2 line.
  Widget? _folderStatusCard() {
    final folder = _folder;
    if (folder == null ||
        (!inFolderMode &&
            !folder.cloudSessionWins &&
            (folder.connectedElsewhere == null || _token == null))) {
      return null;
    }
    return LocalFolderStatusCard(
      controller: folder,
      onDisconnect: inFolderMode ? disconnectFolder : null,
      movedItemsMessage: _folderSession.movedItemsMessage,
      cloudApiBaseUrl:
          _localSettings['api_base_url']?.toString() ?? _defaultApiBaseUrl(),
      cloudUser: _token != null && !inFolderMode ? _cloudUserLabel : null,
    );
  }

  /// `ping` through the app's `StorageModeClient` (2.7): the folder answers
  /// it in folder mode, the network otherwise.
  Future<PingResult> _pingThroughFolderClient() => pingBackend(
        _localSettings['api_base_url']?.toString() ?? _httpClient?.baseUrl,
        client: _folder?.httpClient,
      );

  String get _folderPullNotNeeded =>
      'Cloud notes not pulled: Portal.Sync.Notes/pull \u2014 this app uses '
      "the folder '${_folder?.folderName ?? ''}', which has no cloud copy; "
      'disconnect the folder and sign in to pull cloud notes.';

  void _clearFolderSessionFields() {
    _pendingPost = '';
    _folderSession.movedItemsMessage = null;
    _loadGeneration++;
    _courseGeneration++;
    _frontPage = null;
    _courses = const [];
    _courseNotes = const [];
    _courseOpen = false;
    _courseNotesLoading = false;
    _courseNotesLoadingMore = false;
    _courseNotesHasMore = false;
    _discover.clear();
    _mine.clear();
    _selectedNote = null;
    _selectedCourse = null;
  }
}
