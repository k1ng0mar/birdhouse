import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'demo_data.dart';
import 'pip_bird.dart';
import 'theme.dart';

// Values Demo does not carry yet. Level 6 matches the Profile row.
const _level = 6;
const _freezesBanked = 1;
const _freezesMax = 2;
const _nextFreezeAt = ((Demo.streak ~/ 7) + 1) * 7;

/// Pip, approved design 2026-12-15 (borrowings Pip page): hero bird, fed by
/// the two of them showing up, full belly, level and streak, a seed to feed
/// him, and the streak-safety rules. Pushed route, so no nav bar inside.
/// shortcut: name, mood, feeding and freezes are local-only until the Rust
/// backend owns streak/Pip state; wire name + freeze bank to it then.
class PipPage extends StatefulWidget {
  const PipPage({super.key});

  @override
  State<PipPage> createState() => _PipPageState();
}

class _PipPageState extends State<PipPage> {
  final _nameController = TextEditingController(text: 'Pip');
  PipMood _mood = PipMood.happy;
  // Crown from level 5 up; he is level 6.
  PipAccessory _accessory = _level >= 5
      ? PipAccessory.crown
      : PipAccessory.none;
  PipAnimation? _animation; // null: the mood picks the loop
  bool _fed = false;
  Timer? _settle;

  String get _name {
    final trimmed = _nameController.text.trim();
    return trimmed.isEmpty ? 'Pip' : trimmed;
  }

  String get _statusLine => switch (_mood) {
    PipMood.hungry => 'Hoping for a seed',
    PipMood.sleepy => 'Sleepy by the door',
    PipMood.sad => 'Waiting by the door',
    PipMood.sick => 'Resting up, ice pack on',
    PipMood.levelUp => 'Level $_level, crown and all',
    _ => _fed ? 'Full belly, very pleased' : 'Full belly',
  };

  @override
  void dispose() {
    _settle?.cancel();
    _nameController.dispose();
    super.dispose();
  }

  void _feed() {
    _settle?.cancel();
    setState(() {
      _fed = true;
      _mood = PipMood.excited;
    });
    // Chirp, then settle into full.
    _settle = Timer(const Duration(milliseconds: 2400), () {
      if (mounted && _mood == PipMood.excited) {
        setState(() => _mood = PipMood.full);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final fedBy = [
      ('Daily Spark answered', '${Demo.selfName} + ${Demo.partnerName}'),
      ('A doodle sent', Demo.partnerName),
      ('One game finished', 'Either of you'),
    ];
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
                Text(
                  'Rename ›',
                  style: Nest.ui(
                    15,
                    20,
                    FontWeight.w600,
                    color: colors.mutedForeground,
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
                color: colors.muted,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                children: [
                  PipBird(
                    size: 220,
                    mood: _mood,
                    accessory: _accessory,
                    animation: _animation,
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: Nest.online(context),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _statusLine,
                        style: Nest.ui(
                          16,
                          21,
                          FontWeight.w700,
                          color: colors.foreground,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Level $_level · ${Demo.streak} day streak',
                    style: Nest.ui(
                      15,
                      20,
                      FontWeight.w500,
                      color: colors.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Belly in three segments, one per way he gets fed.
                  Row(
                    children: [
                      for (var i = 0; i < fedBy.length; i++) ...[
                        if (i > 0) const SizedBox(width: 6),
                        Expanded(
                          child: Container(
                            height: 8,
                            decoration: BoxDecoration(
                              color: colors.foreground,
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
            const SizedBox(height: 16),
            // Mood, accessory and motion previews until real state
            // drives them. Sick and sad are visual states only; he
            // never starves and nothing here punishes a missed day.
            _previewRow<PipMood>(
              colors,
              label: 'Mood',
              values: PipMood.values,
              selected: _mood,
              labelOf: (mood) => mood.label,
              onPick: (mood) {
                _settle?.cancel();
                setState(() => _mood = mood);
              },
            ),
            const SizedBox(height: 14),
            _previewRow<PipAccessory>(
              colors,
              label: 'Accessory',
              values: PipAccessory.values,
              selected: _accessory,
              labelOf: (accessory) => accessory.label,
              onPick: (accessory) => setState(() => _accessory = accessory),
            ),
            const SizedBox(height: 14),
            _previewRow<PipAnimation?>(
              colors,
              label: 'Motion',
              values: const [null, ...PipAnimation.values],
              selected: _animation,
              labelOf: (animation) => animation?.label ?? 'Auto',
              onPick: (animation) => setState(() => _animation = animation),
            ),
            const SizedBox(height: 28),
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
            for (final (label, who) in fedBy) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: colors.foreground,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.check,
                        size: 17,
                        color: colors.background,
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
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _feed,
              style: FilledButton.styleFrom(
                backgroundColor: colors.foreground,
                foregroundColor: colors.background,
                minimumSize: const Size.fromHeight(56),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
                textStyle: Nest.ui(17, 22, FontWeight.w700),
              ),
              child: Text('Feed $_name a seed'),
            ),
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
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: i < _freezesBanked
                                ? Nest.streakColor(context)
                                : colors.background,
                            shape: BoxShape.circle,
                            border: Border.all(color: colors.border),
                          ),
                          child: Icon(
                            Icons.ac_unit,
                            size: 20,
                            color: i < _freezesBanked
                                ? Nest.citronDeep
                                : colors.mutedForeground,
                          ),
                        ),
                      ],
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          '$_freezesBanked of $_freezesMax freezes banked',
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
                    last: true,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 28),
            Text(
              'His name',
              style: Nest.display(
                22,
                27,
                FontWeight.w700,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nameController,
              maxLength: 20,
              onChanged: (_) => setState(() {}),
              style: Nest.ui(17, 23, FontWeight.w500, color: colors.foreground),
              decoration: InputDecoration(
                hintText: 'Pip',
                counterText: '',
                filled: true,
                fillColor: colors.muted,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 16,
                ),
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

  Widget _previewRow<T>(
    FColors colors, {
    required String label,
    required List<T> values,
    required T selected,
    required String Function(T) labelOf,
    required ValueChanged<T> onPick,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: Nest.ui(
            13,
            17,
            FontWeight.w700,
            color: colors.mutedForeground,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final value in values)
              GestureDetector(
                onTap: () => onPick(value),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: selected == value ? colors.foreground : colors.muted,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    labelOf(value),
                    style: Nest.ui(
                      14,
                      18,
                      FontWeight.w600,
                      color: selected == value
                          ? colors.background
                          : colors.mutedForeground,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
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
