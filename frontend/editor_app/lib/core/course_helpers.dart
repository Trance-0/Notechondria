part of notechondria_frontend;

extension _AppShellCourseHelpersX on _AppShellState {
  List<Map<String, dynamic>> _localNotesForCourse(Map<String, dynamic> course) {
    final localId = (course['id'] as num?)?.toInt();
    final syncedId = (course['synced_course_id'] as num?)?.toInt();
    return _localDrafts
        .where((draft) {
          final courseId = _draftCourseId(draft);
          return courseId == localId ||
              (syncedId != null && courseId == syncedId);
        })
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false);
  }
}
