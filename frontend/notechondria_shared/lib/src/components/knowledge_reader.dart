import 'dart:async';

import 'package:flutter/material.dart';

import '../knowledge/knowledge_feed.dart';
import '../knowledge/knowledge_library.dart';
import '../knowledge/note_topics.dart';
import '../l10n/app_localizations.dart';
import '../local_folder/local_folder_controller.dart';
import 'note_cover_image.dart';

/// A single scrollable article. Hosts keep their own Markdown extensions,
/// image resolvers and deep-link handling. Leave MarkdownBody.selectable
/// false: SelectionArea handles selection while retaining text semantics.
class KnowledgeReader extends StatefulWidget {
  const KnowledgeReader({
    super.key,
    required this.library,
    required this.note,
    required this.markdown,
    required this.bodyBuilder,
    this.folder,
    this.actions = const [],
  });

  final KnowledgeLibrary library;
  final Map<String, dynamic> note;
  final String markdown;
  final Widget Function(BuildContext, String markdown) bodyBuilder;
  final LocalFolderController? folder;
  final List<Widget> actions;

  @override
  State<KnowledgeReader> createState() => _KnowledgeReaderState();
}

class _KnowledgeReaderState extends State<KnowledgeReader> {
  @override
  void initState() {
    super.initState();
    // Opening a preview, fetching a linked note or rebuilding for theme
    // changes should not move an article up the history list.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.library.recordView(widget.note));
    });
  }

  @override
  Widget build(BuildContext context) {
    final note = widget.note;
    final theme = Theme.of(context);
    final rawTitle = noteTitle(note);
    final title =
        rawTitle.isEmpty ? AppLocalizations.of(context).noteUntitled : rawTitle;
    final author = note['author'];
    final byline = author is Map
        ? (author['display_name'] ?? author['username'] ?? '').toString().trim()
        : '';
    final course = note['course'];
    final source =
        course is Map ? course['title']?.toString().trim() ?? '' : '';
    final date = DateTime.tryParse(
      '${note['last_edit'] ?? note['date_created'] ?? ''}',
    );
    final subtitle = [
      if (byline.isNotEmpty &&
          byline != 'local-folder' &&
          author is Map &&
          author['username'] != 'local-folder')
        byline,
      if (source.isNotEmpty) source,
      if (date != null)
        MaterialLocalizations.of(context).formatMediumDate(date.toLocal()),
    ].join(' · ');
    final cover = note['cover_image_url']?.toString().trim() ?? '';
    String omitLeadLine(String markdown, String expected) {
      final end = markdown.indexOf('\n');
      final first = end < 0 ? markdown : markdown.substring(0, end);
      if (first.trim() != expected) return markdown;
      return end < 0 ? '' : markdown.substring(end + 1);
    }

    var content = omitLeadLine(widget.markdown, '# $title');
    if (rawTitle.isNotEmpty && isShortPost(note)) {
      content = omitLeadLine(
          content.replaceFirst(RegExp(r'^(?:[ \t]*\r?\n)+'), ''), rawTitle);
    }
    return Dialog.fullscreen(
      child: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                const BackButton(),
                const Spacer(),
                ...widget.actions,
                KnowledgeBookmarkButton(library: widget.library, note: note),
                const SizedBox(width: 4),
              ],
            ),
            const Divider(height: 1),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 780),
                  child: SelectionArea(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(20, 22, 20, 64),
                      children: [
                        Semantics(
                          container: true,
                          header: true,
                          label: title,
                          excludeSemantics: true,
                          child: Text(
                            title,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (subtitle.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Semantics(
                            container: true,
                            label: subtitle,
                            excludeSemantics: true,
                            child: Text(
                              subtitle,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                        if (NoteCoverImage.canLoad(cover, widget.folder)) ...[
                          const SizedBox(height: 20),
                          NoteCoverImage(
                            seed: note['uuid']?.toString() ?? title,
                            imageUrl: cover,
                            folder: widget.folder,
                            caption: title,
                          ),
                        ],
                        const SizedBox(height: 20),
                        Theme(
                          data: theme.copyWith(
                            textTheme: theme.textTheme.copyWith(
                              bodyMedium: theme.textTheme.bodyLarge
                                  ?.copyWith(height: 1.65),
                            ),
                          ),
                          child: Builder(
                              builder: (ctx) =>
                                  widget.bodyBuilder(ctx, content)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
