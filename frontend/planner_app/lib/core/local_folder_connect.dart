part of '../main.dart';

/// Local folder mode in the planner (design `docs/development/local_folder_mode.md`
/// 2.7; `local_folder_mode/modes_and_migration.md` 2.9, 2.10, 7.1).
/// `_NotechondriaAppState` owns the controller; this file holds the
/// `Planner.Startup/local_folder` step, the folder session, the settings
/// widgets and the startup reconnect view. Browser drafts and courses
/// go through the standard sync path. Historical events stay in backups.
///
/// The planner keeps its cloud session in memory only, so no saved session
/// can win over a connected folder at startup (2.10 rule 2): a cold start
/// with a connected folder is always in folder mode. A tab that signed in
/// to the cloud before another tab connected a folder keeps its session
/// and shows the 2.10 rule 5 banner.

/// The mounted shell's folder controller, for the code outside the shell's
/// state: the controller's log lines go to the shell's debug log, and the
/// image call sites read `nc-folder:` URLs through it (3.6).
class _PlannerFolder {
  static LocalFolderController? current;
  static void Function(LocalFolderLogLevel level, String message)? logTarget;

  static void log(LocalFolderLogLevel level, String message) =>
      logTarget?.call(level, message);
}

/// Per-shell folder bookkeeping (extensions cannot declare fields).
class _FolderSessionState {
  /// A folder session start is running.
  bool starting = false;
}

/// 2.10 rule 3: the folder this app already pushed its browser data into.
const String _kFolderPushedKey = 'notechondria.planner.folder_pushed';

final RegExp _folderLogSource = RegExp(r'Shared\.LocalFolder(?:\.\w+)?/[\w.]+');

extension _AppShellLocalFolderX on _AppShellState {
  LocalFolderController? get _folder => widget.localFolder;

  /// Folder mode with the folder waiting for Reconnect or Choose again
  /// (2.9 step 4, 6.3): the reconnect view replaces the shell.
  bool get _folderPending {
    final folder = _folder;
    if (folder == null || folder.storageMode != StorageMode.folder) {
      return false;
    }
    return const {
      LocalFolderState.needsPick,
      LocalFolderState.needsPermission,
      LocalFolderState.error,
    }.contains(folder.state);
  }

  void _attachLocalFolder() {
    final folder = _folder;
    if (folder == null) return;
    _PlannerFolder.current = folder;
    _PlannerFolder.logTarget = (level, message) {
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
    folder.onExternalChange = () async {
      if (!mounted || !inFolderMode || _token != kLocalFolderToken) return;
      await _loadInitialData();
      if (!mounted || _selectedCourse == null) return;
      final id = _selectedCourse!['id'];
      final current = _availableCourses.where((c) => c['id'] == id).firstOrNull;
      if (current == null) {
        _closeCourse();
      } else if (_selectedIndex == 1) {
        await _selectCourse(current);
      }
    };
    folder.addListener(_onLocalFolderChanged);
  }

  void _detachLocalFolder() {
    _folder?.onExternalChange = null;
    _folder?.removeListener(_onLocalFolderChanged);
    if (identical(_PlannerFolder.current, _folder)) {
      _PlannerFolder.current = null;
      _PlannerFolder.logTarget = null;
    }
  }

  void _onLocalFolderChanged() {
    if (mounted) refreshState();
  }

  // --- startup (2.9) ---

  /// The `Planner.Startup/local_folder` step, after `local_state` and
  /// before `config`. Makes no network request.
  Future<void> _runLocalFolderStep() async {
    final bootFailure = LocalFolderBoot.preloadFailureMessage('planner');
    if (bootFailure != null) {
      log(
        level: DebugLogLevel.warning,
        source: 'Planner.Startup/local_folder',
        message: bootFailure,
      );
    }
    final folder = _folder;
    if (folder == null || folder.storageMode != StorageMode.folder) return;
    await startupStep<void>(
      'Planner.Startup/local_folder',
      () => _openFolderAtStartup(folder),
      status: _splashStatus,
      label: "Opening folder '${folder.folderName}'",
      failureConsequence: 'Folder not opened',
      outcome: (_) => folder.state == LocalFolderState.active
          ? (
              level: DebugLogLevel.info,
              message: 'Folder opened: Planner.Startup/local_folder \u2014 '
                  "'${folder.folderName}' is open; every request is answered "
                  'in this page.',
            )
          : (
              level: DebugLogLevel.warning,
              message: 'Folder not open yet: Planner.Startup/local_folder '
                  '\u2014 the folder is ${folder.state.name}, so startup '
                  'shows the reconnect view and loads no data until '
                  'Reconnect or Choose again.',
            ),
    );
  }

  /// Steps 2 to 5 through the controller; the splash shows scan progress
  /// and each report re-arms its timer. Step 3 ends with the session.
  Future<void> _openFolderAtStartup(LocalFolderController folder) async {
    void progress() {
      final p = folder.progress;
      if (folder.state != LocalFolderState.scanning || p == null) return;
      _splashStatus.value = LocalFolderMessages.scanProgress(
        folder.folderName,
        p.done,
        p.total,
      );
      _armSplashTimer();
    }

    folder.addListener(progress);
    try {
      await folder.open();
    } finally {
      folder.removeListener(progress);
    }
    if (folder.state == LocalFolderState.active) {
      await _startFolderSession(restore: true);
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
      source: 'Planner.Startup/initial_data',
      message: 'Folder data not loaded yet: Planner.Startup/initial_data '
          '\u2014 the folder is waiting for Reconnect or Choose again; '
          'oauth_callback and initial_data were skipped.',
    );
  }

  /// In folder mode oauth_callback is skipped (2.9); the planner has no
  /// saved session to restore in either mode.
  void _logFolderSkipsSignIn() {
    if (!Uri.base.queryParameters.containsKey('code')) return;
    log(
      level: DebugLogLevel.warning,
      source: 'Planner.Startup/oauth_callback',
      message: 'Sign-in not completed: Planner.Startup/oauth_callback '
          '\u2014 this app is in folder mode; disconnect the folder to sign '
          'in to the cloud.',
    );
  }

  // --- the folder session (2.9 step 3, 7.1) ---

  Future<void> _startFolderSession({required bool restore}) async {
    final folder = _folder;
    final record = folder?.record;
    if (!mounted ||
        folder == null ||
        record == null ||
        folder.state != LocalFolderState.active ||
        _folderSession.starting) {
      return;
    }
    _folderSession.starting = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final firstStart = prefs.getString(_kFolderPushedKey) != record.folderId;
      final drafts = _localDrafts.length;
      final courses = _localCourses.length;
      final moveData = firstStart && canMoveBrowserDataToFolder;
      clearAppSpecificSessionFields();
      final session = await widget.client.checkSession(kLocalFolderToken);
      await applyAuthPayload({
        ...session,
        'token': kLocalFolderToken,
        'folder_session': restore && !firstStart ? 'restore' : 'pick',
      });
      if (moveData && _localDrafts.isEmpty && _localCourses.isEmpty) {
        await prefs.setString(_kFolderPushedKey, record.folderId);
        _logBrowserDataMoved(record.folderName, drafts, courses);
      }
    } catch (error) {
      if (_profile == null) _token = null;
      log(
        level: DebugLogLevel.warning,
        source: 'Shared.LocalFolder/connect',
        message: 'Folder session not started: Shared.LocalFolder/connect '
            "\u2014 '${folder.folderName}' answered "
            '${describeRequestFailure(error)}.',
      );
      refreshState();
    } finally {
      _folderSession.starting = false;
    }
  }

