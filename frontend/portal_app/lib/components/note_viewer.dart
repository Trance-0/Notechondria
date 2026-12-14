part of notechondria_frontend;

extension _PortalReaderX on _AppShellState {
  Widget _noteReader(
    Map<String, dynamic> note, {
    required ValueChanged<Map<String, dynamic>> onEdited,
  }) {
    final l10n = AppLocalizations.of(context);
    final uuid = note['uuid']?.toString() ?? '';
    return KnowledgeReader(
      library: knowledgeLibrary,
      note: note,
      folder: _folder,
      markdown: note['content']?.toString() ?? _noteToMarkdown(note),
      actions: [
        if (_canEdit(note))
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: l10n.commonEdit,
            onPressed: () async {
              await _editNote(note);
              final updated = _selectedNote;
              if (updated != null && updated['id'] == note['id']) {
                onEdited(updated);
              }
            },
          ),
        if (uuid.isNotEmpty && kIsWeb)
          IconButton(
            tooltip: l10n.noteCopyLink,
            icon: const Icon(Icons.link_outlined),
            onPressed: () => _copyNoteLink(uuid),
          ),
      ],
      bodyBuilder: (context, markdown) => MarkdownBody(
        data: markdown,
        styleSheet: _noteMarkdownStyleSheet(context),
        onTapLink: (text, href, title) {
          if (href != null) unawaited(_followNoteLink(note, href));
        },
        builders: _markdownBuilders(),
        inlineSyntaxes: _markdownInlineSyntaxes(),
        sizedImageBuilder: _localAttachmentImageBuilder,
      ),
    );
  }
}
