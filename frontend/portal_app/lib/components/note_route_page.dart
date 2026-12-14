part of notechondria_frontend;

/// A shared link waits for the underlying shell to restore its account or
/// open its folder. A note opened from a card may already have its body.
class _NoteRoutePage extends StatefulWidget {
  const _NoteRoutePage({
    required this.shell,
    required this.noteUuid,
    this.preloaded,
    this.localFolder,
  });

  final _AppShellState? Function() shell;
  final String noteUuid;
  final Map<String, dynamic>? preloaded;
  final LocalFolderController? localFolder;

  @override
  State<_NoteRoutePage> createState() => _NoteRoutePageState();
}

class _NoteRoutePageState extends State<_NoteRoutePage> {
  Map<String, dynamic>? _note;
  String? _error;
  bool _loading = false;
  late final bool _fromFolder;
  bool _disconnected = false;

  @override
  void initState() {
    super.initState();
    _fromFolder = widget.localFolder?.storageMode == StorageMode.folder;
    widget.localFolder?.addListener(_onFolderChanged);
    _note = widget.preloaded;
    if (_note == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
  }

  @override
  void dispose() {
    widget.localFolder?.removeListener(_onFolderChanged);
    super.dispose();
  }

  void _onFolderChanged() {
    if (!mounted || !_fromFolder) return;
    final folder = widget.localFolder!;
    if (folder.state == LocalFolderState.disconnected) {
      _disconnected = true;
      _note = null;
      _error = LocalFolderMessages.folderDisconnected(folder.folderName);
    } else if (_note == null && folder.state == LocalFolderState.active) {
      unawaited(_load());
    }
    setState(() {});
  }

  Future<void> _load() async {
    if (!mounted || _loading || _disconnected) return;
    final shell = widget.shell();
    if (shell == null) return;
    _loading = true;
    try {
      await shell._readerReady.future;
      await shell._folderSession.opening?.future;
      if (!mounted || _disconnected || !shell.mounted || shell._folderPending) {
        return;
      }
      final detail = await shell.widget.client
          .getNoteDetailByUuid(widget.noteUuid, token: shell.token)
          .timeout(kBackendStartupTimeout);
      if (!mounted || _disconnected || !shell.mounted) return;
      setState(() {
        _note = detail;
        _error = null;
      });
    } catch (error) {
      if (!mounted || _disconnected) return;
      setState(() {
        _error =
            'Note not opened: Portal.UI/open_note — ${describeRequestFailure(error)}.';
      });
    } finally {
      _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final shell = widget.shell();
    final note = _note;
    if (shell != null && note != null) {
      return shell._noteReader(note, onEdited: (updated) {
        if (mounted) setState(() => _note = updated);
      });
    }
    final folder = widget.localFolder;
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(leading: const BackButton()),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: folder != null && shell != null && shell._folderPending
                ? LocalFolderReconnectView(
                    controller: folder,
                    onUseBrowserLocal: () async {
                      await shell.disconnectFolder();
                      if (context.mounted) Navigator.pop(context);
                    },
                  )
                : _error == null
                    ? const CircularProgressIndicator()
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SelectableText(_error!, textAlign: TextAlign.center),
                          if (!_disconnected)
                            TextButton(
                              onPressed: () {
                                setState(() => _error = null);
                                unawaited(_load());
                              },
                              child: Text(l10n.commonRetry),
                            ),
                        ],
                      ),
          ),
        ),
      ),
    );
  }
}