  void _logBrowserDataMoved(String name, int drafts, int courses) {
    if (drafts + courses == 0) return;
    final message = 'Browser data moved: Shared.LocalFolder/connect — '
        "$drafts drafts and $courses courses are now in '$name'. "
        'Copies stay in the local recycle bin for 30 days.';
    log(
      level: DebugLogLevel.info,
      source: 'Shared.LocalFolder/connect',
      message: message,
    );
    showMessage(message);
  }

  // --- widgets ---

  /// The reconnect view in place of the shell while the folder is pending.
  Widget? _folderGateView() {
    final folder = _folder;
    if (folder == null || !_folderPending || _token == kLocalFolderToken)
      return null;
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
        (_signedIn && !inFolderMode)) return child;
    return Column(
      children: [
        if (inFolderMode && _token == kLocalFolderToken)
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

  /// The status card; in folder mode it replaces the account rows.
  Widget? _folderStatusCard() {
    final folder = _folder;
    if (folder == null ||
        !(inFolderMode ||
            folder.cloudSessionWins ||
            (folder.connectedElsewhere != null && _signedIn))) return null;
    return LocalFolderStatusCard(
      cloudUser: _signedIn && !inFolderMode ? currentUsername ?? 'user' : null,
      controller: folder,
      onDisconnect: () async {
        // A restore chosen in the disconnect dialog may just have
        // recovered legacy records. Keep those when refreshing courses.
        final snapshot = await _LocalAppStore.load();
        _localCache = snapshot.cache;
        _localCalendarFeeds = snapshot.calendarFeeds;
        await disconnectFolder();
      },
      cloudApiBaseUrl:
          _localSettings['api_base_url']?.toString() ?? _defaultApiBaseUrl(),
    );
  }

  /// `ping` through the app's `StorageModeClient` (2.7): the folder answers
  /// it in folder mode, the network otherwise.
  Future<PingResult> _pingThroughFolderClient() => pingBackend(
        _localSettings['api_base_url']?.toString() ?? _httpClient?.baseUrl,
        client: _folder?.httpClient,
      );

  String get _folderPullNotNeeded =>
      'Cloud notes not pulled: Planner.Sync.Notes/pull \u2014 this app uses '
      "the folder '${_folder?.folderName ?? ''}', which has no cloud copy; "
      'disconnect the folder and sign in to pull cloud notes.';
}
