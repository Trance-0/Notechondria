part of notechondria_frontend;

/// Dialog for editing note metadata and restoring saved versions.
class _NoteMetadataDialog extends StatefulWidget {
  const _NoteMetadataDialog({
    required this.note,
    required this.courses,
    required this.metadata,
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

  final Future<List<Map<String, dynamic>>> Function(int noteId) onGetHistory;
  final Future<Map<String, dynamic>> Function(int noteId, int versionId)
      onRestoreVersion;
  final Future<Map<String, dynamic>> Function(XFile file)? onUploadCover;
  final Future<Map<String, dynamic>> Function()? onDeleteCover;

  @override
  State<_NoteMetadataDialog> createState() => _NoteMetadataDialogState();
}

class _NoteMetadataDialogState extends State<_NoteMetadataDialog> {
  late final TextEditingController _descriptionController;
  late final TextEditingController _sectionController;
  int? _courseId;
  bool _isPublic = false;
  late Future<List<Map<String, dynamic>>> _historyFuture;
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
    _historyFuture = widget.onGetHistory(widget.note['id'] as int);
    _customMetaController = CustomMetaController(
      initialJson:
          (widget.metadata['custom_meta'] ?? widget.note['custom_meta'] ?? '')
              .toString(),
    );
  }

  @override
  void dispose() {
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
      setState(() {
        _coverError = error.toString().replaceFirst('Exception: ', '');
      });
      return;
    }
    if (!mounted || picked == null) return;
    setState(() {
      _coverBusy = true;
      _coverError = null;
    });
    try {
      final updated = await upload(picked);
      if (!mounted) return;
      setState(() {
        _coverUrl = updated['cover_image_url']?.toString() ?? _coverUrl;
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

  Widget _buildCoverSection(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final hasCover = _coverUrl != null && _coverUrl!.isNotEmpty;
    final canUpload = widget.onUploadCover != null;
    final canDelete = widget.onDeleteCover != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.noteMetaCoverImage,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 6),
        Text(
          hasCover
              ? l10n.noteMetaCoverHasHelp
              : canUpload
                  ? context.words(
                      'A cover appears above the article.',
                      '封面将显示在文章上方。',
                    )
                  : l10n.noteMetaCoverSyncFirst,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 10),
        NoteCoverImage(
          folder: _PlannerFolder.current,
          seed: _coverSeed,
          imageUrl: _coverUrl,
          caption: widget.note['title']?.toString(),
          showCaption: !hasCover,
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed:
                  (canUpload && !_coverBusy) ? _pickAndUploadCover : null,
              icon: const Icon(Icons.image_outlined, size: 18),
              label: Text(
                hasCover ? l10n.noteMetaReplace : l10n.noteMetaUpload,
              ),
            ),
            const SizedBox(width: 8),
            if (hasCover)
              TextButton.icon(
                onPressed: (canDelete && !_coverBusy) ? _clearCover : null,
                icon: const Icon(Icons.delete_outline, size: 18),
                label: Text(l10n.commonRemove),
              ),
            if (_coverBusy) ...[
              const SizedBox(width: 12),
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ],
          ],
        ),
        if (_coverError != null && _coverError!.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            _coverError!,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: scheme.error),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      title: Text(l10n.noteMetaDetails),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<int?>(
                initialValue: _courseId,
                isExpanded: true,
                items: [
                  DropdownMenuItem<int?>(
                    value: null,
                    child: Text(l10n.noteMetaNoCourse),
                  ),
                  if (_courseId != null &&
                      !widget.courses.any((c) => c['id'] == _courseId))
                    DropdownMenuItem<int?>(
                      value: _courseId,
                      child: Text('${l10n.navCourse} #$_courseId'),
                    ),
                  ...widget.courses.map(
                    (course) => DropdownMenuItem<int?>(
                      value: course['id'] as int,
                      child: Text(
                        course['title']?.toString() ?? l10n.navCourse,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: (value) => setState(() => _courseId = value),
                decoration: InputDecoration(
                  labelText: l10n.navCourse,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _sectionController,
                decoration: InputDecoration(
                  labelText: l10n.noteMetaSection,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _descriptionController,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: l10n.noteMetaDescription,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              if (widget.allowPublicToggle)
                SwitchListTile(
                  value: _isPublic,
                  onChanged: (value) => setState(() => _isPublic = value),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.noteMetaPublicNote),
                  subtitle: Text(l10n.noteMetaPublicHelp),
                ),
              if (widget.onUploadCover != null ||
                  widget.onDeleteCover != null ||
                  (_coverUrl != null && _coverUrl!.isNotEmpty)) ...[
                const SizedBox(height: 16),
                _buildCoverSection(context),
              ],
              const SizedBox(height: 16),
              CustomMetaListEditor(controller: _customMetaController),
              const SizedBox(height: 16),
              if ((widget.note['id'] as int) > 0)
                FutureBuilder<List<Map<String, dynamic>>>(
                  future: _historyFuture,
                  builder: (ctx, snapshot) {
                    if (snapshot.hasError)
                      return FeedbackText(
                        feedback: ActionFeedback(
                          message: describeRequestFailure(snapshot.error!),
                          isError: true,
                        ),
                      );
                    if (!snapshot.hasData)
                      return const LinearProgressIndicator();
                    final rows = snapshot.data!;
                    if (rows.isEmpty) return Text(l10n.noteMetaNoVersions);
                    return ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(l10n.noteMetaVersionHistory),
                      children: [
                        for (final version in rows)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              version['label']?.toString() ??
                                  '#${version['id']}',
                            ),
                            subtitle: Text(
                              formatCompactTimestamp(
                                version['date_created']?.toString() ?? '',
                              ),
                            ),
                            trailing: IconButton(
                              icon: const Icon(Icons.restore_outlined),
                              tooltip: l10n.commonRestore,
                              onPressed: () async {
                                final accept = await showDialog<bool>(
                                  context: ctx,
                                  builder: (dialog) => AlertDialog(
                                    title: Text(
                                      dialog.words(
                                        'Restore this version?',
                                        '恢复该版本？',
                                      ),
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () => Navigator.pop(dialog),
                                        child: Text(l10n.commonCancel),
                                      ),
                                      FilledButton(
                                        onPressed: () =>
                                            Navigator.pop(dialog, true),
                                        child: Text(l10n.commonRestore),
                                      ),
                                    ],
                                  ),
                                );
                                if (accept != true || !ctx.mounted) return;
                                try {
                                  final note = await widget.onRestoreVersion(
                                    widget.note['id'] as int,
                                    version['id'] as int,
                                  );
                                  if (ctx.mounted)
                                    Navigator.pop(ctx, {'restored_note': note});
                                } catch (error) {
                                  if (ctx.mounted)
                                    showCopyableSnackBar(
                                      ctx,
                                      describeRequestFailure(error),
                                      isError: true,
                                    );
                                }
                              },
                            ),
                          ),
                      ],
                    );
                  },
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop({
            'description': _descriptionController.text,
            'section': _sectionController.text,
            'course_id': _courseId,
            'is_public': _isPublic,
            'custom_meta': _customMetaController.serialize(),
          }),
          child: Text(l10n.commonSave),
        ),
      ],
    );
  }
}
