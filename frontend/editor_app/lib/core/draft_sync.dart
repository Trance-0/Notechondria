part of notechondria_frontend;

/// Draft sync + pull-from-cloud helpers. `_pullCloudNotesToLocal` is
/// the manual pull flow with the conflict-dialog UI; `_syncLocalDraft`
/// is the push flow used after a draft is saved offline. `_sameNoteTitle`
/// and `_buildPulledLocalDraft` are small helpers consumed by both.
/// State mutations route through `refreshState()` since extensions can't
/// call `setState` directly. Extracted from `app_shell.dart` so that
/// file stays closer to the AGENTS.md §1.5 1000-line ceiling.
extension _AppShellDraftSyncX on _AppShellState {
  bool _sameNoteTitle(Map<String, dynamic> left, Map<String, dynamic> right) {
    final leftTitle = left['title']?.toString().trim().toLowerCase() ?? '';
    final rightTitle = right['title']?.toString().trim().toLowerCase() ?? '';
    return leftTitle.isNotEmpty && leftTitle == rightTitle;
  }

  Map<String, dynamic> _buildPulledLocalDraft(
    Map<String, dynamic> note, {
    Map<String, dynamic>? existingDraft,
  }) {
    final sourceAccount =
        _profile?['username']?.toString().trim().isNotEmpty == true
            ? _profile!['username'].toString().trim()
            : _profile?['email']?.toString().trim() ?? '';
    final metadata = {
      ..._decodeNoteMetadata(note['metadata_json']?.toString() ?? '{}'),
      'pulled_from_cloud_note_id': note['id'],
      'course_id': note['course_id'] ?? note['course']?['id'],
      'pulled_from_account': sourceAccount,
      'is_cloud_copy': true,
      'source_note_last_edit': note['last_edit']?.toString(),
    };
    return _buildLocalDraft(
      id: (existingDraft?['id'] as num?)?.toInt(),
      clientDraftId: existingDraft?['client_draft_id']?.toString(),
      createdAt: existingDraft?['date_created']?.toString() ??
          note['date_created']?.toString(),
      title: note['title']?.toString() ?? 'Untitled note',
      description:
          note['description']?.toString() ?? note['excerpt']?.toString() ?? '',
      content: note['content']?.toString() ?? _noteToMarkdown(note),
      editorMode: note['editor_mode']?.toString() ??
          existingDraft?['editor_mode']?.toString() ??
          'P',
      metadataJson: jsonEncode(metadata),
      customMeta: note['custom_meta']?.toString() ?? '',
      author: note['author'] is Map
          ? Map<String, dynamic>.from(note['author'] as Map)
          : null,
    );
  }

