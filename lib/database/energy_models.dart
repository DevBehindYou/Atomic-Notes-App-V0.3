// Data models for Atomic Energy + Atomic Coins.
//
// Plain value types with no Supabase/Flutter coupling, mirroring how
// `Note`/`TodoItem` stay separate from the repository. All balance mutation
// lives server-side (see supabase/migrations/006_energy.sql); these just carry
// what the client reads back.

import 'package:equatable/equatable.dart';

/// The public kind codes in the Energy history response.
enum EnergyTxKind {
  dailyGrant,
  convert,
  spend,
  purchase,
  adminAdjust,
  unknown;

  static EnergyTxKind fromRaw(String? raw) {
    switch (raw) {
      case 'daily_grant':
        return EnergyTxKind.dailyGrant;
      case 'convert':
        return EnergyTxKind.convert;
      case 'spend':
        return EnergyTxKind.spend;
      case 'purchase':
        return EnergyTxKind.purchase;
      case 'admin_adjust':
        return EnergyTxKind.adminAdjust;
      default:
        return EnergyTxKind.unknown;
    }
  }

  /// Human label for the history row.
  String get label {
    switch (this) {
      case EnergyTxKind.dailyGrant:
        return 'Energy grant';
      case EnergyTxKind.convert:
        return 'Coins converted';
      case EnergyTxKind.spend:
        return 'Energy used';
      case EnergyTxKind.adminAdjust:
        return 'Adjustment';
      case EnergyTxKind.purchase:
      case EnergyTxKind.unknown:
        return 'Transaction';
    }
  }
}

/// A single balance-changing event, read from `energy_ledger`.
class EnergyTx extends Equatable {
  final String id;
  final EnergyTxKind kind;
  final int coinsDelta;
  final int energyDelta;
  final int resultingCoins;
  final int resultingEnergy;
  final String? note;
  final DateTime createdAt;

  const EnergyTx({
    required this.id,
    required this.kind,
    required this.coinsDelta,
    required this.energyDelta,
    required this.resultingCoins,
    required this.resultingEnergy,
    required this.note,
    required this.createdAt,
  });

  @override
  List<Object?> get props => [
        id,
        kind,
        coinsDelta,
        energyDelta,
        resultingCoins,
        resultingEnergy,
        note,
        createdAt,
      ];

  factory EnergyTx.fromMap(Map<String, dynamic> m) {
    int asInt(dynamic v) => v is int ? v : int.tryParse('${v ?? 0}') ?? 0;
    final kind = m['kind'];
    final note = m['note'];
    return EnergyTx(
      id: '${m['id']}',
      kind: EnergyTxKind.fromRaw(kind is String ? kind : null),
      coinsDelta: asInt(m['coins_delta']),
      energyDelta: asInt(m['energy_delta']),
      resultingCoins: asInt(m['resulting_coins']),
      resultingEnergy: asInt(m['resulting_energy']),
      note: note is String ? note : null,
      createdAt:
          DateTime.tryParse('${m['created_at']}')?.toLocal() ?? DateTime.now(),
    );
  }
}

/// Server-authoritative batch snapshot. Dates are displayed locally, never used to authorize spending.
class CoinBatch extends Equatable {
  const CoinBatch({required this.id, required this.source, required this.amount,
    required this.remaining, required this.creditedAt, this.expiresAt});
  final String id, source;
  final int amount, remaining;
  final DateTime creditedAt;
  final DateTime? expiresAt;
  factory CoinBatch.fromMap(Map<String, dynamic> m) => CoinBatch(
    id: m['id'] as String, source: m['source'] as String,
    amount: (m['amount'] as num).toInt(), remaining: (m['remaining'] as num).toInt(),
    creditedAt: DateTime.parse(m['credited_at'] as String).toLocal(),
    expiresAt: m['expires_at'] == null ? null : DateTime.parse(m['expires_at'] as String).toLocal());
  @override
  List<Object?> get props => [id, source, amount, remaining, creditedAt, expiresAt];
}

class CoinDetails extends Equatable {
  const CoinDetails({required this.nonExpiring, required this.nextExpiryCoins,
    required this.serverTime, required this.rows, this.nextExpiryAt, this.nextCursor});
  final int nonExpiring, nextExpiryCoins;
  final DateTime serverTime;
  final DateTime? nextExpiryAt;
  final List<CoinBatch> rows;
  final String? nextCursor;
  factory CoinDetails.fromMap(Map<String, dynamic> m) => CoinDetails(
    nonExpiring: (m['non_expiring_coins'] as num).toInt(),
    nextExpiryCoins: (m['next_expiry_coins'] as num).toInt(),
    serverTime: DateTime.parse(m['server_time'] as String).toLocal(),
    nextExpiryAt: m['next_expiry_at'] == null ? null : DateTime.parse(m['next_expiry_at'] as String).toLocal(),
    rows: (m['rows'] as List).map((r) => CoinBatch.fromMap(Map<String, dynamic>.from(r as Map))).toList(),
    nextCursor: m['next_cursor'] as String?);
  CoinDetails append(CoinDetails next) => CoinDetails(nonExpiring: next.nonExpiring,
    nextExpiryCoins: next.nextExpiryCoins, serverTime: next.serverTime, nextExpiryAt: next.nextExpiryAt,
    rows: [...rows, ...next.rows.where((n) => !rows.any((old) => old.id == n.id))], nextCursor: next.nextCursor);
  @override
  List<Object?> get props => [nonExpiring, nextExpiryCoins, serverTime, nextExpiryAt, rows, nextCursor];
}

