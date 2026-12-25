import 'dart:async';
import 'dart:convert';

import 'package:atomic_notes/api/operational_notices.dart';
import 'package:atomic_notes/page/home_page.dart';
import 'package:atomic_notes/state/notes/notes_bloc.dart';
import 'package:atomic_notes/theme/atomic_theme.dart';
import 'package:atomic_notes/ui/cards/note_card.dart';
import 'package:atomic_notes/utility/component/operational_notice_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fake_notes_source.dart';

const _base = 'https://fixture.invalid/api';
const _serverTime = '2026-12-25T10:00:00.000Z';

Map<String, Object?> _noticeJson({
  String surface = 'android',
  int revision = 1,
  String kind = 'incident',
  String phase = 'active',
  String severity = 'critical',
  String title = 'Sync delay',
  String message = 'Notes remain safe on your device while cloud sync retries.',
  String? announceAt,
  String? startsAt = '2026-12-25T09:00:00.000Z',
  String? endsAt = '2026-12-25T12:00:00.000Z',
  Object? informational = true,
  Object? channel = 'in_app_operational',
}) =>
    {
      'surface': surface,
      'revision': revision,
      'kind': kind,
      'phase': phase,
      'severity': severity,
      'title': title,
      'message': message,
      'announce_at': announceAt,
      'starts_at': startsAt,
      'ends_at': endsAt,
      'informational': informational,
      'channel': channel,
    };

http.Response _feedResponse(
  List<Object?> notices, {
  String serverTime = _serverTime,
  int status = 200,
}) =>
    http.Response(
      jsonEncode({'server_time': serverTime, 'notices': notices}),
      status,
    );

class _StreamingClient extends http.BaseClient {
  _StreamingClient(this.response);

  final Future<http.StreamedResponse> response;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => response;

  @override
  void close() => closed = true;
}

FakeNotesSource _notesSource() => FakeNotesSource(
      notes: [
        syncedNote(
          'n1',
          title: 'Groceries',
          body: 'Milk and eggs',
          createdAt: DateTime.utc(2026, 9, 3),
        ),
        syncedNote(
          'n2',
          title: 'Roadmap',
          body: 'Keep local saves instant',
          createdAt: DateTime.utc(2026, 9, 2),
        ),
      ],
    );

