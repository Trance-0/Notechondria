part of notechondria_frontend;

class _SettingsPage extends StatefulWidget {
  const _SettingsPage({
    required this.profile,
    required this.settings,
    required this.localSettings,
    required this.deletedNotes,
    required this.onSave,
    required this.onLogout,
    required this.onLogin,
    this.onCasdoorLogin,
    this.casdoorOrgLoginUrl,
    this.onBindCasdoor,
    this.onUnlinkCasdoor,
    required this.onRestoreDeletedNote,
    required this.onEmptyDeletedNotes,
    required this.onCopyLogs,
    required this.onUploadAvatar,
    required this.onSyncLocalData,
    required this.onPullCloudData,
    required this.onClearLocalCache,
    required this.onClearLocalData,
    required this.onRestoreTemplateCourses,
    required this.localDraftCount,
    required this.localCourseCount,
    this.onOpenLocalRecycleBin,
    this.localTrashedDraftCount = 0,
    this.localTrashedCourseCount = 0,
    this.onOfflineModeChanged,
    this.apiBaseUrl,
    this.debugLogController,
    this.onExportLocalData,
    this.onRestoreFromLocalImport,
    this.onSaveMcpSkill,
    this.githubSyncCardBuilder,
    this.courseSyncBuilder,
    this.onReplayTour,
    this.currentLocale,
    this.onSetLocale,
    this.onProbeStorageArch,
    this.localFolderOption,
    this.localFolderCard,
    this.onPing,
  });

  final Map<String, dynamic>? profile;
  final Map<String, dynamic>? settings;
  final Map<String, dynamic> localSettings;
  final List<Map<String, dynamic>> deletedNotes;
  final Future<ActionFeedback> Function(
    String username,
    String email,
    String motto,
    String socialLink,
    String editorMode,
    String themePreset,
    String themeMode,
    String apiBaseUrl,
  ) onSave;
  final Future<void> Function() onLogout;
  final Future<ActionFeedback> Function(String email, String password) onLogin;

  /// Replays the first-run onboarding tour from the App preferences
  /// card. Null hides the row.
  final VoidCallback? onReplayTour;

  /// Persisted Language value ('system' | 'en' | 'zh') and the
  /// apply-immediately callback. When both are non-null the App
  /// preferences card renders a Language dropdown; picking a value
  /// fires `onSetLocale`, which persists `locale` and rebuilds the
  /// `MaterialApp` with the new locale (mirrors the editor).
  final String? currentLocale;
  final Future<void> Function(String locale)? onSetLocale;

  /// Probes the backend handshake for its media-storage architecture
  /// label, shown on the shared `StorageUsageCard`. Null hides the line.
  final Future<String?> Function()? onProbeStorageArch;

  /// Triggers Casdoor SSO. Null in shadow mode (no `CASDOOR_*` env
  /// vars). See `docs/integrations/casdoor-migration.md`.
  final VoidCallback? onCasdoorLogin;

  /// Casdoor org-login page URL, e.g.
  /// `https://auth.trance-0.com/login/notechondria`. Built in
  /// `_AppShellState` from the `endpoint` + `organization` fields
  /// returned by `/api/v1/auth/casdoor/config/`. Threaded through to
  /// `AuthHub` so its "Login via third party" + "Sign up via Casdoor"
  /// CTAs can redirect the browser there. Null when the backend has
  /// no Casdoor config.
  final String? casdoorOrgLoginUrl;

  /// Triggers Casdoor account binding. Null in shadow mode.
  final VoidCallback? onBindCasdoor;
  final Future<void> Function()? onUnlinkCasdoor;
  final Future<void> Function(Map<String, dynamic> note) onRestoreDeletedNote;
  final Future<void> Function() onEmptyDeletedNotes;
  final Future<void> Function() onCopyLogs;
  final Future<ActionFeedback> Function() onUploadAvatar;
  final Future<ActionFeedback> Function({bool announce}) onSyncLocalData;
  final Future<ActionFeedback> Function() onPullCloudData;
  final Future<ActionFeedback> Function() onClearLocalCache;
  final Future<ActionFeedback> Function() onClearLocalData;
  final Future<ActionFeedback> Function() onRestoreTemplateCourses;

  /// Called when the user flips the offline-mode switch. The host
  /// app_shell is expected to persist the flag via
  /// `_applyLocalAppSettings({'offline_mode': bool})` and re-run
  /// `_loadInitialData` so the new mode takes effect immediately.
  final Future<void> Function(bool offlineMode)? onOfflineModeChanged;

