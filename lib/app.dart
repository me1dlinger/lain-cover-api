import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';

import 'app_config.dart';
import 'model/cover_key.dart';
import 'router/handlers.dart';
import 'service/cover_service.dart';
import 'service/cover_store.dart';
import 'shared/api_key_auth.dart';
import 'shared/favicon.dart';
import 'shared/rate_limiter.dart';
import 'shared/request_log.dart';
import 'shared/response.dart' as kit;
import 'shared/service_info.dart';
import 'web/common_js.dart';
import 'web/login_page.dart';
import 'web/logs_view.dart';
import 'web/pages.dart';
import 'web/theme.dart';

/// Wires configuration, storage, middleware and routes into a shelf handler.
class LainCoverApi {
  LainCoverApi({
    required this.config,
    required this.store,
    required this.service,
    required this.logs,
    required this.auth,
    required this.limiter,
  }) {
    handlers = CoverHandlers(
      config: config,
      service: service,
      auth: auth,
      limiter: limiter,
      logs: logs,
    );
  }

  final AppConfig config;
  final CoverStore store;
  final CoverService service;
  final RequestLogStore logs;
  final ApiKeyAuth auth;
  final RateLimiter limiter;

  late final CoverHandlers handlers;
  Handler? _handler;
  HttpServer? _server;

  Handler get handler => _handler ??= _buildHandler();

  HttpServer get server {
    final server = _server;
    if (server == null) {
      throw StateError('server has not been started');
    }
    return server;
  }

  Future<LainCoverApi> start() async {
    _server = await shelf_io.serve(
      handler,
      InternetAddress.anyIPv4,
      config.port,
    );
    _server!.autoCompress = true;
    return this;
  }

  Future<void> dispose() async {
    await _server?.close(force: true);
    _server = null;
    store.close();
    logs.close();
  }

  Handler _buildHandler() {
    final router = Router();

    router.get('/health', handlers.health);
    router.get('/api/v1/health', handlers.health);
    router.get('/api/v1/covers/lookup', handlers.lookup);
    router.post('/api/v1/covers', handlers.upload);
    router.get('/api/v1/stats', handlers.stats);
    router.delete('/api/v1/covers/<hash>', handlers.deleteCover);
    router.get('/covers/<file>', handlers.image);

    router.get('/api/covers', handlers.consoleCovers);
    router.get('/api/manage/stats', handlers.consoleStats);
    router.get('/api/logs', handlers.logsEndpoint);

    router.post('/api/auth/login', handlers.authLogin);
    router.get('/api/auth/login', handlers.authLogin);
    router.post('/api/auth/logout', handlers.authLogout);
    router.get('/api/auth/logout', handlers.authLogout);
    router.get('/api/auth/session', handlers.authSession);

    router.get('/assets/app.css', (_) => _asset(appCss, 'text/css'));
    router.get('/assets/app.js', (_) => _asset(appJs, 'text/javascript'));
    router.get('/assets/home.js', (_) => _asset(homeJs, 'text/javascript'));
    router.get('/assets/manage.js', (_) => _asset(manageJs, 'text/javascript'));
    router.get('/assets/logs.js', (_) => _asset(logsJs, 'text/javascript'));
    router.get('/assets/docs.js', (_) => _asset(docsJs, 'text/javascript'));
    router.get('/favicon.svg', _favicon);
    router.get('/assets/favicon.svg', _favicon);

    router.get('/', (Request request) => _page(request, () => _html(renderHomePage())));
    router.get('/manage', (Request request) => _page(
        request,
        () => _html(
          renderManagePage(
            maxUploadBytes: config.maxUploadBytes,
            stats: service.consoleStats(),
          ),
        ),
      ));
    router.get('/docs', _docsPage);
    router.get('/logs', (Request request) => _page(request, () => _html(_logsPage())));

    router.all('/<ignored|.*>', _notFound);

    return Pipeline()
        .addMiddleware(_cors())
        .addMiddleware(_requestLogging())
        .addMiddleware(_errors())
        .addHandler(router.call);
  }

  /// Pages are gated on the server: without a valid session the visitor gets
  /// the login card instead of a flash of the console underneath it.
  Response _page(Request request, Response Function() render) {
    if (!auth.isAuthenticated(request)) {
      return _html(renderLoginPage(returnTo: _returnTarget(request)));
    }
    final response = render();
    final cookies = auth.renewalCookies(request);
    return cookies.isEmpty
        ? response
        : response.change(headers: {'set-cookie': cookies});
  }

  String _returnTarget(Request request) {
    final uri = request.requestedUri;
    if (uri.path.isEmpty) {
      return '/';
    }
    return uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
  }

  /// `/docs` renders the manual from `docs/API.md`; `/docs?raw=1` serves the
  /// Markdown itself so the page can offer a copy/download link.
  Response _docsPage(Request request) {
    final file = File('docs/API.md');
    if (!file.existsSync()) {
      return Response.notFound(
        'API 文档位于仓库的 docs/API.md',
        headers: {'content-type': 'text/plain; charset=utf-8'},
      );
    }
    final markdown = file.readAsStringSync();
    if (kit.param(request, 'raw') == '1') {
      return _page(
        request,
        () => Response.ok(
          markdown,
          headers: {
            'content-type': 'text/markdown; charset=utf-8',
            'cache-control': 'no-cache',
          },
        ),
      );
    }
    return _page(request, () => _html(renderDocsPage(markdown: markdown)));
  }

