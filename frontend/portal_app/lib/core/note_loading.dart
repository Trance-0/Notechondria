part of notechondria_frontend;

/// Note/course loading + front page refresh.
extension _AppShellNoteLoadingX on _AppShellState {
  Future<void> _selectCourse(Map<String, dynamic> course) async {
    final request = ++_courseGeneration;
    _selectedCourse = course;
    _courseOpen = true;
    _courseNotesLoading = false;
    _courseNotesLoadingMore = false;
    _courseNotesHasMore = false;
    _isLoading = true;
    refreshState();
    if (isLocalCourse(course)) {
      _courseNotes = _localNotesForCourse(course);
      _selectedNote = null;
      _selectedIndex = 2;
      _isLoading = false;
      refreshState();
      url_strategy.replaceBrowserPath('/courses');
      log(
        level: DebugLogLevel.debug,
        source: 'Portal.UI/open_course',
        message: "Opened local course: Portal.UI/open_course \u2014 "
            "'${course['title']}' selected in portal view.",
      );
      return;
    }
    try {
      final courseId = course['id'] as int;
      _courseNotesLoading = true;
      _courseNotes = const [];
      _courseNotesHasMore = false;
      _courseNotesOffset = 0;
      _selectedNote = null;
      _selectedIndex = 2;
      refreshState();
      final page = await widget.client.getCourseNotesPage(
        courseId,
        token: _token,
        limit: 24,
        offset: 0,
      );
      if (!mounted || request != _courseGeneration) return;
      final rows = _noteRows(page['results']);
      _courseNotes = rows;
      _courseNotesHasMore = page['has_more'] == true;
      _courseNotesOffset = rows.length;
      _courseNotesLoading = false;
      _isLoading = false;
      refreshState();
      // Unique, shareable URL for the opened course.
      final slug = course['slug']?.toString() ?? '';
      if (_selectedIndex == 2 && _courseOpen) {
        url_strategy
            .replaceBrowserPath(slug.isEmpty ? '/courses' : '/courses/$slug');
      }
      await _persistLocalCache();
      log(
        level: DebugLogLevel.debug,
        source: 'Portal.UI/open_course',
        message: "Opened course: Portal.UI/open_course \u2014 "
            "'${course['title']}' loaded.",
      );
    } catch (error) {
      if (!mounted || request != _courseGeneration) return;
      final cause = error.toString().replaceFirst('Exception: ', '');
      _selectedCourse = course;
      _courseNotes = const [];
      _courseNotesLoading = false;
      _errorMessage = cause;
      _isLoading = false;
      refreshState();
      log(
        level: DebugLogLevel.error,
        source: 'Portal.Sync.Courses/load',
        message: 'Course not loaded: '
            'Portal.Sync.Courses/load \u2014 $cause.',
      );
    }
  }

  Future<void> _openNoteViewer(Map<String, dynamic> note) async {
    final uuid = note['uuid']?.toString() ?? '';
    if (uuid.isNotEmpty && note['is_local_draft'] != true) {
      final previous = Uri.base.fragment;
      await Navigator.of(context).pushNamed(
        '/note/${Uri.encodeComponent(uuid)}',
        arguments: {if (note.containsKey('content')) 'note': note},
      );
      if (!mounted) return;
      if (_selectedIndex == 2 &&
          _courseOpen &&
          previous.startsWith('/courses/')) {
        url_strategy.replaceBrowserPath(previous);
      } else {
        _syncTabUrl();
      }
      return;
    }
    try {
      var detail = await _fetchNoteDetail(note['id'] as int);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, update) => _noteReader(detail, onEdited: (note) {
            if (context.mounted) update(() => detail = note);
          }),
        ),
      );
    } catch (error) {
      if (mounted) {
        showMessage(
          'Note not opened: Portal.UI/open_note — ${describeRequestFailure(error)}.',
        );
      }
    }
  }

  /// Follows a markdown link tapped in the note viewer. External links open
  /// in the browser; a relative in-course link resolves to a sibling note
  /// (by repo path relative to this note, else by slugified name) and opens
  /// it — the "seamless in-course navigation" of bug 8.
  Future<void> _followNoteLink(
      Map<String, dynamic> fromNote, String href) async {
    final raw = href.trim();
    if (raw.isEmpty) return;
    if (_isExternalLink(raw)) {
      url_strategy.browserRedirect(raw);
      return;
    }
    final courseId = _noteCourseIdOf(fromNote);
    if (courseId == null) {
      showMessage('Link not followed: this note is not part of a course.');
      return;
    }
    List<Map<String, dynamic>> siblings;
    try {
      siblings = await widget.client.getCourseNotes(courseId, token: _token);
    } catch (error) {
      final cause = error.toString().replaceFirst('Exception: ', '');
      showMessage('Link not followed: Portal.UI/follow_link — $cause.');
      return;
    }
    final target = _matchNoteLinkTarget(fromNote, raw, siblings);
    if (target == null) {
      showMessage('No note in this course matches "$raw".');
      return;
    }
    await _openNoteViewer(target);
  }

  /// Streams the next course-notes page in (infinite scroll — no manual
  /// buttons). No-ops while a fetch is in flight or when exhausted.
  Future<void> _loadMoreCourseNotes() async {
    final course = _selectedCourse;
    final courseId = (course?['id'] as num?)?.toInt();
    if (courseId == null ||
        courseId < 0 ||
        !_courseNotesHasMore ||
        _courseNotesLoadingMore) {
      return;
    }
    final request = _courseGeneration;
    _courseNotesLoadingMore = true;
    refreshState();
    try {
      final page = await widget.client.getCourseNotesPage(courseId,
          token: _token, limit: 20, offset: _courseNotesOffset);
      if (!mounted || request != _courseGeneration) return;
      final rows = (page['results'] as List<dynamic>? ?? const [])
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
      _courseNotes = [..._courseNotes, ...rows];
      _courseNotesOffset += rows.length;
      _courseNotesHasMore = page['has_more'] == true && rows.isNotEmpty;
    } catch (error) {
      if (!mounted || request != _courseGeneration) return;
      showMessage('Course notes not loaded: Portal.Sync.Courses/load — '
          '${describeRequestFailure(error)}.');
    }
    _courseNotesLoadingMore = false;
    refreshState();
  }

  Future<Map<String, dynamic>> _fetchNoteDetail(int noteId) async {
    if (noteId < 0) {
      final draft = _localDrafts.firstWhere(
        (item) => item['id'] == noteId,
        orElse: () => <String, dynamic>{},
      );
      if (draft.isEmpty) {
        throw Exception(
          'Local draft not found: '
          'Portal.Sync.Notes/save_local \u2014 '
          'no local draft matches the requested id.',
        );
      }
      _selectedNote = draft;
      refreshState();
      return draft;
    }
    final owner = _token;
    final detail = await widget.client.getNoteDetail(noteId, token: owner);
    if (owner != _token) {
      throw StateError(
          'Note not opened: Portal.UI/open_note — the signed-in account changed.');
    }
    _selectedNote = detail;
    refreshState();
    return detail;
  }
}

