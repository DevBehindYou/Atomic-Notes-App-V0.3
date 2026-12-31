import 'dart:async';

import 'package:atomic_notes/api/atomic_notes_api.dart';
import 'package:atomic_notes/database/energy_models.dart';
import 'package:atomic_notes/database/energy_store.dart';
import 'package:atomic_notes/database/note_quota.dart';
import 'package:flutter/foundation.dart';

/// Single source of truth for Atomic Energy + Atomic Coins on the client.
///
/// Same shape as [NotesRepository]/[Vault]: a singleton [ChangeNotifier] that
/// reads server-authoritative balances and never computes its own. Every
/// mutation goes through the server's Energy API (a Node/MongoDB port of the
/// original SECURITY DEFINER RPCs — see the server's src/lib/energy.ts); the
/// client can read the balance but the server is what changes it.
///
/// Modular by design: other features call [convertCoins] and
/// [upgradeNoteLimit] without importing the Energy screen. Sync is charged by
/// the Server itself when it runs, so nothing here spends energy.
class EnergyService extends ChangeNotifier implements EnergyStore {
  EnergyService._([ApiClient? api]) : _api = api ?? ApiClient.instance;

  @visibleForTesting
  factory EnergyService.forTest(ApiClient api) => EnergyService._(api);
  static final EnergyService instance = EnergyService._();

  final ApiClient _api;
  int _generation = 0;
  int _refreshRequest = 0;
  String? get _uid => _api.currentUserId;

  Wallet _wallet = Wallet.empty;
  EnergyLimits _limits = const EnergyLimits();
  List<EnergyTx> _history = const [];
  bool _loading = false;
  String? _error;
  String? _boundUser;

  @override
  Wallet get wallet => _foreignOwner ? Wallet.empty : _wallet;
  bool get _foreignOwner => _boundUser != null && _boundUser != _uid;

  /// The prices and ceilings the Server enforces.
  @override
  EnergyLimits get limits => _foreignOwner ? const EnergyLimits() : _limits;
  @override
  List<EnergyTx> get history => _foreignOwner ? const [] : _history;
  @override
  bool get loading => _loading;
  @override
  String? get error => _error;
  @override
  bool get hasLoaded => _boundUser != null && _boundUser == _uid;

  int get coins => wallet.coins;
  int get energy => wallet.energy;
  int get energyCap => wallet.energyCap;

  /// How many notes the account may hold, as the Server reports it.
  int get noteLimit => wallet.noteLimit;

  /// The tier the next purchase reaches, or null at the ceiling.
  NoteLimitTier? get nextTier => limits.tierAfter(noteLimit);

  /// A further tier can be bought.
  bool get canRaiseNoteLimit => nextTier != null;

  /// There are enough coins for the next tier.
  bool get canAffordNoteLimit {
    final tier = nextTier;
    return tier != null && coins >= tier.costCoins;
  }

  /// The limit after the next purchase.
  int get nextNoteLimit => nextTier?.limit ?? noteLimit;

  // ---- lifecycle --------------------------------------------------------

  /// GET /energy creates the wallet and applies any grant on the Server clock.
  Future<void> init() => refresh();

  /// Drop in-memory balances (called on logout by SessionGuard).
  void clear() {
    _generation++;
    _refreshRequest++;
    _loading = false;
    _wallet = Wallet.empty;
    _limits = const EnergyLimits();
    _history = const [];
    _error = null;
    _boundUser = null;
    unawaited(NoteQuota.reset());
    notifyListeners();
  }

  // ---- reads ------------------------------------------------------------

