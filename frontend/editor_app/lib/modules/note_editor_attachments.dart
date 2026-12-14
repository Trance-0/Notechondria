part of notechondria_frontend;

/// Attachment subsystem for `_NoteEditorDialogState`: pick and upload
/// files from the platform picker, maintain the stored attachment
/// list, delete local attachments, and sniff content-types. Extracted
/// as an extension so `modules/note_editor.dart` stays closer to the
/// AGENTS.md §1.5 1000-line ceiling.
extension _NoteEditorAttachmentsX on _NoteEditorDialogState {
  Future<void> _addAttachment() async {
    final file = await openFile();
    if (file == null || !mounted) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    if (bytes.length > LocalAttachmentStore.maxBytesPerAttachment) {
      throw Exception(
        'The file exceeds the ${LocalAttachmentStore.maxBytesPerAttachment ~/ (1024 * 1024)} MB per-attachment limit.',
      );
    }
    final contentType = _guessContentType(file.name, bytes);
    final upload = widget.onUploadAttachment;
    final noteId = _note['id'] as int;
    String? url;
    var name = file.name;
    if (noteId > 0 && upload != null) {
      try {
        final uploaded = await upload(noteId, file);
        url = uploaded['url']?.toString();
        name = uploaded['original_filename']?.toString() ?? file.name;
      } catch (error) {
        widget.onLogEvent(
          source: 'Editor.Sync.Notes/attachment.upload',
          message:
              'Attachment upload deferred: Editor.Sync.Notes/attachment.upload — ${describeRequestFailure(error)}.',
          level: DebugLogLevel.warning,
        );
      }
    }
    if (!mounted) return;
    if (url == null || url.isEmpty) {
      final store = await LocalAttachmentStore.open();
      final key = _resolveStoreNoteUuid();
      final existing = await store.listForNote(key);
      final record = await store.put(
        noteUuid: key,
        filename: uniqueFileName(sanitizeFileName(file.name),
            {for (final entry in existing) entry.filename}),
        contentType: contentType,
        bytes: bytes,
      );
      if (!mounted) return;
      name = record.filename;
      url = record.localUrl;
      _metadata['queued_attachments'] = [
        ..._readQueuedAttachmentEntries(),
        {
          'filename': record.filename,
          'content_type': record.contentType,
          'size_bytes': record.sizeBytes,
          'local_url': url,
          'note_uuid': record.noteUuid,
          'queued_at': record.createdAt.toIso8601String(),
        },
      ];
      showCopyableSnackBar(
        context,
        'Attachment kept locally: Editor.Sync.Notes/attachment.queue — $name will upload on the next sync.',
      );
    }
    _commitEditingLiveParagraph();
    final prefix = contentType.startsWith('image/') ? '!' : '';
    final label = name.replaceAll(']', r'\]').replaceAll('\n', ' ');
    final embed = '$prefix[$label]($url)';
    final current = _bodyController.text;
    final selection = _bodyController.selection;
    final offset = selection.isValid ? selection.end : current.length;
    final next = current.replaceRange(offset, offset, '\n\n$embed');
    _bodyController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: offset + 2 + embed.length),
    );
    _handleChanged();
  }

  /// Store-key rules:
  ///   - server note with a uuid: use the uuid verbatim.
  ///   - local draft without a server uuid: prefix with `local-`
  ///     + client-draft-id so the namespace never collides.
  String _resolveStoreNoteUuid() {
    final serverUuid = _note['uuid']?.toString() ?? '';
    if (serverUuid.isNotEmpty) return serverUuid;
    final client =
        _note['client_draft_id']?.toString() ?? _note['id']?.toString() ?? '';
    return client.isEmpty ? 'local-unknown' : 'local-$client';
  }

  /// Opens a modal bottom sheet listing every attachment currently
  /// embedded in the note:
  ///   - **Local (queued)**: entries from
  ///     `metadata_json['queued_attachments']` that carry a
  ///     `local_url`. These have a small inline image preview
  ///     (via FutureBuilder + LocalAttachmentStore.getBytes) for
  ///     image/* content-types. Delete removes from the store,
  ///     drops the queue entry, and strips the URL from the body.
  ///   - **Cloud (CDN URLs)**: `http(s)://...` URLs scraped from
  ///     the body. Shown read-only with a copy-link action; to
  ///     delete a cloud attachment the user still goes through
  ///     the server endpoint (not wired here).
  ///
  /// The sheet is populated from a snapshot of the current state;
  /// it does not live-update while open. Closing and re-opening
  /// refreshes the list.
  Future<void> _openAttachmentsList() async {
    final queued = _readQueuedAttachmentEntries();
    final cloudUrls = _extractCloudAttachmentUrls(_bodyController.text);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.7,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                  child: Text(
                    AppLocalizations.of(ctx).storageAttachments,
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Text(
                    '${queued.length} local, ${cloudUrls.length} uploaded',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.zero,
                    children: [
                      if (queued.isEmpty && cloudUrls.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(32),
                          child: Center(
                            child: Text(
                              'No attachments in this note yet.',
                            ),
                          ),
                        ),
                      for (final entry in queued)
                        _AttachmentSheetRow(
                          filename: (entry['filename'] ?? '').toString(),
                          sizeBytes:
                              (entry['size_bytes'] as num?)?.toInt() ?? 0,
                          contentType: (entry['content_type'] ?? '').toString(),
                          localUrl: (entry['local_url'] ?? '').toString(),
                          cloudUrl: null,
                          onDelete: () async {
                            Navigator.of(ctx).pop();
                            await _deleteLocalAttachment(entry);
                            if (mounted) await _openAttachmentsList();
                          },
                        ),
                      for (final url in cloudUrls)
                        _AttachmentSheetRow(
                          filename: _filenameFromUrl(url),
                          sizeBytes: 0,
                          contentType: _guessContentType(
                              _filenameFromUrl(url), Uint8List(0)),
                          localUrl: null,
                          cloudUrl: url,
                          onDelete: null,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Reads the list of local queued-attachment entries from the
  /// draft's metadata. Returns an empty list when the note has
  /// never been pickered or when migration stripped the queue.
  List<Map<String, dynamic>> _readQueuedAttachmentEntries() {
    final raw = _metadata['queued_attachments'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .where((entry) =>
            (entry['local_url']?.toString().isNotEmpty ?? false) ||
            (entry['filename']?.toString().isNotEmpty ?? false))
        .toList(growable: false);
  }

  /// Extracts every `http(s)://...` image / link URL embedded in the
  /// note body. Used by the attachments sheet to surface
  /// already-uploaded CDN attachments.
  List<String> _extractCloudAttachmentUrls(String body) {
    final re = RegExp(
      r'(?:!\[[^\]]*\]|\[[^\]]*\])\(((?:https?://|nc-folder:)[^)\s]+)\)',
    );
    final seen = <String>{};
    final out = <String>[];
    for (final match in re.allMatches(body)) {
      final url = match.group(1);
      if (url == null) continue;
      if (seen.add(url)) out.add(url);
    }
    return out;
  }

  String _filenameFromUrl(String url) {
    try {
      final uri = Uri.parse(url);
      if (uri.pathSegments.isEmpty) return url;
      return uri.pathSegments.last;
    } catch (_) {
      return url;
    }
  }

  /// First save the change, then release the blob. Preserve text sharing
  /// a line with the attachment and orphaned links outside Markdown.
  Future<void> _deleteLocalAttachment(Map<String, dynamic> entry) async {
    final url = entry['local_url']?.toString() ?? '';
    if (url.isEmpty) return;
    final link = RegExp(r'!?\[[^\]]*\]\(' + RegExp.escape(url) + r'\)');
    _bodyController.text = _bodyController.text.replaceAll(link, '');
    _metadata['queued_attachments'] = _readQueuedAttachmentEntries()
        .where((item) => item['local_url'] != url)
        .toList();
    _handleChanged();
    await _save(reason: 'remove_attachment');
    if (_dirty || _bodyController.text.contains(url)) return;
    try {
      final store = await LocalAttachmentStore.open();
      await store.delete(localUrl: url);
    } catch (error) {
      widget.onLogEvent(
        source: 'Editor.UI/editor.attachment.delete',
        message:
            'Local attachment retained: Editor.UI/editor.attachment.delete — ${describeRequestFailure(error)}.',
        level: DebugLogLevel.warning,
      );
    }
  }

  /// Best-effort content-type guess from filename extension, falling back
  /// to a short magic-bytes sniff for common image formats when the
  /// extension is missing.
  String _guessContentType(String filename, Uint8List bytes) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.svg')) return 'image/svg+xml';
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.md') || lower.endsWith('.markdown')) {
      return 'text/markdown';
    }
    if (lower.endsWith('.txt')) return 'text/plain';
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    return 'application/octet-stream';
  }
}
