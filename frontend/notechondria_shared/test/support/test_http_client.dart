import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:notechondria_shared/notechondria_shared.dart';

class TestHttpClient with HttpClientInternalsMixin {
  TestHttpClient(this.httpClient);

  @override
  final http.Client httpClient;
  @override
  String get baseUrl => 'https://example.test/api/v1';
  @override
  final ValueNotifier<ApiDebugSnapshot?> debugSnapshot = ValueNotifier(null);
  @override
  final ValueNotifier<List<ApiDebugSnapshot>> debugHistory =
      ValueNotifier(const []);
  @override
  void Function(DebugLogLevel, String, String)? get logger => null;
  @override
  String get httpLogTagPrefix => 'Test';
}
