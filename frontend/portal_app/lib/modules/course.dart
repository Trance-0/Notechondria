part of notechondria_frontend;

class _CoursePage extends StatefulWidget {
  const _CoursePage({
    required this.courses,
    required this.localCourses,
    required this.selectedCourse,
    required this.notes,
    this.notesLoading = false,
    this.notesHasMore = false,
    this.notesLoadingMore = false,
    this.onLoadMoreNotes,
    required this.localNotes,
    required this.onCreateNote,
    required this.noteActions,
    required this.isAuthenticated,
    required this.apiBaseUrl,
    required this.onCourseChanged,
    required this.onCreateCourse,
    required this.onSyncLocalData,
    required this.onSubscribe,
    required this.onUnsubscribe,
    required this.onOpenRoutedNote,
    required this.courseOpen,
    required this.onCloseCourse,
    required this.library,
    required this.inFolderMode,
    this.folder,
    this.initialModuleKey,
    this.onEditCourse,
    this.onTransferCourse,
  });

  final List<Map<String, dynamic>> courses;
  final List<Map<String, dynamic>> localCourses;
  final Map<String, dynamic>? selectedCourse;
  final List<Map<String, dynamic>> notes;

  /// First-page fetch in flight: the course view shows a loading bar and
  /// renders NO note/module content (stale `recent_notes` previews used
  /// to appear as if they were the course, which read as fake content).
  final bool notesLoading;
  final bool notesHasMore;
  final bool notesLoadingMore;

  /// Streams the next page in when the user nears the bottom (infinite
  /// scroll; no manual load-more buttons).
  final Future<void> Function()? onLoadMoreNotes;
  final List<Map<String, dynamic>> localNotes;
  final ValueChanged<String?> onCreateNote;
  final Widget Function(Map<String, dynamic> note) noteActions;
  final bool isAuthenticated;
  final String? apiBaseUrl;
  final ValueChanged<Map<String, dynamic>> onCourseChanged;
  final Future<Map<String, dynamic>> Function(
    String title,
    String description, {
    int? colorHue,
    String? coverImageUrl,
  }) onCreateCourse;
  final Future<ActionFeedback> Function({bool announce}) onSyncLocalData;
  final Future<void> Function(Map<String, dynamic> course) onSubscribe;
  final Future<void> Function(Map<String, dynamic> course) onUnsubscribe;
  final Future<void> Function(Map<String, dynamic> note) onOpenRoutedNote;
  final bool courseOpen;
  final VoidCallback onCloseCourse;
  final KnowledgeLibrary library;
  final bool inFolderMode;
  final LocalFolderController? folder;

  /// Module deep link from `#/courses/<slug>/m/<key>` — opened once the
  /// course's modules are built (consumed once).
  final String? initialModuleKey;

  /// Owner-only metadata editor (title / description / colour hue); null
  /// hides the Edit entry (e.g. signed-out).
  final Future<ActionFeedback> Function(
    Map<String, dynamic> course,
    Map<String, dynamic> payload,
  )? onEditCourse;

  /// Owner-only ownership transfer (#11): hands the course to the creator
  /// named by username / email. Null hides the Transfer entry.
  final Future<ActionFeedback> Function(
    Map<String, dynamic> course,
    String target,
  )? onTransferCourse;

  @override
  State<_CoursePage> createState() => _CoursePageState();
}

class _CoursePageState extends State<_CoursePage> {
  final _searchController = TextEditingController();
  late String _scope = widget.inFolderMode || widget.localCourses.isNotEmpty
      ? 'mine'
      : widget.isAuthenticated &&
              widget.courses.any((course) => course['is_subscribed'] == true)
          ? 'subscribed'
          : widget.isAuthenticated
              ? 'mine'
              : 'public';
  late String? _moduleKey = widget.initialModuleKey;

