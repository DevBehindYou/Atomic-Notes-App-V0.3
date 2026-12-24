import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:atomic_notes/api/reward_update_policy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _base = 'https://fixture.invalid/api';
const _destination =
    'https://github.com/DevBehindYou/Atomic-Notes-App-V0.3/releases/tag/v3.10.0';
const _required = {
  'status': 'required',
  'release_version': '3.10.0',
  'download_url': _destination,
};

http.Response _reply(Object body) => http.Response(jsonEncode(body), 200);

class _StreamingClient extends http.BaseClient {
  _StreamingClient(this.response);

  final Future<http.StreamedResponse> response;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => response;

  @override
  void close() => closed = true;
}

void main() {
  test('requires an explicit compatible numeric triplet before lookup',
      () async {
    var preferenceReads = 0, clients = 0;
    for (final version in [
      '',
      '3.9',
      'v3.9.0',
      '3.9.0+20',
      '3.9.0-beta',
      '3.9.0\n',
      '123456.0.0',
      '3.９.0',
    ]) {
      final policy = RewardUpdatePolicy.forTest(
        version: version,
        baseUrl: _base,
        readBucket: () async => ++preferenceReads,
        openClient: () {
          clients++;
          return MockClient((_) async => _reply(_required));
        },
      );
      expect(policy.enabled, isFalse);
      expect(await policy.check(), isNull);
    }
    expect(preferenceReads, 0);
    expect(clients, 0);
  });

  test('fresh anonymous GET sends only the compatibility query', () async {
    var calls = 0;
    final policy = RewardUpdatePolicy.forTest(
      version: '3.9.0',
      baseUrl: _base,
      readBucket: () async => 99,
      openClient: () => MockClient((request) async {
        expect(request.method, 'GET');
        expect(
            request.url,
            Uri.parse(
                '$_base/public/update-policy?platform=android&client_version=3.9.0&bucket=99'));
        expect(request.body, isEmpty);
        expect(request.headers.keys.map((name) => name.toLowerCase()),
            unorderedEquals(['accept', 'cache-control']));
        expect(request.headers['cache-control'], contains('no-cache'));
        expect(request.followRedirects, isFalse);
        return _reply(++calls == 1 ? _required : {'status': 'current'});
      }),
    );
    final notice = (await policy.check())!;
    expect(notice.isRequired, isTrue);
    expect(notice.version, '3.10.0');
    expect(notice.destination, Uri.parse(_destination));
    expect(await policy.check(), isNull);
    expect(calls, 2);
  });

  test(
      'rejects malformed decisions and anything outside the CT46 tag allowlist',
      () async {
    final responses = [
      _reply({'status': 'required'}),
      _reply({..._required, 'extra': true}),
      _reply({..._required, 'status': 'current'}),
      _reply({..._required, 'status': 'mandatory'}),
      _reply({..._required, 'release_version': 3}),
      _reply({..._required, 'release_version': '3.10.0+1'}),
      _reply({
        ..._required,
        'release_version': '03.09.0',
        'download_url': _destination.replaceFirst('3.10.0', '03.09.0'),
      }),
      for (final url in [
        '$_destination?download=1',
        '$_destination#asset',
        '$_destination/',
        '$_destination%20',
        _destination.replaceFirst('https:', 'http:'),
        _destination.replaceFirst('github.com', 'github.com@elsewhere.invalid'),
        _destination.replaceFirst('github.com', 'github.com:443'),
        _destination.replaceFirst('github.com', 'GitHub.com'),
        _destination.replaceFirst('v3.10.0', 'v3.11.0'),
        _destination.replaceFirst('App-V0.3', 'App-V0.2'),
      ])
        _reply({..._required, 'download_url': url}),
      http.Response(jsonEncode(_required), 302,
          headers: {'location': 'https://elsewhere.invalid'}),
      http.Response.bytes([255], 200),
      http.Response('{', 200),
    ];
    for (final response in responses) {
      final policy = RewardUpdatePolicy.forTest(
        version: '3.9.0',
        baseUrl: _base,
        readBucket: () async => 0,
        openClient: () => MockClient((_) async => response),
      );
      expect(await policy.check(), isNull, reason: response.body);
    }
  });

  test('CT46 legacy links are accepted only for the approved matching tags',
      () async {
    for (final version in ['2.03.4', '2.03.5', '2.03.6']) {
      final url =
          'https://github.com/DevBehindYou/Atomic-Notes-App-V0.2/releases/tag/v$version';
      final policy = RewardUpdatePolicy.forTest(
        version: '2.03.3',
        baseUrl: _base,
        readBucket: () async => 0,
        openClient: () => MockClient((_) async => _reply({
              'status': 'optional',
              'release_version': version,
              'download_url': url,
            })),
      );
      final notice = await policy.check();
      if (version == '2.03.6') {
        expect(notice, isNull);
      } else {
        expect(notice?.isRequired, isFalse);
        expect(notice?.destination, Uri.parse(url));
      }
    }
  });

  test('persists only a valid install bucket and reuses it after reopen',
      () async {
    final directory = await Directory.systemTemp.createTemp('reward-bucket-');
    Hive.init(directory.path);
    addTearDown(() async {
      await Hive.close();
      await directory.delete(recursive: true);
    });
    final preferences = await Hive.openBox<int>('reward_update_preferences');
    await preferences.put('bucket', 100);
    final seen = <int>[];
    RewardUpdatePolicy policy() => RewardUpdatePolicy.forTest(
          version: '3.9.0',
          baseUrl: _base,
          openClient: () => MockClient((request) async {
            seen.add(int.parse(request.url.queryParameters['bucket']!));
            return _reply(_required);
          }),
        );
    await Future.wait([policy().check(), policy().check()]);
    expect(seen, hasLength(2));
    expect(seen.first, inInclusiveRange(0, 99));
    expect(preferences.keys, ['bucket']);
    expect(preferences.get('bucket'), seen.first);
    await Hive.close();
    await policy().check();
    expect(seen, List.filled(3, seen.first));
  });

  test('closes its client on oversized and stalled response bodies', () async {
    final stall = StreamController<List<int>>();
    for (final stream in [
      Stream<List<int>>.fromIterable(
          [List.filled(800, 32), List.filled(300, 32)]),
      stall.stream,
    ]) {
      final client =
          _StreamingClient(Future.value(http.StreamedResponse(stream, 200)));
      final policy = RewardUpdatePolicy.forTest(
        version: '3.9.0',
        baseUrl: _base,
        readBucket: () async => 0,
        openClient: () => client,
      );
      expect(await policy.check().timeout(const Duration(seconds: 6)), isNull);
      expect(client.closed, isTrue);
    }
    await stall.close();
  });
}
