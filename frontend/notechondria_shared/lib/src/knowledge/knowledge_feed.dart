import 'dart:async';

import 'package:flutter/material.dart';

import '../components/note_cover_image.dart';
import '../l10n/app_localizations.dart';
import '../local_folder/local_folder_controller.dart';
import 'knowledge_library.dart';
import 'note_topics.dart';

enum KnowledgeTab { feed, topics, bookmarks, history }

/// Hosts supply the existing pagination, editor and reader handlers. This
/// widget owns the reading layout, local search, topics and library tabs.
class KnowledgeFeed extends StatefulWidget {
  const KnowledgeFeed({
    super.key,
    required this.library,
    required this.notes,
    required this.onOpenNote,
    this.initialTab = KnowledgeTab.feed,
    this.onTabChanged,
    this.header,
    this.filters,
    this.actionsBuilder,
    this.apiBaseUrl,
    this.folder,
    this.hasMore = false,
    this.loading = false,
    this.onLoadMore,
    this.onRefresh,
    this.searchQuery = '',
    this.onSearchChanged,
    this.searchHint,
    this.showSearch = true,
    this.feedLabel,
    this.showTabs = true,
  });

  final KnowledgeLibrary library;
  final List<LibraryNote> notes;
  final ValueChanged<LibraryNote> onOpenNote;
  final KnowledgeTab initialTab;
  final ValueChanged<KnowledgeTab>? onTabChanged;
  final Widget? header;
  final Widget? filters;
  final Widget? Function(LibraryNote)? actionsBuilder;
  final String? apiBaseUrl;
  final LocalFolderController? folder;
  final bool hasMore;
  final bool loading;
  final Future<void> Function()? onLoadMore;
  final Future<void> Function()? onRefresh;
  final String searchQuery;
  final ValueChanged<String>? onSearchChanged;
  final String? searchHint;
  final bool showSearch;
  final String? feedLabel;
  final bool showTabs;

  @override
  State<KnowledgeFeed> createState() => _KnowledgeFeedState();
}

class _KnowledgeFeedState extends State<KnowledgeFeed> {
  late KnowledgeTab _tab = widget.initialTab;
  late final _search = TextEditingController(
    text: _isFeed ? widget.searchQuery : '',
  );
  final _selectedTab = GlobalKey();
  Timer? _timer;
  String? _topic;
  bool _expanded = false;
  bool get _isFeed => _tab == KnowledgeTab.feed;
  bool get _topics => _tab == KnowledgeTab.topics;
  bool get _history => _tab == KnowledgeTab.history;

  @override
  void initState() {
    super.initState();
    if (!_isFeed) _revealTab();
  }

