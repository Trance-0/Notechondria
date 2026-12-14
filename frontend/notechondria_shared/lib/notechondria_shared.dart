/// Shared UI building blocks for Notechondria's three Flutter apps
/// (editor, planner, portal).
///
/// Each app's `lib/main.dart` imports this barrel once at the library level,
/// which makes the exported symbols available to every `part of
/// notechondria_frontend;` file in that app.
library notechondria_shared;

export 'src/knowledge/knowledge_feed.dart'
    show KnowledgeFeed, KnowledgeTab, KnowledgeBookmarkButton;
export 'src/knowledge/knowledge_library.dart' show KnowledgeLibrary;
export 'src/components/course_header.dart' show CourseHeader;
export 'src/components/course_edit_dialog.dart' show showCourseCreateDialog, showCourseEditDialog;
export 'src/components/knowledge_reader.dart' show KnowledgeReader;
export 'src/settings/developer_menu.dart' show DeveloperMenu;
export 'src/utils/archive_drafts.dart' show archiveDraftsWithAttachments, restoreArchiveDrafts;
export 'src/utils/folder_recovery.dart' show localArchivePlannerData, recoverFolderPlannerData;
export 'src/models/action_feedback.dart' show ActionFeedback;
export 'src/models/api_debug_snapshot.dart' show ApiDebugSnapshot;

export 'src/utils/blur_dialog.dart' show showBlurDialog;
export 'src/utils/compact_timestamp.dart' show formatCompactTimestamp;
export 'src/utils/file_types.dart' show imageFileTypes;
export 'src/utils/format_bytes.dart' show formatBytes;
export 'src/utils/local_data_ownership.dart'
    show resolveLocalDataOwner, LocalDataOwnership, LocalOwnerDecision;
export 'src/utils/line_diff.dart' show diffLines, DiffRow, DiffLineKind;
export 'src/components/note_conflict_diff.dart' show NoteConflictDiffView;
export 'src/utils/friendly_error.dart' show friendlyError;
export 'src/startup/startup_budget.dart'
    show
        BackendStartupTimeout,
        StartupRequestBudget,
        currentStartupBudget,
        kBackendStartupTimeout,
        runWithStartupBudget,
        runOutsideStartupBudget,
        isSessionRejected;
export 'src/startup/startup_guard.dart'
    show StartupErrorWidget, StartupFailureApp, StartupGuard, runGuardedApp;
export 'src/components/startup_failure_view.dart' show StartupFailureView;
export 'src/components/copyable_feedback.dart'
    show CopyMessageButton, copyMessageToClipboard, writeMessageToClipboard, showCopyableSnackBar;
export 'src/utils/ical_events.dart'
    show IcalEvent, IcalParseResult, parseIcalEvents;
export 'src/startup/startup_log.dart'
    show StartupOutcome, describeRequestFailure, redactLogText;
export 'src/components/load_error_banner.dart' show LoadErrorBanner;
export 'src/components/wide_course_sidebar_section.dart'
    show WideCourseSidebarSection;
export 'src/utils/version_status.dart'
    show
        AppVersionStatus,
        BackendVersionInfo,
        compareSemver,
        computeVersionStatus;
export 'src/components/version_update_banner.dart' show VersionUpdateBanner;
export 'src/utils/ping_backend.dart' show pingBackend;
export 'src/utils/local_archive.dart'
    show
        kLocalArchivePackageVersion,
        LocalArchiveApp,
        LocalArchiveAppTag,
        LocalArchiveInput,
        LocalArchiveOutput,
        readLocalArchive,
        tryReadLegacyEnvConfig,
        writeLocalArchive;
export 'src/utils/local_attachment_store.dart'
    show
        LocalAttachment,
        LocalAttachmentBackend,
        LocalAttachmentStore,
        LocalAttachmentStoreException;

export 'src/local_folder/handlers/attachments.dart' show sanitizeFileName, uniqueFileName;
export 'src/local_folder/folder_archive_bridge.dart' show saveFolderArchive, saveDeviceArchive, saveKnowledgeFile, pickDeviceArchive;
export 'src/local_folder/folder_fs.dart'
    show FolderErrorKind, FolderFs, FolderFsException, FolderPermission;
export 'src/local_folder/folder_messages.dart'
    show
        LocalFolderLogLevel,
        LocalFolderLogSink,
        LocalFolderMessages,
        kSessionRejectionSentinels;
export 'src/local_folder/folder_pick_flow.dart'
    show
        ConnectPick,
        PickCancelled,
        PickFailed,
        PickLooksLikeCopy,
        PickMayBeCopy,
        PickOpened,
        PickOutcome,
        PickRefused;
export 'src/local_folder/handle_store.dart'
    show needsSharedOriginNotice, rememberDefaultForOrigin;
