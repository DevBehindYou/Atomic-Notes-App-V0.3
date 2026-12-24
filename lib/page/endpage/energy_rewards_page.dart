import 'dart:async';

import 'package:atomic_notes/api/atomic_notes_api.dart';
import 'package:atomic_notes/api/energy_rewards.dart';
import 'package:atomic_notes/api/reward_update_policy.dart';
import 'package:atomic_notes/database/energy_store.dart';
import 'package:atomic_notes/theme/atomic_colors.dart';
import 'package:atomic_notes/theme/atomic_icons.dart';
import 'package:atomic_notes/theme/atomic_tokens.dart';
import 'package:atomic_notes/theme/atomic_type.dart';
import 'package:atomic_notes/ui/buttons/atomic_button.dart';
import 'package:atomic_notes/ui/buttons/atomic_icon_button.dart';
import 'package:atomic_notes/ui/cards/atomic_card.dart';
import 'package:atomic_notes/ui/feedback/progress.dart';
import 'package:atomic_notes/ui/fields/atomic_text_field.dart';
import 'package:atomic_notes/ui/headers/page_header.dart';
import 'package:atomic_notes/utility/web_links.dart';
import 'package:flutter/material.dart';

/// Capture the sign-in at navigation time, before the route's first frame.
class EnergyRewardsPage extends StatefulWidget {
  EnergyRewardsPage(
      {required this.api,
      required this.store,
      RewardUpdatePolicy? updatePolicy})
      : owner = api.currentUserId,
        revision = api.sessionRevision,
        updatePolicy = updatePolicy ?? RewardUpdatePolicy.android,
        super(key: ValueKey((api, api.sessionRevision)));

  final ApiClient api;
  final EnergyStore store;
  final RewardUpdatePolicy updatePolicy;
  final String? owner;
  final int revision;

  bool get current =>
      owner != null &&
      api.isSignedIn &&
      api.currentUserId == owner &&
      api.sessionRevision == revision;

  @override
  State<EnergyRewardsPage> createState() => _EnergyRewardsPageState();
}

enum _Redemption { closed, editing, submitting, retry }

