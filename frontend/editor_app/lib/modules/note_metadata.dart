part of notechondria_frontend;

/// Dialog for editing note metadata and restoring saved versions.
class _NoteMetadataDialog extends StatefulWidget {
  const _NoteMetadataDialog({
    required this.note,
    required this.courses,
    required this.metadata,
    required this.showHistory,
    required this.allowPublicToggle,
    required this.onGetHistory,
    required this.onRestoreVersion,
    this.onUploadCover,
    this.onDeleteCover,
  });

  final Map<String, dynamic> note;
  final List<Map<String, dynamic>> courses;
  final Map<String, dynamic> metadata;
  final bool allowPublicToggle;
  final bool showHistory;
  final Future<List<Map<String, dynamic>>> Function(int noteId) onGetHistory;
  final Future<Map<String, dynamic>> Function(int noteId, int versionId)
      onRestoreVersion;

  /// Multipart upload, returns updated note summary including the
  /// new `cover_image_url`. Null when offline / signed-out / local
  /// draft (id <= 0).
  final Future<Map<String, dynamic>> Function(XFile file)? onUploadCover;

  /// Clear the cover; returns updated note summary.
  final Future<Map<String, dynamic>> Function()? onDeleteCover;

  @override
  State<_NoteMetadataDialog> createState() => _NoteMetadataDialogState();
}

