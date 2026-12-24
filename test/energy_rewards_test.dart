import 'dart:async';
import 'dart:convert';

import 'package:atomic_notes/api/atomic_notes_api.dart';
import 'package:atomic_notes/api/energy_rewards.dart';
import 'package:atomic_notes/api/reward_update_policy.dart';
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
const _code = '0123456789abcdef0123456789abcdef';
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
const _updateRelease = {
  'release_version': '3.2.0',
  'download_url':
      'https://github.com/DevBehindYou/Atomic-Notes-App-V0.3/releases/tag/v3.2.0',
};
const _optionalUpdate = {..._updateRelease, 'status': 'optional'};
const _requiredUpdate = {..._updateRelease, 'status': 'required'};
const _updateRequiredCopy =
    'Update to use new rewards. Notes and recovery remain available.';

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

RewardUpdatePolicy _policy(MockClientHandler handler) =>
    RewardUpdatePolicy.forTest(
      version: '3.1.0',
      baseUrl: 'https://fixture.invalid/api',
      readBucket: () async => 42,
      openClient: () => MockClient(handler),
    );

Future<void> _open(WidgetTester tester, ApiClient api, FakeEnergyStore store,
    {RewardUpdatePolicy? updatePolicy}) async {
  await tester.pumpWidget(MaterialApp(
    theme: AtomicTheme.light,
    home: EnergyRewardsPage(api: api, store: store, updatePolicy: updatePolicy),
  ));
  await tester.pumpAndSettle();
}