  String _logsPage() => '''
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<meta name="theme-color" content="#f5f5f7">
<title>日志 · $serviceTitle</title>
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link rel="stylesheet" href="/assets/app.css">
</head>
<body>
${renderHeader(active: 'logs', trailing: '<span class="status-pill">v$serviceVersion</span>')}
<main class="container container-wide page-pad" data-page="logs">
${logsPanel()}
</main>
${renderFooter()}
<div class="toast-stack" id="toast-stack"></div>
<script>window.LAIN_LOGS = {endpoint: '/api/logs', prefix: 'log'};</script>
<script src="/assets/app.js"></script>
<script src="/assets/logs.js"></script>
</body>
</html>
''';

  Response _html(String html) => Response.ok(
    html,
    headers: {
      'content-type': 'text/html; charset=utf-8',
      'cache-control': 'no-cache',
    },
  );

  Response _favicon(Request request) => faviconResponse(request, faviconSvg);

  Response _asset(String body, String contentType) => Response.ok(
    body,
    headers: {
      'content-type': '$contentType; charset=utf-8',
      'cache-control': 'public, max-age=300',
    },
  );

  Response _notFound(Request request) {
    if (request.url.path.startsWith('api/')) {
      return handlers.apiError(CoverException.notFound());
    }
    return Response.notFound(
      'not found',
      headers: {'content-type': 'text/plain; charset=utf-8'},
    );
  }

  Middleware _cors() => (inner) => (request) async {
    if (request.method == 'OPTIONS') {
      return Response(204, headers: kit.apiHeaders);
    }
    return inner(request);
  };

  Middleware _requestLogging() => (inner) => (request) async {
    final stopwatch = Stopwatch()..start();
    final at = DateTime.now();
    Response response;
    try {
      response = await inner(request);
    } catch (error, stack) {
      stderr.writeln('[lain-cover-api] request failed: $error\n$stack');
      response = handlers.apiError(CoverException.internal());
    }
    final path = '/${request.url.path}';
    if (_shouldLog(path)) {
      try {
        logs.record(
          at: at,
          method: request.method,
          path: path,
          query: _sanitizedQuery(request) ?? '',
          ip: kit.clientAddress(request),
          status: response.statusCode,
          durationMs: stopwatch.elapsedMilliseconds,
          userAgent: request.headers['user-agent'] ?? '',
        );
      } catch (_) {
        // Logging must never break a request.
      }
    }
    return response;
  };

  Middleware _errors() => (inner) => (request) async {
    try {
      return await inner(request);
    } on CoverException catch (error) {
      return handlers.apiError(error);
    } catch (error, stack) {
      stderr.writeln('[lain-cover-api] unhandled: $error\n$stack');
      return handlers.apiError(CoverException.internal());
    }
  };

  static bool _shouldLog(String path) =>
      path.startsWith('/api/') &&
      path != '/api/logs' &&
      !(path.startsWith('/api/auth/') && path != '/api/auth/login');

  static String? _sanitizedQuery(Request request) {
    final params = Map<String, String>.from(request.requestedUri.queryParameters)
      ..remove('token')
      ..remove('key')
      ..remove('api_key')
      ..remove('apikey');
    if (params.isEmpty) {
      return null;
    }
    return params.entries
        .map((entry) =>
            '${Uri.encodeQueryComponent(entry.key)}=${Uri.encodeQueryComponent(entry.value)}')
        .join('&');
  }
}

/// Restores the display names of covers uploaded before the label columns
/// existed, using the upload requests still held in the request log.
Future<void> _backfillLabels(
  CoverService service,
  RequestLogStore logs,
) async {
  if (!logs.enabled || !service.needsLabelBackfill) {
    return;
  }
  final names = <String, (String, String)>{};
  var offset = 0;
  for (var page = 0; page < 20; page++) {
    final payload = logs.query(limit: 200, offset: offset, method: 'POST');
    final items = payload['items'];
    if (items is! List || items.isEmpty) {
      break;
    }
    for (final raw in items) {
      if (raw is! Map) {
        continue;
      }
      final path = '${raw['path'] ?? ''}';
      if (!path.endsWith('/api/v1/covers')) {
        continue;
      }
      final query = '${raw['query'] ?? ''}';
      if (query.isEmpty) {
        continue;
      }
      final fields = Uri.splitQueryString(query);
      final artist = (fields['artist'] ?? '').trim();
      final album = (fields['album'] ?? '').trim();
      if (artist.isEmpty && album.isEmpty) {
        continue;
      }
      final key = CoverKey.parse(artist, album).hash;
      names[key] = (artist, album);
    }
    offset += items.length;
    final total = payload['total'];
    if (total is int && offset >= total) {
      break;
    }
  }
  final filled = service.backfillLabels(names);
  if (filled > 0) {
    stdout.writeln('[cover] restored $filled cover labels from the request log');
  }
}

/// Convenience for tests and `bin/`: load configuration, open storage, serve.
Future<LainCoverApi> startCoverApi({AppConfig? config}) async {
  final resolved = config ?? await AppConfig.load();
  final store = CoverStore(directory: Directory(resolved.dataDir));
  await store.open();
  final logs = RequestLogStore(
    file: File('${resolved.dataDir}/request_logs.sqlite'),
    retentionDays: resolved.logRetentionDays,
  );
  await logs.open();
  final service = CoverService(store: store, config: resolved);
  try {
    await _backfillLabels(service, logs);
  } catch (error) {
    // The labels are a console convenience; a broken request log must not stop
    // the service from serving covers.
    stderr.writeln('[cover] label backfill skipped: $error');
  }
  final api = LainCoverApi(
    config: resolved,
    store: store,
    service: service,
    logs: logs,
    auth: ApiKeyAuth(key: resolved.apiKey, cookiePrefix: 'lain_cover'),
    limiter: RateLimiter(limit: resolved.rateLimit),
  );
  return api.start();
}
