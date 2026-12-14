import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Web URL strategy using the browser History API. Replaces each
/// app's per-app copy. Resolved at compile time when
/// `dart.library.html` is available.
void browserPushState(String url) {
  web.window.history.pushState(null, '', url);
}

void browserReplaceState(String url) {
  web.window.history.replaceState(null, '', url);
}

void browserRedirect(String url) {
  web.window.location.href = url;
}

/// Hard-reload the page so the browser fetches the newest web bundle.
/// Backs the "Refresh to update" action on the version-update banner.
void browserReload() {
  web.window.location.reload();
}

/// Only this popup, the configured API origin and this launch's state can
/// deliver a one-time receipt. Never relay GitHub codes or access tokens.
void Function()? openPopupInstall({
  required String url,
  required String callbackOrigin,
  required void Function(Map<String, String> params) onInstallation,
}) {
  final state = Uri.parse(url).queryParameters['state'];
  if (state == null || state.isEmpty) return null;
  final popup = web.window.open(url, '_blank',
      'popup=yes,width=720,height=800,resizable=yes,scrollbars=yes');
  if (popup == null) return null;
  late final StreamSubscription<web.MessageEvent> listener;
  late final Timer watch;
  void close() {
    watch.cancel();
    unawaited(listener.cancel());
    popup.close();
  }

  listener = web.window.onMessage.listen((event) {
    if (event.origin != callbackOrigin || event.source != popup) return;
    final payload = event.data.dartify();
    if (payload is! Map ||
        payload['type'] != 'gh-install' ||
        payload['state'] != state) return;
    final id = payload['installation_id'];
    final proof = payload['proof'];
    if (id is! String || proof is! String || proof.isEmpty) return;
    close();
    onInstallation({'installation_id': id, 'proof': proof});
  });
  watch = Timer.periodic(const Duration(seconds: 1), (timer) {
    if (!popup.closed && timer.tick < 900) return;
    close();
    onInstallation(const {});
  });
  return close;
}
