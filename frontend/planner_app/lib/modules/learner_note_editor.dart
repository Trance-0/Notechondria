part of notechondria_frontend;

/// Mutable block row state used by the fallback block editor.
class _BlockDraft {
  _BlockDraft({required this.blockType, String text = '', String args = ''})
      : textController = TextEditingController(text: text),
        argsController = TextEditingController(text: args);

  String blockType;
  final TextEditingController textController;
  final TextEditingController argsController;

  void dispose() {
    textController.dispose();
    argsController.dispose();
  }
}

/// Full-screen note editor supporting markdown preview and block fallback editing.
class _NoteEditorDialog extends StatefulWidget {
  const _NoteEditorDialog({
    required this.note,
    required this.library,
    required this.inFolderMode,
    required this.courses,
    required this.editorMode,
    required this.onSave,
    required this.onSnapshot,
    required this.onGetHistory,
    required this.onRestoreVersion,
    required this.onLogEvent,
    this.onUploadCover,
    this.onDeleteCover,
  });

  final KnowledgeLibrary library;
  final bool inFolderMode;
  final Map<String, dynamic> note;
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
  final ValueChanged<String> onLogEvent;
  final Future<Map<String, dynamic>> Function(XFile file)? onUploadCover;
  final Future<Map<String, dynamic>> Function()? onDeleteCover;

  @override
  State<_NoteEditorDialog> createState() => _NoteEditorDialogState();
}

