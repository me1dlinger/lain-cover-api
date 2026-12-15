import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:shelf/shelf.dart';

import 'package:lain_cover_api/app.dart';
import 'package:lain_cover_api/app_config.dart';
import 'package:lain_cover_api/service/cover_service.dart';
import 'package:lain_cover_api/service/cover_store.dart';
import 'package:lain_cover_api/shared/api_key_auth.dart';
import 'package:lain_cover_api/shared/rate_limiter.dart';
import 'package:lain_cover_api/shared/request_log.dart';

const testKey = 'test-key';

/// A started API plus its temporary data directory.
class TestApi {
  TestApi(this.api, this.config, this.directory);

  final LainCoverApi api;
  final AppConfig config;
  final Directory directory;

  Handler get handler => api.handler;

  static Future<TestApi> create({
    String apiKey = testKey,
    int rateLimit = 600,
    int maxUploadBytes = 5 * 1024 * 1024,
    int maxBytes = 2 * 1024 * 1024 * 1024,
  }) async {
    final directory = await Directory.systemTemp.createTemp('lain-cover-test-');
    final config = AppConfig(
      dataDir: directory.path,
      apiKey: apiKey,
      rateLimit: rateLimit,
      maxUploadBytes: maxUploadBytes,
      maxBytes: maxBytes,
      logRetentionDays: 30,
    );
    final store = CoverStore(directory: directory);
    await store.open();
    final logs = RequestLogStore(
      file: File('${directory.path}/request_logs.sqlite'),
      retentionDays: 30,
    );
    await logs.open();
    final service = CoverService(store: store, config: config);
    final api = LainCoverApi(
      config: config,
      store: store,
      service: service,
      logs: logs,
      auth: ApiKeyAuth(key: apiKey, cookiePrefix: 'lain_cover'),
      limiter: RateLimiter(limit: rateLimit),
    );
    return TestApi(api, config, directory);
  }

  Future<void> dispose() async {
    await api.dispose();
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // A failed cleanup must not mask a test result.
    }
  }
}

Uri uri(String path, [Map<String, String>? query]) =>
    Uri.parse('http://localhost:8387$path').replace(queryParameters: query);

Request get(String path, {Map<String, String>? query, Map<String, String>? headers}) =>
    Request('GET', uri(path, query), headers: headers);

Request apiGet(
  String path,
  String key, {
  Map<String, String>? query,
}) =>
    get(path, query: query, headers: {'x-api-key': key});

Future<Map<String, dynamic>> decode(Response response) async {
  final body = await response.readAsString();
  return jsonDecode(body) as Map<String, dynamic>;
}

/// Returns the individual `Set-Cookie` values of a response.
List<String> setCookies(Response response) {
  final all = response.headersAll['set-cookie'];
  if (all != null) {
    return all;
  }
  final single = response.headers['set-cookie'];
  if (single == null) {
    return const [];
  }
  return single
      .split(RegExp(r',(?=[A-Za-z0-9_-]+=)'))
      .map((part) => part.trim())
      .toList();
}

String cookiePair(String setCookie) => setCookie.split(';').first.trim();

/// Logs in over the JSON endpoint and returns the `Cookie` request header.
Future<String> loginCookie(TestApi ctx, {String key = testKey}) async {
  final response = await ctx.handler(
    Request(
      'POST',
      uri('/api/auth/login'),
      body: jsonEncode({'key': key, 'remember': true}),
      headers: {'content-type': 'application/json'},
    ),
  );
  if (response.statusCode != 200) {
    throw StateError('login failed: ${response.statusCode}');
  }
  final cookies = setCookies(response);
  final session = cookies.firstWhere(
    (cookie) => cookie.startsWith('lain_cover_session='),
  );
  return cookiePair(session);
}

Uint8List pngImage({int width = 600, int height = 400}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(24, 32, 48));
  img.fillRect(
    image,
    x1: width ~/ 8,
    y1: height ~/ 8,
    x2: width - width ~/ 8,
    y2: height - height ~/ 8,
    color: img.ColorRgb8(70, 140, 210),
  );
  return Uint8List.fromList(img.encodePng(image));
}

Uint8List jpegImage({int width = 480, int height = 480}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(90, 60, 40));
  img.fillCircle(
    image,
    x: width ~/ 2,
    y: height ~/ 2,
    radius: width ~/ 4,
    color: img.ColorRgb8(220, 180, 90),
  );
  return Uint8List.fromList(img.encodeJpg(image));
}
