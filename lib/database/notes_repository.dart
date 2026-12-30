import 'dart:async';
import 'dart:convert';

import 'package:atomic_notes/api/atomic_notes_api.dart';
import 'package:atomic_notes/api/logout_protocol.dart';
import 'package:atomic_notes/api/logout_recovery.dart';
import 'package:atomic_notes/database/energy_service.dart';
import 'package:atomic_notes/database/logout_plan.dart';
import 'package:atomic_notes/database/note.dart';
import 'package:atomic_notes/database/note_document.dart';
import 'package:atomic_notes/database/note_projection.dart';
import 'package:atomic_notes/database/note_quota.dart';
import 'package:atomic_notes/database/notes_source.dart';
import 'package:atomic_notes/database/sync_policy.dart';
import 'package:atomic_notes/database/sync_report.dart';
import 'package:atomic_notes/database/sync_status.dart';
import 'package:atomic_notes/security/vault.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:hive_ce/hive_ce.dart';

part 'notes_logout.dart';

enum _PushOutcome { drained, pending, admissionRefused, retired }

class _ConflictPreservationPending implements Exception {
  const _ConflictPreservationPending(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Scope the manual request to one snapshot. New edits outside this set stay
/// dirty for the next sync. A missing live note is eligible even when clean.
class _ManualPlan {
  _ManualPlan(this.remaining, this.missing);
  final Set<String> remaining;
  final Set<String> missing;
  String? root;
  bool includes(Note note) => remaining.contains(note.id) &&
      (note.dirty || (!note.deleted && missing.contains(note.id)));
}

/// Call-local receipt collection; no result is retained across callers/accounts.
class _SyncAttemptCollector {
  SyncAttemptActivity activity = SyncAttemptActivity.notStarted;
  String? errorMessage;
  final operations = <String, SyncOperationReport>{};

  void submitted(String requestId, bool instant, bool recovered) {
    operations.putIfAbsent(requestId, () => SyncOperationReport(
      requestId: requestId, instant: instant, recovered: recovered));
  }

  void received(PushReply reply) {
    final previous = operations[reply.requestId];
    final receipt = reply.receipt;
    if (previous == null || previous.instant != reply.instant) return;
    operations[reply.requestId] = SyncOperationReport(requestId: previous.requestId,
      instant: previous.instant, recovered: previous.recovered,
      uploaded: reply.results.where((row) => row['ok'] == true && row['unchanged'] != true).length,
        charged: receipt?.charged, refunded: receipt?.refunded);
  }
}

/// The single cache still belongs to an account with unfinished work.
class ForeignPendingCacheError extends StateError {
  ForeignPendingCacheError() : super(messageText);
  static const messageText = 'Sign back into the previous account to finish syncing. '
      'Its notes are still stored on this device.';
}

/// A cloud wipe leaves live notes on this device without a cloud version.
class LocalOnlyCacheError extends StateError {
  LocalOnlyCacheError() : super(messageText);
  static const messageText = 'Logout cancelled. Some notes are only on this device. '
      'Unlock your vault if needed, then tap Sync now in Cloud Notes before logging out.';
}

/// Single source of truth for notes, and the sync engine.
///
/// Replaces the old model where seven screens each built their own
/// `NotesDataBase` with its own in-memory copy, and where the entire notebook
/// was pushed as one base64 blob. That blob was last-write-wins across *every*
/// note at once: a second device syncing didn't merge with the first, it
/// replaced everything the first had written. That is why notes never appeared
/// on a second phone.
///
/// Now: one row per note, last-write-wins per note on a server-set
/// `updated_at`, tombstones for deletes. MIGRATION NOTE: this used to also
/// carry a Realtime subscription (a change on one device landing on others
/// without a manual sync) — the new backend has no realtime/push layer yet
/// (see the server's README). Automatic sync runs at launch, when the app comes
/// back to the foreground, when the network returns, a few seconds after a local
/// change (or as soon as the Server's hourly window opens), and hourly.
class NotesRepository extends ChangeNotifier with WidgetsBindingObserver implements NotesSource, ManualSyncSource, NoteProjectionSource, EditorNoteSaveSource {
  NotesRepository._({ApiClient? api, Vault? vault,
    Future<List<ConnectivityResult>> Function()? checkConnectivity,
    Future<void> Function()? refreshEnergy, bool automaticSync = true})
      : _api = api ?? ApiClient.instance,
        _vault = vault ?? Vault.instance,
        _checkConnectivity = checkConnectivity ?? Connectivity().checkConnectivity,
        _refreshEnergy = refreshEnergy ?? EnergyService.instance.refresh,
        _automaticSync = automaticSync {
    // The note limit comes from the Server's wallet; the notes screens show it, so they must hear when it moves.
    NoteQuota.changes.addListener(notifyListeners);
  }
  static final NotesRepository instance = NotesRepository._();

  @visibleForTesting
  factory NotesRepository.forTest({required Box box, required ApiClient api,
    required Vault vault, required Future<List<ConnectivityResult>> Function() checkConnectivity,
    bool automaticSync = false}) {
    final repository = NotesRepository._(api: api, vault: vault,
      checkConnectivity: checkConnectivity, refreshEnergy: () async {}, automaticSync: automaticSync);
    repository._box = box;
    repository._cacheReady = true;
    return repository;
  }

  final Vault _vault;
  final Future<List<ConnectivityResult>> Function() _checkConnectivity;
  final Future<void> Function() _refreshEnergy;
  final bool _automaticSync;
  bool _stopped = false;
  int _lifecycleRevision = 0;
  bool _lockingVault = false;
  bool _loggingOut = false;
  int _activeNoteMutations = 0;
  Future<T> _trackNoteMutation<T>(Future<T> Function() operation) async {
    _activeNoteMutations++;
    try { return await operation(); }
    finally { _activeNoteMutations--; }
  }
  void _notifyLogoutState() => notifyListeners();
  bool get _logoutCompleting {
    if (!_hasSavedLogout) return false;
    final saved = _box.get(LogoutPlanStore.key);
    return saved is Map && ['completing', 'completed'].contains(saved['phase']);
  }

  final Set<String> _protectedIds = {};
  // Call-lifetime proof from an actual pull or successful push acknowledgement.
  // Local ciphertext alone does not prove that the cloud version is encrypted.
  // Nothing is persisted: an unknown format remains conservative on restart.
  final Map<String, int> _encryptedCloudVersions = {};
  final Set<String> _inFlightIds = {};

  static const String boxName = 'notesBox';

  /// Reserved Hive key tagging which account this local cache belongs to. Stored
  /// as a plain String, so the `is Map` guards in the loaders skip right over
  /// it. It is what lets a device keep one user's offline notes while refusing
  /// to show them to a different user who signs in later.
  static const String _ownerKey = '__cache_owner__';

  late Box _box;
  bool _cacheReady = false;
  final ApiClient _api;
  String? get _userId => _api.currentUserId;
  bool get _hasSavedLogout => _cacheReady && _box.containsKey(LogoutPlanStore.key);

  bool _ownsCache(String? uid) {
    if (!_cacheReady) return true; // Empty reads remain safe before initialization.
    final owner = _box.get(_ownerKey);
    return owner is! String || owner == uid;
  }

  // Read public local metadata without decrypting hidden vault rows. A clean
  // flag describes upload work, not whether a live note has a cloud copy.
  bool get _hasLocalOnlyNotes => _box.values.any((raw) => raw is Map &&
      raw['id'] is String && raw['deleted'] != true &&
      (raw['serverVersion'] is! num || (raw['serverVersion'] as num) <= 0));

  /// Read raw metadata so locked ciphertext and unanswered requests count too.
  bool get hasForeignPendingCache => _cacheReady && !_ownsCache(_userId) &&
      (_box.get(_pendingPushKey) != null || _hasSavedLogout ||
       _box.values.any((raw) => raw is Map && raw['dirty'] == true) ||
       _hasLocalOnlyNotes);

  bool _activeFor(String uid) => !_stopped && _userId == uid && _ownsCache(uid);

  void _assertCacheOwner() {
    if (_ownsCache(_userId)) return;
    unawaited(stop());
    clearMemory();
    throw ForeignPendingCacheError();
  }

  StreamSubscription<List<ConnectivityResult>>? _connectivity;

  /// Periodic background ("hourly") standard sync, for a device left open.
  Timer? _hourly;

  /// Pending automatic sync after a local change. Edits in quick succession
  /// reset it, so a burst of edits is one sync.
  Timer? _afterEdit;
  static const Duration _editSettle = Duration(seconds: 8);

  /// Android reports a network as connected before it can carry traffic, so a
  /// reconnect waits this long before syncing.
  Timer? _afterReconnect;
  static const Duration _reconnectSettle = Duration(seconds: 3);

  /// Retry of an automatic sync that lost the network (see [networkRetryDelay]).
  Timer? _networkRetry;
  int _networkRetries = 0;

  bool _syncing = false;
  bool _wipingCloud = false;
  int _cloudWipeRevision = 0;
  @override
  bool get isSyncing => _syncing || _wipingCloud || _loggingOut;

  @override
  String? lastError;
  @override
  DateTime? lastSyncedAt;
  int? _syncCursor;
  static const _pendingPushKey = '__pending_sync_operation';

  /// Reserved Hive key holding the last pull cursor of [_ownerKey]'s account, so
  /// a restart continues where the last pull ended instead of refetching every
  /// note from Google Drive.
  static const String _cursorKey = '__sync_cursor__';

  /// Each request carries at most 50 rows and this many UTF-8 bytes including
  /// its JSON envelope. Larger accounts can require multiple charged requests.
  /// A sync sends up to
  /// [_maxPushBatches] of them.
  static const int _maxPushRows = 50;
  static const int _maxPushBytes = 2500000;
  static const int _maxPushBatches = 5;

  /// While set and in the future, the Server has said an automatic (standard)
  /// sync is not open yet. Instant sync is never blocked.
  DateTime? _standardBlockedUntil;
  static const _cooldownKey = '__standard_sync_cooldown__';
  Timer? _autoRetry;

  /// When the next automatic sync can send changes, or null when it is open now.
  @override
  DateTime? get nextAutoSyncAt {
    final until = _standardBlockedUntil;
    return until != null && until.isAfter(DateTime.now()) ? until : null;
  }

  /// Tail of the serialized Hive write queue (see [_persist]). Never fails.
  Future<void> _writeChain = Future<void>.value();

  /// In-memory index, id -> note.
  final Map<String, Note> _notes = {};

  final NoteProjectionCache _projections = NoteProjectionCache();
  bool _disposed = false;

  @override
  NoteProjection projectionFor(Note note, {bool evict = true}) {
    // A stale card must not repopulate sensitive derived data after an owner
    // change, clear, lock or replacement. Unowned notes are decoded transiently.
    if (_disposed) return NoteProjection.fromNote(note);
    if (!_ownsCache(_userId)) {
      _projections.clear();
      return NoteProjection.fromNote(note);
    }
    if (!identical(_notes[note.id], note) || note.deleted) {
      return NoteProjection.fromNote(note);
    }
    return _projections.get(note, evict: evict);
  }

  @override
  void notifyListeners() {
    if (!_ownsCache(_userId)) {
      _projections.clear();
    } else {
      _projections.retainNotes(_notes);
    }
    super.notifyListeners();
  }

  // ---- lifecycle --------------------------------------------------------

  Future<void> init() async {
    _box = await Hive.openBox(boxName);
    _cacheReady = true;
    await _loadFromDisk();

    // Push anything that was written while offline as soon as we're back.
    _connectivity = Connectivity().onConnectivityChanged.listen((result) {
      if (!result.contains(ConnectivityResult.none)) {
        _networkRetries = 0;
        _afterReconnect?.cancel();
        _afterReconnect = Timer(_reconnectSettle, () => unawaited(syncNow()));
      }
    });
    // Timers do not run while Android keeps the app in the background.
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _networkRetries = 0;
    unawaited(syncNow());
  }

  /// Sends local changes without a manual sync: a few seconds after the edits
  /// settle when automatic sync is open, else just after the window opens.
  void _scheduleAutoSync() {
    if (!_automaticSync || _stopped || _lockingVault || _wipingCloud || _userId == null || !SyncStatusHelper.isSyncOn) return;
    final blockedUntil = nextAutoSyncAt;
    final wait = blockedUntil == null
        ? _editSettle
        : blockedUntil.difference(DateTime.now()) + const Duration(seconds: 5);
    _afterEdit?.cancel();
    _afterEdit = Timer(wait, () => unawaited(syncNow()));
  }

  Future<void> _loadFromDisk() async {
    final lifecycle = _lifecycleRevision;
    _notes.clear();
    _projections.clear();
    _syncCursor = null;
    _standardBlockedUntil = null;
    _autoRetry?.cancel();
    _autoRetry = null;
    // A cache written by a different account — a previous user whose session
    // expired without an explicit logout — must never surface for this one.
    // (Explicit logout already wipes the box; this covers the expiry path.)
    final owner = _box.get(_ownerKey);
    final uid = _userId;
    // Loading (including cold startup and vault lock) never adopts or erases
    // another account's disk cache. Only start() may replace a clean cache.
    if (owner is String && owner != uid) return;
    if (uid != null) {
      _restoreCursor(uid);
      _restoreCooldown(uid);
    }
    for (final raw in _box.values) {
      if (raw is Map && raw['id'] is String) {
        final opened = await _open(raw);
        if (_userId != uid || !_ownsCache(uid) || lifecycle != _lifecycleRevision) return;
        if (opened == null) continue; // encrypted + locked: load after unlock
        final n = Note.fromMap(opened);
        _notes[n.id] = n;
      }
    }
  }

  // ---- encryption boundary ---------------------------------------------
  // When the vault is unlocked, note content (title/body/items) is sealed into
  // `payload` and the plaintext fields are emptied before anything is written
  // to Hive or the Server, and re-opened on the way back. When encryption is off
  // these are pass-throughs, so plaintext behaviour is unchanged.

  Future<Map<String, dynamic>> _sealLocal(Note n) => _seal(n.toMap());
  Future<Map<String, dynamic>> _sealRemote(Note n, String uid) =>
      _seal(n.toRemote(uid));

  Future<Map<String, dynamic>> _seal(Map<String, dynamic> m) async {
    // A new T2T note is allowed while locked. A previously protected note
    // can never be downgraded just because the key is absent.
    final id = m['id'] as String;
    if (!_vault.isUnlocked) {
      if (_protectedIds.contains(id)) throw StateError('Unlock the vault to edit this note.');
      m['enc_v'] = 0;
      m['payload'] = null;
      return m;
    }
    _protectedIds.add(id);
    m['payload'] = await _vault.encryptContent({
      'title': m['title'] ?? '',
      'body': m['body'] ?? '',
      'items': m['items'] ?? const <dynamic>[],
    });
    m['enc_v'] = Vault.encVersion;
    m['title'] = '';
    m['body'] = '';
    m['items'] = const <dynamic>[];
    return m;
  }

  /// Inverse of [_seal]. Returns a plaintext map ready for Note.fromMap/
  /// fromRemote, or null if the row is encrypted but the vault is locked or the
  /// content can't be decrypted (caller skips it and retries after unlock).
  Future<Map<String, dynamic>?> _open(Map<dynamic, dynamic> m) async {
    final out = m.map((k, v) => MapEntry(k.toString(), v));
    final encV = out['enc_v'] is int ? out['enc_v'] as int : 0;
    final payload = out['payload'];
    if (encV < 1 || payload is! String) return out;
    if (out['id'] is String) _protectedIds.add(out['id'] as String);
    if (!_vault.isUnlocked) return null;
    try {
      final content = await _vault.decryptContent(payload);
      out['title'] = content['title'] ?? '';
      out['body'] = content['body'] ?? '';
      out['items'] = content['items'] ?? const <dynamic>[];
      return out;
    } catch (e) {
      debugPrint('NotesRepository: could not decrypt note ${out['id']}: $e');
      return null;
    }
  }

  /// Called after sign-in, and on startup when a session already exists.
  ///
  /// Returns as soon as the (cheap, local) subscription is registered — the
  /// actual network sync runs in the background. Nothing in the UI should
  /// ever wait for this.
  Future<void> start() => _trackNoteMutation(() async {
    if (_loggingOut) return;
    final lifecycle = _lifecycleRevision;
    final uid = _userId;
    if (uid == null) return;
    await _whenIdle();
    await _drainWrites();
    if (_userId != uid || lifecycle != _lifecycleRevision) return;
    // Isolation on the hot path (logout/expiry then a different user signs in
    // without an app restart): if the disk cache belongs to another account,
    // drop it before this user's notes load in. Same user keeps their cache.
    final owner = _box.get(_ownerKey);
    if (owner is String && owner != uid) {
      if (hasForeignPendingCache) _assertCacheOwner();
      _notes.clear();
      _projections.clear();
      _protectedIds.clear();
      _encryptedCloudVersions.clear();
      _syncCursor = null;
      lastSyncedAt = null;
      await _drainWrites();
      await _box.clear();
      notifyListeners();
    }
    await _loadFromDisk();
    if (_userId != uid || !_ownsCache(uid) || lifecycle != _lifecycleRevision) return;
    await _box.put(_ownerKey, uid);
    _stopped = false;
    _scheduleCooldownRetry();
    notifyListeners();
    if (!_automaticSync) return;
    // MIGRATION NOTE: `_listenRealtime()` used to be called here — removed,
    // the new backend has no realtime endpoint (see class doc comment above).
    // Initial sync: fetches existing cloud notes (a free pull when there's
    // nothing pending) and sends anything edited since the last one.
    unawaited(syncNow());
    _hourly?.cancel();
    _hourly = Timer.periodic(
        const Duration(hours: 1), (_) => unawaited(syncNow()));
  });

  Future<void> stop({bool waitForSync = false}) async {
    _stopped = true;
    _lifecycleRevision++;
    _hourly?.cancel();
    _hourly = null;
    _afterEdit?.cancel();
    _afterEdit = null;
    _afterReconnect?.cancel();
    _afterReconnect = null;
    _networkRetry?.cancel();
    _networkRetry = null;
    _networkRetries = 0;
    _autoRetry?.cancel();
    _autoRetry = null;
    _standardBlockedUntil = null;
    if (waitForSync) {
      await _whenIdle();
      await _drainWrites();
    }
  }

  /// Quiesce writers before forgetting the key. Plaintext T2T creation remains
  /// available after lock; existing protected rows remain sealed on disk.
  Future<void> lockVault() async {
    if (_loggingOut || _logoutCompleting) {
      throw StateError('Finish the pending logout before locking the vault.');
    }
    if (_lockingVault) return;
    _lockingVault = true;
    try {
      await _whenIdle();
      await _drainWrites();
      await _vault.lockThisDevice();
    } finally {
      try {
        if (!_vault.isUnlocked) {
          clearMemory();
          await _loadFromDisk();
          notifyListeners();
        }
      } finally {
        _lockingVault = false;
        _scheduleCooldownRetry();
      }
    }
  }

  void _assertWritable([String? id]) {
    _assertCacheOwner();
    if (_stopped || _lockingVault || _loggingOut || _logoutCompleting) throw StateError('Notes are changing session. Please retry.');
    if (id != null && _protectedIds.contains(id) && !_vault.isUnlocked) {
      throw StateError('Unlock the vault to edit this note.');
    }
  }

  /// Drop the in-memory notes without touching the on-disk cache. Used by the
  /// session guard on sign-out so the UI can't show the previous user's notes,
  /// while a same-user re-login can still reuse the local cache.
  void clearMemory() {
    _lifecycleRevision++;
    _notes.clear();
    _projections.clear();
    _encryptedCloudVersions.clear();
    _syncCursor = null;
    lastSyncedAt = null;
    lastError = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _projections.clear();
    NoteQuota.changes.removeListener(notifyListeners);
    unawaited(_connectivity?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    _hourly?.cancel();
    _afterEdit?.cancel();
    _afterReconnect?.cancel();
    _networkRetry?.cancel();
    _autoRetry?.cancel();
    super.dispose();
  }

  // ---- reads ------------------------------------------------------------

  /// Live notes, tombstones excluded, pinned first; cut to [type] and an
  /// exact projected [tag]. A legacy [filter] keeps its old meaning.
  @override
  List<Note> visible({
    NoteFilter? filter,
    NoteTypeFilter type = NoteTypeFilter.all,
    NoteSort sort = NoteSort.newest,
    String? tag,
  }) {
    final shownType = filter?.type ?? type;
    final order = filter?.sort ?? sort;
    if (!_ownsCache(_userId)) {
      _projections.clear();
      return [];
    }
    final list = _notes.values.where((n) => !n.deleted).toList();

    switch (shownType) {
      case NoteTypeFilter.todos:
        list.retainWhere((n) =>
            n.kind == NoteKind.todo || projectionFor(n, evict: false).hasChecklist);
      case NoteTypeFilter.notes:
        list.retainWhere((n) => n.kind == NoteKind.text);
      case NoteTypeFilter.all:
        break;
    }
    if (tag != null) {
      list.retainWhere((n) => projectionFor(n, evict: false).tags.contains(tag));
    }

    list.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return order == NoteSort.oldest
          ? a.createdAt.compareTo(b.createdAt)
          : b.createdAt.compareTo(a.createdAt);
    });
    return list;
  }

  @override
  int get count => _ownsCache(_userId) ? _notes.values.where((n) => !n.deleted).length : 0;
  @override
  int get pendingCount => _ownsCache(_userId) ? _notes.values.where((n) => n.dirty).length : 0;

  @override
  Note? byId(String id) => _ownsCache(_userId) ? _notes[id] : null;

  // ---- quota ------------------------------------------------------------

  /// Notes and to-dos share one allowance — a checklist is a note.
  @override
  int get limit => NoteQuota.limit;

  int get remaining => (limit - count).clamp(0, limit);

  bool get isAtLimit => count >= limit;

  /// Tombstones don't count, so deleting frees a slot immediately.
  String get usageLabel => '$count / $limit';

  // ---- writes -----------------------------------------------------------

  @override
  Future<void> save(Note note) => _trackNoteMutation(() async {
    _assertWritable(note.id);
    if (NoteDocument.hasRichContent(note)) NoteContentBudget.validate(note);
    note.touch();
    // Saved without a real change (or edited back to what the cloud holds): nothing to upload.
    note.settleDirty();
    _notes[note.id] = note;
    await _persist(note.id);
    notifyListeners();
    if (note.dirty) _scheduleAutoSync();
  });

  // ---- acknowledged editor saves (S1) ------------------------------------

  @override
  NoteEditorContext? captureEditorContext() {
    final uid = _userId;
    if (uid == null || _disposed || _stopped || _lockingVault || _loggingOut ||
        !_cacheReady || !_ownsCache(uid) || (_cacheReady && _logoutCompleting)) {
      return null;
    }
    return _EditorContext(this, uid, _api.sessionRevision, _lifecycleRevision);
  }

  bool _isCurrent(_EditorContext context) =>
      identical(context.store, this) && !_disposed && !_stopped &&
      !_lockingVault && !_loggingOut && !_logoutCompleting &&
      _sameIdentity(context);

  /// Whether [context]'s store, account, session and lifecycle are still
  /// this store's. Unlike [_isCurrent] it ignores quiescing (a lock drains
  /// writes it already admitted), so a queued owned write checks only this.
  bool _sameIdentity(_EditorContext context) =>
      identical(context.store, this) &&
      _userId == context.uid && _ownsCache(context.uid) &&
      _api.sessionRevision == context.session &&
      _lifecycleRevision == context.lifecycle;

  /// Saves an editor's [note] like [save], for [context] only, and reports
  /// what reached the device: the same write ordering and owner checks, plus
  /// a receipt for this exact note instance. The context is checked before
  /// anything changes, and the queued write is dropped if the account,
  /// session or store lifecycle changes before it reaches the box: it is
  /// checked again when the write starts and after sealing (review R13).
  /// An attempt that fails before its write is committed is a failure only
  /// while the context is still the editor's; once the context has changed
  /// it is retired instead, so the draft is hidden, not offered for retry
  /// (review R16). A committed write is never retired afterwards.
  /// Once the write has run, its result is the receipt: a later error while
  /// notifying listeners or scheduling sync is reported, not returned
  /// (review R18). An admission check that throws retires the attempt,
  /// because the context could not be verified (review R19).
  @override
  Future<NoteLocalSaveReceipt> saveForEditor(
      Note note, NoteEditorContext context) async {
    if (context is! _EditorContext) {
      return const NoteLocalSaveRetired(NoteSaveRetirement.contextChanged);
    }
    var admitted = false;
    NoteLocalSaveReceipt? receipt;
    try {
      if (!_isCurrent(context)) {
        return const NoteLocalSaveRetired(NoteSaveRetirement.contextChanged);
      }
      return await _trackNoteMutation(() async {
        if (!_isCurrent(context)) {
          return const NoteLocalSaveRetired(NoteSaveRetirement.contextChanged);
        }
        admitted = true;
        _assertWritable(note.id);
        if (NoteDocument.hasRichContent(note)) NoteContentBudget.validate(note);
        note.touch();
        note.settleDirty();
        _notes[note.id] = note;
        final written = await _write(note.id, fence: context);
        final settled = receipt = _receiptFor(written, note);
        notifyListeners();
        if (note.dirty) _scheduleAutoSync();
        return settled;
      });
    } catch (error) {
      final settled = receipt;
      if (settled != null) {
        debugPrint('NotesRepository: after an editor save: ${error.runtimeType}: $error');
        return settled;
      }
      if (!admitted || !_identityHolds(context)) {
        return const NoteLocalSaveRetired(NoteSaveRetirement.contextChanged);
      }
      return NoteLocalSaveFailed(error);
    }
  }

  /// What one owned write did, from what [_write] returned for [note].
  static NoteLocalSaveReceipt _receiptFor(Note? written, Note note) {
    if (written == null) {
      return const NoteLocalSaveRetired(NoteSaveRetirement.contextChanged);
    }
    if (!identical(written, note)) {
      return const NoteLocalSaveRetired(NoteSaveRetirement.replaced);
    }
    if (written.deleted) {
      return const NoteLocalSaveRetired(NoteSaveRetirement.deleted);
    }
    // Written for the editor's account (the write checks the owner when it
    // runs); a later account change cannot undo that.
    return const NoteLocalSaveStored();
  }

  /// [_sameIdentity] for a failed attempt. A check that cannot run (for
  /// example on a closed box) counts as changed, so the draft is hidden.
  bool _identityHolds(_EditorContext context) {
    try {
      return _sameIdentity(context);
    } catch (_) {
      return false;
    }
  }

  /// Soft delete, so the removal can reach other devices.
  @override
  Future<void> deleteNotes(Iterable<String> ids) => _trackNoteMutation(() async {
    _assertWritable();
    for (final id in ids) {
      final n = _notes[id];
      if (n == null) continue;
      n.deleted = true;
      n.touch();
      if (n.serverVersion == 0 && !_mayHaveReachedCloud(id)) {
        // Never uploaded, so the cloud has nothing to delete: pushing this
        // would send a tombstone for a row it never had. settleDirty() would
        // not clear it either — it only matches a save back to already-synced
        // content, which a fresh delete never is.
        n.dirty = false;
      } else {
        n.settleDirty();
      }
      await _persist(n.id);
    }
    notifyListeners();
    if (_notes.values.any((n) => n.dirty)) _scheduleAutoSync();
  });

  /// Wipes the local cache only — used on logout. Does not touch the server.
  Future<void> clearLocal() async {
    _assertCacheOwner();
    await _whenIdle();
    await _drainWrites();
    _assertCacheOwner();
    // Include sealed rows omitted from memory and an unanswered operation.
    // A UI count of zero is not proof that the on-disk cache is backed up.
    if (_hasSavedLogout || _hasUnansweredPush(_userId ?? '') ||
        _box.values.any((raw) => raw is Map && raw['dirty'] == true) || pendingCount > 0) {
      throw StateError('Sync all pending changes before logging out.');
    }
    if (_hasLocalOnlyNotes) throw LocalOnlyCacheError();
    _notes.clear();
    _projections.clear();
    _encryptedCloudVersions.clear();
    _syncCursor = null;
    // Let an in-flight write finish first: it would otherwise land after the
    // clear and leave this account's note on disk for the next one.
    await _drainWrites();
    await _box.clear();
    lastSyncedAt = null;
    notifyListeners();
  }

  // ---- persistence ------------------------------------------------------

  /// Writes note [id] to Hive, one write at a time. Each write reads the note
  /// when it runs and sealing is asynchronous, so unqueued writers could finish
  /// out of order and let an older snapshot (for example an acknowledgment that
  /// clears `dirty`) overwrite a newer local edit. Every change to a note is
  /// followed by a call here, so the last write on disk reflects the last
  /// change. A write for another account, or for a note no longer in memory,
  /// is dropped rather than put into the wrong cache.
  Future<void> _persist(String id) => _write(id);

  /// [_persist], also reporting which note instance reached the box, or null
  /// when the write was dropped. An owned editor save passes its [fence]:
  /// that write is also dropped unless the fence's identity still holds when
  /// the write starts and again right before the box is written.
  Future<Note?> _write(String id, {_EditorContext? fence}) {
    final uid = _userId;
    final write = _writeChain.then((_) async {
      if (fence != null && !_sameIdentity(fence)) return null;
      final note = _notes[id];
      if (note == null || _userId != uid || !_ownsCache(uid)) return null;
      final sealed = await _sealLocal(note);
      // Encryption can yield while session teardown or account switching runs.
      if (_userId != uid || !_ownsCache(uid) || !_notes.containsKey(id)) return null;
      if (fence != null && !_sameIdentity(fence)) return null;
      await _box.put(id, sealed);
      return note;
    });
    _writeChain = write.then((_) {}, onError: (_) {});
    return write;
  }

  Future<void> _drainWrites() => _writeChain;

  /// Loads the pull cursor saved for [uid], if this cache belongs to that account.
  void _restoreCursor(String uid) {
    final cursor = _box.get(_cursorKey);
    _syncCursor = _box.get(_ownerKey) == uid && cursor is int ? cursor : null;
  }

  Future<void> _resetCursor() async {
    _assertCacheOwner();
    _syncCursor = null;
    await _box.delete(_cursorKey);
  }

  // ---- sync -------------------------------------------------------------

  /// How long a sync may take before we give up. A device can report a live
  /// connection and still have no route out (captive portals, hotel wifi), so
  /// a connectivity check alone isn't enough — without a deadline the request
  /// just sits there.


  /// Push local changes, then pull remote ones. Safe to call often.
  ///
  /// Automatic sync only sends edits. Manual sync also checks for missing IDs.
  /// An empty queue can still receive cloud updates without an upload charge.
  @override
  Object get syncReportIdentity => (_lifecycleRevision, _api.sessionRevision);

  @override
  Future<SyncAttemptReport> syncWithReport({bool instant = false}) =>
      _reportedSync(instant: instant);

  @override
  Future<SyncAttemptReport> syncManually() => _reportedSync(instant: true, manual: true);

  Future<SyncAttemptReport> _reportedSync({required bool instant, bool manual = false}) async {
    final uid = _userId, lifecycle = _lifecycleRevision;
    final session = _api.sessionRevision;
    final report = _SyncAttemptCollector();
    final completed = await _syncNow(instant: instant, report: report, manual: manual);
    if (uid != _userId || lifecycle != _lifecycleRevision || session != _api.sessionRevision) {
      return SyncAttemptReport(completed: false, activity: SyncAttemptActivity.retired);
    }
    return SyncAttemptReport(completed: completed, activity: report.activity,
      operations: report.operations.values, errorMessage: report.errorMessage);
  }

  @override
  Future<bool> syncNow({bool instant = false}) => _syncNow(instant: instant);

  Future<bool> _syncNow({required bool instant, _SyncAttemptCollector? report, bool manual = false}) async {
    if (_loggingOut) return false;
    final waitingUser = _userId;
    if (!_ownsCache(waitingUser)) {
      unawaited(stop());
      clearMemory();
      return false;
    }
    if (_hasSavedLogout) {
      lastError = 'A logout sync needs to finish. Your notes remain on this device.';
      report?.errorMessage = lastError;
      return false;
    }
    if (_wipingCloud) {
      lastError = 'Cloud wipe in progress. Wait for it to finish before syncing.';
      report?.errorMessage = lastError;
      return false;
    }
    if (_syncing) {
      report?.activity = SyncAttemptActivity.joined;
      await _whenIdle();
      report?.errorMessage = lastError;
      return waitingUser != null && waitingUser == _userId && _ownsCache(waitingUser) &&
          pendingCount == 0 && !_hasUnansweredPush(waitingUser) && lastError == null;
    }
    if (_stopped || _lockingVault) return false;
    final uid = _userId;
    if (uid == null) return false;
    if (!SyncStatusHelper.isSyncOn) return false;
    final lifecycle = _lifecycleRevision;
    final cloudWipe = _cloudWipeRevision;
    final session = _api.sessionRevision;
    bool mayReceive() => _activeFor(uid) && !_lockingVault && !_loggingOut &&
        !_wipingCloud && lifecycle == _lifecycleRevision &&
        cloudWipe == _cloudWipeRevision && session == _api.sessionRevision;

    // Don't sit on a dead socket when we already know there's no network.
    final conn = await _checkConnectivity();
    if (cloudWipe != _cloudWipeRevision) {
      report?.activity = SyncAttemptActivity.retired;
      return false;
    }
    if (_syncing || _stopped || _lockingVault ||
        _loggingOut || _userId != uid || !_ownsCache(uid) ||
        lifecycle != _lifecycleRevision) {
      return false;
    }
    if (conn.contains(ConnectivityResult.none)) {
      lastError = 'Offline — changes are saved on this device';
      report?.errorMessage = lastError;
      notifyListeners();
      return false;
    }

    // Acquire locally before the first await that starts a sync operation.
    _syncing = true;
    report?.activity = SyncAttemptActivity.started;
    lastError = null;
    notifyListeners();
    try {
      _ManualPlan? plan;
      final saved = _hasUnansweredPush(uid) ? _box.get(_pendingPushKey) as Map : null;
      final recovering = manual && saved != null;
      // A lost response may be collected by a reconnect timer. Continue only
      // the original ID set under its original price, never a fresh debit.
      if (saved != null && saved['manualRoot'] is String && saved['remaining'] is List) {
        plan = _ManualPlan((saved['remaining'] as List).cast<String>().toSet(),
            (saved['missing'] as List).cast<String>().toSet())
          ..root = saved['manualRoot'] as String;
      }
      if (manual && !recovering) {
        final ids = _notes.values.where((n) => !n.deleted).map((n) => n.id).toList();
        final missing = <String>{};
        for (var offset = 0; offset < ids.length; offset += 250) {
          missing.addAll(await _api.missingManualNotes(ids.skip(offset).take(250).toList()));
          if (!mayReceive() || !SyncStatusHelper.isSyncOn) {
            report?.activity = SyncAttemptActivity.retired;
            return false;
          }
        }
        final targets = _notes.values.where((n) => n.dirty ||
            (!n.deleted && missing.contains(n.id))).map((n) => n.id).toSet();
        if (targets.length > 1000) {
          lastError = 'Too many changes for one manual sync. No upload was started.';
          return false;
        }
        plan = _ManualPlan(targets, missing);
      }
      // A push carries at most 50 notes: keep sending until nothing is waiting,
      // so a completed sync means every queued change reached the server.
      var drained = false;
      var admissionRefused = false;
      final batchLimit = plan != null ? plan.remaining.length + 1 : recovering ? 1 : _maxPushBatches;
      final instantAttempt = instant || plan != null;
      for (var batch = 0; batch < batchLimit && !drained; batch++) {
        if ((manual || plan != null) && (!mayReceive() || !SyncStatusHelper.isSyncOn)) {
          report?.activity = SyncAttemptActivity.retired;
          return false;
        }
        // The Server has closed automatic sync for now: leave the changes waiting, but still
        // collect a push that was sent and never answered.
        if (!mayPushNow(instant: instantAttempt, nextAutoSyncAt: nextAutoSyncAt,
            hasUnansweredPush: _hasUnansweredPush(uid))) {
          break;
        }
        final outcome = await _push(uid, instant: instantAttempt, report: report, plan: plan);
        if (outcome == _PushOutcome.retired) {
          report?.activity = SyncAttemptActivity.retired;
          return false;
        }
        if (outcome == _PushOutcome.admissionRefused) {
          admissionRefused = true;
          break;
        }
        drained = outcome == _PushOutcome.drained;
      }
      if (admissionRefused && !mayReceive()) {
        report?.activity = SyncAttemptActivity.retired;
        return false;
      }
      await _pull(uid);
      if (!_activeFor(uid) || (admissionRefused && !mayReceive())) return false;
      unawaited(_refreshEnergy());
      _networkRetries = 0;
      if (admissionRefused) {
        lastError = 'Not enough Atomic Energy to upload. Your changes stay on this device; cloud notes were checked.';
        return false;
      }
      if (manual && !_vault.isUnlocked && _box.values.any((raw) => raw is Map &&
          raw['id'] is String && raw['enc_v'] == Vault.encVersion && raw['deleted'] != true)) {
        lastError = 'Unlock the vault to sync protected notes.';
        return false;
      }
      if (manual && (pendingCount > 0 || recovering && _hasLocalOnlyNotes)) {
        lastError = 'Some changes are still on this device. Tap Sync now to send them.';
        return false;
      }
      if (!drained) {
        if (!instant && nextAutoSyncAt != null) {
          // Not a failure: the changes send at the next automatic sync, or now with instant sync.
          return false;
        }
        lastError = '$pendingCount changes are still waiting to sync. Sync again to send the rest.';
        return false;
      }
      return true;
    } on TimeoutException {
      if (_stopped || _userId != uid || lifecycle != _lifecycleRevision) return false;
      debugPrint('NotesRepository: sync timed out');
      _retryAfterNetworkFailure();
      lastError = 'Sync is taking longer than expected. Your changes are saved; retry to recover the same operation.';
      return false;
    } catch (e) {
      if (_stopped || _userId != uid || lifecycle != _lifecycleRevision) return false;
      debugPrint('NotesRepository: sync failed: ${e.runtimeType}: $e');
      if (isNetworkFailure(e)) {
        _retryAfterNetworkFailure();
        lastError = 'Connection lost. Your changes are saved on this device and finish syncing when you are back online.';
        return false;
      }
      if (e is ApiException && e.code == 'note_content_unavailable') {
        lastError = 'A cloud note is missing or unreadable in Google Drive. Sync cannot finish until it is restored.';
        return false;
      }
      if (e is ApiException && e.code == 'note_content_mismatch') {
        lastError = 'A cloud note could not be read safely. Try syncing again.';
        return false;
      }
      final text = e.toString();
      lastError = text.contains('note_limit_reached')
          ? 'Note limit reached — delete a note or add capacity in Atomic Energy'
          : text.contains('insufficient_energy')
              ? 'Not enough Atomic Energy for this sync. Your notes stay on this device.'
              : text;
      return false;
    } finally {
      report?.errorMessage = lastError;
      _inFlightIds.clear();
      _syncing = false;
      final done = _syncDone;
      _syncDone = null;
      done?.complete();
      notifyListeners();
    }
  }

  /// Completes when the running sync ends. Lets a caller that must not race a
  /// sync (unlock, migration) wait for it instead of skipping it.
  Completer<void>? _syncDone;

  Future<void> _whenIdle() async {
    while (_syncing) {
      await (_syncDone ??= Completer<void>()).future;
    }
  }

  bool _mayHaveReachedCloud(String id) {
    if (_inFlightIds.contains(id)) return true;
    final logout = _box.get(LogoutPlanStore.key);
    if (logout is Map && logout['userId'] == _userId && logout['batches'] is List &&
        (logout['batches'] as List).any((batch) => batch is Map && batch['rows'] is List &&
          (batch['rows'] as List).any((row) => row is Map && row['id'] == id))) {
      return true;
    }
    final saved = _box.get(_pendingPushKey);
    return saved is Map && saved['userId'] == _userId && saved['rows'] is List &&
        (saved['rows'] as List).any((row) => row is Map && row['id'] == id);
  }

  /// A push this account sent whose answer never arrived (app killed, connection lost).
  bool _hasUnansweredPush(String uid) {
    final saved = _box.get(_pendingPushKey);
    return saved is Map && saved['userId'] == uid;
  }

  /// Tries again a little later after the network dropped mid-sync, a few times, so a
  /// push the Server already took is collected without waiting for the next edit or resume.
  void _retryAfterNetworkFailure() {
    if (!_automaticSync || _stopped) return;
    final delay = networkRetryDelay(_networkRetries);
    if (delay == null) return;
    _networkRetries++;
    _networkRetry?.cancel();
    _networkRetry = Timer(delay, () => unawaited(syncNow()));
  }

  // Only a learned server deadline is cached. Without it, each cold launch can
  // upload the whole image-bearing body merely to learn the same 429 again.
  // This advisory gate never changes billing or blocks instant/recovery work.
  void _restoreCooldown(String uid) {
    if (_box.get(_ownerKey) != uid) return;
    final saved = _box.get(_cooldownKey);
    if (saved is! Map || saved['userId'] != uid || saved['until'] is! String) return;
    final until = DateTime.tryParse(saved['until'] as String);
    if (until == null) return;
    final wait = until.difference(DateTime.now());
    // Corrupt dates or a moved clock cannot create an indefinite local block.
    if (wait <= Duration.zero || wait > const Duration(hours: 2)) return;
    _standardBlockedUntil = until;
  }

  Future<void> _rememberCooldown(String uid, DateTime until,
      {required int lifecycle, required int session}) async {
    bool current() => _activeFor(uid) && _box.get(_ownerKey) == uid &&
        lifecycle == _lifecycleRevision && session == _api.sessionRevision;
    if (!current()) return;
    _standardBlockedUntil = until;
    await _box.put(_cooldownKey, {
      'userId': uid, 'until': until.toUtc().toIso8601String(),
    });
    if (!current()) return;
    _scheduleCooldownRetry();
    notifyListeners();
  }

  /// Retry just after a restored or newly learned deadline, without waiting
  /// for the hourly timer. Lifecycle/session checks retire old-account timers.
  void _scheduleCooldownRetry() {
    _autoRetry?.cancel();
    _autoRetry = null;
    final until = nextAutoSyncAt, uid = _userId;
    if (!_automaticSync || _stopped || _lockingVault || _loggingOut ||
        _logoutCompleting || until == null || uid == null) {
      return;
    }
    final lifecycle = _lifecycleRevision, session = _api.sessionRevision;
    final wait = until.difference(DateTime.now());
    _autoRetry = Timer(wait + const Duration(seconds: 5), () {
      if (!_activeFor(uid) || lifecycle != _lifecycleRevision ||
          session != _api.sessionRevision || _standardBlockedUntil != until) {
        return;
      }
      _standardBlockedUntil = null;
      unawaited(syncNow());
    });
  }

  /// Sends one batch, distinguishing refused new admission from unresolved writes.
  Future<_PushOutcome> _push(String uid, {required bool instant, _SyncAttemptCollector? report, _ManualPlan? plan}) async {
    if (!_activeFor(uid)) return _PushOutcome.retired;
    final lifecycle = _lifecycleRevision, session = _api.sessionRevision;
    final cloudWipe = _cloudWipeRevision;
    final loggingOut = _loggingOut;
    Map<String, dynamic>? pending = _hasUnansweredPush(uid)
        ? Map<String, dynamic>.from(_box.get(_pendingPushKey) as Map) : null;
    final recovered = pending != null;
    if (pending == null) {
      // A note edited back to what the cloud holds needs no upload.
      var settled = false;
      for (final n in _notes.values) {
        if (n.settleDirty()) {
          settled = true;
          unawaited(_persist(n.id));
        }
      }
      final candidates = _notes.values.where((n) => plan?.includes(n) ?? n.dirty)
          .take(_maxPushRows).map((n) {
        final copy = n.copy();
        if (plan != null && plan.missing.contains(n.id)) copy.serverVersion = 0;
        return copy;
      }).toList();
      if (candidates.isEmpty) {
        if (settled) notifyListeners();
        return _PushOutcome.drained;
      }
      _inFlightIds.addAll(candidates.map((n) => n.id));
      final sealed = await Future.wait(candidates.map((n) => _sealRemote(n, uid)));
      if (!_activeFor(uid)) return _PushOutcome.retired;
      if (plan != null && (lifecycle != _lifecycleRevision || session != _api.sessionRevision ||
          _wipingCloud || cloudWipe != _cloudWipeRevision || _lockingVault || _loggingOut)) {
        return _PushOutcome.retired;
      }
      final requestId = newId();
      final first = plan != null && plan.root == null;
      plan?.root ??= requestId;
      final manualFields = <String, dynamic>{
        if (plan != null) 'manualRoot': plan.root,
        if (first) 'plan': plan.remaining.toList(),
      };
      // Keep one request under the Server's size limit; the rest goes in the next batch.
      var bytes = utf8.encode(jsonEncode({
        'rows': <dynamic>[], 'requestId': '00000000-0000-0000-0000-000000000000',
        'mode': instant ? 'instant' : 'standard', ...manualFields,
      })).length;
      var take = 0;
      for (final row in sealed) {
        final size = utf8.encode(jsonEncode(row)).length + (take == 0 ? 0 : 1);
        if (take > 0 && bytes + size > _maxPushBytes) break;
        if (take == 0 && bytes + size > _maxPushBytes) throw ApiException('note_payload_too_large', 413);
        bytes += size;
        take++;
      }
      final dirty = candidates.sublist(0, take);
      final rows = sealed.sublist(0, take);
      pending = {
        'requestId': requestId, 'userId': uid, 'instant': instant, 'rows': rows, ...manualFields,
        if (plan != null) ...{
          'remaining': plan.remaining.toList(),
          'missing': plan.missing.intersection(plan.remaining).toList(),
        },
        'versions': {for (final n in dirty) n.id: n.updatedAt.toIso8601String()},
        // What the cloud will hold once this lands, so a later edit can be compared with it.
        'sigs': {for (final n in dirty) n.id: n.contentSig},
        'conflictIds': {for (final n in dirty) n.id: newId()},
      };
      await _box.put(_pendingPushKey, pending);
    }
    final rows = (pending['rows'] as List).map((row) => Map<String, dynamic>.from(row as Map)).toList();
    final List<Map<String, dynamic>> results;
    final PushReply reply;
    try {
      if (!_activeFor(uid) || (pending['manualRoot'] != null &&
          (lifecycle != _lifecycleRevision || session != _api.sessionRevision ||
              cloudWipe != _cloudWipeRevision || _wipingCloud || _lockingVault || _loggingOut))) {
        return _PushOutcome.retired;
      }
      report?.submitted(pending['requestId'] as String, pending['instant'] == true, recovered);
      if (pending['logoutAttemptId'] is String) {
        final envelope = await LogoutEnvelope.prepare(
            attemptId: pending['logoutAttemptId'] as String,
            requestId: pending['requestId'] as String,
            rows: rows);
        reply = await _api.pushLogoutNotes(envelope);
        if (reply.receipt?.charged != pending['logoutCharge'] ||
            (pending['logoutCharge'] == 0 && reply.receipt?.refunded != 0) ||
            (reply.results.any((result) => result['ok'] == true) &&
                reply.receipt?.refunded != 0)) {
          throw const FormatException('Logout funding receipt changed');
        }
      } else if (pending['manualRoot'] is String) {
        reply = await _api.pushManualNotes(rows, requestId: pending['requestId'] as String,
            root: pending['manualRoot'] as String, plan: (pending['plan'] as List?)?.cast<String>());
      } else {
        reply = await _api.pushNotes(rows, requestId: pending['requestId'] as String, instant: pending['instant'] == true);
      }
      results = reply.results;
    } on ApiException catch (e) {
      if (e.code == 'manual_plan_invalid' && e.statusCode == 409 && pending['manualRoot'] != null &&
          _activeFor(uid) && lifecycle == _lifecycleRevision && session == _api.sessionRevision &&
          (_box.get(_pendingPushKey) as Map?)?['requestId'] == pending['requestId']) {
        await _box.delete(_pendingPushKey);
        throw ApiException('Manual sync expired. Tap Sync now to retry.', 409);
      }
      if (e.code == 'insufficient_energy') {
        // Only a new request's definitive admission refusal proves no remote write.
        // A recovered envelope or mismatched status still needs reconciliation.
        if (recovered || e.statusCode != 409) rethrow;
        final saved = _box.get(_pendingPushKey);
        if (!_activeFor(uid) || _loggingOut || _lockingVault || _wipingCloud ||
            lifecycle != _lifecycleRevision || session != _api.sessionRevision ||
            cloudWipe != _cloudWipeRevision || saved is! Map ||
            saved['userId'] != uid || saved['requestId'] != pending['requestId']) {
          return _PushOutcome.retired;
        }
        await _box.delete(_pendingPushKey);
        return _PushOutcome.admissionRefused;
      }
      if (e.code == 'sync_cooldown') {
        // Refused before anything was recorded or charged. Forget this request so the next
        // try can be made in either mode, and wait for the window the Server named.
        if (e.statusCode != 429) rethrow;
        final saved = _box.get(_pendingPushKey);
        if (!_activeFor(uid) || lifecycle != _lifecycleRevision ||
            session != _api.sessionRevision || saved is! Map ||
            saved['userId'] != uid || saved['requestId'] != pending['requestId']) {
          return _PushOutcome.retired;
        }
        await _box.delete(_pendingPushKey);
        final wait = Duration(seconds: (e.retryAfterSeconds ??
            EnergyService.instance.limits.syncStandardIntervalSeconds).clamp(1, 7200));
        await _rememberCooldown(uid, DateTime.now().add(wait),
            lifecycle: lifecycle, session: session);
        return _PushOutcome.pending;
      }
      // Validation happens before the operation is charged/recorded. Retry corrected data.
      if (e.statusCode == 400 || e.statusCode == 413 || ['note_limit_reached', 'note_id_conflict'].contains(e.code)) {
        if (_activeFor(uid)) await _box.delete(_pendingPushKey);
      }
      rethrow;
    }
    if (!_activeFor(uid)) return _PushOutcome.retired;
    report?.received(reply);
    final versions = pending['versions'] as Map;
    final sentEncryption = {for (final row in rows) row['id'] as String: row['enc_v']};
    final requestId = pending['requestId'];
    bool settlementActive() => _activeFor(uid) && lifecycle == _lifecycleRevision &&
        session == _api.sessionRevision && cloudWipe == _cloudWipeRevision &&
        !_wipingCloud && !_lockingVault && loggingOut == _loggingOut;
    bool settlementCurrent() {
      final saved = _box.get(_pendingPushKey);
      return settlementActive() && saved is Map && saved['userId'] == uid &&
          saved['requestId'] == requestId;
    }

    // An encrypted note may be absent from memory when replaying while locked.
    final conflicted = results.any((result) =>
        result['ok'] != true && result['error'] == 'note_conflict');
    var deletedConflict = false;
    var failed = false;
    final writtenSeqs = <int>[];
    for (final result in results) {
      final id = result['id'] as String;
      final local = _notes[id];
      if (local == null) continue;
      if (result['ok'] != true) {
        failed = true;
        if (result['error'] == 'note_conflict' && local.dirty) {
          // Freeze content before persistence/encryption yields to another edit.
          final source = local.copy();
          bool sourceUnchanged() {
            final current = _notes[id];
            return identical(current, local) && current != null &&
                current.contentSig == source.contentSig &&
                current.updatedAt == source.updatedAt &&
                current.deleted == source.deleted;
          }
          if (!settlementCurrent()) return _PushOutcome.retired;
          // Preserve deletion intent without copying or rebasing it. This reply
          // is terminal: settle other rows and retire the completed operation,
          // so this one unresolved deletion cannot starve unrelated work.
          if (source.deleted) {
            deletedConflict = true;
            continue;
          }
          var copyId = (pending['conflictIds'] as Map)[id] as String;
          Note capturedCopy(String copyId) => Note(id: copyId,
              kind: source.kind,
              title: '${source.title.length > 270 ? source.title.substring(0, 270) : source.title} (conflict copy)',
              body: source.body, items: source.items.map((i) => i.copy()).toList(),
              pinned: source.pinned, important: source.important, dirty: true);
          var copy = capturedCopy(copyId);
          final existingCopy = _notes[copyId];
          if (existingCopy != null && (existingCopy.contentSig != copy.contentSig ||
              !existingCopy.dirty || existingCopy.serverVersion != 0 ||
              existingCopy.syncedSig.isNotEmpty)) {
            // The deterministic ID may now name independent user work, including
            // a tombstone. Only the local mapping changes; the wire stays frozen.
            copyId = newId();
            pending['conflictIds'] = Map<String, dynamic>.from(pending['conflictIds'] as Map)
              ..[id] = copyId;
            await _box.put(_pendingPushKey, pending);
            if (!settlementCurrent()) return _PushOutcome.retired;
            await _box.flush();
            if (!settlementCurrent()) return _PushOutcome.retired;
            copy = capturedCopy(copyId);
          }
          // A same-content retry preserves the existing note's newer metadata,
          // and retries its write even if the preceding put failed in memory.
          final copySig = copy.contentSig;
          final preserved = _notes.putIfAbsent(copy.id, () => copy);
          await _persist(copy.id);
          if (!settlementCurrent()) return _PushOutcome.retired;
          await _box.flush();
          if (!settlementCurrent()) return _PushOutcome.retired;
          // The user can also edit/delete the copy while it is being sealed.
          // Such a note is independent work, no longer proof of this snapshot.
          if (!sourceUnchanged() || !identical(_notes[copy.id], preserved) ||
              preserved.contentSig != copySig || !preserved.dirty ||
              preserved.serverVersion != 0 || preserved.syncedSig.isNotEmpty) {
            throw const _ConflictPreservationPending(
                'The note changed while preserving a conflict. Its newer changes remain pending.');
          }
          // The other version is fetched again below and replaces this one.
          local.dirty = false;
          local.serverVersion = 0;
          await _persist(id);
          if (!settlementCurrent()) return _PushOutcome.retired;
          if (!sourceUnchanged()) {
            throw const _ConflictPreservationPending(
                'The note changed while preserving a conflict. Its newer changes remain pending.');
          }
        }
        continue;
      }
      local.serverVersion = (result['version'] as num).toInt();
      if (sentEncryption[id] == Vault.encVersion) {
        _encryptedCloudVersions[id] = local.serverVersion;
      } else {
        _encryptedCloudVersions.remove(id);
      }
      final sent = (pending['sigs'] as Map?)?[id];
      if (sent is String) local.syncedSig = sent;
      final seq = (result['seq'] as num?)?.toInt();
      if (seq != null) writtenSeqs.add(seq);
      // A first-upload deletion or an edit during the request still needs
      // delivery even though this acknowledgement establishes version one.
      local.dirty = sent is String ? local.contentSig != sent
          : local.updatedAt.toIso8601String() != versions[id];
      if (!local.dirty) {
        local.updatedAt = DateTime.parse(result['updated_at'] as String).toUtc();
      }
      if (!_activeFor(uid)) return _PushOutcome.retired;
      await _persist(id);
    }
    if (!_activeFor(uid)) return _PushOutcome.retired;
    if (conflicted) {
      // The remote version can be behind the saved cursor. Keep the request
      // replayable until the full-pull decision is durable.
      if (!settlementCurrent()) return _PushOutcome.retired;
      await _resetCursor();
      if (!settlementCurrent()) return _PushOutcome.retired;
      await _box.flush();
      if (!settlementCurrent()) return _PushOutcome.retired;
    }
    await _box.delete(_pendingPushKey);
    if (conflicted && !settlementActive()) return _PushOutcome.retired;
    if (!conflicted) await _skipOwnPushedRows(writtenSeqs);
    // The Server takes a standard sync once per hour, so the next one is not open yet. A replayed
    // instant request does not close it, whatever started this attempt.
    if (closesAutomaticSync(sentInstant: pending['instant'] == true, results: results)) {
      await _rememberCooldown(uid, DateTime.now().add(
          Duration(seconds: EnergyService.instance.limits.syncStandardIntervalSeconds)),
          lifecycle: lifecycle, session: session);
    }
    if (failed) {
      notifyListeners();
      if (conflicted && !settlementActive()) return _PushOutcome.retired;
      await _pull(uid);
      throw ApiException(
          deletedConflict
              ? 'A deleted note changed on another device. Its deletion remains pending and needs review in the Recycle Bin. Other notes can continue syncing.'
              : conflicted
              ? 'Some notes changed on another device. Your edits are saved as separate copies.'
              : 'Some notes could not be uploaded. They stay on this device and will retry.',
          409);
    }
    if (conflicted && !settlementActive()) return _PushOutcome.retired;
    plan?.remaining.removeAll(rows.map((r) => r['id'] as String));
    return _notes.values.any((n) => plan?.includes(n) ?? n.dirty) ? _PushOutcome.pending : _PushOutcome.drained;
  }

  /// The rows this push just wrote would come back in the next pull, and each would be read from Drive
  /// again. When their sequences are exactly the next ones after the cursor, no other device wrote in
  /// between, so the cursor moves past them. Anything else leaves the cursor alone and the pull as it was.
  Future<void> _skipOwnPushedRows(List<int> seqs) async {
    _assertCacheOwner();
    final cursor = _syncCursor;
    if (cursor == null || seqs.isEmpty) return;
    seqs.sort();
    var expected = cursor + 1;
    for (final seq in seqs) {
      if (seq != expected) return;
      expected++;
    }
    _syncCursor = seqs.last;
    await _box.put(_cursorKey, _syncCursor);
  }

  Future<void> _pull(String uid) async {
    var more = true;
    while (more && _activeFor(uid)) {
      final response = await _api.pullNotes(after: _syncCursor, encOnly: !_vault.isUnlocked);
      if (!_activeFor(uid)) return;
      await _mergeAll(List<Map<String, dynamic>>.from(response['rows'] as List), uid);
      if (!_activeFor(uid)) return;
      _syncCursor = (response['nextCursor'] as num).toInt();
      await _box.put(_cursorKey, _syncCursor);
      more = response['hasMore'] == true;
      lastSyncedAt = DateTime.parse(response['cursor'] as String).toUtc();
    }
  }

  /// Last-write-wins per note, on the server's `updated_at`.
  ///
  /// [forUid] is the account the rows were fetched for. If the session has since
  /// changed (logout or expiry completed while this fetch/stream event was in
  /// flight), the rows are dropped rather than merged — otherwise a late fetch
  /// would repopulate the UI with the previous user's notes after sign-out.
  Future<void> _mergeAll(List<Map<String, dynamic>> rows, String forUid) async {
    if (!_activeFor(forUid)) return;
    var changed = false;
    for (final row in rows) {
      if (!_activeFor(forUid)) return; // session ended mid-merge
      // Read before the row is opened: is the cloud copy plain while the vault is unlocked?
      final plainInCloud = rowNeedsSealing(row, vaultUnlocked: _vault.isUnlocked);
      final opened = await _open(row);
      if (!_activeFor(forUid)) return;
      if (opened == null) continue; // encrypted + locked: retry after unlock
      final remote = Note.fromRemote(opened);
      final local = _notes[remote.id];
      // Even an equal-version pull can prove the cloud format. Do not replace
      // a newer acknowledgement's proof with an older remote page.
      if (local == null || remote.serverVersion >= local.serverVersion) {
        if (row['enc_v'] == Vault.encVersion && remote.serverVersion > 0) {
          _encryptedCloudVersions[remote.id] = remote.serverVersion;
        } else {
          _encryptedCloudVersions.remove(remote.id);
        }
      }

      if (local == null) {
        if (plainInCloud) remote.requireResend();
        _notes[remote.id] = remote;
        await _persist(remote.id);
        changed = true;
        continue;
      }

      // Never let a pull clobber an edit that hasn't been pushed yet.
      if (local.dirty) continue;

      if (remote.serverVersion > local.serverVersion) {
        if (plainInCloud) remote.requireResend();
        _notes[remote.id] = remote;
        await _persist(remote.id);
        changed = true;
      } else if (plainInCloud && remote.serverVersion == local.serverVersion) {
        // This device already has that version, but the cloud still holds it as plain text.
        local.requireResend();
        await _persist(local.id);
        changed = true;
      }
    }
    if (changed && _userId == forUid) notifyListeners();
  }

  /// Seal local content and upload only versions not known encrypted in cloud.
  ///
  /// Runs after the vault is created and after every unlock, so notes written
  /// while the vault was off or locked (T2T) are converted to vault notes. It
  /// leaves acknowledged encrypted versions clean. Unknown cloud formats remain
  /// conservative; interrupted conversions and actual edits remain pending.
  ///
  /// Waits for a sync that is already running first: it may still be pulling notes
  /// this method has not seen yet, and skipping it (as a busy [syncNow] does) would
  /// leave those notes plain in the cloud. Returns how many notes are still waiting
  /// to be sent sealed (0 when the migration finished; more when the Server refused
  /// for now, for example without enough energy).
  Future<int> migrateToVault() => _trackNoteMutation(() async {
    if (_loggingOut || _logoutCompleting) {
      throw StateError('Finish the pending logout before converting notes.');
    }
    _assertCacheOwner();
    if (!_vault.isUnlocked) return 0;
    await _whenIdle();
    _assertCacheOwner();
    if (_loggingOut || _logoutCompleting) {
      throw StateError('Finish the pending logout before converting notes.');
    }
    if (_notes.isEmpty) return 0;
    debugPrint('NotesRepository: migrating ${_notes.length} notes into the vault');
    for (final n in _notes.values.toList()) {
      if (n.serverVersion <= 0 || _encryptedCloudVersions[n.id] != n.serverVersion) {
        n.requireResend();
      }
      await _persist(n.id);
    }
    notifyListeners();
    await syncNow();
    final waiting = pendingCount;
    debugPrint('NotesRepository: vault migration ${waiting == 0 ? 'complete' : 'left $waiting notes waiting'}');
    return waiting;
  });

  /// After unlocking on a device that was holding notes it could not read,
  /// re-read the local cache, pull everything, and fold any plaintext notes
  /// into the vault.
  Future<void> reloadAfterUnlock() => _trackNoteMutation(() async {
    if (_loggingOut) {
      throw StateError('Finish the pending logout before reloading notes.');
    }
    _assertCacheOwner();
    // A sync that started before the unlock may still be merging rows. Let it finish, so the
    // reload below sees every row it stored and its late rows are not merged into a cache that
    // is being rebuilt.
    await _whenIdle();
    _assertCacheOwner();
    if (_loggingOut) {
      throw StateError('Finish the pending logout before reloading notes.');
    }
    await _loadFromDisk();
    _assertCacheOwner();
    if (_logoutCompleting) {
      // The security gate must still be able to open local ciphertext after a
      // restart. Completion replay allows reads only: no pull, cursor change,
      // migration or new upload may run with a possibly revoked session.
      notifyListeners();
      return;
    }
    _scheduleCooldownRetry();
    // A locked pull skipped encrypted rows but still advanced the cursor.
    await _resetCursor();
    lastSyncedAt = null;
    notifyListeners();
    await syncNow();
    await migrateToVault();
  });

  /// Any sealed payload this device already holds, so an offline device can
  /// check a recovery phrase without reaching the server.
  String? get sampleCiphertext {
    if (!_cacheReady || !_ownsCache(_userId)) return null;
    for (final raw in _box.values) {
      if (raw is Map && raw['id'] is String) {
        final v = raw['enc_v'];
        final p = raw['payload'];
        if (v is int && v >= 1 && p is String && p.isNotEmpty) return p;
      }
    }
    return null;
  }

  // ---- recycle bin ------------------------------------------------------

  /// Deleted notes this device still holds, most recently deleted first.
  ///
  /// A deleted note is a tombstone that keeps its content, so it can be put
  /// back. Its cloud file sits in the Google Drive trash meanwhile.
  @override
  List<Note> get binNotes {
    if (!_ownsCache(_userId)) return [];
    final list = _notes.values.where((n) => n.deleted).toList();
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  /// Puts a deleted note back. False when it is not in the bin or the note
  /// limit leaves no room for it.
  @override
  Future<bool> restoreNote(String id) => _trackNoteMutation(() async {
    _assertWritable(id);
    final n = _notes[id];
    if (n == null || !n.deleted || isAtLimit) return false;
    n.deleted = false;
    n.touch();
    // Restored before its deletion was sent: the cloud still has it, so there is nothing to send.
    n.settleDirty();
    await _persist(id);
    notifyListeners();
    if (n.dirty) _scheduleAutoSync();
    return true;
  });

  /// Read-only: what deleting [ids] for good needs now, frozen for a
  /// confirmation (see [BinPurgeConsent]). A note needs a sync first when it
  /// has a change waiting and the cloud may hold, or be receiving, a copy of
  /// it: the same rule [deleteForever] applies. Each fact carries the record
  /// held now as its generation: a pull installs a new record, while an
  /// acknowledgement of this store's upload settles the same one in place.
  /// Changes nothing.
  BinPurgeConsent binPurgeConsent(Iterable<String> ids) => BinPurgeConsent(
      (this, _userId, _api.sessionRevision, _lifecycleRevision), {
        for (final id in ids)
          id: switch (_notes[id]) {
            final n? => BinPurgeFact(
                needsSync: n.dirty && (n.serverVersion > 0 || _mayHaveReachedCloud(id)),
                deleted: n.deleted, contentSig: n.contentSig, serverVersion: n.serverVersion,
                dirty: n.dirty, updatedAt: n.updatedAt, generation: n),
            null => null,
          },
      });

  /// Removes deleted notes from this device for good. A deletion that has not
  /// reached the cloud yet is synced first: forgetting it locally would let the
  /// note come back from the cloud on the next pull. Returns how many stored
  /// copies were removed; 0 means none was, for example because that sync
  /// failed. A batch that stops part way returns only what it removed, and
  /// the notes it did not remove stay in this session's bin.
  ///
  /// With [consent] (from [binPurgeConsent] for exactly [ids]) nothing is
  /// removed unless every confirmed note is still as confirmed, in the same
  /// account, session and lifecycle. The call must start from exactly the
  /// confirmed notes, so an acknowledgement is accepted only from this call's
  /// own sync, and only while nothing else was seen changing them: a restore
  /// and re-delete during that sync, or an acknowledgement seen while another
  /// note change runs, needs a fresh confirmation. Checked again after the
  /// sync and after the wait for writes, and the identity before each stored
  /// copy is dropped.
  @override
  Future<int> deleteForever(Iterable<String> ids, {BinPurgeConsent? consent}) => _trackNoteMutation(() async {
    _assertWritable();
    final asked = ids.toList();
    if (consent != null && !consent.unchanged(binPurgeConsent(asked))) return 0;
    final owner = consent ?? binPurgeConsent(const []);
    bool owned() => _ownsCache(_userId) && owner.sameIdentity(binPurgeConsent(const []));
    final targets = asked.where((id) => _notes[id]?.deleted == true).toList();
    if (targets.isEmpty) return 0;
    bool unsent() => binPurgeConsent(targets).needsSync;
    if (unsent()) {
      if (!SyncStatusHelper.isSyncOn) return 0;
      // Every change the store announces is seen here. An acknowledgement
      // seen while another note change runs cannot be told apart from that
      // change being masked by it.
      final attempt = consent == null ? null : _SyncAttemptCollector();
      var unproven = false;
      void watch() {
        if (consent == null || unproven) return;
        final now = binPurgeConsent(asked);
        unproven = !consent.allows(now) ||
            (consent.acknowledged(now) &&
                (attempt?.activity != SyncAttemptActivity.started ||
                    _activeNoteMutations > 1));
      }
      addListener(watch);
      try {
        if (attempt == null) {
          await syncNow();
        } else {
          await _syncNow(instant: false, report: attempt);
        }
      } finally {
        removeListener(watch);
      }
      watch();
      // Joining an existing sync cannot establish this purge's provenance.
      if (attempt != null && attempt.activity != SyncAttemptActivity.started) return 0;
      if (unproven || unsent()) return 0;
    }
    final held = <String, Note>{
      for (final id in targets)
        if (_notes.remove(id) case final n?) id: n,
    };
    var removed = 0;
    try {
      // Let an in-flight write finish, then drop the stored copies.
      await _drainWrites();
      _assertCacheOwner();
      // A pull may have stored a new note under an id meanwhile. A confirmed
      // batch then removes nothing; another caller skips that note.
      if (consent != null && (!owned() || targets.any(_notes.containsKey))) return 0;
      for (final id in targets) {
        if (!owned()) break;
        if (_notes.containsKey(id)) continue;
        try {
          await _box.delete(id);
        } catch (_) {
          // A confirmed batch can still describe its completed deletions.
          // Keep the original error contract for other callers and when
          // the store has no durable success to report.
          if (consent == null || removed == 0) rethrow;
          break;
        }
        held.remove(id);
        removed++;
      }
    } finally {
      // What was not removed goes back to the session it belongs to. Another
      // session's stored copy stays where it is, out of this memory.
      if (owned()) {
        for (final MapEntry(key: id, value: n) in held.entries) {
          if (identical(_notes.putIfAbsent(id, () => n), n)) unawaited(_persist(id));
        }
      }
      notifyListeners();
    }
    return removed;
  });

  // ---- maintenance ------------------------------------------------------

  /// Number of live notes in the cloud, or null when the cloud cannot be reached.
  ///
  /// Reads a count only: nothing is pulled or merged, so checking the cloud can
  /// never change the notes on this device. It counts rows, not readable notes:
  /// an encrypted row still counts while this device is locked, which is what
  /// makes the on-device and in-cloud numbers comparable.
  @override
  Future<int?> cloudCount() async {
    if (_userId == null) return null;
    try {
      return await _api.remoteNoteCount();
    } catch (e) {
      debugPrint('NotesRepository.cloudCount failed: $e');
      return null;
    }
  }

  /// Empties the CLOUD copy of this account's notes and leaves this device alone.
  ///
  /// The Server removes the Drive files and the note rows without leaving
  /// tombstones, so no pull can tell any device to delete its notes. Every note
  /// here is then at "version 0" in the cloud (it is not there), so an edit or
  /// [markAllForUpload] writes it again as a new cloud note.
  ///
  /// Deliberately leaves the vault row alone: it holds the phrase verifier, and
  /// dropping it would strand notes still encrypted on other devices.
  @override
  Future<WipeOutcome> wipeRemote() async {
    _assertCacheOwner();
    if (_hasSavedLogout || _loggingOut) {
      return const WipeOutcome(false, 'Finish the pending logout before wiping cloud notes.');
    }
    final uid = _userId;
    if (uid == null) return const WipeOutcome(false, 'Not signed in.');
    if (_stopped || _lockingVault) {
      return const WipeOutcome(false, 'Notes are changing session. Please retry.');
    }
    if (_wipingCloud) {
      return const WipeOutcome(false, 'A cloud wipe is already in progress.');
    }
    final lifecycle = _lifecycleRevision, session = _api.sessionRevision;
    bool current() => _activeFor(uid) && lifecycle == _lifecycleRevision &&
        session == _api.sessionRevision;
    const changed = WipeOutcome(false, 'Session changed. Reopen Cloud Notes.');
    _wipingCloud = true;
    _cloudWipeRevision++;
    notifyListeners();
    try {
      // Consume any earlier receipt/pull before resetting its cloud versions.
      // Connecting attempts are fenced by the revision even after this ends.
      await _whenIdle();
      if (!current()) return changed;
      try {
        await _api.wipeRemoteNotes();
      } catch (e) {
        if (!current()) return changed;
        lastError = e.toString();
        debugPrint('NotesRepository.wipeRemote failed: $e');
        return const WipeOutcome(false,
            'Could not wipe the cloud. Check your connection and try again; nothing on this device was changed.');
      }
      if (!current()) return changed;
      _encryptedCloudVersions.clear();
      for (final id in _notes.keys.toList()) {
        if (!current()) return changed;
        _notes[id]?.serverVersion = 0;
        _notes[id]?.syncedSig = '';
        await _persist(id);
      }
      if (!current()) return changed;
      // A saved push refers to cloud versions that no longer exist.
      await _box.delete(_pendingPushKey);
      if (!current()) return changed;
      lastSyncedAt = null;
      lastError = null;
      return const WipeOutcome(true,
          'Cloud notes wiped. The notes on this device are untouched.');
    } finally {
      _wipingCloud = false;
      if (pendingCount > 0) _scheduleAutoSync();
      notifyListeners();
    }
  }

  /// Removes every note from THIS DEVICE only. The cloud copy is not touched, so
  /// the notes download again on the next sync. Notes that were never uploaded
  /// are gone for good: [pendingCount] says how many before the caller asks.
  @override
  Future<int> wipeLocalNotes() => _trackNoteMutation(() async {
    _assertCacheOwner();
    if (_hasSavedLogout || _loggingOut) {
      throw StateError('Finish the pending logout before removing local notes.');
    }
    final removed = _notes.length;
    _notes.clear();
    _projections.clear();
    _syncCursor = null;
    lastSyncedAt = null;
    // Let an in-flight write finish first, or it lands after the clear.
    await _drainWrites();
    _assertCacheOwner();
    await _box.clear();
    final uid = _userId;
    // Keep the cache tagged with this account so the next load still recognises it.
    if (uid != null) await _box.put(_ownerKey, uid);
    notifyListeners();
    return removed;
  });

  /// Marks every live note as waiting to upload, so the next sync writes all of
  /// them to the cloud. Used to refill a cloud that was wiped.
  @override
  Future<int> markAllForUpload() => _trackNoteMutation(() async {
    _assertWritable();
    var marked = 0;
    for (final n in _notes.values.toList()) {
      if (n.deleted) continue;
      n.dirty = true;
      // Forced: send it even if this device believes the cloud already has it.
      n.syncedSig = '';
      marked++;
      await _persist(n.id);
    }
    notifyListeners();
    return marked;
  });
}

/// An editor's write permission: this store, the account, its session and
/// the store's lifecycle when the editor opened.
final class _EditorContext implements NoteEditorContext {
  _EditorContext(this.store, this.uid, this.session, this.lifecycle);
  final NotesRepository store;
  final String uid;
  final int session;
  final int lifecycle;
}
