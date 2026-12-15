import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';

import '../app_config.dart';
import '../service/cover_service.dart';
import '../shared/api_key_auth.dart';
import '../shared/rate_limiter.dart';
import '../shared/request_log.dart';
import '../shared/response.dart' as kit;

/// HTTP layer for the JSON API, the console feeds and the auth endpoints.
///
/// Success responses under `/api/v1` use the flat shapes from the protocol
/// document. Errors carry both the documented `{ok, error}` object and the
/// kit's `code`/`msg` fields, so clients written against either convention can
/// read them.
class CoverHandlers {
  CoverHandlers({
    required this.config,
    required this.service,
    required this.auth,
    required this.limiter,
    required this.logs,
  });

  final AppConfig config;
  final CoverService service;
  final ApiKeyAuth auth;
  final RateLimiter limiter;
  final RequestLogStore logs;

  static final RegExp _hashPattern = RegExp(r'^[0-9a-f]{64}$');
  static final RegExp _imageFilePattern = RegExp(
    r'^([0-9a-f]{64})\.(jpg|jpeg|png|webp)$',
  );

  // ------------------------------------------------------------------ health

  Response health(Request request) =>
      kit.jsonResponse(service.health(), status: 200);

  // -------------------------------------------------------------- API v1

  Response lookup(Request request) {
    final gate = _apiGate(request);
    if (gate != null) {
      return gate;
    }
    try {
      final result = service.lookup(
        artist: kit.param(request, 'artist') ?? '',
        album: kit.param(request, 'album') ?? '',
        size: kit.param(request, 'size'),
        baseUrl: baseUrlFor(request),
      );
      if (result == null) {
        return kit.jsonResponse({'ok': true, 'hit': false}, status: 404);
      }
      return kit.jsonResponse({
        'ok': true,
        'hit': true,
        'hash': result.record.hash,
        'url': result.url,
        'size': result.size.json,
        'width': result.record.width,
        'height': result.record.height,
        'updatedAt': result.record.updatedAt.toIso8601String(),
      }, status: 200);
    } on CoverException catch (e) {
      return apiError(e);
    }
  }

  Future<Response> upload(Request request) async {
    final gate = _apiGate(request);
    if (gate != null) {
      return gate;
    }
    final declared = request.headers['content-type'] ?? '';
    final mime = declared.split(';').first.trim().toLowerCase();
    if (!const {'image/jpeg', 'image/png', 'image/webp'}.contains(mime)) {
      return apiError(CoverException.invalidImage());
    }
    final declaredLength = int.tryParse(
      request.headers['content-length'] ?? '',
    );
    if (declaredLength != null && declaredLength > config.maxUploadBytes) {
      return apiError(CoverException.tooLarge(config.maxUploadBytes));
    }
    Uint8List bytes;
    try {
      bytes = await _readBounded(request, config.maxUploadBytes);
    } on _BodyTooLarge {
      return apiError(CoverException.tooLarge(config.maxUploadBytes));
    } catch (_) {
      return apiError(CoverException.decodeFailed('body could not be read'));
    }
    try {
      final result = await service.upload(
        artist: kit.param(request, 'artist') ?? '',
        album: kit.param(request, 'album') ?? '',
        force: kit.boolParam(request, 'force', fallback: false),
        bytes: bytes,
        contentType: mime,
        baseUrl: baseUrlFor(request),
        size: kit.param(request, 'size'),
      );
      if (result.created) {
        return kit.jsonResponse({
          'ok': true,
          'hit': false,
          'hash': result.record.hash,
          'url': result.url,
          'width': result.record.width,
          'height': result.record.height,
        }, status: 201);
      }
      return kit.jsonResponse({
        'ok': true,
        'hit': true,
        'hash': result.record.hash,
        'url': result.url,
      }, status: 200);
    } on CoverException catch (e) {
      return apiError(e);
    }
  }

  Future<Response> image(Request request, String file) async {
    final match = _imageFilePattern.firstMatch(file);
    if (match == null) {
      return apiError(CoverException.notFound());
    }
    final hash = match.group(1)!;
    final extension = match.group(2)! == 'jpeg' ? 'jpg' : match.group(2)!;
    try {
      final resolved = service.resolveImage(
        hash: hash,
        extension: extension,
        size: kit.param(request, 'size'),
      );
      if (resolved == null) {
        return apiError(CoverException.notFound());
      }
      final cache = 'public, max-age=31536000, immutable';
      final ifNoneMatch = request.headers['if-none-match']?.trim();
      if (ifNoneMatch != null && _etagMatches(ifNoneMatch, resolved.etag)) {
        return Response(304, headers: {
          'etag': resolved.etag,
          'cache-control': cache,
        });
      }
      final fileHandle = File(resolved.path);
      final length = await fileHandle.length();
      return Response.ok(
        fileHandle.openRead(),
        headers: {
          'content-type': resolved.contentType,
          'content-length': '$length',
          'cache-control': cache,
          'etag': resolved.etag,
          'access-control-allow-origin': '*',
        },
      );
    } on CoverException catch (e) {
      return apiError(e);
    }
  }