  /// Opens the local recycle-bin browser. See editor_app/modules/
  /// settings.dart for the contract; the bin holds drafts /
  /// categories that were moved to client-side trash after a
  /// successful cloud sync.
  final Future<void> Function()? onOpenLocalRecycleBin;

  /// Recycle-bin counts so the button badge renders without an
  /// extra SharedPreferences hit.
  final int localTrashedDraftCount;
  final int localTrashedCourseCount;

  final int localDraftCount;
  final int localCourseCount;
  final String? apiBaseUrl;
  final DebugLogController? debugLogController;
  final Future<void> Function()? onExportLocalData;
  final Future<void> Function()? onRestoreFromLocalImport;

  /// Persists the user's MCP `skill.md` body to the backend Creator
  /// row. Returns an `ActionFeedback` so the section widget can show a
  /// snackbar. Null when the user is signed out.
  final Future<ActionFeedback> Function(String skillMd)? onSaveMcpSkill;

  /// Builder for the experimental GitHub-Sync card. Constructed in
  /// `app_shell` so the network callbacks bind to the authenticated
  /// client + token. Null when the user is signed out.
  final Widget Function()? githubSyncCardBuilder;
  final Widget Function()? courseSyncBuilder;

  /// Local folder mode (design 1.3, 2.7): the sign-in option for the
  /// signed-out AuthHub, the status card that replaces the account rows in
  /// folder mode, and `ping` through the app's `StorageModeClient`.
  final Widget? localFolderOption;
  final Widget? localFolderCard;
  final Future<PingResult> Function()? onPing;

  @override
  State<_SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<_SettingsPage> {
  late final TextEditingController _usernameController;
  late final TextEditingController _emailController;
  late final TextEditingController _mottoController;
  late final TextEditingController _socialController;
  late final TextEditingController _apiBaseController;
  String _editorMode = 'P';
  String _themePreset = 'teal';
  String _themeMode = 'S';
  ActionFeedback? _saveFeedback;
  bool _saving = false;
  bool _uploadingAvatar = false;

  bool get _isAuthenticated =>
      widget.profile != null && widget.settings != null;

  bool get _isAdmin =>
      widget.profile?['is_superuser'] == true ||
      widget.settings?['is_superuser'] == true;

  @override
  void initState() {
    super.initState();
    _usernameController = TextEditingController(
      text: widget.settings?['username']?.toString() ??
          widget.profile?['username']?.toString() ??
          '',
    );
    _emailController = TextEditingController(
      text: widget.settings?['email']?.toString() ??
          widget.profile?['email']?.toString() ??
          '',
    );
    _mottoController = TextEditingController(
      text: widget.settings?['motto']?.toString() ?? '',
    );
    _socialController = TextEditingController(
      text: widget.settings?['social_link']?.toString() ?? '',
    );
    _apiBaseController = TextEditingController(
      text: widget.localSettings['api_base_url']?.toString() ??
          widget.apiBaseUrl ??
          _defaultApiBaseUrl(),
    );
    _editorMode = widget.settings?['editor_mode']?.toString() ??
        widget.localSettings['editor_mode']?.toString() ??
        'P';
    _themePreset = widget.localSettings['theme_preset']?.toString() ?? 'teal';
    _themeMode = widget.localSettings['theme_mode']?.toString() ?? 'S';
  }

  @override
  void didUpdateWidget(covariant _SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings != widget.settings ||
        oldWidget.profile != widget.profile) {
      _usernameController.text = widget.settings?['username']?.toString() ??
          widget.profile?['username']?.toString() ??
          '';
      _emailController.text = widget.settings?['email']?.toString() ??
          widget.profile?['email']?.toString() ??
          '';
      _mottoController.text = widget.settings?['motto']?.toString() ?? '';
      _socialController.text =
          widget.settings?['social_link']?.toString() ?? '';
      _editorMode = widget.settings?['editor_mode']?.toString() ?? _editorMode;
    }
    if (oldWidget.localSettings != widget.localSettings) {
      _apiBaseController.text =
          widget.localSettings['api_base_url']?.toString() ??
              widget.apiBaseUrl ??
              _defaultApiBaseUrl();
      _themePreset = widget.localSettings['theme_preset']?.toString() ?? 'teal';
      _themeMode = widget.localSettings['theme_mode']?.toString() ?? 'S';
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _emailController.dispose();
    _mottoController.dispose();
    _socialController.dispose();
    _apiBaseController.dispose();
    super.dispose();
  }

  Future<void> _submitSettings() async {
    setState(() {
      _saving = true;
      _saveFeedback = null;
    });
    final feedback = await widget.onSave(
      _usernameController.text.trim(),
      _emailController.text.trim(),
      _mottoController.text.trim(),
      _socialController.text.trim(),
      _editorMode,
      _themePreset,
      _themeMode,
      _apiBaseController.text.trim(),
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _saving = false;
      _saveFeedback = feedback;
    });
  }

