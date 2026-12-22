import 'dart:async';

import 'package:atomic_notes/api/atomic_notes_api.dart';
import 'package:atomic_notes/database/notification_models.dart';
import 'package:atomic_notes/database/notifications_source.dart';
import 'package:atomic_notes/utility/app_info.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;

/// The calls [NotificationService] makes, so it can be tested without the network.
abstract interface class NotificationsApi {
  Future<List<Map<String, dynamic>>> feed({String? appVersion});
  Future<void> markRead(String id);
  Future<void> markOpened(String id, {required String appVersion});
  Future<void> markAllRead();
  Future<void> dismiss(String id);
  Future<DateTime> acknowledge(String id, {String? appVersion});
}

class _ServerNotificationsApi implements NotificationsApi {
  const _ServerNotificationsApi();

  ApiClient get _api => ApiClient.instance;

  @override
  Future<List<Map<String, dynamic>>> feed({String? appVersion}) =>
      _api.notificationsFeed(appVersion: appVersion);
  @override
  Future<void> markRead(String id) => _api.markNotificationRead(id);
  @override
  Future<void> markOpened(String id, {required String appVersion}) =>
      _api.markNotificationRead(id, openedByAppVersion: appVersion);
  @override
  Future<void> markAllRead() =>
      _api.markAllNotificationsRead(appVersion: AppInfoText.version);
  @override
  Future<void> dismiss(String id) => _api.dismissNotification(id);
  @override
  Future<DateTime> acknowledge(String id, {String? appVersion}) =>
      _api.acknowledgeNotification(id, appVersion: appVersion);
}

