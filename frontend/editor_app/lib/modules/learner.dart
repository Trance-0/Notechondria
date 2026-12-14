part of notechondria_frontend;

/// The feed owns search, topics, bookmarks, and reading history. The editor
/// supplies its active category, local records, and writing actions.
extension _EditorLibrary on _AppShellState {
  bool get _offline => !inFolderMode && _localSettings['offline_mode'] == true;
  bool get _signedIn => _token?.isNotEmpty == true;
  bool get _localOnly =>
      _offline ||
      isLocalCourse(_selectedCourse) ||
      (_uncategorizedSelected && !_signedIn);

  bool get _hideBrowserData =>
      (inFolderMode && !canMoveBrowserDataToFolder) ||
      (_signedIn &&
          (_localSettings['foreign_local_data_owner']?.toString() ?? '')
              .isNotEmpty);

  bool get _maySync =>
      _signedIn && !_offline && !_folderPending && !_hideBrowserData;

  String get _scope {
    if (_localOnly || _learnerSearchScope == 'local') return 'local';
    if (!_signedIn) return 'all';
    if (inFolderMode) return 'personal';
    return _learnerSearchScope == 'all' ? 'personal' : _learnerSearchScope;
  }

  Widget _buildLibrary(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = _scope;
    final drafts = switch (scope) {
      'private' || 'public' => const <Map<String, dynamic>>[],
      _ when _hideBrowserData => const <Map<String, dynamic>>[],
      _ when _uncategorizedSelected =>
        _localDrafts.where((d) => _draftCourseId(d) == null).toList(),
      _ when _selectedCourse != null => _localNotesForCourse(_selectedCourse!),
      _ => _localDrafts,
    };
    final courses = {for (final c in _allCategories) c['id']: c};
    final rows = [
      for (final draft in drafts)
        {
          ...draft,
          'is_local_draft': true,
          if (_draftCourseId(draft) != null)
            'course': courses[_draftCourseId(draft)],
        },
      if (scope != 'local') ..._learnerNotes,
    ];
    final canPush = _maySync && drafts.isNotEmpty;
    return Stack(
      fit: StackFit.expand,
      children: [
        KnowledgeFeed(
          key: ValueKey((_uncategorizedSelected, _selectedCategoryId)),
          library: knowledgeLibrary,
          notes: rows,
          folder: _folder,
          apiBaseUrl: _localSettings['api_base_url']?.toString() ??
              _httpClient?.baseUrl,
          initialTab: _knowledgeTab,
          onTabChanged: _changeKnowledgeTab,
          onOpenNote: (note) => _openLibraryNote(note),
          searchQuery: _learnerSearchQuery,
          searchHint: switch (scope) {
            'local' => l10n.feedSearchLocalDrafts,
            'private' => l10n.feedSearchPrivate,
            'public' => l10n.feedSearchPublic,
            _ => l10n.feedSearchNotes,
          },
          onSearchChanged: (q) => _loadLearnerNotes(reset: true, query: q),
          hasMore: scope != 'local' && _hasMoreLearnerNotes,
          loading: _isLoadingMoreNotes,
          onLoadMore: () => _loadLearnerNotes(),
          onRefresh:
              scope == 'local' ? null : () => _loadLearnerNotes(reset: true),
          filters: Row(
            children: [
              if (!_localOnly)
                Flexible(child: _scopeMenu(context, scope))
              else
                Expanded(
                  child: Text(
                    l10n.feedLocalDrafts,
                    style: Theme.of(context).textTheme.labelLarge,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (canPush)
                IconButton(
                  tooltip: l10n.feedSyncAll,
                  icon: const Icon(Icons.sync),
                  onPressed: _syncing ? null : () => _pushDrafts(),
                ),
              if (_offline)
                IconButton(
                  tooltip: l10n.feedLoadPublicNotes,
                  icon: const Icon(Icons.cloud_download_outlined),
                  onPressed: () => _setOfflineMode(false),
                ),
              IconButton(
                tooltip: l10n.feedComposerImport,
                onPressed: _importMarkdownNote,
                icon: const Icon(Icons.file_upload_outlined),
              ),
            ],
          ),
          actionsBuilder: (note) {
            final draft = KnowledgeLibrary.isDraft(note);
            if (!draft && !_canEdit(note)) return null;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (draft && canPush)
                  IconButton(
                    onPressed: _syncing ? null : () => _pushDrafts(note),
                    tooltip:
                        note['last_sync_error']?.toString().isNotEmpty == true
                            ? l10n.commonRetry
                            : inFolderMode
                                ? l10n.feedSyncAll
                                : l10n.feedSyncToCloud,
                    icon: Icon(
                      note['last_sync_error'] == null
                          ? Icons.sync
                          : Icons.sync_problem_outlined,
                    ),
                  ),
                IconButton(
                  tooltip: l10n.commonEdit,
                  onPressed: () => _openLibraryNote(note, edit: true),
                  icon: const Icon(Icons.edit_outlined),
                ),
              ],
            );
          },
        ),
        if (MediaQuery.viewInsetsOf(context).bottom == 0)
          Positioned(
            right: 16,
            bottom: 16,
            child: GestureDetector(
              onLongPress: _importMarkdownNote,
              onSecondaryTap: _importMarkdownNote,
              child: FloatingActionButton(
                key: const Key('learner-add-note-fab'),
                tooltip: l10n.feedComposerCreate,
                onPressed: _openingNote ? null : () => _openLibraryNote(null),
                child: const Icon(Icons.edit_note_outlined, size: 28),
              ),
            ),
          ),
      ],
    );
  }

