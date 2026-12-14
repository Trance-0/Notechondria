part of notechondria_frontend;

/// Full-screen note editor supporting plain-text and live-markdown editing.
class _NoteEditorDialog extends StatefulWidget {
  const _NoteEditorDialog({
    required this.note,
    required this.library,
    required this.creating,
    required this.inFolder,
    required this.courses,
    required this.editorMode,
    required this.onSave,
    required this.onSnapshot,
    required this.onGetHistory,
    required this.onRestoreVersion,
    required this.onLogEvent,
    this.onUploadAttachment,
    this.onUploadCover,
    this.onDeleteCover,
  });

  final Map<String, dynamic> note;
  final KnowledgeLibrary library;
  final bool creating;
  final bool inFolder;
  final List<Map<String, dynamic>> courses;
  final String editorMode;
  final Future<Map<String, dynamic>> Function(
    int noteId,
    Map<String, dynamic> payload,
  ) onSave;
  final Future<Map<String, dynamic>> Function(int noteId, {String reason})
      onSnapshot;
  final Future<List<Map<String, dynamic>>> Function(int noteId) onGetHistory;
  final Future<Map<String, dynamic>> Function(int noteId, int versionId)
      onRestoreVersion;
  final EditorLogSink onLogEvent;
  final Future<Map<String, dynamic>> Function(int noteId, XFile file)?
      onUploadAttachment;

  /// Multipart upload of a cover image; returns the updated note
  /// summary so the editor can swap its local `cover_image_url`
  /// without an extra round-trip. Null when offline / signed out.
  final Future<Map<String, dynamic>> Function(int noteId, XFile file)?
      onUploadCover;

  /// Clear the cover image. Returns the updated note summary.
  final Future<Map<String, dynamic>> Function(int noteId)? onDeleteCover;

  @override
  State<_NoteEditorDialog> createState() => _NoteEditorDialogState();
}

class _NoteEditorDialogState extends State<_NoteEditorDialog> {
  late final TextEditingController _titleController;
  late final _MarkdownHighlightingController _bodyController;
  final ScrollController _previewScrollController = ScrollController();
  Timer? _autosaveTimer;
  DateTime? _lastSavedAt;
  DateTime? _lastVersionSnapshotAt;
  String? _saveError;
  bool _dirty = false;
  int _revision = 0;
  Future<void>? _pendingSave;
  bool _closing = false;
  bool _pickingAttachment = false;
  List<String>? _liveBlocks;
  late Map<String, dynamic> _note;
  late Map<String, dynamic> _metadata;
  late String _editorMode;

  /// Index of the paragraph currently being edited inline in the Typora-style
  /// live editor. Null means every paragraph is rendered as a preview.
  int? _liveEditingParagraphIndex;

  /// Scratch controller used while a paragraph is being edited. Rebuilt every
  /// time the user enters a different paragraph and disposed on commit.
  TextEditingController? _liveParagraphController;
  final FocusNode _liveParagraphFocusNode = FocusNode();

  Map<String, dynamic> _noteMetadata(Map<String, dynamic> note) {
    final result = _decodeNoteMetadata(note['metadata_json']?.toString() ?? '');
    for (final key in [
      'description',
      'custom_meta',
      'is_public',
      'course_id',
    ]) {
      if (note.containsKey(key)) result[key] = note[key];
    }
    if (note.containsKey('course')) {
      result['course_id'] = (note['course'] as Map?)?['id'];
    }
    return result;
  }

