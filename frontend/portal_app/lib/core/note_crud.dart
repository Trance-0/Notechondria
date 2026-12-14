part of notechondria_frontend;

/// Note CRUD + import/export.
extension _AppShellNoteCrudX on _AppShellState {
  Future<Map<String, dynamic>> _createNote({
    String? markdown,
    String? title,
    String? description,
    String? clientDraftId,
    Map<String, dynamic>? editorPayload,
    bool post = false,
    bool publish = false,
  }) async {
    final localCourse = (editorPayload?['course_id'] as int? ?? 0) < 0;
    final token = _offline || localCourse ? null : _token;
    final metadata = editorPayload?['metadata_json']?.toString() ??
        jsonEncode({
          'section': '',
          'autosave': false,
          if (post) 'format': 'post',
        });
    final mode = editorPayload?['editor_mode']?.toString() ??
        _settings?['editor_mode']?.toString() ??
        _profile?['editor_mode']?.toString() ??
        'P';
    final initialMarkdown =
        (markdown ?? '# ${title ?? 'Untitled note'}\n\n').trim();
    if (token == null || token.isEmpty) {
      final draft = _buildLocalDraft(
        title: title ?? _extractTitleFromMarkdown(initialMarkdown),
        content: initialMarkdown,
        description: description ?? '',
        editorMode: mode,
        clientDraftId: clientDraftId,
        metadataJson: metadata,
      );
      draft['custom_meta'] = editorPayload?['custom_meta'] ?? '';
      _localDrafts = [draft, ..._localDrafts];
      _localStats = {
        ..._localStats,
        'local_drafts_created':
            ((_localStats['local_drafts_created'] as num?)?.toInt() ?? 0) + 1,
      };
      await persistLocalDrafts();
      await persistLocalStats();
      _selectedNote = draft;
      refreshState();
      return draft;
    }
    final payload = {
      'title': title ?? _extractTitleFromMarkdown(initialMarkdown),
      'description': description ?? _excerptFromMarkdown(initialMarkdown),
      'content': initialMarkdown,
      'editor_mode': mode,
      'course_id': editorPayload?['course_id'],
      if (editorPayload?['custom_meta'] != null)
        'custom_meta': editorPayload!['custom_meta'],
      if (editorPayload?['blocks'] != null) 'blocks': editorPayload!['blocks'],
      'client_draft_id': clientDraftId,
      'metadata_json': metadata,
      'is_public': post && publish && !inFolderMode,
    };
    try {
      final created = await widget.client.createNote(token, payload);
      if (mounted && token == _token) _updateFeeds(created);
      _selectedNote = created;
      refreshState();
      return created;
    } catch (error) {
      if (token == kLocalFolderToken || _token != token) rethrow;
      final draft = storeLocalDraft(
        buildOfflineFallbackDraft(payload: payload),
        incrementCreated: true,
      );
      await persistLocalDrafts();
      await persistLocalStats();
      final cause = error.toString().replaceFirst('Exception: ', '');
      _selectedNote = draft;
      refreshState();
      log(
        level: DebugLogLevel.warning,
        source: 'Portal.Sync.Notes/create',
        message: 'Note saved locally, cloud create deferred: '
            'Portal.Sync.Notes/create \u2014 $cause.',
      );
      showMessage(
        'Note saved locally: Portal.Sync.Notes/create \u2014 '
        '$cause. Your draft remains private on this device.',
      );
      return draft;
    }
  }