/// True for links that should leave the app (browser navigation).
bool _isExternalLink(String href) {
  final lower = href.toLowerCase();
  return lower.startsWith('http://') ||
      lower.startsWith('https://') ||
      lower.startsWith('mailto:') ||
      lower.startsWith('tel:');
}

/// Course id a note belongs to, or null (front-page / uncategorized).
int? _noteCourseIdOf(Map<String, dynamic> note) {
  final direct = note['course_id'];
  if (direct is int) return direct;
  if (direct is String) return int.tryParse(direct);
  final course = note['course'];
  if (course is Map && course['id'] is int) return course['id'] as int;
  return null;
}

/// Resolves a relative link to a sibling note: repo-path resolution first
/// (relative to the source note's git_path), then a slugified-name match.
/// Top-level (pure) so both the in-shell viewer and the routed
/// `_NoteRoutePage` share one resolver.
Map<String, dynamic>? _matchNoteLinkTarget(
  Map<String, dynamic> fromNote,
  String href,
  List<Map<String, dynamic>> siblings,
) {
  var path = href.split('#').first.split('?').first.trim();
  if (path.isEmpty) return null;
  try {
    path = Uri.decodeFull(path);
  } catch (_) {
    // keep the raw path on a malformed escape
  }
  // Site builds link to rendered pages: `.html` maps back to the `.md`
  // source.
  if (path.toLowerCase().endsWith('.html')) {
    path = path.substring(0, path.length - 5);
  }

  // 1) Path-based: resolve relative to the source note's repo path.
  final fromPath = fromNote['git_path']?.toString() ?? '';
  if (fromPath.isNotEmpty) {
    String resolved;
    try {
      resolved = Uri(path: fromPath).resolveUri(Uri.parse(path)).path;
    } catch (_) {
      resolved = path;
    }
    resolved = resolved.replaceFirst(RegExp(r'^/+'), '');
    final candidates = <String>{
      resolved,
      '$resolved.md',
      '$resolved.mdx',
      resolved.endsWith('/') ? '${resolved}index.md' : '$resolved/index.md',
    };
    // Site-root-absolute links (`/cv/foundations/filters`) omit the
    // repo's content root (`docs/`); retry with the source note's
    // leading directory prefixed.
    if (path.startsWith('/') && fromPath.contains('/')) {
      final root = fromPath.split('/').first;
      final prefixed = '$root/${path.replaceFirst(RegExp(r'^/+'), '')}';
      candidates.addAll({
        prefixed,
        '$prefixed.md',
        '$prefixed.mdx',
        prefixed.endsWith('/') ? '${prefixed}index.md' : '$prefixed/index.md',
      });
    }
    for (final note in siblings) {
      final gp = note['git_path']?.toString() ?? '';
      if (gp.isNotEmpty && candidates.contains(gp)) return note;
    }
  }

  // 2) Name-based: slugify the last path segment and match note['name'].
  final segments = path.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.isNotEmpty) {
    var last = segments.last;
    last = last.replaceFirst(RegExp(r'\.mdx?$', caseSensitive: false), '');
    final wanted = _slugifyLinkText(last);
    if (wanted.isNotEmpty) {
      for (final note in siblings) {
        if ((note['name']?.toString() ?? '') == wanted) return note;
      }
    }
  }
  return null;
}

String _slugifyLinkText(String input) {
  final lower = input.trim().toLowerCase();
  final dashed = lower.replaceAll(RegExp(r'[^a-z0-9]+'), '-');
  return dashed.replaceAll(RegExp(r'^-+|-+$'), '');
}
