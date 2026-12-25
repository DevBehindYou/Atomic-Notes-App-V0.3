import 'dart:async';
import 'dart:convert';

import 'package:atomic_notes/authentication/auth_services/cred.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Kind of informational operational notice emitted by the Server CT48 contract.
enum OperationalNoticeKind {
  maintenance,
  incident,
  resolved;

  static OperationalNoticeKind? tryParse(Object? raw) => switch (raw) {
        'maintenance' => maintenance,
        'incident' => incident,
        'resolved' => resolved,
        _ => null,
      };
}

/// Visibility phase computed by the Server against `server_time`.
enum OperationalNoticePhase {
  scheduled,
  active,
  resolved;

  static OperationalNoticePhase? tryParse(Object? raw) => switch (raw) {
        'scheduled' => scheduled,
        'active' => active,
        'resolved' => resolved,
        _ => null,
      };
}

/// Severity level of an operational notice.
enum OperationalNoticeSeverity {
  info,
  warning,
  critical;

  static OperationalNoticeSeverity? tryParse(Object? raw) => switch (raw) {
        'info' => info,
        'warning' => warning,
        'critical' => critical,
        _ => null,
      };
}

/// Validated public operational notice for Android (`android` or `all` surface).
///
/// Purely informational, anonymous, and in-app only. Never mixed with
/// `NotificationService` (private inbox) or `/api/public/notifications/active`.
/// Notices for other surfaces (`sync`, `web`, `gateway`, `community`) are
/// excluded unless the contract and fixture scope explicitly cover them.
@immutable
class OperationalNotice {
  const OperationalNotice({
    required this.surface,
    required this.revision,
    required this.kind,
    required this.phase,
    required this.severity,
    required this.title,
    required this.message,
    required this.announceAt,
    required this.startsAt,
    required this.endsAt,
    required this.informational,
    required this.channel,
  });

  static const expectedChannel = 'in_app_operational';
  static const allowedSurfaces = {'android', 'all'};
  static const maxTitleLength = 100;
  static const maxMessageLength = 1000;

  final String surface;
  final int revision;
  final OperationalNoticeKind kind;
  final OperationalNoticePhase phase;
  final OperationalNoticeSeverity severity;
  final String title;
  final String message;
  final DateTime? announceAt;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final bool informational;
  final String channel;

  /// Session-scoped dismissal identifier bound to both surface and revision.
  String get dismissKey => '$surface:$revision';

  /// Matches Server visibility rule: expired when `serverNow >= ends_at`.
  bool isExpiredAt(DateTime serverNow) =>
      endsAt != null && !serverNow.isBefore(endsAt!);

  @override
  bool operator ==(Object other) =>
      other is OperationalNotice &&
      other.surface == surface &&
      other.revision == revision &&
      other.kind == kind &&
      other.phase == phase &&
      other.severity == severity &&
      other.title == title &&
      other.message == message &&
      other.announceAt == announceAt &&
      other.startsAt == startsAt &&
      other.endsAt == endsAt &&
      other.informational == informational &&
      other.channel == channel;

  @override
  int get hashCode => Object.hash(
        surface,
        revision,
        kind,
        phase,
        severity,
        title,
        message,
        announceAt,
        startsAt,
        endsAt,
        informational,
        channel,
      );
}

/// Result of one operational notice feed fetch.
@immutable
class OperationalNoticeFeed {
  const OperationalNoticeFeed({
    required this.serverTime,
    required this.notices,
  });

  const OperationalNoticeFeed.empty()
      : serverTime = null,
        notices = const [];

  final DateTime? serverTime;
  final List<OperationalNotice> notices;
}