  Future<void> _handleAvatarUpload() async {
    setState(() {
      _uploadingAvatar = true;
      _saveFeedback = null;
    });
    final feedback = await widget.onUploadAvatar();
    if (!mounted) {
      return;
    }
    setState(() {
      _uploadingAvatar = false;
      _saveFeedback = feedback;
    });
  }

  Future<void> _runMaintenanceAction(
    Future<ActionFeedback> Function() action,
  ) async {
    final feedback = await action();
    if (mounted)
      showCopyableSnackBar(
        context,
        feedback.message,
        isError: feedback.isError,
      );
  }

  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => ConfirmWithDelayDialog(
          title: title,
          message: message,
          confirmLabel: AppLocalizations.of(ctx).commonDelete,
          delaySeconds: 3,
        ),
      ) ==
      true;

  Future<void> _openRecycleBinDialog() async {
    final l10n = AppLocalizations.of(context);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
        title: Text(l10n.settingsRecycleBinTitle),
        content: SizedBox(
          width: 560,
          child: widget.deletedNotes.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(l10n.settingsRecycleBinEmpty),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () async {
                          if (!await _confirm(
                            l10n.settingsEmptyRecycleBin,
                            this.context.words(
                                  'All notes in the bin will be permanently deleted.',
                                  '将永久删除回收站中的所有笔记。',
                                ),
                          )) return;
                          try {
                            await widget.onEmptyDeletedNotes();
                          } catch (error) {
                            if (mounted)
                              showCopyableSnackBar(
                                this.context,
                                describeRequestFailure(error),
                                isError: true,
                              );
                          }
                          if (context.mounted) {
                            Navigator.of(context).pop();
                          }
                        },
                        child: Text(l10n.settingsEmptyRecycleBin),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final note in widget.deletedNotes)
                            Card(
                              child: ListTile(
                                title: Text(
                                  note['title']?.toString() ??
                                      l10n.noteUntitled,
                                ),
                                subtitle: Text(
                                  note['description']?.toString() ??
                                      note['excerpt']?.toString() ??
                                      '',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: TextButton(
                                  onPressed: () async {
                                    try {
                                      await widget.onRestoreDeletedNote(note);
                                    } catch (error) {
                                      if (mounted)
                                        showCopyableSnackBar(
                                          this.context,
                                          describeRequestFailure(error),
                                          isError: true,
                                        );
                                    }
                                    if (context.mounted) {
                                      Navigator.of(context).pop();
                                    }
                                  },
                                  child: Text(l10n.commonRestore),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.commonClose),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final folder = widget.profile?['is_local_folder'] == true;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780),
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 36),
          children: [
            if (widget.localFolderCard != null) widget.localFolderCard!,
            if (!folder)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.plannerLoginSyncTitle,
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      if (!_isAuthenticated) ...[
                        Text(l10n.plannerLoginSyncHelp),
                        const SizedBox(height: 12),
                        AuthHub(
                          onLogin: widget.onLogin,
                          onCasdoorLogin: widget.onCasdoorLogin,
                          casdoorOrgLoginUrl: widget.casdoorOrgLoginUrl,
                          apiBaseUrl: widget.apiBaseUrl,
                          localFolderOption: widget.localFolderOption,
                        ),
                      ] else ...[
                        Text(
                          l10n.plannerSignedInAs(
                            widget.profile?['email']?.toString() ??
                                widget.profile?['username']?.toString() ??
                                l10n.commonUser,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            FilledButton.icon(
                              onPressed: () => _runMaintenanceAction(
                                () => widget.onSyncLocalData(announce: false),
                              ),
                              icon: const Icon(Icons.cloud_upload_outlined),
                              label: Text(l10n.settingsPushLocalCloud),
                            ),
                            OutlinedButton.icon(
                              onPressed: () =>
                                  _runMaintenanceAction(widget.onPullCloudData),
                              icon: const Icon(
                                Icons.download_for_offline_outlined,
                              ),
                              label: Text(l10n.settingsPullCloudLocal),
                            ),
                            OutlinedButton.icon(
                              icon: const Icon(Icons.account_circle_outlined),
                              onPressed:
                                  _uploadingAvatar ? null : _handleAvatarUpload,
                              label: Text(l10n.settingsChangeAvatar),
                            ),
                            OutlinedButton(
                              onPressed: widget.onLogout,
                              child: Text(l10n.settingsSignOut),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        _ConnectedAccountsSection(
                          onBindCasdoor: widget.onBindCasdoor,
                          onUnlinkCasdoor: widget.onUnlinkCasdoor,
                          casdoorLinked:
                              widget.settings?['casdoor_linked'] == true,
                          casdoorOrgLoginUrl: widget.casdoorOrgLoginUrl,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.plannerPreferencesTitle,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 12),
                    AppPreferencesCard(
                      editorMode: _editorMode == 'P' ? 'P' : 'G',
                      themePreset: _themePreset,
                      themeMode: _themeMode,
                      apiBaseController: _apiBaseController,
                      isAuthenticated: _isAuthenticated,
                      onEditorModeChanged: (v) =>
                          setState(() => _editorMode = v),
                      onThemePresetChanged: (v) =>
                          setState(() => _themePreset = v),
                      onThemeModeChanged: (v) => setState(() => _themeMode = v),
                      currentLocale: widget.currentLocale,
                      onLocaleChanged: widget.onSetLocale == null
                          ? null
                          : (v) => widget.onSetLocale!(v),
                      onReplayTour: widget.onReplayTour,
                      offlineMode: widget.onOfflineModeChanged == null
                          ? null
                          : widget.localSettings['offline_mode'] == true,
                      onOfflineModeChanged: widget.onOfflineModeChanged == null
                          ? null
                          : (value) {
                              widget.onOfflineModeChanged!(value);
                            },
                    ),
                    const SizedBox(height: 12),
                    if (_saveFeedback != null) ...[
                      FeedbackText(feedback: _saveFeedback!),
                      const SizedBox(height: 12),
                    ],
                    FilledButton(
                      onPressed: _saving ? null : _submitSettings,
                      child: Text(
                        _saving ? l10n.commonSaving : l10n.plannerSaveSettings,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            if (!folder)
              LocalArchiveActions(
                onExport: widget.onExportLocalData,
                onRestore: widget.onRestoreFromLocalImport,
              ),
            Card(
              child: Column(
                children: [
                  if (_isAuthenticated)
                    ListTile(
                      leading: const Icon(Icons.delete_outline),
                      title: Text(
                        folder
                            ? l10n.settingsRecycleBinTitle
                            : l10n.settingsCloudRecycleBin,
                      ),
                      trailing: Text('${widget.deletedNotes.length}'),
                      onTap: _openRecycleBinDialog,
                    ),
                  if (widget.onOpenLocalRecycleBin != null)
                    ListTile(
                      leading: const Icon(Icons.restore_from_trash_outlined),
                      title: Text(
                        l10n.settingsLocalRecycleCount(
                          widget.localTrashedDraftCount +
                              widget.localTrashedCourseCount,
                        ),
                      ),
                      onTap: widget.onOpenLocalRecycleBin,
                    ),
                ],
              ),
            ),
            DeveloperMenu(
              courseSyncBuilder: widget.courseSyncBuilder,
              githubSyncCardBuilder: widget.githubSyncCardBuilder,
              onRestoreTemplateCourses:
                  _isAdmin && !folder ? widget.onRestoreTemplateCourses : null,
              children: [
                if (widget.onSaveMcpSkill != null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: McpSkillSection(
                        initialContent:
                            widget.settings?['mcp_skill_md']?.toString() ?? '',
                        onSave: widget.onSaveMcpSkill!,
                      ),
                    ),
                  ),
                if (widget.debugLogController != null)
                  DebugLogCard(
                    controller: widget.debugLogController!,
                    title: l10n.debugLogTitle,
                    summary: l10n.plannerDebugSummary(
                      widget.localDraftCount,
                      widget.localCourseCount,
                    ),
                    onCopyLogs: widget.onCopyLogs,
                    onPing:
                        widget.onPing ?? () => pingBackend(widget.apiBaseUrl),
                  ),
                if (!folder) ...[
                  ListTile(
                    leading: const Icon(Icons.cached),
                    title: Text(l10n.settingsClearLocalCache),
                    subtitle: Text(l10n.settingsClearLocalCacheSubtitle),
                    onTap: () =>
                        _runMaintenanceAction(widget.onClearLocalCache),
                  ),
                  ListTile(
                    leading: const Icon(Icons.delete_forever_outlined),
                    title: Text(l10n.settingsRemoveLocalData),
                    onTap: () async {
                      if (await _confirm(
                        l10n.settingsRemoveLocalData,
                        context.words(
                          'Permanently delete local notes, courses and their recycle bin? Export an archive first to keep a copy.',
                          '确认永久移除本机笔记、课程和回收站内容？如需备份，请先导出本地数据。',
                        ),
                      )) {
                        await _runMaintenanceAction(widget.onClearLocalData);
                      }
                    },
                  ),
                ],
              ],
            ),
            if (!folder)
              _StorageUsageSection(
                backendHost: _hostOf(
                  widget.apiBaseUrl ?? widget.localSettings['api_base_url'],
                ),
                onProbeStorageArch: widget.onProbeStorageArch,
              ),
          ],
        ),
      ),
    );
  }
}

/// Compact host extracted from an API base URL, for the storage card.
String _hostOf(Object? rawApiUrl) {
  final raw = rawApiUrl?.toString().trim() ?? '';
  if (raw.isEmpty) return '';
  final uri = Uri.tryParse(raw);
  return (uri == null || uri.host.isEmpty) ? raw : uri.host;
}

/// Gathers the async storage inputs (per-bucket sizes, attachment
/// bytes, backend storage arch) and renders the shared
/// [StorageUsageCard]. Mirrors the editor's `_StorageUsageSection`.
class _StorageUsageSection extends StatefulWidget {
  const _StorageUsageSection({
    required this.backendHost,
    this.onProbeStorageArch,
  });

  final String backendHost;
  final Future<String?> Function()? onProbeStorageArch;

  @override
  State<_StorageUsageSection> createState() => _StorageUsageSectionState();
}

class _StorageUsageSectionState extends State<_StorageUsageSection> {
  Map<String, int>? _buckets;
  int _attachmentBytes = 0;
  String _storageArch = '';
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _gather();
  }

  Future<void> _gather() async {
    final buckets = await _LocalAppStore.bucketSizes();
    var attachmentBytes = 0;
    try {
      final store = await LocalAttachmentStore.open();
      attachmentBytes = await store.totalBytes();
    } catch (_) {
      attachmentBytes = 0;
    }
    final arch = (await widget.onProbeStorageArch?.call()) ?? '';
    if (!mounted) return;
    setState(() {
      _buckets = buckets;
      _attachmentBytes = attachmentBytes;
      _storageArch = arch;
      _loaded = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      );
    }
    return StorageUsageCard(
      backendHost: widget.backendHost,
      storageArchLabel: _storageArch,
      bucketSizes: _buckets ?? const {},
      attachmentBytes: _attachmentBytes,
    );
  }
}

// _ConnectedAccountsSection (planner copy) — Casdoor is now the only
// connected-account row; per-provider Google / GitHub bindings were
// retired in favor of letting Casdoor itself proxy those identities
// via its application Providers tab.
class _ConnectedAccountsSection extends StatefulWidget {
  const _ConnectedAccountsSection({
    this.onBindCasdoor,
    this.onUnlinkCasdoor,
    this.casdoorLinked = false,
    this.casdoorOrgLoginUrl,
  });

  final VoidCallback? onBindCasdoor;
  final Future<void> Function()? onUnlinkCasdoor;
  final bool casdoorLinked;

  /// Org-themed Casdoor login page URL built from env vars
  /// (`CASDOOR_ENDPOINT` + `CASDOOR_ORG_NAME`) on the backend.
  /// Empty / null in shadow mode.
  final String? casdoorOrgLoginUrl;

  @override
  State<_ConnectedAccountsSection> createState() =>
      _ConnectedAccountsSectionState();
}

class _ConnectedAccountsSectionState extends State<_ConnectedAccountsSection> {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final shadowMode = widget.onBindCasdoor == null;
    final manageUrl = widget.casdoorOrgLoginUrl ?? '';
    if (shadowMode && manageUrl.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.connectedAccountsTitle,
          style: Theme.of(
            context,
          ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        if (!shadowMode) _buildCasdoorRow(context),
        if (manageUrl.isNotEmpty) ...[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => url_strategy.browserRedirect(manageUrl),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(l10n.connectedAccountsManageCasdoor),
              ),
            ),
          ),
        ],
        const SizedBox(height: 6),
        Text(
          l10n.connectedAccountsUnavailableHelp,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _buildCasdoorRow(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final linked = widget.casdoorLinked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${l10n.connectedAccountsCasdoorSso} · ${linked ? l10n.connectedAccountsLinked : l10n.connectedAccountsNotLinked}',
        ),
        Wrap(
          children: [
            TextButton(
              onPressed: widget.onBindCasdoor,
              child: Text(
                linked
                    ? l10n.connectedAccountsSwitch
                    : l10n.connectedAccountsLinkCasdoor,
              ),
            ),
            if (linked)
              TextButton(
                onPressed: widget.onUnlinkCasdoor,
                child: Text(
                  l10n.connectedAccountsUnlink,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
