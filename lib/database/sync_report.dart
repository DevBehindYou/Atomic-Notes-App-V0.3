/// Which work belongs to this caller, rather than another concurrent sync.
enum SyncAttemptActivity { notStarted, started, joined, retired }

/// Only explicit user actions may restore missing live notes.
abstract interface class ManualSyncSource implements SyncReportSource {
  Future<SyncAttemptReport> syncManually();
}

/// Optional UI capability. Identity changes retire results even before teardown finishes.
abstract interface class SyncReportSource {
  Object get syncReportIdentity;
  Future<SyncAttemptReport> syncWithReport({bool instant = false});
}

/// The Server's historical totals for one request, not a debit per HTTP retry.
class SyncOperationReport {
  const SyncOperationReport({required this.requestId, required this.instant,
    required this.recovered, this.charged, this.refunded, this.uploaded});
  final String requestId;
  final bool instant;
  final bool recovered;
  final int? uploaded;
  final int? charged;
  final int? refunded;
}

/// Immutable, caller-owned observations. Unknown receipts stay unknown.
class SyncAttemptReport {
  SyncAttemptReport({required this.completed, required this.activity,
    Iterable<SyncOperationReport> operations = const [], this.errorMessage})
      : operations = List.unmodifiable(operations);
  final bool completed;
  final SyncAttemptActivity activity;
  final List<SyncOperationReport> operations;
  final String? errorMessage;

  int? _total(int? Function(SyncOperationReport) amount) {
    if (activity != SyncAttemptActivity.started ||
        operations.any((operation) => amount(operation) == null)) {
      return null;
    }
    return operations.fold<int>(0, (total, operation) => total + amount(operation)!);
  }

  int? get uploaded => _total((operation) => operation.uploaded);

  String get successMessage {
    if (operations.any((entry) => entry.recovered)) return 'Previous sync confirmed.';
    final count = uploaded;
    if (count == 0) return 'Cloud checked. Nothing to upload.';
    if (count == null) return 'Sync complete.';
    return count == 1 ? '1 change uploaded.' : '$count changes uploaded.';
  }

  int? get charged => _total((operation) => operation.charged);
  int? get refunded => _total((operation) => operation.refunded);
  int? get netCharge => charged == null || refunded == null ? null : charged! - refunded!;
}

/// Both manual entry points use the same reconciliation and billing path.
Future<SyncAttemptReport> requestSyncReport(SyncReportSource source,
    {required bool instant}) =>
    instant && source is ManualSyncSource
        ? source.syncManually()
        : source.syncWithReport(instant: instant);
