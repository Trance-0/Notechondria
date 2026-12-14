import 'dart:convert';

import 'knowledge_library.dart';

String noteTitle(LibraryNote note) => (note['title'] ?? '').toString().trim();

Map _metadata(Object? value) {
  if (value is Map) return value;
  if (value is String && value.startsWith('{')) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is Map) return decoded;
    } on FormatException {
      // Old notes may contain free-form metadata.
    }
  }
  return const {};
}

bool isShortPost(LibraryNote note) =>
    note['format'] == 'post' ||
    note['note_type'] == 'C' ||
    _metadata(note['metadata_json'])['format'] == 'post';

String notePreview(LibraryNote note) {
  final lines = note['preview_lines'];
  var raw = [
    note['excerpt'],
    note['content'],
    note['markdown'],
    note['description'],
    if (lines is List) lines.join(' '),
  ]
      .map((v) => v?.toString().trim() ?? '')
      .firstWhere((text) => text.isNotEmpty, orElse: () => '');
  if (raw.length > 700) raw = raw.substring(0, 700);
  final heading = '# ${noteTitle(note)}';
  if (raw == heading || raw.startsWith('$heading\n')) {
    raw = raw.substring(heading.length).trimLeft();
  }
  return raw
      .replaceAllMapped(RegExp(r'!?\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
      .replaceAll(RegExp(r'<[^>]*>|[*`~]{1,3}|^#{1,6}\s+', multiLine: true), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// Group the loaded notes without writing inferred tags into their source.
/// Prefer explicit subjects. Repeated title words help uncategorized notes.
class NoteTopics {
  final _labels = <String, String>{};
  final _members = <String, Set<String>>{};
  final _byNote = <String, List<String>>{};

  NoteTopics(List<LibraryNote> notes) {
    final inferred = <String, Set<String>>{};
    for (final note in notes) {
      final key = KnowledgeLibrary.keyOf(note);
      final course = note['course'];
      final module = note['module'];
      final tags = note['tags'] ?? _metadata(note['custom_meta'])['tags'];
      final title = noteTitle(note);
      final prefix = RegExp(r'^([^:：|｜]{2,36})[:：|｜]').firstMatch(title);
      final source = '$title ${notePreview(note)}';
      for (final candidate in [
        module is Map ? module['title'] ?? module['name'] : module,
        if (course is Map) course['title'],
        if (tags is List) ...tags,
        if (tags is String) ...tags.split(RegExp(r'[,，;]')),
        if (prefix != null) prefix[1],
        ..._hashtag.allMatches(source).map((match) => match[1]),
      ]) {
        if (candidate is! String) continue;
        final label = candidate.trim();
        if (label.isNotEmpty) _add(label, key);
      }
      for (final match in _word.allMatches(title).take(8)) {
        final word = match[0]!;
        final normalized = word.toLowerCase();
        if (_skip.contains(normalized)) continue;
        _labels.putIfAbsent(normalized, () => word);
        (inferred[normalized] ??= {}).add(key);
      }
    }
    for (final entry in inferred.entries) {
      if (entry.value.length < 2) continue;
      for (final key in entry.value) {
        _add(_labels[entry.key]!, key);
      }
    }
  }

  static final _hashtag = RegExp(
    r'(?:^|\s)[#＃]([\p{L}\p{N}_-]{1,40})',
    unicode: true,
  );
  static final _word = RegExp(r'[\p{L}]{4,30}', unicode: true);
  static const _skip = {
    'from',
    'with',
    'note',
    'notes',
    'this',
    'that',
    'about',
    'your',
    'what',
    'when',
    'into',
    'have',
    'untitled',
    'part',
  };

  void _add(String label, String key) {
    final name = _labels.putIfAbsent(label.toLowerCase(), () => label);
    if ((_members[name] ??= {}).add(key)) {
      (_byNote[key] ??= []).add(name);
    }
  }

  late final List<String> labels = _members.keys.toList()
    ..sort((a, b) {
      final popularity = count(b).compareTo(count(a));
      return popularity == 0 ? a.compareTo(b) : popularity;
    });

  int count(String label) => _members[label]?.length ?? 0;
  List<String> forNote(LibraryNote note) =>
      _byNote[KnowledgeLibrary.keyOf(note)] ?? const [];
}
