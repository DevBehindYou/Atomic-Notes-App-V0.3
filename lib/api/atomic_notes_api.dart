import 'dart:async';
import 'dart:convert';
import 'package:atomic_notes/api/energy_rewards.dart';
import 'package:atomic_notes/api/logout_protocol.dart';
import 'package:atomic_notes/api/logout_recovery.dart';
import 'package:atomic_notes/api/push_acknowledgement.dart';
import 'package:atomic_notes/api/user_sessions.dart';

import 'package:atomic_notes/authentication/auth_services/cred.dart';
import 'package:atomic_notes/database/notification_models.dart' show parseAcknowledgedAt;
import 'package:atomic_notes/security/secure_options.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:cryptography/cryptography.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:atomic_notes/database/note.dart' show newId;

export 'package:atomic_notes/api/push_acknowledgement.dart'
    show PushReceipt, PushReply;

class ApiException implements Exception {
  final String code;
  final int statusCode;
  final int? retryAfterSeconds;
  ApiException(this.code, this.statusCode, {this.retryAfterSeconds});
  @override
  String toString() => code;
}

/// The authenticated transport boundary. Every response belongs to the exact
/// session that sent it, including re-login to the same account.
class ApiClient {
  ApiClient._({http.Client? client, FlutterSecureStorage? storage,
      Uri? baseUrl, Duration requestTimeout = const Duration(seconds: 30)})
      : _client = client ?? http.Client(),
        _storage = storage ?? const FlutterSecureStorage(aOptions: kSecureAndroidOptions),
        _baseUrl = baseUrl, _requestTimeout = requestTimeout;
  static final ApiClient instance = ApiClient._();

  @visibleForTesting
  factory ApiClient.forTest({required http.Client client, required Uri baseUrl,
      FlutterSecureStorage? storage, Duration requestTimeout = const Duration(seconds: 30)}) =>
      ApiClient._(client: client, baseUrl: baseUrl, storage: storage, requestTimeout: requestTimeout);

  final http.Client _client;
  final FlutterSecureStorage _storage;
  final Uri? _baseUrl;
  final Duration _requestTimeout;
  static const _tokenKey = 'atomic_api_session_token';
  static const _userIdKey = 'atomic_api_user_id';
  static const _userEmailKey = 'atomic_api_user_email';
  static const _logoutCompletionKey = 'atomic_api_logout_completion';
  static final _logoutAttemptPattern = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
  final CredService _cred = CredService();
  String? _cachedToken;
  String? _cachedUserId;
  String? _cachedUserEmail;
  String? _logoutCompletionAttempt;
  final _revision = ValueNotifier<int>(0);
  ValueListenable<int> get sessionChanges => _revision;
  int get _sessionRevision => _revision.value;
  int get sessionRevision => _sessionRevision;
  Future<void> _storageWrites = Future<void>.value();
  final StreamController<void> _sessionEndedController = StreamController<void>.broadcast();
  Stream<void> get onSessionEnded => _sessionEndedController.stream;

  late final GoogleSignIn _google = GoogleSignIn(
    forceCodeForRefreshToken: true,
    scopes: const ['email', 'https://www.googleapis.com/auth/drive.file'],
    serverClientId: _cred.GOOGLE_SERVER_CLIENT_ID,
  );