/// The current balances, read from the `atomicuser` row.
class Wallet extends Equatable {
  final int coins;
  final int energy;
  final int energyCap;
  final DateTime? lastDailyGrantAt;

  /// How many notes this account may hold, as the Server enforces it.
  final int noteLimit;
  final DateTime? noteLimitExpiresAt;
  final CoinDetails? coinDetails;

  const Wallet({
    required this.coins,
    required this.energy,
    required this.energyCap,
    required this.lastDailyGrantAt,
    this.noteLimit = 30,
    this.noteLimitExpiresAt,
    this.coinDetails,
  });

  @override
  List<Object?> get props =>
      [coins, energy, energyCap, lastDailyGrantAt, noteLimit, noteLimitExpiresAt, coinDetails];

  Wallet withCoinDetails(CoinDetails details, int currentCoins) => Wallet(coins: currentCoins,
    energy: energy, energyCap: energyCap, lastDailyGrantAt: lastDailyGrantAt,
    noteLimit: noteLimit, noteLimitExpiresAt: noteLimitExpiresAt, coinDetails: details);

  /// Empty wallet used before the first load / for a fresh account.
  static const Wallet empty =
      Wallet(coins: 0, energy: 0, energyCap: 120, lastDailyGrantAt: null);

  /// 0..1 fill for the energy bar.
  double get energyFraction =>
      energyCap <= 0 ? 0 : (energy / energyCap).clamp(0.0, 1.0);

  factory Wallet.fromMap(Map<String, dynamic> m) {
    int asInt(dynamic v, [int fallback = 0]) =>
        v is int ? v : int.tryParse('${v ?? fallback}') ?? fallback;
    return Wallet(
      coinDetails: m['coin_details'] is Map && m['coin_details']['enabled'] == true
          ? CoinDetails.fromMap(Map<String, dynamic>.from(m['coin_details'] as Map)) : null,
      coins: asInt(m['coins']),
      energy: asInt(m['energy']),
      energyCap: asInt(m['energy_cap'], 120),
      noteLimit: asInt(m['note_limit'], 30),
      noteLimitExpiresAt: DateTime.tryParse('${m['note_limit_expires_at']}')?.toLocal(),
      lastDailyGrantAt: m['last_daily_grant_at'] == null
          ? null
          : DateTime.tryParse('${m['last_daily_grant_at']}')?.toLocal(),
    );
  }
}

/// One note-capacity tier the Server sells. [costCoins] is what it takes to reach [limit] from the
/// tier before it; 0 on the free starting tier. [name] is a particle, biggest at the top: Tachyon,
/// Antimatter, Monopole, Strangelet.
class NoteLimitTier extends Equatable {
  final int limit;
  final String name;
  final int costCoins;

  const NoteLimitTier({
    required this.limit,
    required this.name,
    required this.costCoins,
  });

  @override
  List<Object?> get props => [limit, name, costCoins];

  factory NoteLimitTier.fromMap(Map<String, dynamic> m) {
    int asInt(String key) {
      final v = m[key];
      return v is num ? v.toInt() : 0;
    }

    return NoteLimitTier(
      limit: asInt('limit'),
      name: m['name'] as String? ?? '',
      costCoins: asInt('cost_coins'),
    );
  }
}

/// The prices and ceilings the Server enforces, sent with the wallet so the App
/// shows what will really happen. The defaults are used until the first load.
class EnergyLimits extends Equatable {
  final int noteLimitFree;
  final int noteLimitCeiling;
  final int? capacityDays;
  final bool annualCoins;
  final bool directGod;

  NoteLimitTier? directUpgrade(int current) {
    if (!directGod || capacityDays != 180 || policyVersion == null || current >= 200) {
      return null;
    }
    final god = tierFor(200);
    return god?.name == 'God' && god?.costCoins == 50 ? god : null;
  }

  /// Every note-capacity tier in order, free tier first. The Server sends this; the
  /// constant here is only what a fresh install shows before the first load.
  final List<NoteLimitTier> noteLimitTiers;
  static const maxIntervalSeconds = 10080 * 60;
  final int coinToEnergy;
  final String? policyVersion;
  final int syncStandardCost;
  final int syncInstantCost;
  int get manualSyncCost => syncInstantCost > 10 ? 10 : syncInstantCost;
  final int syncStandardIntervalSeconds;
  final int? dailyGrantEnergy;
  final int? dailyGrantIntervalSeconds;