  Response deleteCover(Request request, String hash) {
    final gate = _apiGate(request);
    if (gate != null) {
      return gate;
    }
    if (!_hashPattern.hasMatch(hash)) {
      return apiError(CoverException.notFound());
    }
    if (!service.deleteCover(hash)) {
      return apiError(CoverException.notFound());
    }
    return kit.jsonResponse({'ok': true}, status: 200);
  }

  Response stats(Request request) {
    final gate = _apiGate(request);
    if (gate != null) {
      return gate;
    }
    return kit.jsonResponse(service.stats(), status: 200);
  }

  // ------------------------------------------------------------- console API

  Response consoleCovers(Request request) {
    final gate = _apiGate(request);
    if (gate != null) {
      return gate;
    }
    final hash = kit.param(request, 'hash');
    final artistTag = _tagParam(request, 'artistTag', 'artist');
    final albumTag = _tagParam(request, 'albumTag', 'album');
    final limit = kit.intParam(
      request,
      'limit',
      fallback: 60,
      min: 1,
      max: 200,
    );
    final offset = kit.intParam(
      request,
      'offset',
      fallback: 0,
      min: 0,
      max: 1 << 30,
    );
    final baseUrl = baseUrlFor(request);
    final images = service.listImages(
      hash: hash,
      artistTag: artistTag,
      albumTag: albumTag,
      limit: limit,
      offset: offset,
    );
    final total = service.countImages(
      hash: hash,
      artistTag: artistTag,
      albumTag: albumTag,
    );
    final items = images
        .map(
          (image) => {
            'hash': image.hash,
            'width': image.width,
            'height': image.height,
            'bytes': image.bytes,
            'hits': image.hits,
            'keys': image.keys,
            'artists': [
              for (final label in service.artistsFor(image.hash))
                label.toJson(),
            ],
            'albums': [
              for (final label in service.albumsFor(image.hash)) label.toJson(),
            ],
            'createdAt': image.createdAt.toIso8601String(),
            'updatedAt': image.updatedAt.toIso8601String(),
            'usedAt': image.usedAt.toIso8601String(),
            'urls': {
              'original': _coverUrl(
                baseUrl,
                image.hash,
                'original',
                image.originalExt,
              ),
              for (final size in config.thumbSizes)
                '$size': _coverUrl(baseUrl, image.hash, '$size', null),
            },
          },
        )
        .toList();
    return kit.jsonResponse(
      kit.envelope({
        'items': items,
        'total': total,
        'limit': limit,
        'offset': offset,
      }),
      status: 200,
    );
  }

  /// Accepts either a 64-hex tag or plain text for a console filter.
  String? _tagParam(Request request, String tagName, String textName) {
    final raw = kit.param(request, tagName)?.trim().toLowerCase() ?? '';
    if (RegExp(r'^[0-9a-f]{64}$').hasMatch(raw)) {
      return raw;
    }
    return service.tagFor(kit.param(request, textName));
  }

  Response consoleStats(Request request) {
    final gate = _apiGate(request);
    if (gate != null) {
      return gate;
    }
    return kit.jsonResponse(kit.envelope(service.consoleStats()), status: 200);
  }

  // ------------------------------------------------------------------ logs

  Response logsEndpoint(Request request) {
    final gate = _apiGate(request);
    if (gate != null) {
      return gate;
    }
    final okRaw = kit.param(request, 'ok')?.toLowerCase();
    final bool? ok = switch (okRaw) {
      '1' || 'true' || 'yes' => true,
      '0' || 'false' || 'no' => false,
      _ => null,
    };
    final payload = logs.query(
      limit: kit.intParam(request, 'limit', fallback: 50, min: 1, max: 200),
      offset: kit.intParam(
        request,
        'offset',
        fallback: 0,
        min: 0,
        max: 1 << 30,
      ),
      q: kit.param(request, 'q'),
      status: kit.param(request, 'status'),
      method: kit.param(request, 'method'),
      ok: ok,
      since: DateTime.tryParse(kit.param(request, 'since') ?? ''),
    );
    return kit.jsonResponse(kit.envelope(payload), status: 200);
  }

  // ------------------------------------------------------------------ auth

