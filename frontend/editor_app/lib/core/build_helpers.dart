part of notechondria_frontend;

/// Build-helpers for the main scaffold: compact (mobile/narrow drawer)
/// + wide (side-navigation rail) layouts, category row rendering for
/// the drawer and sidebar, the body switcher that picks between
/// library / editor / settings pages, and the page-routed content
/// wrapper. Extracted from `app_shell.dart` so that file stays closer
/// to the AGENTS.md §1.5 1000-line ceiling. The top-level `build()`
/// stays on `_AppShellState` because Flutter requires it as an
/// override; everything it delegates to lives here.
extension _AppShellBuildHelpersX on _AppShellState {
  Widget _buildCompactScaffold(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final settings = _selectedIndex == 4;
    final label = _uncategorizedSelected
        ? buildUncategorizedFolder()['title'].toString()
        : _selectedCourse?['title']?.toString() ?? l10n.navAllNotes;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          settings ? l10n.navSettings : label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        leading: settings
            ? BackButton(onPressed: () => _selectActualIndex(1))
            : Builder(
                builder: (ctx) => IconButton(
                  icon: const Icon(Icons.menu),
                  tooltip: l10n.navNavigation,
                  onPressed: () => Scaffold.of(ctx).openDrawer(),
                ),
              ),
        actions: [
          if (!settings)
            IconButton(
              tooltip: l10n.navSettings,
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => _selectActualIndex(4),
            ),
        ],
      ),
      drawer: Drawer(child: SafeArea(child: _sidebar(context, drawer: true))),
      body: SafeArea(top: false, child: _buildBody()),
    );
  }

  Widget _buildWideScaffold(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            Material(
              color: colors.surface,
              child: SizedBox(width: 248, child: _sidebar(context)),
            ),
            VerticalDivider(width: 1, color: colors.outlineVariant),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  /// Only the handle starts a drag. A swipe on the row scrolls normally
  /// and long-press / secondary click still opens category actions.
  Widget _sidebar(BuildContext context, {bool drawer = false}) {
    final l10n = AppLocalizations.of(context);
    final categories = _allCategories;
    final inbox = categories.first;
    final draggable = categories.skip(1).toList(growable: false);
    void close() {
      if (drawer) Navigator.of(context).pop();
    }

    Widget category(Map<String, dynamic> item) {
      final isInbox = _isUncategorizedFolder(item);
      void edit() {
        close();
        _promptEditCategory(item);
      }

      return GestureDetector(
        onLongPress: edit,
        onSecondaryTap: edit,
        child: SidebarItem(
          label: item['title']?.toString() ?? l10n.navCategories,
          icon: _courseIcon(item),
          selected: _selectedIndex == 1 &&
              (isInbox
                  ? _uncategorizedSelected
                  : !_uncategorizedSelected &&
                      _selectedCategoryId == item['id']),
          onTap: () {
            close();
            _selectCourse(item);
          },
        ),
      );
    }

    return ReorderableListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
      buildDefaultDragHandles: false,
      header: Column(
        children: [
          SidebarItem(
            icon: Icons.menu_book_outlined,
            label: l10n.navAllNotes,
            selected: _selectedIndex == 1 &&
                _selectedCategoryId == null &&
                !_uncategorizedSelected,
            onTap: () {
              close();
              _selectCourse(null);
            },
          ),
          category(inbox),
          const Divider(),
          Row(
            children: [
              Expanded(
                child: TextButton.icon(
                  onPressed: () {
                    _coursePanelExpanded = !_coursePanelExpanded;
                    refreshState();
                  },
                  icon: Icon(
                    _coursePanelExpanded
                        ? Icons.expand_less
                        : Icons.expand_more,
                  ),
                  label: Text(
                    l10n.navCategories,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              IconButton(
                onPressed: () {
                  close();
                  _promptCreateCategory();
                },
                icon: const Icon(Icons.create_new_folder_outlined),
                tooltip: l10n.navNewCategory,
              ),
            ],
          ),
        ],
      ),
      itemCount: _coursePanelExpanded ? draggable.length : 0,
      itemBuilder: (context, index) {
        final item = draggable[index];
        return Row(
          key: ValueKey('category-${item['id']}'),
          children: [
            Expanded(child: category(item)),
            ReorderableDragStartListener(
              index: index,
              child: const SizedBox.square(
                dimension: 44,
                child: Icon(Icons.drag_indicator, size: 20),
              ),
            ),
          ],
        );
      },
      onReorder: (from, to) {
        if (to > from) to--;
        final order = [...draggable];
        order.insert(to, order.removeAt(from));
        _reorderCategories(order);
      },
      footer: Column(
        children: [
          const Divider(),
          SidebarItem(
            icon: Icons.settings_outlined,
            label: l10n.navSettings,
            selected: _selectedIndex == 4,
            onTap: () {
              close();
              _selectActualIndex(4);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      child: SelectionArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VersionUpdateBanner(
              frontendVersion: _kAppVersion,
              probe: _probeBackendVersion,
            ),
            // Never under the splash: one loading surface at a time.
            if (_isLoading && !_showSplash)
              const LinearProgressIndicator(minHeight: 2),
            if (_errorMessage != null)
              LoadErrorBanner(
                message: _errorMessage!,
                source: 'Editor.Startup/initial_data',
                onWorkOffline:
                    !inFolderMode && _localSettings['offline_mode'] != true
                        ? _workOffline
                        : null,
                onRetry: _retryStartup,
                onDismiss: () {
                  _errorMessage = null;
                  refreshState();
                },
              ),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                transitionBuilder: (child, animation) {
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0.03, 0),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  );
                },
                child: KeyedSubtree(
                  key: ValueKey<int>(_selectedIndex),
                  child: _buildPage(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPage() {
    switch (_selectedIndex) {
      case 1:
        return _buildLibrary(context);
      case 4:
        return _SettingsPage(
          profile: _profile,
          courseSyncBuilder: githubCourseSyncBuilder(_courses),
          canSync: _maySync && !_folderPending,
          settings: _settings,
          localSettings: _localSettings,
          localStats: _localStats,
          deletedNotes: _deletedNotes,
          onSave: _updateSettings,
          onLogout: logout,
          onLogin: login,
          // Folder mode (local folder 2.7, 9.3): cloud-only controls get a
          // null callback, so the settings pages hide or disable them.
          onCasdoorLogin:
              cloudOnly(() => launchOAuth('casdoor', intent: 'login')),
          casdoorOrgLoginUrl: cloudOnly(_casdoorOrgLoginUrl),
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
                      if (mounted)
                        showCopyableSnackBar(
                          context,
                          'Account not unlinked: Editor.Auth/unlink — ${describeRequestFailure(error)}.',
                          isError: true,
                        );
                    }
                  }
                : null,
          ),
          onRotateApiKey: cloudOnly(
            _token != null
                ? () async {
                    try {
                      final result = await widget.client.rotateApiKey(_token!);
                      // Merge the new prefix into the in-memory settings so the
                      // UI shows the updated masked value after rebuild.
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
                        source: 'Editor.UI',
                        message: 'API key rotated: Editor.UI/api_key.rotate — '
                            'the previous key is now invalid.',
                      );
                      return result;
                    } catch (e) {
                      // A stale Casdoor session is the common cause: the app
                      // renders from local cache so it looks signed in, but
                      // this direct server call 401s. Log the effective cause
                      // so the Debug log explains the SnackBar.
                      log(
                        level: DebugLogLevel.warning,
                        source: 'Editor.UI',
                        message: 'API key was NOT rotated: '
                            'Editor.UI/api_key.rotate — '
                            '${e.toString().replaceFirst('Exception: ', '')} '
                            '(if this is a 401, the sign-in session has '
                            'expired — sign in again and retry).',
                      );
                      rethrow;
                    }
                  }
                : null,
          ),
          onSaveMcpSkill: cloudOnly(
            _token != null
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
                            'Editor.Settings/skill.save — $msg.',
                        isError: true,
                      );
                    }
                  }
                : null,
          ),
          // Folder mode sends no GitHub status request until Phase 5 (9.3).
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
          onRestoreDeletedNote: _restoreDeletedNote,
          onEmptyDeletedNotes: _emptyDeletedNotes,
          onCopyLogs: _copyFrontendLogs,
          onUploadAvatar: _uploadAvatar,
          onSyncLocalData: _syncAllLocalData,
          onPullCloudData:
              cloudOnlyAction(_pullCloudNotesToLocal, _folderPullNotNeeded),
          onClearLocalData: _clearLocalData,
          onRestoreTemplateCourses: cloudOnlyAction(_restoreTemplateCourses,
              LocalFolderMessages.templateCoursesNotRestored),
          onRestoreLocalStarterTemplate: _restoreLocalStarterTemplate,
          onExportLocalData: _exportLocalArchive,
          onRestoreFromLocalImport: cloudOnly(_restoreFromLocalImport),
          onImportAppleJournal: _importAppleJournalArchive,
          onClearLegacyStorage: _clearLegacySharedStorage,
          onReplayTour: _replayOnboarding,
          onSetLocale: _setLocale,
          currentLocale: _localSettings['locale']?.toString() ?? 'system',
          onProbeStorageArch: cloudOnly(_probeStorageArch),
          onOpenLocalRecycleBin: _openLocalRecycleBinDialog,
          localTrashedDraftCount: _localTrashedDrafts.length,
          localTrashedCourseCount: _localTrashedCourses.length,
          onOfflineModeChanged: cloudOnly(_setOfflineMode),
          localDraftCount: _localDrafts.length,
          localCourseCount: _localCourses.length,
          apiBaseUrl: _localSettings['api_base_url']?.toString() ??
              _httpClient?.baseUrl,
          debugSnapshotListenable: _httpClient?.debugSnapshot,
          debugHistoryListenable: _httpClient?.debugHistory,
          debugLogController: logController,
          uiLogs: uiLogs,
        );
      default:
        return const SizedBox.shrink();
    }
  }

  /// Build the synthetic uncategorized folder row that pins to the
  /// top of the sidebar. Carries `is_uncategorized: true` so action
  /// guards can identify it, and a `null` `id` so it never collides
  /// with a real Course row. Label comes from the user's profile
  /// (`Creator.uncategorized_folder_name`, default "Inbox") which the
  /// auth payload exposes verbatim — falls back to "Inbox" when the
  /// payload is missing it (anonymous, or pre-0.1.120 SPA build).
  Map<String, dynamic> buildUncategorizedFolder() {
    final label =
        (_settings?['uncategorized_folder_name']?.toString().trim() ?? '')
                .isNotEmpty
            ? _settings!['uncategorized_folder_name']!.toString().trim()
            : 'Inbox';
    return <String, dynamic>{
      'id': null,
      'title': label,
      'is_uncategorized': true,
    };
  }
}
