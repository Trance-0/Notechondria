part of notechondria_frontend;

extension _AppShellNoteLoadingX on _AppShellState {
  Future<void> _fetchNotePage({required bool reset}) async {
    final generation = ++_notesGeneration;
    final token = _token;
    final offset = reset ? 0 : _learnerNotesOffset;
    _isLoadingMoreNotes = true;
    try {
      final page = await widget.client.listNotes(
        token: token,
        query: _learnerSearchQuery,
        offset: offset,
        limit: 20,
      );
      if (!mounted || generation != _notesGeneration || token != _token) return;
      final rows = (page['results'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList(growable: false);
      _learnerNotes = reset
          ? rows
          : [
              ...<Object?, Map<String, dynamic>>{
                for (final note in [..._learnerNotes, ...rows])
                  note['id']: note,
              }.values,
            ];
      _hasMoreLearnerNotes = page['has_more'] == true && rows.isNotEmpty;
      _learnerNotesOffset = offset + rows.length;
    } catch (_) {
      if (mounted && generation == _notesGeneration && token == _token) rethrow;
    } finally {
      if (generation == _notesGeneration) _isLoadingMoreNotes = false;
    }
  }

  Future<void> _loadLearnerNotes({bool reset = false, String? query}) async {
    if (!reset && (_isLoadingMoreNotes || !_hasMoreLearnerNotes)) return;
    if (query != null) _learnerSearchQuery = query;
    if (_offline) {
      refreshState();
      return;
    }
    try {
      final pending = _fetchNotePage(reset: reset);
      refreshState();
      await pending;
    } catch (error) {
      final cause = describeRequestFailure(error);
      log(
        level: DebugLogLevel.error,
        source: 'Planner.Sync.Notes/list',
        message: 'Notes list load failed: Planner.Sync.Notes/list — $cause.',
      );
      showMessage(cause);
    } finally {
      if (mounted) refreshState();
    }
  }

  // Update the current pages in place. Saving a note should not send the
  // reader to the first page or cause another network round trip.
  void _noteSaved(Map<String, dynamic> note) {
    _selectedNote = note;
    if ((note['id'] as int) > 0) {
      final exists = _learnerNotes.any((item) => item['id'] == note['id']);
      if (!exists && _learnerSearchQuery.isEmpty) _learnerNotesOffset++;
      _learnerNotes = [
        if (!exists && _learnerSearchQuery.isEmpty) note,
        for (final item in _learnerNotes)
          if (item['id'] == note['id']) {...item, ...note} else item,
      ];
      if (_selectedCourse != null) {
        _courseNotes = [
          if (_draftCourseId(note) == _selectedCourse!['id']) note,
          ..._courseNotes.where((item) => item['id'] != note['id']),
        ];
      }
    }
    refreshState();
  }

  void _closeCourse() {
    _courseRequest++;
    _selectedCourse = null;
    _courseNotes = const [];
    _loadingCourse = false;
    refreshState();
  }

  Future<void> _selectCourse(Map<String, dynamic> course) async {
    if (_selectedIndex != 1) _selectActualIndex(1);
    final generation = ++_courseRequest;
    if (_selectedCourse?['id'] != course['id']) {
      _courseNotes = const [];
      _moduleFilter = null;
    }
    _selectedCourse = course;
    _loadingCourse = !isLocalCourse(course) && !_offline;
    refreshState();
    if (!_loadingCourse) return;
    try {
      final notes = await widget.client.getCourseNotes(
        course['id'] as int,
        token: _token,
      );
      if (mounted && generation == _courseRequest) _courseNotes = notes;
    } catch (error) {
      if (!mounted || generation != _courseRequest) return;
      final cause = describeRequestFailure(error);
      log(
        level: DebugLogLevel.error,
        source: 'Planner.Sync.Courses/load',
        message: 'Course not loaded: Planner.Sync.Courses/load — $cause.',
      );
      showMessage(cause);
    } finally {
      if (mounted && generation == _courseRequest) {
        _loadingCourse = false;
        refreshState();
      }
    }
  }

  Future<Map<String, dynamic>> _fetchNoteDetail(int noteId) async {
    if (noteId < 0) {
      return _visibleDrafts.firstWhere(
        (item) => item['id'] == noteId,
        orElse: () =>
            throw Exception(context.words('Draft not found.', '未找到草稿。')),
      );
    }
    if (_offline)
      throw Exception(
        context.words('Reconnect to open this note.', '请联网后打开此笔记。'),
      );
    return widget.client.getNoteDetail(noteId, token: _token);
  }
}
