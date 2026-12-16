import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'economy.dart';
import 'promises_page.dart';
import 'session.dart';
import 'shop_page.dart';
import 'theme.dart';

/// Love Coins: balances, the three levels (you, partner, Pip), the weekly
/// goal and the coin ledger. Pushed route, no nav bar inside.
class CoinsPage extends StatefulWidget {
  const CoinsPage({super.key});

  @override
  State<CoinsPage> createState() => _CoinsPageState();
}

class _CoinsPageState extends State<CoinsPage> {
  @override
  void initState() {
    super.initState();
    if (api.configured && Couple.paired && !eco.ready) eco.refresh();
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _moveToJar() async {
    final summary = eco.summary;
    if (summary == null) return;
    final controller = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Move coins to the jar'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'You have ${summary.coinsYou} coins. Coins in the house jar '
              'are spent on Pip and the things you both share.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(hintText: 'Amount'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Move'),
          ),
        ],
      ),
    );
    final amount = int.tryParse(raw ?? '');
    if (amount == null || amount <= 0 || !mounted) return;
    try {
      await eco.moveToJar(amount);
      if (mounted) _toast('Moved $amount to the house jar.');
    } catch (e) {
      if (mounted) {
        _toast(e is ApiException ? e.message : 'Could not move the coins.');
      }
    }
  }

  Future<void> _refresh() async {
    await eco.refresh();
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
            final s = eco.summary;
            return RefreshIndicator(
              onRefresh: _refresh,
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
                          'Back',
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
                    'Love Coins',
                    style: Nest.display(
                      32,
                      36,
                      FontWeight.w800,
                      color: colors.foreground,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Earned by showing up together. Spent on Pip, looks and '
                    'promises for each other.',
                    style: Nest.ui(
                      15,
                      21,
                      FontWeight.w500,
                      color: colors.mutedForeground,
                    ),
                  ),
                  if (!api.configured)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Text(
                        'Demo mode: Love Coins come from your server.',
                        style: Nest.ui(
                          15,
                          21,
                          FontWeight.w500,
                          color: colors.mutedForeground,
                        ),
                      ),
                    )
                  else if (eco.error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Text(
                        eco.error!,
                        style: Nest.ui(
                          15,
                          20,
                          FontWeight.w500,
                          color: colors.destructive,
                        ),
                      ),
                    )
                  else if (s == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Text(
                        'Loading…',
                        style: Nest.ui(
                          15,
                          20,
                          FontWeight.w500,
                          color: colors.mutedForeground,
                        ),
                      ),
                    )
                  else ...[
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: _BalanceTile(
                            label: 'You',
                            value: '${s.coinsYou}',
                            color: Nest.partnerA(context),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _BalanceTile(
                            label: 'Partner',
                            value: '${s.coinsPartner}',
                            color: Nest.partnerB(context),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _BalanceTile(
                            label: 'House jar',
                            value: '${s.coinsHouse}',
                            color: colors.foreground,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _ActionPill(
                            label: 'Move to jar',
                            onTap: _moveToJar,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _ActionPill(
                            label: 'Shop',
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const ShopPage(),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _ActionPill(
                            label: 'Promises',
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const PromisesPage(),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 26),
                    Text(
                      'Levels',
                      style: Nest.display(
                        24,
                        28,
                        FontWeight.w800,
                        color: colors.foreground,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Your level and your partner\'s are personal and go up '
                      'with the things you do. Pip\'s level is the house\'s, '
                      'built from both of you.',
                      style: Nest.ui(
                        14,
                        20,
                        FontWeight.w500,
                        color: colors.mutedForeground,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _LevelCard(
                      eyebrow: 'YOUR AFFECTION',
                      level: s.you,
                      dot: Nest.partnerA(context),
                    ),
                    const SizedBox(height: 10),
                    _LevelCard(
                      eyebrow: 'PARTNER\'S AFFECTION',
                      level: s.partner,
                      dot: Nest.partnerB(context),
                      name: Couple.partnerName,
                    ),
                    const SizedBox(height: 10),
                    _LevelCard(
                      eyebrow: 'PIP · HOUSE LEVEL',
                      level: s.pip,
                      dot: Nest.citron,
                    ),
                    const SizedBox(height: 26),
                    Text(
                      'This week',
                      style: Nest.display(
                        24,
                        28,
                        FontWeight.w800,
                        color: colors.foreground,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(18),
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
                                  'Shared things this week',
                                  style: Nest.ui(
                                    15,
                                    20,
                                    FontWeight.w600,
                                    color: colors.foreground,
                                  ),
                                ),
                              ),
                              Text(
                                '${s.weeklyProgress.clamp(0, s.weeklyTarget)}'
                                ' / ${s.weeklyTarget}',
                                style: Nest.ui(
                                  15,
                                  20,
                                  FontWeight.w700,
                                  color: colors.foreground,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: s.weeklyTarget <= 0
                                  ? 0
                                  : (s.weeklyProgress / s.weeklyTarget)
                                        .clamp(0, 1)
                                        .toDouble(),
                              minHeight: 8,
                              color: colors.foreground,
                              backgroundColor: colors.background,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Spark days, notes, drawings, memories and '
                            'finished plans all count. Meeting the goal pays '
                            'both of you '
                            '${s.earn['weekly_goal'] ?? 60} coins.',
                            style: Nest.ui(
                              13,
                              18,
                              FontWeight.w500,
                              color: colors.mutedForeground,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 26),
                    Text(
                      'History',
                      style: Nest.display(
                        24,
                        28,
                        FontWeight.w800,
                        color: colors.foreground,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (eco.ledger.isEmpty)
                      Text(
                        'No coins yet. Answer today\'s Spark together, send '
                        'a note, or finish a plan.',
                        style: Nest.ui(
                          15,
                          21,
                          FontWeight.w500,
                          color: colors.mutedForeground,
                        ),
                      )
                    else
                      for (final e in eco.ledger) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            children: [
                              Container(
                                width: 9,
                                height: 9,
                                decoration: BoxDecoration(
                                  color: e.house
                                      ? colors.foreground
                                      : e.mine
                                      ? Nest.partnerA(context)
                                      : Nest.partnerB(context),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _reasonLabel(e.reason),
                                      style: Nest.ui(
                                        15,
                                        20,
                                        FontWeight.w600,
                                        color: colors.foreground,
                                      ),
                                    ),
                                    Text(
                                      e.house
                                          ? 'House jar · ${e.day}'
                                          : '${e.mine ? Couple.selfName : Couple.partnerName} · ${e.day}',
                                      style: Nest.ui(
                                        13,
                                        17,
                                        FontWeight.w500,
                                        color: colors.mutedForeground,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                '${e.delta > 0 ? '+' : ''}${e.delta}',
                                style: Nest.ui(
                                  15,
                                  20,
                                  FontWeight.w700,
                                  color: e.delta > 0
                                      ? colors.foreground
                                      : colors.mutedForeground,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Divider(height: 1, color: colors.border),
                      ],
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

String _reasonLabel(String reason) => switch (reason) {
  'daily_spark' => 'Daily Spark answered',
  'note' => 'Love note',
  'drawing' => 'Drawing sent',
  'plan_done' => 'Shared plan done',
  'memory' => 'New memory',
  'streak_milestone' => 'Streak milestone',
  'weekly_goal' => 'Weekly goal',
  'arcade_play' => 'Game played together',
  'arcade_win' => 'Game win',
  'shop' => 'Shop',
  'promise_refund' => 'Promise refund',
  'jar' => 'House jar',
  'seed' => 'Welcome gift',
  _ => reason,
};

class _BalanceTile extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _BalanceTile({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: Nest.display(
              26,
              30,
              FontWeight.w800,
              color: colors.foreground,
            ),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Nest.ui(
              13,
              17,
              FontWeight.w600,
              color: colors.mutedForeground,
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _ActionPill({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        alignment: Alignment.center,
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
}

class _LevelCard extends StatelessWidget {
  final String eyebrow;
  final EcoLevel level;
  final Color dot;
  final String? name;

  const _LevelCard({
    required this.eyebrow,
    required this.level,
    required this.dot,
    this.name,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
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
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  eyebrow,
                  style: Nest.ui(
                    12,
                    16,
                    FontWeight.w700,
                    color: colors.mutedForeground,
                  ).copyWith(letterSpacing: 1.1),
                ),
              ),
              if (name != null)
                Text(
                  name!,
                  style: Nest.ui(
                    13,
                    17,
                    FontWeight.w600,
                    color: colors.mutedForeground,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                'Level ${level.level}',
                style: Nest.display(
                  24,
                  28,
                  FontWeight.w800,
                  color: colors.foreground,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  level.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Nest.ui(
                    14,
                    19,
                    FontWeight.w600,
                    color: colors.mutedForeground,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: level.progress,
              minHeight: 8,
              color: colors.foreground,
              backgroundColor: colors.background,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${level.intoLevel} / ${level.xpForNext} XP · '
            '${level.xpForNext - level.intoLevel} XP to Level '
            '${level.level + 1}',
            style: Nest.ui(
              13,
              18,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
        ],
      ),
    );
  }
}
