import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../components/debug_log.dart';
import '../local_folder/storage_mode_client.dart' show LocalRoutingClient;
import '../models/api_debug_snapshot.dart';
import '../startup/startup_budget.dart';
import '../startup/startup_log.dart';

/// A startup request at or above this duration logs an `HTTP/slow`
/// warning (0.1.199), so a backend that answers just inside the startup
/// budget is visible in the debug log.
const int _kSlowStartupRequestMs = 3000;

/// Internal HTTP plumbing for each app's `HttpNotechondriaClient`.
/// Owns the four headline helpers from `docs/TODO.md` plus their
/// internal-only dependencies — all byte-identical across editor /
/// planner / portal before this refactor (modulo the log-tag
/// prefix in `_send`).
///
/// What this mixin owns:
///   - `send(method, uri, operation, {requestBytes})` — the request
///     wrapper that emits a DEBUG line on dispatch, an INFO/WARNING
///     line on response (depending on status), and a snapshot on
///     failure. Logs prefixed with `httpLogTagPrefix` so editor
///     emits `Editor.HTTP/...`, planner `Planner.HTTP/...`, etc.
///   - `decode(response, {uri, method})` — JSON decode with
///     HTML-detection, debug-snapshot recording, and 4xx/5xx →
///     `Exception(shapedErrorMessage(...))` reshape.
///   - `headers({token, includeJsonContentType})` — Authorization
///     + Accept + optional Content-Type header builder.
///   - `shapedErrorMessage({...})` — wraps 401/403 errors in the
///     AGENTS.md §1.7 shape so no bare backend error reaches the
///     UI.
///
/// What stays per-app (in `core/http_client_internals.dart`):
///   - `_uri(path)` — small URL constructor, depends on private
///     `_baseUrl` field. Keeping this per-app avoids exposing
///     `_baseUrl` as a getter on every host class.
///   - `_get` / `_post` / `_patch` / `_delete` — verb wrappers
///     that internally call `send(...)` from this mixin. The
///     wrapper bodies are tiny but used at hundreds of call
///     sites; renaming them would churn 600+ lines repo-wide for
///     marginal dedup. Deferred.
///
/// Usage in `HttpNotechondriaClient`:
/// ```dart
/// class HttpNotechondriaClient
///     with HttpClientInternalsMixin
///     implements NotechondriaClient {
///   final http.Client _httpClient;
///   String _baseUrl;
///   void Function(DebugLogLevel, String, String)? _logger;
///
///   @override
///   http.Client get httpClient => _httpClient;
///   @override
///   void Function(DebugLogLevel, String, String)? get logger => _logger;
///   @override
///   String get httpLogTagPrefix => 'Editor';
///   // debugSnapshot + debugHistory are already public ValueNotifier
///   // fields on the class — no override needed.
/// }
/// ```
mixin HttpClientInternalsMixin {
  /// Local gateways proxy the API on the same port. Other hosts and native
  /// apps use the backend chosen at build time.
  static String defaultApiBaseUrl() {
    if (kIsWeb && const {'localhost', '127.0.0.1', '::1'}.contains(Uri.base.host)) {
      return '${Uri.base.origin}/api/v1';
    }
    return const String.fromEnvironment(
      'DEFAULT_API_URL',
      defaultValue: 'https://notechondria.trance-0.com/api/v1',
    );
  }

  /// The shared `http.Client` instance the host uses for outbound
  /// requests. Exposed via getter so the mixin can be on a class
  /// that holds the field privately.
  http.Client get httpClient;

  /// Optional debug-log sink. When non-null, `send` emits one
  /// DEBUG line on request dispatch and one INFO/WARNING line on
  /// response (level depends on status code).
  void Function(DebugLogLevel level, String source, String message)? get logger;

  /// Latest API call snapshot. Updated on every `decode` and on
  /// `send` failure. Each app's `HttpNotechondriaClient` exposes
  /// this as a `final ValueNotifier<ApiDebugSnapshot?>` field
  /// already, so no override is needed for this getter.
  ValueNotifier<ApiDebugSnapshot?> get debugSnapshot;

  /// 32-deep ring of past API call snapshots. Same per-app
  /// public-field pattern as `debugSnapshot`.
  ValueNotifier<List<ApiDebugSnapshot>> get debugHistory;

  String get baseUrl => '';

  /// The three app clients share authenticated JSON routes.
  Future<dynamic> requestJson(
    String method,
    String path,
    String token, {
    Map<String, dynamic>? data,
  }) async {
    final uri = Uri.parse('$baseUrl$path');
    final request = http.Request(method, uri)
      ..headers.addAll(
        headers(token: token, includeJsonContentType: data != null),
      );
    if (data != null) request.body = jsonEncode(data);
    final response = await send(
      method,
      uri,
      () async => http.Response.fromStream(await httpClient.send(request)),
      requestBytes: request.bodyBytes.length,
    );
    return decode(response, uri: uri, method: method);
  }

  /// Per-app log-tag prefix: `'Editor'` / `'Planner'` / `'Portal'`.
  /// Drives the `Editor.HTTP/request` / `Planner.HTTP/response`
  /// / `Portal.HTTP/request_failed` source tags emitted by `send`.
  String get httpLogTagPrefix;

  /// Wraps a backend call so its dispatch + response are logged at
  /// debug level and a debug-snapshot is recorded on failure.
  /// Used as `send('GET', uri, () => httpClient.get(uri, ...))`.
  /// `requestBytes` is shown in the dispatch line for POST/PATCH
  /// payloads so the debug terminal surfaces request size at a
  /// glance.
  ///
  /// Inside a startup pass (`runWithStartupBudget`) the request is
  /// bounded by that pass's [StartupRequestBudget] and fails with a
  /// [BackendStartupTimeout] instead of waiting forever on an
  /// unresponsive server. Use runOutsideStartupBudget for background work.
  /// Outside a pass the request is unbounded, as
  /// before, so long user-initiated calls (uploads, GitHub push) are not
  /// cut off.
  Future<http.Response> send(
    String method,
    Uri uri,
    Future<http.Response> Function() operation, {
    int requestBytes = 0,
  }) async {
    final tag = httpLogTagPrefix;
    final started = DateTime.now();
    logger?.call(
      DebugLogLevel.debug,
      '$tag.HTTP/request',
      'HTTP request sent: $tag.HTTP/request — '
          '$method ${uri.path}'
          '${requestBytes > 0 ? " (${requestBytes}B payload)" : ""}.',
    );
    // Requests answered in the page (local folder mode) are not network
    // calls, so the startup budget does not apply to them; the transport
    // bounds their waits itself (local folder design 2.7, 2.9).
    final Object client = httpClient;
    final local =
        client is LocalRoutingClient && client.routesLocally(method, uri);
    final budget = local ? null : currentStartupBudget;
    try {
      final response = budget == null
          ? await operation()
          : await budget.run('$method ${uri.path}', operation);
      final elapsedMs = DateTime.now().difference(started).inMilliseconds;
      logger?.call(
        _levelForStatus(response.statusCode),
        '$tag.HTTP/response',
        'HTTP response received: $tag.HTTP/response — '
            '$method ${uri.path} → ${response.statusCode} '
            '(${elapsedMs}ms, ${response.bodyBytes.length}B).',
      );
      if (budget != null && elapsedMs >= _kSlowStartupRequestMs) {
        logger?.call(
          DebugLogLevel.warning,
          '$tag.HTTP/slow',
          'HTTP response slow: $tag.HTTP/slow — $method ${uri.path} took '
              '${elapsedMs}ms during startup '
              '(limit ${budget.timeout.inSeconds}s).',
        );
      }
      return response;
    } catch (error) {
      final elapsedMs = DateTime.now().difference(started).inMilliseconds;
      // Host + path only: query strings can carry search terms or
      // tokens, and the cause text is redacted by describeRequestFailure.
      final cause = describeRequestFailure(error);
      logger?.call(
        DebugLogLevel.warning,
        '$tag.HTTP/request_failed',
        'HTTP request failed: $tag.HTTP/request_failed — '
            '$method ${uri.host}${uri.path} after ${elapsedMs}ms: $cause.',
      );
      _recordDebugSnapshot(
        ApiDebugSnapshot(
          recordedAt: DateTime.now(),
          method: method,
          url: _withoutQuery(uri),
          statusCode: 0,
          contentType: '',
          bodyPreview: cause,
          looksLikeHtml: false,
          note: 'Request failed before a response was received.',
        ),
      );
      // Keep the startup timeout intact: its shaped message names the
      // startup pass and is what the backend-unavailable banner parses.
      if (error is BackendStartupTimeout) rethrow;
      // "failed to fetch" is the marker `friendlyError` maps to the
      // network-unreachable message; keep it in the cause.
      throw Exception(
        'Server request failed: $tag.HTTP/request — client failed to '
        'fetch $method ${_withoutQuery(uri)} before a response arrived '
        '($cause).',
      );
    }
  }

  /// Decode a JSON response with HTML-detection. On success,
  /// records a debug snapshot and returns the parsed body. On 4xx
  /// or 5xx, throws `Exception(shapedErrorMessage(...))`. On
  /// non-JSON bodies (often an HTML proxy error page), records a
  /// snapshot with `looksLikeHtml: true` and throws an Exception
  /// with a hint about API_BASE_URL.
  ///
  /// Empty 2xx bodies (e.g. 204 No Content) decode to `{}` so
  /// callers don't have to special-case them.
  Future<dynamic> decode(
    http.Response response, {
    required Uri uri,
    required String method,
  }) async {
    final body = response.body;
    final contentType = response.headers['content-type'] ?? '';
    final trimmed = body.trimLeft();
    final looksLikeHtml = trimmed.startsWith('<!DOCTYPE') ||
        trimmed.startsWith('<html') ||
        trimmed.startsWith('<');
    if (response.body.isEmpty) {
      if (response.statusCode >= 400) {
        // Empty-body errors used to throw without recording a debug
        // snapshot or a §1.7-shaped message — an invisible failure
        // (reported against api-key rotation: "no effective log").
        _recordDebugSnapshot(
          ApiDebugSnapshot(
            recordedAt: DateTime.now(),
            method: method,
            url: _withoutQuery(uri),
            statusCode: response.statusCode,
            contentType: contentType,
            bodyPreview: '',
            looksLikeHtml: false,
            note: 'The error response had an empty body.',
          ),
        );
        throw Exception(
          shapedErrorMessage(
            statusCode: response.statusCode,
            uri: uri,
            method: method,
            data: 'HTTP ${response.statusCode} with an empty response body',
          ),
        );
      }
      return {};
    }
    dynamic data;
    try {
      data = jsonDecode(body);
    } on FormatException {
      _recordDebugSnapshot(
        ApiDebugSnapshot(
          recordedAt: DateTime.now(),
          method: method,
          url: _withoutQuery(uri),
          statusCode: response.statusCode,
          contentType: contentType,
          bodyPreview: _privatePath(uri) ? '' : _previewBody(body),
          looksLikeHtml: looksLikeHtml,
          note: looksLikeHtml
              ? 'The response body looks like HTML, not JSON.'
              : 'The response body is not valid JSON.',
        ),
      );
      final message = _formatDecodeError(
        uri,
        method,
        response,
        contentType,
        looksLikeHtml,
      );
      logger?.call(
        DebugLogLevel.warning,
        '$httpLogTagPrefix.HTTP/response',
        message,
      );
      throw Exception(message);
    }
    _recordDebugSnapshot(
      ApiDebugSnapshot(
        recordedAt: DateTime.now(),
        method: method,
        url: _withoutQuery(uri),
        statusCode: response.statusCode,
        contentType: contentType,
        bodyPreview: _privatePath(uri) ? '' : _previewBody(body),
        looksLikeHtml: looksLikeHtml,
      ),
    );
    if (response.statusCode >= 400) {
      throw Exception(
        shapedErrorMessage(
          statusCode: response.statusCode,
          uri: uri,
          method: method,
          data: data,
        ),
      );
    }
    return data;
  }

  /// Build the standard request headers: always `Accept:
  /// application/json`; optionally `Content-Type: application/json`
  /// (set true for POST/PATCH/PUT bodies); and an `Authorization:`
  /// header whose scheme is picked from the token shape.
  ///
  /// Three token shapes flow through Notechondria's auth chain:
  /// * Casdoor JWTs — base64-encoded, always start with `eyJ`. The
  ///   backend's `CasdoorJWTAuthentication` keyword is `Bearer`.
  /// * Notechondria MCP API keys — `ntc_<sha>`. The backend's
  ///   `ApiKeyAuthentication` keyword is also `Bearer`.
  /// * DRF stock authtoken hex — 40 hex chars, issued by the legacy
  ///   email/password `/auth/login/` (restored in 0.1.111). The
  ///   keyword is `Token`.
  ///
  /// 0.1.117: the prior implementation hard-coded `Token <token>`
  /// for every shape, so JWTs and API keys reached DRF's stock
  /// `TokenAuthentication`, which looked the value up in
  /// `authtoken_token` and 401'd with `Invalid token` — the exact
  /// symptom the user reported in the post-Casdoor sign-in flow.
  Map<String, String> headers({
    String? token,
    bool includeJsonContentType = false,
  }) {
    final out = {'Accept': 'application/json'};
    if (includeJsonContentType) {
      out['Content-Type'] = 'application/json';
    }
    if (token != null && token.isNotEmpty) {
      final scheme = token.startsWith('eyJ') || token.startsWith('ntc_')
          ? 'Bearer'
          : 'Token';
      out['Authorization'] = '$scheme $token';
    }
    return out;
  }

  /// Wraps a backend error response in the AGENTS.md §1.7 shape so
  /// no bare `"Invalid token."` / `"Authentication credentials were
  /// not provided."` ever reaches the UI. Callers already catch the
  /// `Exception` `decode` produces; this only affects the
  /// stringified body.
  ///
  /// * 401 → `"Session rejected: Backend.Auth/<method> <path> — <cause>."`
  /// * 403 → `"Request forbidden: Backend.Auth/<method> <path> — <cause>."`
  /// * Other 4xx/5xx → legacy `_stringifyErrors` body, unchanged.
  ///
  /// Backend-side §1.7 messages contain an em-dash already; those
  /// land verbatim and aren't double-wrapped.
  String shapedErrorMessage({
    required int statusCode,
    required Uri uri,
    required String method,
    required dynamic data,
  }) {
    final raw = _stringifyErrors(data);
    if (raw.contains('—')) return raw;
    final path = uri.path;
    if (statusCode == 401) {
      return 'Session rejected: Backend.Auth/$method $path — $raw';
    }
    if (statusCode == 403) {
      return 'Request forbidden: Backend.Auth/$method $path — $raw';
    }
    return raw;
  }

  // ---- internal-only helpers ------------------------------------
  // Underscored => library-private to `notechondria_shared`, so
  // they're not exposed on the host `HttpNotechondriaClient` and
  // can't be called from per-app code. Internal use by the four
  // public methods above only.

  String _stringifyErrors(dynamic data) {
    if (data is Map<String, dynamic>) {
      if (data['detail'] != null) {
        return data['detail'].toString();
      }
      return data.entries.map((entry) {
        final value = entry.value;
        if (value is List) {
          return '${entry.key}: ${value.join(", ")}';
        }
        return '${entry.key}: $value';
      }).join('\n');
    }
    return data.toString();
  }

  bool _privatePath(Uri uri) => uri.pathSegments.any(
        const {'auth', 'settings', 'bookmarks', 'integrations', 'export'}
            .contains,
      );

  String _previewBody(String body) {
    final compact = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (compact.length <= 240) return compact;
    return '${compact.substring(0, 240)}...';
  }

  /// §1.8 message for a body that is not JSON, typically a proxy's HTML
  /// error page (e.g. a gateway 502) or a static host answering an API
  /// path with index.html. Before 0.1.199 it read "Expected JSON from ...
  /// but received HTML" with no module/process and was never logged.
  String _formatDecodeError(
    Uri uri,
    String method,
    http.Response response,
    String contentType,
    bool looksLikeHtml,
  ) {
    final tag = httpLogTagPrefix;
    final kind = looksLikeHtml ? 'HTML' : 'an invalid body';
    final type = contentType.isEmpty ? 'no content-type' : contentType;
    return 'Server response not usable: $tag.HTTP/response — expected JSON '
        'from $method ${_withoutQuery(uri)} but received $kind '
        '(HTTP ${response.statusCode}, $type, '
        '${response.bodyBytes.length}B); check the API base URL and '
        'backend routing.';
  }

  String _withoutQuery(Uri uri) {
    final text = uri.replace(userInfo: '').toString();
    final cut = text.indexOf(RegExp('[?#]'));
    return cut < 0 ? text : text.substring(0, cut);
  }

  void _recordDebugSnapshot(ApiDebugSnapshot snapshot) {
    debugSnapshot.value = snapshot;
    final next = [snapshot, ...debugHistory.value];
    if (next.length > 32) {
      next.removeRange(32, next.length);
    }
    debugHistory.value = List<ApiDebugSnapshot>.unmodifiable(next);
  }
}

/// DEBUG for 2xx/3xx (happy path), INFO for 4xx (client error,
/// expected traffic like a 401 before login), WARNING for 5xx.
/// Top-level free function rather than a static mixin method so
/// it doesn't pollute the host's static surface — every concrete
/// `HttpNotechondriaClient` subclass would otherwise gain a
/// matching static method via mixin, which is just noise.
DebugLogLevel _levelForStatus(int status) {
  if (status >= 500) return DebugLogLevel.warning;
  if (status >= 400) return DebugLogLevel.info;
  return DebugLogLevel.debug;
}
