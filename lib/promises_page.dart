import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'economy.dart';
import 'format.dart';
import 'session.dart';
import 'theme.dart';
import 'ui_kit.dart';
import 'widgets.dart';

/// Promises bought for each other: accept, decline, schedule onto a plan,
/// redeem by the recipient. Pushed route, no nav bar inside.
class PromisesPage extends StatefulWidget {
  const PromisesPage({super.key});

  @override
  State<PromisesPage> createState() => _PromisesPageState();
}

class _PromisesPageState extends State<PromisesPage> {
  @override
  void initState() {
    super.initState();
    if (api.configured && Couple.paired && !eco.ready) eco.refresh();
  }

  void _toast(String message) => showToast(context, message);

  Future<void> _act(String id, String action, {DateTime? startsAt}) async {
    try {
      await eco.promiseAct(id, action, startsAt: startsAt);
      if (mounted) {
        _toast(switch (action) {
          'accept' => 'Promise accepted. Set a date when you are ready.',
          'decline' =>
            'Declined, and the coins went back to ${Couple.partnerName}.',
          'cancel' => 'Cancelled, and the coins are refunded.',
          'schedule' => 'Scheduled and added to Plans.',
          'redeem' => 'Redeemed. Go and enjoy it together.',
          _ => 'Done.',
        });
      }
    } catch (e) {
      if (mounted) {
        _toast(e is ApiException ? e.message : 'Could not update the promise.');
      }
    }
  }

  Future<void> _schedule(PromiseItem p) async {
    final now = DateTime.now();
    final date = await pickDateSheet(
      context,
      title: 'Set a date',
      initial: p.planStartsAt ?? now.add(const Duration(days: 1)),
      first: DateTime(now.year - 1),
      last: DateTime(now.year + 5),
    );
    if (date == null || !mounted) return;
    final time = await pickTimeSheet(
      context,
      title: 'Set a time',
      initial: TimeOfDay.fromDateTime(
        p.planStartsAt ?? now.add(const Duration(days: 1)),
      ),
    );
    if (time == null || !mounted) return;
    await _act(
      p.id,
      'schedule',
      startsAt: DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: AnimatedBuilder(
          animation: eco,
          builder: (context, _) {
            final list = eco.promises;
            return RefreshIndicator(
              onRefresh: eco.refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
                children: [
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    behavior: HitTestBehavior.opaque,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.chevron_left,
                          size: 20,
                          color: colors.mutedForeground,
                        ),
                        Text(
                          'Coins',
                          style: Nest.ui(
                            16,
                            20,
                            FontWeight.w700,
                            color: colors.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Promises',
                    style: Nest.display(
                      32,
                      36,
                      FontWeight.w800,
                      color: colors.foreground,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Promises are experiences, not parcels: films, dinners, '
                    'an hour of attention, a voucher for when you meet. '
                    'Scheduling one adds it to Plans.',
                    style: Nest.ui(
                      15,
                      21,
                      FontWeight.w500,
                      color: colors.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (eco.error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        eco.error!,
                        style: Nest.ui(
                          14,
                          19,
                          FontWeight.w500,
                          color: colors.destructive,
                        ),
                      ),
                    ),
                  if (list.isEmpty)
                    Text(
                      'No promises yet. Gift one from the shop and it lands '
                      'here.',
                      style: Nest.ui(
                        15,
                        21,
                        FontWeight.w500,
                        color: colors.mutedForeground,
                      ),
                    )
                  else
                    for (final p in list) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: colors.muted,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    p.title,
                                    style: Nest.display(
                                      19,
                                      23,
                                      FontWeight.w700,
                                      color: colors.foreground,
                                    ),
                                  ),
                                ),
                                _stateChip(p.state, colors),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              p.isRecipient
                                  ? '${Couple.partnerName} gave you this for '
                                        '${p.pricePaid} coins.'
                                  : 'You gave this to ${Couple.partnerName} '
                                        'for ${p.pricePaid} coins.',
                              style: Nest.ui(
                                13,
                                17,
                                FontWeight.w600,
                                color: colors.mutedForeground,
                              ),
                            ),
                            if (p.description != null &&
                                p.description!.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                p.description!,
                                style: Nest.ui(
                                  14,
                                  20,
                                  FontWeight.w500,
                                  color: colors.mutedForeground,
                                ),
                              ),
                            ],
                            if (p.planStartsAt != null) ...[
                              const SizedBox(height: 6),
                              Text(
                                'In Plans for ${formatDayTime(p.planStartsAt!)}',
                                style: Nest.ui(
                                  13,
                                  18,
                                  FontWeight.w600,
                                  color: colors.foreground,
                                ),
                              ),
                            ],
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: _actions(p, colors),
                            ),
                          ],
                        ),
                      ),
                    ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  List<Widget> _actions(PromiseItem p, FColors colors) {
    final buttons = <Widget>[];
    if (p.state == 'purchased') {
      if (p.isRecipient) {
        buttons.add(_pill('Accept', () => _act(p.id, 'accept'), colors));
        buttons.add(_pill('Decline', () => _act(p.id, 'decline'), colors));
      } else {
        buttons.add(_pill('Cancel', () => _act(p.id, 'cancel'), colors));
      }
    } else if (p.state == 'accepted') {
      buttons.add(_pill('Set a date', () => _schedule(p), colors));
    } else if (p.state == 'scheduled') {
      if (p.isRecipient) {
        buttons.add(_pill('Redeem', () => _act(p.id, 'redeem'), colors));
      } else {
        buttons.add(
          Text(
            '${Couple.partnerName} redeems this when you do it.',
            style: Nest.ui(
              13,
              18,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
        );
      }
    } else if (p.state == 'completed') {
      buttons.add(
        Text(
          'Done${p.completedAt == null ? '' : ' on ${formatDayTime(p.completedAt!)}'}',
          style: Nest.ui(
            13,
            18,
            FontWeight.w600,
            color: colors.mutedForeground,
          ),
        ),
      );
    }
    return buttons;
  }

  Widget _pill(String label, VoidCallback onTap, FColors colors) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: colors.foreground,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: Nest.ui(14, 18, FontWeight.w700, color: colors.background),
        ),
      ),
    );
  }

  Widget _stateChip(String state, FColors colors) {
    final label = switch (state) {
      'purchased' => 'Waiting',
      'accepted' => 'Accepted',
      'scheduled' => 'Scheduled',
      'completed' => 'Completed',
      'declined' => 'Declined',
      'cancelled' => 'Cancelled',
      'expired' => 'Expired',
      _ => state,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colors.border),
      ),
      child: Text(
        label,
        style: Nest.ui(12, 16, FontWeight.w700, color: colors.mutedForeground),
      ),
    );
  }
}