  Future<void> init() async {
    await _storageWrites;
    _cachedToken = await _storage.read(key: _tokenKey);
    _cachedUserId = await _storage.read(key: _userIdKey);
    _cachedUserEmail = await _storage.read(key: _userEmailKey);
    _revision.value++;
    _logoutCompletionAttempt = null;
    final saved = await _storage.read(key: _logoutCompletionKey);
    if (saved != null && _cachedToken != null && _cachedUserId != null) {
      try {
        final record = jsonDecode(saved);
        if (record is! Map || record['userId'] is! String || record['sessionHash'] is! String ||
            record['attemptId'] is! String) {
          throw const FormatException('Invalid logout completion record');
        }
        if (!_logoutAttemptPattern.hasMatch(record['attemptId'] as String) ||
            !RegExp(r'^[0-9a-f]{64}$').hasMatch(record['sessionHash'] as String)) {
          throw const FormatException('Invalid logout completion binding');
        }
        final binding = await logoutSessionHash();
        if (record['userId'] == _cachedUserId && record['sessionHash'] == binding) {
          _logoutCompletionAttempt = record['attemptId'] as String;
        }
      } on FormatException {
        throw ApiException('logout_completion_record_invalid', 409);
      }
    }
  }
  String? get currentUserId => _cachedUserId;
  String? get currentUserEmail => _cachedUserEmail;
  bool get isSignedIn => _cachedToken != null;

  Future<UserSessionInventory> userSessions() async => UserSessionInventory.parse(
    await _request('GET', '/auth/sessions', maxResponseBytes: 16384));

  Future<void> revokeUserSession(String handle) async {
    if (!UserSession.handlePattern.hasMatch(handle)) {
      throw const FormatException('Invalid session handle');
    }
    final reply = await _request('POST', '/auth/sessions/revoke',
      body: {'session_handle': handle}, maxResponseBytes: 16384);
    if (reply is! Map || reply.length != 1 || reply['ok'] != true) {
      throw const FormatException('Invalid session revoke response');
    }
  }
  String? get pendingLogoutCompletion => _logoutCompletionAttempt;

  Future<bool> logoutSyncAvailable() async {
    try {
      final data = await _request('GET', '/notes/logout-capability');
      if (data is! Map || data['available'] is! bool) {
        throw const FormatException('Invalid logout capability');
      }
      return data['available'] as bool;
    } on ApiException catch (error) {
      if (error.statusCode == 404) return false;
      rethrow;
    }
  }

  Future<void> signOutIfCurrent(int expectedRevision) async {
    if (expectedRevision != _sessionRevision) {
      throw ApiException('session_changed', 409);
    }
    await signOut();
    if (isSignedIn) throw ApiException('session_changed', 409);
  }

  /// Stable across restart for this exact token, without exposing the token.
  /// A same-account re-login has a different binding and cannot adopt its plan.
  Future<String> logoutSessionHash() async {
    final revision = _sessionRevision, token = _cachedToken;
    if (token == null || _cachedUserId == null) throw ApiException('missing_token', 401);
    final hash = await Sha256().hash(utf8.encode(token));
    if (revision != _sessionRevision) throw ApiException('session_changed', 409);
    return hash.bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = _baseUrl ?? Uri.parse(_cred.API_BASE_URL);
    return base.replace(path: '${base.path}$path',
      queryParameters: query?.isNotEmpty == true ? query : null);
  }

  Future<void> _queueStorage(Future<void> Function() action) {
    final write = _storageWrites.then((_) => action());
    _storageWrites = write.catchError((_) {});
    return write;
  }

  Future<void> _clearSession() {
    _cachedToken = null;
    _cachedUserId = null;
    _cachedUserEmail = null;
    _logoutCompletionAttempt = null;
    _revision.value++;
    final clearing = _queueStorage(() async {
      await _storage.delete(key: _tokenKey);
      await _storage.delete(key: _userIdKey);
      await _storage.delete(key: _userEmailKey);
      await _storage.delete(key: _logoutCompletionKey);
    });
    _sessionEndedController.add(null);
    return clearing;
  }

  Future<void> _saveSession(String token, String userId, String email) {
    _cachedToken = token;
    _cachedUserId = userId;
    _cachedUserEmail = email;
    _logoutCompletionAttempt = null;
    _revision.value++;
    return _queueStorage(() async {
      await _storage.write(key: _tokenKey, value: token);
      await _storage.write(key: _userIdKey, value: userId);
      await _storage.write(key: _userEmailKey, value: email);
      await _storage.delete(key: _logoutCompletionKey);
    });
  }

