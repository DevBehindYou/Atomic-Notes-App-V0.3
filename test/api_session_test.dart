import 'dart:async';
import 'dart:convert';

import 'package:atomic_notes/api/atomic_notes_api.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = FlutterSecureStorage();
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      'atomic_api_session_token': 'fixture-session-a',
      'atomic_api_user_id': 'user-a',
      'atomic_api_user_email': 'a@example.test',
    });
  });
  Future<ApiClient> client(Future<http.Response> Function(http.Request) handler,
      {Duration timeout = const Duration(seconds: 30)}) async {
    final httpClient = MockClient(handler);
    addTearDown(httpClient.close);
    final api = ApiClient.forTest(client: httpClient, storage: storage,
      baseUrl: Uri.parse('https://fixture.invalid/api'), requestTimeout: timeout);
    await api.init();
    return api;
  }
  Future<void> reauthenticate(ApiClient api, {String user = 'user-b'}) async {
    await storage.write(key: 'atomic_api_session_token', value: 'fixture-new-session');
    await storage.write(key: 'atomic_api_user_id', value: user);
    await storage.write(key: 'atomic_api_user_email', value: 'new@example.test');
    await api.init();
  }

  test('logout session hash survives restart but changes with same-owner login', () async {
    var calls = 0;
    final api = await client((_) async { calls++; return http.Response('{}', 200); });
    final original = await api.logoutSessionHash();
    expect(original, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(original, isNot('fixture-session-a'));
    await api.init();
    expect(await api.logoutSessionHash(), original);
    await reauthenticate(api, user: 'user-a');
    expect(await api.logoutSessionHash(), isNot(original));
    expect(calls, 0);
  });

  test('missing session cannot yield a logout binding', () async {
    final api = await client((_) async => http.Response('{}', 200));
    await storage.delete(key: 'atomic_api_session_token');
    await api.init();
    await expectLater(api.logoutSessionHash(), throwsA(isA<ApiException>()
      .having((e) => e.code, 'code', 'missing_token')));
  });

  for (final sameUser in [false, true]) {
    test('R18 old non-JSON 401 cannot clear a newer ${sameUser ? 'same-account' : 'other-account'} session', () async {
      final entered = Completer<void>(), response = Completer<http.Response>();
      final api = await client((_) { entered.complete(); return response.future; });
      final outcome = expectLater(api.energyState(), throwsA(isA<ApiException>()
        .having((e) => e.code, 'code', 'session_changed')));
      await entered.future;
      await reauthenticate(api, user: sameUser ? 'user-a' : 'user-b');
      response.complete(http.Response('<html>Expired</html>', 401));
      await outcome;
      expect(api.isSignedIn, isTrue);
      expect(api.currentUserId, sameUser ? 'user-a' : 'user-b');
      expect(await storage.read(key: 'atomic_api_session_token'), 'fixture-new-session');
    });
  }

  test('R18 old successful responses also cannot escape the transport boundary', () async {
    final entered = Completer<void>(), response = Completer<http.Response>();
    final api = await client((_) { entered.complete(); return response.future; });
    final outcome = expectLater(api.energyState(), throwsA(isA<ApiException>()
      .having((e) => e.code, 'code', 'session_changed')));
    await entered.future;
    await reauthenticate(api);
    response.complete(http.Response('{"wallet":{"coins":999}}', 200));
    await outcome;
  });

  test('R18 current non-JSON 401 clears the session and emits teardown once', () async {
    final api = await client((_) async => http.Response('<html>Expired</html>', 401));
    final ended = api.onSessionEnded.first;
    await expectLater(api.energyState(), throwsA(isA<ApiException>()
      .having((e) => e.statusCode, 'status', 401)));
    await ended;
    expect(api.isSignedIn, isFalse);
    // init drains queued secure-store writes before reading the cache.
    await api.init();
    expect(api.currentUserId, isNull);
  });

  test('missing_token remains a caller error and does not revoke a valid local session', () async {
    final api = await client((_) async => http.Response('{"error":"missing_token"}', 401));
    await expectLater(api.energyState(), throwsA(isA<ApiException>()));
    expect(api.isSignedIn, isTrue);
  });

  test('R13 a hanging ordinary request has a deadline without clearing auth', () async {
    final api = await client((_) => Completer<http.Response>().future,
      timeout: const Duration(milliseconds: 10));
    await expectLater(api.energyState(), throwsA(isA<TimeoutException>()));
    expect(api.isSignedIn, isTrue);
  });

  test('push preserves its request ID mode rows and recoverable per-row 502 results', () async {
    late http.Request sent;
    final api = await client((request) async {
      sent = request;
      return http.Response(jsonEncode({'error': 'note_sync_failed',
        'results': [{'id': 'note-a', 'ok': false, 'error': 'note_write_failed'}]}), 502);
    });
    final rows = <Map<String, dynamic>>[{'id': 'note-a', 'base_version': 2}];
    final result = await api.pushNotes(rows, requestId: 'fixture-request', instant: true);
    expect(sent.url.path, '/api/notes/push');
    expect(sent.headers['Authorization'], 'Bearer fixture-session-a');
    expect(jsonDecode(sent.body), {'rows': rows, 'requestId': 'fixture-request', 'mode': 'instant'});
    expect(result.results.single['error'], 'note_write_failed');
  });

  test('cooldown metadata and non-JSON size errors survive decoding', () async {
    var status = 429;
    final api = await client((_) async => status == 429
      ? http.Response('{"error":"sync_cooldown","retry_after_seconds":37}', 429)
      : http.Response('<html>too large</html>', 413));
    await expectLater(api.pushNotes([], requestId: 'fixture-request'), throwsA(isA<ApiException>()
      .having((e) => e.retryAfterSeconds, 'retry interval', 37)));
    status = 413;
    await expectLater(api.pushNotes([], requestId: 'fixture-request'), throwsA(isA<ApiException>()
      .having((e) => e.statusCode, 'status', 413)));
  });

  test('read-all transmits the same App version used by feed reads', () async {
    final paths = <Uri>[];
    final api = await client((request) async {
      paths.add(request.url);
      return http.Response('{"rows":[],"ok":true}', 200);
    });
    await api.notificationsFeed(appVersion: '2.03.5');
    await api.markAllNotificationsRead(appVersion: '2.03.5');
    expect(paths.map((u) => u.queryParameters['app_version']), ['2.03.5', '2.03.5']);
    expect(paths.last.path, '/api/notifications/read-all');
  });

  test('explicit open extends the read route and accepts a legacy response',
      () async {
    final sent = <http.Request>[];
    final api = await client((request) async {
      sent.add(request);
      return http.Response('{"ok":true}', 200);
    });
    await reauthenticate(api);

    await api.markNotificationRead('notice/id');
    await api.markNotificationRead('notice/id', openedByAppVersion: '2.03.9');
    await api.markAllNotificationsRead(appVersion: '2.03.9');
    await api.dismissNotification('notice/id');

    expect(sent.map((r) => r.method), everyElement('POST'));
    expect(sent.map((r) => r.headers['Authorization']),
        everyElement('Bearer fixture-new-session'));
    expect(sent.map((r) => r.url.pathSegments), [
      ['api', 'notifications', 'notice/id', 'read'],
      ['api', 'notifications', 'notice/id', 'read'],
      ['api', 'notifications', 'read-all'],
      ['api', 'notifications', 'notice/id', 'dismiss'],
    ]);
    expect(sent.map((r) => r.url.queryParameters), [
      isEmpty,
      {'opened': '1', 'app_version': '2.03.9'},
      {'app_version': '2.03.9'},
      isEmpty,
    ]);
  });

  test('acknowledgement sends the current bearer and App version', () async {
    late http.Request sent;
    final api = await client((request) async {
      sent = request;
      return http.Response(
        '{"ok":true,"acknowledged_at":"2026-12-22T01:02:03.000Z"}',
        200,
      );
    });
    await reauthenticate(api);
    expect(
      await api.acknowledgeNotification('notice/id', appVersion: '2.03.9'),
      DateTime.utc(2026, 12, 22, 1, 2, 3),
    );
    expect(sent.method, 'POST');
    expect(sent.url.pathSegments, ['api', 'notifications', 'notice/id', 'acknowledge']);
    expect(sent.url.queryParameters, {'app_version': '2.03.9'});
    expect(sent.headers['Authorization'], 'Bearer fixture-new-session');
  });

  test('acknowledgement rejects success responses without a valid receipt',
      () async {
    var body = '';
    final api = await client((_) async => http.Response(body, 200));
    for (body in [
      '[]',
      '{"ok":true}',
      '{"ok":true,"acknowledged_at":42}',
      '{"ok":true,"acknowledged_at":"bad-date"}',
      '{"ok":true,"acknowledged_at":"2026-12-22T01:02:03"}',
      '{"ok":false,"acknowledged_at":"2026-12-22T01:02:03.000Z"}',
    ]) {
      await expectLater(
        api.acknowledgeNotification('notice'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'invalid_response')),
      );
    }
  });
}
