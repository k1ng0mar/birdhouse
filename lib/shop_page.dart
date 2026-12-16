import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'economy.dart';
import 'session.dart';
import 'theme.dart';

/// Love Coins shop: Pip's wardrobe and habitats, widget looks, promises
/// and custom rewards. Pushed route, no nav bar inside.
class ShopPage extends StatefulWidget {
  const ShopPage({super.key});

  @override
  State<ShopPage> createState() => _ShopPageState();
}

class _ShopPageState extends State<ShopPage> {
  int _tab = 0;
  static const _tabs = ['Pip', 'Looks', 'Promises', 'Custom'];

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

  Future<void> _run(Future<void> Function() action, String done) async {
    try {
      await action();
      if (mounted) _toast(done);
    } catch (e) {
      if (mounted) {
        _toast(e is ApiException ? e.message : 'Something went wrong.');
      }
    }
  }

  Future<void> _buy(ShopItem item, {required String target, String payFrom = 'personal'}) {
    final done = target == 'partner'
        ? 'Sent to ${Couple.partnerName}.'
        : 'Bought ${item.title}.';
    return _run(() => eco.buy(item.key, target: target, payFrom: payFrom), done);
  }

  Future<void> _equip(ShopItem item) {
    final s = eco.summary;
    final isAcc = item.grant.startsWith('acc:');
    return _run(
      () => eco.equipPip(
        accessory: isAcc ? item.grant : s?.pipAccessory,
        habitat: isAcc ? s?.pipHabitat : item.grant,
      ),
      '${item.title} is on.',
    );
  }

  Future<void> _createCustom() async {
    final title = TextEditingController();
    final description = TextEditingController();
    final price = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New custom reward'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: title,
                autofocus: true,
                maxLength: 200,
                decoration: const InputDecoration(
                  hintText: 'What are you promising?',
                  counterText: '',
                ),
              ),
              TextField(
                controller: description,
                maxLength: 1000,
                maxLines: 3,
                decoration: const InputDecoration(
                  hintText: 'Details (optional)',
                  counterText: '',
                ),
              ),
              TextField(
                controller: price,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  hintText: 'Price (10 to ${eco.customMax})',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final p = int.tryParse(price.text.trim());
    if (title.text.trim().isEmpty || p == null) {
      _toast('Give the reward a title and a price.');
      return;
    }
    await _run(
      () => eco.createCustom(
        title.text.trim(),
        description.text.trim().isEmpty ? null : description.text.trim(),
        p,
      ),
      'Reward created. Your partner can buy it now.',
    );
  }

