part of notechondria_frontend;

/// Maintenance actions.
extension _AppShellMaintenanceX on _AppShellState {
  Future<void> _deleteNoteToRecycleBin(Map<String, dynamic> note) async {
    final noteId = (note['id'] as num?)?.toInt();
    if (noteId == null) {
      return;
    }
    if (noteId < 0) {
      await _moveDraftToLocalTrash(note);
      _localDrafts = _localDrafts
          .where((item) => item['id'] != noteId)
          .toList(growable: false);
      await persistLocalDrafts();
      await knowledgeLibrary.forget(note);
      refreshState();
      log(
        level: DebugLogLevel.info,
        source: 'Portal.Sync.Notes/delete_local',
        message: "Local draft deleted: "
            "Portal.Sync.Notes/delete_local \u2014 "
            "'${note['title']}' moved to this device's recycle bin.",
      );
      return;
    }
    final token = _token;
    if (token == null || token.isEmpty) {
      throw Exception(
        'Note not deleted: '
        'Portal.Sync.Notes/delete \u2014 '
        'no cloud session; sign in first.',
      );
    }
    await widget.client.deleteNote(token, noteId);
    if (!mounted || token != _token) return;
    _updateFeeds(note, remove: true);
    await knowledgeLibrary.forget(note);
    _deletedNotes = await widget.client.getDeletedNotes(token);
    refreshState();
    log(
      level: DebugLogLevel.info,
      source: 'Portal.Sync.Notes/delete',
      message: "Note moved to recycle bin: "
          "Portal.Sync.Notes/delete \u2014 "
          "'${note['title']}' moved to the recycle bin.",
    );
  }

  Future<void> _restoreDeletedNote(Map<String, dynamic> note) async {
    final token = _token;
    if (token == null || token.isEmpty) {
      throw Exception(
        'Note not restored: '
        'Portal.Sync.Notes/restore \u2014 '
        'no cloud session; sign in first.',
      );
    }
    final noteId = (note['id'] as num?)?.toInt();
    if (noteId == null) {
      return;
    }
    await widget.client.restoreDeletedNote(token, noteId);
    _deletedNotes = await widget.client.getDeletedNotes(token);
    if (mounted && token == _token) {
      _mine.loaded = _discover.loaded = false;
      await _loadFeed(_selectedIndex == 1 ? _mine : _discover);
    }
    refreshState();
    log(
      level: DebugLogLevel.info,
      source: 'Portal.Sync.Notes/restore',
      message: "Note restored: Portal.Sync.Notes/restore \u2014 "
          "'${note['title']}' removed from the recycle bin.",
    );
  }

  Future<void> _emptyDeletedNotes() async {
    final token = _token;
    if (token == null || token.isEmpty) {
      throw Exception(
        'Recycle bin not emptied: '
        'Portal.Sync.Notes/empty_trash \u2014 '
        'no cloud session; sign in first.',
      );
    }
    await widget.client.emptyDeletedNotes(token);
    _deletedNotes = const [];
    refreshState();
    log(
      level: DebugLogLevel.info,
      source: 'Portal.Sync.Notes/empty_trash',
      message: 'Recycle bin emptied: Portal.Sync.Notes/empty_trash \u2014 '
          'all notes in the recycle bin removed.',
    );
  }