/// Anonymous, fail-open client for `GET /api/public/operational-notices?surface=android`.
///
/// Sends zero cookies and zero Authorization headers, caps response bytes and
/// request duration, validates every notice strictly, and returns an empty list
/// on any error, timeout, malformed payload, or oversized response.
class OperationalNoticesClient {
  OperationalNoticesClient({
    String? baseUrl,
    http.Client Function()? openClient,
    DateTime Function()? clock,
    Duration? timeout,
    int? maxResponseBytes,
    bool? enabled,
  })  : _baseUrl = baseUrl ?? CredService().API_BASE_URL,
        _openClient = openClient ?? http.Client.new,
        _clock = clock ?? DateTime.now,
        _timeout = timeout ?? defaultTimeout,
        _maxResponseBytes = maxResponseBytes ?? defaultMaxResponseBytes,
        _enabled = enabled ??
            (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  @visibleForTesting
  OperationalNoticesClient.forTest({
    required String baseUrl,
    required http.Client Function() openClient,
    DateTime Function()? clock,
    Duration? timeout,
    int? maxResponseBytes,
    bool enabled = true,
  }) : this(
          baseUrl: baseUrl,
          openClient: openClient,
          clock: clock,
          timeout: timeout,
          maxResponseBytes: maxResponseBytes,
          enabled: enabled,
        );

  static const Duration defaultTimeout = Duration(seconds: 3);
  static const int defaultMaxResponseBytes = 16384;
  static const int _maxNoticeCount = 20;
  static const int _maxSafeInt = 9007199254740991;
  static final _isoInstant = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.\d{1,9})?(Z|([+-])(\d{2}):(\d{2}))$',
  );

  final String _baseUrl;
  final http.Client Function() _openClient;
  final DateTime Function() _clock;
  final Duration _timeout;
  final int _maxResponseBytes;
  final bool _enabled;
  final Set<http.Client> _inFlight = {};
  bool _disposed = false;

  bool get enabled => _enabled;

  /// Current clock reading in UTC (used for local expiry elapsed checks).
  DateTime nowUtc() => _clock().toUtc();

  /// Fetches valid, unexpired operational notices for Android and global (`all`)
  /// surfaces. Returns `const []` on outage, timeout, malformed, or oversized data.
  Future<List<OperationalNotice>> fetch() async => (await fetchFeed()).notices;

  /// Fetches both the validated notices and authoritative `server_time`.
  /// Always fails open to [OperationalNoticeFeed.empty] without throwing.
  Future<OperationalNoticeFeed> fetchFeed() async {
    if (!_enabled || _disposed) return const OperationalNoticeFeed.empty();
    http.Client? client;
    try {
      final base = Uri.parse(_baseUrl);
      if (base.scheme != 'https' ||
          base.host.isEmpty ||
          base.userInfo.isNotEmpty ||
          base.hasFragment ||
          base.hasQuery) {
        return const OperationalNoticeFeed.empty();
      }
      final uri = base.replace(
        path: '/api/public/operational-notices',
        queryParameters: const {'surface': 'android'},
      );
      final request = http.Request('GET', uri)
        ..followRedirects = false
        ..headers['Accept'] = 'application/json'
        ..headers['Cache-Control'] = 'no-store';
      client = _openClient();
      _inFlight.add(client);
      return await _readFeed(client, request).timeout(_timeout);
    } catch (_) {
      // Operational notices are strictly informational and must never block
      // startup, editing, saving, sync, sign-out, or recovery.
      return const OperationalNoticeFeed.empty();
    } finally {
      if (client != null) {
        _inFlight.remove(client);
        client.close();
      }
    }
  }

  /// Closes any in-flight HTTP clients and suppresses further fetches.
  void dispose() {
    _disposed = true;
    final active = _inFlight.toList(growable: false);
    _inFlight.clear();
    for (final client in active) {
      client.close();
    }
  }

  Future<OperationalNoticeFeed> _readFeed(
    http.Client client,
    http.Request request,
  ) async {
    final response = await client.send(request);
    if (response.statusCode != 200 ||
        response.isRedirect ||
        (response.contentLength ?? 0) > _maxResponseBytes) {
      return const OperationalNoticeFeed.empty();
    }
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      if (_disposed) return const OperationalNoticeFeed.empty();
      if (chunk.length + bytes.length > _maxResponseBytes) {
        return const OperationalNoticeFeed.empty();
      }
      bytes.addAll(chunk);
    }
    return parseFeed(utf8.decode(bytes));
  }

  /// Parses and validates a raw JSON response body against the CT48 contract.
  @visibleForTesting
  static OperationalNoticeFeed parseFeed(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) {
        return const OperationalNoticeFeed.empty();
      }
      final serverTime = _parseIsoInstant(decoded['server_time']);
      final rawNotices = decoded['notices'];
      if (serverTime == null ||
          rawNotices is! List<dynamic> ||
          rawNotices.length > _maxNoticeCount) {
        return const OperationalNoticeFeed.empty();
      }
      final notices = <OperationalNotice>[];
      final seen = <String>{};
      for (final item in rawNotices) {
        final notice = _parseNotice(item, serverTime);
        if (notice == null || !seen.add(notice.dismissKey)) continue;
        notices.add(notice);
      }
      return OperationalNoticeFeed(
        serverTime: serverTime,
        notices: List.unmodifiable(notices),
      );
    } catch (_) {
      return const OperationalNoticeFeed.empty();
    }
  }

  static OperationalNotice? _parseNotice(Object? item, DateTime serverTime) {
    if (item is! Map<String, dynamic>) return null;
    if (item['informational'] != true) return null;
    if (item['channel'] != OperationalNotice.expectedChannel) return null;

    // Only Android-specific and global (`all`) notices are accepted.
    // `sync`, `web`, `gateway`, and `community` stay excluded unless scoped.
    final surface = item['surface'];
    if (surface is! String ||
        !OperationalNotice.allowedSurfaces.contains(surface)) {
      return null;
    }

    final revision = item['revision'];
    if (revision is! int || revision < 1 || revision > _maxSafeInt) {
      return null;
    }

    final kind = OperationalNoticeKind.tryParse(item['kind']);
    final phase = OperationalNoticePhase.tryParse(item['phase']);
    final severity = OperationalNoticeSeverity.tryParse(item['severity']);
    if (kind == null || phase == null || severity == null) return null;

    final title = _parseText(item['title'], OperationalNotice.maxTitleLength);
    final message =
        _parseText(item['message'], OperationalNotice.maxMessageLength);
    if (title == null || message == null) return null;

    final announceAt = _parseOptionalIsoInstant(item['announce_at']);
    final startsAt = _parseOptionalIsoInstant(item['starts_at']);
    final endsAt = _parseOptionalIsoInstant(item['ends_at']);
    if (!announceAt.$1 || !startsAt.$1 || !endsAt.$1) return null;

    final notice = OperationalNotice(
      surface: surface,
      revision: revision,
      kind: kind,
      phase: phase,
      severity: severity,
      title: title,
      message: message,
      announceAt: announceAt.$2,
      startsAt: startsAt.$2,
      endsAt: endsAt.$2,
      informational: true,
      channel: OperationalNotice.expectedChannel,
    );
    if (notice.isExpiredAt(serverTime)) return null;
    return notice;
  }

  static String? _parseText(Object? value, int maxLength) {
    if (value is! String) return null;
    final trimmed = value.trim();
    if (trimmed.isEmpty ||
        trimmed.length > maxLength ||
        trimmed.contains('\u0000')) {
      return null;
    }
    return trimmed;
  }

  static (bool, DateTime?) _parseOptionalIsoInstant(Object? value) {
    if (value == null) return (true, null);
    final parsed = _parseIsoInstant(value);
    return parsed == null ? (false, null) : (true, parsed);
  }

  static DateTime? _parseIsoInstant(Object? value) {
    if (value is! String) return null;
    final match = _isoInstant.firstMatch(value);
    if (match == null) return null;
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hour = int.parse(match.group(4)!);
    final minute = int.parse(match.group(5)!);
    final second = int.parse(match.group(6)!);
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    if (hour > 23 || minute > 59 || second > 59) return null;
    final offsetHour = match.group(9);
    final offsetMinute = match.group(10);
    if (offsetHour != null && int.parse(offsetHour) > 23) return null;
    if (offsetMinute != null && int.parse(offsetMinute) > 59) return null;
    final calendar = DateTime.utc(year, month, day);
    if (calendar.year != year ||
        calendar.month != month ||
        calendar.day != day) {
      return null;
    }
    return DateTime.tryParse(value)?.toUtc();
  }
}
