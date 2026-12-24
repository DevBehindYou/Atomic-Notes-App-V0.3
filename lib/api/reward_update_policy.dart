import 'dart:convert';
import 'dart:math';

import 'package:atomic_notes/authentication/auth_services/cred.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:http/http.dart' as http;

class RewardUpdateNotice {
  const RewardUpdateNotice._(this.isRequired, this.version, this.destination);

  final bool isRequired;
  final String version;
  final Uri destination;
}

/// Android Rewards admission uses a public request independent of the session
/// transport. The browser has its own companion.
class RewardUpdatePolicy {
  RewardUpdatePolicy._(
      String version, this._baseUrl, this._openClient, this._readBucket)
      : _version = version,
        _installed = _versionKey(version);

  static final android = RewardUpdatePolicy._(
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? const String.fromEnvironment('ATOMIC_RELEASE_VERSION')
        : '',
    CredService().API_BASE_URL,
    http.Client.new,
    _installBucket,
  );

  @visibleForTesting
  RewardUpdatePolicy.forTest({
    required String version,
    required String baseUrl,
    required http.Client Function() openClient,
    Future<int> Function()? readBucket,
  }) : this._(version, baseUrl, openClient, readBucket ?? _installBucket);

  static const _deadline = Duration(seconds: 3);
  static const _maxResponseBytes = 1024;
  static final _triplet = RegExp(r'[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}');
  static const _legacyTags = {'2.03.4', '2.03.5'};
  static Future<int>? _bucketRead;

  final String _version, _baseUrl;
  final String? _installed;
  final http.Client Function() _openClient;
  final Future<int> Function() _readBucket;

  bool get enabled => _installed != null;

  static String? _versionKey(Object? version) {
    if (version is! String ||
        _triplet.matchAsPrefix(version)?.end != version.length) {
      return null;
    }
    return version.split('.').map((part) => part.padLeft(5, '0')).join();
  }

  static Future<int> _installBucket() =>
      _bucketRead ??= _loadBucket().whenComplete(() => _bucketRead = null);

  static Future<int> _loadBucket() async {
    final preferences = await Hive.openBox<int>('reward_update_preferences');
    final saved = preferences.get('bucket');
    if (saved != null && saved >= 0 && saved <= 99) return saved;
    final bucket = Random().nextInt(100);
    await preferences.put('bucket', bucket);
    return bucket;
  }

  /// A current or unavailable policy has no notice and permits admission.
  Future<RewardUpdateNotice?> check() async {
    final installed = _installed;
    if (installed == null) return null;
    http.Client? client;
    try {
      final base = Uri.parse(_baseUrl);
      if (base.scheme != 'https' ||
          base.host.isEmpty ||
          base.userInfo.isNotEmpty ||
          base.hasFragment ||
          base.hasQuery) {
        return null;
      }
      final bucket = await _readBucket().timeout(_deadline);
      if (bucket < 0 || bucket > 99) return null;
      final request = http.Request(
        'GET',
        base.replace(path: '/api/public/update-policy', queryParameters: {
          'platform': 'android',
          'client_version': _version,
          'bucket': bucket.toString(),
        }),
      )
        ..followRedirects = false
        ..headers['Accept'] = 'application/json'
        ..headers['Cache-Control'] = 'no-cache, no-store';
      client = _openClient();
      return await _readNotice(client, request, installed).timeout(_deadline);
    } catch (_) {
      // A network, format, or preference failure cannot enforce an update.
      return null;
    } finally {
      client?.close();
    }
  }

  Future<RewardUpdateNotice?> _readNotice(
      http.Client client, http.Request request, String installed) async {
    final response = await client.send(request);
    if (response.statusCode != 200 ||
        response.isRedirect ||
        (response.contentLength ?? 0) > _maxResponseBytes) {
      return null;
    }
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      if (chunk.length + bytes.length > _maxResponseBytes) return null;
      bytes.addAll(chunk);
    }
    final body = jsonDecode(utf8.decode(bytes));
    if (body is! Map<String, dynamic> || body.length != 3) return null;
    final status = body['status'];
    if (status != 'required' && status != 'optional') return null;
    final version = body['release_version'];
    final release = _versionKey(version);
    final url = body['download_url'];
    if (version is! String ||
        release == null ||
        release.compareTo(installed) <= 0 ||
        url is! String ||
        !_approvedDestination(version, url)) {
      return null;
    }
    return RewardUpdateNotice._(status == 'required', version, Uri.parse(url));
  }

  static bool _approvedDestination(String version, String url) {
    const prefix = 'https://github.com/DevBehindYou/Atomic-Notes-App-V0.';
    return url == '${prefix}3/releases/tag/v$version' ||
        (_legacyTags.contains(version) &&
            url == '${prefix}2/releases/tag/v$version');
  }
}
