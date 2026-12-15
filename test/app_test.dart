import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:lain_cover_api/shared/service_info.dart';
import 'package:lain_cover_api/web/login_page.dart';
import 'package:lain_cover_api/web/pages.dart';

import 'support.dart';

void main() {
  test('page scripts bind the shared helper before use', () {
    for (final script in [homeJs, manageJs, docsJs]) {
      final firstUse = script.indexOf('L.');
      final bind = script.indexOf('window.Lain');
      expect(bind, greaterThan(0), reason: 'missing window.Lain binding');
      if (firstUse > 0) expect(bind, lessThan(firstUse));
    }
  });
  group('auth', () {
    late TestApi ctx;

    setUp(() async {
      ctx = await TestApi.create();
    });

    tearDown(() async {
      await ctx.dispose();
    });

    test('health is public and carries the version', () async {
      final response = await ctx.handler(get('/health'));
      expect(response.statusCode, 200);
      final body = await decode(response);
      expect(body['ok'], true);
      expect(body['version'], serviceVersion);
      expect(body.containsKey('covers'), isTrue);
      expect(body.containsKey('bytes'), isTrue);
    });

    test('API without a key is rejected with a 403 envelope', () async {
      final response = await ctx.handler(get('/api/v1/stats'));
      expect(response.statusCode, 403);
      final body = await decode(response);
      expect(body['ok'], false);
      expect((body['error'] as Map)['code'], 'unauthorized');
      expect(body['code'], 403);
      expect(body['msg'], 'missing api key');
    });

    test('a wrong key is rejected', () async {
      final response = await ctx.handler(
        apiGet('/api/v1/stats', 'not-the-key'),
      );
      expect(response.statusCode, 403);
      final body = await decode(response);
      expect(body['msg'], 'invalid api key');
    });

    test('X-API-Key, Bearer and ?api_key are accepted', () async {
      for (final headers in [
        {'x-api-key': testKey},
        {'authorization': 'Bearer $testKey'},
      ]) {
        final response = await ctx.handler(
          get('/api/v1/stats', headers: headers),
        );
        expect(response.statusCode, 200, reason: '$headers');
      }
      final query = await ctx.handler(
        get('/api/v1/stats', query: {'api_key': testKey}),
      );
      expect(query.statusCode, 200);
    });

    test('login returns a signed session cookie that passes the gate', () async {
      final cookie = await loginCookie(ctx);
      expect(cookie, startsWith('lain_cover_session='));

      final stats = await ctx.handler(
        get('/api/v1/stats', headers: {'cookie': cookie}),
      );
      expect(stats.statusCode, 200);

      final session = await ctx.handler(
        get('/api/auth/session', headers: {'cookie': cookie}),
      );
      expect(session.statusCode, 200);
      final body = await decode(session);
      expect(body['body'], containsPair('authenticated', true));
    });

    test('a tampered session cookie is rejected', () async {
      final cookie = await loginCookie(ctx);
      final flip = cookie.endsWith('0') ? '1' : '0';
      final tampered = '${cookie.substring(0, cookie.length - 1)}$flip';
      final stats = await ctx.handler(
        get('/api/v1/stats', headers: {'cookie': tampered}),
      );
      expect(stats.statusCode, 403);
    });

    test('login rejects a missing or wrong key', () async {
      final missing = await ctx.handler(
        Request(
          'POST',
          uri('/api/auth/login'),
          body: jsonEncode({'remember': false}),
          headers: {'content-type': 'application/json'},
        ),
      );
      expect(missing.statusCode, 400);

      final wrong = await ctx.handler(
        Request(
          'POST',
          uri('/api/auth/login'),
          body: jsonEncode({'key': 'nope'}),
          headers: {'content-type': 'application/json'},
        ),
      );
      expect(wrong.statusCode, 401);
    });

    test('logout clears both cookies', () async {
      final cookie = await loginCookie(ctx);
      final response = await ctx.handler(
        Request(
          'POST',
          uri('/api/auth/logout'),
          headers: {'cookie': cookie},
        ),
      );
      expect(response.statusCode, 200);
      final cookies = setCookies(response);
      expect(cookies, hasLength(2));
      for (final value in cookies) {
        expect(value, contains('Max-Age=0'));
        expect(value, contains('Expires=Thu, 01 Jan 1970'));
      }
    });

    test('every page shows the login card without a session', () async {
      for (final path in ['/', '/manage', '/logs', '/docs']) {
        final response = await ctx.handler(get(path));
        expect(response.statusCode, 200, reason: path);
        expect(response.headers['content-type'], contains('text/html'), reason: path);
        final html = await response.readAsString();
        expect(html, contains('id="login-form"'), reason: path);
        expect(html, contains('/api/auth/login'), reason: path);
        expect(html, isNot(contains('data-page=')), reason: path);
      }
    });

    test('a session opens every page without a key field', () async {
      final cookie = await loginCookie(ctx);
      const markers = {
        '/': 'data-page="home"',
        '/manage': 'data-page="manage"',
        '/logs': 'data-page="logs"',
        '/docs': 'data-page="docs"',
      };
      for (final entry in markers.entries) {
        final response = await ctx.handler(get(entry.key, headers: {'cookie': cookie}));
        expect(response.statusCode, 200, reason: entry.key);
        final html = await response.readAsString();
        expect(html, contains(entry.value), reason: entry.key);
        expect(html, isNot(contains('id="login-form"')), reason: entry.key);
        expect(html, isNot(contains('id="api-key"')), reason: entry.key);
        expect(html, isNot(contains('localStorage')), reason: entry.key);
      }
    });

    test('the login card keeps the requested path and query', () async {
      final response = await ctx.handler(get('/logs', query: {'status': '2xx'}));
      final html = await response.readAsString();
      expect(html, contains('id="login-form"'));
      expect(html, contains(r'var target = "/logs?status=2xx";'));
    });

    test('the login page neutralises hostile return targets', () async {
      final html = renderLoginPage(
        returnTo: '/x</script><script>alert(1)</script>',
      );
      expect(html, isNot(contains('</script><script>')));
      expect(html, contains(r'\u003c/script'));

      for (final target in [
        '//evil.example/path',
        'https://evil.example/',
        'javascript:alert(1)',
      ]) {
        final page = renderLoginPage(returnTo: target);
        expect(page, isNot(contains('evil.example')));
        expect(page, isNot(contains('javascript:')));
        expect(page, contains('var target = "/";'));
      }
    });

    test('assets and the favicon are public', () async {
      for (final asset in ['/assets/app.css', '/assets/app.js', '/favicon.svg']) {
        final response = await ctx.handler(get(asset));
        expect(response.statusCode, 200, reason: asset);
      }
    });

    test('rate limiting returns 429 with Retry-After', () async {
      final limited = await TestApi.create(rateLimit: 2);
      addTearDown(limited.dispose);
      for (var i = 0; i < 2; i++) {
        final ok = await limited.handler(apiGet('/api/v1/stats', testKey));
        expect(ok.statusCode, 200);
      }
      final blocked = await limited.handler(apiGet('/api/v1/stats', testKey));
      expect(blocked.statusCode, 429);
      expect(blocked.headers['retry-after'], isNotNull);
      final body = await decode(blocked);
      expect((body['error'] as Map)['code'], 'rate_limited');
    });
  });

  group('covers', () {
    late TestApi ctx;

    setUp(() async {
      ctx = await TestApi.create();
    });

    tearDown(() async {
      await ctx.dispose();
    });

    Future<Response> upload({
      String artist = 'Daft Punk',
      String album = 'Discovery',
      required List<int> bytes,
      String type = 'image/png',
      bool force = false,
      String? size,
    }) async {
      final query = <String, String>{
        'artist': artist,
        'album': album,
        if (force) 'force': '1',
        'size': ?size,
      };
      return ctx.handler(
        Request(
          'POST',
          uri('/api/v1/covers', query),
          body: bytes,
          headers: {'content-type': type, 'x-api-key': testKey},
        ),
      );
    }

    test('upload, lookup, image, thumbnail and delete round trip', () async {
      final created = await upload(bytes: pngImage());
      expect(created.statusCode, 201);
      final createdBody = await decode(created);
      expect(createdBody['ok'], true);
      expect(createdBody['hit'], false);
      final hash = createdBody['hash'] as String;
      expect(hash, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(createdBody['width'], 600);
      expect(createdBody['height'], 400);

      final miss = await ctx.handler(
        apiGet(
          '/api/v1/covers/lookup',
          testKey,
          query: {'artist': 'Nobody', 'album': 'Nothing'},
        ),
      );
      expect(miss.statusCode, 404);
      final missBody = await decode(miss);
      expect(missBody, containsPair('hit', false));

      final lookup = await ctx.handler(
        apiGet(
          '/api/v1/covers/lookup',
          testKey,
          query: {'artist': 'daft punk', 'album': 'DISCOVERY'},
        ),
      );
      expect(lookup.statusCode, 200);
      final lookupBody = await decode(lookup);
      expect(lookupBody['hit'], true);
      expect(lookupBody['hash'], hash);
      expect(lookupBody['size'], 512);
      expect(lookupBody['url'], contains('/covers/$hash.jpg?size=512'));
      expect(lookupBody['width'], 600);

      final image = await ctx.handler(get('/covers/$hash.jpg?size=512'));
      expect(image.statusCode, 200);
      expect(image.headers['content-type'], 'image/jpeg');
      expect(image.headers['cache-control'], contains('immutable'));
      expect(image.headers['etag'], '"$hash-512"');
      final imageBytes = await image.read().expand((chunk) => chunk).toList();
      expect(imageBytes.length, greaterThan(1000));

      final thumb200 = await ctx.handler(get('/covers/$hash.jpg?size=200'));
      expect(thumb200.statusCode, 200);
      expect(thumb200.headers['etag'], '"$hash-200"');

      final original = await ctx.handler(get('/covers/$hash.jpg?size=original'));
      expect(original.statusCode, 200);
      expect(original.headers['content-type'], 'image/png');

      final cached = await ctx.handler(
        get('/covers/$hash.jpg?size=512', headers: {'if-none-match': '"$hash-512"'}),
      );
      expect(cached.statusCode, 304);

      final invalidSize = await ctx.handler(
        apiGet(
          '/api/v1/covers/lookup',
          testKey,
          query: {'artist': 'Daft Punk', 'album': 'Discovery', 'size': '300'},
        ),
      );
      expect(invalidSize.statusCode, 400);
      expect(((await decode(invalidSize))['error'] as Map)['code'], 'invalid_size');

      final stats = await ctx.handler(apiGet('/api/v1/stats', testKey));
      final statsBody = await decode(stats);
      expect(statsBody['covers'], 1);
      expect(statsBody['bytes'], greaterThan(0));
      expect(statsBody['upload'], 1);
      expect(statsBody['lookup'], 2);
      expect(statsBody['hit'], 1);

      final deleted = await ctx.handler(
        Request(
          'DELETE',
          uri('/api/v1/covers/$hash'),
          headers: {'x-api-key': testKey},
        ),
      );
      expect(deleted.statusCode, 200);
      expect((await decode(deleted))['ok'], true);

      final gone = await ctx.handler(get('/covers/$hash.jpg?size=512'));
      expect(gone.statusCode, 404);
      final afterDelete = await ctx.handler(
        apiGet('/api/v1/covers/lookup', testKey, query: {'artist': 'Daft Punk', 'album': 'Discovery'}),
      );
      expect(afterDelete.statusCode, 404);
    });

    test('uploading the same key twice keeps the first cover', () async {
      final first = await upload(bytes: pngImage(width: 500, height: 500));
      final firstBody = await decode(first);
      final firstHash = firstBody['hash'] as String;

      final second = await upload(bytes: pngImage(width: 700, height: 300));
      expect(second.statusCode, 200);
      final secondBody = await decode(second);
      expect(secondBody['hit'], true);
      expect(secondBody['hash'], firstHash);

      final lookup = await ctx.handler(
        apiGet('/api/v1/covers/lookup', testKey, query: {'artist': 'Daft Punk', 'album': 'Discovery'}),
      );
      final body = await decode(lookup);
      expect(body['hash'], firstHash);
      expect(body['width'], 500);
    });

    test('force replaces the cover and the old URL disappears', () async {
      final first = await decode(await upload(bytes: pngImage(width: 500, height: 500)));
      final oldHash = first['hash'] as String;

      final replaced = await upload(
        bytes: pngImage(width: 800, height: 200),
        force: true,
      );
      expect(replaced.statusCode, 201);
      final replacedBody = await decode(replaced);
      final newHash = replacedBody['hash'] as String;
      expect(newHash, isNot(oldHash));

      expect((await ctx.handler(get('/covers/$oldHash.jpg?size=512'))).statusCode, 404);
      expect((await ctx.handler(get('/covers/$newHash.jpg?size=512'))).statusCode, 200);
    });

    test('JPEG uploads keep the JPEG original', () async {
      final created = await decode(
        await upload(bytes: jpegImage(), type: 'image/jpeg'),
      );
      final hash = created['hash'] as String;
      final original = await ctx.handler(get('/covers/$hash.jpg?size=original'));
      expect(original.headers['content-type'], 'image/jpeg');
    });

    test('the original is served untouched next to two thumbnails', () async {
      final source = pngImage(width: 600, height: 400);
      final created = await decode(
        await upload(bytes: source, size: 'original'),
      );
      expect(created['url'], endsWith('/covers/${created['hash']}.png'));
      final hash = created['hash'] as String;

      // The stored original is the exact byte sequence the hash names.
      final stored = await File(
        ctx.api.store.originalPath(hash, 'png'),
      ).readAsBytes();
      expect(sha256.convert(stored).toString(), hash);
      expect(stored.length, source.length);

      final lookup = await decode(
        await ctx.handler(
          apiGet(
            '/api/v1/covers/lookup',
            testKey,
            query: {'artist': 'Daft Punk', 'album': 'Discovery', 'size': 'original'},
          ),
        ),
      );
      expect(lookup['url'], endsWith('/covers/$hash.png'));

      final original = await ctx.handler(get('/covers/$hash.png'));
      expect(original.statusCode, 200);
      expect(original.headers['content-type'], 'image/png');
      final originalBytes =
          await original.read().expand((chunk) => chunk).toList();
      expect(img.decodePng(Uint8List.fromList(originalBytes))!.width, 600);

      final thumb = await ctx.handler(get('/covers/$hash.jpg'));
      expect(thumb.statusCode, 200);
      expect(thumb.headers['content-type'], 'image/jpeg');
      final thumbImage = img.decodeJpg(
        Uint8List.fromList(await thumb.read().expand((c) => c).toList()),
      )!;
      expect(thumbImage.width, 512);
      expect(thumbImage.height, closeTo(341, 2));

      final wrongVariant = await ctx.handler(get('/covers/$hash.png?size=200'));
      expect(wrongVariant.statusCode, 404);
    });

    test('oversize uploads are rejected with 413', () async {
      final small = await TestApi.create(maxUploadBytes: 1024);
      addTearDown(small.dispose);
      final response = await small.handler(
        Request(
          'POST',
          uri('/api/v1/covers', {'artist': 'A', 'album': 'B'}),
          body: pngImage(width: 600, height: 600),
          headers: {'content-type': 'image/png', 'x-api-key': testKey},
        ),
      );
      expect(response.statusCode, 413);
      expect(((await decode(response))['error'] as Map)['code'], 'too_large');
    });

    test('unsupported types are rejected with 415', () async {
      final response = await upload(bytes: utf8.encode('hello'), type: 'text/plain');
      expect(response.statusCode, 415);
      expect(((await decode(response))['error'] as Map)['code'], 'invalid_image');
    });

    test('undecodable image data is rejected with 422', () async {
      final response = await upload(bytes: utf8.encode('not an image'));
      expect(response.statusCode, 422);
      expect(((await decode(response))['error'] as Map)['code'], 'decode_failed');
    });

    test('empty artist and album are rejected with 400', () async {
      final response = await upload(artist: '', album: '', bytes: pngImage());
      expect(response.statusCode, 400);
      expect(((await decode(response))['error'] as Map)['code'], 'invalid_key');
    });

    test('an album-only key is valid and hash paths reject junk', () async {
      final created = await decode(
        await upload(artist: '  ', album: '  Various  Artists  ', bytes: pngImage()),
      );
      expect(created['hash'], isNotNull);

      final junk = await ctx.handler(
        get('/covers/not-a-hash.jpg?size=512'),
      );
      expect(junk.statusCode, 404);
      final upper = await ctx.handler(
        get('/covers/${'A'.padRight(64, 'A')}.jpg?size=512'),
      );
      expect(upper.statusCode, 404);
    });

    test('the console feeds expose only real counters', () async {
      await upload(bytes: pngImage());
      final covers = await ctx.handler(
        apiGet('/api/covers', testKey, query: {'limit': '10'}),
      );
      expect(covers.statusCode, 200);
      final coversBody = (await decode(covers))['body'] as Map<String, dynamic>;
      final list = coversBody['items'] as List;
      expect(list, hasLength(1));
      final item = list.single as Map<String, dynamic>;
      expect(item['hash'], matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(item['width'], 600);
      expect(item['urls'], isA<Map<String, dynamic>>());

      final byArtist = await ctx.handler(
        apiGet('/api/covers', testKey, query: {'artist': '  DAFT  PUNK '}),
      );
      expect((((await decode(byArtist))['body'] as Map)['total']), 1);

      final byAlbum = await ctx.handler(
        apiGet('/api/covers', testKey, query: {'album': 'Discovery'}),
      );
      expect((((await decode(byAlbum))['body'] as Map)['total']), 1);

      final byPrefix = await ctx.handler(
        apiGet(
          '/api/covers',
          testKey,
          query: {'hash': (item['hash'] as String).substring(0, 8)},
        ),
      );
      expect((((await decode(byPrefix))['body'] as Map)['total']), 1);

      final stats = await ctx.handler(apiGet('/api/manage/stats', testKey));
      final statsBody = (await decode(stats))['body'] as Map<String, dynamic>;
      expect(statsBody['covers'], 1);
      expect(statsBody['hitRate'], isA<num>());
      expect(statsBody['daily'], hasLength(14));
    });

    test('one image uploads under two artists is shown once with both names',
        () async {
      final first = await upload(
        artist: 'Ayato',
        album: 'Lullaby',
        bytes: pngImage(),
      );
      expect(first.statusCode, 201);
      final hash = (await decode(first))['hash'] as String;

      final second = await upload(
        artist: 'Ayato feat. Miku',
        album: 'Lullaby',
        bytes: pngImage(),
      );
      expect(second.statusCode, 201);
      expect((await decode(second))['hash'], hash);

      final covers = await ctx.handler(
        apiGet('/api/covers', testKey, query: {'limit': '10'}),
      );
      final body = (await decode(covers))['body'] as Map<String, dynamic>;
      final list = body['items'] as List;
      expect(list, hasLength(1), reason: 'the console groups by hash');
      expect(body['total'], 1);

      final item = list.single as Map<String, dynamic>;
      expect(item['keys'], 2);
      expect(item['albums'], hasLength(1));
      expect((item['albums'] as List).single['name'], 'Lullaby');
      final names = (item['artists'] as List)
          .map((label) => (label as Map)['name'])
          .toList();
      expect(names, containsAll(['Ayato', 'Ayato feat. Miku']));

      final secondTag = ((item['artists'] as List).cast<Map<String, dynamic>>().firstWhere(
        (label) => label['name'] == 'Ayato feat. Miku',
      ))['tag'] as String;
      final filtered = await ctx.handler(
        apiGet('/api/covers', testKey, query: {'artistTag': secondTag}),
      );
      final filteredBody = (await decode(filtered))['body'] as Map;
      expect(filteredBody['total'], 1);
      final filteredItem = (filteredBody['items'] as List).single as Map;
      expect(filteredItem['artists'], hasLength(2));

      final missing = await ctx.handler(
        apiGet(
          '/api/covers',
          testKey,
          query: {'artistTag': 'a' * 64},
        ),
      );
      expect(((await decode(missing))['body'] as Map)['total'], 0);
    });

    test('the console pages render the tag list and the full hash', () async {
      await upload(bytes: pngImage());
      final home = await ctx.handler(apiGet('/', testKey));
      final homeHtml = await home.readAsString();
      expect(homeHtml, contains('id="result-filter"'));
      expect(homeJs, contains('data-artist-tag'));
      expect(homeJs, contains("esc(item.hash)"));
      expect(homeJs, isNot(contains('item.hash.slice(0, 16)')));

      final manage = await ctx.handler(apiGet('/manage', testKey));
      final manageHtml = await manage.readAsString();
      expect(manageHtml, contains('id="manage-filter"'));
      expect(manageJs, contains('manage-tags'));
      expect(manageJs, contains('data-artist-tag'));
    });

    test('request logs never store API key material', () async {
      final response = await ctx.handler(
        get(
          '/api/covers',
          query: {
            'api_key': testKey,
            'apikey': 'leak-me',
            'token': 'leak-me-too',
            'key': 'also-secret',
            'note': 'keep',
          },
        ),
      );
      expect(response.statusCode, 200);

      final logs = await ctx.handler(
        apiGet('/api/logs', testKey, query: {'q': '/api/covers', 'limit': '10'}),
      );
      final payload = (await decode(logs))['body'] as Map;
      final item = (payload['items'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((row) => row['path'] == '/api/covers');
      expect(item['query'], 'note=keep');
    });

    test('request logs are queryable and envelope-wrapped', () async {
      await ctx.handler(apiGet('/api/v1/stats', testKey));
      final response = await ctx.handler(
        apiGet('/api/logs', testKey, query: {'limit': '5', 'q': 'stats'}),
      );
      expect(response.statusCode, 200);
      final body = await decode(response);
      expect(body['code'], 200);
      final payload = body['body'] as Map;
      expect(payload['enabled'], true);
      expect(payload['items'], isNotEmpty);
      expect((payload['items'] as List).first, containsPair('path', '/api/v1/stats'));
    });
  });
}