  Future<String?> _showPullConflictDialog({
    required Map<String, dynamic> localDraft,
    required Map<String, dynamic> remoteNote,
  }) async {
    if (!mounted) return null;
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Resolve note conflict'),
        content: SizedBox(
          width: (MediaQuery.of(context).size.width - 80).clamp(280.0, 640.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'A local note and a cloud note share the title '
                '"${remoteNote['title'] ?? 'Untitled note'}". Review the '
                'differences below, then choose which version to keep.',
              ),
              const SizedBox(height: 12),
              // #31: git-diff-style side-by-side (local vs cloud) so the
              // user sees exactly what changed, not just a per-side summary.
              NoteConflictDiffView(
                localContent: localDraft['content']?.toString() ?? '',
                remoteContent: remoteNote['content']?.toString() ??
                    _noteToMarkdown(remoteNote),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop('local'),
              child: const Text('Keep local')),
          FilledButton(
              onPressed: () => Navigator.of(context).pop('cloud'),
              child: const Text('Use server')),
        ],
      ),
    );
  }

  Future<ActionFeedback> _pullCloudNotesToLocal() async {
    final token = _token;
    if (token == null || token.isEmpty) {
      return ActionFeedback(
        message: 'Cloud notes not pulled: '
            'Editor.Sync.Notes/pull \u2014 '
            '$_sessionHint',
        isError: true,
      );
    }
    try {
      final pulledDrafts = List<Map<String, dynamic>>.from(_localDrafts);
      var imported = 0;
      var updated = 0;
      var skipped = 0;
      var offset = 0;
      var hasMore = true;
      while (hasMore) {
        final page = await widget.client
            .listNotes(token: token, offset: offset, limit: 50);
        final rows = (page['results'] as List<dynamic>? ?? const [])
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList(growable: false);
        hasMore = page['has_more'] == true && rows.isNotEmpty;
        offset += rows.length;
        for (final summary in rows) {
          final noteId = (summary['id'] as num?)?.toInt();
          if (noteId == null) continue;
          final detail =
              await widget.client.getNoteDetail(noteId, token: token);
          final pulledIndex = pulledDrafts.indexWhere((draft) {
            final metadata =
                _decodeNoteMetadata(draft['metadata_json']?.toString() ?? '{}');
            return (metadata['pulled_from_cloud_note_id'] as num?)?.toInt() ==
                noteId;
          });
          if (pulledIndex >= 0) {
            final local = pulledDrafts[pulledIndex];
            if (local['content'] != detail['content']) {
              final decision = await _showPullConflictDialog(
                localDraft: local,
                remoteNote: detail,
              );
              if (decision != 'cloud') {
                skipped++;
                continue;
              }
            }
            pulledDrafts[pulledIndex] = _buildPulledLocalDraft(
              detail,
              existingDraft: pulledDrafts[pulledIndex],
            );
            updated += 1;
            continue;
          }
          final conflictIndex =
              pulledDrafts.indexWhere((draft) => _sameNoteTitle(draft, detail));
          if (conflictIndex >= 0) {
            final decision = await _showPullConflictDialog(
                localDraft: pulledDrafts[conflictIndex], remoteNote: detail);
            if (!mounted) {
              return const ActionFeedback(
                  message: 'Cloud notes pull cancelled: '
                      'Editor.Sync.Notes/pull \u2014 '
                      'widget unmounted during conflict dialog.',
                  isError: true);
            }
            if (decision != 'cloud') {
              skipped += 1;
              continue;
            }
            pulledDrafts[conflictIndex] = _buildPulledLocalDraft(detail,
                existingDraft: pulledDrafts[conflictIndex]);
            updated += 1;
            continue;
          }
          pulledDrafts.insert(0, _buildPulledLocalDraft(detail));
          imported += 1;
        }
      }
      _localDrafts = List<Map<String, dynamic>>.unmodifiable(pulledDrafts);
      _localStats = {
        ..._localStats,
        'cloud_notes_pulled':
            ((_localStats['cloud_notes_pulled'] as num?)?.toInt() ?? 0) +
                imported +
                updated,
        'last_pull_at': DateTime.now().toUtc().toIso8601String(),
      };
      await persistLocalDrafts();
      await persistLocalStats();
      // Refresh remote courses and notes so the full cloud state is visible.
      await _loadInitialData();
      if (mounted) refreshState();
      final segments = <String>[];
      if (imported > 0) segments.add('imported $imported');
      if (updated > 0) segments.add('updated $updated');
      if (skipped > 0) segments.add('kept $skipped local');
      final summary = segments.isEmpty
          ? 'local copies already match the cloud'
          : segments.join(', ');
      log(
        level: DebugLogLevel.info,
        source: 'Editor.Sync.Notes/pull',
        message: 'Cloud notes pulled: Editor.Sync.Notes/pull \u2014 $summary.',
      );
      return ActionFeedback(
          message: 'Cloud notes pulled: '
              'Editor.Sync.Notes/pull \u2014 $summary.');
    } catch (error) {
      final cause = error.toString().replaceFirst('Exception: ', '');
      log(
        level: DebugLogLevel.error,
        source: 'Editor.Sync.Notes/pull',
        message: 'Cloud notes not pulled: '
            'Editor.Sync.Notes/pull \u2014 $cause.',
      );
      return ActionFeedback(
          message: 'Cloud notes not pulled: '
              'Editor.Sync.Notes/pull \u2014 $cause.',
          isError: true);
    }
  }

  Future<Map<String, dynamic>> _syncLocalDraft(
      Map<String, dynamic> draft) async {
    final token = _token;
    if (token == null || token.isEmpty) {
      throw Exception(
        'Local draft not synced: '
        'Editor.Sync.Notes/push \u2014 '
        '$_sessionHint',
      );
    }
    if (inFolderMode && !canMoveBrowserDataToFolder) {
      throw Exception('Browser data belongs to a different account.');
    }
    final metadata = _decodeNoteMetadata(
      draft['metadata_json']?.toString() ?? '{}',
    );
    var courseId = _draftCourseId(draft);
    if (courseId != null && courseId < 0) {
      final matches = _localCourses.where((c) => c['id'] == courseId);
      if (matches.isEmpty) {
        courseId = null;
      } else {
        final created = await _syncLocalCourse(matches.first);
        draft = _remapDraftCourseId(draft, courseId, created['id'] as int);
        courseId = created['id'] as int;
      }
    } else if (inFolderMode &&
        metadata['draft_folder_id'] != _folder?.record?.folderId) {
      // A cloud course id can name an unrelated category in this folder.
      courseId = null;
    }
    metadata['course_id'] = courseId;
    final pulledId = metadata['pulled_from_cloud_note_id'];
    final account =
        metadata['pulled_from_account']?.toString().trim().toLowerCase() ?? '';
    final current = currentUsername?.trim().isNotEmpty == true
        ? currentUsername!.trim()
        : _profile?['email']?.toString().trim() ?? '';
    final updateCopy = !inFolderMode &&
        pulledId is int &&
        pulledId > 0 &&
        account.isNotEmpty &&
        account == current.toLowerCase();
    if (inFolderMode) {
      for (final key in [
        'pulled_from_cloud_note_id',
        'pulled_from_account',
        'is_cloud_copy',
        'source_note_last_edit',
        'offline_source_note_id',
      ]) {
        metadata.remove(key);
      }
    }
    metadata.remove('draft_folder_id');
    final payload = <String, dynamic>{
      'title': draft['title'] ?? 'Untitled note',
      'description': draft['description'] ?? '',
      'content': draft['content'] ?? '',
      'editor_mode': _normalizeEditorMode(draft['editor_mode']),
      'course_id': courseId,
      'metadata_json': jsonEncode(metadata),
      'custom_meta': draft['custom_meta'] ?? '',
      if (!updateCopy && draft['client_draft_id'] != null)
        'client_draft_id': draft['client_draft_id'],
      if (!updateCopy) 'is_public': false,
    };
    // A cloud copy may update its original, but never a same-numbered file
    // in a folder. Keep the source until all uploads and the PATCH succeed.
    final saved = updateCopy
        ? await widget.client.updateNote(token, pulledId, payload)
        : await widget.client.createNote(token, payload);
    final synced = await _promoteQueuedAttachments({
      ...payload,
      ...saved,
    }, metadata);
    final local = {
      ...draft,
      'content': synced['content'],
      'metadata_json': jsonEncode({
        ...metadata,
        if (updateCopy) 'source_note_last_edit': synced['last_edit'],
      }),
    }..remove('last_sync_error');
    if (updateCopy) {
      _localDrafts = [
        for (final item in _localDrafts)
          if (item['id'] == draft['id']) local else item,
      ];
    } else {
      await _moveDraftToLocalTrash(
        local,
        serverNoteId: synced['id'] as int?,
        serverNoteUuid: synced['uuid']?.toString(),
      );
      _localDrafts =
          _localDrafts.where((item) => item['id'] != draft['id']).toList();
    }
    _localStats = {
      ..._localStats,
      'local_drafts_synced':
          ((_localStats['local_drafts_synced'] as num?)?.toInt() ?? 0) + 1,
      'last_sync_at': DateTime.now().toUtc().toIso8601String(),
    };
    await persistLocalDrafts();
    await persistLocalStats();
    await knowledgeLibrary.replaceNote(draft, updateCopy ? local : synced);
    if (mounted) refreshState();
    log(
      level: DebugLogLevel.info,
      source: 'Editor.Sync.Notes/push',
      message:
          'Local draft synced: Editor.Sync.Notes/push — saved to $_destination.',
    );
    return synced;
  }
}
