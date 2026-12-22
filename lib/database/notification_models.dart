import 'package:equatable/equatable.dart';

/// In-app notification model: a row of the Server's `/notifications` feed, which
/// joins what the Controller published with this user's notice state. Plain
/// data type; icon/colour mapping lives in the UI.
class AppNotification extends Equatable {
  final String id;
  final String type;
  final String subject;
  final String description;
  final String priority; // low | normal | high | critical
  final String status; // active | resolved | expired
  final String? action; // CTA label
  final String? actionUrl; // CTA destination
  final String? icon; // presentation icon key
  final String? language; // notice language tag
  final String? actionStyle; // link | button
  final DateTime createdAt;
  final DateTime? expiresAt;
  final bool isRead;
  final DateTime? dismissedAt;
  final bool requiresAcknowledgment;
  final DateTime? acknowledgedAt;

  final bool _dismissible;

  const AppNotification({
    required this.id,
    required this.type,
    required this.subject,
    required this.description,
    required this.priority,
    required this.status,
    required this.action,
    required this.actionUrl,
    required this.icon,
    required this.createdAt,
    required this.expiresAt,
    required this.isRead,
    required this.dismissedAt,
    required bool dismissible,
    this.language,
    this.actionStyle,
    this.requiresAcknowledgment = false,
    this.acknowledgedAt,
  }) : _dismissible = dismissible;

  @override
  List<Object?> get props => [
        id,
        type,
        subject,
        description,
        priority,
        status,
        action,
        actionUrl,
        icon,
        language,
        actionStyle,
        createdAt,
        expiresAt,
        isRead,
        dismissedAt,
        _dismissible,
        requiresAcknowledgment,
        acknowledgedAt,
      ];

  AppNotification copyWith({
    bool? isRead,
    DateTime? dismissedAt,
    DateTime? acknowledgedAt,
  }) =>
      AppNotification(
        id: id,
        type: type,
        subject: subject,
        description: description,
        priority: priority,
        status: status,
        action: action,
        actionUrl: actionUrl,
        icon: icon,
        language: language,
        actionStyle: actionStyle,
        createdAt: createdAt,
        expiresAt: expiresAt,
        isRead: isRead ?? this.isRead,
        dismissedAt: dismissedAt ?? this.dismissedAt,
        dismissible: _dismissible,
        requiresAcknowledgment: requiresAcknowledgment,
        acknowledgedAt: acknowledgedAt ?? this.acknowledgedAt,
      );

  bool get needsAcknowledgment =>
      requiresAcknowledgment && acknowledgedAt == null;

  /// A required notice is dismissible only once the Server records its receipt.
  /// Ordinary notices keep their published dismissible/pinned behavior.
  bool get dismissible =>
      requiresAcknowledgment ? acknowledgedAt != null : _dismissible;

  bool get isCritical => priority == 'critical';
  bool get hasAction =>
      (action != null && action!.isNotEmpty) &&
      (actionUrl != null && actionUrl!.isNotEmpty);

  factory AppNotification.fromMap(Map<String, dynamic> m) {
    DateTime? dt(dynamic v) =>
        v == null ? null : DateTime.tryParse('$v')?.toLocal();
    String? optionalString(Object? value) => value is String ? value : null;

    return AppNotification(
      id: '${m['id']}',
      type: '${m['type']}',
      subject: '${m['subject']}',
      description: '${m['description']}',
      priority: '${m['priority'] ?? 'normal'}',
      status: '${m['status'] ?? 'active'}',
      action: m['action'] as String?,
      actionUrl: m['action_url'] as String?,
      icon: optionalString(m['icon']),
      language: optionalString(m['language']),
      actionStyle: optionalString(m['action_style']),
      createdAt: dt(m['created_at']) ?? DateTime.now(),
      expiresAt: dt(m['expires_at']),
      isRead: m['is_read'] == true,
      dismissedAt: dt(m['dismissed_at']),
      // Default true: rows/feeds without the field are dismissible.
      dismissible: m['dismissible'] != false,
      requiresAcknowledgment: m['requires_acknowledgment'] == true,
      acknowledgedAt: parseAcknowledgedAt(m['acknowledged_at']),
    );
  }
}

/// A Server acknowledgement is an ISO timestamp with a UTC offset.
DateTime? parseAcknowledgedAt(Object? value) {
  if (value is! String) return null;
  final time = DateTime.tryParse(value);
  return time != null && time.isUtc ? time : null;
}
