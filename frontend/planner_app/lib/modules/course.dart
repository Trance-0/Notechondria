part of notechondria_frontend;

extension _LibraryCourses on _AppShellState {
  Future<void> _editCourse([Map<String, dynamic>? course]) async {
    if (course != null) {
      return showCourseEditDialog(
        context,
        course,
        _updateCourseMeta,
        _signedIn && !inFolderMode && !isLocalCourse(course) && !_offline
            ? _transferCourseOwnership
            : null,
      );
    }
    final createdMessage = context.words('Course created.', '已创建课程。');
    Map<String, dynamic>? created;
    await showCourseCreateDialog(context, (data) async {
      if (_signedIn && !_offline) {
        final response = await widget.client.createCourse(_token!, data);
        created = decorateRemoteCourse({
          ...data,
          ...response,
          'is_owned': true,
        });
        _courses = [
          created!,
          ..._courses.where((c) => c['id'] != created!['id']),
        ];
        refreshState();
      } else {
        created = await _createLocalCourse(
          data['title'],
          data['description'],
          hue: data['color_hue'],
          cover: data['cover_image_url'],
        );
      }
      return ActionFeedback(message: createdMessage);
    }, allowCoverImage: !inFolderMode && !_offline);
    if (mounted && created != null) await _selectCourse(created!);
  }

  String _section(Map<String, dynamic> note) {
    final meta = _decodeNoteMetadata(note['metadata_json']?.toString() ?? '{}');
    final module = note['module'];
    return (meta['module_title'] ??
            meta['section'] ??
            (module is Map ? module['title'] : module) ??
            '')
        .toString()
        .trim();
  }

  Widget _buildCourses() {
    final course = _selectedCourse;
    if (course == null) {
      return _CourseBrowser(
        key: ValueKey((currentUsername, inFolderMode)),
        courses: _availableCourses,
        onOpen: _selectCourse,
        onRefresh: _offline ? null : _loadInitialData,
        apiBaseUrl: _httpClient?.baseUrl,
        offline: _offline,
      );
    }
    final local = isLocalCourse(course);
    final owned = local || (_signedIn && course['is_owned'] == true);
    final notes = [
      ..._draftCards.where((item) => _draftCourseId(item) == course['id']),
      ..._courseNotes,
    ];
    final l10n = AppLocalizations.of(context);
    final sections =
        notes.map(_section).where((value) => value.isNotEmpty).toSet();
    final filter = sections.contains(_moduleFilter) ? _moduleFilter : null;
    return KnowledgeFeed(
      key: ValueKey(('course', course['id'])),
      library: knowledgeLibrary,
      showTabs: false,
      notes: filter == null
          ? notes
          : notes.where((n) => _section(n) == filter).toList(),
      actionsBuilder: _noteActions,
      onOpenNote: _openNoteViewer,
      apiBaseUrl: _httpClient?.baseUrl,
      folder: _folder,
      loading: _loadingCourse,
      onRefresh: _offline || local ? null : () => _selectCourse(course),
      header: CourseHeader(
        course: course,
        actions: [
          if (owned && (local || !_offline))
            OutlinedButton.icon(
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _editCourse(course),
              label: Text(context.words('Edit course', '编辑课程')),
            ),
          if (!owned && _signedIn && !inFolderMode && !_offline)
            OutlinedButton.icon(
              icon: Icon(
                course['is_subscribed'] == true ? Icons.check : Icons.add,
              ),
              onPressed: () => _setSubscribed(course),
              label: Text(
                course['is_subscribed'] == true
                    ? context.words('Unsubscribe', '取消订阅')
                    : l10n.courseSubscribe,
              ),
            ),
        ],
        modules: sections.isEmpty
            ? null
            : _CourseFilters<String?>(
                options: {
                  null: l10n.feedScopeAll,
                  for (final section in sections) section: section,
                },
                selected: filter,
                onSelect: (value) {
                  _moduleFilter = value;
                  refreshState();
                },
              ),
      ),
    );
  }
}

enum _CourseScope { all, mine, subscribed, public }

class _CourseBrowser extends StatefulWidget {
  const _CourseBrowser({
    super.key,
    required this.courses,
    required this.onOpen,
    required this.onRefresh,
    required this.apiBaseUrl,
    required this.offline,
  });

