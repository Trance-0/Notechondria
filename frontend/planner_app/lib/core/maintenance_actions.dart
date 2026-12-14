part of notechondria_frontend;

/// Delete/restore/sync/clear + subscribe/template actions.
extension _AppShellMaintenanceX on _AppShellState {
  Future<void> _deleteNoteToRecycleBin(Map<String, dynamic> note) async {
    final noteId = (note['id'] as num?)?.toInt();
    if (noteId == null) {
      return;
    }
    if (noteId < 0) {
      final draft = _visibleDrafts.firstWhere((item) => item['id'] == noteId);
      await _moveDraftToLocalTrash(draft);
      _localDrafts =
          _localDrafts.where((item) => item['id'] != noteId).toList();
      await persistLocalDrafts();
    } else {
      final token = _token;
      if (token == null) return;
      await widget.client.deleteNote(token, noteId);
      if (!mounted || _token != token) return;
      _learnerNotes =
          _learnerNotes.where((item) => item['id'] != noteId).toList();
      _courseNotes =
          _courseNotes.where((item) => item['id'] != noteId).toList();
      if (_learnerNotesOffset > 0) _learnerNotesOffset--;
      _deletedNotes = [note, ..._deletedNotes];
    }
    if (_selectedNote?['id'] == noteId) _selectedNote = null;
    await knowledgeLibrary.forget(note);
    refreshState();
    log(
      level: DebugLogLevel.info,
      source: 'Planner.Sync.Notes/delete',
      message:
          "Note moved to recycle bin: Planner.Sync.Notes/delete — '${note['title']}'.",
    );
  }

  Future<void> _restoreDeletedNote(Map<String, dynamic> note) async {
    final token = _token;
    if (token == null || token.isEmpty) {
      throw Exception(
        'Note not restored: '
        'Planner.Sync.Notes/restore \u2014 '
        'no cloud session; sign in first.',
      );
    }
    final noteId = (note['id'] as num?)?.toInt();
    if (noteId == null) {
      return;
    }
    final restored = await widget.client.restoreDeletedNote(token, noteId);
    _deletedNotes =
        _deletedNotes.where((item) => item['id'] != noteId).toList();
    _noteSaved({...note, ...restored});
    refreshState();
    log(
      level: DebugLogLevel.info,
      source: 'Planner.Sync.Notes/restore',
      message: "Note restored: Planner.Sync.Notes/restore \u2014 "
          "'${note['title']}' removed from the recycle bin.",
    );
  }

  Future<void> _emptyDeletedNotes() async {
    final token = _token;
    if (token == null || token.isEmpty) {
      throw Exception(
        'Recycle bin not emptied: '
        'Planner.Sync.Notes/empty_trash \u2014 '
        'no cloud session; sign in first.',
      );
    }
    await widget.client.emptyDeletedNotes(token);
    _deletedNotes = const [];
    refreshState();
    log(
      level: DebugLogLevel.info,
      source: 'Planner.Sync.Notes/empty_trash',
      message: 'Recycle bin emptied: Planner.Sync.Notes/empty_trash \u2014 '
          'all soft-deleted notes permanently removed.',
    );
  }

  Future<void> _syncAllLocalCourses() async {
    if (_localCourses.isEmpty) {
      return;
    }
    // Per-item try/catch so one failing course doesn't abort the
    // loop and leave later items un-attempted.
    for (final course in List<Map<String, dynamic>>.from(_localCourses)) {
      try {
        await _syncLocalCourse(course);
      } catch (error) {
        log(
          level: DebugLogLevel.warning,
          source: 'Planner.Sync.Courses/push',
          message: 'Local category not synced: '
              'Planner.Sync.Courses/push \u2014 '
              "'${course['title']}' "
              '(${error.toString().replaceFirst('Exception: ', '')}). '
              'Kept locally; will retry on next sync.',
        );
      }
    }
    if (mounted) {
      refreshState();
    }
  }

  Future<void> _syncAllLocalDrafts() async {
    if (_localDrafts.isEmpty) {
      return;
    }
    for (final draft in List<Map<String, dynamic>>.from(_localDrafts)) {
      try {
        await _syncLocalDraft(draft);
      } catch (error) {
        final cause = error.toString().replaceFirst('Exception: ', '');
        log(
          level: DebugLogLevel.warning,
          source: 'Planner.Sync.Notes/push',
          message: 'Local draft not synced: '
              'Planner.Sync.Notes/push \u2014 '
              "'${draft['title']}' "
              '($cause). '
              'Kept locally; will retry on next sync.',
        );
        _localDrafts = _localDrafts
            .map(
              (item) => item['id'] == draft['id']
                  ? {
                      ...item,
                      'last_sync_error': cause,
                      'last_sync_attempt_at':
                          DateTime.now().toUtc().toIso8601String(),
                    }
                  : item,
            )
            .toList(growable: false);
      }
    }
    await persistLocalDrafts();
    if (mounted) {
      refreshState();
    }
  }

