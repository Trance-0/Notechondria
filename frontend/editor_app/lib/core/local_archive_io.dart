part of notechondria_frontend;

/// Local archive (.nchron) export + import helpers. Pulls the two
/// ~100-line Settings-page actions out of `app_shell.dart` so that
/// file stays closer to the AGENTS.md §1.5 1000-line ceiling.
///
/// State mutations go through the `refreshState` wrapper on
/// `_AppShellState` because `setState` is `@protected` and unusable
/// from extension methods. See `core/local_trash.dart` for the same
/// pattern.
extension _AppShellLocalArchiveX on _AppShellState {
  /// Exports every persisted local bucket into a `.nchron` v1 zip
  /// package (see `docs/export_format_v1.md`). Profile fields sent
  /// into the archive exclude tokens and API key prefixes by design;
  /// only read-only identity fields are carried so an operator can
  /// inspect who the archive came from.
  Future<void> _exportLocalArchive() async {
    try {
      final folder = _folder;
      if (inFolderMode && folder != null) {
        await saveFolderArchive(folder, context: context);
        return;
      }
      final username = _profile?['username']?.toString() ?? 'editor';
      final suggestedName = 'notechondria-editor-$username.nchron';
      final input = LocalArchiveInput(
        app: LocalArchiveApp.editor,
        appVersion: _kAppVersion,
        profile: LocalArchiveInput.profileFields(_profile, _settings),
        settings: _settings ?? const {},
        localSettings: _localSettings,
        stats: _localStats,
        cache: _localCache,
        courses: _localCourses,
        drafts: await archiveDraftsWithAttachments(_localDrafts),
        logs: uiLogs,
      );
      if (!mounted) return;
      final size = await saveDeviceArchive(context, input, suggestedName);
      if (size == null || !mounted) return;
      showMessage(
        'Local user data exported: '
        'Editor.LocalStore/export_zip \u2014 $suggestedName written '
        '($size bytes).',
      );
      log(
        level: DebugLogLevel.info,
        source: 'Editor.LocalStore/export_zip',
        message: 'Local user data exported: '
            'Editor.LocalStore/export_zip \u2014 '
            'wrote $suggestedName to disk '
            '($size bytes, '
            '${_localCourses.length} course(s), '
            '${_localDrafts.length} draft(s)).',
      );
    } catch (error) {
      final cause = error.toString().replaceFirst('Exception: ', '');
      showMessage(
        'Local user data not exported: '
        'Editor.LocalStore/export_zip \u2014 $cause.',
      );
      log(
        level: DebugLogLevel.error,
        source: 'Editor.LocalStore/export_zip',
        message: 'Local user data not exported: '
            'Editor.LocalStore/export_zip \u2014 $cause.',
      );
    }
  }

  /// Reads a `.nchron` archive the user picks from disk, shows a
  /// confirmation dialog summarizing its contents, and on confirm
  /// wipes local state and replays the archive's buckets into
  /// `_LocalAppStore`.
  Future<void> _restoreFromLocalImport() async {
    try {
      final account = _token;
      final result = await pickDeviceArchive(
        context,
        currentSettings: _localSettings,
        username: account == null ? null : _profile?['username']?.toString() ?? '',
        sessionUnchanged: () => mounted && !inFolderMode && account == _token,
        applySettings: _applyLocalAppSettings,
        loadSession: _LocalAppStore.loadSession,
      );
      if (!mounted || result == null) return;
      final parsed = result.parsed;
      final summary = result.summary;
      final exporterApp = parsed.manifestApp?.tag ?? 'unknown';
      _localSettings = {
        ..._LocalAppStore.defaultSettings(),
        ...result.settings,
      };
      _localStats = {
        ..._LocalAppStore.defaultStats(),
        ...parsed.stats,
      };
      _localCache = {
        ..._LocalAppStore.defaultCache(),
        ...parsed.cache,
      };
      _localCourses = parsed.courses;
      _localDrafts = result.drafts;
      uiLogs
        ..clear()
        ..addAll(parsed.logs);
      refreshState();
      logController
        ..replaceAll(parsed.logs.map(DebugLogEntry.fromPersistedString))
        ..bindCacheProvider(_snapshotLocalStore);

      await _LocalAppStore.saveSettings(_localSettings);
      await _LocalAppStore.saveStats(_localStats);
      await _LocalAppStore.saveCache(_localCache);
      await _LocalAppStore.saveCourses(_localCourses);
      await _LocalAppStore.saveDrafts(_localDrafts);
      await _LocalAppStore.saveLogs(uiLogs);

      log(
        level: DebugLogLevel.info,
        source: 'Editor.LocalStore/restore_from_import',
        message: 'Local user data restored: '
            'Editor.LocalStore/restore_from_import \u2014 '
            'archive from $exporterApp applied ($summary).',
      );
      showMessage(
        'Local user data restored: '
        'Editor.LocalStore/restore_from_import \u2014 '
        'archive from $exporterApp applied ($summary).',
      );

      // Refresh downstream UI (learner list, course panel, front page).
      await _loadInitialData();
    } catch (error) {
      final cause = error.toString().replaceFirst('Exception: ', '');
      showMessage(
        'Local user data not restored: '
        'Editor.LocalStore/restore_from_import \u2014 $cause.',
      );
      log(
        level: DebugLogLevel.error,
        source: 'Editor.LocalStore/restore_from_import',
        message: 'Local user data not restored: '
            'Editor.LocalStore/restore_from_import \u2014 $cause.',
      );
    }
  }
}