  Future<dynamic> _request(String method, String path, {Object? body,
      Map<String, String>? query, bool authenticated = true,
      Duration? timeout, bool acceptSyncFailure = false, int? maxResponseBytes,
      int? expectedStatus}) async {
    final revision = _sessionRevision;
    final token = authenticated ? _cachedToken : null;
    if (authenticated && _logoutCompletionAttempt != null && path != '/notes/logout-attempt/complete') {
      throw ApiException('logout_completion_pending', 409);
    }
    final request = http.Request(method, _uri(path, query));
    request.headers['Content-Type'] = 'application/json';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (body != null) request.body = jsonEncode(body);
    late http.Response response;
    try {
      response = await _client.send(request).then((streamed) async {
        if (maxResponseBytes == null) return http.Response.fromStream(streamed);
        final bytes = <int>[];
        // Do not trust Content-Length. Throwing cancels the owned subscription.
        await for (final chunk in streamed.stream) {
          if (bytes.length + chunk.length > maxResponseBytes) {
            throw ApiException('invalid_response', streamed.statusCode);
          }
          bytes.addAll(chunk);
        }
        return http.Response.bytes(bytes, streamed.statusCode, headers: streamed.headers);
      }).timeout(timeout ?? _requestTimeout);
    } catch (_) {
      if (revision != _sessionRevision) throw ApiException('session_changed', 409);
      rethrow;
    }
    // Reject both success and failure from old sessions before interpreting
    // anything. Account ID alone cannot detect A -> sign-out -> A.
    if (revision != _sessionRevision) throw ApiException('session_changed', 409);
    dynamic decoded;
    try {
      final text = maxResponseBytes == null ? response.body : utf8.decode(response.bodyBytes);
      decoded = text.isEmpty ? <String, dynamic>{} : jsonDecode(text);
    }
    on FormatException {
      if (response.statusCode >= 200 && response.statusCode < 300) {
        throw ApiException('invalid_response', response.statusCode);
      }
      decoded = <String, dynamic>{};
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (expectedStatus != null && response.statusCode != expectedStatus) {
        throw ApiException('invalid_response', response.statusCode);
      }
      return decoded;
    }
    final code = decoded is Map && decoded['error'] is String
        ? decoded['error'] as String : 'http_${response.statusCode}';
    if (response.statusCode == 401 && code != 'missing_token' && token != null && _logoutCompletionAttempt == null) {
      unawaited(_clearSession().catchError((_) {}));
    }
    if (acceptSyncFailure && response.statusCode == 502 && code == 'note_sync_failed') return decoded;
    final wait = decoded is Map ? decoded['retry_after_seconds'] : null;
    throw ApiException(code, response.statusCode, retryAfterSeconds: wait is num ? wait.toInt() : null);
  }

  Future<void> signInWithGoogle() async {
    final account = await _google.signIn();
    if (account == null) throw ApiException('cancelled', 0);
    final code = account.serverAuthCode;
    if (code == null) throw ApiException('no_server_auth_code', 0);
    final data = await _request('POST', '/auth/google/mobile',
      authenticated: false, body: {'serverAuthCode': code}) as Map;
    final user = data['user'] as Map;
    await _saveSession(data['token'] as String, user['id'] as String, user['email'] as String);
  }

  Future<void> signOut() async {
    final revision = _sessionRevision;
    try {
      await _request('POST', '/auth/logout', timeout: const Duration(seconds: 10));
    } catch (_) { /* Always complete local logout even when revocation is unavailable. */ }
    if (revision != _sessionRevision) return;
    try { await _google.signOut().timeout(const Duration(seconds: 5)); } catch (_) {}
    if (revision != _sessionRevision) return;
    await _clearSession();
  }

