part of notechondria_frontend;

// Each destination keeps its own query and cursor. A new search supersedes
// a page in flight, so fast typing cannot append stale results.
class _PortalFeed {
  _PortalFeed({required this.scope});
  String scope;
  String sort = 'newest';
  String window = 'all';
  String query = '';
  List<Map<String, dynamic>> rows = const [];
  int request = 0;
  bool loaded = false;
  bool loading = false;
  bool hasMore = false;

  void clear() {
    request++;
    query = '';
    rows = const [];
    loaded = loading = hasMore = false;
    if (scope != 'all') scope = 'personal';
  }
}

extension _PortalFeedX on _AppShellState {
  bool get _offline => !inFolderMode && _localSettings['offline_mode'] == true;

  bool get _showDeviceContent =>
      (!inFolderMode || canMoveBrowserDataToFolder) &&
      (_localSettings['foreign_local_data_owner']?.toString() ?? '').isEmpty;

  bool _canEdit(Map<String, dynamic> note) {
    if (note['is_local_draft'] == true) return true;
    if (_token == null || _offline) return false;
    if (_hasFolderSession || note['is_owned'] == true) return true;
    final author = note['author'];
    return author is Map &&
        currentUsername?.isNotEmpty == true &&
        author['username'] == currentUsername;
  }

  Future<void> _loadFeed(
    _PortalFeed feed, {
    bool more = false,
    List<Object>? errors,
  }) async {
    if (more && (feed.loading || !feed.hasMore)) return;
    final request = ++feed.request;
    if (_offline ||
        (feed == _mine && (_token == null || feed.scope == 'local'))) {
      feed.rows = const [];
      feed.loading = feed.hasMore = false;
      feed.loaded = true;
      refreshState();
      return;
    }
    final offset = more ? feed.rows.length : 0;
    feed.loading = true;
    refreshState();
    try {
      final page = await timed(
        'Portal.Sync.Notes/list',
        () => widget.client.listNotes(
          token: _token,
          scope: inFolderMode ? 'personal' : feed.scope,
          query: feed.query,
          offset: offset,
          limit: 24,
          sort: feed.sort,
          window: feed.window,
        ),
      );
      if (!mounted || request != feed.request) return;
      final rows = _noteRows(page['results']);
      feed.rows = more ? [...feed.rows, ...rows] : rows;
      feed.hasMore = page['has_more'] == true && rows.isNotEmpty;
      feed.loaded = true;
    } catch (error) {
      if (!mounted || request != feed.request) return;
      if (errors != null) {
        errors.add(error);
      } else {
        _errorMessage =
            'Notes not loaded: Portal.Sync.Notes/list — ${_loadFailure(error)}';
      }
    } finally {
      if (mounted && request == feed.request) {
        feed.loading = false;
        refreshState();
      }
    }
  }

  // A successful save must be visible immediately, even if a list
  // refresh is unavailable. Never let an older request replace that edit.
  bool _matchesFeed(_PortalFeed feed, Map<String, dynamic> note) {
    final query = feed.query.trim().toLowerCase();
    final days = int.tryParse(feed.window);
    final edited = DateTime.tryParse(
        (note['date_created'] ?? note['last_edit'])?.toString() ?? '');
    if (days != null &&
        edited != null &&
        edited.isBefore(DateTime.now().subtract(Duration(days: days)))) {
      return false;
    }
    return query.isEmpty ||
        ['title', 'content', 'description', 'custom_meta', 'metadata_json'].any(
            (key) =>
                note[key]?.toString().toLowerCase().contains(query) == true);
  }