  Future<Response> authLogin(Request request) async {
    final wait = limiter.check('login:${kit.clientAddress(request)}');
    if (wait != null) {
      return _rateLimited(wait);
    }
    Map<String, Object?> body;
    try {
      final raw = await request.readAsString();
      final decoded = raw.isEmpty ? <String, Object?>{} : jsonDecode(raw);
      if (decoded is! Map) {
        return kit.failure(400, 'body must be a JSON object');
      }
      body = decoded.cast<String, Object?>();
    } catch (_) {
      return kit.failure(400, 'body must be JSON');
    }
    final key = body['key']?.toString().trim() ?? '';
    final remember = body['remember'] == true;
    if (key.isEmpty) {
      return kit.failure(400, 'key is required');
    }
    if (!auth.verifyKey(key)) {
      return kit.failure(401, 'invalid api key');
    }
    final expiresAt = DateTime.now().add(auth.sessionTtl).toUtc();
    return _withCookies(
      kit.jsonResponse(
        kit.envelope({
          'authenticated': true,
          'expiresAt': expiresAt.toIso8601String(),
        }),
        status: 200,
      ),
      auth.loginCookies(request, remember: remember),
    );
  }

  Response authLogout(Request request) => _withCookies(
    kit.jsonResponse(kit.envelope({'authenticated': false}), status: 200),
    auth.logoutCookies(),
  );

  Response authSession(Request request) {
    final session = auth.sessionExpiryOf(request);
    if (session != null) {
      return kit.jsonResponse(
        kit.envelope({
          'authenticated': true,
          'expiresAt': session.toIso8601String(),
        }),
        status: 200,
      );
    }
    final remember = auth.rememberExpiryOf(request);
    if (remember != null) {
      final renewed = DateTime.now().add(auth.sessionTtl).toUtc();
      return _withCookies(
        kit.jsonResponse(
          kit.envelope({
            'authenticated': true,
            'expiresAt': renewed.toIso8601String(),
            'rememberExpiresAt': remember.toIso8601String(),
          }),
          status: 200,
        ),
        auth.renewalCookies(request),
      );
    }
    return kit.jsonResponse(
      kit.envelope({'authenticated': false}),
      status: 401,
    );
  }

  // ------------------------------------------------------------------ helpers

  String baseUrlFor(Request request) {
    if (config.publicBaseUrl.isNotEmpty) {
      return config.publicBaseUrl;
    }
    final forwardedProto = request.headers['x-forwarded-proto']
        ?.split(',')
        .first
        .trim()
        .toLowerCase();
    final scheme = forwardedProto == 'https' || forwardedProto == 'http'
        ? forwardedProto!
        : (request.requestedUri.scheme == 'https' ? 'https' : 'http');
    final forwardedHost = request.headers['x-forwarded-host']
        ?.split(',')
        .first
        .trim();
    final host = (forwardedHost == null || forwardedHost.isEmpty)
        ? (request.requestedUri.host.isEmpty
              ? 'localhost:${config.port}'
              : request.requestedUri.authority)
        : forwardedHost;
    return '$scheme://$host';
  }

  Response apiError(CoverException e) => kit.jsonResponse(
    {
      'ok': false,
      'error': {'code': e.code, 'message': e.message},
      'code': e.status,
      'msg': e.message,
      'body': null,
    },
    status: e.status,
  );

  Response? _apiGate(Request request) {
    if (!auth.isAuthenticated(request)) {
      final supplied =
          request.headers['x-api-key'] != null ||
          request.headers['authorization'] != null ||
          request.requestedUri.queryParameters.containsKey('api_key') ||
          request.headers['cookie'] != null;
      return apiError(
        CoverException(
          403,
          'unauthorized',
          supplied ? 'invalid api key' : 'missing api key',
        ),
      );
    }
    final wait = limiter.check(kit.clientAddress(request));
    if (wait != null) {
      return _rateLimited(wait);
    }
    return null;
  }

  Response _rateLimited(int retryAfter) => kit.jsonResponse(
    {
      'ok': false,
      'error': {'code': 'rate_limited', 'message': 'too many requests'},
      'code': 429,
      'msg': 'too many requests',
      'body': null,
    },
    status: 429,
  ).change(headers: {'retry-after': '$retryAfter'});

  Response _withCookies(Response response, List<String> cookies) =>
      response.change(headers: {'set-cookie': cookies});

  String _coverUrl(
    String baseUrl,
    String hash,
    String size,
    String? originalExt,
  ) {
    final root = baseUrl.replaceAll(RegExp(r'/+$'), '');
    if (size == 'original') {
      return '$root/covers/$hash.${originalExt ?? 'jpg'}';
    }
    return '$root/covers/$hash.jpg?size=$size';
  }

  static bool _etagMatches(String header, String etag) {
    if (header.trim() == '*') {
      return true;
    }
    final candidate = header.trim().replaceFirst(RegExp(r'^W/'), '');
    return candidate == etag;
  }

  static Future<Uint8List> _readBounded(Request request, int limit) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in request.read()) {
      if (builder.length + chunk.length > limit) {
        throw const _BodyTooLarge();
      }
      builder.add(chunk);
    }
    return builder.toBytes();
  }
}

class _BodyTooLarge implements Exception {
  const _BodyTooLarge();
}
