import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'change_channel.dart';
import 'js_bindings_web.dart';

/// [FolderChangeChannel] over `BroadcastChannel`. Messages travel as JSON
/// text, so no structured clone of Dart objects is involved. The `message`
/// listener is a void listener bound with the captured zone's guarded
/// wrapper (main 2.5): a throwing listener reaches `runGuardedApp`'s
/// handler, and a refresh it starts never runs inside a startup budget.
class WebFolderChangeChannel implements FolderChangeChannel {
  WebFolderChangeChannel(Zone zone)
      : _channel = web.BroadcastChannel(kFolderChangeChannelName) {
    _channel.onmessage = bindListener<web.MessageEvent>(zone, (event) {
      final data = event.data;
      if (data == null || !data.isA<JSString>()) return;
      final Object? decoded;
      try {
        decoded = jsonDecode((data as JSString).toDart);
      } on FormatException {
        return;
      }
      if (decoded is Map) {
        _messages.add(Map<String, Object?>.from(decoded));
      }
    }).toJS;
  }

  final web.BroadcastChannel _channel;
  final StreamController<Map<String, Object?>> _messages =
      StreamController<Map<String, Object?>>.broadcast(sync: true);

  @override
  void post(Map<String, Object?> message) =>
      _channel.postMessage(jsonEncode(message).toJS);

  @override
  Stream<Map<String, Object?>> get messages => _messages.stream;

  @override
  void close() {
    _channel.close();
    _messages.close();
  }
}

extension type _Change._(JSObject _) implements JSObject {
  external String get type;
  external JSArray<JSString>? get relativePathComponents;
  external JSArray<JSString>? get relativePathMovedFrom;
}

extension type _ObserveOptions._(JSObject _) implements JSObject {
  external factory _ObserveOptions({required bool recursive});
}

/// The observer is optional. Focus/visibility remain available if the
/// browser lacks recursive observation or declines the request.
void Function() watchBrowserFolder(web.FileSystemDirectoryHandle root,
    Zone zone, void Function() focus, void Function(Set<String>?) changes) {
  final resume = bindListener<web.Event>(zone, (_) {
    if (!web.document.hidden) focus();
  }).toJS;
  web.window.addEventListener('focus', resume);
  web.document.addEventListener('visibilitychange', resume);
  FileSystemObserver? observer;
  var closed = false;
  if (hasFileSystemObserver) {
    final receive = bindListener<JSArray<_Change>>(zone, (records) {
      if (closed) return;
      final paths = <String>{};
      for (final record in records.toDart) {
        if (record.type == 'unknown' ||
            record.type == 'errored' ||
            record.relativePathComponents == null) {
          changes(null);
          return;
        }
        for (final parts in [
          record.relativePathComponents,
          record.relativePathMovedFrom
        ]) {
          if (parts != null && parts.toDart.isNotEmpty) {
            paths.add(parts.toDart.map((segment) => segment.toDart).join('/'));
          }
        }
      }
      if (paths.isNotEmpty) changes(paths);
    }).toJS;
    unawaited(() async {
      try {
        final watching = observer = FileSystemObserver(receive);
        await watching.observe(root, _ObserveOptions(recursive: true)).toDart;
        if (closed) watching.disconnect();
      } catch (_) {
        observer?.disconnect();
        observer = null;
      }
    }());
  }
  return () {
    closed = true;
    observer?.disconnect();
    web.window.removeEventListener('focus', resume);
    web.document.removeEventListener('visibilitychange', resume);
  };
}
