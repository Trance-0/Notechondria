part of notechondria_frontend;

Future<void> _copyNoteLink(BuildContext context, String uuid) async {
  final link = _editorLink('/notes/$uuid');
  final failure = await writeMessageToClipboard(link);
  if (!context.mounted) return;
  final l10n = AppLocalizations.of(context);
  showCopyableSnackBar(
    context,
    failure == null ? l10n.noteLinkCopied : l10n.feedbackCopyFailed(failure),
    isError: failure != null,
  );
}

class _NoteViewerDialog extends StatelessWidget {
  const _NoteViewerDialog({
    required this.note,
    required this.library,
    required this.canEdit,
    required this.onExport,
  });

  final Map<String, dynamic> note;
  final KnowledgeLibrary library;
  final bool canEdit;
  final Future<void> Function() onExport;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final uuid = note['uuid']?.toString() ?? '';
    return KnowledgeReader(
      library: library,
      note: note,
      folder: _EditorFolder.current,
      markdown: note['content']?.toString() ?? _noteToMarkdown(note),
      bodyBuilder: (context, content) => MarkdownBody(
        data: content,
        selectable: false,
        builders: _markdownBuilders(),
        sizedImageBuilder: _localAttachmentImageBuilder,
        inlineSyntaxes: _markdownInlineSyntaxes(),
        blockSyntaxes: _markdownBlockSyntaxes(),
        styleSheet: _markdownStyleSheet(context),
      ),
      actions: [
        if (canEdit)
          IconButton(
            tooltip: l10n.commonEdit,
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => Navigator.of(context).pop('edit'),
          ),
        PopupMenuButton<String>(
          tooltip: l10n.noteOptions,
          onSelected: (value) async {
            if (value == 'export') return onExport();
            if (value == 'link') return _copyNoteLink(context, uuid);
            if (value != 'delete' || !canEdit) return;
            final confirmed = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                scrollable: true,
                title: Text(l10n.commonDelete),
                content: Text(note['title']?.toString() ?? l10n.noteUntitled),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: Text(l10n.commonCancel),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(ctx).pop(true),
                    child: Text(l10n.commonDelete),
                  ),
                ],
              ),
            );
            if (confirmed == true && context.mounted) {
              Navigator.of(context).pop('delete');
            }
          },
          itemBuilder: (_) => [
            if (uuid.isNotEmpty)
              PopupMenuItem(value: 'link', child: Text(l10n.noteCopyLink)),
            PopupMenuItem(
              value: 'export',
              child: Text(l10n.noteExportMarkdown),
            ),
            if (canEdit)
              PopupMenuItem(value: 'delete', child: Text(l10n.commonDelete)),
          ],
        ),
      ],
    );
  }
}

/// User-chosen options returned from [_ExportOptionsDialog].
class _ExportOptions {
  const _ExportOptions({
    required this.includeMetadata,
    required this.recursive,
    required this.format,
  });

  final bool includeMetadata;
  final bool recursive;

  /// Either 'md' (single/combined markdown file) or 'zip' (archive of notes).
  final String format;
}

/// Dialog that collects export preferences before a note is written to disk.
/// Shown once per export action so users can pick metadata, recursive (whole
/// category), and the output format.
class _ExportOptionsDialog extends StatefulWidget {
  const _ExportOptionsDialog({
    required this.noteTitle,
    required this.categoryTitle,
    required this.siblingCount,
  });

  final String noteTitle;
  final String categoryTitle;
  final int siblingCount;

  @override
  State<_ExportOptionsDialog> createState() => _ExportOptionsDialogState();
}

class _ExportOptionsDialogState extends State<_ExportOptionsDialog> {
  bool _includeMetadata = true;
  bool _recursive = false;
  String _format = 'md';

  @override
  Widget build(BuildContext context) {
    final canRecurse = widget.siblingCount > 1;
    // Recursive + md combines into one file; zip stores notes as separate files.
    return AlertDialog(
      scrollable: true,
      title: Text(AppLocalizations.of(context).noteExportMarkdown),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Exporting "${widget.noteTitle}"',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _includeMetadata,
              onChanged: (value) =>
                  setState(() => _includeMetadata = value ?? true),
              title: const Text('Include metadata (YAML frontmatter)'),
              subtitle: const Text(
                  'Adds title, author, category, and last-edited timestamp.'),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _recursive,
              onChanged: canRecurse
                  ? (value) => setState(() => _recursive = value ?? false)
                  : null,
              title: Text(
                  'Recursive (entire "${widget.categoryTitle}" category, ${widget.siblingCount} notes)'),
              subtitle: Text(canRecurse
                  ? 'Exports every note in the same category.'
                  : 'Only one note in this category — nothing to recurse.'),
            ),
            const SizedBox(height: 8),
            Text('Format', style: Theme.of(context).textTheme.titleSmall),
            RadioListTile<String>(
              contentPadding: EdgeInsets.zero,
              value: 'md',
              groupValue: _format,
              onChanged: (value) => setState(() => _format = value ?? 'md'),
              title: const Text('Markdown (.md)'),
              subtitle: Text(_recursive
                  ? 'All notes combined into one file with separators.'
                  : 'Single markdown file.'),
            ),
            RadioListTile<String>(
              contentPadding: EdgeInsets.zero,
              value: 'zip',
              groupValue: _format,
              onChanged: (value) => setState(() => _format = value ?? 'zip'),
              title: const Text('Zip archive (.zip)'),
              subtitle:
                  const Text('Each note as a separate .md file inside a zip.'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppLocalizations.of(context).commonCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            _ExportOptions(
              includeMetadata: _includeMetadata,
              recursive: _recursive,
              format: _format,
            ),
          ),
          child: Text(AppLocalizations.of(context).commonExport),
        ),
      ],
    );
  }
}
