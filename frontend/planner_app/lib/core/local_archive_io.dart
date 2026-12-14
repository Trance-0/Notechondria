part of notechondria_frontend;

/// Local archive (.nchron) export + import helpers for the planner app.
/// State mutations go through `refreshState` since extensions can't
/// call `setState` directly.
extension _AppShellLocalArchiveX on _AppShellState {
  /// Exports local planner data as a `.nchron` package.
  Future<void> _exportLocalArchive() async {
    try {
      if (inFolderMode && _folder != null) {
        await saveFolderArchive(_folder!, context: context);
        return;
      }
      final username = _profile?['username']?.toString() ?? 'planner';
      final suggestedName = 'notechondria-planner-$username.nchron';
      final recovery = await localArchivePlannerData(
        'planner',
        _localCache,
        feeds: _localCalendarFeeds,
      );
      final week = _localCache['activity_week'];
      final input = LocalArchiveInput(
        app: LocalArchiveApp.planner,
        appVersion: _kAppVersion,
        profile: LocalArchiveInput.profileFields(_profile, _settings),
        settings: _settings ?? const {},
        localSettings: _localSettings,
        stats: _localStats,
        cache: _localCache,
        courses: _localCourses,
        drafts: await archiveDraftsWithAttachments(_localDrafts),
        logs: uiLogs,
        plannerEvents: recovery.events,
        calendarFeeds: recovery.feeds,
        activityWeek:
            week is Map ? Map<String, dynamic>.from(week) : const {},
      );
      if (!mounted) return;
      final size = await saveDeviceArchive(context, input, suggestedName);
      if (size == null || !mounted) return;
      showMessage(
        'Local data exported: '
        'Planner.LocalStore/export_zip — $suggestedName written '
        '($size bytes).',
      );
      log(
        level: DebugLogLevel.info,
        source: 'Planner.LocalStore/export_zip',
        message: 'Local data exported: '
            'Planner.LocalStore/export_zip — '
            'wrote $suggestedName to disk '
            '($size bytes, '
            '${_localCourses.length} course(s), '
            '${_localDrafts.length} draft(s), '
            '${recovery.events.length} event(s)).',
      );
    } catch (error) {
      final cause = error.toString().replaceFirst('Exception: ', '');
      showMessage(
        'Local data not exported: '
        'Planner.LocalStore/export_zip — $cause.',
      );
      log(
        level: DebugLogLevel.error,
        source: 'Planner.LocalStore/export_zip',
        message: 'Local data not exported: '
            'Planner.LocalStore/export_zip — $cause.',
      );
    }
  }

  /// Imports a `.nchron` archive, showing a confirmation dialog first.
  Future<void> _restoreFromLocalImport() async {
    try {
      final account = _token;
      final result = await pickDeviceArchive(
        context,
        currentSettings: _localSettings,
        username: account == null ? null : _profile?['username']?.toString() ?? '',
        sessionUnchanged: () => mounted && !inFolderMode && account == _token,
        applySettings: _applyLocalAppSettings,
      );
      if (!mounted || result == null) return;
      final parsed = result.parsed;
      final summary = result.summary;
      final exporterApp = parsed.manifestApp?.tag ?? 'unknown';
      final localFeeds = parsed.calendarFeeds;
      _localSettings = {
        ..._LocalAppStore.defaultSettings(),
        ...result.settings,
      };
      _localStats = {..._LocalAppStore.defaultStats(), ...parsed.stats};
      _localCache = {
        ..._LocalAppStore.defaultCache(),
        ..._localCache,
        ...parsed.cache,
        if (parsed.plannerEvents.isNotEmpty)
          'planner_events': parsed.plannerEvents,
        if (parsed.activityWeek.isNotEmpty)
          'activity_week': parsed.activityWeek,
      };
      _localCourses = parsed.courses;
      _localDrafts = result.drafts;
      if (localFeeds.isNotEmpty) _localCalendarFeeds = localFeeds;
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
      await _LocalAppStore.saveCalendarFeeds(_localCalendarFeeds);
      await _LocalAppStore.saveLogs(uiLogs);

      log(
        level: DebugLogLevel.info,
        source: 'Planner.LocalStore/restore_from_import',
        message: 'Local data restored: '
            'Planner.LocalStore/restore_from_import — '
            'archive from $exporterApp applied ($summary).',
      );
      showMessage(
        'Local data restored: '
        'Planner.LocalStore/restore_from_import — '
        'archive from $exporterApp applied ($summary).',
      );

      await _loadInitialData();
    } catch (error) {
      final cause = error.toString().replaceFirst('Exception: ', '');
      showMessage(
        'Local data not restored: '
        'Planner.LocalStore/restore_from_import — $cause.',
      );
      log(
        level: DebugLogLevel.error,
        source: 'Planner.LocalStore/restore_from_import',
        message: 'Local data not restored: '
            'Planner.LocalStore/restore_from_import — $cause.',
      );
    }
  }
}