  /// The separate routes prevent a legacy server from silently pricing every
  /// batch of one user action as an independent instant sync.
  Future<Set<String>> missingManualNotes(List<String> ids) async {
    final data = await _request('POST', '/notes/manual-inventory',
        body: {'ids': ids}, maxResponseBytes: 32768, expectedStatus: 200);
    if (data is! Map || data['version'] != 1 || data['missing'] is! List) {
      throw const FormatException('Invalid cloud inventory');
    }
    final missing = (data['missing'] as List).cast<String>().toSet();
    if (missing.length != (data['missing'] as List).length ||
        !ids.toSet().containsAll(missing)) {
      throw const FormatException('Invalid missing note IDs');
    }
    return missing;
  }

  Future<PushReply> pushManualNotes(List<Map<String, dynamic>> rows,
      {required String requestId, required String root, List<String>? plan}) async {
    final decoder = PushAcknowledgementDecoder(rows);
    final data = await _request('POST', '/notes/manual-push',
        body: {'rows': rows, 'requestId': requestId, 'mode': 'instant',
          'manualRoot': root, if (plan != null) 'plan': plan},
        timeout: const Duration(seconds: 90), acceptSyncFailure: true) as Map;
    return decoder.decode(data, requestId: requestId, instant: true);
  }

  Future<PushReply> pushNotes(List<Map<String, dynamic>> rows,
      {required String requestId, bool instant = false}) async {
    // Freeze identity/version primitives before transport awaits. Validation
    // binds acknowledgements to these submitted rows, never later caller edits.
    final sentRows = rows.map((row) => Map<String, dynamic>.from(row)).toList();
    final decoder = PushAcknowledgementDecoder(sentRows);
    final data = await _request('POST', '/notes/push',
      body: {'rows': sentRows, 'requestId': requestId, 'mode': instant ? 'instant' : 'standard'},
      timeout: const Duration(seconds: 90), acceptSyncFailure: true) as Map;
    return decoder.decode(data, requestId: requestId, instant: instant);
  }

  Future<LogoutAdmission> beginLogoutSync(String attemptId, List<Map<String, dynamic>> batches) async {
    final data = await _request('POST', '/notes/logout-attempt', body: {'attemptId': attemptId, 'batches': batches});
    return LogoutAdmission.parse(data, attemptId, batches.length);
  }

  /// Read-only and session-fenced. No plan adoption, receipt application,
  /// completion marker or local logout is authorized by this snapshot.
  Future<LogoutRecoveryStatus> inspectLogoutRecovery(LogoutRecoveryQuery query) async {
    final data = await _request('POST', '/notes/logout-attempt/recovery-status',
      body: query.toWire(), maxResponseBytes: LogoutRecoveryQuery.maxWireBytes);
    return LogoutRecoveryStatus.parse(data, query);
  }

  /// Read-only receipt delivery. Applying these results requires a separately
  /// authorized/fenced recovery operation and durable local reconciliation.
  Future<LogoutRecoveryReceipts> readLogoutRecoveryReceipts(LogoutRecoveryQuery query) async {
    final data = await _request('POST', '/notes/logout-attempt/recovery-receipts',
      body: query.toWire(), maxResponseBytes: LogoutRecoveryReceipts.maxWireBytes);
    return LogoutRecoveryReceipts.parse(data, query);
  }

  /// Settles only the old, fully receipted attempt. It does not sign out this
  /// fresh session or authorize erasing notes before durable reconciliation.
  Future<LogoutRecoveryReceipts> commitLogoutRecovery(LogoutRecoveryQuery query) async {
    final data = await _request('POST', '/notes/logout-attempt/recovery-commit',
      body: query.toWire(), maxResponseBytes: LogoutRecoveryReceipts.maxWireBytes);
    final receipt = LogoutRecoveryReceipts.parse(data, query);
    if (receipt.state == LogoutRecoveryState.prepared) {
      throw const FormatException('Logout recovery is not terminal');
    }
    return receipt;
  }

  Future<PushReply> pushLogoutNotes(LogoutEnvelope envelope) async {
    final decoder = PushAcknowledgementDecoder(envelope.rows);
    final data = await _request('POST', '/notes/push', body: envelope.toWire(),
      timeout: const Duration(seconds: 90), acceptSyncFailure: true) as Map;
    final reply = decoder.decode(data, requestId: envelope.requestId, instant: true);
    if (reply.receipt == null) {
      throw const FormatException('Invalid logout push receipt');
    }
    return reply;
  }