class _EnergyRewardsPageState extends State<EnergyRewardsPage>
    with WidgetsBindingObserver {
  final _scroll = ScrollController();
  final _code = TextEditingController();
  _Redemption _redemption = _Redemption.closed;
  String? _retryCode;
  bool _invalidCode = false;
  final _claimed = <String>{};
  List<EnergyReward> _offers = const [];
  RewardReceipt? _receipt;
  RewardUpdateNotice? _update;
  int _admissionRevision = 0;
  bool _walletRefreshFailed = false;
  String? _error, _claiming, _unconfirmed;
  bool _loading = false;
  bool get _updateRequired => _update?.isRequired == true;
  bool get _busy =>
      _loading || _claiming != null || _redemption == _Redemption.submitting;
  bool get _canStart =>
      !_busy && _unconfirmed == null && _redemption != _Redemption.retry;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.api.sessionChanges.addListener(_clearCode);
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false) _admissionRevision++;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _admissionRevision++;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.api.sessionChanges.removeListener(_clearCode);
    _clearCode();
    _code.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _clearCode() {
    _retryCode = null;
    _code.clear();
  }

  bool _canAdmit(EnergyRewardsPage page, int revision) {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return mounted &&
        page.current &&
        _admissionRevision == revision &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
        ModalRoute.isCurrentOf(context) != false;
  }

  Future<RewardReceipt?> _submit(
    EnergyRewardsPage page,
    Future<RewardReceipt> Function() send, {
    required bool retryingReceipt,
  }) async {
    if (!retryingReceipt && page.updatePolicy.enabled) {
      final revision = _admissionRevision;
      if (!_canAdmit(page, revision)) return null;
      final update = await page.updatePolicy.check();
      if (!_canAdmit(page, revision)) return null;
      setState(() => _update = update);
      if (update?.isRequired == true) {
        if (_scroll.hasClients) _scroll.jumpTo(0);
        return null;
      }
    }
    return send();
  }

  Future<void> _load() async {
    if (!mounted || !_canStart || !widget.current) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final offers = await widget.api.energyRewards();
      if (!mounted || !widget.current) return;
      setState(() => _offers = offers
          .where((reward) => !_claimed.contains(reward.id.toLowerCase()))
          .toList());
    } on Exception catch (error) {
      if (!mounted || !widget.current) return;
      setState(() {
        _offers = const [];
        _error = _message(error, claiming: false);
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _claim(EnergyReward reward) async {
    if (!mounted || (_unconfirmed != null && _unconfirmed != reward.id)) return;
    final page = widget;
    if (_busy ||
        _redemption == _Redemption.retry ||
        !page.current ||
        !_offers.contains(reward)) {
      return;
    }
    setState(() {
      _claiming = reward.id;
      _error = null;
    });
    late final RewardReceipt receipt;
    try {
      final result = await _submit(
        page,
        () => page.api.claimEnergyReward(reward.id),
        retryingReceipt: _unconfirmed == reward.id,
      );
      if (result == null) {
        if (mounted && page.current) setState(() => _claiming = null);
        return;
      }
      receipt = result;
      if (receipt.coins != reward.coins) {
        throw const FormatException('Unexpected reward amount');
      }
    } on Exception catch (error) {
      if (!mounted || !page.current) return;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      setState(() {
        _claiming = null;
        _unconfirmed = null;
        _error = _message(error, claiming: true);
        if (error is ApiException &&
            error.statusCode == 409 &&
            error.code == 'reward_unavailable') {
          _offers = _offers.where((r) => r.id != reward.id).toList();
        } else if (error is ApiException &&
            (error.statusCode == 403 || error.statusCode == 401)) {
          _offers = const [];
        } else {
          // A lost reply may already have credited the wallet. Retry the
          // original ID even if it would no longer appear in a fresh list.
          _unconfirmed = reward.id;
          _offers = [reward, ..._offers.where((r) => r != reward)];
        }
      });
      return;
    }
    await _confirm(page, receipt);
  }

  Future<void> _redeem() async {
    if (!mounted ||
        !widget.current ||
        _busy ||
        _unconfirmed != null ||
        _redemption == _Redemption.closed) {
      return;
    }
    final page = widget;
    late final String code;
    try {
      code = _retryCode ?? EnergyReward.normalizeCode(_code.text);
    } on FormatException {
      setState(() => _invalidCode = true);
      return;
    }
    final previous = _redemption;
    FocusScope.of(context).unfocus();
    setState(() {
      _redemption = _Redemption.submitting;
      _invalidCode = false;
      _error = null;
    });
    late final RewardReceipt receipt;
    try {
      final result = await _submit(
        page,
        () => page.api.redeemEnergyReward(code),
        retryingReceipt: previous == _Redemption.retry,
      );
      if (result == null) {
        if (mounted && page.current) setState(() => _redemption = previous);
        return;
      }
      receipt = result;
    } on Exception catch (error) {
      if (!mounted || !page.current) return;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      setState(() {
        if (error is ApiException &&
            (error.statusCode == 401 ||
                error.statusCode == 403 ||
                (error.statusCode == 400 && error.code == 'invalid_request') ||
                (error.statusCode == 409 &&
                    error.code == 'reward_unavailable'))) {
          _clearCode();
          _redemption = _Redemption.editing;
          _error = error.statusCode == 400
              ? 'Check the reward code and try again.'
              : _message(error, claiming: true);
          if (error.statusCode == 401 || error.statusCode == 403) {
            _offers = const [];
          }
        } else {
          // Only the original code can recover a lost receipt.
          _retryCode = code;
          _redemption = _Redemption.retry;
          _error = 'Redemption unconfirmed. Retry with the same code.';
        }
      });
      return;
    }
    if (mounted) {
      _clearCode();
      _redemption = _Redemption.closed;
    }
    await _confirm(page, receipt);
  }

  Future<void> _confirm(EnergyRewardsPage page, RewardReceipt receipt) async {
    if (!page.current) return;
    // Refresh the shared wallet even if Back closed the page during the POST.
    // A failed refresh must never turn a confirmed receipt into a failed claim.
    if (mounted) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
      setState(() {
        _claimed.add(receipt.rewardId.toLowerCase());
        _receipt = receipt;
        _walletRefreshFailed = false;
        _offers = _offers
            .where((r) => !_claimed.contains(r.id.toLowerCase()))
            .toList();
        _unconfirmed = null;
        _claiming = null;
      });
      unawaited(_load());
    }
    try {
      await page.store.refresh();
      if (page.store.error == null) return;
    } on Exception {
      // Stores may throw or report a failed refresh through their error field.
    }
    if (!mounted || !page.current || _receipt != receipt) return;
    setState(() => _walletRefreshFailed = true);
  }

  String _message(Object error, {required bool claiming}) {
    if (error is ApiException) {
      if (error.statusCode == 401) return 'Sign in again to view rewards.';
      if (error.statusCode == 403) {
        return 'Rewards are unavailable for this account.';
      }
      if (error.statusCode == 409 && error.code == 'reward_unavailable') {
        return 'This reward is no longer available.';
      }
    }
    return claiming
        ? 'Claim unconfirmed. Retry the same reward to check your receipt.'
        : 'Could not load rewards. Refresh to try again.';
  }

  @override
  Widget build(BuildContext context) {
    final margin = AtomicSpace.screenMargin(MediaQuery.sizeOf(context).width);
    return Scaffold(
      backgroundColor: context.colors.canvas,
      body: SafeArea(
        child: ValueListenableBuilder<int>(
          valueListenable: widget.api.sessionChanges,
          builder: (context, _, __) {
            final current = widget.current;
            return Column(children: [
              AtomicPageHeader(
                title: 'Rewards',
                showTitle: true,
                actions: [
                  AtomicIconButton(
                    icon: AtomicIcons.refresh,
                    tooltip: 'Refresh rewards',
                    onPressed: current && _canStart
                        ? () {
                            unawaited(_load());
                          }
                        : null,
                  ),
                ],
              ),
              Expanded(
                  child: ListView(
                controller: _scroll,
                padding: EdgeInsets.all(margin),
                children: [
                  if (!current)
                    const Text(
                        'Your sign-in changed. Reopen rewards from Atomic Energy.')
                  else ...[
                    if (_update case final notice?) _updateNotice(notice),
                    if (_receipt case final receipt?) _confirmation(receipt),
                    if (_walletRefreshFailed)
                      const Text(
                          'Refresh Atomic Energy to check your balance.'),
                    if (_error case final message?)
                      Semantics(
                        liveRegion: true,
                        child: Text(message, style: AtomicType.bodyMedium),
                      ),
                    _redemptionForm(),
                    if (_loading)
                      const Center(
                          child:
                              ProgressRing(semanticsLabel: 'Loading rewards'))
                    else if (_offers.isEmpty && _error == null)
                      const Text('No rewards available right now.')
                    else
                      for (final reward in _offers) _offer(reward),
                  ],
                ],
              )),
            ]);
          },
        ),
      ),
    );
  }

  Widget _redemptionForm() {
    if (_redemption == _Redemption.closed) {
      return Align(
        alignment: Alignment.centerLeft,
        child: AtomicButton.text(
          label: 'Redeem code',
          onPressed: _canStart
              ? () {
                  if (_canStart) {
                    setState(() => _redemption = _Redemption.editing);
                  }
                }
              : null,
        ),
      );
    }
    final enabled = !_busy && _unconfirmed == null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (_redemption == _Redemption.editing)
        TextField(
          controller: _code,
          enabled: enabled,
          obscureText: true,
          autofillHints: null,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          textInputAction: TextInputAction.done,
          decoration: AtomicInputDecoration.of(
            context,
            errorText:
                _invalidCode ? 'Enter 32 characters using 0–9 and A–F.' : null,
          ).copyWith(labelText: 'Reward code'),
          onChanged: (_) {
            if (_invalidCode) setState(() => _invalidCode = false);
          },
          onSubmitted: (_) => unawaited(_redeem()),
        ),
      Wrap(children: [
        AtomicButton.tonal(
          label: switch (_redemption) {
            _Redemption.retry => 'Retry redemption',
            _ when _updateRequired => 'Recheck and redeem',
            _ => 'Redeem',
          },
          busy: _redemption == _Redemption.submitting,
          onPressed: enabled ? () => unawaited(_redeem()) : null,
        ),
        AtomicButton.text(
          label: 'Cancel',
          onPressed: enabled
              ? () {
                  if (_busy || _unconfirmed != null) return;
                  setState(() {
                    _clearCode();
                    if (_redemption == _Redemption.retry) _error = null;
                    _invalidCode = false;
                    _redemption = _Redemption.closed;
                  });
                }
              : null,
        ),
      ]),
    ]);
  }

  Widget _offer(EnergyReward reward) => Padding(
        padding: const EdgeInsets.only(top: AtomicSpace.x3),
        child: AtomicCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(reward.title, style: AtomicType.titleMedium),
            Text(_coins(reward.coins), style: AtomicType.bodyLarge),
            Text('Ends ${_localTime(reward.endsAt)}',
                style: AtomicType.bodySmall),
            const SizedBox(height: AtomicSpace.x3),
            AtomicButton.primary(
              key: ValueKey('claim-${reward.id}'),
              label: _unconfirmed == reward.id
                  ? 'Retry claim'
                  : _updateRequired
                      ? 'Recheck and claim'
                      : 'Claim',
              busy: _claiming == reward.id,
              onPressed: _busy ||
                      _redemption == _Redemption.retry ||
                      (_unconfirmed != null && _unconfirmed != reward.id)
                  ? null
                  : () {
                      unawaited(_claim(reward));
                    },
            ),
          ]),
        ),
      );

  Widget _updateNotice(RewardUpdateNotice notice) => Padding(
        padding: const EdgeInsets.only(bottom: AtomicSpace.x4),
        child: AtomicCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  notice.isRequired
                      ? 'Update to use new rewards. Notes and recovery remain available.'
                      : 'An update is available.',
                  style: AtomicType.bodyMedium,
                ),
              ),
              Tooltip(
                message: notice.destination.toString(),
                child: AtomicButton.text(
                  label: 'View version ${notice.version} on GitHub',
                  onPressed: () {
                    if (identical(_update, notice) &&
                        _canAdmit(widget, _admissionRevision)) {
                      unawaited(WebLinks.open(notice.destination.toString()));
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      );

  Widget _confirmation(RewardReceipt receipt) => Padding(
        padding: const EdgeInsets.only(bottom: AtomicSpace.x4),
        child: Semantics(
          liveRegion: true,
          child: AtomicCard(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Claimed ${_coins(receipt.coins)}',
                  style: AtomicType.titleMedium),
              Text(_localTime(receipt.claimedAt), style: AtomicType.bodyMedium),
              Text('Receipt ${receipt.receiptId}', style: AtomicType.bodySmall),
            ]),
          ),
        ),
      );

  String _coins(int count) => '$count Atomic Coin${count == 1 ? '' : 's'}';

  String _localTime(DateTime time) =>
      '${time.toLocal().toString().substring(0, 16)} local time';
}