  Future<void> _syncAllLocalCourses() async {
    if (_localCourses.isEmpty) {
      return;
    }
    // Per-item try/catch so one failing course doesn't abort the
    // loop and orphan later items.
    for (final course in List<Map<String, dynamic>>.from(_localCourses)) {
      try {
        await _syncLocalCourse(course);
      } catch (error) {
        log(
          level: DebugLogLevel.warning,
          source: 'Portal.Sync.Courses/push',
          message: 'Local category not synced: '
              'Portal.Sync.Courses/push \u2014 '
              "'${course['title']}' "
              '(${error.toString().replaceFirst('Exception: ', '')}). '
              'The local copy is still available on this device.',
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
          source: 'Portal.Sync.Notes/push',
          message: 'Local draft not synced: '
              'Portal.Sync.Notes/push \u2014 '
              "'${draft['title']}' "
              '($cause). '
              'The local copy is still available on this device.',
        );
        _localDrafts = _localDrafts
            .map((item) => item['id'] == draft['id']
                ? {
                    ...item,
                    'last_sync_error': cause,
                    'last_sync_attempt_at':
                        DateTime.now().toUtc().toIso8601String(),
                  }
                : item)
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
      const src = 'Portal.Sync.Notes/push_all';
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
            'Portal.Sync.Notes/push_all \u2014 '
            'no cloud session; sign in first.',
        isError: true,
      );
    }
    try {
      await _syncAllLocalCourses();
      await _syncAllLocalDrafts();
      await _loadInitialData();
      final failed = _localDrafts.where((draft) =>
          draft['last_sync_error'] != null).toList();
      final feedback = _localCourses.isNotEmpty || failed.isNotEmpty
          ? ActionFeedback(
              message: 'Some items remain on this device: '
                  'Portal.Sync.Notes/push_all — '
                  '${_localCourses.length} courses, ${failed.length} drafts. '
                  '${failed.firstOrNull?['last_sync_error'] ?? ''}',
              isError: true)
          : const ActionFeedback(message: 'Local courses and notes synced.');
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
        source: 'Portal.Sync.Notes/push_all',
        message: 'Local data not synced: '
            'Portal.Sync.Notes/push_all \u2014 $cause.',
      );
      if (announce) {
        showMessage(
          'Local data not synced: '
          'Portal.Sync.Notes/push_all \u2014 $cause.',
        );
      }
      return ActionFeedback(
          message: 'Local data not synced: '
              'Portal.Sync.Notes/push_all \u2014 $cause.',
          isError: true);
    }
  }

  Future<ActionFeedback> _clearLocalCache() async {
    _localCache = {..._LocalAppStore.defaultCache(), ..._archivedItems};
    _frontPage = _localCourses.isNotEmpty
        ? frontPageFallbackPayload(const [])
        : const <String, dynamic>{};
    _courses = const [];
    _discover.clear();
    _mine.clear();
    _courseNotes = isLocalCourse(_selectedCourse)
        ? _localNotesForCourse(_selectedCourse!)
        : const [];
    _selectedCourse = isLocalCourse(_selectedCourse)
        ? _selectedCourse
        : _chooseDefaultCourse(
            remoteCourses: const [],
            localCourses: _localCourses,
            frontPage: _frontPage,
          );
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
      source: 'Portal.LocalStore/clear_cache',
      message: 'Cached remote data cleared: '
          'Portal.LocalStore/clear_cache \u2014 '
          'feed and courses cleared. Your local drafts are unchanged.',
    );
    return const ActionFeedback(
        message: 'Cached remote data cleared: '
            'Portal.LocalStore/clear_cache \u2014 '
            'cloud rows wiped; local drafts kept.');
  }

  Future<ActionFeedback> _clearLocalData() async {
    _localDrafts = const [];
    _localCourses = const [];
    _localTrashedDrafts = const [];
    _localTrashedCourses = const [];
    _selectedNote = null;
    if (_selectedCourse != null && isLocalCourse(_selectedCourse)) {
      _selectedCourse = _chooseDefaultCourse(
        remoteCourses: _courses,
        localCourses: const [],
        frontPage: _frontPage,
      );
      _courseNotes = _selectedCourse == null || isLocalCourse(_selectedCourse)
          ? const []
          : _courseNotes;
    }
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
      source: 'Portal.LocalStore/clear',
      message: 'Local data cleared: Portal.LocalStore/clear \u2014 '
          'local drafts and local courses wiped.',
    );
    return const ActionFeedback(
        message: 'Local data cleared: '
            'Portal.LocalStore/clear \u2014 '
            'local drafts and local courses removed.');
  }

  Future<void> _subscribeToCourse(Map<String, dynamic> course) async {
    final token = _token;
    if (token == null || token.isEmpty) {
      throw Exception(
        'Course not subscribed: '
        'Portal.Sync.Courses/subscribe \u2014 '
        'no cloud session; sign in first.',
      );
    }
    await widget.client.subscribeCourse(token, course['id'] as int);
    await _loadInitialData();
  }

  Future<void> _unsubscribeFromCourse(Map<String, dynamic> course) async {
    final token = _token;
    if (token == null || token.isEmpty) {
      throw Exception(
        'Course not unsubscribed: '
        'Portal.Sync.Courses/unsubscribe \u2014 '
        'no cloud session; sign in first.',
      );
    }
    await widget.client.unsubscribeCourse(token, course['id'] as int);
    await _loadInitialData();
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
      'Logs copied: Portal.LocalStore/copy_logs \u2014 '
      'frontend debug log now on the clipboard.',
    );
  }

  Future<ActionFeedback> _restoreTemplateCourses() async {
    final token = _token;
    if (token == null || token.isEmpty) {
      return const ActionFeedback(
        message: 'Template courses not restored: '
            'Portal.LocalStore/restore_templates \u2014 '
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
              'Portal.LocalStore/restore_templates \u2014 $serverMessage'
          : 'Template courses restored: '
              'Portal.LocalStore/restore_templates \u2014 '
              'server seeded default portal template tree.';
      log(
        level: DebugLogLevel.info,
        source: 'Portal.LocalStore/restore_templates',
        message: message,
      );
      showMessage(message);
      return ActionFeedback(message: message);
    } catch (error) {
      final cause = error.toString().replaceFirst('Exception: ', '');
      log(
        level: DebugLogLevel.error,
        source: 'Portal.LocalStore/restore_templates',
        message: 'Template courses not restored: '
            'Portal.LocalStore/restore_templates \u2014 $cause.',
      );
      return ActionFeedback(
          message: 'Template courses not restored: '
              'Portal.LocalStore/restore_templates \u2014 $cause.',
          isError: true);
    }
  }

  /// Update course metadata and refresh the selected course.
  Future<ActionFeedback> _updateCourseMeta(
      Map<String, dynamic> course, Map<String, dynamic> payload) async {
    if (isLocalCourse(course)) {
      final updated = {
        ...course,
        ...payload,
        'last_edit': DateTime.now().toUtc().toIso8601String()
      };
      _localCourses = [
        for (final row in _localCourses)
          row['id'] == course['id'] ? updated : row,
      ];
      if (_selectedCourse?['id'] == course['id']) _selectedCourse = updated;
      await persistLocalCourses();
      refreshState();
      return const ActionFeedback(message: 'Course updated.');
    }
    final token = _token;
    if (token == null || token.isEmpty) {
      return const ActionFeedback(
          message: 'Sign in to edit a course.', isError: true);
    }
    final courseId = (course['id'] as num?)?.toInt();
    if (courseId == null || courseId < 0) {
      return const ActionFeedback(
          message: 'Local courses have no cloud metadata to edit.',
          isError: true);
    }
    try {
      await widget.client.updateCourse(token, courseId, payload);
      final refreshed = (await widget.client.getCourses(token: _token))
          .map(decorateRemoteCourse)
          .toList();
      _courses = refreshed;
      final selectedId = (_selectedCourse?['id'] as num?)?.toInt();
      if (selectedId == courseId) {
        for (final item in refreshed) {
          if ((item['id'] as num?)?.toInt() == courseId) {
            _selectedCourse = item;
            break;
          }
        }
      }
      refreshState();
      return const ActionFeedback(message: 'Course updated.');
    } catch (error) {
      final cause = error.toString().replaceFirst('Exception: ', '');
      return ActionFeedback(
          message: 'Course not updated: Portal.Sync.Courses/update — $cause.',
          isError: true);
    }
  }

  /// Owner-only: hand a course to another creator (#11). On success the
  /// course leaves this account (it is no longer owned), so it drops off
  /// the owned list and the selection clears.
  Future<ActionFeedback> _transferCourseOwnership(
      Map<String, dynamic> course, String target) async {
    final token = _token;
    if (token == null || token.isEmpty) {
      return const ActionFeedback(
          message: 'Sign in to transfer a course.', isError: true);
    }
    final courseId = (course['id'] as num?)?.toInt();
    if (courseId == null || courseId < 0) {
      return const ActionFeedback(
          message: 'Local courses have no cloud ownership to transfer.',
          isError: true);
    }
    final recipient = target.trim();
    if (recipient.isEmpty) {
      return const ActionFeedback(
          message: "Enter the recipient's username or email.", isError: true);
    }
    try {
      final result =
          await widget.client.transferCourse(token, courseId, recipient);
      final refreshed = (await widget.client.getCourses(token: _token))
          .map(decorateRemoteCourse)
          .toList();
      _courses = refreshed;
      if ((_selectedCourse?['id'] as num?)?.toInt() == courseId) {
        _selectedCourse = null;
      }
      refreshState();
      final clearedGit = result['git_binding_cleared'] == true;
      return ActionFeedback(
          message: 'Course transferred to "$recipient".'
              '${clearedGit ? ' Its GitHub binding was cleared.' : ''}');
    } catch (error) {
      final cause = error.toString().replaceFirst('Exception: ', '');
      return ActionFeedback(
          message:
              'Course not transferred: Portal.Sync.Courses/transfer — $cause.',
          isError: true);
    }
  }
}
