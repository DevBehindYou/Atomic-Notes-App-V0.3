import 'dart:async';
import 'dart:convert';

import 'package:atomic_notes/api/atomic_notes_api.dart';
import 'package:atomic_notes/api/energy_rewards.dart';
import 'package:atomic_notes/page/endpage/energy_page.dart';
import 'package:atomic_notes/page/endpage/energy_rewards_page.dart';
import 'package:atomic_notes/theme/atomic_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fake_energy_store.dart';
import 'support/fake_notes_source.dart';

const _id = '10000000-aaaa-4bbb-8ccc-000000000001';
const _receiptId = '20000000-aaaa-4bbb-8ccc-000000000002';
const _offer = {
  'id': _id,
  'kind': 'welcome',
  'title': 'Welcome gift',
  'coins': 7,
  'ends_at': '2030-03-01T00:00:00.000Z',
};
const _receipt = {
  'reward_id': _id,
  'coins': 7,
  'receipt_id': _receiptId,
  'claimed_at': '2026-12-21T12:00:00Z',
};

http.Response _reply(Object data, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(data)), code);

void _session([String owner = 'a']) {
  FlutterSecureStorage.setMockInitialValues({
    'atomic_api_session_token': 'fixture-$owner',
    'atomic_api_user_id': owner,
  });
}

Future<ApiClient> _client(MockClientHandler handler) async {
  _session();
  final mock = MockClient(handler);
  addTearDown(mock.close);
  final api = ApiClient.forTest(
      client: mock, baseUrl: Uri.parse('https://fixture.invalid/api'));
  await api.init();
  return api;
}