  @override
  void initState() {
    super.initState();
    _note = Map<String, dynamic>.from(widget.note);
    _metadata = _noteMetadata(_note);
    _titleController = TextEditingController(
      text: _note['title']?.toString() ?? 'Untitled note',
    );
    _bodyController = _MarkdownHighlightingController(
      text: _bodyWithoutTitle(
        _note['content']?.toString() ?? _noteToMarkdown(_note),
        title: _titleController.text,
      ),
    );
    final noteEditorMode = _note['editor_mode']?.toString() ?? '';
    _editorMode =
        noteEditorMode.isNotEmpty ? noteEditorMode : widget.editorMode;
    // Fall back to live markdown if the note was saved as block editor.
    if (_editorMode == 'B') _editorMode = 'G';
    if (widget.creating) {
      _titleController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _titleController.text.length,
      );
    }
    // When the paragraph being edited inline loses focus, commit its contents
    // back into _bodyController and swap it back to a rendered preview.
    _liveParagraphFocusNode.addListener(_handleLiveParagraphFocusChange);
  }

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    _titleController.dispose();
    _bodyController.dispose();
    _previewScrollController.dispose();
    _liveParagraphFocusNode.removeListener(_handleLiveParagraphFocusChange);
    _liveParagraphFocusNode.dispose();
    _liveParagraphController?.dispose();
    super.dispose();
  }

  /// Splits the current body into top-level markdown blocks. Unlike a naive
  /// `split(\n\s*\n)`, this walks the source line-by-line so multi-line
  /// constructs stay in a single paragraph entry:
  ///   * fenced code blocks (``` or ~~~) including blank lines inside the fence
  ///   * HTML blocks such as `<details>…</details>` and `<summary>` regions
  ///   * pipe tables (header row followed by a `|---|---|` separator)
  ///   * lists and blockquotes that have no intervening blank lines
  ///   * ATX headings (single-line, but kept as their own block)
  /// Every block returned here is later re-joined with `\n\n`, so the parser
  /// treats each entry as its own top-level markdown block when rendering.
  List<String> _liveParagraphs() {
    final text = _bodyController.text;
    if (text.isEmpty) return const [''];
    final lines = text.split('\n');
    final blocks = <String>[];
    final buffer = <String>[];

    void flush() {
      if (buffer.isEmpty) return;
      // Trim trailing empty lines inside a block; they are block separators.
      while (buffer.isNotEmpty && buffer.last.trim().isEmpty) {
        buffer.removeLast();
      }
      if (buffer.isNotEmpty) {
        blocks.add(buffer.join('\n'));
      }
      buffer.clear();
    }

    final fenceOpen = RegExp(r'^\s{0,3}(`{3,}|~{3,})');
    final headingLine = RegExp(r'^\s{0,3}#{1,6}\s');
    final tableSeparator =
        RegExp(r'^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)+\|?\s*$');
    final htmlBlockOpen = RegExp(
        r'^\s{0,3}<(details|summary|table|thead|tbody|tr|div|section|article|aside|figure|pre|blockquote)\b',
        caseSensitive: false);

    int i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trimLeft();

      // Blank line → current block ends.
      if (line.trim().isEmpty) {
        flush();
        i++;
        continue;
      }

      // Fenced code block — consume until matching closing fence.
      final fenceMatch = fenceOpen.firstMatch(line);
      if (fenceMatch != null) {
        flush();
        final fenceMarker = fenceMatch.group(1)!;
        final fenceChar = fenceMarker[0];
        final fenceLen = fenceMarker.length;
        buffer.add(line);
        i++;
        while (i < lines.length) {
          final inner = lines[i];
          buffer.add(inner);
          i++;
          final closeMatch = RegExp('^\\s{0,3}($fenceChar{$fenceLen,})\\s*\$')
              .firstMatch(inner);
          if (closeMatch != null) break;
        }
        flush();
        continue;
      }

      // HTML block — consume until a blank line or a matching closing tag.
      final htmlMatch = htmlBlockOpen.firstMatch(line);
      if (htmlMatch != null) {
        flush();
        final tag = htmlMatch.group(1)!.toLowerCase();
        final closeTag = RegExp('</$tag\\s*>', caseSensitive: false);
        buffer.add(line);
        // Single-line HTML block (opens and closes on the same line) still
        // flushes immediately via the blank-line / EOF path below.
        if (closeTag.hasMatch(line)) {
          i++;
          flush();
          continue;
        }
        i++;
        while (i < lines.length) {
          final inner = lines[i];
          buffer.add(inner);
          i++;
          if (closeTag.hasMatch(inner)) break;
        }
        flush();
        continue;
      }

      // ATX heading — emit as its own block so the caller can tap into it
      // without dragging adjacent paragraphs along.
      if (headingLine.hasMatch(line)) {
        flush();
        buffer.add(line);
        flush();
        i++;
        continue;
      }

      // Pipe table — current line starts with `|` and the next line is the
      // `|---|---|` separator. Consume all subsequent non-blank rows.
      if (trimmed.startsWith('|') &&
          i + 1 < lines.length &&
          tableSeparator.hasMatch(lines[i + 1])) {
        flush();
        buffer.add(line);
        buffer.add(lines[i + 1]);
        i += 2;
        while (i < lines.length && lines[i].trim().isNotEmpty) {
          buffer.add(lines[i]);
          i++;
        }
        flush();
        continue;
      }

      // Default: accumulate until the next blank line (handles paragraphs,
      // lists, blockquotes, setext headings, etc. as a single block).
      buffer.add(line);
      i++;
    }

    flush();
    if (blocks.isEmpty) return const [''];
    return blocks;
  }

  /// Keep the active block stable until focus moves. Re-parsing an empty
  /// insertion while typing would drop it and overwrite the following block.
  String get _currentBody {
    final index = _liveEditingParagraphIndex;
    final blocks = _liveBlocks;
    if (index == null || blocks == null) return _bodyController.text;
    final text = _liveParagraphController!.text;
    if (text == blocks[index]) return _bodyController.text;
    return ([...blocks]..[index] = text).join('\n\n');
  }

  void _beginEditingLiveParagraph(int index, {bool insert = false}) {
    _commitEditingLiveParagraph();
    final blocks = [..._liveParagraphs()];
    if (insert) {
      index = index.clamp(0, blocks.length);
      if (blocks.length == 1 && blocks.first.isEmpty) {
        index = 0;
      } else {
        blocks.insert(index, '');
      }
    }
    if (index < 0 || index >= blocks.length) return;
    _liveParagraphController = TextEditingController(text: blocks[index]);
    setState(() {
      _liveBlocks = blocks;
      _liveEditingParagraphIndex = index;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _liveEditingParagraphIndex != null) {
        _liveParagraphFocusNode.requestFocus();
      }
    });
  }

  void _commitEditingLiveParagraph() {
    final controller = _liveParagraphController;
    if (controller == null) return;
    _bodyController.text = _currentBody;
    setState(() {
      _liveBlocks = null;
      _liveEditingParagraphIndex = null;
      _liveParagraphController = null;
    });
    // The departing TextField still owns the controller this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
  }

  void _handleLiveParagraphFocusChange() {
    if (mounted && !_liveParagraphFocusNode.hasFocus) {
      _commitEditingLiveParagraph();
    }
  }

  void _handleChanged() {
    _revision++;
    final wasDirty = _dirty;
    _dirty = true;
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(const Duration(seconds: 3), () {
      unawaited(_save(reason: 'autosave'));
    });
    if (!wasDirty) setState(() {});
  }

  /// Back and Save wait for an in-flight autosave, then flush edits typed
  /// during that request. A failed write keeps the editor open for retry.
  Future<void> _save({String reason = 'manual'}) async {
    while (_pendingSave != null) {
      await _pendingSave;
    }
    if (!mounted || !_dirty) return;
    _autosaveTimer?.cancel();
    final save = _writeRevision(reason);
    setState(() {
      _pendingSave = save;
    });
    try {
      await save;
    } finally {
      _pendingSave = null;
      if (mounted) setState(() {});
    }
  }

  Future<void> _writeRevision(String reason) async {
    final revision = _revision;
    final title = _titleController.text.trim().isEmpty
        ? AppLocalizations.of(context).noteUntitled
        : _titleController.text.trim();
    final original = _note;
    _saveError = null;
    try {
      final updated = await widget.onSave(_note['id'] as int, {
        'title': title,
        'description': _metadata['description'] ?? '',
        'course_id': _metadata['course_id'],
        'is_public': _metadata['is_public'] == true,
        'content': _composeMarkdown(title, _currentBody),
        'metadata_json': jsonEncode({..._metadata}..remove('custom_meta')),
        'custom_meta': _metadata['custom_meta']?.toString() ?? '',
        'editor_mode': _editorMode,
      });
      if (!mounted) return;
      _note = updated;
      _dirty = revision != _revision;
      _lastSavedAt = DateTime.now();
      if (original['id'] != updated['id']) {
        // A disconnected save creates a separate rescue draft. The
        // original still exists, so keep its bookmark and history intact.
        _metadata = {..._noteMetadata(updated), ..._metadata};
        showCopyableSnackBar(
          context,
          AppLocalizations.of(context).feedLocalDraftBadge,
        );
      } else {
        unawaited(widget.library.replaceNote(original, updated));
      }
      if (reason == 'autosave') {
        final label = _autosaveSnapshotReason();
        if (label != null) await _snapshot(label);
      }
    } catch (error) {
      _saveError =
          'Note not saved: Editor.UI/editor.save — ${describeRequestFailure(error)}.';
    }
  }

  Future<void> _snapshot(String reason) async {
    if ((_note['id'] as int) < 0) return;
    try {
      await widget.onSnapshot(_note['id'] as int, reason: reason);
      _lastVersionSnapshotAt = DateTime.now();
    } catch (error) {
      widget.onLogEvent(
        source: 'Editor.Sync.Notes/snapshot',
        message:
            'Version not saved: Editor.Sync.Notes/snapshot — ${describeRequestFailure(error)}.',
        level: DebugLogLevel.warning,
      );
    }
  }

  Future<void> _close() async {
    if (_closing || _pickingAttachment) return;
    setState(() => _closing = true);
    FocusManager.instance.primaryFocus?.unfocus();
    _commitEditingLiveParagraph();
    _autosaveTimer?.cancel();
    await _save(reason: 'close');
    if (!mounted) return;
    if (_dirty || _saveError != null) {
      setState(() => _closing = false);
      return;
    }
    if (_revision > 0) await _snapshot('quit');
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _openDetails({bool history = false}) async {
    _commitEditingLiveParagraph();
    await _save(reason: 'details');
    if (!mounted || _dirty || _closing) return;
    final noteId = _note['id'] as int;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _NoteMetadataDialog(
        note: _note,
        courses: widget.courses,
        metadata: _metadata,
        showHistory: history,
        allowPublicToggle: noteId > 0 && !widget.inFolder,
        onGetHistory: widget.onGetHistory,
        onRestoreVersion: widget.onRestoreVersion,
        onUploadCover: (noteId > 0 && widget.onUploadCover != null)
            ? (file) => widget.onUploadCover!(noteId, file)
            : null,
        onDeleteCover: (noteId > 0 && widget.onDeleteCover != null)
            ? () => widget.onDeleteCover!(noteId)
            : null,
      ),
    );
    if (result == null || !mounted) return;
    final restored = result['restored_note'];
    if (restored is Map<String, dynamic>) {
      unawaited(widget.library.replaceNote(_note, restored));
      setState(() {
        _note = restored;
        _metadata = _noteMetadata(restored);
        _editorMode = restored['editor_mode']?.toString() ?? _editorMode;
        _titleController.text = restored['title']?.toString() ?? '';
        _bodyController.text = _bodyWithoutTitle(
          restored['content']?.toString() ?? '',
          title: _titleController.text,
        );
        _lastSavedAt = DateTime.now();
      });
      return;
    }
    _metadata.addAll(result);
    _handleChanged();
    await _save(reason: 'metadata');
  }

  String? _autosaveSnapshotReason() {
    final last = _lastVersionSnapshotAt;
    if (last == null) return 'autosave_1h';
    final elapsed = DateTime.now().difference(last);
    if (elapsed.inHours >= 1) return 'autosave_1h';
    if (elapsed.inMinutes >= 10) return 'autosave_10m';
    if (elapsed.inMinutes >= 1) return 'autosave_1m';
    return null;
  }

  void _setEditorMode(String mode) {
    if (_editorMode == mode) return;
    _commitEditingLiveParagraph();
    setState(() => _editorMode = mode);
    _handleChanged();
  }

  /// Builds the Typora-style stacked paragraph editor. Each paragraph is
  /// either a tap-to-edit preview or an active borderless TextField.
  Widget _buildInlineLiveMarkdownBody() {
    final paragraphs = _liveBlocks ?? _liveParagraphs();
    final editingIndex = _liveEditingParagraphIndex;
    return Scrollbar(
      controller: _previewScrollController,
      thumbVisibility: true,
      child: SingleChildScrollView(
        controller: _previewScrollController,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildParagraphInsertSlot(0),
            for (var i = 0; i < paragraphs.length; i++) ...[
              if (editingIndex == i)
                _buildInlineParagraphEditor()
              else
                _buildInlineParagraphPreview(i, paragraphs[i]),
              _buildParagraphInsertSlot(i + 1),
            ],
          ],
        ),
      ),
    );
  }

  /// A paragraph rendered in preview mode. Clicking it swaps to edit mode.
  Widget _buildInlineParagraphPreview(int index, String source) {
    final trimmed = source.trim();
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => _beginEditingLiveParagraph(index),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
        child: trimmed.isEmpty
            ? Text(
                AppLocalizations.of(context).noteWriteHint,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.outline,
                      fontStyle: FontStyle.italic,
                    ),
              )
            : MarkdownBody(
                data: source,
                selectable: false,
                builders: _markdownBuilders(),
                sizedImageBuilder: _localAttachmentImageBuilder,
                inlineSyntaxes: _markdownInlineSyntaxes(),
                blockSyntaxes: _markdownBlockSyntaxes(),
                styleSheet: _markdownStyleSheet(context),
              ),
      ),
    );
  }

  /// The active paragraph editor. Borderless TextField so it visually blends
  /// with the surrounding preview rows.
  Widget _buildInlineParagraphEditor() {
    final controller = _liveParagraphController;
    if (controller == null) {
      // Shouldn't happen, but fall back to a stale preview if it does.
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
      child: TextField(
        controller: controller,
        onChanged: (_) => _handleChanged(),
        focusNode: _liveParagraphFocusNode,
        maxLines: null,
        autofocus: true,
        textAlignVertical: TextAlignVertical.top,
        decoration: InputDecoration(
          isDense: true,
          border: InputBorder.none,
          hintText: AppLocalizations.of(context).noteWriteHint,
        ),
      ),
    );
  }

  /// Thin hairline button sitting between paragraphs. Only visible on hover;
  /// clicking inserts an empty paragraph at that slot and focuses it.
  Widget _buildParagraphInsertSlot(int index) {
    return _HoverInsertSlot(
      onTap: () => _beginEditingLiveParagraph(index, insert: true),
    );
  }

  Future<void> _pickAndUploadAttachment() async {
    if (_pickingAttachment) return;
    _commitEditingLiveParagraph();
    setState(() => _pickingAttachment = true);
    try {
      await _addAttachment();
    } catch (error) {
      if (mounted) {
        showCopyableSnackBar(
          context,
          'Attachment not saved: Editor.UI/editor.attachment — ${describeRequestFailure(error)}.',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _pickingAttachment = false);
    }
  }

  Widget _menu(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final uuid = _note['uuid']?.toString() ?? '';
    return PopupMenuButton<String>(
      tooltip: l10n.noteMoreActions,
      enabled: !_pickingAttachment,
      onSelected: (value) {
        switch (value) {
          case 'meta':
          case 'versions':
            _openDetails(history: value == 'versions');
          case 'link':
            _copyNoteLink(context, uuid);
          case 'attachments':
            _commitEditingLiveParagraph();
            _openAttachmentsList();
          default:
            _setEditorMode(value);
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(value: 'meta', child: Text(l10n.noteEditMeta)),
        if ((_note['id'] as int) > 0)
          PopupMenuItem(
            value: 'versions',
            child: Text(l10n.noteMetaVersionHistory),
          ),
        if (uuid.isNotEmpty)
          PopupMenuItem(value: 'link', child: Text(l10n.noteCopyLink)),
        PopupMenuItem(
          value: 'attachments',
          child: Text(l10n.noteViewAttachments),
        ),
        const PopupMenuDivider(),
        CheckedPopupMenuItem(
          value: 'P',
          checked: _editorMode == 'P',
          child: Text(l10n.noteSwitchPlainText),
        ),
        CheckedPopupMenuItem(
          value: 'G',
          checked: _editorMode == 'G',
          child: Text(l10n.noteSwitchLiveMarkdown),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final live = _editorMode == 'G';
    final warnings = _validateMarkdownSpec(_currentBody);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final bottom = Row(
      children: [
        IconButton(
          onPressed: _pickingAttachment ? null : _pickAndUploadAttachment,
          tooltip: l10n.noteAttachFile,
          icon: _pickingAttachment
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.attach_file),
        ),
        if (live)
          IconButton(
            tooltip: l10n.editorAddParagraph,
            icon: const Icon(Icons.add),
            onPressed: () => _beginEditingLiveParagraph(
              (_liveEditingParagraphIndex ?? _liveParagraphs().length - 1) + 1,
              insert: true,
            ),
          ),
        if (warnings.isNotEmpty)
          IconButton(
            tooltip: warnings.join('\n'),
            onPressed: () => showCopyableSnackBar(
              context,
              warnings.join('\n'),
              isError: true,
            ),
            icon: const Icon(Icons.warning_amber_rounded),
          ),
        Expanded(
          child: _SaveStatus(
            lastSavedAt: _lastSavedAt,
            local: KnowledgeLibrary.isDraft(_note),
            dirty: _dirty,
            saving: _pendingSave != null,
          ),
        ),
        IconButton.filledTonal(
          key: const Key('editor-save'),
          tooltip: _saveError != null ? l10n.commonRetry : l10n.commonSave,
          icon: Icon(_saveError == null ? Icons.save_outlined : Icons.refresh),
          onPressed: _dirty && _pendingSave == null ? () => _save() : null,
        ),
      ],
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_close());
      },
      child: Dialog.fullscreen(
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyS, control: true): () =>
                _save(),
            const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () =>
                _save(),
            const SingleActivator(LogicalKeyboardKey.escape): _close,
          },
          child: AbsorbPointer(
            absorbing: _closing,
            child: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      children: [
                        BackButton(
                          key: const Key('editor-close'),
                          onPressed: _close,
                        ),
                        Expanded(
                          child: TextField(
                            key: const Key('editor-title'),
                            controller: _titleController,
                            autofocus: widget.creating,
                            onChanged: (_) => _handleChanged(),
                            textInputAction: TextInputAction.next,
                            style: Theme.of(context)
                                .textTheme
                                .titleLarge
                                ?.copyWith(fontWeight: FontWeight.w700),
                            decoration: InputDecoration(
                              border: InputBorder.none,
                              hintText: l10n.noteTitleHint,
                              isDense: true,
                            ),
                          ),
                        ),
                        KnowledgeBookmarkButton(
                          library: widget.library,
                          note: _note,
                        ),
                        _menu(context),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  if (_saveError != null)
                    Flexible(
                      flex: 1,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: FeedbackText(
                          feedback: ActionFeedback(
                            message: _saveError!,
                            isError: true,
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    flex: 3,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 860),
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: keyboard ? 0 : 12,
                          ),
                          child: live
                              ? _buildInlineLiveMarkdownBody()
                              : TextField(
                                  key: const Key('editor-body'),
                                  controller: _bodyController,
                                  onChanged: (_) => _handleChanged(),
                                  maxLines: null,
                                  expands: true,
                                  textAlignVertical: TextAlignVertical.top,
                                  style: Theme.of(
                                    context,
                                  ).textTheme.bodyLarge?.copyWith(height: 1.55),
                                  decoration: InputDecoration(
                                    hintText: l10n.noteWriteHint,
                                    border: InputBorder.none,
                                    alignLabelWithHint: true,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    child: bottom,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