  Widget _scopeMenu(BuildContext context, String scope) {
    final l10n = AppLocalizations.of(context);
    final choices = {
      if (_signedIn) ...{
        'personal': l10n.feedScopePersonal,
        if (!inFolderMode) ...{
          'private': l10n.feedScopePrivate,
          'public': l10n.feedScopePublic,
        },
      } else
        'all': l10n.navAllNotes,
      'local': l10n.feedScopeLocalOnly,
    };
    return PopupMenuButton<String>(
      initialValue: scope,
      tooltip: l10n.feedFilterScope,
      onSelected: (value) => _loadLearnerNotes(reset: true, scope: value),
      itemBuilder: (_) => [
        for (final entry in choices.entries)
          CheckedPopupMenuItem(
            value: entry.key,
            checked: scope == entry.key,
            child: Text(entry.value),
          ),
      ],
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            const Icon(Icons.tune, size: 18),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                choices[scope] ?? l10n.navAllNotes,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.arrow_drop_down),
          ],
        ),
      ),
    );
  }

  Future<void> _pushDrafts([Map<String, dynamic>? note]) async {
    if (_syncing || !_maySync) return;
    _syncing = true;
    refreshState();
    try {
      if (note == null) {
        await _syncAllLocalData();
      } else {
        await _syncLocalDraft(_findDraft(note));
        await _loadLearnerNotes(reset: true);
      }
    } catch (error) {
      if (mounted) {
        showCopyableSnackBar(
          context,
          'Draft kept locally: Editor.Sync.Notes/push — ${describeRequestFailure(error)}.',
          isError: true,
        );
      }
    } finally {
      _syncing = false;
      if (mounted) refreshState();
    }
  }

  bool _canEdit(Map<String, dynamic> note) {
    if (KnowledgeLibrary.isDraft(note)) return true;
    if (note['can_edit'] is bool) return note['can_edit'] == true;
    final author = (note['author'] as Map?)?['username'];
    return _signedIn &&
        (inFolderMode || (author != null && author == currentUsername));
  }

  Map<String, dynamic> _findDraft(Map<String, dynamic> summary) {
    final key = summary['client_draft_id']?.toString() ?? '';
    return _localDrafts.firstWhere(
      (item) => key.isNotEmpty
          ? item['client_draft_id'] == key
          : item['id'] == summary['id'],
      orElse: () => throw StateError(
        'Draft unavailable: Editor.LocalStore/load — the local copy was removed.',
      ),
    );
  }

  Future<void> _openLibraryNote(
    Map<String, dynamic>? note, {
    bool edit = false,
  }) async {
    if (_openingNote || _syncing) return;
    _openingNote = true;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final title = AppLocalizations.of(context).noteUntitled;
      final uuid = note?['uuid']?.toString() ?? '';
      final source = _token;
      final detail = note == null
          ? await _createNote(title: title)
          : KnowledgeLibrary.isDraft(note)
              ? _findDraft(note)
              : uuid.isNotEmpty
                  ? await widget.client.getNoteByUuid(uuid, token: source)
                  : await _fetchNoteDetail(note['id'] as int);
      if (!mounted || _token != source) return;
      _selectedNote = detail;
      final openUuid = detail['uuid']?.toString() ?? '';
      if (openUuid.isNotEmpty) _pushNoteUrl(openUuid);
      await _presentNote(
        detail,
        edit: edit || note == null,
        creating: note == null,
      );
    } catch (error) {
      if (mounted) {
        showCopyableSnackBar(
          context,
          'Note could not open: Editor.UI/open_note — ${describeRequestFailure(error)}.',
          isError: true,
        );
      }
    } finally {
      _openingNote = false;
      if (mounted) refreshState();
    }
  }

  /// Entry point for cards and UUID deep links. No preview, background
  /// refresh, or export should add an entry to the user's reading history.
  Future<void> _presentNote(
    Map<String, dynamic> detail, {
    required bool edit,
    bool creating = false,
  }) async {
    final library = knowledgeLibrary;
    final canEdit = creating || _canEdit(detail);
    if (edit && canEdit) unawaited(library.recordView(detail));
    final source = _token;
    try {
      if (!edit || !canEdit) {
        final action = await _showSlideInDialog<String>(
          context: context,
          builder: (reader) => _NoteViewerDialog(
            note: detail,
            library: library,
            canEdit: canEdit,
            onExport: () => _exportNote(reader, detail),
          ),
        );
        if (!mounted || !canEdit || _token != source) return;
        if (action == 'delete') {
          await _deleteNoteToRecycleBin(detail);
          return;
        }
        if (action != 'edit') return;
      }
      await _showSlideInDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _NoteEditorDialog(
          note: detail,
          library: library,
          creating: creating,
          inFolder: inFolderMode,
          courses: _allCategories.where((c) => c['id'] != null).toList(),
          editorMode: _settings?['editor_mode']?.toString() ?? 'P',
          onSave: _saveNote,
          onGetHistory: _getNoteHistory,
          onSnapshot: _snapshotNote,
          onRestoreVersion: _restoreNoteVersion,
          onLogEvent: log,
          onUploadAttachment: _uploadNoteAttachment,
          onUploadCover: source == null
              ? null
              : (id, file) =>
                  widget.client.uploadNoteCoverImage(source, id, file),
          onDeleteCover: source == null
              ? null
              : (id) => widget.client.deleteNoteCoverImage(source, id),
        ),
      );
    } finally {
      if (mounted) _replaceNoteUrl(null);
    }
  }
}
