final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  caseSensitive: false,
);
final _utc = RegExp(
  r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|\+00:00)$',
);

final _invalidTitle = RegExp(r'[\p{Cc}\p{Cf}\u2028\u2029<>]', unicode: true);
final _rewardCode = RegExp(r'^[0-9a-f]{32}$');

String _id(Object? value) {
  if (value is! String || !_uuid.hasMatch(value)) {
    throw const FormatException('Invalid reward identifier');
  }
  return value;
}

int _coins(Object? value) {
  if (value is! int || value < 1 || value > 100) {
    throw const FormatException('Invalid reward amount');
  }
  return value;
}

DateTime _date(Object? value) {
  if (value is String && _utc.hasMatch(value)) {
    final date = DateTime.tryParse(value);
    // DateTime.parse normalizes impossible dates such as February 31.
    if (date != null &&
        date.toIso8601String().startsWith(value.substring(0, 19))) {
      return date;
    }
  }
  throw const FormatException('Invalid reward date');
}

class EnergyReward {
  const EnergyReward._(this.id, this.kind, this.title, this.coins, this.endsAt);

  final String id, kind, title;
  final int coins;
  final DateTime endsAt;

  static String validateId(String id) => _id(id);

  static String normalizeCode(String input) =>
      validateCode(input.replaceAll(RegExp(r'[\s-]'), '').toLowerCase());

  static String validateCode(String code) {
    if (code.length != 32 || !_rewardCode.hasMatch(code)) {
      throw const FormatException('Invalid reward code');
    }
    return code;
  }

  static List<EnergyReward> parseList(Object? data) {
    final rows = data is Map ? data['rewards'] : null;
    if (rows is! List || rows.length > 20) {
      throw const FormatException('Invalid rewards');
    }
    const kinds = {
      'welcome',
      'retention',
      'milestone',
      'compensation',
      'promotion'
    };
    final seen = <String>{};
    return List.unmodifiable(rows.map((row) {
      if (row is! Map) throw const FormatException('Invalid reward');
      final id = _id(row['id']);
      final title = row['title'], kind = row['kind'];
      if (!seen.add(id.toLowerCase()) ||
          kind is! String ||
          !kinds.contains(kind) ||
          title is! String ||
          title.trim().isEmpty ||
          title.length > 80 ||
          _invalidTitle.hasMatch(title)) {
        throw const FormatException('Invalid reward');
      }
      return EnergyReward._(
          id, kind, title, _coins(row['coins']), _date(row['ends_at']));
    }));
  }
}

class RewardReceipt {
  const RewardReceipt._(
      this.rewardId, this.coins, this.receiptId, this.claimedAt);

  final String rewardId, receiptId;
  final int coins;
  final DateTime claimedAt;

  factory RewardReceipt.redemption(Object? data) {
    if (data is! Map || data.length != 4) {
      throw const FormatException('Invalid redemption receipt');
    }
    return RewardReceipt.parse(data, _id(data['reward_id']));
  }

  factory RewardReceipt.parse(Object? data, String requestedId) {
    if (data is! Map ||
        _id(data['reward_id']).toLowerCase() != requestedId.toLowerCase()) {
      throw const FormatException('Unexpected reward receipt');
    }
    return RewardReceipt._(requestedId, _coins(data['coins']),
        _id(data['receipt_id']), _date(data['claimed_at']));
  }
}