  Future<ActionFeedback> _syncAllLocalData({bool announce = true}) async {
    // Cross-user offline-cache guard (0.1.192): never push another user's
    // local drafts into the signed-in account. `foreign_local_data_owner`
    // is set at sign-in by _reconcileLocalDataOwner when the device's
    // cache belongs to someone else.
    final foreignOwner =
        _localSettings['foreign_local_data_owner']?.toString() ?? '';
    if (foreignOwner.isNotEmpty) {
      const src = 'Planner.Sync.Notes/push_all';
      final feedback = ActionFeedback(
        message: 'Local data not synced: $src \u2014 '
            'these offline notes belong to "$foreignOwner", not the '
            'signed-in account. Clear local data or sign in as '
            '"$foreignOwner" to keep them.',
        isError: true,
      );
      if (announce) {
        showMessage(feedback.message);
      }
      return feedback;
    }
    final token = _token;
    if (token == null || token.isEmpty) {
      return const ActionFeedback(
        message: 'Local data not synced: '
            'Planner.Sync.Notes/push_all \u2014 '
            'no cloud session; sign in first.',
        isError: true,
      );
    }
    try {
      await _syncAllLocalCourses();
      await _syncAllLocalDrafts();
      await _loadInitialData();
      const feedback = ActionFeedback(
        message: 'Local data synced: '
            'Planner.Sync.Notes/push_all \u2014 '
            'all local courses and drafts pushed to cloud.',
      );
      if (announce) {
        showMessage(feedback.message);
      }
      return feedback;
    } catch (error) {
      _localStats = {
        ..._localStats,
        'sync_failures':
            ((_localStats['sync_failures'] as num?)?.toInt() ?? 0) + 1,
      };
      await persistLocalStats();
      final cause = error.toString().replaceFirst('Exception: ', '');
      log(
        level: DebugLogLevel.error,
        source: 'Planner.Sync.Notes/push_all',
        message: 'Local data not synced: '
            'Planner.Sync.Notes/push_all \u2014 $cause.',
      );
      if (announce) {
        showMessage(
          'Local data not synced: '
          'Planner.Sync.Notes/push_all \u2014 $cause.',
        );
      }
      return ActionFeedback(
        message: 'Local data not synced: '
            'Planner.Sync.Notes/push_all \u2014 $cause.',
        isError: true,
      );
    }
  }

  Future<ActionFeedback> _clearLocalCache() async {
    _localCache = {..._localCache, 'courses': const [], 'updated_at': null};
    if (!inFolderMode && !_signedIn) {
      _courses = const [];
      if (!isLocalCourse(_selectedCourse)) _closeCourse();
    }
    _localStats = {
      ..._localStats,
      'cache_clears': ((_localStats['cache_clears'] as num?)?.toInt() ?? 0) + 1,
    };
    await _LocalAppStore.saveCache(_localCache);
    await persistLocalStats();
    if (mounted) {
      refreshState();
    }
    log(
      level: DebugLogLevel.info,
      source: 'Planner.LocalStore/clear_cache',
      message: 'Cached remote data cleared: '
          'Planner.LocalStore/clear_cache \u2014 '
          'cached courses removed; local drafts untouched.',
    );
    return const ActionFeedback(
      message: 'Cached remote data cleared: '
          'Planner.LocalStore/clear_cache \u2014 '
          'cloud rows wiped; local drafts kept.',
    );
  }

  Future<ActionFeedback> _clearLocalData() async {
    for (final draft in _localDrafts) {
      await knowledgeLibrary.forget(draft);
    }
    _localDrafts = const [];
    _localCourses = const [];
    _localTrashedDrafts = const [];
    _localTrashedCourses = const [];
    _selectedNote = null;
    if (isLocalCourse(_selectedCourse)) _closeCourse();
    _localStats = {
      ..._localStats,
      'local_data_clears':
          ((_localStats['local_data_clears'] as num?)?.toInt() ?? 0) + 1,
    };
    await persistLocalDrafts();
    await persistLocalCourses();
    await _persistLocalTrashedDrafts();
    await _persistLocalTrashedCourses();
    await persistLocalStats();
    if (mounted) {
      refreshState();
    }
    log(
      level: DebugLogLevel.info,
      source: 'Planner.LocalStore/clear',
      message: 'Local data cleared: Planner.LocalStore/clear \u2014 '
          'local drafts and courses wiped.',
    );
    return const ActionFeedback(
      message: 'Local data cleared: '
          'Planner.LocalStore/clear \u2014 '
          'local drafts and courses removed.',
    );
  }

  Future<void> _setSubscribed(Map<String, dynamic> course) async {
    final token = _token;
    if (token == null || inFolderMode) return;
    final subscribed = course['is_subscribed'] == true;
    try {
      final update = subscribed
          ? widget.client.unsubscribeCourse
          : widget.client.subscribeCourse;
      final result = await update(token, course['id'] as int);
      if (!mounted || _token != token) return;
      _courseChanged({...course, ...result, 'is_subscribed': !subscribed});
    } catch (error) {
      if (mounted) showMessage(describeRequestFailure(error));
    }
  }

