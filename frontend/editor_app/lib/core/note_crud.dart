part of notechondria_frontend;

/// Note CRUD orchestration: create, save, upload attachments, import
/// from disk, export to markdown/zip, fetch history, and snapshot /
/// restore versions. `_promoteQueuedAttachments` is the offline-only
/// cleanup that uploads pending images when connectivity returns.
/// Markdown and ZIP exports share one frontmatter writer and use
/// the same download path as archive exports. State mutations route
/// through `refreshState()` since extensions can't call `setState`
/// directly. Extracted from `app_shell.dart` so that file stays
/// closer to the AGENTS.md §1.5 1000-line ceiling.
extension _AppShellNoteCrudX on _AppShellState {
  Future<Map<String, dynamic>> _createNote({
    String? markdown,
    String? title,
    String? description,
    String? clientDraftId,
  }) async {
    final token = _token;
    final mode = _settings?['editor_mode']?.toString() ??
        _profile?['editor_mode']?.toString() ??
        'P';
    final initialMarkdown =
        (markdown ?? '# ${title ?? 'Untitled note'}\n\n').trim();
    final courseId = _selectedCourse?['is_owned'] == true ||
            isLocalCourse(_selectedCourse) ||
            inFolderMode
        ? _selectedCategoryId
        : null;
    final meta = {
      if (courseId != null) 'course_id': courseId,
      if (inFolderMode) 'draft_folder_id': _folder?.record?.folderId,
    };
    if (token == null || token.isEmpty || _scope == 'local' || _folderPending) {
      final draft = _buildLocalDraft(
        metadataJson: jsonEncode(meta),
        title: title ?? _extractTitleFromMarkdown(initialMarkdown),
        content: initialMarkdown,
        description: description ?? '',
        editorMode: mode,
        clientDraftId: clientDraftId,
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
      _selectedIndex = 1;
      refreshState();
      return draft;
    }
    final payload = <String, dynamic>{
      'title': title ?? _extractTitleFromMarkdown(initialMarkdown),
      'description': description ?? _excerptFromMarkdown(initialMarkdown),
      'content': initialMarkdown,
      'editor_mode': mode,
      'metadata_json': jsonEncode({'section': '', 'autosave': false, ...meta}),
      if (courseId != null && courseId > 0) 'course_id': courseId,
      if (clientDraftId != null) 'client_draft_id': clientDraftId,
    };
    try {
      final created = await widget.client.createNote(token, payload);
      await _loadLearnerNotes(reset: true, query: _learnerSearchQuery);
      _selectedNote = created;
      _selectedIndex = 1;
      refreshState();
      return created;
    } catch (error) {
      final draft = storeLocalDraft(
        buildOfflineFallbackDraft(payload: payload),
        incrementCreated: true,
      );
      await persistLocalDrafts();
      await persistLocalStats();
      final cause = error.toString().replaceFirst('Exception: ', '');
      _selectedNote = draft;
      _selectedIndex = 1;
      refreshState();
      log(
        level: DebugLogLevel.warning,
        source: 'Editor.Sync.Notes/create',
        message: 'Note saved locally, creation deferred: '
            'Editor.Sync.Notes/create \u2014 $cause.',
      );
      showMessage(
        'Note saved locally: Editor.Sync.Notes/create \u2014 '
        '$cause. Draft kept for the next sync.',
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
      if (existing.isEmpty) throw Exception('Local draft not found.');
      final updated = _buildLocalDraft(
        id: noteId,
        author: existing['author'] is Map
            ? Map<String, dynamic>.from(existing['author'] as Map)
            : null,
        customMeta: payload['custom_meta']?.toString() ??
            existing['custom_meta']?.toString() ??
            '',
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
      if (token == null ||
          token.isEmpty ||
          (token == kLocalFolderToken &&
              _folder?.state != LocalFolderState.active)) {
        throw Exception(_sessionHint);
      }
      final queued = _decodeNoteMetadata(
        payload['metadata_json']?.toString() ?? '{}',
      )['queued_attachments'];
      if (queued is List && queued.isNotEmpty) {
        // A failed upload must travel with a recoverable draft, never as
        // an inaccessible local:// reference on the destination note.
        throw Exception('An attachment is waiting to upload.');
      }
      final updated = await widget.client.updateNote(token, noteId, payload);
      // The edit is durable now. A slow feed refresh need not block Back.
      unawaited(_loadLearnerNotes(reset: true));
      _selectedNote = updated;

      refreshState();
      final uuid = updated['uuid']?.toString();
      if (uuid != null) _replaceNoteUrl(uuid);
      return updated;
    } catch (error) {
      final sourceNote = _selectedNote?['id'] == noteId
          ? Map<String, dynamic>.from(_selectedNote!)
          : null;
      final fallbackDraft = storeLocalDraft({
        ...buildOfflineFallbackDraft(sourceNote: sourceNote, payload: payload),
        'custom_meta': payload['custom_meta'] ?? '',
      });
      await persistLocalDrafts();
      final cause = error.toString().replaceFirst('Exception: ', '');
      _selectedNote = fallbackDraft;

      refreshState();
      log(
        level: DebugLogLevel.warning,
        source: 'Editor.Sync.Notes/save',
        message: 'Note save deferred to local draft: '
            'Editor.Sync.Notes/save \u2014 $cause.',
      );
      showMessage(
        'Note saved locally: Editor.Sync.Notes/save \u2014 '
        '$cause. Changes kept as a local draft.',
      );
      return fallbackDraft;
    }
  }

  Future<Map<String, dynamic>> _uploadNoteAttachment(
      int noteId, XFile file) async {
    final token = _token;
    if (token == null || token.isEmpty) {
      throw Exception(
        'Attachment not uploaded: '
        'Editor.Sync.Notes/attachment.upload \u2014 '
        '$_sessionHint',
      );
    }
    return widget.client.uploadNoteAttachment(token, noteId, file);
  }

  /// Commit the rewritten body and metadata before deleting any local
  /// bytes. On failure the original draft, queue and files stay retryable.
  Future<Map<String, dynamic>> _promoteQueuedAttachments(
    Map<String, dynamic> note,
    Map<String, dynamic> metadata,
  ) async {
    final queue = metadata['queued_attachments'];
    if (queue is! List || queue.isEmpty) return note;
    final token = _token;
    if (token == null || token.isEmpty) throw Exception(_sessionHint);
    final noteId = note['id'] as int;
    var content = note['content'] as String;
    final store = await LocalAttachmentStore.open();
    final uploaded = <String>[];
    for (final entry in queue) {
      final name = entry['filename']?.toString() ?? 'attachment';
      final type =
          entry['content_type']?.toString() ?? 'application/octet-stream';
      final localUrl = entry['local_url']?.toString() ?? '';
      // Inline base64 is supported for pre-0.1.37 drafts.
      final encoded = entry['bytes_base64']?.toString() ?? '';
      final source = localUrl.isEmpty ? 'data:$type;base64,$encoded' : localUrl;
      if (!content.contains(source)) continue;
      final bytes = localUrl.isEmpty
          ? base64Decode(encoded)
          : await store.getBytes(localUrl: localUrl);
      final result = await widget.client.uploadNoteAttachment(
        token,
        noteId,
        XFile.fromData(bytes, name: name, mimeType: type),
      );
      final url = result['url']?.toString() ?? '';
      if (url.isEmpty) throw Exception('No attachment URL returned for $name.');
      content = content.replaceAll(source, url);
      if (localUrl.isNotEmpty) uploaded.add(localUrl);
    }
    final latest = await widget.client.updateNote(token, noteId, {
      'content': content,
      'metadata_json': jsonEncode({...metadata}..remove('queued_attachments')),
    });
    metadata.remove('queued_attachments');
    for (final url in uploaded) {
      try {
        await store.delete(localUrl: url);
      } catch (error) {
        log(
          level: DebugLogLevel.warning,
          source: 'Editor.Sync.Notes/attachment.promote',
          message:
              'Local attachment retained: Editor.Sync.Notes/attachment.promote — ${describeRequestFailure(error)}.',
        );
      }
    }
    return {...note, 'content': content, ...latest};
  }

  Future<List<Map<String, dynamic>>> _getNoteHistory(int noteId) async {
    final token = _token;
    if (token == null || token.isEmpty || noteId < 0) return const [];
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
        'Version not restored: Editor.Sync.Notes/restore — $_sessionHint',
      );
    }
    final restored =
        await widget.client.restoreNoteVersion(token, noteId, versionId);
    await _loadLearnerNotes(reset: true, query: _learnerSearchQuery);
    _selectedNote = restored;

    refreshState();
    return restored;
  }

  /// Imports one or more notes from a markdown file or a zip archive. Mirrors
  /// the export flow: each note may carry a YAML frontmatter block whose
  /// `title`/`description`/`category` fields are round-tripped back into the
  /// created note. Zip archives iterate every `.md` entry at any depth so a
  /// recursive export can be re-imported in one step.
  Future<void> _importMarkdownNote() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(
            label: 'Markdown or zip',
            uniformTypeIdentifiers: ['public.data'],
            extensions: ['md', 'mdx', 'markdown', 'txt', 'zip'],
          ),
        ],
      );
      if (file == null) return;
      final name = file.name.toLowerCase();
      if (name.endsWith('.zip')) {
        await _importNotesFromZip(file);
      } else {
        final contents = await file.readAsString();
        final parsed = _parseImportedMarkdown(contents);
        final created = await _createNote(
          markdown: parsed.body,
          title: parsed.title ?? _extractTitleFromMarkdown(parsed.body),
          description: parsed.description ?? '',
        );
        showMessage("Imported '${created['title']}'.");
      }
    } catch (error) {
      showMessage(error.toString().replaceFirst('Exception: ', ''));
    }
  }

  /// Decodes a zip archive and creates one note per `.md` entry.
  Future<void> _importNotesFromZip(XFile file) async {
    final bytes = await file.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);
    int importedCount = 0;
    int skippedCount = 0;
    for (final entry in archive) {
      if (!entry.isFile) continue;
      final lowerName = entry.name.toLowerCase();
      if (!(lowerName.endsWith('.md') ||
          lowerName.endsWith('.mdx') ||
          lowerName.endsWith('.markdown'))) {
        // Non-markdown entries (media, .metadata) are skipped — the current
        // import path only creates notes, not media attachments.
        skippedCount += 1;
        continue;
      }
      try {
        final content = utf8.decode(entry.content as List<int>);
        final parsed = _parseImportedMarkdown(content);
        // Fall back to the zip entry filename (without extension) when the
        // markdown has no title + no frontmatter.
        final fallbackTitle = entry.name.split('/').last.replaceAll(
              RegExp(r'\.(md|markdown)$', caseSensitive: false),
              '',
            );
        final derivedTitle = _extractTitleFromMarkdown(parsed.body);
        await _createNote(
          markdown: parsed.body,
          title: parsed.title ??
              (derivedTitle == 'Untitled note'
                  ? (fallbackTitle.isEmpty ? 'Imported note' : fallbackTitle)
                  : derivedTitle),
          description: parsed.description ?? '',
        );
        importedCount += 1;
      } catch (error) {
        log(
          level: DebugLogLevel.warning,
          source: 'Editor.LocalStore/import_zip',
          message: 'Archive entry skipped: '
              'Editor.LocalStore/import_zip \u2014 '
              '"${entry.name}": '
              '${error.toString().replaceFirst('Exception: ', '')}.',
        );
        skippedCount += 1;
      }
    }
    if (importedCount == 0) {
      showMessage('No markdown entries found in archive.');
    } else {
      final suffix = skippedCount > 0 ? ' ($skippedCount skipped)' : '';
      showMessage('Imported $importedCount note(s) from zip.$suffix');
    }
  }

  /// Splits imported markdown into optional YAML frontmatter + body. Recognizes
  /// the exact frontmatter shape we emit during export (`title`, `description`,
  /// `category`, `author`, `last_edit`).
  _ImportedMarkdown _parseImportedMarkdown(String content) {
    final lines = content.split('\n');
    if (lines.isEmpty || lines.first.trim() != '---') {
      return _ImportedMarkdown(body: content);
    }
    final closingIndex = lines.indexWhere((l) => l.trim() == '---', 1);
    if (closingIndex < 0) {
      return _ImportedMarkdown(body: content);
    }
    final headerLines = lines.sublist(1, closingIndex);
    final body = lines.sublist(closingIndex + 1).join('\n').trimLeft();
    String? title;
    String? description;
    for (final line in headerLines) {
      final colonIdx = line.indexOf(':');
      if (colonIdx <= 0) continue;
      final key = line.substring(0, colonIdx).trim().toLowerCase();
      var value = line.substring(colonIdx + 1).trim();
      // Strip surrounding quotes from yaml-escape output.
      if (value.length >= 2 &&
          ((value.startsWith('"') && value.endsWith('"')) ||
              (value.startsWith("'") && value.endsWith("'")))) {
        value = value.substring(1, value.length - 1);
      }
      if (key == 'title') {
        title = value;
      } else if (key == 'description') {
        description = value;
      }
    }
    return _ImportedMarkdown(
      title: title,
      description: description,
      body: body,
    );
  }

  Future<void> _exportNote(
      BuildContext reader, Map<String, dynamic> detail) async {
    try {
      final category = detail['course'] as Map?;
      final id = category?['id'] as int? ?? _draftCourseId(detail);
      final course = category ??
          (id == null
              ? null
              : _allCategories.where((c) => c['id'] == id).firstOrNull);
      final title = course?['title']?.toString() ?? 'Category';
      final siblings = <int, Map<String, dynamic>>{detail['id'] as int: detail};
      if (id != null) {
        if (!_hideBrowserData) {
          for (final draft
              in _localDrafts.where((d) => _draftCourseId(d) == id)) {
            siblings.putIfAbsent(draft['id'] as int, () => draft);
          }
        }
        if (_signedIn && !_offline && id > 0) {
          try {
            final rows = await widget.client.getCourseNotes(id, token: _token);
            for (final row in rows) {
              siblings.putIfAbsent(row['id'] as int, () => row);
            }
          } catch (error) {
            // The opened note remains exportable if the category is offline.
            siblings.removeWhere((key, _) => key != detail['id']);
            log(
                source: 'Editor.Export/category',
                level: DebugLogLevel.warning,
                message:
                    'Category not loaded: Editor.Export/category — ${describeRequestFailure(error)}.');
          }
        }
      }
      if (!reader.mounted) return;
      final options = await showDialog<_ExportOptions>(
        context: reader,
        builder: (_) => _ExportOptionsDialog(
          noteTitle: detail['title']?.toString() ?? 'Untitled note',
          categoryTitle: title,
          siblingCount: siblings.length,
        ),
      );
      if (options == null) return;
      // Download the other note bodies only after a category export is chosen.
      final notes = <Map<String, dynamic>>[];
      for (final row in options.recursive ? siblings.values : [detail]) {
        final note = row['content'] == null
            ? await _fetchNoteDetail(row['id'] as int)
            : row;
        notes.add({...note, if (course != null) 'course': course});
      }
      final stem = sanitizeFileName(
          options.recursive ? title : detail['title']?.toString());
      final stamp = DateTime.now()
          .toIso8601String()
          .substring(0, 19)
          .replaceAll(RegExp('[:-]'), '');
      final name = '$stem-$stamp.${options.format}';
      final zip = options.format == 'zip';
      final saved = await saveKnowledgeFile(
        _encodeNotes(notes, options),
        name,
        zip ? 'application/zip' : 'text/markdown',
        zip
            ? const XTypeGroup(label: 'ZIP', extensions: ['zip'])
            : const XTypeGroup(label: 'Markdown', extensions: ['md']),
      );
      if (saved && reader.mounted) {
        showCopyableSnackBar(
            reader, 'Exported ${notes.length} note(s) to $name.');
      }
    } catch (error) {
      if (reader.mounted) {
        showCopyableSnackBar(reader,
            'Notes not exported: Editor.Export/write — ${describeRequestFailure(error)}.',
            isError: true);
      }
    }
  }

  /// Builds YAML frontmatter block prepended to exported markdown when the
  /// user opts in to metadata.
  String _frontmatterForNote(Map<String, dynamic> note) {
    final author =
        Map<String, dynamic>.from(note['author'] as Map? ?? const {});
    final course =
        Map<String, dynamic>.from(note['course'] as Map? ?? const {});
    final buffer = StringBuffer('---\n');
    buffer.writeln('title: ${_yamlEscape(note['title']?.toString() ?? '')}');
    if ((author['username']?.toString() ?? '').isNotEmpty) {
      buffer.writeln('author: ${_yamlEscape(author['username'].toString())}');
    }
    if ((course['title']?.toString() ?? '').isNotEmpty) {
      buffer.writeln('category: ${_yamlEscape(course['title'].toString())}');
    }
    if ((note['last_edit']?.toString() ?? '').isNotEmpty) {
      buffer.writeln('last_edit: ${note['last_edit']}');
    }
    if ((note['description']?.toString() ?? '').isNotEmpty) {
      buffer.writeln(
          'description: ${_yamlEscape(note['description'].toString())}');
    }
    buffer.writeln('---');
    return buffer.toString();
  }

  String _yamlEscape(String value) {
    if (value.contains(':') || value.contains('#') || value.contains('\n')) {
      return '"${value.replaceAll('"', '\\"').replaceAll('\n', ' ')}"';
    }
    return value;
  }

  Uint8List _encodeNotes(
      List<Map<String, dynamic>> notes, _ExportOptions options) {
    String source(Map<String, dynamic> note) {
      final header = options.includeMetadata ? _frontmatterForNote(note) : '';
      final content = note['content']?.toString() ?? _noteToMarkdown(note);
      return header.isEmpty ? '$content\n' : '$header\n$content\n';
    }

    if (options.format == 'md') {
      return utf8.encode(notes.map(source).join('\n---\n\n'));
    }
    final archive = Archive();
    final seen = <String>{};
    for (final note in notes) {
      final stem = sanitizeFileName(note['title']?.toString());
      final name = uniqueFileName('$stem.md', seen);
      seen.add(name);
      final data = utf8.encode(source(note));
      archive.addFile(ArchiveFile(name, data.length, data));
    }
    return Uint8List.fromList(ZipEncoder().encode(archive)!);
  }
}
