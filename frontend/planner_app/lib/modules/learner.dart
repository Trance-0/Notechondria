part of notechondria_frontend;

enum _NoteAction { edit, export, sync, delete }

extension _LibraryPage on _AppShellState {
  List<Map<String, dynamic>> get _availableCourses => [
        ..._visibleLocalCourses,
        ..._courses,
      ];

  List<Map<String, dynamic>> get _draftCards {
    final courses = {
      for (final course in _availableCourses) course['id']: course,
    };
    return [
      for (final draft in _visibleDrafts)
        if (courses[_draftCourseId(draft)]
            case final Map<String, dynamic> course)
          {...draft, 'course': course}
        else
          draft,
    ];
  }

  Widget _buildLibrary() => KnowledgeFeed(
        key: ValueKey(('library', currentUsername, _folder?.record?.folderId)),
        library: knowledgeLibrary,
        notes: [..._draftCards, ..._learnerNotes],
        initialTab: _tab,
        onTabChanged: (tab) {
          _tab = tab;
          url_strategy.replaceBrowserPath(_feedPath);
        },
        onOpenNote: _openNoteViewer,
        actionsBuilder: _noteActions,
        apiBaseUrl: _httpClient?.baseUrl,
        folder: _folder,
        hasMore: !_offline && _hasMoreLearnerNotes,
        loading: _isLoadingMoreNotes || _isLoading,
        onLoadMore: _loadLearnerNotes,
        onRefresh: _offline ? null : () => _loadLearnerNotes(reset: true),
        searchQuery: _learnerSearchQuery,
        onSearchChanged: (query) =>
            _loadLearnerNotes(reset: true, query: query),
      );

  bool _canEditNote(Map<String, dynamic> note) {
    if ((note['id'] as int? ?? 0) < 0) return _showLocalData;
    if (!_signedIn) return false;
    final author = note['author'];
    return inFolderMode ||
        note['is_owned'] == true ||
        (author is Map &&
            currentUsername != null &&
            author['username'] == currentUsername);
  }

  Widget _noteActions(Map<String, dynamic> note) {
    final l10n = AppLocalizations.of(context);
    final editable = _canEditNote(note);
    return PopupMenuButton<_NoteAction>(
      tooltip: l10n.noteMoreActions,
      icon: const Icon(Icons.more_horiz),
      itemBuilder: (_) => [
        if (editable)
          PopupMenuItem(value: _NoteAction.edit, child: Text(l10n.commonEdit)),
        PopupMenuItem(
          value: _NoteAction.export,
          child: Text(l10n.noteExportMarkdown),
        ),
        if (_signedIn && !_offline && editable && (note['id'] as int) < 0)
          PopupMenuItem(
            value: _NoteAction.sync,
            child: Text(
              inFolderMode
                  ? context.words('Save in folder', '保存到文件夹')
                  : l10n.feedSyncToCloud,
            ),
          ),
        if (editable)
          PopupMenuItem(
            value: _NoteAction.delete,
            child: Text(l10n.commonDelete),
          ),
      ],
      onSelected: (action) async {
        try {
          switch (action) {
            case _NoteAction.edit:
              await _openNoteViewer(note, edit: true);
            case _NoteAction.export:
              await _exportNote(note);
            case _NoteAction.sync:
              await _syncLocalDraft(note);
            case _NoteAction.delete:
              final title = note['title'];
              final accepted = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  scrollable: true,
                  title: Text(
                    ctx.words(
                      'Move “$title” to the recycle bin?',
                      '将“$title”移到回收站？',
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: Text(l10n.commonCancel),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(l10n.commonDelete),
                    ),
                  ],
                ),
              );
              if (accepted == true && mounted)
                await _deleteNoteToRecycleBin(note);
          }
        } catch (error) {
          if (mounted) showMessage(describeRequestFailure(error));
        }
      },
    );
  }

  Future<void> _composeNote({Map<String, dynamic>? course}) async {
    if (_openingNote) return;
    _openingNote = true;
    refreshState();
    try {
      final created = await _createNote(
        title: AppLocalizations.of(context).noteUntitled,
        courseId: course?['id'] as int?,
      );
      if (mounted) await _openEditor(created);
    } catch (error) {
      if (mounted) showMessage(describeRequestFailure(error));
    } finally {
      _openingNote = false;
      if (mounted) refreshState();
    }
  }

  Future<void> _openNoteViewer(
    Map<String, dynamic> note, {
    bool edit = false,
  }) async {
    if (_openingNote) return;
    _openingNote = true;
    refreshState();
    final token = _token;
    try {
      final detail = {...note, ...await _fetchNoteDetail(note['id'] as int)};
      if (!mounted || token != _token) return;
      _selectedNote = detail;
      final canEdit = _canEditNote(detail);
      if (edit && canEdit) {
        await _openEditor(detail);
        return;
      }
      final editRequested = await showDialog<bool>(
        context: context,
        builder: (ctx) => KnowledgeReader(
          library: knowledgeLibrary,
          folder: _folder,
          note: detail,
          markdown: detail['content']?.toString() ?? _noteToMarkdown(detail),
          actions: [
            if (canEdit)
              IconButton(
                tooltip: AppLocalizations.of(ctx).commonEdit,
                onPressed: () => Navigator.pop(ctx, true),
                icon: const Icon(Icons.edit_outlined),
              ),
          ],
          bodyBuilder: (_, markdown) => MarkdownBody(
            data: markdown,
            builders: _markdownBuilders(),
            inlineSyntaxes: _markdownInlineSyntaxes(),
            sizedImageBuilder: _localAttachmentImageBuilder,
          ),
        ),
      );
      if (editRequested == true && mounted && token == _token) {
        await _openEditor(detail, record: false);
      }
    } catch (error) {
      if (mounted) showMessage(describeRequestFailure(error));
    } finally {
      _openingNote = false;
      if (mounted) refreshState();
    }
  }

  Future<void> _openEditor(
    Map<String, dynamic> note, {
    bool record = true,
  }) async {
    final id = note['id'] as int;
    final token = _token;
    final canUpload = id > 0 && token != null;
    _selectedNote = note;
    if (record) unawaited(knowledgeLibrary.recordView(note));
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _NoteEditorDialog(
        library: knowledgeLibrary,
        inFolderMode: inFolderMode,
        note: note,
        courses: _availableCourses,
        editorMode: _normalizeEditorMode(_localSettings['editor_mode']),
        onSave: _saveNote,
        onSnapshot: _snapshotNote,
        onGetHistory: _getNoteHistory,
        onRestoreVersion: _restoreNoteVersion,
        onLogEvent: (message) => log(
          level: DebugLogLevel.debug,
          source: 'Planner.UI/editor',
          message: message,
        ),
        onUploadCover: canUpload
            ? (file) => widget.client.uploadNoteCoverImage(token, id, file)
            : null,
        onDeleteCover: canUpload
            ? () => widget.client.deleteNoteCoverImage(token, id)
            : null,
      ),
    );
  }
}
