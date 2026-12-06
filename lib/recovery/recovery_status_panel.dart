import 'package:atomic_notes/recovery/recovery_diagnostics.dart'
    show RecoveryAction, RecoveryDiagnostics, RecoveryFacts;
import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_tokens.dart';
import 'package:atomic_notes/theme/atomic_type.dart';
import 'package:flutter/material.dart';

/// Shows each issue with its next step. A step's button is disabled while it
/// runs, so a retry is never submitted twice.
class RecoveryStatusPanel extends StatefulWidget {
  const RecoveryStatusPanel(
      {required this.facts, required this.onAction, super.key});
  final RecoveryFacts facts;
  final Future<void> Function(RecoveryAction action) onAction;

  @override
  State<RecoveryStatusPanel> createState() => _RecoveryStatusPanelState();
}

class _RecoveryStatusPanelState extends State<RecoveryStatusPanel> {
  RecoveryAction? _running;
  RecoveryAction? _failed;

  static const _labels = {
    RecoveryAction.unlockVault: 'Unlock encrypted notes',
    RecoveryAction.signInAgain: 'Sign in with the owning account',
    RecoveryAction.retrySync: 'Sync now',
    RecoveryAction.chooseAnotherBackup: 'Choose another backup',
  };

  Future<void> _run(RecoveryAction action) async {
    if (_running != null) return;
    setState(() {
      _running = action;
      _failed = null;
    });
    var failed = false;
    try {
      await widget.onAction(action);
    } catch (_) {
      failed = true;
    }
    if (mounted) {
      setState(() {
        _running = null;
        _failed = failed ? action : null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final issues = RecoveryDiagnostics.diagnose(widget.facts);
    if (issues.isEmpty) {
      return Text('Nothing needs attention.',
          key: const ValueKey('recovery-status-ok'),
          style: AtomicType.bodyMedium.copyWith(color: c.textPrimary));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final issue in issues)
          Semantics(
            container: true,
            liveRegion: true,
            child: Padding(
              key: ValueKey('recovery-issue-${issue.code}'),
              padding: const EdgeInsets.only(bottom: AtomicSpace.x2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(issue.message,
                      style:
                          AtomicType.bodyMedium.copyWith(color: c.textPrimary)),
                  if (_failed == issue.action)
                    Text(
                        'That did not finish. Your notes on this device are kept; you can try again.',
                        key: ValueKey('recovery-failed-${issue.code}'),
                        style: AtomicType.bodyMedium
                            .copyWith(color: c.dangerText)),
                  if (_labels[issue.action] case final label?)
                    TextButton(
                      key: ValueKey('recovery-action-${issue.code}'),
                      style:
                          TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      onPressed:
                          _running == null ? () => _run(issue.action) : null,
                      child:
                          Text(_running == issue.action ? 'Working…' : label),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