export 'src/local_folder/local_folder_boot.dart'
    show
        LocalFolderBoot,
        LocalFolderBootSnapshot,
        StorageMode,
        StorageModeDecision,
        StorageModeRecord,
        decideStorageMode,
        kLocalFolderNoticeAckKey,
        kSharedStorageModeKey;
export 'src/local_folder/local_folder_controller.dart'
    show
        DisconnectReason,
        LocalFolderController,
        LocalFolderFailure,
        LocalFolderState;
export 'src/local_folder/local_folder_platform.dart'
    show FolderPicker, LocalFolderPlatform, probeLocalFolderSupport;
export 'src/local_folder/qualification.dart'
    show
        LocalFolderGap,
        LocalFolderQualification,
        kLocalFolderFallbackLine,
        localFolderGapMessage;
export 'src/local_folder/secret_denylist.dart' show isSecretKey, stripSecrets;
export 'src/local_folder/storage_mode_client.dart'
    show
        CloudVersionCheck,
        LocalRoutingClient,
        StorageModeClient,
        checkCloudVersion,
        runCloudVersionCheck;
export 'src/local_folder/transport.dart' show LocalFolderTransport;
export 'src/utils/folder_aware_image.dart'
    show
        FolderImage,
        FolderImageException,
        folderAwareImageProvider,
        folderAwareSvg,
        folderPathForUrl,
        isFolderUrl;
export 'src/local_folder/handlers/auth_settings.dart'
    show kLocalFolderToken, kPerDeviceSettingKeys;
export 'src/components/local_folder_sign_in_option.dart'
    show LocalFolderSignInOption;
export 'src/components/local_folder_status_card.dart'
    show LocalFolderStatusCard;
export 'src/components/local_folder_reconnect_view.dart'
    show LocalFolderChangeBanner, LocalFolderReconnectView, LocalFolderSessionBanner;
export 'src/components/auth_dialogs.dart'
    show AuthHub, EmailPasswordDialog, FeedbackText;
export 'src/components/casdoor_link_challenge_dialog.dart'
    show CasdoorLinkChallengeDialog, CasdoorLinkChallengeDecision;
export 'src/components/debug_log.dart'
    show
        DebugLogCard,
        DebugLogController,
        DebugLogEntry,
        DebugLogLevel,
        DebugLogLevelLabel,
        PingResult;
export 'src/components/debug_widgets.dart' show ApiDebugCard, ApiDebugSummary;
export 'src/components/error_state.dart' show ErrorStateView;
export 'src/components/navigation.dart'
    show ConfirmWithDelayDialog, SidebarItem;
export 'src/components/custom_meta_list_editor.dart'
    show CustomMetaController, CustomMetaListEditor;
export 'src/components/mcp_skill_section.dart'
    show GithubSyncExperimentalCard, McpSkillSection;
export 'src/components/note_cover_image.dart' show NoteCoverImage;
export 'src/components/install_banner.dart' show maybeShowInstallBanner;
export 'src/components/storage_usage_card.dart'
    show LocalArchiveActions, StorageUsageCard;
export 'src/components/onboarding_tour.dart' show TourStep, showOnboardingTour;
export 'src/l10n/app_localizations.dart' show AppLocalizations;
export 'src/utils/locale_options.dart'
    show LocaleOption, kLocaleOptions, resolveLocale;
export 'src/components/whats_new_overlay.dart'
    show
        FeatureUpdate,
        compareAppVersions,
        selectMissedUpdates,
        showWhatsNewOverlay;

export 'src/http/http_client_internals_mixin.dart'
    show HttpClientInternalsMixin;
export 'src/components/phased_status.dart' show PhasedStatusIndicator;
export 'src/components/splash_screen.dart' show SplashScreen;

export 'src/reaction_simulator/reaction_defs.dart'
    show ReactionSimOptions, kTcaDefs;
export 'src/reaction_simulator/reaction_simulator.dart'
    show ReactionSimulator, SimParticle;
export 'src/reaction_simulator/reaction_view.dart' show ReactionSimulatorView;

export 'src/settings/app_preferences_card.dart'
    show AppPreferencesCard, kEditorModes, kThemePresetEntries;

export 'src/app_shell/app_shell_course_helpers_mixin.dart'
    show AppShellCourseHelpersMixin;
export 'src/app_shell/app_shell_draft_helpers_mixin.dart'
    show AppShellDraftHelpersMixin;
export 'src/app_shell/app_shell_local_persist_mixin.dart'
    show AppShellLocalPersistMixin;
export 'src/app_shell/app_shell_log_mixin.dart' show AppShellLogMixin;
export 'src/app_shell/app_shell_auth_actions_mixin.dart'
    show AppShellAuthActionsMixin;
export 'src/app_shell/app_shell_oauth_mixin.dart' show AppShellOAuthMixin;
export 'src/app_shell/app_shell_session_mixin.dart' show AppShellSessionMixin;
export 'src/app_shell/auth_client.dart' show AuthClient;
