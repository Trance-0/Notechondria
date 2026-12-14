part of notechondria_frontend;

extension _AppShellNoteLoadingX on _AppShellState {
  /// Search and filter requests may finish out of order. Invalidate every
  /// pending page on a reset, including a switch to a local-only category.
  Future<void> _loadLearnerNotes({
    bool reset = false,
    String? query,
    String? scope,
  }) async {
    if (!reset && (_isLoadingMoreNotes || !_hasMoreLearnerNotes)) return;
    if (reset) {
      _listGeneration++;
      _learnerSearchQuery = query ?? _learnerSearchQuery;
      _learnerSearchScope = scope ?? _learnerSearchScope;
      _learnerNotesOffset = 0;
      if (query != null || scope != null) _learnerNotes = const [];
    }
    if (reset && _errorMessage?.contains('Editor.Sync.Notes/list') == true)
      _errorMessage = null;
    final generation = _listGeneration;
    final source = _token;
    final offset = _learnerNotesOffset;
    if (_scope == 'local') {
      _learnerNotes = const [];
      _hasMoreLearnerNotes = false;
      _isLoadingMoreNotes = false;
      refreshState();
      return;
    }
    _isLoadingMoreNotes = true;
    refreshState();
    try {
      final page = await widget.client.listNotes(
        token: source,
        query: _learnerSearchQuery,
        offset: offset,
        limit: 20,
        courseId: _selectedCategoryId,
        uncategorizedOnly: _uncategorizedSelected,
        scope: _scope,
      );
      if (generation != _listGeneration || source != _token) return;
      final rows = (page['results'] as List<dynamic>? ?? const [])
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
      _learnerNotes = reset ? rows : [..._learnerNotes, ...rows];
      _hasMoreLearnerNotes = rows.isNotEmpty && page['has_more'] == true;
      _learnerNotesOffset = offset + rows.length;
    } catch (error) {
      if (generation != _listGeneration || source != _token) return;
      _hasMoreLearnerNotes = false;
      _errorMessage = 'Notes could not load: Editor.Sync.Notes/list — '
          '${describeRequestFailure(error)}.';
      log(
        level: DebugLogLevel.error,
        source: 'Editor.Sync.Notes/list',
        message: _errorMessage!,
      );
    } finally {
      if (generation == _listGeneration && mounted) {
        _isLoadingMoreNotes = false;
        refreshState();
      }
    }
  }

  Future<void> _selectCourse(Map<String, dynamic>? course) async {
    _selectedCourse = course;
    _selectedCategoryId = (course?['id'] as num?)?.toInt();
    _uncategorizedSelected = course?['is_uncategorized'] == true;
    _selectedIndex = 1;
    _selectedNote = null;
    _changeKnowledgeTab(KnowledgeTab.feed);
    await _loadLearnerNotes(reset: true, query: '');
  }

  Future<Map<String, dynamic>> _fetchNoteDetail(int noteId) async {
    if (noteId < 0) return _findDraft({'id': noteId});
    return widget.client.getNoteDetail(noteId, token: _token);
  }
}
