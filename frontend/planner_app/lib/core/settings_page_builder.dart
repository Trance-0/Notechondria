part of notechondria_frontend;

extension _LibrarySettings on _AppShellState {
  Widget _buildSettings() {
    return _SettingsPage(
      profile: _profile,
      courseSyncBuilder: githubCourseSyncBuilder(_courses),
      settings: _settings,
      localSettings: _localSettings,
      deletedNotes: _deletedNotes,
      onSave: _updateSettings,
      onLogout: logout,
      onLogin: login,
      onReplayTour: _replayOnboarding,
      currentLocale: _localSettings['locale']?.toString() ?? 'system',
      onSetLocale: _setLocale,
      onProbeStorageArch: _offline || inFolderMode ? null : _probeStorageArch,
      // Folder mode (local folder 2.7, 9.3): cloud-only controls get a
      // null callback, so the settings page hides or disables them.
      casdoorOrgLoginUrl: cloudOnly(_casdoorOrgLoginUrl),
      onCasdoorLogin: cloudOnly(() => launchOAuth('casdoor', intent: 'login')),
      localFolderOption: _folderSignInOption(),
      localFolderCard: _folderStatusCard(),
      onPing: _pingThroughFolderClient,
      onBindCasdoor: cloudOnly(
        (_casdoorConfigured && _token != null)
            ? () => launchOAuth('casdoor', intent: 'bind')
            : null,
      ),
      onUnlinkCasdoor: cloudOnly(
        (_casdoorConfigured && _token != null)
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
                } catch (error) {
                  showMessage(
                    'Account not unlinked: Planner.Auth/unlink — '
                    '${describeRequestFailure(error)}.',
                  );
                }
              }
            : null,
      ),
      onRestoreDeletedNote: _restoreDeletedNote,
      onEmptyDeletedNotes: _emptyDeletedNotes,
      onCopyLogs: _copyFrontendLogs,
      onUploadAvatar: _uploadAvatar,
      onSyncLocalData: _syncAllLocalData,
      onPullCloudData: cloudOnlyAction(
        _pullCloudNotesToLocal,
        _folderPullNotNeeded,
      ),
      onClearLocalCache: _clearLocalCache,
      onClearLocalData: _clearLocalData,
      onRestoreTemplateCourses: cloudOnlyAction(
        _restoreTemplateCourses,
        LocalFolderMessages.templateCoursesNotRestored,
      ),
      onOpenLocalRecycleBin: _openLocalRecycleBinDialog,
      localTrashedDraftCount: _localTrashedDrafts.length,
      localTrashedCourseCount: _localTrashedCourses.length,
      onOfflineModeChanged: cloudOnly(_setOfflineMode),
      localDraftCount: _localDrafts.length,
      localCourseCount: _localCourses.length,
      apiBaseUrl:
          _localSettings['api_base_url']?.toString() ?? _httpClient?.baseUrl,
      debugLogController: logController,
      onExportLocalData: _exportLocalArchive,
      onRestoreFromLocalImport: cloudOnly(_restoreFromLocalImport),
      onSaveMcpSkill: cloudOnly(
        _token != null
            ? (String skillMd) async {
                try {
                  final result = await widget.client.updateSettings(_token!, {
                    'mcp_skill_md': skillMd,
                  });
                  if (mounted) {
                    _settings = {
                      ..._settings ?? <String, dynamic>{},
                      'mcp_skill_md':
                          result['mcp_skill_md']?.toString() ?? skillMd,
                    };
                    refreshState();
                  }
                  return const ActionFeedback(
                    message:
                        'Agent skill saved: Planner.Sync.Settings/skill.save — changes synced.',
                  );
                } catch (e) {
                  final msg = e.toString().replaceFirst('Exception: ', '');
                  return ActionFeedback(
                    message: 'Agent skill not saved: '
                        'Planner.Sync.Settings/skill.save — $msg.',
                    isError: true,
                  );
                }
              }
            : null,
      ),
      // Folder mode sends no GitHub status request until Phase 5 (9.3).
      githubSyncCardBuilder: cloudOnly(
        _token != null
            ? () => GithubSyncExperimentalCard(
                  key: ObjectKey(_token),
                  apiBaseUrl: _httpClient?.baseUrl,
                  onLoadStatus: () => widget.client.githubSyncStatus(_token!),
                  onListRepos: () => widget.client.githubSyncRepos(_token!),
                  onConnect: (payload) =>
                      widget.client.githubSyncCallback(_token!, payload),
                  onPushNow: ({bool includeAssets = false}) => widget.client
                      .githubSyncPush(_token!, includeAssets: includeAssets),
                  onDisconnect: () =>
                      widget.client.githubSyncDisconnect(_token!),
                )
            : null,
      ),
    );
  }
}