  void _revealTab() {
    if (!widget.showTabs) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _selectedTab.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(target, alignment: .5);
      }
    });
  }

  @override
  void didUpdateWidget(KnowledgeFeed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab &&
            widget.initialTab != _tab ||
        oldWidget.library != widget.library) {
      _reset(widget.initialTab);
    } else if (_isFeed &&
        oldWidget.searchQuery != widget.searchQuery &&
        _search.text.trim() != widget.searchQuery &&
        _timer?.isActive != true) {
      _search.text = widget.searchQuery;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _reset(KnowledgeTab tab, [String? topic]) {
    _timer?.cancel();
    _tab = tab;
    _revealTab();
    _topic = topic;
    _expanded = false;
    _search.text = _isFeed ? widget.searchQuery : '';
  }

  void _switch(KnowledgeTab tab, [String? topic]) {
    if (tab == _tab && topic == _topic) return;
    FocusScope.of(context).unfocus();
    setState(() => _reset(tab, topic));
    widget.onTabChanged?.call(tab);
    if (tab == KnowledgeTab.topics && widget.searchQuery.isNotEmpty) {
      widget.onSearchChanged?.call('');
    }
    if (tab == KnowledgeTab.bookmarks) unawaited(widget.library.refresh());
  }

  void _query(String text) {
    _timer?.cancel();
    setState(() {});
    if (!_isFeed || widget.onSearchChanged == null) return;
    _timer = Timer(const Duration(milliseconds: 280), () {
      if (mounted) widget.onSearchChanged?.call(text.trim());
    });
  }

  Future<void> _clearHistory() async {
    final l = AppLocalizations.of(context);
    final library = widget.library;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.libraryClearHistory),
        content: Text(l.libraryClearPrompt),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.libraryClearHistory),
          ),
        ],
      ),
    );
    if (confirmed == true) await library.clearHistory();
  }

  Widget _tabs(AppLocalizations l) {
    final theme = Theme.of(context);
    final labels = [
      widget.feedLabel ?? l.libraryFeed,
      l.libraryTopics,
      l.libraryBookmarks,
      l.libraryHistory,
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final tab in KnowledgeTab.values)
            Semantics(
              key: _tab == tab ? _selectedTab : null,
              button: true,
              selected: _tab == tab,
              child: InkWell(
                key: ValueKey('library-${tab.name}'),
                onTap: () => _switch(tab),
                child: Container(
                  alignment: Alignment.center,
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        width: 2.5,
                        color: _tab == tab
                            ? theme.colorScheme.primary
                            : Colors.transparent,
                      ),
                    ),
                  ),
                  child: Text(
                    labels[tab.index],
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight:
                          _tab == tab ? FontWeight.bold : FontWeight.w500,
                      color: _tab == tab
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _topicPicker(NoteTopics index, AppLocalizations l) {
    final labels = index.labels;
    Widget chip(String? topic) => ChoiceChip(
          selected: _topic == topic,
          label: Text(
            topic == null
                ? l.libraryAllTopics
                : '$topic  ${index.count(topic)}',
            overflow: TextOverflow.ellipsis,
          ),
          onSelected: (active) =>
              setState(() => _topic = active ? topic : null),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.libraryTopicHint, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            chip(null),
            for (final name in _expanded ? labels : labels.take(8)) chip(name),
            if (!_expanded &&
                !labels.take(8).contains(_topic) &&
                _topic != null)
              chip(_topic),
            if (labels.length > 8)
              TextButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Text(_expanded ? l.commonClose : l.libraryMoreTopics),
              ),
          ],
        ),
      ],
    );
  }

  Widget _controls(NoteTopics index, AppLocalizations l) {
    final library = widget.library;
    final warning = switch (library.error) {
      LibraryError.store => l.libraryStoreFailed,
      LibraryError.load => l.libraryLoadFailed,
      LibraryError.sync =>
        library.hasPending ? l.libraryPending : l.librarySyncFailed,
      null => library.hasPending ? l.libraryPending : null,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_isFeed && widget.header != null) widget.header!,
          if (widget.showSearch)
            TextField(
              key: const Key('library-search'),
              controller: _search,
              onChanged: _query,
              onSubmitted: (_) => FocusScope.of(context).unfocus(),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: _isFeed
                    ? widget.searchHint ?? l.librarySearch
                    : l.librarySearch,
                hintMaxLines: 1,
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: MaterialLocalizations.of(
                          context,
                        ).clearButtonTooltip,
                        onPressed: () {
                          _search.clear();
                          _query('');
                        },
                        icon: const Icon(Icons.close),
                      ),
                filled: true,
                fillColor: Theme.of(
                  context,
                ).colorScheme.surfaceContainerHighest.withValues(alpha: .55),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
              ),
            ),
          if (_isFeed && widget.filters != null) widget.filters!,
          if (_topics && index.labels.isNotEmpty) ...[
            const SizedBox(height: 14),
            _topicPicker(index, l),
          ],
          if (_history) ...[
            Wrap(
              children: [
                TextButton.icon(
                  onPressed: () => library.pauseHistory(!library.paused),
                  icon: Icon(library.paused ? Icons.play_arrow : Icons.pause),
                  label: Text(
                    library.paused
                        ? l.libraryResumeHistory
                        : l.libraryPauseHistory,
                  ),
                ),
                if (library.history.isNotEmpty)
                  TextButton.icon(
                    onPressed: _clearHistory,
                    icon: const Icon(Icons.delete_outline),
                    label: Text(l.libraryClearHistory),
                  ),
              ],
            ),
            if (library.paused) Text(l.libraryPaused),
          ],
          if (_tab == KnowledgeTab.bookmarks && library.deviceOnly) ...[
            const SizedBox(height: 10),
            Text(l.librarySavedHere),
          ],
          if (warning != null &&
              (_tab == KnowledgeTab.bookmarks ||
                  library.error == LibraryError.store ||
                  library.error == LibraryError.load))
            Row(
              children: [
                Expanded(child: Text(warning)),
                if (library.hasPending || library.error == LibraryError.sync)
                  IconButton(
                    tooltip: l.commonRetry,
                    onPressed: library.refresh,
                    icon: const Icon(Icons.refresh),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  String _dateLabel(LibraryNote row, AppLocalizations l) {
    final when = DateTime.tryParse('${row['viewed_at']}')?.toLocal();
    if (when == null) return '';
    final now = DateTime.now();
    if (DateUtils.isSameDay(when, now)) return l.libraryToday;
    if (DateUtils.isSameDay(when, DateTime(now.year, now.month, now.day - 1)))
      return l.libraryYesterday;
    return MaterialLocalizations.of(context).formatMediumDate(when);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780),
        child: Column(
          children: [
            if (widget.showTabs) _tabs(l),
            Expanded(
              child: ListenableBuilder(
                listenable: widget.library,
                builder: (context, _) => _list(l),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _list(AppLocalizations l) {
    final library = widget.library;
    final current = {
      for (final row in widget.notes) KnowledgeLibrary.keyOf(row): row,
    };
    if (_topics) {
      for (final row in library.bookmarks) {
        current.putIfAbsent(KnowledgeLibrary.keyOf(row), () => row);
      }
    }
    final source = _isFeed || _topics
        ? current.values.toList()
        : [
            for (final row in _history ? library.history : library.bookmarks)
              {...row, ...?current[KnowledgeLibrary.keyOf(row)]},
          ];
    final index = NoteTopics(source);
    final query = _search.text.trim().toLowerCase();
    final rows = source.where((note) {
      if (_topics && _topic != null && !index.forNote(note).contains(_topic))
        return false;
      // The backend also does fuzzy matching and can match text outside
      // a summary. Only filter a local row a second time.
      if (query.isEmpty ||
          _isFeed &&
              widget.onSearchChanged != null &&
              !KnowledgeLibrary.isDraft(note)) return true;
      return [
        noteTitle(note),
        notePreview(note),
        note['content'],
        note['author'],
        ...index.forNote(note),
      ].any((v) => v?.toString().toLowerCase().contains(query) == true);
    }).toList();
    final empty = query.isNotEmpty || _topic != null
        ? l.libraryNoMatches
        : switch (_tab) {
            KnowledgeTab.feed => l.libraryEmpty,
            KnowledgeTab.topics => l.libraryNoTopics,
            KnowledgeTab.history => l.libraryNoHistory,
            KnowledgeTab.bookmarks => l.libraryNoBookmarks,
          };
    final canPage = _isFeed || _topics;
    final list = ListView.builder(
      key: PageStorageKey((widget.key, _tab)),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(bottom: 108),
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: rows.length + 2,
      itemBuilder: (context, i) {
        if (i == 0) return _controls(index, l);
        if (i > rows.length) {
          return Column(
            children: [
              if (rows.isEmpty && !(canPage && widget.loading))
                Padding(
                  padding: const EdgeInsets.all(28),
                  child: Text(empty, textAlign: TextAlign.center),
                ),
              if (canPage && widget.loading)
                const LinearProgressIndicator()
              else if (canPage && widget.hasMore && widget.onLoadMore != null)
                OutlinedButton(
                  onPressed: widget.onLoadMore,
                  child: Text(l.courseLoadMore),
                ),
            ],
          );
        }
        final note = rows[i - 1];
        final date = _history ? _dateLabel(note, l) : '';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_history && (i == 1 || date != _dateLabel(rows[i - 2], l)))
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                child: Text(
                  date,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            _Entry(
              note: note,
              host: widget,
              history: _history,
              topics: index.forNote(note),
              onTopic: (label) => _switch(KnowledgeTab.topics, label),
            ),
          ],
        );
      },
    );
    if (!canPage && _tab != KnowledgeTab.bookmarks ||
        canPage && widget.onRefresh == null) return list;
    return RefreshIndicator(
      onRefresh: canPage ? widget.onRefresh! : library.refresh,
      child: list,
    );
  }
}

class KnowledgeBookmarkButton extends StatelessWidget {
  const KnowledgeBookmarkButton({
    super.key,
    required this.library,
    required this.note,
  });
  final KnowledgeLibrary library;
  final LibraryNote note;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: library,
      builder: (context, _) {
        final saved = library.isBookmarked(note);
        return IconButton(
          isSelected: saved,
          tooltip: saved ? l.libraryUnbookmark : l.libraryBookmark,
          onPressed: () => library.toggleBookmark(note),
          icon: const Icon(Icons.bookmark_border_rounded),
          selectedIcon: Icon(
            Icons.bookmark_rounded,
            color: Theme.of(context).colorScheme.primary,
          ),
        );
      },
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry({
    required this.host,
    required this.note,
    required this.history,
    required this.topics,
    required this.onTopic,
  });

  final KnowledgeFeed host;
  final LibraryNote note;
  final bool history;
  final List<String> topics;
  final ValueChanged<String> onTopic;

  String _image(Object? value) {
    final url = (value ?? '').toString().trim();
    if (!NoteCoverImage.canLoad(url, host.folder)) return '';
    if (url.startsWith('/') && (host.apiBaseUrl ?? '').isNotEmpty) {
      return Uri.parse(host.apiBaseUrl!).resolve(url).toString();
    }
    return url;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = noteTitle(note).isEmpty ? l.noteUntitled : noteTitle(note);
    final short = isShortPost(note);
    final author = note['author'];
    final byline = author is Map
        ? (author['display_name'] ?? author['username'] ?? '').toString().trim()
        : '';
    final avatar = author is Map ? _image(author['image_url']) : '';
    final name = KnowledgeLibrary.isDraft(note)
        ? l.feedLocalDraftBadge
        : byline == 'local-folder'
            ? l.libraryFolder
            : byline.isEmpty
                ? l.libraryDevice
                : byline;
    // Trailing hashtags already have a tappable label below the excerpt.
    final raw = notePreview(note);
    final preview = raw.replaceFirst(RegExp(
        r'(?:\s+[#＃][\p{L}\p{N}_-]{1,40})+$', unicode: true), '');
    final date = DateTime.tryParse(
      '${note[history ? 'viewed_at' : 'last_edit'] ?? note['date_created'] ?? ''}',
    )?.toLocal();
    final info = [
      if (short) note['note_type'] == 'C' ? l.libraryReply : l.libraryPost,
      if (note['is_public'] == false && !KnowledgeLibrary.isDraft(note))
        l.feedBadgePrivate,
      if (date != null)
        history
            ? MaterialLocalizations.of(
                context,
              ).formatTimeOfDay(TimeOfDay.fromDateTime(date))
            : MaterialLocalizations.of(context).formatMediumDate(date),
    ].join(' · ');
    final cover = _image(note['cover_image_url']);
    final action = host.actionsBuilder?.call(note);
    return Material(
      color: colors.surface,
      child: InkWell(
        onTap: () => host.onOpenNote(note),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 8),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: colors.outlineVariant.withValues(alpha: .55),
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    foregroundImage:
                        avatar.startsWith('http') ? NetworkImage(avatar) : null,
                    onForegroundImageError:
                        avatar.startsWith('http') ? (_, __) {} : null,
                    backgroundColor: colors.secondaryContainer,
                    child: Text(
                      name.characters.first.toUpperCase(),
                      style: theme.textTheme.labelLarge,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelLarge,
                        ),
                        if (info.isNotEmpty)
                          Text(
                            info,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  KnowledgeBookmarkButton(library: host.library, note: note),
                  if (history)
                    IconButton(
                      tooltip: l.libraryRemoveView,
                      icon: const Icon(Icons.close),
                      onPressed: () => host.library.clearHistory(note),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              if (short) ...[
                Text(
                  preview.isEmpty ? title : preview,
                  maxLines: 6,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyLarge?.copyWith(height: 1.55),
                ),
                if (cover.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  NoteCoverImage(
                    seed: title,
                    imageUrl: cover,
                    aspectRatio: 2,
                    folder: host.folder,
                  ),
                ],
              ] else ...[
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    height: 1.35,
                  ),
                ),
                if (preview.isNotEmpty || cover.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (preview.isNotEmpty)
                        Expanded(
                          flex: 7,
                          child: Text(
                            preview,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              height: 1.55,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      if (cover.isNotEmpty)
                        Expanded(
                          flex: 3,
                          child: Padding(
                            padding: EdgeInsets.only(
                              left: preview.isEmpty ? 0 : 12,
                            ),
                            child: NoteCoverImage(
                              seed: title,
                              imageUrl: cover,
                              folder: host.folder,
                              aspectRatio: preview.isEmpty ? 3 : 1.45,
                              borderRadius: 10,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
              if (topics.isNotEmpty || action != null)
                Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final topic in topics.take(3))
                              if (host.showTabs && !history)
                                TextButton(
                                  onPressed: () => onTopic(topic),
                                  child: Text('# $topic', maxLines: 1),
                                )
                              else
                                Padding(
                                  padding: const EdgeInsets.only(
                                    right: 8,
                                    top: 8,
                                  ),
                                  child: Text(
                                    topic,
                                    style: theme.textTheme.labelMedium,
                                  ),
                                ),
                          ],
                        ),
                      ),
                    ),
                    if (action != null) action,
                  ],
                )
              else
                const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}