Future<void> _open(
    WidgetTester tester, ApiClient api, FakeEnergyStore store) async {
  await tester.pumpWidget(MaterialApp(
    theme: AtomicTheme.light,
    home: EnergyRewardsPage(api: api, store: store),
  ));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('validates reward kinds, UUIDs, range, UTC dates and receipt binding',
      () {
    for (final kind in [
      'welcome',
      'retention',
      'milestone',
      'compensation',
      'promotion'
    ]) {
      expect(
          EnergyReward.parseList({
            'rewards': [
              {..._offer, 'kind': kind}
            ]
          }).single.kind,
          kind);
    }
    for (final change in [
      {'id': 'not-a-uuid'},
      {'id': _id.replaceFirst('4bbb', '1bbb')},
      {'kind': 'other'},
      {'coins': 0},
      {'coins': 101},
      {'coins': 1.5},
      {'title': ''},
      {'title': 'x' * 81},
      {'title': 'Gift\u202E text'},
      {'title': '<gift>'},
      {'ends_at': '2030-02-30T00:00:00Z'},
      {'ends_at': '2030-03-01T00:00:00'},
    ]) {
      expect(
          () => EnergyReward.parseList({
                'rewards': [
                  {..._offer, ...change}
                ]
              }),
          throwsFormatException);
    }
    expect(
        () => EnergyReward.parseList({
              'rewards': [_offer, _offer]
            }),
        throwsFormatException);
    for (final change in [
      {'reward_id': _receiptId},
      {'receipt_id': 'broken'},
      {'claimed_at': null},
      {'coins': 101},
    ]) {
      expect(() => RewardReceipt.parse({..._receipt, ...change}, _id),
          throwsFormatException);
    }
  });

  test('invalid IDs and simultaneous claims never send another request',
      () async {
    final pending = Completer<http.Response>();
    var calls = 0;
    final api = await _client((request) async {
      calls++;
      return pending.future;
    });
    await expectLater(api.claimEnergyReward('bad'), throwsFormatException);
    final first = api.claimEnergyReward(_id);
    await expectLater(
        api.claimEnergyReward(_id),
        throwsA(isA<ApiException>()
            .having((e) => e.code, 'code', 'reward_claim_busy')));
    pending.complete(_reply(_receipt));
    expect((await first).receiptId, _receiptId);
    expect(calls, 1);
  });

  testWidgets(
      'explicit entry only, one native claim on double tap, refresh and receipt',
      (tester) async {
    final requests = <http.Request>[];
    final pending = Completer<http.Response>();
    final api = await _client((request) async {
      requests.add(request);
      if (request.method == 'POST') return pending.future;
      return _reply({
        'rewards': [_offer]
      });
    });
    final store = FakeEnergyStore();
    await tester.pumpWidget(MaterialApp(
      theme: AtomicTheme.light,
      home: EnergyPage(api: api, store: store, notes: FakeNotesSource()),
    ));
    await tester.pumpAndSettle();
    final entry = find.text('View rewards');
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(requests.single.url.path, '/api/energy/rewards');
    expect(requests.single.method, 'GET');
    expect(requests.single.url.query, isEmpty);
    expect(find.text('Welcome gift'), findsOneWidget);
    final claim = find.text('Claim');
    await tester.tap(claim);
    await tester.tap(claim);
    await tester.pump();
    expect(requests, hasLength(2));
    expect(requests.last.url.path, '/api/energy/rewards/claim');
    expect(requests.last.url.query, isEmpty);
    expect(jsonDecode(requests.last.body), {'reward_id': _id});
    expect(
        requests.every((r) => r.headers['Authorization'] == 'Bearer fixture-a'),
        isTrue);
    pending.complete(_reply(_receipt));
    await tester.pumpAndSettle();
    expect(find.text('Receipt $_receiptId'), findsOneWidget);
    expect(find.text('Claimed 7 Atomic Coins'), findsOneWidget);
    expect(find.text('Claim'), findsNothing);
    expect(requests.map((r) => r.method), ['GET', 'POST', 'GET']);
    expect(store.refreshCalls, 2);
    await tester.tap(find.byTooltip('Refresh rewards'));
    await tester.pumpAndSettle();
    expect(requests, hasLength(4));
    expect(find.text('Receipt $_receiptId'), findsOneWidget);
    await api.init();
    await tester.pump();
    expect(find.text('Receipt $_receiptId'), findsNothing);
  });

  testWidgets(
      'ambiguous claim retries the same ID and keeps receipt if refresh fails',
      (tester) async {
    final bodies = <String>[];
    final api = await _client((request) async {
      if (request.method == 'GET') {
        if (bodies.isNotEmpty) return _reply({}, 503);
        return _reply({
          'rewards': [_offer]
        });
      }
      bodies.add(request.body);
      if (bodies.length == 1) throw http.ClientException('lost reply');
      return _reply(_receipt);
    });
    final store = FakeEnergyStore();
    await _open(tester, api, store);
    await tester.tap(find.text('Claim'));
    await tester.pumpAndSettle();
    expect(store.refreshCalls, 0);
    await tester.tap(find.text('Retry claim'));
    await tester.pumpAndSettle();
    expect(bodies, List.filled(2, jsonEncode({'reward_id': _id})));
    expect(store.refreshCalls, 1);
    expect(find.text('Receipt $_receiptId'), findsOneWidget);
    expect(find.textContaining('Could not load rewards'), findsOneWidget);
  });

  for (final coins in [7, 8]) {
    testWidgets('receipt for $coins coins with wallet offline', (tester) async {
      var posts = 0;
      final api = await _client((request) async {
        if (request.method == 'POST') {
          posts++;
          return _reply({..._receipt, 'coins': coins});
        }
        return _reply({
          'rewards': [if (posts == 0) _offer]
        });
      });
      final store = FakeEnergyStore()..error = 'offline';
      await _open(tester, api, store);
      await tester.tap(find.text('Claim'));
      await tester.pumpAndSettle();
      expect(posts, 1);
      if (coins == 7) {
        expect(find.text('Receipt $_receiptId'), findsOneWidget);
        expect(find.textContaining('Refresh Atomic Energy'), findsOneWidget);
        expect(find.text('Retry claim'), findsNothing);
        expect(store.refreshCalls, 1);
      } else {
        expect(find.text('Retry claim'), findsOneWidget);
        expect(find.textContaining('Receipt'), findsNothing);
        expect(store.refreshCalls, 0);
      }
    });
  }

  for (final (status, code, message) in [
    (409, 'reward_unavailable', 'no longer available'),
    (403, 'operation_denied', 'unavailable for this account'),
    (401, 'session', 'sign-in changed'),
  ]) {
    testWidgets('claim refusal $status never credits or shows a receipt',
        (tester) async {
      final api = await _client((r) async => r.method == 'GET'
          ? _reply({
              'rewards': [_offer]
            })
          : _reply({'error': code}, status));
      final store = FakeEnergyStore();
      await _open(tester, api, store);
      await tester.tap(find.text('Claim'));
      await tester.pumpAndSettle();
      expect(find.textContaining(message), findsOneWidget);
      expect(find.text('Claim'), findsNothing);
      expect(find.textContaining('Receipt'), findsNothing);
      expect(store.refreshCalls, 0);
    });
  }

  for (final owner in ['a', 'b']) {
    testWidgets('delayed claim discarded on session replacement with $owner',
        (tester) async {
      final pending = Completer<http.Response>();
      final api = await _client((r) async {
        if (r.method == 'GET') {
          return _reply({
            'rewards': [_offer]
          });
        }
        return pending.future;
      });
      final store = FakeEnergyStore();
      await _open(tester, api, store);
      await tester.tap(find.text('Claim'));
      await tester.pump();
      _session(owner);
      await api.init();
      await tester.pump();
      expect(find.text('Welcome gift'), findsNothing);
      pending.complete(_reply(_receipt));
      await tester.pumpAndSettle();
      expect(find.textContaining('sign-in changed'), findsOneWidget);
      expect(find.textContaining('Receipt'), findsNothing);
      expect(store.refreshCalls, 0);
    });
  }
}
