import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'economy.dart';
import 'pip_bird.dart';
import 'session.dart';
import 'shop_page.dart';
import 'theme.dart';

const _freezesMax = 2;

/// Pip, approved design 2026-12-15 (borrowings Pip page): hero bird, fed by
/// the two of you showing up, level and streak, and the streak-safety
/// rules. Level and mood are derived from real state (streak, today's
/// Spark, a note or drawing sent today); his name lives on this phone.
/// Pushed route, so no nav bar inside.
class PipPage extends StatefulWidget {
  const PipPage({super.key});

  @override
  State<PipPage> createState() => _PipPageState();
}

class _PipPageState extends State<PipPage> {
  static const _storage = FlutterSecureStorage();

  String _name = 'Pip';
  bool _fedSpark = false;
  bool _fedNote = false;
  bool _fedDrawing = false;
  StreakInfo? _streak;
  bool _busy = false;
  String? _error;

  /// Next freeze lands at this streak length.
  int get _nextFreezeAt => ((Couple.streak ~/ 7) + 1) * 7;

  /// The house level from Love Coins (both partners' combined XP); falls
  /// back to the streak-derived level when there is no server data yet.
  int get _level => eco.summary?.pip.level ?? (1 + (Couple.streak ~/ 7));

  PipMood get _mood {
    if (_fedSpark && _fedNote && _fedDrawing) return PipMood.full;
    if (_streak?.repairAvailableToday == true) return PipMood.hungry;
    return PipMood.happy;
  }

  /// Worn accessory from the house wardrobe (bought in the shop).
  PipAccessory get _accessory => switch (eco.summary?.pipAccessory) {
    'acc:scarf' => PipAccessory.scarf,
    'acc:hat' => PipAccessory.hat,
    'acc:glasses' => PipAccessory.glasses,
    'acc:backpack' => PipAccessory.backpack,
    'acc:crown' => PipAccessory.crown,
    _ => PipAccessory.none,
  };

  Color _habitatColor(FColors colors) => switch (eco.summary?.pipHabitat) {
    'hab:night' => Nest.n950,
    'hab:garden' => const Color(0xFFDDF5E8),
    'hab:sea' => const Color(0xFFE5EBFF),
    _ => colors.muted,
  };

  /// One line, always in step with his face.
  String get _statusLine => switch (_mood) {
    PipMood.full => 'Full belly, very pleased',
    PipMood.hungry => 'Hoping for a seed',
    _ => 'Happy to see you',
  };

  @override
  void initState() {
    super.initState();
    _loadName();
    if (api.configured) {
      _load();
      eco.addListener(_onEco);
      if (Couple.paired && !eco.ready) eco.refresh();
    }
  }

  @override
  void dispose() {
    eco.removeListener(_onEco);
    super.dispose();
  }

  void _onEco() {
    if (mounted) setState(() {});
  }