class _NoteMetadataDialogState extends State<_NoteMetadataDialog>
    with SingleTickerProviderStateMixin {
  late final TextEditingController _descriptionController;
  late final TextEditingController _sectionController;
  int? _courseId;
  bool _isPublic = false;
  late final TabController _tabs;
  Future<List<Map<String, dynamic>>>? _history;
  bool _restoring = false;
  String? _restoreError;

  bool get _busy => _coverBusy || _restoring;
  int get _noteId => widget.note['id'] as int;
  String? _coverUrl;
  bool _coverBusy = false;
  String? _coverError;

  /// Backing store for the shared `CustomMetaListEditor`. Round-tripped
  /// to `note.custom_meta` (JSON object string) on save.
  late final CustomMetaController _customMetaController;

  @override
  void initState() {
    super.initState();
    _descriptionController = TextEditingController(
      text: widget.metadata['description']?.toString() ??
          widget.note['description']?.toString() ??
          '',
    );
    _sectionController = TextEditingController(
      text: widget.metadata['section']?.toString() ?? '',
    );
    _courseId = (widget.metadata['course_id'] as num?)?.toInt() ??
        (widget.note['course']?['id'] as num?)?.toInt();
    _isPublic = widget.metadata['is_public'] == true ||
        widget.note['is_public'] == true;
    _coverUrl = widget.note['cover_image_url']?.toString();
    _tabs = TabController(
      length: _noteId > 0 ? 2 : 1,
      initialIndex: widget.showHistory && _noteId > 0 ? 1 : 0,
      vsync: this,
    )..addListener(_selectTab);
    if (_tabs.index == 1) _history = widget.onGetHistory(_noteId);
    _customMetaController = CustomMetaController(
      initialJson: widget.metadata['custom_meta']?.toString() ?? '',
    );
  }

  @override
  void dispose() {
    _tabs.dispose();
    _descriptionController.dispose();
    _sectionController.dispose();
    _customMetaController.dispose();
    super.dispose();
  }

  String get _coverSeed {
    final uuid = widget.note['uuid']?.toString() ?? '';
    final title = widget.note['title']?.toString() ?? '';
    return uuid.isNotEmpty ? uuid : 'note-$title';
  }

  Future<void> _pickAndUploadCover() async {
    final upload = widget.onUploadCover;
    if (upload == null) return;
    final XFile? picked;
    try {
      picked = await openFile(
        acceptedTypeGroups: imageFileTypes(
          label: AppLocalizations.of(context).noteMetaCoverImage,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _coverError = error.toString().replaceFirst('Exception: ', '');
      });
      return;
    }
    if (picked == null || !mounted) return;
    setState(() {
      _coverBusy = true;
      _coverError = null;
    });
    try {
      final updated = await upload(picked);
      if (!mounted) return;
      setState(() {
        _coverUrl = updated['cover_image_url']?.toString() ?? _coverUrl;
        widget.note['cover_image_url'] = _coverUrl;
        _coverBusy = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _coverBusy = false;
        _coverError = error.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _clearCover() async {
    final clear = widget.onDeleteCover;
    if (clear == null) return;
    setState(() {
      _coverBusy = true;
      _coverError = null;
    });
    try {
      final updated = await clear();
      if (!mounted) return;
      setState(() {
        _coverUrl = updated['cover_image_url']?.toString() ?? '';
        widget.note['cover_image_url'] = _coverUrl;
        _coverBusy = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _coverBusy = false;
        _coverError = error.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _selectTab() {
    if (_tabs.index == 1) _history ??= widget.onGetHistory(_noteId);
    setState(() {});
  }

  Widget _details(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final hasCover = _coverUrl?.isNotEmpty == true;
    final courses = <int, String>{
      for (final course in widget.courses)
        if (course['id'] is int && (_noteId < 0 || (course['id'] as int) > 0))
          course['id'] as int:
              course['title']?.toString() ?? l10n.commonUnknown,
    };
    final courseId = _courseId;
    if (courseId != null) {
      courses.putIfAbsent(
        courseId,
        () => widget.note['course']?['title']?.toString() ?? l10n.commonUnknown,
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        DropdownButtonFormField<int?>(
          value: courseId,
          isExpanded: true,
          items: [
            DropdownMenuItem(value: null, child: Text(l10n.noteMetaNoCourse)),
            for (final entry in courses.entries)
              DropdownMenuItem(
                value: entry.key,
                child: Text(
                  entry.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (value) => setState(() => _courseId = value),
          decoration: InputDecoration(
            labelText: l10n.noteMetaAssignedCourse,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _sectionController,
          decoration: InputDecoration(
            labelText: l10n.noteMetaSection,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _descriptionController,
          maxLines: 3,
          decoration: InputDecoration(
            labelText: l10n.noteMetaDescription,
            border: const OutlineInputBorder(),
          ),
        ),
        if (widget.allowPublicToggle)
          SwitchListTile(
            value: _isPublic,
            onChanged: (value) => setState(() => _isPublic = value),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.noteMetaPublicNote),
            subtitle: Text(l10n.noteMetaPublicHelp),
          ),
        if (widget.onUploadCover != null || hasCover) ...[
          const SizedBox(height: 12),
          Text(
            l10n.noteMetaCoverImage,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          if (hasCover)
            NoteCoverImage(
              folder: _EditorFolder.current,
              seed: _coverSeed,
              imageUrl: _coverUrl,
              showCaption: false,
            ),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (widget.onUploadCover != null)
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : _pickAndUploadCover,
                  icon: const Icon(Icons.image_outlined),
                  label: Text(
                    hasCover ? l10n.noteMetaReplace : l10n.noteMetaUpload,
                  ),
                ),
              if (hasCover && widget.onDeleteCover != null)
                TextButton.icon(
                  onPressed: _busy ? null : _clearCover,
                  icon: const Icon(Icons.delete_outline),
                  label: Text(l10n.commonRemove),
                ),
              if (_coverBusy) Text(l10n.commonUploading),
            ],
          ),
          if (_coverError != null)
            FeedbackText(
              feedback: ActionFeedback(message: _coverError!, isError: true),
            ),
        ],
        const SizedBox(height: 16),
        CustomMetaListEditor(controller: _customMetaController),
      ],
    );
  }

  Future<void> _previewVersion(Map<String, dynamic> version) async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.all(12),
        title: Text(l10n.noteMetaVersionHistory),
        content: SizedBox(
          width: 780,
          child: NoteConflictDiffView(
            localContent: widget.note['content']?.toString() ?? '',
            remoteContent: version['content']?.toString() ?? '',
            localLabel: widget.note['title']?.toString() ?? l10n.noteUntitled,
            remoteLabel:
                version['label']?.toString() ?? l10n.noteMetaVersionHistory,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.commonRestore),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    setState(() {
      _restoring = true;
      _restoreError = null;
    });
    try {
      final restored = await widget.onRestoreVersion(
        _noteId,
        version['id'] as int,
      );
      if (mounted) Navigator.pop(context, {'restored_note': restored});
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _restoring = false;
        _restoreError =
            'Version not restored: Editor.Sync.Notes/restore — ${describeRequestFailure(error)}.';
      });
    }
  }

  Widget _versions(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (_history == null) return const SizedBox.shrink();
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _history,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              FeedbackText(
                feedback: ActionFeedback(
                  message:
                      'Versions unavailable: Editor.Sync.Notes/history — ${describeRequestFailure(snapshot.error!)}.',
                  isError: true,
                ),
              ),
              TextButton(
                onPressed: () => setState(() {
                  _history = widget.onGetHistory(_noteId);
                }),
                child: Text(l10n.commonRetry),
              ),
            ],
          );
        }
        final rows = snapshot.data ?? const [];
        if (rows.isEmpty) return Center(child: Text(l10n.noteMetaNoVersions));
        return ListView(
          children: [
            if (_restoring) const LinearProgressIndicator(),
            if (_restoreError != null)
              FeedbackText(
                feedback: ActionFeedback(
                  message: _restoreError!,
                  isError: true,
                ),
              ),
            for (final version in rows)
              ListTile(
                key: ValueKey("editor-version-${version['id']}"),
                title: Text(
                  version['label']?.toString() ?? l10n.noteMetaVersionHistory,
                ),
                subtitle: Text(
                  formatCompactTimestamp(
                    version['date_created']?.toString() ?? '',
                  ),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _busy ? null : () => _previewVersion(version),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final content = PopScope(
      canPop: !_busy,
      child: SafeArea(
        child: Column(
          children: [
            if (_tabs.length > 1)
              TabBar(
                controller: _tabs,
                tabs: [
                  Tab(
                    child: Text(
                      l10n.noteMetaDetails,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Tab(
                    child: Text(
                      l10n.noteMetaVersionHistory,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _details(context),
                  if (_tabs.length > 1) _versions(context),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(8),
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    child: Text(l10n.commonCancel),
                  ),
                  if (_tabs.index == 0)
                    FilledButton(
                      onPressed: _busy
                          ? null
                          : () => Navigator.pop(context, {
                                'description': _descriptionController.text,
                                'section': _sectionController.text,
                                'course_id': _courseId,
                                'is_public': _isPublic,
                                'custom_meta':
                                    _customMetaController.serialize(),
                              }),
                      child: Text(l10n.commonSave),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (MediaQuery.sizeOf(context).width < 600)
      return Dialog.fullscreen(child: content);
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 680),
        child: content,
      ),
    );
  }
}

class _SaveStatus extends StatelessWidget {
  const _SaveStatus({
    required this.lastSavedAt,
    required this.local,
    required this.dirty,
    required this.saving,
  });

  final DateTime? lastSavedAt;
  final bool local;
  final bool dirty;
  final bool saving;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final message = saving
        ? l10n.commonSaving
        : dirty
            ? l10n.editorNotSaved
            : lastSavedAt == null
                ? ''
                : l10n.editorSavedAt(
                    MaterialLocalizations.of(
                      context,
                    ).formatTimeOfDay(TimeOfDay.fromDateTime(lastSavedAt!)),
                  );
    return Text(
      local && !saving && !dirty
          ? [l10n.feedLocalDraftBadge, if (message.isNotEmpty) message]
              .join(' · ')
          : message,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodySmall,
    );
  }
}
