import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../components/copyable_feedback.dart';

import '../http/http_client_internals_mixin.dart';
import '../l10n/app_localizations.dart';
import '../local_folder/folder_archive_bridge.dart' show saveKnowledgeFile;

/// Link an installed repository to one owned course. A binding alone
/// never enables writes to GitHub.
class GithubCourseSync extends StatefulWidget {
  const GithubCourseSync({
    super.key,
    required this.client,
    required this.token,
    required this.courses,
    required this.reload,
  });
  final HttpClientInternalsMixin client;
  final String token;
  final Future<void> Function() reload;
  final List<Map<String, dynamic>> courses;

  @override
  State<GithubCourseSync> createState() => _GithubCourseSyncState();
}

class _GithubCourseSyncState extends State<GithubCourseSync> {
  final _repos = <String, String>{};
  bool _busy = false;
  bool _loaded = false;
  int? _selected;
  late final _base = widget.client.baseUrl;
  late final _owned = {
    for (final course in widget.courses)
      if (course['git'] is Map && course['id'] is int)
        course['id'] as int: Map<String, dynamic>.of(course),
  };

  Map _git(int id) => _owned[id]!['git'] as Map;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || widget.client.baseUrl != _base) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted)
        showCopyableSnackBar(
            context, AppLocalizations.of(context).courseSyncFailure,
            isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<dynamic> _request(String method, String path,
      [Map<String, dynamic>? data]) {
    if (widget.client.baseUrl != _base) throw StateError('Server changed');
    return widget.client
        .requestJson(method, path, widget.token, data: data)
        .timeout(const Duration(seconds: 90));
  }

  Future<void> _load() => _run(() async {
        final data = await _request('GET', '/integrations/github/repos/');
        _repos.clear();
        for (final row in data['repositories'] as List) {
          _repos[row['full_name'] as String] = row['default_branch'] ?? 'main';
        }
        _loaded = true;
      });

  Future<void> _create() async {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    var name = '';
    final result = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
                scrollable: true,
                title: Text(l.courseFilesCreate),
                content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        autofocus: true,
                        maxLength: 120,
                        decoration:
                            InputDecoration(labelText: l.courseFilesName),
                        onChanged: (value) => update(() => name = value.trim()),
                      ),
                      Text(l.courseFilesVisibility),
                      const SizedBox(height: 12),
                      const Text(
                          'notechondria.course.yaml\nnotes/basics/index.md\nnotes/basics/first-note.md'),
                    ]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(l.commonCancel)),
                  FilledButton(
                      onPressed: name.isEmpty
                          ? null
                          : () => Navigator.pop(context, name),
                      child: Text(l.commonCreate)),
                ],
              )),
    );
    if (result == null || !mounted) return;
    await _run(() async {
      final course = await _request('POST', '/courses/', {
        'title': result,
        'from_template': true,
        'template_locale': locale == 'zh' ? 'zh' : 'en',
      });
      _selected = course['id'] as int;
      _owned[_selected!] = Map<String, dynamic>.from(course);
      await widget.reload();
    });
  }

  Future<void> _export(int id) => _run(() async {
        final name = 'course-$id.zip';
        final data = await _request('GET', '/courses/$id/export/');
        final zip = Archive();
        for (final file in (data['files'] as Map).entries) {
          final bytes = utf8.encode(file.value as String);
          zip.addFile(ArchiveFile(file.key as String, bytes.length, bytes));
        }
        final bytes = Uint8List.fromList(ZipEncoder().encode(zip)!);
        await saveKnowledgeFile(bytes, name, 'application/zip',
            const XTypeGroup(label: 'ZIP', extensions: ['zip']));
      });

  Future<void> _preview(int id) => _run(() async {
        final path = '/courses/$id/git/import/';
        final result = await _request('GET', path);
        if (!mounted) return;
        final l = AppLocalizations.of(context);
        final changed = result['created'] != 0 || result['updated'] != 0;
        final proceed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l.courseSyncPreview),
            scrollable: true,
            content:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text("${result['repo']} @ ${result['branch']}"),
              Text((result['sections'] as List).join(' · ')),
              const SizedBox(height: 12),
              Text("${l.courseSyncCreated}  ${result['created']}"),
              Text("${l.courseSyncUpdated}  ${result['updated']}"),
              const SizedBox(height: 12),
              Text(changed ? l.courseSyncChanges : l.courseSyncNoChanges),
            ]),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(l.commonClose)),
              if (changed)
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(l.courseSyncImport)),
            ],
          ),
        );
        if (proceed != true || !mounted) return;
        await _request('POST', path, {'revision': result['revision']});
        if (mounted) showCopyableSnackBar(context, l.courseSyncDone);
        await widget.reload();
      });

  Future<void> _edit(String repo, int? bound) async {
    final l = AppLocalizations.of(context);
    final git = bound == null ? const {} : _git(bound);
    int? id = bound ??
        (_selected != null && _git(_selected!)['is_bound'] != true
            ? _selected
            : null);
    int? delay = git['sync_timeout_minutes'] as int? ?? 15;
    var enabled = git['sync_enabled'] == true;
    final choices = _owned.keys.where(
      (key) => _git(key)['is_bound'] != true || key == bound,
    );
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(repo),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (choices.isEmpty)
                Text(l.courseSyncRebind)
              else ...[
                DropdownButtonFormField<int>(
                  isExpanded: true,
                  initialValue: id,
                  decoration: InputDecoration(labelText: l.courseSyncChoose),
                  items: [
                    for (final key in choices)
                      DropdownMenuItem(
                        value: key,
                        child: Text(
                          '${_owned[key]!['title']}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: bound == null
                      ? (value) => update(() => id = value)
                      : null,
                ),
                Text("$repo @ ${git['branch'] ?? _repos[repo]}"),
                if (bound == null)
                  Text(l.courseFilesReadOnly)
                else ...[
                  TextFormField(
                    initialValue: '$delay',
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: l.courseSyncDelay,
                      errorText: delay == null ? l.courseSyncInvalid : null,
                    ),
                    onChanged: (value) => update(() {
                      final n = int.tryParse(value);
                      delay = n != null && n >= 1 && n <= 1440 ? n : null;
                    }),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l.courseSyncEnabled),
                    value: enabled,
                    onChanged: (value) => update(() => enabled = value),
                  ),
                  Text(l.courseSyncWarning),
                ],
              ],
            ],
          ),
          actions: [
            if (bound != null)
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(l.courseSyncUnlink),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l.commonCancel),
            ),
            FilledButton(
              onPressed: id != null && delay != null
                  ? () => Navigator.pop(context, true)
                  : null,
              child: Text(l.commonSave),
            ),
          ],
        ),
      ),
    );
    if (save == null || !mounted) return;
    await _run(() async {
      final result = await _request(
        save ? 'PUT' : 'DELETE',
        '/courses/$id/git/',
        save
            ? {
                'repo': repo,
                'branch': git['branch'] ?? _repos[repo],
                'sync_timeout_minutes': delay,
                'sync_enabled': enabled,
              }
            : null,
      );
      _owned[id]!['git'] = result;
      _selected = id;
      await widget.reload();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final selected = _selected ?? _owned.keys.firstOrNull;
    final bindings = {
      for (final id in _owned.keys)
        if (_git(id)['is_bound'] == true)
          _git(id)['repo'].toString().toLowerCase(): id,
    };
    return Card(
        child: ExpansionTile(
      title: Text(l.courseFilesTitle),
      subtitle: Text(l.courseSyncHelp),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l.courseFilesIntro),
        Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: _busy ? null : _create,
              icon: const Icon(Icons.post_add),
              label: Text(l.courseFilesCreate),
            )),
        if (selected != null) ...[
          DropdownButtonFormField<int>(
            key: ValueKey(selected),
            initialValue: selected,
            isExpanded: true,
            decoration: InputDecoration(labelText: l.courseSyncChoose),
            items: [
              for (final entry in _owned.entries)
                DropdownMenuItem(
                    value: entry.key,
                    child: Text('${entry.value['title']}',
                        overflow: TextOverflow.ellipsis))
            ],
            onChanged: _busy ? null : (id) => setState(() => _selected = id),
          ),
          const SizedBox(height: 16),
          Text(l.courseFilesExport),
          const SizedBox(height: 8),
          Text(l.courseFilesCaution,
              style: Theme.of(context).textTheme.bodySmall),
          Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: _busy ? null : () => _export(selected),
                icon: const Icon(Icons.download),
                label: Text(l.courseFilesDownload),
              )),
          const Divider(),
          Text(l.courseFilesConnect),
          if (_git(selected)['is_bound'] == true) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                  "${_git(selected)['repo']} @ ${_git(selected)['branch']}"),
              trailing: const Icon(Icons.settings_outlined),
              onTap:
                  _busy ? null : () => _edit(_git(selected)['repo'], selected),
            ),
            FilledButton.tonal(
                onPressed: _busy ? null : () => _preview(selected),
                child: Text(l.courseSyncPreview)),
          ],
          TextButton(
              onPressed: _busy ? null : _load, child: Text(l.courseSyncList)),
          if (_loaded && _repos.isEmpty) Text(l.courseSyncEmpty),
          for (final repo in _repos.keys)
            Builder(builder: (context) {
              final id = bindings[repo.toLowerCase()];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(repo),
                subtitle: id == null ? null : Text('${_owned[id]!['title']}'),
                trailing: Icon(id == null ? Icons.add_link : Icons.link),
                onTap: _busy ? null : () => _edit(repo, id),
              );
            }),
        ],
        if (_busy && ModalRoute.isCurrentOf(context) != false)
          const LinearProgressIndicator(),
      ],
    ));
  }
}