  Future<Map<String, dynamic>> _saveNote(
      int noteId, Map<String, dynamic> payload) async {
    if (noteId < 0) {
      final existing = _localDrafts.firstWhere(
        (item) => item['id'] == noteId,
        orElse: () => <String, dynamic>{},
      );
      if (existing.isEmpty) {
        throw Exception(
          'Local draft not found: '
          'Portal.Sync.Notes/save_local \u2014 '
          'no local draft matches the requested id.',
        );
      }
      final updated = _buildLocalDraft(
        id: noteId,
        title: payload['title']?.toString() ??
            existing['title']?.toString() ??
            'Untitled note',
        description: payload['description']?.toString() ??
            existing['description']?.toString() ??
            '',
        content: payload['content']?.toString() ??
            existing['content']?.toString() ??
            '',
        editorMode: payload['editor_mode']?.toString() ??
            existing['editor_mode']?.toString() ??
            'P',
        clientDraftId: existing['client_draft_id']?.toString(),
        createdAt: existing['date_created']?.toString(),
        metadataJson: payload['metadata_json']?.toString() ??
            existing['metadata_json']?.toString() ??
            '{}',
      );
      updated['custom_meta'] =
          payload['custom_meta'] ?? existing['custom_meta'] ?? '';
      _localDrafts = _localDrafts
          .map((item) => item['id'] == noteId ? updated : item)
          .toList(growable: false);
      await persistLocalDrafts();
      _selectedNote = updated;
      refreshState();
      return updated;
    }
    final token = _token;
    try {
      if (token == null || token.isEmpty || _offline) {
        throw StateError('Your editing session is offline.');
      }
      final updated = await widget.client.updateNote(token, noteId, payload);
      if (mounted && token == _token) _updateFeeds(updated);
      _selectedNote = updated;
      refreshState();
      return updated;
    } catch (error) {
      if (token == kLocalFolderToken || _token != token) rethrow;
      final sourceNote = _selectedNote?['id'] == noteId
          ? Map<String, dynamic>.from(_selectedNote!)
          : null;
      final fallbackDraft = storeLocalDraft(
        buildOfflineFallbackDraft(
          sourceNote: sourceNote,
          payload: payload,
        ),
      );
      await persistLocalDrafts();
      final message = error.toString().replaceFirst('Exception: ', '');
      _selectedNote = fallbackDraft;
      refreshState();
      log(
        level: DebugLogLevel.warning,
        source: 'Portal.Sync.Notes/save',
        message: 'Note save deferred to local draft: '
            'Portal.Sync.Notes/save \u2014 $message.',
      );
      showMessage(
        'Note saved locally: Portal.Sync.Notes/save \u2014 '
        '$message. Changes kept as a local draft.',
      );
      return fallbackDraft;
    }
  }

  Future<List<Map<String, dynamic>>> _getNoteHistory(int noteId) async {
    final token = _token;
    if (token == null || token.isEmpty || noteId < 0) {
      return const [];
    }
    return widget.client.getNoteHistory(token, noteId);
  }

  Future<Map<String, dynamic>> _snapshotNote(int noteId,
      {String reason = 'manual'}) async {
    final token = _token;
    if (token == null || token.isEmpty || noteId < 0) {
      return {'id': noteId, 'reason': reason};
    }
    return widget.client.snapshotNote(token, noteId, reason: reason);
  }

  Future<Map<String, dynamic>> _restoreNoteVersion(
      int noteId, int versionId) async {
    final token = _token;
    if (token == null || token.isEmpty || noteId < 0) {
      throw Exception(
        'Note version not restored: '
        'Portal.Sync.Notes/restore_version \u2014 '
        'no cloud session or note is local-only; sign in first.',
      );
    }
    final restored =
        await widget.client.restoreNoteVersion(token, noteId, versionId);
    if (mounted && token == _token) _updateFeeds(restored);
    _selectedNote = restored;
    refreshState();
    return restored;
  }

  Future<void> _importMarkdownNote() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(
              label: 'Markdown',
              uniformTypeIdentifiers: ['public.data'],
              extensions: ['md', 'mdx', 'markdown', 'txt']),
        ],
      );
      if (file == null) {
        return;
      }
      final contents = await file.readAsString();
      final created = await _createNote(
        markdown: contents,
        title: _extractTitleFromMarkdown(contents),
        description: '',
      );
      showMessage(
          "Imported '${created['title']}': Portal.UI/import — Markdown file read.");
    } catch (error) {
      showMessage(error.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _exportNote(Map<String, dynamic> note) async {
    try {
      final detail = note['content'] != null
          ? note
          : await _fetchNoteDetail(note['id'] as int);
      final bytes = Uint8List.fromList(utf8
          .encode(detail['content']?.toString() ?? _noteToMarkdown(detail)));
      if (!await saveKnowledgeFile(
          bytes,
          "${detail['title'] ?? 'note'}.md",
          'text/markdown',
          const XTypeGroup(label: 'Markdown', extensions: ['md']))) {
        return;
      }
      showMessage("Exported '${detail['title'] ?? 'note'}'.");
    } catch (error) {
      showMessage(error.toString().replaceFirst('Exception: ', ''));
    }
  }
}