  Future<void> completeLogoutSync(String attemptId) async {
    if (!_logoutAttemptPattern.hasMatch(attemptId)) throw const FormatException('Invalid logout attempt');
    final revision = _sessionRevision, owner = _cachedUserId;
    final binding = await logoutSessionHash();
    if (revision != _sessionRevision) throw ApiException('session_changed', 409);
    if (_logoutCompletionAttempt != null && _logoutCompletionAttempt != attemptId) {
      throw ApiException('logout_completion_pending', 409);
    }
    // Keep the token available after completion reply loss, even if an earlier
    // ordinary request returns a revoked-session 401. Persist before HTTP.
    _logoutCompletionAttempt = attemptId;
    await _queueStorage(() async {
      if (revision != _sessionRevision) throw ApiException('session_changed', 409);
      await _storage.write(key: _logoutCompletionKey, value: jsonEncode({
        'attemptId': attemptId, 'userId': owner, 'sessionHash': binding,
      }));
    });
    if (revision != _sessionRevision) throw ApiException('session_changed', 409);
    try {
      await _closeLogoutAttempt(attemptId, false);
    } on ApiException catch (error) {
      // These exact replies prove this route did not complete/revoke. Unknown
      // transport/Server errors retain the marker for completion-first replay.
      if ((error.code == 'logout_sync_incomplete' || error.code == 'logout_sync_unavailable') &&
          revision == _sessionRevision) {
        await _queueStorage(() async {
          if (revision == _sessionRevision) await _storage.delete(key: _logoutCompletionKey);
        });
        if (revision == _sessionRevision) _logoutCompletionAttempt = null;
      }
      rethrow;
    }
  }
  Future<void> abortLogoutSync(String attemptId) => _closeLogoutAttempt(attemptId, true);

  Future<void> _closeLogoutAttempt(String attemptId, bool abort) async {
    final data = await _request('POST', '/notes/logout-attempt/${abort ? 'abort' : 'complete'}',
      body: {'attemptId': attemptId});
    if (data is! Map || data['ok'] != true || data['attemptId'] != attemptId ||
        data['state'] != (abort ? 'aborted' : 'completed')) {
      throw const FormatException('Invalid logout completion');
    }
    // Keep local auth until the caller safely finishes its cache/key handling.
    // Session-revision fencing above also applies to completion receipt replay.
  }

  Future<Map<String, dynamic>> pullNotes({int? after, bool encOnly = false}) async =>
    Map<String, dynamic>.from(await _request('GET', '/notes/pull', query: {
      if (encOnly) 'encOnly': 'true', if (after != null) 'after': after.toString(),
    }, timeout: const Duration(seconds: 90)) as Map);
  Future<int> remoteNoteCount() async => (await _request('GET', '/notes/count'))['count'] as int;
  Future<void> wipeRemoteNotes() async { await _request('DELETE', '/notes', timeout: const Duration(seconds: 90)); }
  Future<Map<String, dynamic>?> getVault() async {
    try { return await _request('GET', '/vault') as Map<String, dynamic>; }
    on ApiException catch (e) { if (e.statusCode == 404) return null; rethrow; }
  }
  Future<void> createVault({required String verifier, required int kdfMemory,
      required int kdfIterations, required int kdfParallelism}) async {
    await _request('POST', '/vault', body: {'verifier': verifier, 'kdfMemory': kdfMemory,
      'kdfIterations': kdfIterations, 'kdfParallelism': kdfParallelism});
  }
  int _coinReplayRevision = -1;
  bool _coinReplaySupported = false;
  Future<Map<String, dynamic>> energyState() async {
    final state = await _request('GET', '/energy') as Map<String, dynamic>;
    _coinReplayRevision = sessionRevision;
    _coinReplaySupported = state['coin_request_replay'] == true;
    return state;
  }
  Future<int?> pendingCoinConversion() async {
    final user = currentUserId, revision = sessionRevision;
    if (user == null) return null;
    final saved = await _storage.read(key: 'atomic_coin_conversion_$user');
    if (revision != sessionRevision) throw ApiException('session_changed', 409);
    return saved == null ? null : (jsonDecode(saved) as Map)['coins'] as int;
  }

