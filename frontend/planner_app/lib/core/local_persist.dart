part of notechondria_frontend;

/// Update only the course cache. Preserve any older planner data verbatim,
/// so it stays available for an explicit archive export.
extension _AppShellLocalPersistX on _AppShellState {
  Future<void> _persistLocalCache() async {
    // Folder payloads stay out of localStorage (local folder 2.7).
    if (inFolderMode) return;
    _localCache = {
      ..._localCache,
      'courses': _courses,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
    await _LocalAppStore.saveCache(_localCache);
  }
}