  void _updateFeeds(Map<String, dynamic> note, {bool remove = false}) {
    for (final feed in [_discover, _mine]) {
      final matches = _matchesFeed(feed, note) &&
          (switch (feed.scope) {
            'public' => note['is_public'] == true,
            'private' => note['is_public'] != true,
            'local' => false,
            _ => true,
          });
      feed.request++;
      feed.loading = false;
      final present = feed.rows.any((row) => row['id'] == note['id']);
      feed.rows = [
        if (!remove && matches && !present) note,
        for (final row in feed.rows)
          if (row['id'] != note['id']) row else if (!remove && matches) note,
      ];
    }
    if (_courseOpen) {
      final assigned = _noteCourseIdOf(note) == _selectedCourse?['id'];
      _courseNotes = [
        if (!remove && assigned) note,
        for (final row in _courseNotes)
          if (row['id'] != note['id']) row,
      ];
    }
    if (remove) _selectedNote = null;
    refreshState();
  }

  Widget _buildFeed(_PortalFeed feed) {
    final l10n = AppLocalizations.of(context);
    final discover = feed == _discover;
    final showDrafts = feed.scope != 'public' && _showDeviceContent;
    final fallback = discover &&
        feed.rows.isEmpty &&
        !feed.loaded &&
        feed.query.isEmpty &&
        !inFolderMode;
    final shownIds = feed.rows.map((row) => row['id']).toSet();
    final notes = [
      if (showDrafts)
        ..._localDrafts.where((note) {
          if (!_matchesFeed(feed, note)) return false;
          final source =
              _decodeNoteMetadata(note['metadata_json']?.toString() ?? '{}')[
                  'pulled_from_cloud_note_id'];
          return source == null ||
              (!inFolderMode && !shownIds.contains(source));
        }),
      if (fallback) ..._noteRows(_frontPage?['recent_notes']) else ...feed.rows,
    ];
    return KnowledgeFeed(
      key: PageStorageKey(discover ? 'discover' : 'mine'),
      library: knowledgeLibrary,
      notes: notes,
      initialTab: discover ? _activeTab : KnowledgeTab.feed,
      showTabs: discover,
      onTabChanged: discover
          ? (tab) {
              _activeTab = tab;
              _syncTabUrl();
              refreshState();
            }
          : null,
      apiBaseUrl: _httpClient?.baseUrl,
      folder: _folder,
      filters: _feedFilters(feed),
      searchHint: discover ? null : l10n.feedSearchNotes,
      searchQuery: feed.query,
      onSearchChanged: (query) {
        if (feed.query == query) return;
        feed.query = query;
        unawaited(_loadFeed(feed));
      },
      actionsBuilder: (note) => _noteMenu(note),
      onOpenNote: _openNoteViewer,
      hasMore: feed.hasMore,
      loading: feed.loading,
      onLoadMore: () => _loadFeed(feed, more: true),
      onRefresh: () => _loadFeed(feed),
    );
  }