  @override
  Future<void> refresh() async {
    final uid = _uid;
    // A sync can refresh before splash does. Retain the last known wallet and
    // policy through offline retries only while they belong to this account.
    if (_boundUser != null && uid != _boundUser) clear();
    if (uid == null) return;
    if (_boundUser == null) NoteQuota.bindOwner(uid);
    final generation = _generation;
    final revision = _api.sessionRevision;
    final request = ++_refreshRequest;
    bool current() => uid == _uid && generation == _generation &&
        revision == _api.sessionRevision && request == _refreshRequest;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final state = await _api.energyState();
      if (!current()) return;
      _adopt(state);
      _history = (state['history'] as List)
          .map((e) => EnergyTx.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (e) {
      if (!current()) return;
      _error = _friendly(e);
      debugPrint('EnergyService.refresh failed: $e');
    } finally {
      if (current()) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  bool _loadingBatches = false;
  @override
  Future<String?> loadMoreCoinBatches() async {
    final details = wallet.coinDetails;
    if (_loadingBatches || details?.nextCursor == null) return null;
    final uid = _uid, revision = _api.sessionRevision, generation = _generation;
    final refreshRequest = _refreshRequest;
    _loadingBatches = true;
    try {
      final result = await _api.coinBatches(cursor: details!.nextCursor);
      if (uid != _uid || revision != _api.sessionRevision || generation != _generation || refreshRequest != _refreshRequest) {
        return 'Your balance changed. Refresh and try again.';
      }
      _wallet = _wallet.withCoinDetails(details.append(CoinDetails.fromMap(result)), (result['coins'] as num).toInt());
      notifyListeners();
      return null;
    } catch (e) {
      return _friendly(e);
    } finally {
      _loadingBatches = false;
    }
  }

  @override
  Future<String?> retryPendingConversion() async {
    final uid = _uid, revision = _api.sessionRevision, generation = _generation;
    try {
      final amount = await _api.pendingCoinConversion();
      if (uid != _uid || revision != _api.sessionRevision || generation != _generation) return 'Your session changed. Please retry.';
      if (amount == null) return 'No unconfirmed conversion.';
      return await convertCoins(amount);
    } catch (e) { return _friendly(e); }
  }

  // ---- mutations (server-authoritative) --------------------------------

  /// Convert [coins] Atomic Coins into Energy. Returns null on success, or a
  /// user-facing error string (insufficient coins, cap overflow, ...).
  @override
  Future<String?> convertCoins(int coins) async {
    final uid = _uid;
    final revision = _api.sessionRevision;
    final generation = _generation;
    bool current() => uid == _uid && revision == _api.sessionRevision && generation == _generation;
    if (uid == null) return 'You are signed out.';
    if (_foreignOwner) return 'Your session changed. Please retry.';
    try {
      await _api.energyConvert(coins, policyVersion: limits.policyVersion);
      if (!current()) return 'Your session changed. Please retry.';
      await refresh();
      return null;
    } catch (e) {
      if (!current()) return 'Your session changed. Please retry.';
      return _purchaseError(e);
    }
  }

  /// Buys the next tier of note capacity for coins. Returns null on success, or a
  /// user-facing message. Safe to repeat: the Server charges a step only once.
  @override
  Future<String?> upgradeNoteLimit({int? targetLimit}) async {
    final uid = _uid;
    final revision = _api.sessionRevision;
    final generation = _generation;
    bool current() => uid == _uid && revision == _api.sessionRevision && generation == _generation;
    if (uid == null) return 'You are signed out.';
    if (_foreignOwner) return 'Your session changed. Please retry.';
    if (!canRaiseNoteLimit) return 'You already have the most notes possible.';
    try {
      final tier = targetLimit == null ? nextTier : limits.directUpgrade(noteLimit);
      if (tier == null || (targetLimit != null && targetLimit != tier.limit)) {
        return 'Refresh to see current upgrades.';
      }
      final state = await _api.upgradeNoteLimit(noteLimit,
          policyVersion: limits.policyVersion, targetLimit: targetLimit);
      if (!current()) return 'Your session changed. Please retry.';
      _adopt(state);
      notifyListeners();
      await refresh();
      if (!current()) return 'Your session changed. Please retry.';
      if (wallet.noteLimit != tier.limit) return 'Your note limit changed. Review your current plan.';
      return null;
    } catch (e) {
      if (!current()) return 'Your session changed. Please retry.';
      if (e.toString().contains('invalid_amount')) {
        // The limit this device showed is not the Server's any more.
        await refresh();
        return 'Your note limit changed. Check it and try again.';
      }
      return _purchaseError(e);
    }
  }

  Future<String> _purchaseError(Object e) async {
    if (e is ApiException && e.statusCode == 409 && e.code == 'policy_version_changed') {
      await refresh();
      return 'Prices changed. Review the latest rates before trying again.';
    }
    return _friendly(e);
  }

  /// Takes the wallet and limits from a Server response and keeps the note
  /// quota in step with them.
  void _adopt(Map<String, dynamic> state) {
    final wallet = state['wallet'];
    if (wallet is Map) {
      _wallet = Wallet.fromMap({
        'note_limit': NoteQuota.limitFor(_uid),
        ...Map<String, dynamic>.from(wallet),
        'note_limit_expires_at': state['note_limit_expires_at'],
        'coin_details': state['coin_details'],
      });
      _boundUser = _uid;
      unawaited(NoteQuota.setLimit(_wallet.noteLimit,
          owner: _boundUser, expiresAt: _wallet.noteLimitExpiresAt));
    }
    // Only quote a rate with its owner's wallet. Older responses can omit
    // the grant fields or the entire limits object after a rollback.
    final limits = state['limits'];
    _limits = wallet is Map && limits is Map
        ? EnergyLimits.fromMap(Map<String, dynamic>.from(limits))
        : const EnergyLimits();
  }

  @visibleForTesting
  void debugSet({Wallet? wallet, EnergyLimits? limits}) {
    if (wallet != null) {
      _wallet = wallet;
      unawaited(NoteQuota.setLimit(wallet.noteLimit));
    }
    if (limits != null) _limits = limits;
    notifyListeners();
  }

  // ---- errors -----------------------------------------------------------

  /// Map raised errors (ApiException.code, or a raw exception string) to
  /// plain messages. ApiException.toString() returns just the server's error
  /// code, so this .contains() matching keeps working unchanged — the server
  /// deliberately returns the same code strings the old RPCs raised.
  String _friendly(Object e) {
    final s = e.toString();
    if (s.startsWith('coin_conversion_pending_')) {
      return 'Retry your pending conversion of ${s.substring('coin_conversion_pending_'.length)} coins first.';
    }
    if (s == 'coin_replay_unavailable') return 'Coin conversion is waiting for a Server update. Please try later.';
    if (s == 'coin_conversion_busy') return 'A conversion is already in progress.';
    if (s == 'coin_request_id_required') return 'Update the app before converting coins.';
    if (s.contains('insufficient_coins')) return 'Not enough Atomic Coins.';
    if (s.contains('insufficient_energy')) return 'Not enough Atomic Energy.';
    if (s.contains('note_limit_ceiling')) {
      return 'You already have the most notes possible.';
    }
    if (s.contains('energy_cap_exceeded')) {
      return 'That would overflow your Energy cap. Use some first.';
    }
    if (s.contains('invalid_amount')) return 'Enter a valid amount.';
    if (s.contains('SocketException') || s.contains('Failed host')) {
      return 'You appear to be offline.';
    }
    return 'Something went wrong. Please try again.';
  }
}
