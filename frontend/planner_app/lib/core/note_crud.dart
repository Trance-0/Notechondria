part of notechondria_frontend;

/// Note CRUD + import/export.
extension _AppShellNoteCrudX on _AppShellState {
  Future<Map<String, dynamic>> _createNote({
    String? markdown,
    String? title,
    String? description,
    String? clientDraftId,
    int? courseId,
  }) async {
    final token = _token;
    final mode = _normalizeEditorMode(
      _settings?['editor_mode'] ??
          _localSettings['editor_mode'] ??
          _profile?['editor_mode'],
    );
    final initialMarkdown =
        (markdown ?? '# ${title ?? 'Untitled note'}\n\n').trim();
    if (token == null || token.isEmpty || _offline || (courseId ?? 0) < 0) {
      final draft = _buildLocalDraft(
        title: title ?? _extractTitleFromMarkdown(initialMarkdown),
        content: initialMarkdown,
        description: description ?? '',
        editorMode: mode,
        clientDraftId: clientDraftId,
        metadataJson: jsonEncode({'course_id': courseId}),
      );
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
      'course_id': courseId,
      'client_draft_id': clientDraftId,
      'metadata_json': jsonEncode({'course_id': courseId}),
    };
    try {
      final created = await widget.client.createNote(token, payload);
      _noteSaved(created);
      return created;
    } catch (error) {
      final draft = storeLocalDraft(
        buildOfflineFallbackDraft(payload: payload),
        incrementCreated: true,
      );
      await persistLocalDrafts();
      await persistLocalStats();
      final cause = describeRequestFailure(error);
      _selectedNote = draft;
      refreshState();
      log(
        level: DebugLogLevel.warning,
        source: 'Planner.Sync.Notes/create',
        message: 'Note saved locally, remote write deferred: '
            'Planner.Sync.Notes/create \u2014 $cause.',
      );
      showMessage(
        'Note saved locally: Planner.Sync.Notes/create \u2014 '
        'write failed ($cause); kept as draft for next sync.',
      );
      return draft;
    }
  }

  Future<Map<String, dynamic>> _saveNote(
    int noteId,
    Map<String, dynamic> payload,
  ) async {
    if (noteId < 0) {
      final existing = _localDrafts.firstWhere(
        (item) => item['id'] == noteId,
        orElse: () => <String, dynamic>{},
      );
      if (existing.isEmpty) {
        throw Exception(
          'Local draft not saved: '
          'Planner.Sync.Notes/save_local \u2014 '
          'no local draft found for id=$noteId.',
        );
      }
      final updated = <String, dynamic>{
        ...existing,
        if (payload['custom_meta'] != null)
          'custom_meta': payload['custom_meta'],
        'blocks': payload['blocks'] ?? const [],
        ..._buildLocalDraft(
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
        ),
      };
      _localDrafts = _localDrafts
          .map((item) => item['id'] == noteId ? updated : item)
          .toList(growable: false);
      await persistLocalDrafts();
      _selectedNote = updated;
      refreshState();
      return updated;
    }
    final token = _token;
    if (token == null || token.isEmpty) {
      throw Exception(
        'Note not saved: '
        'Planner.Sync.Notes/save \u2014 '
        'no cloud session; sign in first.',
      );
    }
    try {
      final updated = await widget.client.updateNote(token, noteId, payload);
      _noteSaved({...payload, ...updated});
      return updated;
    } catch (error) {
      final sourceNote = _selectedNote?['id'] == noteId
          ? Map<String, dynamic>.from(_selectedNote!)
          : null;
      final fallbackDraft = storeLocalDraft(
        buildOfflineFallbackDraft(sourceNote: sourceNote, payload: payload),
      );
      await persistLocalDrafts();
      final cause = error.toString().replaceFirst('Exception: ', '');
      _selectedNote = fallbackDraft;
      refreshState();
      log(
        level: DebugLogLevel.warning,
        source: 'Planner.Sync.Notes/save',
        message: 'Note save deferred to local draft: '
            'Planner.Sync.Notes/save \u2014 $cause.',
      );
      showMessage(
        'Note saved locally: Planner.Sync.Notes/save \u2014 '
        'write failed ($cause); changes kept as a local draft.',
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

  Future<Map<String, dynamic>> _snapshotNote(
    int noteId, {
    String reason = 'manual',
  }) async {
    final token = _token;
    if (token == null || token.isEmpty || noteId < 0) {
      return {'id': noteId, 'reason': reason};
    }
    return widget.client.snapshotNote(token, noteId, reason: reason);
  }

  Future<Map<String, dynamic>> _restoreNoteVersion(
    int noteId,
    int versionId,
  ) async {
    final token = _token;
    if (token == null || token.isEmpty || noteId < 0) {
      throw Exception('Sign in to restore notes.');
    }
    final restored = await widget.client.restoreNoteVersion(
      token,
      noteId,
      versionId,
    );
    _noteSaved(restored);
    return restored;
  }

  Future<void> _importMarkdownNote() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(
            label: 'Markdown',
            uniformTypeIdentifiers: ['public.data'],
            extensions: ['md', 'markdown', 'mdx', 'txt'],
          ),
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
      showMessage("Imported '${created['title']}'.");
    } catch (error) {
      showMessage(error.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _exportNote(Map<String, dynamic> note) async {
    try {
      final detail = note['content'] != null
          ? note
          : await _fetchNoteDetail(note['id'] as int);
      final name = "${detail['title'] ?? 'note'}".replaceAll(
        RegExp(r'[\\/:*?"<>|]'),
        '_',
      );
      final bytes = Uint8List.fromList(
        utf8.encode(detail['content']?.toString() ?? _noteToMarkdown(detail)),
      );
      if (!await saveKnowledgeFile(
        bytes,
        '$name.md',
        'text/markdown',
        const XTypeGroup(label: 'Markdown', extensions: ['md']),
      )) {
        return;
      }
      showMessage("Exported '${detail['title'] ?? 'note'}'.");
    } catch (error) {
      showMessage(error.toString().replaceFirst('Exception: ', ''));
    }
  }
}
