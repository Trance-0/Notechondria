part of notechondria_frontend;

/// Per-tab page switch for the portal shell. Moved verbatim out of
/// `app_shell.dart` in 0.1.198 to keep that file under the AGENTS.md
/// 1000-line cap.
extension _AppShellBuildPageX on _AppShellState {
  Widget _buildPage() {
    switch (_selectedIndex) {
      case 0:
        return _buildFeed(_discover);
      case 1:
        return _buildFeed(_mine);
      case 2:
        return _CoursePage(
          courses: _courses,
          localCourses: _showDeviceContent ? _localCourses : const [],
          selectedCourse: _selectedCourse,
          notes: isLocalCourse(_selectedCourse) && _showDeviceContent
              ? _localNotesForCourse(_selectedCourse!)
              : _courseNotes,
          notesLoading: _courseNotesLoading,
          notesHasMore: _courseNotesHasMore,
          notesLoadingMore: _courseNotesLoadingMore,
          onLoadMoreNotes: _loadMoreCourseNotes,
          localNotes: _showDeviceContent ? _localDrafts : const [],
          onCreateNote: (section) => _composeNote(
              courseId: _selectedCourse?['id'] as int?, section: section),
          noteActions: _noteMenu,
          isAuthenticated: _token != null && _token!.isNotEmpty,
          apiBaseUrl: _localSettings['api_base_url']?.toString() ??
              _httpClient?.baseUrl,
          onCourseChanged: _selectCourse,
          onCreateCourse: _createCourse,
          onSyncLocalData: _syncAllLocalData,
          onSubscribe: _subscribeToCourse,
          onUnsubscribe: _unsubscribeFromCourse,
          onOpenRoutedNote: _openNoteViewer,
          courseOpen: _courseOpen,
          onCloseCourse: () {
            _courseOpen = false;
            _syncTabUrl();
            refreshState();
          },
          library: knowledgeLibrary,
          folder: _folder,
          inFolderMode: inFolderMode,
          initialModuleKey: widget.initialModuleKey,
          onEditCourse: _updateCourseMeta,
          onTransferCourse: cloudOnly(_transferCourseOwnership),
        );
      case 4:
        return _SettingsPage(
          profile: _profile,
          settings: _settings,
          localSettings: _localSettings,
          localStats: _localStats,
          deletedNotes: _deletedNotes,
          onSave: _updateSettings,
          onLogout: logout,
          onLogin: login,
          onReplayTour: _replayOnboarding,
          currentLocale: _localSettings['locale']?.toString() ?? 'system',
          onSetLocale: _setLocale,
          onProbeStorageArch: _probeStorageArch,
          // Folder mode (local folder 2.7, 9.3): cloud-only controls get a
          // null callback, so the settings pages hide or disable them.
          casdoorOrgLoginUrl: cloudOnly(_casdoorOrgLoginUrl),
          onCasdoorLogin:
              cloudOnly(() => launchOAuth('casdoor', intent: 'login')),
          localFolderOption: _folderSignInOption(),
          localFolderCard: _folderStatusCard(),
          onPing: _pingThroughFolderClient,
          onBindCasdoor: cloudOnly((_casdoorConfigured && _token != null)
              ? () => launchOAuth('casdoor', intent: 'bind')
              : null),
          onUnlinkCasdoor: cloudOnly((_casdoorConfigured && _token != null)
              ? () async {
                  try {
                    await widget.client.casdoorUnlink(_token!);
                    if (mounted) {
                      _settings = {
                        ..._settings ?? <String, dynamic>{},
                        'casdoor_linked': false,
                      };
                      refreshState();
                    }
                  } catch (_) {/* swallowed; UI stays stale */}
                }
              : null),
          onRestoreDeletedNote: _restoreDeletedNote,
          onEmptyDeletedNotes: _emptyDeletedNotes,
          onCopyLogs: _copyFrontendLogs,
          onUploadAvatar: _uploadAvatar,
          onSyncLocalData: _syncAllLocalData,
          onPullCloudData:
              cloudOnlyAction(_pullCloudNotesToLocal, _folderPullNotNeeded),
          onClearLocalCache: _clearLocalCache,
          onClearLocalData: _clearLocalData,
          onRestoreTemplateCourses: cloudOnlyAction(_restoreTemplateCourses,
              LocalFolderMessages.templateCoursesNotRestored),
          onOpenLocalRecycleBin: _openLocalRecycleBinDialog,
          localTrashedDraftCount: _localTrashedDrafts.length,
          localTrashedCourseCount: _localTrashedCourses.length,
          onOfflineModeChanged: cloudOnly(_setOfflineMode),
          onApplyLocalSettings: _applyLocalAppSettings,
          localDraftCount: _localDrafts.length,
          localCourseCount: _localCourses.length,
          apiBaseUrl: _localSettings['api_base_url']?.toString() ??
              _httpClient?.baseUrl,
          debugSnapshotListenable: _httpClient?.debugSnapshot,
          debugHistoryListenable: _httpClient?.debugHistory,
          debugLogController: logController,
          uiLogs: uiLogs,
          onRotateApiKey: cloudOnly(_token != null
              ? () async {
                  try {
                    final result = await widget.client.rotateApiKey(_token!);
                    final newPrefix =
                        result['api_key_prefix']?.toString() ?? '';
                    if (newPrefix.isNotEmpty && mounted) {
                      _settings = {
                        ..._settings ?? <String, dynamic>{},
                        'api_key_prefix': newPrefix,
                      };
                      refreshState();
                    }
                    log(
                      level: DebugLogLevel.info,
                      source: 'Portal.UI',
                      message: 'API key rotated: Portal.UI/api_key.rotate — '
                          'the old key is no longer valid.',
                    );
                    return result;
                  } catch (e) {
                    // A stale Casdoor session is the common cause: the app
                    // renders from local cache so it looks signed in, but
                    // this direct server call 401s. Log the effective cause
                    // so the Debug log explains the SnackBar.
                    log(
                      level: DebugLogLevel.warning,
                      source: 'Portal.UI',
                      message: 'API key was NOT rotated: '
                          'Portal.UI/api_key.rotate — '
                          '${e.toString().replaceFirst('Exception: ', '')} '
                          '(if this is a 401, the sign-in session has '
                          'expired — sign in again and retry).',
                    );
                    rethrow;
                  }
                }
              : null),
          onSaveMcpSkill: cloudOnly(_token != null
              ? (String skillMd) async {
                  try {
                    final result = await widget.client.updateSettings(
                      _token!,
                      {'mcp_skill_md': skillMd},
                    );
                    if (mounted) {
                      _settings = {
                        ..._settings ?? <String, dynamic>{},
                        'mcp_skill_md':
                            result['mcp_skill_md']?.toString() ?? skillMd,
                      };
                      refreshState();
                    }
                    return const ActionFeedback(
                      message: 'Agent skill saved.',
                    );
                  } catch (e) {
                    final msg = e.toString().replaceFirst('Exception: ', '');
                    return ActionFeedback(
                      message: 'Agent skill not saved: '
                          'Portal.Settings/skill.save — $msg.',
                      isError: true,
                    );
                  }
                }
              : null),
          // Folder mode sends no GitHub status request until Phase 5 (9.3).
          courseSyncBuilder: githubCourseSyncBuilder(_courses),
          githubSyncCardBuilder: cloudOnly(_token != null
              ? () => GithubSyncExperimentalCard(
                    key: ObjectKey(_token),
                    apiBaseUrl: _httpClient?.baseUrl,
                    onLoadStatus: () => widget.client.githubSyncStatus(_token!),
                    onListRepos: () => widget.client.githubSyncRepos(_token!),
                    onConnect: (payload) =>
                        widget.client.githubSyncCallback(_token!, payload),
                    onPushNow: ({bool includeAssets = false}) =>
                        widget.client.githubSyncPush(
                      _token!,
                      includeAssets: includeAssets,
                    ),
                    onDisconnect: () =>
                        widget.client.githubSyncDisconnect(_token!),
                  )
              : null),
          onExportLocalData: _exportLocalArchive,
          onRestoreFromLocalImport: cloudOnly(_restoreFromLocalImport),
        );
      default:
        return const SizedBox.shrink();
    }
  }
}