Future<NotesBloc> _mountHome(
  WidgetTester tester,
  OperationalNoticesClient client, {
  Size size = const Size(400, 860),
  double textScale = 1,
  ThemeData? theme,
  FakeNotesSource? source,
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final notes = source ?? _notesSource();
  final bloc = NotesBloc(
    source: notes,
    isSyncEnabled: () => true,
    isOnline: () async => true,
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    client.dispose();
    await bloc.close();
    notes.dispose();
  });

  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? AtomicTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: BlocProvider<NotesBloc>.value(
        value: bloc,
        child: HomePage(
          now: () => DateTime(2026, 12, 25, 10),
          operationalNoticesClient: client,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  await tester.pump();
  return bloc;
}

void main() {
  group('OperationalNoticesClient', () {
    test('sends anonymous GET without Authorization or Cookie headers',
        () async {
      http.BaseRequest? seen;
      final client = OperationalNoticesClient.forTest(
        baseUrl: _base,
        openClient: () => MockClient((request) async {
          seen = request;
          return _feedResponse([
            _noticeJson(surface: 'android', revision: 3),
          ]);
        }),
      );
      final notices = await client.fetch();
      expect(notices, hasLength(1));
      expect(seen, isNotNull);
      expect(seen!.method, 'GET');
      expect(
        seen!.url,
        Uri.parse(
          'https://fixture.invalid/api/public/operational-notices?surface=android',
        ),
      );
      expect(seen!.followRedirects, isFalse);
      final headerNames =
          seen!.headers.keys.map((k) => k.toLowerCase()).toSet();
      expect(headerNames.contains('authorization'), isFalse);
      expect(headerNames.contains('cookie'), isFalse);
      expect(headerNames, unorderedEquals(['accept', 'cache-control']));
      expect(seen!.headers['cache-control'], 'no-store');
    });

    test(
        'accepts valid active, scheduled, and resolved notices for android and all',
        () async {
      final client = OperationalNoticesClient.forTest(
        baseUrl: _base,
        openClient: () => MockClient(
          (_) async => _feedResponse([
            _noticeJson(
              surface: 'android',
              revision: 1,
              kind: 'incident',
              phase: 'active',
              severity: 'critical',
              title: 'Android outage',
              endsAt: null,
            ),
            _noticeJson(
              surface: 'all',
              revision: 2,
              kind: 'maintenance',
              phase: 'scheduled',
              severity: 'warning',
              title: 'Planned maintenance',
              announceAt: '2026-12-25T09:00:00.000Z',
              startsAt: '2026-12-25T11:00:00.000Z',
              endsAt: '2026-12-25T13:00:00.000Z',
            ),
            _noticeJson(
              surface: 'android',
              revision: 3,
              kind: 'resolved',
              phase: 'resolved',
              severity: 'info',
              title: 'Service restored',
              startsAt: '2026-12-25T09:00:00.000Z',
              endsAt: '2026-12-26T09:00:00.000Z',
            ),
          ]),
        ),
      );
      final notices = await client.fetch();
      expect(notices, hasLength(3));
      expect(notices[0].phase, OperationalNoticePhase.active);
      expect(notices[0].surface, 'android');
      expect(notices[1].phase, OperationalNoticePhase.scheduled);
      expect(notices[1].surface, 'all');
      expect(notices[2].phase, OperationalNoticePhase.resolved);
    });

    test(
        'rejects wrong surfaces, wrong channel, non-informational, expired, and malformed notices',
        () async {
      final client = OperationalNoticesClient.forTest(
        baseUrl: _base,
        openClient: () => MockClient(
          (_) async => _feedResponse([
            _noticeJson(surface: 'sync', revision: 1),
            _noticeJson(surface: 'web', revision: 2),
            _noticeJson(surface: 'gateway', revision: 3),
            _noticeJson(surface: 'community', revision: 4),
            _noticeJson(channel: 'inbox', revision: 5),
            _noticeJson(informational: false, revision: 6),
            _noticeJson(informational: 'true', revision: 7),
            _noticeJson(kind: 'promo', revision: 8),
            _noticeJson(phase: 'before_window', revision: 9),
            _noticeJson(severity: 'urgent', revision: 10),
            _noticeJson(title: '   ', revision: 11),
            _noticeJson(message: '', revision: 12),
            _noticeJson(title: 'a' * 101, revision: 13),
            _noticeJson(message: 'b' * 1001, revision: 14),
            _noticeJson(title: 'bad\u0000title', revision: 15),
            _noticeJson(revision: 0),
            _noticeJson(startsAt: '2026-02-31T00:00:00.000Z', revision: 16),
            // Exactly at expiry boundary: serverNow >= ends_at must drop.
            _noticeJson(endsAt: _serverTime, revision: 17),
            // Already expired before server_time.
            _noticeJson(endsAt: '2026-12-25T09:59:59.000Z', revision: 18),
            'not-a-map',
          ]),
        ),
      );
      expect(await client.fetch(), isEmpty);
    });

    test(
        'fails open silently on invalid base URL, HTTP errors, redirects, malformed JSON, oversized body, and timeout',
        () async {
      for (final badBase in [
        'http://insecure.invalid/api',
        'https://user:pass@fixture.invalid/api',
        'https://fixture.invalid/api?x=1',
        'https://fixture.invalid/api#frag',
        'not a url',
      ]) {
        final client = OperationalNoticesClient.forTest(
          baseUrl: badBase,
          openClient: () => throw StateError('must not open client'),
        );
        expect(await client.fetch(), isEmpty);
      }

      for (final response in [
        http.Response('', 500),
        http.Response('', 404),
        http.Response(
          jsonEncode({'server_time': _serverTime, 'notices': []}),
          302,
          headers: {'location': 'https://elsewhere.invalid'},
        ),
        http.Response('{', 200),
        http.Response(jsonEncode({'server_time': 'bad', 'notices': []}), 200),
        http.Response(
            jsonEncode({'server_time': _serverTime, 'notices': {}}), 200),
        http.Response.bytes([255], 200),
      ]) {
        final client = OperationalNoticesClient.forTest(
          baseUrl: _base,
          openClient: () => MockClient((_) async => response),
        );
        expect(await client.fetch(), isEmpty);
      }

      final stall = StreamController<List<int>>();
      addTearDown(stall.close);
      for (final stream in [
        Stream<List<int>>.fromIterable([
          List.filled(9000, 32),
          List.filled(9000, 32),
        ]),
        stall.stream,
      ]) {
        final streaming = _StreamingClient(
          Future.value(http.StreamedResponse(stream, 200)),
        );
        final client = OperationalNoticesClient.forTest(
          baseUrl: _base,
          timeout: const Duration(milliseconds: 50),
          openClient: () => streaming,
        );
        expect(await client.fetch(), isEmpty);
        expect(streaming.closed, isTrue);
      }
    });

    test('returns empty list without calling network when disabled', () async {
      var opened = false;
      final client = OperationalNoticesClient.forTest(
        baseUrl: _base,
        enabled: false,
        openClient: () {
          opened = true;
          return MockClient((_) async => _feedResponse([_noticeJson()]));
        },
      );
      expect(await client.fetch(), isEmpty);
      expect(opened, isFalse);
    });

    test(
        'rejects more than 20 notices, deduplicates keys, and closes in-flight client on dispose',
        () async {
      final tooMany = List.generate(
        21,
        (i) => _noticeJson(surface: 'android', revision: i + 1),
      );
      expect(
        OperationalNoticesClient.parseFeed(
          jsonEncode({'server_time': _serverTime, 'notices': tooMany}),
        ).notices,
        isEmpty,
      );

      final duplicated = [
        _noticeJson(surface: 'android', revision: 5, title: 'First'),
        _noticeJson(surface: 'android', revision: 5, title: 'Duplicate'),
      ];
      final parsed = OperationalNoticesClient.parseFeed(
        jsonEncode({'server_time': _serverTime, 'notices': duplicated}),
      );
      expect(parsed.notices, hasLength(1));
      expect(parsed.notices.single.title, 'First');
      expect(
        parsed.notices.single
            .isExpiredAt(DateTime.utc(2026, 12, 25, 11, 59, 59, 999)),
        isFalse,
      );
      expect(
        parsed.notices.single.isExpiredAt(DateTime.utc(2026, 12, 25, 12)),
        isTrue,
      );

      final started = Completer<void>();
      final never = Completer<http.StreamedResponse>();
      final inFlight = _StreamingClient(never.future);
      final client = OperationalNoticesClient.forTest(
        baseUrl: _base,
        timeout: const Duration(seconds: 10),
        openClient: () {
          if (!started.isCompleted) started.complete();
          return inFlight;
        },
      );
      final future = client.fetch();
      await started.future;
      client.dispose();
      never.completeError(http.ClientException('closed'));
      expect(await future, isEmpty);
      expect(inFlight.closed, isTrue);
    });
  });

  group('OperationalNoticeBanner and Home integration', () {
    testWidgets(
        'renders dark and light modes at 320 dp and 2.0x text scale without overflow',
        (tester) async {
      for (final theme in [AtomicTheme.light, AtomicTheme.dark]) {
        final client = OperationalNoticesClient.forTest(
          baseUrl: _base,
          openClient: () => MockClient(
            (_) async => _feedResponse([
              _noticeJson(
                surface: 'android',
                revision: 4,
                kind: 'incident',
                phase: 'active',
                severity: 'critical',
                title: 'Cloud sync temporarily delayed',
                message:
                    'Local note editing and saves continue normally while cloud sync recovers.',
              ),
              _noticeJson(
                surface: 'all',
                revision: 2,
                kind: 'maintenance',
                phase: 'scheduled',
                severity: 'warning',
                title: 'Scheduled maintenance tonight',
                message: 'Brief read-only pause expected during upgrade.',
                startsAt: '2026-12-25T23:00:00.000Z',
                endsAt: '2026-12-26T01:00:00.000Z',
              ),
            ]),
          ),
        );
        await _mountHome(
          tester,
          client,
          size: const Size(320, 740),
          textScale: 2.0,
          theme: theme,
        );

        expect(find.byKey(const ValueKey('home-operational-notices')),
            findsOneWidget);
        expect(find.text('Active incident · Critical'), findsOneWidget);
        expect(find.text('Cloud sync temporarily delayed'), findsOneWidget);
        expect(find.text('Scheduled maintenance · Warning'), findsOneWidget);
        expect(
          find.text('Window: 2026-12-25 09:00–12:00 UTC'),
          findsOneWidget,
        );
        expect(
          find.text('Window: 2026-12-25 23:00 – 2026-12-26 01:00 UTC'),
          findsOneWidget,
        );
        // Existing Home controls remain present and usable even with two
        // notices stacked at 320 dp and 2.0x text scale.
        expect(find.byTooltip('Search notes').hitTestable(), findsOneWidget);
        expect(find.byTooltip('New note').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        for (var i = 0;
            i < 5 && find.text('Groceries').hitTestable().evaluate().isEmpty;
            i++) {
          await tester.drag(
              find.byType(NestedScrollView), const Offset(0, -500));
          await tester.pumpAndSettle();
        }
        expect(find.text('Groceries').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        client.dispose();
      }
    });

    testWidgets(
        'supports screen-reader semantics, dismiss-in-session, and shows new revision',
        (tester) async {
      final handle = tester.ensureSemantics();

      var revision = 1;
      final client = OperationalNoticesClient.forTest(
        baseUrl: _base,
        openClient: () => MockClient(
          (_) async => _feedResponse([
            _noticeJson(
              surface: 'android',
              revision: revision,
              kind: 'resolved',
              phase: 'resolved',
              severity: 'info',
              title: revision == 1 ? 'Sync restored' : 'Sync restored update',
              message: 'All services are operating normally.',
            ),
          ]),
        ),
      );

      await _mountHome(tester, client);
      expect(find.text('Resolved · Info'), findsOneWidget);
      final dismissButton = find.byTooltip('Dismiss notice');
      final dismissSemantics = find.bySemanticsLabel(
        'Dismiss notice: Sync restored',
      );
      expect(dismissButton, findsOneWidget);
      expect(dismissSemantics, findsOneWidget);
      final node = tester.getSemantics(dismissSemantics);
      expect(node.label, 'Dismiss notice: Sync restored');
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      expect(node.rect.width, greaterThanOrEqualTo(48));
      expect(node.rect.height, greaterThanOrEqualTo(48));

      await tester.tap(dismissButton);
      await tester.pump();
      expect(find.text('Sync restored'), findsNothing);
      expect(
          find.byKey(const ValueKey('home-operational-notices')), findsNothing);

      // Resume with the same revision stays dismissed for this session.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(find.text('Sync restored'), findsNothing);

      // Resume with a newer revision displays the updated notice.
      revision = 2;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(find.text('Sync restored update'), findsOneWidget);
      handle.dispose();
    });

    testWidgets(
        'clears stale and expired notices on resume and outage while search and notes stay usable',
        (tester) async {
      var mode = 'active';
      var localUtc = DateTime.utc(2026, 12, 25, 10);
      final client = OperationalNoticesClient.forTest(
        baseUrl: _base,
        clock: () => localUtc,
        openClient: () => MockClient((_) async {
          switch (mode) {
            case 'active':
              return _feedResponse([
                _noticeJson(
                  surface: 'android',
                  revision: 1,
                  title: 'Temporary notice',
                  endsAt: '2026-12-25T10:30:00.000Z',
                ),
              ]);
            case 'outage':
              return http.Response('unavailable', 503);
            case 'expired':
              return _feedResponse(
                [
                  _noticeJson(
                    surface: 'android',
                    revision: 1,
                    title: 'Temporary notice',
                    endsAt: '2026-12-25T10:30:00.000Z',
                  ),
                ],
                serverTime: '2026-12-25T10:31:00.000Z',
              );
            default:
              return _feedResponse(const []);
          }
        }),
      );

      await _mountHome(tester, client);
      expect(find.text('Temporary notice'), findsOneWidget);

      // Outage on resume clears stale banner and never blocks search or notes.
      mode = 'outage';
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(find.text('Temporary notice'), findsNothing);
      expect(
          find.byKey(const ValueKey('home-operational-notices')), findsNothing);

      // Re-open active notice, then advance clock past expiry and resume.
      mode = 'active';
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(find.text('Temporary notice'), findsOneWidget);

      localUtc = DateTime.utc(2026, 12, 25, 10, 31);
      mode = 'expired';
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(find.text('Temporary notice'), findsNothing);

      // Search and FAB remain completely functional.
      await tester.tap(find.byTooltip('Search notes'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Roadmap');
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(NoteCard),
          matching: find.text('Roadmap'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(NoteCard),
          matching: find.text('Groceries'),
        ),
        findsNothing,
      );
      expect(find.byTooltip('New note'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('empty outage feed renders nothing and leaves Home unchanged',
        (tester) async {
      final client = OperationalNoticesClient.forTest(
        baseUrl: _base,
        openClient: () => MockClient((_) async => http.Response('', 500)),
      );
      await _mountHome(tester, client);
      expect(find.byType(OperationalNoticeBanner), findsNothing);
      expect(
          find.byKey(const ValueKey('home-operational-notices')), findsNothing);
      expect(find.text('Groceries'), findsOneWidget);
      expect(find.byTooltip('Search notes'), findsOneWidget);
      expect(find.byTooltip('New note'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('operational notice expires while Home stays foreground',
        (tester) async {
      var now = DateTime.utc(2026, 12, 25, 10);
      final client = OperationalNoticesClient.forTest(
        baseUrl: _base,
        clock: () => now,
        openClient: () => MockClient((_) async => _feedResponse([
              _noticeJson(
                title: 'Expiring incident',
                endsAt: '2026-12-25T10:00:03.000Z',
              ),
            ])),
      );
      await _mountHome(tester, client);
      expect(find.text('Expiring incident'), findsOneWidget);
      now = now.add(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('Expiring incident'), findsNothing);
    });

    testWidgets(
        'two notices expire sequentially against server-relative time without polling',
        (tester) async {
      var requests = 0;
      // Local clock lags server_time by 2 hours; expiry must track server time.
      var deviceClock = DateTime.utc(2026, 12, 25, 8);
      final client = OperationalNoticesClient.forTest(
        baseUrl: _base,
        clock: () => deviceClock,
        openClient: () => MockClient((_) async {
          requests++;
          return _feedResponse([
            _noticeJson(
              surface: 'android',
              revision: 1,
              title: 'Later notice',
              endsAt: '2026-12-25T10:00:08.000Z',
            ),
            _noticeJson(
              surface: 'all',
              revision: 2,
              title: 'Earlier notice',
              endsAt: '2026-12-25T10:00:03.000Z',
            ),
          ]);
        }),
      );
      await _mountHome(tester, client);
      expect(requests, 1);
      expect(find.text('Earlier notice'), findsOneWidget);
      expect(find.text('Later notice'), findsOneWidget);

      deviceClock = deviceClock.add(const Duration(milliseconds: 2999));
      await tester.pump(const Duration(milliseconds: 2999));
      expect(find.text('Earlier notice'), findsOneWidget);
      expect(find.text('Later notice'), findsOneWidget);

      deviceClock = deviceClock.add(const Duration(milliseconds: 1));
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Earlier notice'), findsNothing);
      expect(find.text('Later notice'), findsOneWidget);
      expect(requests, 1);

      deviceClock = deviceClock.add(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('Later notice'), findsNothing);
      expect(
        find.byKey(const ValueKey('home-operational-notices')),
        findsNothing,
      );
      expect(requests, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'dismissal, feed replacement, pause/resume, and disposal manage the single expiry timer cleanly',
        (tester) async {
      var requests = 0;
      var now = DateTime.utc(2026, 12, 25, 10);
      var responseFactory = () => Future<http.Response>.value(
            _feedResponse([
              _noticeJson(
                surface: 'android',
                revision: 1,
                title: 'Dismiss first',
                endsAt: '2026-12-25T10:00:03.000Z',
              ),
              _noticeJson(
                surface: 'all',
                revision: 2,
                title: 'Keep second',
                endsAt: '2026-12-25T10:00:08.000Z',
              ),
            ]),
          );
      final client = OperationalNoticesClient.forTest(
        baseUrl: _base,
        clock: () => now,
        openClient: () => MockClient((_) {
          requests++;
          return responseFactory();
        }),
      );
      await _mountHome(tester, client);
      expect(requests, 1);
      expect(find.text('Dismiss first'), findsOneWidget);
      expect(find.text('Keep second'), findsOneWidget);

      // Dismiss the earlier notice; later notice remains until its deadline.
      await tester.tap(
        find.bySemanticsLabel('Dismiss notice: Dismiss first'),
      );
      await tester.pump();
      expect(find.text('Dismiss first'), findsNothing);
      expect(find.text('Keep second'), findsOneWidget);

      now = now.add(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('Keep second'), findsOneWidget);
      expect(requests, 1);

      // Replace the feed with an earlier notice; old timer is cancelled and
      // rescheduled to the new earliest expiry.
      const replacementServerTime = '2026-12-25T10:00:04.000Z';
      responseFactory = () => Future<http.Response>.value(
            _feedResponse(
              [
                _noticeJson(
                  surface: 'android',
                  revision: 3,
                  title: 'Replaced sooner',
                  endsAt: '2026-12-25T10:00:06.000Z',
                ),
                _noticeJson(
                  surface: 'all',
                  revision: 4,
                  title: 'Replaced later',
                  endsAt: '2026-12-25T10:00:20.000Z',
                ),
              ],
              serverTime: replacementServerTime,
            ),
          );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(requests, 2);
      expect(find.text('Replaced sooner'), findsOneWidget);
      expect(find.text('Replaced later'), findsOneWidget);

      // Pause cancels the foreground timer; advancing while paused does not
      // trigger background expiry work, and resume prunes immediately even
      // before the refresh completes.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final pendingResume = Completer<http.Response>();
      responseFactory = () => pendingResume.future;
      now = now.add(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Replaced sooner'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(requests, 3);
      expect(find.text('Replaced sooner'), findsNothing);
      expect(find.text('Replaced later'), findsOneWidget);

      // Complete resume refresh with another active notice, then dispose while
      // its expiry timer is still pending (test framework fails on leaked timers).
      pendingResume.complete(
        _feedResponse(
          [
            _noticeJson(
              surface: 'android',
              revision: 5,
              title: 'Pending on dispose',
              endsAt: '2026-12-25T10:00:30.000Z',
            ),
          ],
          serverTime: '2026-12-25T10:00:07.000Z',
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Pending on dispose'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  });
}