  Future<void> _confirmDeactivate(CustomReward reward) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove this reward?'),
        content: const Text('It disappears from the shop for both of you.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(() => eco.deactivateCustom(reward.id), 'Reward removed.');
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
            return ListView(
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
                        'Love Coins',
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
                  'Shop',
                  style: Nest.display(
                    32,
                    36,
                    FontWeight.w800,
                    color: colors.foreground,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  s == null
                      ? 'Loading your coins…'
                      : 'You have ${s.coinsYou} coins · house jar ${s.coinsHouse}',
                  style: Nest.ui(
                    15,
                    20,
                    FontWeight.w600,
                    color: colors.mutedForeground,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    for (var i = 0; i < _tabs.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => _tab = i),
                          behavior: HitTestBehavior.opaque,
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _tab == i
                                  ? colors.foreground
                                  : colors.muted,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              _tabs[i],
                              maxLines: 1,
                              style: Nest.ui(
                                14,
                                18,
                                FontWeight.w600,
                                color: _tab == i
                                    ? colors.background
                                    : colors.mutedForeground,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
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
                if (s == null)
                  Text(
                    'Loading…',
                    style: Nest.ui(
                      15,
                      20,
                      FontWeight.w500,
                      color: colors.mutedForeground,
                    ),
                  )
                else if (_tab == 3)
                  ..._customTab(s.coinsYou, colors)
                else
                  ..._itemsTab(s.coinsYou, s.coinsHouse, colors),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> _itemsTab(int coinsYou, int coinsHouse, FColors colors) {
    final category = switch (_tab) {
      0 => 'pip',
      1 => 'look',
      _ => 'promise',
    };
    final items = eco.byCategory(category);
    if (items.isEmpty) {
      return [
        Text(
          'Nothing here yet.',
          style: Nest.ui(
            15,
            21,
            FontWeight.w500,
            color: colors.mutedForeground,
          ),
        ),
      ];
    }
    return [
      for (final item in items) ...[
        _ItemCard(
          item: item,
          children: [
            if (category == 'pip' && item.owned)
              _pill(
                label: item.equipped ? 'Equipped' : 'Equip',
                onTap: item.equipped ? null : () => _equip(item),
                colors: colors,
              ),
            if (category == 'pip' && !item.owned) ...[
              _pill(
                label: 'Buy · ${item.price}',
                onTap: coinsYou >= item.price
                    ? () => _buy(item, target: 'house')
                    : null,
                colors: colors,
              ),
              _pill(
                label: 'From jar',
                onTap: coinsHouse >= item.price
                    ? () => _buy(item, target: 'house', payFrom: 'house')
                    : null,
                colors: colors,
              ),
            ],
            if (category == 'look' && item.owned)
              _pill(label: 'Owned', onTap: null, colors: colors),
            if (category == 'look' && !item.owned) ...[
              _pill(
                label: 'Buy · ${item.price}',
                onTap: coinsYou >= item.price
                    ? () => _buy(item, target: 'me')
                    : null,
                colors: colors,
              ),
              _pill(
                label: 'Gift to ${Couple.partnerName}',
                onTap: coinsYou >= item.price
                    ? () => _buy(item, target: 'partner')
                    : null,
                colors: colors,
              ),
            ],
            if (category == 'promise')
              _pill(
                label: 'Gift to ${Couple.partnerName} · ${item.price}',
                onTap: coinsYou >= item.price
                    ? () => _buy(item, target: 'partner')
                    : null,
                colors: colors,
              ),
          ],
        ),
      ],
    ];
  }

  List<Widget> _customTab(int coinsYou, FColors colors) {
    return [
      GestureDetector(
        onTap: _createCustom,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.foreground,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            'Create a custom reward',
            style: Nest.ui(15, 19, FontWeight.w700, color: colors.background),
          ),
        ),
      ),
      const SizedBox(height: 16),
      if (eco.custom.isEmpty)
        Text(
          'No custom rewards yet. Make one your partner can buy for you.',
          style: Nest.ui(
            15,
            21,
            FontWeight.w500,
            color: colors.mutedForeground,
          ),
        )
      else
        for (final reward in eco.custom) ...[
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
                        reward.title,
                        style: Nest.display(
                          19,
                          23,
                          FontWeight.w700,
                          color: colors.foreground,
                        ),
                      ),
                    ),
                    Text(
                      '${reward.price} coins',
                      style: Nest.ui(
                        14,
                        18,
                        FontWeight.w700,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
                if (reward.description != null &&
                    reward.description!.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    reward.description!,
                    style: Nest.ui(
                      14,
                      20,
                      FontWeight.w500,
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    if (reward.mine)
                      TextButton(
                        onPressed: () => _confirmDeactivate(reward),
                        child: const Text('Remove'),
                      )
                    else
                      _pill(
                        label: 'Gift · ${reward.price}',
                        onTap: coinsYou >= reward.price
                            ? () => _run(
                                () => eco.buyCustom(reward.id),
                                'Sent to ${Couple.partnerName}.',
                              )
                            : null,
                        colors: colors,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
    ];
  }

  Widget _pill({
    required String label,
    required VoidCallback? onTap,
    required FColors colors,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: onTap == null ? colors.muted : colors.foreground,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: Nest.ui(
            14,
            18,
            FontWeight.w700,
            color: onTap == null
                ? colors.mutedForeground
                : colors.background,
          ),
        ),
      ),
    );
  }
}

class _ItemCard extends StatelessWidget {
  final ShopItem item;
  final List<Widget> children;

  const _ItemCard({required this.item, required this.children});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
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
                  item.title,
                  style: Nest.display(
                    19,
                    23,
                    FontWeight.w700,
                    color: colors.foreground,
                  ),
                ),
              ),
              Text(
                '${item.price} coins',
                style: Nest.ui(
                  14,
                  18,
                  FontWeight.w700,
                  color: colors.mutedForeground,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            item.description,
            style: Nest.ui(
              14,
              20,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
          if (children.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: children),
          ],
        ],
      ),
    );
  }
}
