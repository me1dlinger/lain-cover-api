import 'dart:io';

import 'package:test/test.dart';

import 'package:lain_cover_api/shared/request_log.dart';

void main() {
  late Directory directory;
  late RequestLogStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('lain-cover-log-');
    store = RequestLogStore(
      file: File('${directory.path}/logs.sqlite'),
      retentionDays: 30,
    );
    await store.open();
  });

  tearDown(() async {
    store.close();
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // Cleanup is best effort.
    }
  });

  void record({
    required String method,
    required String path,
    required String query,
    required int status,
    required int durationMs,
    required DateTime at,
    String ip = '127.0.0.1',
  }) {
    store.record(
      at: at,
      method: method,
      path: path,
      query: query,
      ip: ip,
      status: status,
      durationMs: durationMs,
      userAgent: 'test',
    );
  }

  final base = DateTime.utc(2026, 1, 1, 12);

  test('records rows newest first with an accurate summary', () {
    record(method: 'GET', path: '/api/v1/stats', query: '', status: 403, durationMs: 5, at: base);
    record(method: 'GET', path: '/api/v1/covers/lookup', query: 'artist=A&album=B', status: 404, durationMs: 12, at: base.add(const Duration(seconds: 1)));
    record(method: 'POST', path: '/api/v1/covers', query: 'artist=A', status: 201, durationMs: 40, at: base.add(const Duration(seconds: 2)));
    record(method: 'GET', path: '/health', query: '', status: 200, durationMs: 3, at: base.add(const Duration(seconds: 3)));

    final result = store.query(limit: 10);
    expect(result['enabled'], true);
    final items = result['items'] as List;
    expect(items, hasLength(4));
    expect((items.first as Map)['path'], '/health');

    expect(result['total'], 4);
    final summary = result['summary'] as Map;
    expect(summary['total'], 4);
    expect(summary['success'], 2);
    expect(summary['failed'], 2);
    expect(summary['successRate'], 50.0);
    expect(summary['avgDurationMs'], 15.0);
    expect(summary['maxDurationMs'], 40);
  });

  test('filters by text, status class, method, ok and since', () {
    record(method: 'GET', path: '/api/v1/covers/lookup', query: 'artist=A', status: 200, durationMs: 1, at: base);
    record(method: 'POST', path: '/api/v1/covers', query: '', status: 201, durationMs: 2, at: base.add(const Duration(minutes: 1)));
    record(method: 'GET', path: '/api/v1/stats', query: 'x=1', status: 429, durationMs: 3, at: base.add(const Duration(minutes: 2)));

    expect((store.query(q: 'covers')['total'] as int), 2);
    expect((store.query(q: 'x=1')['total'] as int), 1);
    expect((store.query(status: '4xx')['total'] as int), 1);
    expect((store.query(status: '200')['total'] as int), 1);
    expect((store.query(method: 'post')['total'] as int), 1);
    expect((store.query(ok: false)['total'] as int), 1);
    expect((store.query(ok: true)['total'] as int), 2);
    expect(
      (store.query(since: base.add(const Duration(minutes: 2)))['total'] as int),
      1,
    );
  });

  test('honours limit and offset', () {
    for (var i = 0; i < 5; i++) {
      record(method: 'GET', path: '/api/v1/stats', query: '', status: 200, durationMs: i, at: base.add(Duration(seconds: i)));
    }
    final first = store.query(limit: 2);
    expect((first['items'] as List), hasLength(2));
    expect(first['total'], 5);
    expect((first['items'] as List).first, containsPair('durationMs', 4));

    final second = store.query(limit: 2, offset: 2);
    expect((second['items'] as List), hasLength(2));
    expect((second['items'] as List).first, containsPair('durationMs', 2));

    final clamped = store.query(limit: 999);
    expect(clamped['limit'], 200);
  });

  test('returns an empty, disabled shape when the store is closed', () {
    store.close();
    final result = store.query();
    expect(result['enabled'], false);
    expect(result['items'], isEmpty);
    expect(result['total'], 0);
  });
}