Future<void> _enterCode(WidgetTester tester, [String input = _code]) async {
  await tester.tap(find.text('Redeem code'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), input);
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final withdrawn in [false, true]) {
    testWidgets(
        'required pauses new claims and redemptions, then clears on '
        '${withdrawn ? 'withdrawal' : 'unavailability'}', (tester) async {
      final checks = <http.Request>[];
      final posts = <http.Request>[];
      final api = await _client((request) async {
        if (request.method == 'GET') {
          return _reply({
            'rewards': [_offer]
          });
        }
        posts.add(request);
        return _reply(_receipt);
      });
      final store = FakeEnergyStore();
      await _open(tester, api, store, updatePolicy: _policy((request) async {
        checks.add(request);
        if (checks.length < 3) return _reply(_requiredUpdate);
        return withdrawn ? _reply({'status': 'current'}) : _reply({}, 503);
      }));
      await tester.tap(find.byTooltip('Refresh rewards'));
      await tester.pumpAndSettle();
      expect(checks, isEmpty);
      await tester.tap(find.text('Claim'));
      await tester.pumpAndSettle();
      expect(posts, isEmpty);
      expect(store.refreshCalls, 0);
      expect(find.text(_updateRequiredCopy), findsOneWidget);
      expect(find.text('Recheck and claim'), findsOneWidget);

      await _enterCode(tester);
      expect(checks, hasLength(1));
      await tester.tap(find.text('Recheck and redeem'));
      await tester.pumpAndSettle();
      expect(posts, isEmpty);
      expect(store.refreshCalls, 0);
      expect(find.text(_updateRequiredCopy), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          _code);

      await tester.tap(find.text('Recheck and redeem'));
      await tester.pumpAndSettle();
      expect(checks, hasLength(3));
      expect(posts.single.url.path, '/api/energy/rewards/redeem');
      expect(jsonDecode(posts.single.body), {'code': _code});
      expect(find.text(_updateRequiredCopy), findsNothing);
      expect(find.text('Receipt $_receiptId'), findsOneWidget);
      expect(store.refreshCalls, 1);
    });
  }

  testWidgets(
      'optional survives the receipt and only one admission takes place',
      (tester) async {
    final policyReply = Completer<http.Response>();
    var checks = 0, posts = 0;
    final api = await _client((request) async {
      if (request.method == 'GET') {
        return _reply({
          'rewards': [_offer]
        });
      }
      posts++;
      return _reply(_receipt);
    });
    await _open(tester, api, FakeEnergyStore(),
        updatePolicy: _policy((_) async {
      checks++;
      return policyReply.future;
    }));
    await _enterCode(tester);
    final claim = find.text('Claim');
    await tester.tap(claim);
    await tester.tap(claim);
    await tester.tap(find.text('Redeem'));
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(checks, 1);
    expect(posts, 0);
    policyReply.complete(_reply(_optionalUpdate));
    await tester.pumpAndSettle();
    expect(posts, 1);
    expect(find.text('Receipt $_receiptId'), findsOneWidget);
    expect(find.text('An update is available.'), findsOneWidget);
    expect(find.text('View version 3.2.0 on GitHub'), findsOneWidget);
    expect(find.byTooltip(_optionalUpdate['download_url']!), findsOneWidget);
    expect(find.text(_updateRequiredCopy), findsNothing);
  });

  for (final race in [
    'same-owner sign-in',
    'background and return',
    'dispose'
  ]) {
    testWidgets('new claim admission is fenced on $race', (tester) async {
      final policyReply = Completer<http.Response>();
      var posts = 0, checks = 0;
      final api = await _client((request) async {
        if (request.method == 'GET') {
          return _reply({
            'rewards': [_offer]
          });
        }
        posts++;
        return _reply(_receipt);
      });
      final store = FakeEnergyStore();
      await _open(tester, api, store, updatePolicy: _policy((_) async {
        checks++;
        return policyReply.future;
      }));
      await tester.tap(find.text('Claim'));
      await tester.pump();
      expect(checks, 1);
      switch (race) {
        case 'same-owner sign-in':
          await api.init();
        case 'background and return':
          tester.binding
              .handleAppLifecycleStateChanged(AppLifecycleState.paused);
          tester.binding
              .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        case 'dispose':
          await tester.pumpWidget(const SizedBox.shrink());
      }
      policyReply.complete(_reply(_optionalUpdate));
      await tester.pumpAndSettle();
      expect(posts, 0);
      expect(store.refreshCalls, 0);
      expect(find.text('An update is available.'), findsNothing);
      expect(find.text('Receipt $_receiptId'), findsNothing);
    });
  }

  test('redemption requires a canonical code, sign-in and an exact receipt',
      () async {
    var calls = 0;
    final api = await _client((_) async {
      calls++;
      return _reply(_receipt);
    });
    for (final input in [
      '',
      'f' * 31,
      'f' * 33,
      '$_code\n',
      _code.toUpperCase(),
      _code.replaceFirst('0', 'g'),
      _code.replaceFirst('0', '０'),
      _code.replaceFirst('a', 'а'), // Cyrillic a
    ]) {
      await expectLater(api.redeemEnergyReward(input), throwsFormatException);
    }
    FlutterSecureStorage.setMockInitialValues({});
    await api.init();
    await expectLater(
        api.redeemEnergyReward(_code),
        throwsA(
            isA<ApiException>().having((e) => e.statusCode, 'status', 401)));
    expect(calls, 0);
    for (final change in [
      {'reward_id': _id.replaceFirst('4bbb', '1bbb')},
      {'receipt_id': 'broken'},
      {'coins': 0},
      {'coins': 101},
      {'coins': 1.5},
      {'claimed_at': '2026-02-30T00:00:00Z'},
      {'claimed_at': '2026-12-21T12:00:00'},
      {'code': _code},
    ]) {
      expect(() => RewardReceipt.redemption({..._receipt, ...change}),
          throwsFormatException);
    }
    for (final coins in [1, 100]) {
      final receipt = RewardReceipt.redemption({..._receipt, 'coins': coins});
      expect(receipt.rewardId, _id);
      expect(receipt.coins, coins);
    }
  });

  test(
      'redemption rejects non-200 success and redacts server and client errors',
      () async {
    var calls = 0;
    final api = await _client((_) async {
      if (++calls == 1) return _reply(_receipt, 201);
      if (calls == 2) return _reply({'error': _code}, 500);
      throw http.ClientException(_code);
    });
    for (final status in [201, 500, 0]) {
      await expectLater(
          api.redeemEnergyReward(_code),
          throwsA(isA<ApiException>()
              .having((e) => e.statusCode, 'status', status)
              .having((e) => e.toString(), 'message', isNot(contains(_code)))));
    }
  });

  testWidgets('masked optional form validates locally and submits only once',
      (tester) async {
    final pending = Completer<http.Response>();
    final posts = <http.Request>[];
    final api = await _client((request) async {
      if (request.method == 'GET') return _reply({'rewards': []});
      posts.add(request);
      return pending.future;
    });
    final store = FakeEnergyStore()..error = 'offline';
    await _open(tester, api, store);
    expect(find.byType(TextField), findsNothing);
    await _enterCode(tester, 'g$_code');
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.obscureText, isTrue);
    expect(field.autofillHints, isNull);
    expect(field.enableIMEPersonalizedLearning, isFalse);
    expect(field.enableSuggestions, isFalse);
    expect(field.autocorrect, isFalse);
    expect(field.decoration!.labelText, 'Reward code');
    await tester.tap(find.text('Redeem'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter 32'), findsOneWidget);
    expect(posts, isEmpty);
    await tester.enterText(
        find.byType(TextField), ' 01234567-89ABCDEF 01234567-89abcdef ');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Redeem'));
    await tester.tap(find.text('Redeem'));
    await tester.pump();
    await expectLater(
        api.claimEnergyReward(_id),
        throwsA(isA<ApiException>()
            .having((e) => e.code, 'code', 'reward_claim_busy')));
    final post = posts.single;
    expect(post.method, 'POST');
    expect(post.url.toString(),
        'https://fixture.invalid/api/energy/rewards/redeem');
    expect(post.headers['Authorization'], 'Bearer fixture-a');
    expect(jsonDecode(post.body), {'code': _code});
    pending.complete(_reply(_receipt));
    await tester.pumpAndSettle();
    expect(field.controller!.text, isEmpty);
    expect(find.text('Receipt $_receiptId'), findsOneWidget);
    expect(find.textContaining('Refresh Atomic Energy'), findsOneWidget);
    expect(store.refreshCalls, 1);
  });

  testWidgets('lost reply retries only the same code and never claims an offer',
      (tester) async {
    var checks = 0;
    final posts = <http.Request>[];
    final api = await _client((request) async {
      if (request.method == 'GET') {
        return _reply({
          'rewards': [_offer]
        });
      }
      posts.add(request);
      if (posts.length == 1) throw http.ClientException('lost reply');
      return _reply(_receipt);
    });
    final store = FakeEnergyStore();
    await _open(tester, api, store, updatePolicy: _policy((_) async {
      checks++;
      return _reply(posts.isEmpty ? {'status': 'current'} : _requiredUpdate);
    }));
    await _enterCode(tester);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(store.refreshCalls, 0);
    await tester.tap(find.text('Claim'));
    await tester.pumpAndSettle();
    expect(posts, hasLength(1));
    await tester.tap(find.text('Retry redemption'));
    await tester.pumpAndSettle();
    expect(posts.map((r) => r.url.path),
        List.filled(2, '/api/energy/rewards/redeem'));
    expect(
        posts.map((r) => r.body), List.filled(2, jsonEncode({'code': _code})));
    expect(checks, 1);
    expect(find.text('Receipt $_receiptId'), findsOneWidget);
    expect(find.text('Claim'), findsNothing);
    expect(store.refreshCalls, 1);
  });

  for (final (status, code, message) in [
    (400, 'invalid_request', 'Check the reward code'),
    (401, 'invalid_token', 'sign-in changed'),
    (403, 'operation_denied', 'unavailable for this account'),
    (403, 'owner_mismatch', 'unavailable for this account'),
    (409, 'reward_unavailable', 'no longer available'),
  ]) {
    testWidgets('redemption refuses $code without fallback or retention',
        (tester) async {
      final paths = <String>[];
      final api = await _client((request) async {
        if (request.method == 'GET') {
          return _reply({
            'rewards': [_offer]
          });
        }
        paths.add(request.url.path);
        return _reply({'error': code, 'detail': _code}, status);
      });
      final store = FakeEnergyStore();
      await _open(tester, api, store);
      await _enterCode(tester);
      final field = tester.widget<TextField>(find.byType(TextField));
      await tester.tap(find.text('Redeem'));
      await tester.pumpAndSettle();
      expect(paths, ['/api/energy/rewards/redeem']);
      expect(field.controller!.text, isEmpty);
      expect(find.textContaining(_code), findsNothing);
      expect(find.textContaining(message), findsOneWidget);
      expect(find.text('Retry redemption'), findsNothing);
      expect(find.textContaining('Receipt'), findsNothing);
      expect(store.refreshCalls, 0);
    });
  }

  testWidgets('cancel clears input and Back still refreshes a confirmed wallet',
      (tester) async {
    final pending = Completer<http.Response>();
    final api = await _client((request) async =>
        request.method == 'GET' ? _reply({'rewards': []}) : pending.future);
    final store = FakeEnergyStore();
    await _open(tester, api, store);
    await _enterCode(tester);
    final field = tester.widget<TextField>(find.byType(TextField));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(field.controller!.text, isEmpty);
    await _enterCode(tester);
    await tester.tap(find.text('Redeem'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(field.controller!.text, isEmpty);
    pending.complete(_reply(_receipt));
    await tester.pumpAndSettle();
    expect(store.refreshCalls, 1);
  });

  for (final submit in [false, true]) {
    testWidgets(
        'session change clears code and rejects stale receipt (submitted $submit)',
        (tester) async {
      final pending = Completer<http.Response>();
      final api = await _client((request) async =>
          request.method == 'GET' ? _reply({'rewards': []}) : pending.future);
      final store = FakeEnergyStore();
      await _open(tester, api, store);
      await _enterCode(tester);
      final field = tester.widget<TextField>(find.byType(TextField));
      if (submit) {
        await tester.tap(find.text('Redeem'));
        await tester.pump();
      }
      await api.init();
      expect(field.controller!.text, isEmpty);
      pending.complete(_reply(_receipt));
      await tester.pumpAndSettle();
      expect(find.textContaining('sign-in changed'), findsOneWidget);
      expect(find.textContaining('Receipt'), findsNothing);
      expect(store.refreshCalls, 0);
    });
  }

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
    var checks = 0;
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
    await _open(tester, api, store, updatePolicy: _policy((_) async {
      checks++;
      return _reply(bodies.isEmpty ? _optionalUpdate : _requiredUpdate);
    }));
    await tester.tap(find.text('Claim'));
    await tester.pumpAndSettle();
    expect(store.refreshCalls, 0);
    await tester.tap(find.text('Retry claim'));
    await tester.pumpAndSettle();
    expect(bodies, List.filled(2, jsonEncode({'reward_id': _id})));
    expect(checks, 1);
    expect(find.text('An update is available.'), findsOneWidget);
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
