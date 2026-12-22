// The notification feed against a fake Server: what it loads, what a tap on read or dismiss
// shows at once, and what happens when the Server does not take a change.

import 'dart:async';

import 'package:atomic_notes/database/notification_models.dart';
import 'package:atomic_notes/database/notification_service.dart';
import 'package:atomic_notes/state/notifications/notifications_cubit.dart';
import 'package:atomic_notes/utility/app_info.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _row(String id, {bool read = false, bool dismissible = true, String created = '2026-09-27T10:00:00.000Z'}) => {
      'id': id,
      'type': 'general',
      'subject': 'Subject $id',
      'description': 'Body $id',
      'priority': 'normal',
      'status': 'active',
      'action': null,
      'action_url': null,
      'icon': null,
      'dismissible': dismissible,
      'created_at': created,
      'expires_at': null,
      'is_read': read,
      'dismissed_at': null,
    };

class _FakeApi implements NotificationsApi {
  List<Map<String, dynamic>> rows = [];
  Future<List<Map<String, dynamic>>>? nextFeed;
  String? askedVersion;
  String? acknowledgeVersion;
  String? openedVersion;
  Future<DateTime>? acknowledgment;
  bool fail = false;
  final List<String> calls = [];

  @override
  Future<List<Map<String, dynamic>>> feed({String? appVersion}) async {
    askedVersion = appVersion;
    calls.add('feed');
    if (fail) throw Exception('offline');
    final pending = nextFeed;
    nextFeed = null;
    return pending == null ? rows : await pending;
  }

  @override
  Future<void> markRead(String id) async {
    calls.add('read $id');
    if (fail) throw Exception('offline');
  }

  @override
  Future<void> markOpened(String id, {required String appVersion}) async {
    calls.add('open $id');
    openedVersion = appVersion;
    if (fail) throw Exception('offline');
  }

  @override
  Future<void> markAllRead() async {
    calls.add('read-all');
    if (fail) throw Exception('offline');
  }

  @override
  Future<void> dismiss(String id) async {
    calls.add('dismiss $id');
    if (fail) throw Exception('offline');
  }

  @override
  Future<DateTime> acknowledge(String id, {String? appVersion}) async {
    calls.add('acknowledge $id');
    acknowledgeVersion = appVersion;
    return await acknowledgment!;
  }
}

Map<String, dynamic> _requiredNotice({bool dismissible = false}) => {
      ..._row('required', dismissible: dismissible),
      'requires_acknowledgment': true,
      'acknowledged_at': null,
    };