/// The in-app notification feed: what the Controller published to this account, with its own
/// read and dismiss state kept on the Server.
///
/// Marking read and dismissing show at once and are then sent; if sending fails the next
/// [refresh] brings back what the Server holds. A feed fetched for one account is dropped if
/// the account changes while it is on its way.
class NotificationService extends ChangeNotifier
    with WidgetsBindingObserver
    implements NotificationsSource {
  NotificationService._(this._api, this._currentUser, this._sessionChanges) {
    _sessionChanges?.addListener(clear);
  }

  static final NotificationService instance = NotificationService._(
    const _ServerNotificationsApi(),
    () => ApiClient.instance.currentUserId,
    ApiClient.instance.sessionChanges,
  );

  @visibleForTesting
  factory NotificationService.forTest(
    NotificationsApi api,
    String? Function() currentUser, {
    Listenable? sessionChanges,
  }) =>
      NotificationService._(api, currentUser, sessionChanges);

  final NotificationsApi _api;
  final String? Function() _currentUser;
  final Listenable? _sessionChanges;

  List<AppNotification> _items = const [];
  bool _loading = false;
  String? _error;
  String? _boundUser;
  bool _observing = false;
  DateTime? _fetchedAt;
  int _generation = 0;
  int _refreshId = 0;
  final Set<String> _acknowledging = {};

  (int, String?) get _binding => (_generation, _boundUser);

  bool _isCurrent((int, String?) binding) =>
      binding == _binding && _boundUser != null && _boundUser == _currentUser();

  /// Coming back to the App fetches the feed again, at most this often.
  static const Duration _resumeRefreshGap = Duration(minutes: 1);

  @override
  List<AppNotification> get items => _items;
  @override
  bool get loading => _loading;
  @override
  String? get error => _error;
  @override
  Set<String> get acknowledging => Set.unmodifiable(_acknowledging);
  int get unreadCount => _items.where((n) => !n.isRead).length;

  /// Binds the feed to the signed-in account and loads it.
  Future<void> init() async {
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    await refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final last = _fetchedAt;
    if (last != null && DateTime.now().difference(last) < _resumeRefreshGap) {
      return;
    }
    unawaited(refresh());
  }

  void clear() {
    _reset();
    notifyListeners();
  }

  void _reset() {
    _generation++;
    _items = const [];
    _loading = false;
    _error = null;
    _boundUser = null;
    _fetchedAt = null;
    _acknowledging.clear();
  }

  @override
  void dispose() {
    _sessionChanges?.removeListener(clear);
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    _reset();
    super.dispose();
  }

  @override
  Future<void> refresh() async {
    final uid = _currentUser();
    if (uid != _boundUser) {
      if (uid == null) {
        clear();
        return;
      }
      _reset();
      _boundUser = uid;
    }
    if (uid == null) return;
    final binding = _binding;
    final request = ++_refreshId;
    bool isCurrent() => _isCurrent(binding) && request == _refreshId;
    _loading = true;
    notifyListeners();
    if (!isCurrent()) return;
    try {
      final rows = await _api.feed(appVersion: AppInfoText.version);
      if (!isCurrent()) return;
      // A feed snapshot taken before an acknowledgement can arrive after its
      // receipt. Keep that receipt if the notice is still in the returned feed.
      final acknowledged = {
        for (final notice in _items)
          if (notice.requiresAcknowledgment && notice.acknowledgedAt != null)
            notice.id: notice.acknowledgedAt!,
      };
      _items = List.unmodifiable(rows.map((row) {
        final notice = AppNotification.fromMap(row);
        final time = acknowledged[notice.id];
        return notice.needsAcknowledgment && time != null
            ? notice.copyWith(acknowledgedAt: time, isRead: true)
            : notice;
      }));
      _error = null;
      _fetchedAt = DateTime.now();
    } catch (e) {
      if (!isCurrent()) return;
      debugPrint('NotificationService.refresh failed: $e');
      _error = 'Could not load notifications. Pull down to retry.';
    } finally {
      if (isCurrent()) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  @override
  Future<void> markRead(String id) => _markRead(id, opened: false);

  @override
  Future<void> markOpened(String id) => _markRead(id, opened: true);

  Future<void> _markRead(String id, {required bool opened}) async {
    final binding = _binding;
    if (!_isCurrent(binding)) return;
    final i = _items.indexWhere((n) => n.id == id);
    if (i < 0) return;
    final wasUnread = !_items[i].isRead;
    if (!wasUnread && !opened) return;
    if (wasUnread) {
      _replace(i, _items[i].copyWith(isRead: true));
      notifyListeners();
    }
    // The Server records the first open even if a read receipt already exists.
    await _send(
      binding,
      () => opened
          ? _api.markOpened(id, appVersion: AppInfoText.version)
          : _api.markRead(id),
      refreshOnFailure: wasUnread,
    );
  }

  @override
  Future<void> markAllRead() async {
    final binding = _binding;
    if (!_isCurrent(binding)) return;
    if (_items.every((n) => n.isRead)) return;
    _items = List.unmodifiable(_items.map((n) => n.copyWith(isRead: true)));
    notifyListeners();
    await _send(binding, _api.markAllRead);
  }

  @override
  Future<void> dismiss(String id) async {
    final binding = _binding;
    if (!_isCurrent(binding)) return;
    final i = _items.indexWhere((n) => n.id == id);
    if (i < 0 || !_items[i].dismissible) return;
    _items = List.unmodifiable(_items.where((n) => n.id != id));
    notifyListeners();
    await _send(binding, () => _api.dismiss(id));
  }

  @override
  Future<void> acknowledge(String id) async {
    final binding = _binding;
    if (!_isCurrent(binding) ||
        !_items.any((n) => n.id == id && n.needsAcknowledgment) ||
        !_acknowledging.add(id)) {
      return;
    }
    notifyListeners();
    if (!_isCurrent(binding)) return;
    try {
      final time = await _api.acknowledge(id, appVersion: AppInfoText.version);
      if (!_isCurrent(binding)) return;
      final index =
          _items.indexWhere((n) => n.id == id && n.needsAcknowledgment);
      if (index >= 0) {
        _replace(
            index, _items[index].copyWith(acknowledgedAt: time, isRead: true));
      }
    } on Exception {
      if (_isCurrent(binding)) rethrow;
    } finally {
      if (_isCurrent(binding)) {
        _acknowledging.remove(id);
        notifyListeners();
      }
    }
  }

  void _replace(int index, AppNotification next) {
    final list = [..._items];
    list[index] = next;
    _items = List.unmodifiable(list);
  }

  /// Refreshes after a failed send when the UI has an optimistic change.
  Future<void> _send(
    (int, String?) binding,
    Future<void> Function() call, {
    bool refreshOnFailure = true,
  }) async {
    if (!_isCurrent(binding)) return;
    try {
      await call();
    } catch (e) {
      debugPrint('NotificationService: change not saved: $e');
      if (refreshOnFailure && _isCurrent(binding)) unawaited(refresh());
    }
  }
}