  void _courseChanged(Map<String, dynamic> updated) {
    final id = updated['id'];
    List<Map<String, dynamic>> replace(List<Map<String, dynamic>> rows) => [
          for (final row in rows) row['id'] == id ? updated : row,
        ];
    if (isLocalCourse(updated)) {
      _localCourses = replace(_localCourses);
    } else {
      _courses = replace(_courses);
    }
    if (_selectedCourse?['id'] == id) _selectedCourse = updated;
    refreshState();
  }

  Future<void> _copyFrontendLogs() async {
    final content = uiLogs.join('\n');
    await Clipboard.setData(ClipboardData(text: content));
    _localStats = {
      ..._localStats,
      'logs_copied': ((_localStats['logs_copied'] as num?)?.toInt() ?? 0) + 1,
    };
    refreshState();
    await persistLocalStats();
    showMessage(
      'Logs copied: Planner.LocalStore/copy_logs \u2014 '
      'frontend debug log now on the clipboard.',
    );
  }

  Future<ActionFeedback> _restoreTemplateCourses() async {
    final token = _token;
    if (token == null || token.isEmpty) {
      return const ActionFeedback(
        message: 'Template courses not restored: '
            'Planner.LocalStore/restore_templates \u2014 '
            'no cloud session; sign in with an admin account first.',
        isError: true,
      );
    }
    try {
      final result = await widget.client.restoreTemplateCourses(token);
      await _loadInitialData();
      final serverMessage = result['message']?.toString();
      final message = serverMessage != null && serverMessage.isNotEmpty
          ? 'Template courses restored: '
              'Planner.LocalStore/restore_templates \u2014 $serverMessage'
          : 'Template courses restored: '
              'Planner.LocalStore/restore_templates \u2014 '
              'server seeded default planner template tree.';
      log(
        level: DebugLogLevel.info,
        source: 'Planner.LocalStore/restore_templates',
        message: message,
      );
      return ActionFeedback(message: message);
    } catch (error) {
      final cause = error.toString().replaceFirst('Exception: ', '');
      log(
        level: DebugLogLevel.error,
        source: 'Planner.LocalStore/restore_templates',
        message: 'Template courses not restored: '
            'Planner.LocalStore/restore_templates \u2014 $cause.',
      );
      return ActionFeedback(
        message: 'Template courses not restored: '
            'Planner.LocalStore/restore_templates \u2014 $cause.',
        isError: true,
      );
    }
  }

  Future<ActionFeedback> _updateCourseMeta(
    Map<String, dynamic> course,
    Map<String, dynamic> payload,
  ) async {
    try {
      if (isLocalCourse(course)) {
        _courseChanged({
          ...course,
          ...payload,
          'last_edit': DateTime.now().toUtc().toIso8601String(),
        });
        await persistLocalCourses();
      } else {
        final updated = await widget.client.updateCourse(
          _token!,
          course['id'] as int,
          payload,
        );
        _courseChanged(
          decorateRemoteCourse({...course, ...payload, ...updated}),
        );
      }
      return const ActionFeedback(message: 'Course updated.');
    } catch (error) {
      return ActionFeedback(
        message:
            'Course not updated: Planner.Sync.Courses/update — ${describeRequestFailure(error)}.',
        isError: true,
      );
    }
  }

  /// Owner-only: hand a course to another creator (#11). On success the
  /// course leaves this account, so the owned list is refreshed.
  Future<ActionFeedback> _transferCourseOwnership(
    Map<String, dynamic> course,
    String target,
  ) async {
    final token = _token;
    if (token == null || token.isEmpty) {
      return const ActionFeedback(
        message: 'Sign in to transfer a course.',
        isError: true,
      );
    }
    final courseId = (course['id'] as num?)?.toInt();
    if (courseId == null || courseId < 0) {
      return const ActionFeedback(
        message: 'Local courses have no cloud ownership to transfer.',
        isError: true,
      );
    }
    final recipient = target.trim();
    if (recipient.isEmpty) {
      return const ActionFeedback(
        message: "Enter the recipient's username or email.",
        isError: true,
      );
    }
    try {
      final result = await widget.client.transferCourse(
        token,
        courseId,
        recipient,
      );
      _courses = _courses.where((c) => c['id'] != courseId).toList();
      _closeCourse();
      await _loadInitialData();
      final clearedGit = result['git_binding_cleared'] == true;
      return ActionFeedback(
        message: 'Course transferred to "$recipient".'
            '${clearedGit ? ' Its GitHub binding was cleared.' : ''}',
      );
    } catch (error) {
      final cause = error.toString().replaceFirst('Exception: ', '');
      return ActionFeedback(
        message:
            'Course not transferred: Planner.Sync.Courses/transfer — $cause.',
        isError: true,
      );
    }
  }
}
