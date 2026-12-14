part of notechondria_frontend;

/// URL fragment → note UUID parser used by the editor's deep-link
/// flow. Accepts any of:
///   - `/notes/<uuid>` (leading slash optional)
///   - `/notes/<uuid>/` (trailing slash)
///   - `/notes/<uuid>?ref=share` (trailing query string)
///   - `notes/<uuid>` (no leading slash at all)
/// The earlier `^/?notes/<uuid>$` anchor blocked trailing slashes
/// and any fragment suffix — share links opened cold from a chat
/// app sometimes landed on the home view instead of the note.
/// 0.1.67 fixed the regex; 0.1.83 promoted this to a top-level
/// function so the parser is unit-testable without mounting the
/// full app.
final RegExp _noteUuidFragmentPattern = RegExp(
  r'/?notes/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})',
  caseSensitive: false,
);

/// Pure parser. Returns the UUID string if [fragment] (the part of
/// a URL after `#`) contains `/notes/<uuid>`, or null otherwise.
/// Does NOT touch `Uri.base` — caller passes the fragment in so
/// tests can drive arbitrary URLs.
String? parseNoteUuidFromFragment(String fragment) {
  final match = _noteUuidFragmentPattern.firstMatch(fragment);
  return match?.group(1);
}

/// Copy only the application path and route. OAuth callbacks and signed
/// query parameters must never be forwarded with a shared note.
String _editorLink(String route) {
  final page = Uri.base;
  final origin =
      page.scheme == 'https' || page.scheme == 'http' ? page.origin : '';
  return '$origin${page.path}#$route';
}

/// Deep-link + session-restore helpers that are editor-specific and
/// thus don't live in `AppShellOAuthMixin` (which covers the generic
/// `launchOAuth` / `handleOAuthCallback` flows shared across apps).
/// `_openNoteByUuid` opens the editor's `_NoteEditorDialog` or
/// `_NoteViewerDialog` based on ownership, and `_restoreSession`
/// revives a persisted `_LocalAppStore` session against
/// `/auth/session/`. Extracted from `app_shell.dart` so that file
/// stays closer to the AGENTS.md §1.5 1000-line ceiling.
extension _AppShellAuthFlowsX on _AppShellState {
  /// Fetch a note by UUID and open it in the viewer/editor.
  Future<void> _openNoteByUuid(String uuid) async {
    final l10n = AppLocalizations.of(context);
    _isLoading = true;
    refreshState();
    try {
      final detail = await widget.client.getNoteByUuid(uuid, token: _token);
      _selectedNote = detail;
      _selectedIndex = 1;
      _isLoading = false;
      refreshState();
      _replaceNoteUrl(uuid);
      // Open the note viewer/editor dialog after the frame renders.
      if (mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          unawaited(_presentNote(detail, edit: _canEdit(detail)));
        });
      }
    } catch (error) {
      final raw =
          redactLogText(error.toString().replaceFirst('Exception: ', ''));
      final lower = raw.toLowerCase();
      // If the note exists but is private to another user, the backend
      // returns 403. Surface a sign-in prompt instead of the raw
      // "Permission denied" string — a cold open of a shared link
      // should tell the user "you need to sign in to view this",
      // not look like a crash.
      // Folder details (503s naming Shared.LocalFolder/permission, for
      // example) are never a private cloud note (design review 3 T2).
      final needsAuth = !inFolderMode &&
          !raw.contains('Shared.LocalFolder') &&
          (lower.contains('permission') ||
              lower.contains('forbidden') ||
              lower.contains('not authenticated') ||
              raw.contains(' 403 ') ||
              raw.contains('403:'));
      if (needsAuth && (_token == null || _token!.isEmpty)) {
        _errorMessage = l10n.privateNoteSignInError;
        if (mounted) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _showPrivateNotePrompt(uuid);
          });
        }
      } else {
        _errorMessage = l10n.noteLoadError(raw);
      }
      _isLoading = false;
      refreshState();
    }
  }

  void _showPrivateNotePrompt(String uuid) {
    final l10n = AppLocalizations.of(context);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.privateNoteTitle),
        content: Text(l10n.privateNoteBody('#/notes/$uuid')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.commonClose),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(context).pop();
              _selectedIndex = 4;
              refreshState();
            },
            child: Text(l10n.privateNoteOpenSettings),
          ),
        ],
      ),
    );
  }

  /// Restores a persisted auth session if one exists. Validates the
  /// token against the backend via `/auth/session/`; if the token is
  /// stale the persisted session is cleared.
  ///
  /// Returns what happened, for the `Editor.Startup/session_restore` log
  /// record (0.1.199). It never contains the token or the profile.
  Future<String> _restoreSession() async {
    _sessionRestoreWarning = null;
    final session = await _LocalAppStore.loadSession();
    if (session == null) return 'no saved session';
    final token = session['token']?.toString() ?? '';
    if (token.isEmpty) return 'no saved session';
    late final Map<String, dynamic> check;
    try {
      check = await widget.client.checkSession(token);
    } catch (error) {
      if (!isSessionRejected(error)) {
        // An outage says nothing about the validity of a saved session.
        // Retry must still be offered when the public endpoints worked.
        final cause = describeRequestFailure(error);
        _sessionRestoreWarning =
            'Saved session could not be restored: Editor.Auth/restore — '
            '$cause. Retry to reconnect.';
        return 'saved session kept: $cause';
      }
      await _LocalAppStore.clearSession();
      return 'saved session cleared: ${describeRequestFailure(error)}';
    }
    if (check['authenticated'] == true) {
      // A later failure loading a course or applying preferences is not a
      // session rejection. Only the validation endpoint can clear this key.
      await applyAuthPayload({...check, 'token': check['token'] ?? token});
      return 'saved session validated';
    }
    await _LocalAppStore.clearSession();
    return 'saved session cleared: backend reported it is not authenticated';
  }
}