  bool _converting = false;

  /// Save before sending. An ambiguous response survives process restart and account switching.
  Future<void> energyConvert(int coins, {String? policyVersion}) async {
    if (_converting) throw ApiException('coin_conversion_busy', 409);
    final user = currentUserId;
    final revision = sessionRevision;
    if (user == null) throw ApiException('missing_token', 401);
    _converting = true;
    final key = 'atomic_coin_conversion_$user';
    try {
      if (_coinReplayRevision != revision || !_coinReplaySupported) await energyState();
      if (revision != sessionRevision) throw ApiException('session_changed', 409);
      if (!_coinReplaySupported) throw ApiException('coin_replay_unavailable', 409);
      final saved = await _storage.read(key: key);
      final pending = saved == null ? <String, dynamic>{
        'coins': coins, 'request_id': newId(),
        // Replays keep the original quote, including an absent legacy version.
        if (policyVersion != null) 'policy_version': policyVersion,
      } : Map<String, dynamic>.from(jsonDecode(saved) as Map);
      if (pending['coins'] != coins) {
        throw ApiException('coin_conversion_pending_${pending['coins']}', 409);
      }
      await _queueStorage(() => _storage.write(key: key, value: jsonEncode(pending)));
      if (revision != sessionRevision) throw ApiException('session_changed', 409);
      try {
        await _request('POST', '/energy/convert', body: pending);
      } on ApiException catch (e) {
        // Only explicit no-write refusals clear the request. Timeouts/5xx/401/unknown outcomes retain it.
        if ((e.statusCode == 409 && e.code == 'policy_version_changed') ||
            ['insufficient_coins', 'energy_cap_exceeded', 'invalid_amount'].contains(e.code)) {
          await _queueStorage(() => _storage.delete(key: key));
        }
        rethrow;
      }
      await _queueStorage(() => _storage.delete(key: key));
    } finally {
      _converting = false;
    }
  }
  Future<List<EnergyReward>> energyRewards() async {
    if (!isSignedIn || currentUserId == null) throw ApiException('missing_token', 401);
    return EnergyReward.parseList(
      await _request('GET', '/energy/rewards', maxResponseBytes: 256 * 1024));
  }

  int? _claimRevision;
  Future<RewardReceipt> _submitReward(Future<RewardReceipt> Function() submit) async {
    if (!isSignedIn || currentUserId == null) throw ApiException('missing_token', 401);
    final revision = sessionRevision;
    if (_claimRevision == revision) throw ApiException('reward_claim_busy', 409);
    _claimRevision = revision;
    try {
      return await submit();
    } finally {
      if (_claimRevision == revision) _claimRevision = null;
    }
  }

  Future<RewardReceipt> claimEnergyReward(String rewardId) => _submitReward(() async {
    final id = EnergyReward.validateId(rewardId);
    final data = await _request('POST', '/energy/rewards/claim',
      body: {'reward_id': id}, maxResponseBytes: 4096);
    return RewardReceipt.parse(data, id);
  });

  Future<RewardReceipt> redeemEnergyReward(String code) => _submitReward(() async {
    EnergyReward.validateCode(code);
    late final Object? data;
    try {
      data = await _request('POST', '/energy/rewards/redeem',
        body: {'code': code}, maxResponseBytes: 4096, expectedStatus: 200);
    } on ApiException catch (error) {
      // Never propagate arbitrary server text that may echo the submitted code.
      if (const {'invalid_request', 'invalid_token', 'operation_denied',
        'owner_mismatch', 'reward_unavailable', 'session_changed',
        'logout_completion_pending', 'invalid_response'}.contains(error.code)) {
        rethrow;
      }
      throw ApiException('redemption_failed', error.statusCode);
    } on Exception {
      throw ApiException('redemption_failed', 0);
    }
    return RewardReceipt.redemption(data);
  });