void main() {
  late _FakeApi api;
  String? user;
  late NotificationService service;

  setUp(() {
    api = _FakeApi()..rows = [_row('a'), _row('b', read: true), _row('p', dismissible: false)];
    user = 'user-1';
    service = NotificationService.forTest(api, () => user);
  });

  test('loads the feed for this App version and counts what is unread', () async {
    await service.refresh();
    expect(api.askedVersion, AppInfoText.version);
    expect(service.items.map((n) => n.id), ['a', 'b', 'p']);
    expect(service.unreadCount, 2);
    expect(service.error, isNull);
    expect(service.loading, isFalse);
  });

  test('marking read shows at once and is sent once', () async {
    await service.refresh();
    await service.markRead('a');
    expect(service.items.firstWhere((n) => n.id == 'a').isRead, isTrue);
    await service.markRead('a');
    expect(api.calls.where((c) => c == 'read a'), hasLength(1));
  });

  test('an open marks an unread item read and sends only the open request',
      () async {
    await service.refresh();
    final request = service.markOpened('a');
    expect(service.items.first.isRead, isTrue);
    await request;
    expect(api.calls, ['feed', 'open a']);
    expect(api.openedVersion, AppInfoText.version);
  });

  test('already-read opens still send without changing the feed', () async {
    await service.refresh();
    await service.markAllRead();
    var changes = 0;
    service.addListener(() => changes++);

    await service.markOpened('a');
    api.fail = true;
    await service.markOpened('b');

    expect(api.calls, ['feed', 'read-all', 'open a', 'open b']);
    expect(changes, 0);
    expect(service.unreadCount, 0);
    expect(service.error, isNull);
  });

  test('opens require the current owner and a notice from their feed', () async {
    await service.refresh();
    await service.markOpened('missing');
    user = 'someone-else';
    await service.markOpened('a');

    expect(api.calls, ['feed']);
  });

  test('mark all read clears the badge', () async {
    await service.refresh();
    await service.markAllRead();
    expect(service.unreadCount, 0);
    expect(api.calls, ['feed', 'read-all']);
  });

  test('dismiss removes a message, but never a pinned one', () async {
    await service.refresh();
    await service.dismiss('a');
    expect(service.items.map((n) => n.id), ['b', 'p']);
    await service.dismiss('p');
    expect(service.items.map((n) => n.id), ['b', 'p']);
    expect(api.calls, ['feed', 'dismiss a']);
  });

  test('required notices unlock only on a receipt and ignore duplicate taps',
      () async {
    api.rows = [_requiredNotice(dismissible: true)];
    await service.refresh();
    await service.markRead('required');
    await service.dismiss('required');
    expect(service.items.single.needsAcknowledgment, isTrue);
    expect(api.calls, ['feed', 'read required']);

    final receipt = Completer<DateTime>();
    api.acknowledgment = receipt.future;
    final request = service.acknowledge('required');
    expect(service.acknowledging, {'required'});
    await service.acknowledge('required');
    expect(api.calls.where((c) => c == 'acknowledge required'), hasLength(1));
    expect(api.acknowledgeVersion, AppInfoText.version);
    expect(service.items.single.dismissible, isFalse);

    final oldFeed = Completer<List<Map<String, dynamic>>>();
    api.nextFeed = oldFeed.future;
    final refresh = service.refresh();
    final time = DateTime.utc(2026, 12, 22);
    receipt.complete(time);
    await request;
    expect(service.acknowledging, isEmpty);
    expect(service.items.single.acknowledgedAt, time);
    expect(service.items.single.dismissible, isTrue);
    oldFeed.complete([_requiredNotice()]);
    await refresh;
    expect(service.items.single.acknowledgedAt, time);
    expect(service.items.single.isRead, isTrue);
    await service.dismiss('required');
    expect(service.items, isEmpty);
    expect(api.calls, [
      'feed',
      'read required',
      'acknowledge required',
      'feed',
      'dismiss required',
    ]);
  });

  test('a failed acknowledgement keeps the notice actionable and unread',
      () async {
    api.rows = [_requiredNotice()];
    await service.refresh();
    api.acknowledgment = Future.error(Exception('offline'));
    await expectLater(service.acknowledge('required'), throwsException);
    expect(service.acknowledging, isEmpty);
    expect(service.items.single.needsAcknowledgment, isTrue);
    expect(service.items.single.dismissible, isFalse);
    expect(service.items.single.isRead, isFalse);

    api.acknowledgment = Future.value(DateTime.utc(2026, 12, 22));
    await service.acknowledge('required');
    expect(service.items.single.dismissible, isTrue);
    expect(service.items.single.isRead, isTrue);
  });

  test('same-account login drops stale load errors and acknowledgement receipts',
      () async {
    final sessions = ValueNotifier(0);
    final feed = NotificationService.forTest(
      api,
      () => user,
      sessionChanges: sessions,
    );
    addTearDown(sessions.dispose);
    addTearDown(feed.dispose);
    api.rows = [_requiredNotice()];
    await feed.refresh();

    final oldReceipt = Completer<DateTime>();
    api.acknowledgment = oldReceipt.future;
    final oldAcknowledgment = feed.acknowledge('required');
    final oldFeed = Completer<List<Map<String, dynamic>>>();
    api.nextFeed = oldFeed.future;
    final oldRefresh = feed.refresh();

    sessions.value++;
    expect(feed.items, isEmpty);
    expect(feed.loading, isFalse);
    expect(feed.acknowledging, isEmpty);
    await feed.refresh();
    final newReceipt = Completer<DateTime>();
    api.acknowledgment = newReceipt.future;
    final newAcknowledgment = feed.acknowledge('required');
    final newFeed = Completer<List<Map<String, dynamic>>>();
    api.nextFeed = newFeed.future;
    final newRefresh = feed.refresh();

    oldReceipt.complete(DateTime.utc(2026, 12, 21));
    oldFeed.completeError(Exception('old request failed'));
    await oldAcknowledgment;
    await oldRefresh;
    expect(feed.error, isNull);
    expect(feed.loading, isTrue);
    expect(feed.acknowledging, {'required'});
    expect(feed.items.single.needsAcknowledgment, isTrue);

    newFeed.complete([_requiredNotice()]);
    newReceipt.complete(DateTime.utc(2026, 12, 22));
    await newRefresh;
    await newAcknowledgment;
    expect(feed.items.single.acknowledgedAt, DateTime.utc(2026, 12, 22));
  });

  test('an older refresh cannot replace a newer feed in the same session',
      () async {
    final older = Completer<List<Map<String, dynamic>>>();
    api.nextFeed = older.future;
    final oldRefresh = service.refresh();
    api.rows = [_row('new')];
    await service.refresh();
    older.complete([_row('old')]);
    await oldRefresh;
    expect(service.items.single.id, 'new');
    expect(service.loading, isFalse);
  });

  test('a change the Server does not take is undone by fetching the feed again', () async {
    await service.refresh();
    api.fail = true;
    await service.dismiss('a');
    await pumpEventQueue();
    // The fetch also failed: the error shows and the last good list stays.
    expect(service.error, isNotNull);
    api.fail = false;
    await service.refresh();
    expect(service.items.map((n) => n.id), contains('a'));
    expect(service.error, isNull);
  });

  test('switching accounts drops cached notices and a late private feed',
      () async {
    api.rows = [_row('first-account-private')];
    final cubit = NotificationsCubit(source: service);
    addTearDown(() async {
      await cubit.close();
      service.dispose();
    });
    await cubit.refresh();
    expect(cubit.state.items.single.id, 'first-account-private');
    expect(cubit.state.unreadCount, 1);

    final oldFeed = Completer<List<Map<String, dynamic>>>();
    api.nextFeed = oldFeed.future;
    final oldRefresh = cubit.refresh();

    user = null;
    service.clear();
    expect(cubit.state.items, isEmpty);
    expect(cubit.state.unreadCount, 0);

    user = 'someone-else';
    api.rows = [_row('second-account-read', read: true)];
    await cubit.refresh();
    expect(cubit.state.items.single.id, 'second-account-read');
    expect(cubit.state.unreadCount, 0);

    oldFeed.complete([_row('first-account-late')]);
    await oldRefresh;
    expect(cubit.state.items.single.id, 'second-account-read');
    expect(cubit.state.unreadCount, 0);
  });

  test('signed out: nothing is fetched', () async {
    user = null;
    await service.refresh();
    expect(api.calls, isEmpty);
  });

  test('the Server feed row parses, including read state and pinning', () {
    final n = AppNotification.fromMap(_row('x', read: true, dismissible: false));
    expect(n.isRead, isTrue);
    expect(n.dismissible, isFalse);
    expect(n.copyWith(isRead: false).isRead, isFalse);
    expect(n.copyWith(isRead: false).subject, 'Subject x');
  });

  test('legacy, malformed and acknowledged notice states parse safely', () {
    final legacy = AppNotification.fromMap(_row('legacy'));
    expect(legacy.requiresAcknowledgment, isFalse);
    expect(legacy.acknowledgedAt, isNull);
    expect(legacy.dismissible, isTrue);
    final pending = AppNotification.fromMap({
      ..._requiredNotice(dismissible: true),
      'acknowledged_at': 'not a timestamp',
    });
    final confirmed = AppNotification.fromMap({
      ..._requiredNotice(),
      'acknowledged_at': '2026-12-22T00:00:00.000Z',
    });
    expect(pending.needsAcknowledgment, isTrue);
    expect(pending.dismissible, isFalse);
    expect(confirmed.acknowledgedAt, DateTime.utc(2026, 12, 22));
    expect(confirmed.dismissible, isTrue);
    expect(confirmed.copyWith(isRead: true).acknowledgedAt,
        confirmed.acknowledgedAt);
    expect(pending.copyWith(acknowledgedAt: confirmed.acknowledgedAt),
        isNot(pending));
  });

  test('presentation fields are optional in older or malformed feed rows', () {
    final legacy = _row('legacy')..remove('icon');
    final malformed = {
      ...legacy,
      'icon': 42,
      'language': false,
      'action_style': <String>[],
    };
    for (final row in [legacy, malformed]) {
      final notice = AppNotification.fromMap(row);
      expect(notice.icon, isNull);
      expect(notice.language, isNull);
      expect(notice.actionStyle, isNull);
    }
  });

  test('copying read and dismiss state preserves presentation fields', () {
    final row = {
      ..._row('notice'),
      'icon': 'security',
      'language': 'ar',
      'action_style': 'link',
    };
    final notice = AppNotification.fromMap(row);
    final copy = notice.copyWith(isRead: true, dismissedAt: DateTime.utc(2026));
    expect(
      (copy.icon, copy.language, copy.actionStyle),
      ('security', 'ar', 'link'),
    );
    expect(copy.isRead, isTrue);
    expect(copy.dismissedAt, DateTime.utc(2026));
    expect(AppNotification.fromMap({...row, 'language': 'ja'}), isNot(notice));
    expect(
      AppNotification.fromMap({...row, 'action_style': 'button'}),
      isNot(notice),
    );
  });
}