  Widget _feedFilters(_PortalFeed feed) {
    final mine = feed == _mine;
    final cloud = _token != null && !inFolderMode;
    final sortable = !_offline && (!mine || _token != null);
    final l10n = AppLocalizations.of(context);
    Widget filter(String label, String selected, Map<String, String> values,
        ValueChanged<String> change) {
      return PopupMenuButton<String>(
        tooltip: label,
        initialValue: selected,
        onSelected: (value) {
          change(value);
          unawaited(_loadFeed(feed));
        },
        itemBuilder: (context) => [
          for (final entry in values.entries)
            CheckedPopupMenuItem(
              value: entry.key,
              checked: selected == entry.key,
              child: Text(entry.value),
            ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(values[selected] ?? label,
                style: Theme.of(context).textTheme.labelLarge),
            const Icon(Icons.arrow_drop_down),
          ]),
        ),
      );
    }

    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          TextButton.icon(
            key: const Key('portal-write-post'),
            onPressed: _composing ? null : _composePost,
            icon: const Icon(Icons.short_text),
            label: Text(l10n.portalWritePost),
          ),
          if (mine && cloud && !_offline)
            filter(
                l10n.feedFilterScope,
                feed.scope,
                {
                  'personal': l10n.navAllNotes,
                  'private': l10n.feedScopePrivate,
                  'public': l10n.feedScopePublic,
                  'local': l10n.feedLocalDrafts,
                },
                (value) => feed.scope = value),
          if (sortable && feed.scope != 'local') ...[
            filter(
                l10n.feedFilterSort,
                feed.sort,
                {
                  'newest': l10n.feedSortNewest,
                  'oldest': l10n.feedSortOldest,
                  if (!inFolderMode) 'popular': l10n.feedSortPopular,
                },
                (value) => feed.sort = value),
            filter(
                l10n.feedFilterWindow,
                feed.window,
                {
                  '3': l10n.feedWindow3Days,
                  '7': l10n.feedWindow1Week,
                  '30': l10n.feedWindow1Month,
                  '365': l10n.feedWindow1Year,
                  'all': l10n.feedWindowAllTime,
                },
                (value) => feed.window = value),
          ],
          if (mine && cloud && !_offline && _localDrafts.isNotEmpty)
            TextButton.icon(
              onPressed: () => _syncAllLocalData(),
              icon: const Icon(Icons.cloud_upload_outlined),
              label: Text(l10n.feedSyncAll),
            ),
        ],
      ),
    );
  }

  Widget _noteMenu(Map<String, dynamic> note) {
    final l10n = AppLocalizations.of(context);
    final editable = _canEdit(note);
    final uuid = note['uuid']?.toString() ?? '';
    return PopupMenuButton<String>(
      tooltip: l10n.noteMoreActions,
      onSelected: (action) async {
        try {
          switch (action) {
            case 'copy':
              await _copyNoteLink(uuid);
            case 'edit':
              await _editNote(note);
            case 'export':
              await _exportNote(note);
            case 'sync':
              await _syncLocalDraft(note);
            case 'delete':
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text(l10n.commonDelete),
                  content: Text(note['title']?.toString() ?? l10n.noteUntitled),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(l10n.commonCancel),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(l10n.commonDelete),
                    ),
                  ],
                ),
              );
              if (confirmed == true && mounted) {
                await _deleteNoteToRecycleBin(note);
              }
          }
        } catch (error) {
          if (mounted) {
            showMessage('Note action failed: Portal.UI/$action — '
                '${describeRequestFailure(error)}.');
          }
        }
      },
      itemBuilder: (context) => [
        if (editable)
          PopupMenuItem(value: 'edit', child: Text(l10n.commonEdit)),
        if (uuid.isNotEmpty && kIsWeb)
          PopupMenuItem(value: 'copy', child: Text(l10n.noteCopyLink)),
        PopupMenuItem(value: 'export', child: Text(l10n.noteExportMarkdown)),
        if (note['is_local_draft'] == true && _token != null && !inFolderMode)
          PopupMenuItem(value: 'sync', child: Text(l10n.feedSyncToCloud)),
        if (editable)
          PopupMenuItem(value: 'delete', child: Text(l10n.commonDelete)),
      ],
    );
  }

  Future<void> _copyNoteLink(String uuid) async {
    final base = Uri.base;
    final url = Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: base.path,
      fragment: '/note/$uuid',
    );
    await Clipboard.setData(ClipboardData(text: url.toString()));
    if (mounted) showMessage(AppLocalizations.of(context).noteLinkCopied);
  }

  Future<void> _composePost() async {
    if (_composing) return;
    final l10n = AppLocalizations.of(context);
    final owner = _token;
    final canPublish = owner != null && !inFolderMode && !_offline;
    var publish = false;
    var text = _pendingPost;
    final result = await showModalBottomSheet<(String, bool)>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => Padding(
          padding:
              EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.portalWritePost,
                    style: Theme.of(context).textTheme.titleLarge),
                TextFormField(
                  key: const Key('portal-post-body'),
                  initialValue: text,
                  autofocus: true,
                  minLines: 3,
                  maxLines: 8,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (value) => update(() {
                    text = value;
                    if (owner == _token) _pendingPost = value;
                  }),
                  decoration: InputDecoration(
                    hintText: l10n.portalPostHint,
                    border: InputBorder.none,
                  ),
                ),
                if (canPublish)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: publish,
                    onChanged: (value) => update(() => publish = value),
                    title: Text(l10n.feedScopePublic),
                    subtitle: Text(l10n.portalPostPublicHelp),
                  ),
                OverflowBar(
                  spacing: 8,
                  alignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                        onPressed: () {
                          _pendingPost = '';
                          Navigator.pop(context);
                        },
                        child: Text(l10n.commonCancel)),
                    FilledButton.icon(
                      key: const Key('portal-save-post'),
                      onPressed: text.trim().isEmpty
                          ? null
                          : () => Navigator.pop(context, (text, publish)),
                      icon: Icon(publish ? Icons.public : Icons.lock_outline),
                      label: Text(
                          publish ? l10n.portalPublishPost : l10n.commonSave),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || result == null || owner != _token) return;
    _composing = true;
    refreshState();
    try {
      final body = result.$1.trim();
      final title = body.split('\n').first.characters.take(60).toString();
      await _createNote(
        title: title,
        markdown: '# $title\n\n$body',
        post: true,
        publish: canPublish && result.$2,
      );
      _pendingPost = '';
    } catch (error) {
      if (mounted) {
        showMessage('Post not saved: Portal.UI/create_post — '
            '${describeRequestFailure(error)}.');
      }
    } finally {
      _composing = false;
      if (mounted) refreshState();
    }
  }

  Future<void> _composeNote({int? courseId, String? section}) async {
    if (_composing) return;
    _composing = true;
    refreshState();
    try {
      // Create the record on the first real edit. Backing out of an
      // untouched editor leaves no empty note or history entry behind.
      await _editNote({
        ..._buildLocalDraft(
            title: '',
            content: '',
            metadataJson: jsonEncode({
              if (courseId != null) 'course_id': courseId,
              if (section != null) 'section': section,
            }),
            editorMode: _normalizeEditorMode(_settings?['editor_mode'])),
        'title': '',
        'content': '',
        'is_new': true,
      });
    } catch (error) {
      if (mounted) {
        showMessage('Note not created: Portal.UI/create_note — '
            '${describeRequestFailure(error)}.');
      }
    } finally {
      _composing = false;
      if (mounted) refreshState();
    }
  }

  Future<void> _editNote(Map<String, dynamic> note) async {
    final id = note['id'] as int;
    final detail =
        note.containsKey('content') ? note : await _fetchNoteDetail(id);
    if (!mounted || !_canEdit(detail)) return;
    _selectedNote = detail;
    final library = knowledgeLibrary;
    final owner = _token;
    var pending = detail['is_new'] == true;
    if (!pending) unawaited(library.recordView(detail));
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _NoteEditorDialog(
        note: detail,
        library: library,
        inFolderMode: inFolderMode,
        courses: [
          if (_showDeviceContent) ..._localCourses,
          ..._courses,
        ],
        editorMode: _settings?['editor_mode']?.toString() ?? 'P',
        onSave: (noteId, payload) async {
          if (owner != _token) {
            throw StateError(
                'Your editing session changed. Reconnect to save this note.');
          }
          if (!pending) return _saveNote(noteId, payload);
          final created = await _createNote(
            title: payload['title'] as String,
            markdown: payload['content'] as String,
            description: payload['description'] as String?,
            clientDraftId: detail['client_draft_id'] as String?,
            editorPayload: payload,
          );
          pending = false;
          if (mounted && owner == _token) {
            unawaited(library.recordView(created));
          }
          return created;
        },
        onSnapshot: _snapshotNote,
        onGetHistory: _getNoteHistory,
        onRestoreVersion: _restoreNoteVersion,
        onLogEvent: appendUiLog,
        onUploadCover: id > 0 && _token != null
            ? (file) => widget.client.uploadNoteCoverImage(_token!, id, file)
            : null,
        onDeleteCover: id > 0 && _token != null
            ? () => widget.client.deleteNoteCoverImage(_token!, id)
            : null,
      ),
    );
  }
}

List<Map<String, dynamic>> _noteRows(Object? value) => value is List
    ? value
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList()
    : const [];
