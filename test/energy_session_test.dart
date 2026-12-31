import 'dart:async';

import 'package:atomic_notes/api/atomic_notes_api.dart';
import 'package:atomic_notes/database/energy_models.dart';
import 'package:atomic_notes/database/energy_service.dart';
import 'package:atomic_notes/database/note_quota.dart';
import 'package:flutter_test/flutter_test.dart';

class WalletApi implements ApiClient {
  String? user = 'a';
  int revision = 0;
  final requests = <Completer<Map<String, dynamic>>>[];
  Completer<Map<String, dynamic>>? purchase;
  @override
  String? get currentUserId => user;
  @override
  int get sessionRevision => revision;
  @override
  Future<Map<String, dynamic>> energyState() {
    final request = Completer<Map<String, dynamic>>();
    requests.add(request);
    return request.future;
  }
  @override
  Future<Map<String, dynamic>> upgradeNoteLimit(int fromLimit, {String? policyVersion, int? targetLimit}) {
    purchase = Completer<Map<String, dynamic>>();
    return purchase!.future;
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> wallet(int coins, int limit) => {
  'wallet': {'coins': coins, 'energy': 20, 'energy_cap': 120, 'note_limit': limit},
  'history': <dynamic>[],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late WalletApi api;
  late EnergyService service;
  setUp(() async { await NoteQuota.reset(); api = WalletApi(); service = EnergyService.forTest(api); });
  tearDown(() async { service.dispose(); await NoteQuota.reset(); });

  test('storage ends independently of the 365-day coin term', () async {
    final until = DateTime.now().toUtc().add(const Duration(days: 180));
    final pending = service.refresh();
    api.requests.single.complete({
      ...wallet(3, 200),
      'note_limit_expires_at': until.toIso8601String(),
      'limits': {'note_limit_duration_days': 180, 'coin_validity_days': 365},
    });
    await pending;
    expect(service.limits.capacityDays, 180);
    expect(service.limits.annualCoins, isTrue);
    expect(service.wallet.noteLimitExpiresAt?.toUtc(), until);
    expect(NoteQuota.limitFor('a'), 200);
    expect(NoteQuota.limitFor('b'), 30);
    await NoteQuota.setLimit(200, owner: 'a', expiresAt: DateTime.utc(2000));
    expect(NoteQuota.limitFor('a'), 30);
  });

  test('wallet history keeps valid rows alongside unfamiliar classification fields',
      () async {
    final pending = service.refresh();
    api.requests.single.complete({
      ...wallet(3, 40),
      'history': [
        {
          'id': 'future',
          'kind': 'new_coin_event',
          'coins_delta': '2',
          'note': 'Coin credit',
        },
        {'id': 'legacy', 'kind': 4, 'energy_delta': -2, 'note': null},
        {'id': 'missing-kind', 'coins_delta': -3},
        {'id': 'grant', 'kind': 'daily_grant', 'energy_delta': 20, 'note': 4},
        {'id': 'upgrade', 'kind': 'purchase', 'coins_delta': -10},
      ],
    });
    await pending;

    expect(service.error, isNull);
    expect(service.coins, 3);
    expect(service.history.map((tx) => tx.id),
        ['future', 'legacy', 'missing-kind', 'grant', 'upgrade']);
    expect(service.history.map((tx) => tx.kind), [
      EnergyTxKind.unknown,
      EnergyTxKind.unknown,
      EnergyTxKind.unknown,
      EnergyTxKind.dailyGrant,
      EnergyTxKind.purchase,
    ]);
    expect(service.history.first.coinsDelta, 2);
    expect(service.history.first.note, 'Coin credit');
    expect(service.history[1].energyDelta, -2);
    expect(service.history[3].note, isNull);
  });

  test('rate refreshes and downlevel responses replace the advertised grant',
      () async {
    for (final amount in [20, 21, 20, null]) {
      final pending = service.refresh();
      api.requests.last.complete({
        ...wallet(3, 40),
        if (amount != null)
          'limits': {
            'daily_grant_energy': amount,
            'daily_grant_interval_seconds': 86400,
          },
      });
      await pending;
      expect(service.limits.dailyGrantEnergy, amount);
      expect(service.limits.dailyGrantIntervalSeconds,
          amount == null ? null : 86400);
      expect(service.energy, 20);
    }
  });

  test('a policy without a wallet cannot supply a rate for another owner',
      () async {
    final pending = service.init();
    api.requests.single.complete({
      'wallet': null,
      'history': <dynamic>[],
      'limits': {
        'daily_grant_energy': 21,
        'daily_grant_interval_seconds': 86400,
      },
    });
    await pending;
    expect(service.hasLoaded, isFalse);
    expect(service.limits.dailyGrantEnergy, isNull);
    expect(service.wallet, Wallet.empty);
  });

  test('older and malformed policies keep the cap without quoting a rate', () {
    for (final (amount, seconds) in [
      (null, null),
      (21, null),
      (null, 86400),
      (0, 86400),
      (-1, 86400),
      (21.5, 86400),
      ('21', 86400),
      (21, 0),
      (21, -1),
      (21, '86400'),
    ]) {
      final limits = EnergyLimits.fromMap({
        'sync_standard_cost': 7,
        if (amount != null) 'daily_grant_energy': amount,
        if (seconds != null) 'daily_grant_interval_seconds': seconds,
      });
      expect(limits.dailyGrantDescription(150),
          'Daily grants refill your energy up to 150.',
          reason: 'amount=$amount seconds=$seconds');
      expect(limits.syncStandardCost, 7);
    }
  });

  test('a change in interval alone updates the grant description', () {
    EnergyLimits? previous;
    for (final (seconds, interval) in [
      (86400, '24 hours'),
      (3600, '1 hour'),
      (5400, '90 minutes'),
      (61, '61 seconds'),
    ]) {
      final limits = EnergyLimits.fromMap({
        'daily_grant_energy': 21,
        'daily_grant_interval_seconds': seconds,
      });
      expect(limits, isNot(previous));
      expect(limits.dailyGrantDescription(150),
          '+21 energy every $interval, up to 150.');
      previous = limits;
    }
  });

  test('offline refresh retains the last policy only for its wallet owner',
      () async {
    final initial = service.init();
    api.requests.single.complete({
      'wallet': {
        'energy': 149, 'energy_cap': 150, 'note_limit': 40, 'coins': 3,
      },
      'history': <dynamic>[],
      'limits': {
        'daily_grant_energy': 21,
        'daily_grant_interval_seconds': 86400,
      },
    });
    await initial;
    final retry = service.refresh();
    api.requests.last.completeError(Exception('Failed host lookup'));
    await retry;
    expect(service.error, 'You appear to be offline.');
    expect(service.energy, 149);
    expect(service.limits.dailyGrantDescription(service.energyCap),
        '+21 energy every 24 hours, up to 150.');
    expect(NoteQuota.limit, 40);

    final stale = service.refresh();
    final staleRequest = api.requests.last;
    api.user = 'b';
    api.revision++;
    final other = service.refresh();
    expect(service.limits.dailyGrantEnergy, isNull);
    expect(service.wallet, Wallet.empty);
    expect(service.hasLoaded, isFalse);
    api.requests.last.completeError(Exception('Failed host lookup'));
    await other;
    staleRequest.complete({
      ...wallet(999, 100),
      'limits': {
        'daily_grant_energy': 20,
        'daily_grant_interval_seconds': 86400,
      },
    });
    await stale;
    expect(service.limits, const EnergyLimits());
    expect(service.wallet, Wallet.empty);
    expect(service.error, 'You appear to be offline.');
    expect(NoteQuota.limit, 30);
  });

  test('R9 old account refresh cannot alter the new wallet quota or loading flag', () async {
    final old = service.refresh();
    service.clear();
    api.user = 'b'; api.revision++;
    final current = service.refresh();
    api.requests[0].complete(wallet(999, 100));
    await old;
    expect(service.coins, 0);
    expect(NoteQuota.limit, 30);
    expect(service.loading, isTrue);
    api.requests[1].complete(wallet(3, 40));
    await current;
    expect(service.coins, 3);
    expect(NoteQuota.limit, 40);
    expect(service.loading, isFalse);
  });

  test('R9 re-login to the same account invalidates an earlier refresh', () async {
    final old = service.refresh();
    service.clear(); api.revision++;
    api.requests.single.complete(wallet(999, 100));
    await old;
    expect(service.coins, 0);
    expect(NoteQuota.limit, 30);
    expect(service.hasLoaded, isFalse);
  });

  test('R9 overlapping refreshes keep the newest result', () async {
    final old = service.refresh(), current = service.refresh();
    api.requests[1].complete(wallet(4, 50));
    await current;
    api.requests[0].complete(wallet(999, 100));
    await old;
    expect(service.coins, 4);
    expect(NoteQuota.limit, 50);
  });

  test('R9 a delayed purchase cannot adopt its result after account switch', () async {
    final result = service.upgradeNoteLimit();
    service.clear(); api.user = 'b'; api.revision++;
    api.purchase!.complete(wallet(99, 100));
    expect(await result, 'Your session changed. Please retry.');
    expect(service.coins, 0);
    expect(NoteQuota.limit, 30);
    expect(api.requests, isEmpty);
  });
}
