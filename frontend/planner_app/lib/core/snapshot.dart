part of notechondria_frontend;

/// Debug-terminal snapshot of in-memory app state.
extension _AppShellSnapshotX on _AppShellState {
  Map<String, Object?> _snapshotLocalStore() {
    return <String, Object?>{
      'settings': _localSettings,
      'drafts': _localDrafts,
      'courses': _localCourses,
      'stats': _localStats,
      'cache': {
        'updated_at': _localCache['updated_at'],
        'courses': _localCache['courses'],
      },
      'calendar_count': _localCalendarFeeds.length,
      'logs': uiLogs,
      'session': _token == null
          ? null
          : {
              'token_present': true,
              'profile': _profile ?? const <String, dynamic>{},
            },
    };
  }
}