  final List<Map<String, dynamic>> courses;
  final ValueChanged<Map<String, dynamic>> onOpen;
  final Future<void> Function()? onRefresh;
  final String? apiBaseUrl;
  final bool offline;

  @override
  State<_CourseBrowser> createState() => _CourseBrowserState();
}

class _CourseBrowserState extends State<_CourseBrowser> {
  _CourseScope _scope = _CourseScope.all;
  String _query = '';

  bool _matches(Map<String, dynamic> course, _CourseScope scope) =>
      switch (scope) {
        _CourseScope.mine =>
          course['is_owned'] == true || course['is_local_course'] == true,
        _CourseScope.subscribed => course['is_subscribed'] == true,
        _CourseScope.public =>
          course['is_owned'] != true && course['is_local_course'] != true,
        _CourseScope.all => true,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final options = {
      _CourseScope.all: l10n.feedScopeAll,
      _CourseScope.mine: l10n.courseMine,
      _CourseScope.subscribed: l10n.courseSubscribed,
      _CourseScope.public: l10n.feedScopePublic,
    }..removeWhere(
        (scope, _) =>
            scope != _CourseScope.all &&
            !widget.courses.any((c) => _matches(c, scope)),
      );
    final scope = options.containsKey(_scope) ? _scope : _CourseScope.all;
    final results = widget.courses
        .where(
          (c) =>
              _matches(c, scope) &&
              "${c['title']} ${c['description'] ?? ''}".toLowerCase().contains(
                    _query,
                  ),
        )
        .toList();
    Widget body = ListView.builder(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: 1 + (results.isEmpty ? 1 : results.length),
      itemBuilder: (context, i) {
        if (i == 0)
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const Key('course-search'),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: context.words('Search courses', '搜索课程'),
                  border: const OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(24)),
                  ),
                  isDense: true,
                  prefixIcon: const Icon(Icons.search),
                ),
                onChanged: (text) =>
                    setState(() => _query = text.trim().toLowerCase()),
              ),
              if (options.length > 2)
                _CourseFilters<_CourseScope>(
                  options: options,
                  selected: scope,
                  onSelect: (value) => setState(() => _scope = value),
                ),
              const SizedBox(height: 8),
            ],
          );
        if (results.isEmpty)
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 48),
            child: Text(
              _query.isEmpty
                  ? context.words(
                      'Create a course to group related notes.',
                      '创建课程，整理相关笔记。',
                    )
                  : context.words('No matching courses', '未找到匹配课程'),
              textAlign: TextAlign.center,
            ),
          );
        final course = results[i - 1];
        final local = course['is_local_course'] == true;
        final hue = (course['color_hue'] as num?)?.clamp(0, 359).toDouble();
        final fallback = ColoredBox(
          color: hue != null
              ? HSVColor.fromAHSV(1, hue, .56, .77).toColor()
              : Theme.of(context).colorScheme.secondaryContainer,
          child: Icon(
            Icons.collections_bookmark_outlined,
            color: hue != null ? Colors.white : null,
          ),
        );
        final subtitle = [
          if (local) context.words('On this device', '本机'),
          if (course['is_subscribed'] == true)
            context.words('Subscribed', '已订阅'),
          if (course['description']?.toString().trim().isNotEmpty == true)
            course['description'],
        ].join(' · ');
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(
            vertical: 6,
            horizontal: 4,
          ),
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox.square(
              dimension: 48,
              child: _RemoteMedia(
                imageUrl: widget.offline
                    ? ''
                    : _resolveRemoteUrl(
                        course['cover_image_url']?.toString() ?? '',
                        apiBaseUrl: widget.apiBaseUrl,
                      ),
                fallback: fallback,
              ),
            ),
          ),
          title: Text(
            '${course['title']}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: subtitle.isEmpty
              ? null
              : Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => widget.onOpen(course),
        );
      },
    );
    if (widget.onRefresh != null) {
      body = RefreshIndicator(onRefresh: widget.onRefresh!, child: body);
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: body,
      ),
    );
  }
}

class _CourseFilters<T> extends StatelessWidget {
  const _CourseFilters({
    required this.options,
    required this.selected,
    required this.onSelect,
  });
  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onSelect;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final entry in options.entries)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(entry.value),
                  selected: entry.key == selected,
                  onSelected: (_) => onSelect(entry.key),
                ),
              ),
          ],
        ),
      );
}