  /// Wardrobe sheet: equip anything the house owns, or go to the shop.
  Future<void> _openWardrobe() async {
    final colors = context.theme.colors;
    final owned = eco.ownedPipItems;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Pip\'s wardrobe'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (owned.isEmpty)
              const Text(
                'Nothing yet. Buy an accessory or a habitat in the shop, or '
                'ask your partner to gift you one.',
              )
            else
              for (final item in owned)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.title),
                  subtitle: Text(
                    item.equipped ? 'On now' : item.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Icon(
                    item.equipped
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    color: item.equipped
                        ? colors.foreground
                        : colors.mutedForeground,
                  ),
                  onTap: item.equipped
                      ? null
                      : () async {
                          final isAcc = item.grant.startsWith('acc:');
                          final s = eco.summary;
                          Navigator.of(context).pop();
                          try {
                            await eco.equipPip(
                              accessory: isAcc ? item.grant : s?.pipAccessory,
                              habitat: isAcc ? s?.pipHabitat : item.grant,
                            );
                          } catch (e) {
                            if (mounted) {
                              setState(
                                () => _error = e is ApiException
                                    ? e.message
                                    : 'Could not change that.',
                              );
                            }
                          }
                        },
                ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const ShopPage()));
            },
            child: const Text('Shop'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _loadName() async {
    try {
      final stored = await _storage.read(key: 'pip_name');
      if (stored != null && stored.trim().isNotEmpty && mounted) {
        setState(() => _name = stored);
      }
    } catch (_) {
      // Keep the default name.
    }
  }

  bool _isToday(DateTime? at) {
    if (at == null) return false;
    final now = DateTime.now();
    return at.year == now.year && at.month == now.month && at.day == now.day;
  }

  Future<void> _load() async {
    // Read everything first, then commit once: four separate setStates made
    // his mood hop through intermediate states while the page loaded.
    StreakInfo? streak;
    var fedSpark = false;
    var fedNote = false;
    var fedDrawing = false;
    try {
      streak = await api.streak();
    } catch (_) {
      // Streak display falls back to the last known /v1/me values.
    }
    try {
      final spark = await api.sparkToday();
      fedSpark = spark.myAnswer != null && spark.partnerAnswered;
    } catch (_) {
      // Not fed by the Spark yet.
    }
    try {
      final notes = await api.notes();
      fedNote = notes.any((n) => _isToday(n.createdAt));
    } catch (_) {
      // Same.
    }
    try {
      final drawings = await api.drawings();
      fedDrawing = drawings.any((d) => _isToday(d.createdAt));
    } catch (_) {
      // Same.
    }
    if (!mounted) return;
    setState(() {
      if (streak != null) _streak = streak;
      _fedSpark = fedSpark;
      _fedNote = fedNote;
      _fedDrawing = fedDrawing;
    });
  }

  Future<void> _repair() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final streak = await api.streakRepair();
      if (mounted) setState(() => _streak = streak);
      await Session.refresh();
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is ApiException ? e.message : 'Could not repair.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rename() async {
    final controller = TextEditingController(text: _name);
    final next = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('His name'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 20,
          decoration: const InputDecoration(hintText: 'Pip'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (next == null || next.isEmpty || !mounted) return;
    setState(() => _name = next);
    try {
      await _storage.write(key: 'pip_name', value: next);
    } catch (_) {
      // Applies for this session either way.
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final fedBy = [
      (
        'Daily Spark answered',
        '${Couple.selfName} + ${Couple.partnerName}',
        _fedSpark,
      ),
      ('A love note sent today', 'Either of you', _fedNote),
      ('A drawing sent today', 'Either of you', _fedDrawing),
    ];
    final fedCount = fedBy.where((f) => f.$3).length;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          children: [
            _backLink(context, colors),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: Text(
                    _name,
                    style: Nest.display(
                      40,
                      44,
                      FontWeight.w800,
                      color: colors.foreground,
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: _rename,
                  behavior: HitTestBehavior.opaque,
                  child: Text(
                    'Rename ›',
                    style: Nest.ui(
                      15,
                      20,
                      FontWeight.w600,
                      color: colors.mutedForeground,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              'Your bird. Fed by the two of you showing up.',
              style: Nest.ui(
                15,
                20,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              decoration: BoxDecoration(
                color: _habitatColor(colors),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                children: [
                  GestureDetector(
                    onTap: _openWardrobe,
                    behavior: HitTestBehavior.opaque,
                    child: PipBird(
                      size: 220,
                      mood: _mood,
                      accessory: _accessory,
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 320),
                        curve: Curves.easeOutCubic,
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: _mood == PipMood.hungry
                              ? Nest.partnerB(context)
                              : Nest.online(context),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 240),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, animation) =>
                              FadeTransition(
                                opacity: animation,
                                child: SlideTransition(
                                  position: Tween<Offset>(
                                    begin: const Offset(0, 0.3),
                                    end: Offset.zero,
                                  ).animate(animation),
                                  child: child,
                                ),
                              ),
                          child: Text(
                            _statusLine,
                            key: ValueKey(_statusLine),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Nest.ui(
                              16,
                              21,
                              FontWeight.w700,
                              color: colors.foreground,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Level $_level · ${Couple.streak} day streak',
                    style: Nest.ui(
                      15,
                      20,
                      FontWeight.w500,
                      color: colors.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Belly in three segments, one per way he gets fed. They
                  // fill in step with his face rather than jumping.
                  Row(
                    children: [
                      for (var i = 0; i < 3; i++) ...[
                        if (i > 0) const SizedBox(width: 6),
                        Expanded(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 340),
                            curve: Curves.easeOutCubic,
                            height: 8,
                            decoration: BoxDecoration(
                              color: i < fedCount
                                  ? colors.foreground
                                  : colors.background,
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                GestureDetector(
                  onTap: _openWardrobe,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: Text(
                      'Wardrobe ›',
                      style: Nest.ui(
                        14,
                        18,
                        FontWeight.w700,
                        color: colors.foreground,
                      ),
                    ),
                  ),
                ),
                Text(
                  '  ·  ',
                  style: Nest.ui(
                    14,
                    18,
                    FontWeight.w500,
                    color: colors.mutedForeground,
                  ),
                ),
                GestureDetector(
                  onTap: () => Navigator.of(
                    context,
                  ).push(MaterialPageRoute(builder: (_) => const ShopPage())),
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: Text(
                      'Shop ›',
                      style: Nest.ui(
                        14,
                        18,
                        FontWeight.w700,
                        color: colors.foreground,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Text(
              'Fed today by showing up',
              style: Nest.display(
                22,
                27,
                FontWeight.w700,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 8),
            for (final (label, who, fed) in fedBy) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeOutCubic,
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: fed ? colors.foreground : colors.muted,
                        shape: BoxShape.circle,
                      ),
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        child: Icon(
                          fed ? Icons.check : Icons.remove,
                          key: ValueKey(fed),
                          size: 17,
                          color: fed
                              ? colors.background
                              : colors.mutedForeground,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        label,
                        style: Nest.ui(
                          17,
                          22,
                          FontWeight.w500,
                          color: colors.foreground,
                        ),
                      ),
                    ),
                    Text(
                      who,
                      style: Nest.ui(
                        15,
                        20,
                        FontWeight.w500,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: colors.border),
            ],
            const SizedBox(height: 28),
            Text(
              'Streak safety',
              style: Nest.display(
                22,
                27,
                FontWeight.w700,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: colors.muted,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      for (var i = 0; i < _freezesMax; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 320),
                          curve: Curves.easeOutCubic,
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: i < Couple.freezes
                                ? Nest.streakColor(context)
                                : colors.background,
                            shape: BoxShape.circle,
                            border: Border.all(color: colors.border),
                          ),
                          child: TweenAnimationBuilder<Color?>(
                            tween: ColorTween(
                              end: i < Couple.freezes
                                  ? Nest.citronDeep
                                  : colors.mutedForeground,
                            ),
                            duration: const Duration(milliseconds: 320),
                            curve: Curves.easeOutCubic,
                            builder: (context, color, child) => Icon(
                              Icons.ac_unit,
                              size: 20,
                              color: color ?? colors.mutedForeground,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          '${Couple.freezes} of $_freezesMax freezes banked',
                          style: Nest.ui(
                            17,
                            22,
                            FontWeight.w700,
                            color: colors.foreground,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _rule(
                    colors,
                    'A freeze banks every 7 days together, up to $_freezesMax. '
                    'The next one lands at a $_nextFreezeAt day streak.',
                  ),
                  _rule(
                    colors,
                    'Miss a day and $_name auto-uses a freeze. He goes sleepy '
                    'by the door and the streak holds.',
                  ),
                  _rule(
                    colors,
                    'No freeze left? Repair it the next day: answer the Daily '
                    'Spark and do one shared thing together.',
                    last: _streak?.repairAvailableToday != true,
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        _error!,
                        style: Nest.ui(
                          14,
                          19,
                          FontWeight.w500,
                          color: colors.destructive,
                        ),
                      ),
                    ),
                  if (_streak?.repairAvailableToday == true) ...[
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _busy ? null : _repair,
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.foreground,
                        foregroundColor: colors.background,
                        minimumSize: const Size.fromHeight(52),
                        shape: const StadiumBorder(),
                      ),
                      child: Text(
                        _busy ? 'Repairing…' : 'Repair the streak',
                        style: Nest.ui(16, 20, FontWeight.w700),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 24),
            Text(
              '$_name lives on your widget. Miss a day and he waits by the '
              'door, he never starves. No guilt here, just a bird who is '
              'glad when you show up.',
              style: Nest.ui(
                15,
                21,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _rule(FColors colors, String text, {bool last = false}) {
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 10),
      child: Text(
        text,
        style: Nest.ui(15, 21, FontWeight.w500, color: colors.mutedForeground),
      ),
    );
  }
}

Widget _backLink(BuildContext context, FColors colors) {
  return Semantics(
    button: true,
    label: 'Back to Profile',
    child: GestureDetector(
      onTap: () => Navigator.of(context).pop(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.chevron_left, size: 20, color: colors.mutedForeground),
          Text(
            'Profile',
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
  );
}