class _NoteEditorDialogState extends State<_NoteEditorDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _bodyController;
  final ScrollController _previewScrollController = ScrollController();
  Timer? _autosaveTimer;
  DateTime? _lastSavedAt;
  DateTime? _lastVersionSnapshotAt;
  String? _saveError;
  bool _dirty = false;
  Future<void>? _pending;
  int _revision = 0;
  bool _closing = false;
  bool _preview = false;
  int? _activeBlockIndex;
  late Map<String, dynamic> _note;
  late Map<String, dynamic> _metadata;
  late List<_BlockDraft> _blockDrafts;
  late String _editorMode;

  @override
  void initState() {
    super.initState();
    _note = Map<String, dynamic>.from(widget.note);
    _metadata = _metadataFor(_note);
    _titleController = TextEditingController(
      text: _note['title']?.toString() ?? 'Untitled note',
    );
    _bodyController = TextEditingController(
      text: _bodyWithoutTitle(
        _note['content']?.toString() ?? _noteToMarkdown(_note),
      ),
    );
    _blockDrafts = _buildInitialBlockDrafts(_note);
    final noteEditorMode = _note['editor_mode']?.toString() ?? '';
    _editorMode = _normalizeEditorMode(
      noteEditorMode.isNotEmpty ? noteEditorMode : widget.editorMode,
    );
  }

  Map<String, dynamic> _metadataFor(Map<String, dynamic> note) {
    final course = note['course'];
    return {
      ..._decodeNoteMetadata(note['metadata_json']?.toString() ?? ''),
      for (final field in [
        'description',
        'custom_meta',
        'is_public',
        'course_id',
      ])
        if (note.containsKey(field)) field: note[field],
      if (course is Map) 'course_id': course['id'],
    };
  }

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    _titleController.dispose();
    _bodyController.dispose();
    _previewScrollController.dispose();
    for (final block in _blockDrafts) {
      block.dispose();
    }
    super.dispose();
  }

  void _handleChanged() {
    _revision++;
    _dirty = true;
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(const Duration(seconds: 2), () {
      _save(reason: 'autosave');
    });
    setState(() {});
  }

  Future<void> _save({required String reason}) async {
    // Wait for an autosave already in flight. If text changed meanwhile,
    // flush the newer revision before allowing Back to leave this page.
    if (_pending != null) await _pending;
    if (!_dirty || !mounted || _pending != null) return;
    _autosaveTimer?.cancel();
    final pending = _write(reason, _revision);
    setState(() {
      _pending = pending;
    });
    await pending;
    if (mounted) setState(() => _pending = null);
  }

  Future<void> _write(String reason, int revision) async {
    _saveError = null;
    try {
      final updated = await widget.onSave(_note['id'] as int, {
        'title': _titleController.text.trim().isEmpty
            ? 'Untitled note'
            : _titleController.text.trim(),
        'description': _metadata['description'] ?? '',
        'course_id': _metadata['course_id'],
        'is_public': _metadata['is_public'] == true,
        'content': _editorMode == 'B'
            ? _composeBlockMarkdown()
            : _composeMarkdown(_titleController.text, _bodyController.text),
        if (_editorMode == 'B') 'blocks': _serializeBlocks(),
        'metadata_json': jsonEncode(
          // `custom_meta` lives on its own column on the backend.
          // Stripping it from the system metadata blob avoids
          // double-storing the same key/value pairs.
          Map<String, dynamic>.from(_metadata)..remove('custom_meta'),
        ),
        'custom_meta': _metadata['custom_meta']?.toString() ?? '',
        'editor_mode': _editorMode,
      });
      if (KnowledgeLibrary.keyOf(_note) == KnowledgeLibrary.keyOf(updated)) {
        unawaited(widget.library.replaceNote(_note, updated));
      }
      _note = updated;
      _dirty = revision != _revision;
      _lastSavedAt = DateTime.now();
      widget.onLogEvent(
        "Note saved from editor: Planner.UI/editor.save \u2014 "
        "'${_note['title']?.toString() ?? 'Untitled note'}' persisted via $reason.",
      );
      final snapshot = reason == 'close' ? 'quit' : _autosaveSnapshotReason();
      if (snapshot != null && (_note['id'] as int) > 0) {
        try {
          await widget.onSnapshot(_note['id'] as int, reason: snapshot);
          _lastVersionSnapshotAt = DateTime.now();
        } catch (error) {
          widget.onLogEvent(
            'Version snapshot failed: Planner.UI/editor.snapshot — ${describeRequestFailure(error)}.',
          );
        }
      }
    } catch (error) {
      _saveError = describeRequestFailure(error);
      _dirty = true;
    }
  }

  Future<void> _close() async {
    if (_closing) return;
    setState(() => _closing = true);
    FocusScope.of(context).unfocus();
    await _save(reason: 'close');
    if (!mounted) return;
    if (_dirty || _pending != null) {
      setState(() => _closing = false);
      return;
    }
    Navigator.pop(context);
  }

  Future<void> _openDetails() async {
    await _save(reason: 'details');
    if (!mounted || _dirty) return;
    widget.onLogEvent(
      'Note metadata dialog opened: Planner.UI/editor.metadata \u2014 '
      'user requested metadata edit from the editor toolbar.',
    );
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => _NoteMetadataDialog(
        note: _note,
        courses: widget.courses,
        metadata: _metadata,
        allowPublicToggle:
            !widget.inFolderMode && (_note['id'] as int? ?? -1) > 0,
        onGetHistory: widget.onGetHistory,
        onRestoreVersion: widget.onRestoreVersion,
        onUploadCover: widget.onUploadCover,
        onDeleteCover: widget.onDeleteCover,
      ),
    );
    if (!mounted || result == null) {
      return;
    }
    final restoredRaw = result['restored_note'];
    if (restoredRaw is Map) {
      final restored = Map<String, dynamic>.from(restoredRaw);
      final restoredMetadata = _metadataFor(restored);
      _autosaveTimer?.cancel();
      setState(() {
        _note = restored;
        _metadata = restoredMetadata;
        _editorMode = restored['editor_mode']?.toString() ?? _editorMode;
        _titleController.text =
            restored['title']?.toString() ?? 'Untitled note';
        _bodyController.text = _bodyWithoutTitle(
          restored['content']?.toString() ?? '',
        );
        _replaceBlockDrafts(restored);
        _dirty = false;
        _saveError = null;
        _lastSavedAt = DateTime.now();
      });
      return;
    }
    final metadata = Map<String, dynamic>.from(
      result['metadata'] as Map? ?? result,
    );
    setState(() {
      _metadata = {..._metadata, ...metadata};
      _dirty = true;
      _revision++;
    });
    await _save(reason: 'metadata');
  }

  List<_BlockDraft> _buildInitialBlockDrafts(Map<String, dynamic> note) {
    final blocks = (note['blocks'] as List<dynamic>? ?? const [])
        .map((item) => Map<String, dynamic>.from(item as Map))
        .where((block) => block['block_type']?.toString() != 'T')
        .toList();
    if (blocks.isEmpty) {
      return [
        _BlockDraft(
          blockType: 'N',
          text: _bodyWithoutTitle(note['content']?.toString() ?? ''),
        ),
      ];
    }
    return blocks
        .map(
          (block) => _BlockDraft(
            blockType: block['block_type']?.toString() ?? 'N',
            text: block['text']?.toString() ?? '',
            args: block['args']?.toString() ?? '',
          ),
        )
        .toList();
  }

  void _replaceBlockDrafts(Map<String, dynamic> note) {
    for (final block in _blockDrafts) {
      block.dispose();
    }
    _blockDrafts = _buildInitialBlockDrafts(note);
    _activeBlockIndex = null;
  }

  String? _autosaveSnapshotReason() {
    final now = DateTime.now();
    final last = _lastVersionSnapshotAt;
    if (last == null || now.difference(last) >= const Duration(hours: 1)) {
      return 'autosave_1h';
    }
    if (now.difference(last) >= const Duration(minutes: 10)) {
      return 'autosave_10m';
    }
    if (now.difference(last) >= const Duration(minutes: 1)) {
      return 'autosave_1m';
    }
    return null;
  }

  List<Map<String, dynamic>> _serializeBlocks() {
    final rows = <Map<String, dynamic>>[
      {
        'block_type': 'T',
        'text': _titleController.text.trim().isEmpty
            ? 'Untitled note'
            : _titleController.text.trim(),
      },
    ];
    for (final block in _blockDrafts) {
      rows.add({
        'block_type': block.blockType,
        'text': block.textController.text,
        'args': block.argsController.text,
      });
    }
    return rows;
  }

  String _composeBlockMarkdown() {
    final rows = _serializeBlocks();
    return _markdownFromBlockDraftRows(rows);
  }

  String _previewMarkdown() {
    if (_editorMode == 'B') {
      return _composeBlockMarkdown();
    }
    return _composeMarkdown(_titleController.text, _bodyController.text);
  }

  void _setEditorMode(String mode) {
    if (_editorMode == mode) {
      return;
    }
    if (_editorMode == 'B' && mode != 'B') {
      _bodyController.text = _bodyWithoutTitle(_composeBlockMarkdown());
    } else if (_editorMode != 'B' && mode == 'B') {
      _replaceBlockDrafts({
        'content': _composeMarkdown(
          _titleController.text,
          _bodyController.text,
        ),
        'blocks': const [],
      });
    }
    setState(() {
      _editorMode = mode;
    });
    widget.onLogEvent(
      'Editor mode switched: Planner.UI/editor.mode \u2014 '
      'active mode set to $mode.',
    );
    _handleChanged();
  }

  void _addBlock({String type = 'N'}) {
    final draft = _BlockDraft(blockType: type);
    setState(() {
      _blockDrafts.add(draft);
      _activeBlockIndex = _blockDrafts.length - 1;
    });
    _handleChanged();
  }

  void _removeBlock(int index) {
    final draft = _blockDrafts.removeAt(index);
    draft.dispose();
    setState(() {
      if (_activeBlockIndex == index) {
        _activeBlockIndex = null;
      }
    });
    _handleChanged();
  }

  Future<void> _showBlockMenu(int index, TapDownDetails? details) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromPoints(
          details?.globalPosition ?? const Offset(0, 0),
          details?.globalPosition ?? const Offset(0, 0),
        ),
        Offset.zero & overlay.size,
      ),
      items: [
        for (final type in ['N', 'S', 'L', 'C', 'Q', 'U', 'I', 'delete'])
          PopupMenuItem(value: type, child: Text(_blockTypeLabel(type))),
      ],
    );
    if (!mounted || selected == null) {
      return;
    }
    if (selected == 'delete') {
      _removeBlock(index);
      return;
    }
    setState(() {
      _blockDrafts[index].blockType = selected;
      _activeBlockIndex = index;
    });
    _handleChanged();
  }

  void _wrapActiveSelection(String prefix, String suffix) {
    final index = _activeBlockIndex;
    if (index == null || index < 0 || index >= _blockDrafts.length) {
      return;
    }
    final controller = _blockDrafts[index].textController;
    final selection = controller.selection;
    final text = controller.text;
    final start = selection.start >= 0 ? selection.start : text.length;
    final end = selection.end >= 0 ? selection.end : text.length;
    final selectedText = text.substring(start, end);
    final replacement = '$prefix$selectedText$suffix';
    controller.value = controller.value.copyWith(
      text: text.replaceRange(start, end, replacement),
      selection: TextSelection.collapsed(offset: start + replacement.length),
    );
    _handleChanged();
  }

  String _blockTypeLabel(String type) {
    final l10n = AppLocalizations.of(context);
    return switch (type) {
      'S' => l10n.editorBlockHeading,
      'L' => l10n.editorBlockList,
      'C' => l10n.editorBlockCode,
      'Q' => l10n.editorBlockQuote,
      'U' => l10n.editorBlockLink,
      'I' => l10n.editorBlockImage,
      'delete' => l10n.editorBlockDelete,
      _ => l10n.editorBlockParagraph,
    };
  }

  Widget _buildBlockEditor() {
    final l10n = AppLocalizations.of(context);
    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              OutlinedButton(
                onPressed: () => _wrapActiveSelection('**', '**'),
                child: Text(l10n.editorBold),
              ),
              OutlinedButton(
                onPressed: () => _wrapActiveSelection('_', '_'),
                child: Text(l10n.editorItalic),
              ),
              OutlinedButton(
                onPressed: () => _wrapActiveSelection('~~', '~~'),
                child: Text(l10n.editorStrike),
              ),
              OutlinedButton(
                onPressed: () => _addBlock(),
                child: Text(l10n.editorAddParagraph),
              ),
              OutlinedButton(
                onPressed: () => _addBlock(type: 'L'),
                child: Text(l10n.editorAddList),
              ),
              OutlinedButton(
                onPressed: () => _addBlock(type: 'C'),
                child: Text(l10n.editorAddCode),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: ListView.builder(
            itemCount: _blockDrafts.length,
            itemBuilder: (context, index) {
              final block = _blockDrafts[index];
              final needsArgs = block.blockType == 'S' ||
                  block.blockType == 'C' ||
                  block.blockType == 'U' ||
                  block.blockType == 'I';
              return GestureDetector(
                onLongPressStart: (details) => _showBlockMenu(
                  index,
                  TapDownDetails(globalPosition: details.globalPosition),
                ),
                onSecondaryTapDown: (details) => _showBlockMenu(index, details),
                child: Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  color: _activeBlockIndex == index
                      ? Theme.of(
                          context,
                        ).colorScheme.primaryContainer.withOpacity(
                            Theme.of(context).brightness == Brightness.dark
                                ? 0.44
                                : 0.72,
                          )
                      : null,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              _blockTypeLabel(block.blockType),
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const Spacer(),
                            IconButton(
                              onPressed: () => _showBlockMenu(index, null),
                              icon: const Icon(Icons.more_horiz),
                            ),
                          ],
                        ),
                        if (needsArgs)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: TextField(
                              controller: block.argsController,
                              onChanged: (_) => _handleChanged(),
                              onTap: () =>
                                  setState(() => _activeBlockIndex = index),
                              decoration: InputDecoration(
                                labelText: block.blockType == 'S'
                                    ? l10n.editorHeadingTokenHint
                                    : block.blockType == 'C'
                                        ? context.words('Language', '语言')
                                        : 'URL',
                                border: const OutlineInputBorder(),
                              ),
                            ),
                          ),
                        TextField(
                          controller: block.textController,
                          onChanged: (_) => _handleChanged(),
                          onTap: () =>
                              setState(() => _activeBlockIndex = index),
                          maxLines: null,
                          decoration: InputDecoration(
                            border: const OutlineInputBorder(),
                            hintText: l10n.editorBlockContentHint,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildMarkdownPreview() {
    return SelectionArea(
      child: Scrollbar(
        controller: _previewScrollController,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _previewScrollController,
          padding: const EdgeInsets.all(16),
          child: LayoutBuilder(
            builder: (context, constraints) {
              return ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: constraints.maxWidth > 32
                      ? constraints.maxWidth - 32
                      : constraints.maxWidth,
                ),
                child: MarkdownBody(
                  data: _previewMarkdown(),
                  selectable: true,
                  builders: _markdownBuilders(),
                  sizedImageBuilder: _localAttachmentImageBuilder,
                  inlineSyntaxes: _markdownInlineSyntaxes(),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final narrow = MediaQuery.sizeOf(context).width < 760;
    final preview = _editorMode == 'G';
    final savedAt = _lastSavedAt;
    final status = _pending != null
        ? l10n.commonSaving
        : _dirty
            ? l10n.editorNotSaved
            : savedAt == null
                ? ''
                : l10n.editorSavedAt(
                    TimeOfDay.fromDateTime(savedAt).format(context));
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_close());
      },
      child: Dialog.fullscreen(
        child: SafeArea(
          child: AbsorbPointer(
            absorbing: _closing,
            child: Column(
              children: [
                Row(
                  children: [
                    BackButton(onPressed: _close),
                    Expanded(
                      child: TextField(
                        key: const Key('note-editor-title'),
                        controller: _titleController,
                        onChanged: (_) => _handleChanged(),
                        textInputAction: TextInputAction.next,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          hintText: l10n.noteTitleHint,
                        ),
                      ),
                    ),
                    KnowledgeBookmarkButton(
                      library: widget.library,
                      note: _note,
                    ),
                    PopupMenuButton<String>(
                      tooltip: l10n.editorModeLabel,
                      icon: const Icon(Icons.tune),
                      initialValue: _editorMode,
                      onSelected: (mode) {
                        _preview = mode == 'G' && narrow;
                        _setEditorMode(mode);
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'P',
                          child: Text(l10n.editorModePlain),
                        ),
                        PopupMenuItem(
                          value: 'G',
                          child: Text(l10n.editorModePreview),
                        ),
                        PopupMenuItem(
                          value: 'B',
                          child: Text(l10n.editorModeBlocks),
                        ),
                      ],
                    ),
                    IconButton(
                      tooltip: l10n.noteEditMeta,
                      onPressed: _openDetails,
                      icon: const Icon(Icons.more_horiz),
                    ),
                  ],
                ),
                if (status.isNotEmpty ||
                    _saveError != null ||
                    preview && narrow)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: _saveError != null
                              ? FeedbackText(
                                  feedback: ActionFeedback(
                                    message: _saveError!,
                                    isError: true,
                                  ),
                                )
                              : Text(
                                  status,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                        ),
                        if (preview && narrow)
                          TextButton(
                            onPressed: () =>
                                setState(() => _preview = !_preview),
                            child: Text(
                              _preview
                                  ? l10n.commonEdit
                                  : l10n.editorModePreview,
                            ),
                          ),
                      ],
                    ),
                  ),
                const Divider(height: 1),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.all(narrow ? 12 : 20),
                    child: _editorMode == 'B'
                        ? _buildBlockEditor()
                        : Row(
                            children: [
                              if (!preview || !narrow || !_preview)
                                Expanded(
                                  child: TextField(
                                    key: const Key('note-editor-body'),
                                    controller: _bodyController,
                                    onChanged: (_) => _handleChanged(),
                                    maxLines: null,
                                    expands: true,
                                    textAlignVertical: TextAlignVertical.top,
                                    decoration: InputDecoration(
                                      hintText: l10n.noteWriteHint,
                                      border: InputBorder.none,
                                    ),
                                  ),
                                ),
                              if (preview && !narrow) const VerticalDivider(),
                              if (preview && (!narrow || _preview))
                                Expanded(child: _buildMarkdownPreview()),
                            ],
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Rebuilds markdown text/// Rebuilds markdown text from the block-editor rows for backend persistence.
String _markdownFromBlockDraftRows(List<Map<String, dynamic>> rows) {
  final buffer = StringBuffer();
  for (final row in rows) {
    final type = row['block_type']?.toString() ?? 'N';
    final text = row['text']?.toString() ?? '';
    final args = row['args']?.toString() ?? '';
    switch (type) {
      case 'T':
        buffer.writeln('# $text');
        break;
      case 'S':
        buffer.writeln('${args.isEmpty ? '##' : args} $text');
        break;
      case 'L':
        for (final line in text.split('\n')) {
          if (line.trim().isNotEmpty) {
            buffer.writeln('- ${line.trim()}');
          }
        }
        break;
      case 'C':
        buffer.writeln('```$args');
        buffer.writeln(text);
        buffer.writeln('```');
        break;
      case 'Q':
        for (final line in text.split('\n')) {
          if (line.trim().isNotEmpty) {
            buffer.writeln('> ${line.trim()}');
          }
        }
        break;
      case 'U':
        buffer.writeln(args.isEmpty ? text : '[$text]($args)');
        break;
      case 'I':
        buffer.writeln(args.isEmpty ? text : '![$text]($args)');
        break;
      default:
        buffer.writeln(text);
    }
    buffer.writeln();
  }
  return buffer.toString().trim();
}