  Future<Map<String, dynamic>> coinBatches({String? cursor}) async =>
    await _request('GET', '/energy/coins', query: cursor == null ? null : {'cursor': cursor}) as Map<String, dynamic>;
  bool _buyingCapacity = false;
  Future<Map<String, dynamic>> upgradeNoteLimit(int fromLimit,
      {String? policyVersion, int? targetLimit}) async {
    final user = currentUserId;
    final revision = sessionRevision;
    if (user == null) throw ApiException('missing_token', 401);
    if (_buyingCapacity) throw ApiException('capacity_busy', 409);
    _buyingCapacity = true;
    final key = 'atomic_capacity_${user}_${fromLimit}_${targetLimit ?? 'next'}';
    try {
      final saved = await _storage.read(key: key);
      if (revision != sessionRevision) throw ApiException('session_changed', 409);
      final order = saved == null ? <String, dynamic>{
        'from_limit': fromLimit,
        if (targetLimit != null) 'target_limit': targetLimit,
        if (policyVersion != null) 'policy_version': policyVersion,
        'request_id': newId(),
      } : Map<String, dynamic>.from(jsonDecode(saved) as Map);
      if (order['from_limit'] != fromLimit || order['target_limit'] != targetLimit) {
        throw ApiException('invalid_capacity_order', 409);
      }
      await _queueStorage(() => _storage.write(key: key, value: jsonEncode(order)));
      if (revision != sessionRevision) throw ApiException('session_changed', 409);
      try {
        final response = await _request('POST', '/energy/note-limit', body: order)
            as Map<String, dynamic>;
        await _queueStorage(() => _storage.delete(key: key));
        return response;
      } on ApiException catch (e) {
        if (e.statusCode == 409 && const {'policy_version_changed', 'invalid_amount',
            'insufficient_coins', 'note_limit_ceiling'}.contains(e.code)) {
          await _queueStorage(() => _storage.delete(key: key));
        }
        rethrow;
      }
    } finally {
      _buyingCapacity = false;
    }
  }
  Future<List<Map<String, dynamic>>> notificationsFeed({String? appVersion}) async {
    final data = await _request('GET', '/notifications',
      query: appVersion == null ? null : {'app_version': appVersion}) as Map;
    return (data['rows'] as List).map((row) => Map<String, dynamic>.from(row as Map)).toList();
  }
  Future<void> markNotificationRead(String id, {String? openedByAppVersion}) async {
    await _request(
      'POST',
      '/notifications/${Uri.encodeComponent(id)}/read',
      query: openedByAppVersion == null
          ? null
          : {'opened': '1', 'app_version': openedByAppVersion},
    );
  }
  Future<void> markAllNotificationsRead({String? appVersion}) async {
    await _request('POST', '/notifications/read-all', query: appVersion == null ? null : {'app_version': appVersion});
  }
  Future<void> dismissNotification(String id) async { await _request('POST', '/notifications/${Uri.encodeComponent(id)}/dismiss'); }
  Future<DateTime> acknowledgeNotification(String id, {String? appVersion}) async {
    final data = await _request(
      'POST',
      '/notifications/${Uri.encodeComponent(id)}/acknowledge',
      query: appVersion == null ? null : {'app_version': appVersion},
      expectedStatus: 200,
    );
    final acknowledgedAt = data is Map && data['ok'] == true
        ? parseAcknowledgedAt(data['acknowledged_at'])
        : null;
    if (acknowledgedAt == null) throw ApiException('invalid_response', 200);
    return acknowledgedAt;
  }
  Future<String> getUsername() async => (await _request('GET', '/atomicuser'))['username'] as String;
  Future<void> setUsername(String username) async { await _request('PATCH', '/atomicuser', body: {'username': username}); }
}
