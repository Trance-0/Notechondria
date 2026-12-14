import 'dart:convert';

import 'local_attachment_store.dart';

/// Device URLs do not work in another browser. Resolve them only when
/// exporting, and let the existing v1 writer place the bytes in the ZIP.
Future<List<Map<String, dynamic>>> archiveDraftsWithAttachments(
  List<Map<String, dynamic>> drafts,
) async {
  final result = <Map<String, dynamic>>[];
  for (final draft in drafts) {
    final raw = draft['metadata_json'];
    if (raw is! String || !raw.contains('queued_attachments')) {
      result.add(draft);
      continue;
    }
    final metadata = jsonDecode(raw);
    final queue = metadata is Map ? metadata['queued_attachments'] : null;
    if (queue is List) {
      for (final row in queue.whereType<Map>()) {
        final url = row['local_url'];
        if (url is! String || !url.startsWith('local://')) continue;
        final store = await LocalAttachmentStore.open();
        row['bytes_base64'] = base64Encode(await store.getBytes(localUrl: url));
      }
    }
    result.add({...draft, 'metadata_json': jsonEncode(metadata)});
  }
  return result;
}

/// Restore attachment bytes on every confirmed import, independently of
/// the once-per-browser migration marker.
Future<List<Map<String, dynamic>>> restoreArchiveDrafts(
  List<Map<String, dynamic>> drafts,
) async {
  if (!drafts.any((draft) =>
      draft['metadata_json']?.toString().contains('bytes_base64') == true)) {
    return drafts;
  }
  final store = await LocalAttachmentStore.open();
  return store.migrateBase64Drafts(drafts);
}
