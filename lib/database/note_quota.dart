import 'package:atomic_notes/api/atomic_notes_api.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive_ce.dart';

/// How many notes this account may hold.
///
/// The Server decides and enforces it: a push that would go over is refused. This
/// class holds the number the Server last reported (the wallet's `noteLimit`) so
/// the UI can show `3 / 30` and stop at the limit without a request. It starts at
/// [freeLimit], and each purchase of capacity moves it up to the Server's ceiling.
class NoteQuota {
  NoteQuota._();

  static const String boxName = 'prefsBox';
  static const String _limitKey = 'noteLimit';

  /// What a new account gets.
  static const int freeLimit = 30;

  static Box? _box;

  /// The value in use, kept in memory as well as in the box.
  static String? _owner;

  /// The current limit, announced whenever it changes so a screen that shows
  /// `3 / 30` moves to `3 / 40` at once instead of at the next restart.
  static final ValueNotifier<int> changes = ValueNotifier<int>(freeLimit);

  static Future<void> init() async {
    _box = await Hive.openBox(boxName);
    bindOwner(ApiClient.instance.currentUserId);
  }

  /// Old untagged values cannot prove account ownership. Only a fresh wallet
  /// may replace them. This never removes or limits edits to existing notes.
  static void bindOwner(String? owner) {
    _owner = owner;
    final saved = _box?.get(_limitKey);
    final value = owner != null && saved is Map && saved['owner'] == owner
        ? saved['limit'] : null;
    changes.value = value is int && value > 0 ? value : freeLimit;
  }

  static int get limit => changes.value;

  static int limitFor(String? owner) => owner == _owner ? limit : freeLimit;

  /// Persist the owner and capacity atomically, never an unowned quota.
  static Future<void> setLimit(int value, {String? owner}) async {
    if (value <= 0) return;
    _owner = owner;
    changes.value = value;
    if (owner != null) {
      await _box?.put(_limitKey, {'owner': owner, 'limit': value});
    }
  }

  /// Back to the free tier, for example when the account signs out.
  static Future<void> reset() async {
    _owner = null;
    changes.value = freeLimit;
    await _box?.delete(_limitKey);
  }
}