  @override
  void didUpdateWidget(covariant _CoursePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.inFolderMode ||
        (!widget.isAuthenticated && _scope == 'subscribed')) {
      _scope = 'mine';
    }
    if (!widget.courseOpen ||
        (oldWidget.courseOpen &&
            oldWidget.selectedCourse?['id'] != widget.selectedCourse?['id'])) {
      _moduleKey = null;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _matches(Map<String, dynamic> course, String query) {
    if (query.isEmpty) {
      return true;
    }
    final normalized = query.toLowerCase();
    final title = course['title']?.toString().toLowerCase() ?? '';
    final description = course['description']?.toString().toLowerCase() ?? '';
    return title.contains(normalized) || description.contains(normalized);
  }

  List<Map<String, dynamic>> _visibleCourses() {
    final query = _searchController.text.trim().toLowerCase();
    return [
      if (_scope == 'mine')
        ...widget.localCourses.where((c) => _matches(c, query)),
      for (final course in widget.courses)
        if (_matches(course, query) &&
            (widget.inFolderMode ||
                switch (_scope) {
                  'subscribed' => course['is_subscribed'] == true,
                  'mine' => course['is_owned'] == true,
                  _ => true,
                }))
          course,
    ];
  }

  Future<ActionFeedback> _createCourse(Map<String, dynamic> data) async {
    final title = data['title'] as String;
    final description = data['description'] as String? ?? '';
    final hue = data['color_hue'] as int?;
    try {
      final course = await widget.onCreateCourse(
        title,
        description,
        colorHue: hue,
        coverImageUrl: data['cover_image_url'] as String?,
      );
      if (mounted) widget.onCourseChanged(course);
      return ActionFeedback(message: title);
    } catch (error) {
      return ActionFeedback(
        message: 'Course not created: Portal.Sync.Courses/create — $error.',
        isError: true,
      );
    }
  }

  Widget _search(AppLocalizations l10n) {
    final scopes = {
      'mine': l10n.courseMine,
      'public': l10n.coursePublic,
      if (widget.isAuthenticated) 'subscribed': l10n.courseSubscribed,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const Key('course-public-search'),
          controller: _searchController,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: l10n.courseSearch,
            suffixIcon: IconButton(
              key: const Key('portal-create-course'),
              icon: const Icon(Icons.add),
              tooltip: widget.isAuthenticated
                  ? l10n.commonCreate
                  : l10n.courseCreateLocal,
              onPressed: () => showCourseCreateDialog(
                context,
                _createCourse,
              ),
            ),
          ),
        ),
        if (!widget.inFolderMode)
          SingleChildScrollView(
            key: const Key('course-scope-selector'),
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final entry in scopes.entries)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: ChoiceChip(
                    label: Text(entry.value),
                    selected: _scope == entry.key,
                    onSelected: (_) => setState(() => _scope = entry.key),
                  ),
                ),
              if (widget.isAuthenticated &&
                  _scope == 'mine' &&
                  (widget.localCourses.isNotEmpty ||
                      widget.localNotes.isNotEmpty))
                TextButton.icon(
                  onPressed: () => widget.onSyncLocalData(announce: true),
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: Text(l10n.courseSyncLocalData),
                ),
            ]),
          ),
      ],
    );
  }

  Widget _courseTile(Map<String, dynamic> course) {
    final description = course['description']?.toString().trim() ?? '';
    final cover = _resolveRemoteUrl(
      course['cover_image_url']?.toString() ?? '',
      apiBaseUrl: widget.apiBaseUrl,
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: () => widget.onCourseChanged(course),
        leading: cover.isEmpty
            ? null
            : SizedBox.square(
                dimension: 54,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: _RemoteMedia(
                    imageUrl: cover,
                    fit: BoxFit.cover,
                    fallback: const Icon(Icons.menu_book_outlined),
                  ),
                ),
              ),
        title: Text(course['title']?.toString() ?? '',
            maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: description.isEmpty
            ? null
            : Text(description, maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }

  String _moduleTitle(Map<String, dynamic> note) {
    final module = note['module']?.toString().trim() ?? '';
    if (module.isNotEmpty) return module;
    final meta = _decodeNoteMetadata(note['metadata_json']?.toString() ?? '{}');
    return (meta['module_title'] ?? meta['section'] ?? '').toString().trim();
  }

  Widget? _modules(Map<String, dynamic> course, Map<String, String> titles) {
    if (titles.isEmpty) return null;
    final l10n = AppLocalizations.of(context);
    final options = {'': l10n.navAllNotes, ...titles};
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (final entry in options.entries)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: ChoiceChip(
              label: Text(entry.value),
              selected: (_moduleKey ?? '') == entry.key,
              onSelected: (_) {
                setState(() => _moduleKey = entry.key);
                final slug = course['slug']?.toString() ?? '';
                if (slug.isEmpty || course['is_local_course'] == true) return;
                url_strategy.replaceBrowserPath('/courses/$slug'
                    '${entry.key.isEmpty ? '' : '/m/${entry.key}'}');
              },
            ),
          ),
      ]),
    );
  }

  Widget _courseFeed(Map<String, dynamic> course, AppLocalizations l10n) {
    final owned = course['is_owned'] == true || widget.inFolderMode;
    final subscribed = course['is_subscribed'] == true;
    final titles = <String, String>{};
    final filtered = <Map<String, dynamic>>[];
    for (final note in widget.notes) {
      final title = _moduleTitle(note);
      final key = _slugifyLinkText(title);
      if (key.isNotEmpty) titles[key] = title;
      if (key == _moduleKey) filtered.add(note);
    }
    final selected =
        _moduleKey?.isNotEmpty == true && titles.containsKey(_moduleKey);
    return KnowledgeFeed(
      key: PageStorageKey('course-${course['id']}-$_moduleKey'),
      library: widget.library,
      apiBaseUrl: widget.apiBaseUrl,
      folder: widget.folder,
      showTabs: false,
      header: CourseHeader(
        course: course,
        onBack: widget.onCloseCourse,
        modules: _modules(course, titles),
        actions: [
          if (widget.isAuthenticated &&
              !owned &&
              course['is_local_course'] != true)
            OutlinedButton(
              onPressed: () => subscribed
                  ? widget.onUnsubscribe(course)
                  : widget.onSubscribe(course),
              child: Text(
                  subscribed ? l10n.categoryUnsubscribe : l10n.courseSubscribe),
            ),
          if (owned)
            FilledButton.tonalIcon(
              key: const Key('portal-create-course-note'),
              onPressed: () => widget.onCreateNote(titles[_moduleKey]),
              label: Text(l10n.feedComposerCreate),
              icon: const Icon(Icons.note_add_outlined),
            ),
          if (owned && widget.onEditCourse != null)
            IconButton(
              tooltip: l10n.commonEdit,
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => showCourseEditDialog(
                context,
                course,
                widget.onEditCourse!,
                course['is_local_course'] == true
                    ? null
                    : widget.onTransferCourse,
              ),
            ),
        ],
      ),
      notes: selected ? filtered : widget.notes,
      onOpenNote: widget.onOpenRoutedNote,
      actionsBuilder: widget.noteActions,
      loading: widget.notesLoading || widget.notesLoadingMore,
      hasMore: widget.notesHasMore,
      onLoadMore: widget.onLoadMoreNotes,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final course = widget.selectedCourse;
    if (widget.courseOpen && course != null) return _courseFeed(course, l10n);
    final courses = _visibleCourses();
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
          itemCount: courses.isEmpty ? 2 : courses.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) return _search(l10n);
            if (courses.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Text(
                    _searchController.text.isEmpty
                        ? l10n.courseEmpty
                        : l10n.libraryNoMatches,
                    textAlign: TextAlign.center),
              );
            }
            return _courseTile(courses[index - 1]);
          },
        ),
      ),
    );
  }
}
