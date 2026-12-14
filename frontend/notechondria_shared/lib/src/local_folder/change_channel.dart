import 'dart:async';

// Cross-tab messages contain paths, never note content or folder handles.

/// `BroadcastChannel` name shared by every app tab of the origin.
const String kFolderChangeChannelName = 'notechondria.local_folder.changes';

/// `op` values shared by all app tabs.
const String kChangeOpConnect = 'connect';
const String kChangeOpDisconnect = 'disconnect';
const String kChangeOpSwitch = 'switch';
const String kChangeOpWrite = 'write';

/// A message is a JSON-compatible map with at least `op`, plus `folder_id`
/// and `folder_name` for connect and switch.
abstract class FolderChangeChannel {
  void post(Map<String, Object?> message);

  /// Messages from other tabs (never this tab's own posts).
  Stream<Map<String, Object?>> get messages;

  void close();
}

/// Used where no channel exists (native builds).
class NoopFolderChangeChannel implements FolderChangeChannel {
  @override
  void post(Map<String, Object?> message) {}

  @override
  Stream<Map<String, Object?>> get messages =>
      const Stream<Map<String, Object?>>.empty();

  @override
  void close() {}
}

/// A browser folder can additionally report changes by outside programs.
/// A null path set means the observer lost events and needs a full scan.
abstract interface class FolderWatchSource {
  void Function() watch(
      Zone zone, void Function() focus, void Function(Set<String>?) changes);
}

/// Coalesces bursts from other tabs / disk without postponing the first
/// refresh indefinitely. Lives in the app zone, outside startup deadlines.
class FolderChangeQueue {
  FolderChangeQueue(this.zone, this._refresh);
  final Zone zone;
  final Future<void> Function(Set<String>? paths,
      {required bool fromTab, required bool scan}) _refresh;
  final _paths = <String>{};
  Timer? _timer;
  bool _full = false;
  bool _fromTab = false;
  bool _scan = false;

  void add(Set<String>? paths, {bool fromTab = false}) {
    if (paths == null) {
      _full = true;
    } else {
      _paths.addAll(paths);
    }
    _fromTab |= fromTab;
    _scan |= !fromTab;
    _timer ??= zone.run(() => Timer(const Duration(seconds: 1), () {
          final pending = _full ? null : Set<String>.of(_paths);
          final fromTab = _fromTab;
          final scan = _scan;
          clear();
          unawaited(_refresh(pending, fromTab: fromTab, scan: scan));
        }));
  }

  void clear() {
    _timer?.cancel();
    _timer = null;
    _full = false;
    _fromTab = false;
    _scan = false;
    _paths.clear();
  }
}