  const EnergyLimits({
    this.noteLimitFree = 30,
    this.noteLimitCeiling = 100,
    this.capacityDays,
    this.annualCoins = false,
    this.directGod = false,
    this.noteLimitTiers = _defaultTiers,
    this.coinToEnergy = 40,
    this.policyVersion,
    this.syncStandardCost = 5,
    this.syncInstantCost = 10,
    this.syncStandardIntervalSeconds = 3600,
    this.dailyGrantEnergy,
    this.dailyGrantIntervalSeconds,
  });

  static const _defaultTiers = <NoteLimitTier>[
    NoteLimitTier(limit: 30, name: 'Tachyon', costCoins: 0),
    NoteLimitTier(limit: 40, name: 'Antimatter', costCoins: 10),
    NoteLimitTier(limit: 50, name: 'Monopole', costCoins: 20),
    NoteLimitTier(limit: 100, name: 'Strangelet', costCoins: 30),
  ];

  @override
  List<Object?> get props => [
        noteLimitFree,
        noteLimitCeiling,
        capacityDays,
        annualCoins,
        directGod,
        noteLimitTiers,
        coinToEnergy,
        policyVersion,
        syncStandardCost,
        syncInstantCost,
        syncStandardIntervalSeconds,
        dailyGrantEnergy,
        dailyGrantIntervalSeconds,
      ];

  String dailyGrantDescription(int capacity) {
    final grant = dailyGrantEnergy;
    final seconds = dailyGrantIntervalSeconds;
    if (grant == null || grant <= 0 || seconds == null || seconds <= 0) {
      return 'Daily grants refill your energy up to $capacity.';
    }
    return '+$grant energy every ${_interval(seconds)}, up to $capacity.';
  }

  String get standardInterval => _interval(syncStandardIntervalSeconds);

  static String _interval(int seconds) {
    if (seconds % 3600 == 0) {
      final hours = seconds ~/ 3600;
      return "$hours hour${hours == 1 ? '' : 's'}";
    }
    final minutes = seconds % 60 == 0;
    final count = minutes ? seconds ~/ 60 : seconds;
    final unit = minutes ? 'minute' : 'second';
    return '$count $unit${count == 1 ? '' : 's'}';
  }

  /// A previously purchased limit need not appear in today's price list.
  NoteLimitTier? tierAfter(int currentLimit) {
    for (final tier in noteLimitTiers) {
      if (tier.limit > currentLimit && tier.limit <= noteLimitCeiling) {
        return tier;
      }
    }
    return null;
  }

  /// The tier that grants exactly [limit], or null if nothing matches.
  NoteLimitTier? tierFor(int limit) {
    final i = noteLimitTiers.indexWhere((t) => t.limit == limit);
    return i < 0 ? null : noteLimitTiers[i];
  }

  factory EnergyLimits.fromMap(Map<String, dynamic> m) {
    int? positiveInt(String key, int max) {
      final value = m[key];
      return value is int && value > 0 && value <= max ? value : null;
    }

    final version = m['policy_version'];
    const d = EnergyLimits();
    final rawTiers = m['note_limit_tiers'];
    final tiers = rawTiers is List
        ? rawTiers
            .whereType<Map>()
            .map((e) => NoteLimitTier.fromMap(Map<String, dynamic>.from(e)))
            .toList()
        : const <NoteLimitTier>[];

    final available = tiers.isEmpty ? d.noteLimitTiers : tiers;
    final ceiling = positiveInt('note_limit_ceiling', 1000) ?? available.last.limit;
    return EnergyLimits(
      noteLimitFree: positiveInt('note_limit_free', 1000) ?? d.noteLimitFree,
      noteLimitCeiling: ceiling,
      capacityDays: positiveInt('note_limit_duration_days', 3650),
      annualCoins: m['coin_validity_days'] == 365,
      directGod: m['note_limit_direct_targets'] is List &&
          (m['note_limit_direct_targets'] as List).contains(200),
      noteLimitTiers: available.where((t) => t.limit <= ceiling).toList(),
      policyVersion: version is String && RegExp(r'^[0-9a-f]{16}$').hasMatch(version)
          ? version : null,
      coinToEnergy: positiveInt('coin_to_energy', 120) ?? d.coinToEnergy,
      syncStandardCost: positiveInt('sync_standard_cost', 120) ?? d.syncStandardCost,
      syncInstantCost: positiveInt('sync_instant_cost', 120) ?? d.syncInstantCost,
      syncStandardIntervalSeconds: positiveInt(
          'sync_standard_interval_seconds', maxIntervalSeconds) ?? d.syncStandardIntervalSeconds,
      dailyGrantEnergy: positiveInt('daily_grant_energy', 120),
      dailyGrantIntervalSeconds: positiveInt('daily_grant_interval_seconds', maxIntervalSeconds),
    );
  }
}
