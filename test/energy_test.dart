// Regression tests for the Atomic Energy / Coins and Notification client logic
// that can be exercised without Supabase or Hive. The balance mutations
// themselves are server-authoritative (Postgres RPCs) and are verified against
// the live/test project, not here.

import 'package:atomic_notes/database/energy_models.dart';
import 'package:atomic_notes/database/notification_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Wallet', () {
    test('empty wallet has the 120 cap and zero balances', () {
      expect(Wallet.empty.energyCap, 120);
      expect(Wallet.empty.energy, 0);
      expect(Wallet.empty.coins, 0);
    });
    test('energyFraction is clamped 0..1', () {
      const full = Wallet(coins: 0, energy: 120, energyCap: 120, lastDailyGrantAt: null);
      const over = Wallet(coins: 0, energy: 999, energyCap: 120, lastDailyGrantAt: null);
      const half = Wallet(coins: 0, energy: 60, energyCap: 120, lastDailyGrantAt: null);
      expect(full.energyFraction, 1.0);
      expect(over.energyFraction, 1.0);
      expect(half.energyFraction, closeTo(0.5, 1e-9));
    });
    test('fromMap tolerates string numbers and missing cap', () {
      final w = Wallet.fromMap(const {'coins': '5', 'energy': 40});
      expect(w.coins, 5);
      expect(w.energy, 40);
      expect(w.energyCap, 120); // default when absent
    });
  });

  group('EnergyTxKind', () {
    test('maps raw strings, unknowns fall back', () {
      expect(EnergyTxKind.fromRaw('daily_grant'), EnergyTxKind.dailyGrant);
      expect(EnergyTxKind.fromRaw('convert'), EnergyTxKind.convert);
      expect(EnergyTxKind.fromRaw('spend'), EnergyTxKind.spend);
      expect(EnergyTxKind.fromRaw('admin_adjust'), EnergyTxKind.adminAdjust);
      expect(EnergyTxKind.fromRaw('something_new'), EnergyTxKind.unknown);
      expect(EnergyTxKind.fromRaw(null), EnergyTxKind.unknown);
    });
    test('every kind has a non-empty label', () {
      for (final k in EnergyTxKind.values) {
        expect(k.label.isNotEmpty, isTrue);
      }
    });
  });

  group('AppNotification.fromMap', () {
    test('parses a full row and detects a valid CTA', () {
      final n = AppNotification.fromMap(const {
        'id': 'notif_1',
        'type': 'server_down',
        'subject': 'Sync down',
        'description': 'Cloud sync is briefly unavailable.',
        'priority': 'critical',
        'status': 'active',
        'action': 'View Status',
        'action_url': '/status',
        'icon': 'server',
        'created_at': '2026-08-23T18:15:00Z',
        'is_read': false,
      });
      expect(n.id, 'notif_1');
      expect(n.isCritical, isTrue);
      expect(n.hasAction, isTrue);
      expect(n.isRead, isFalse);
      expect(n.expiresAt, isNull);
    });
    test('a missing/empty CTA is not treated as actionable', () {
      final n = AppNotification.fromMap(const {
        'id': 'notif_2',
        'type': 'general',
        'subject': 'Hello',
        'description': 'No action here.',
        'priority': 'normal',
        'status': 'active',
        'created_at': '2026-08-23T18:15:00Z',
        'is_read': true,
      });
      expect(n.hasAction, isFalse);
      expect(n.isRead, isTrue);
      expect(n.isCritical, isFalse);
    });
  });
}
