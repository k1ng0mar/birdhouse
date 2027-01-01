import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';
import 'package:path_provider/path_provider.dart';

import 'api_client.dart';
import 'format.dart';
import 'session.dart';
import 'economy.dart';
import 'shop_page.dart';
import 'theme.dart';
import 'feel.dart';
import 'widget_bridge.dart';

/// Widget Studio: every widget with a live preview from the couple's own
/// data, a card colour (or a photo background) per widget, and an "Add to
/// home screen" button. Styles live in the widget prefs the Glance widgets
/// read (`bh_style_<kind>_bg` / `_photo`). No custom fonts: Glance widgets
/// cannot load them.
class WidgetStudioPage extends StatefulWidget {
  const WidgetStudioPage({super.key});

  @override
  State<WidgetStudioPage> createState() => _WidgetStudioPageState();
}

class _WidgetStudioPageState extends State<WidgetStudioPage> {
  final Map<BirdhouseWidgetKind, int> _bg = {};
  final Map<BirdhouseWidgetKind, String> _photo = {};
  bool _loaded = false;
  String? _notice;

  // Last published widget snapshot, read back so the studio previews show
  // the couple's real note, Spark, plan and memory rather than placeholders.
  String _pNote = '';
  String _pSparkStatus = '';
  String _pSparkState = '';
  String _pPlan = '';
  String _pMemory = '';
  double _pDistance = -1;
  bool _pHideText = false;

  bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    _load();
    if (api.configured) {
      eco.addListener(_onEco);
      if (Couple.paired && !eco.ready) eco.refresh();
    }
  }

  void _onEco() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    if (api.configured) eco.removeListener(_onEco);
    super.dispose();
  }

  Future<T?> _pref<T>(String key) async {
    try {
      return await HomeWidget.getWidgetData<T>(key);
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    for (final kind in BirdhouseWidgetKind.values) {
      _bg[kind] = 0;
      _photo[kind] = '';
      if (!_android) continue;
      try {
        final bg = await HomeWidget.getWidgetData<int>(
          'bh_style_${kind.target}_bg',
        );
        final photo = await HomeWidget.getWidgetData<String>(
          'bh_style_${kind.target}_photo',
        );
        _bg[kind] = bg ?? 0;
        _photo[kind] = photo ?? '';
      } catch (_) {
        // Keep the defaults.
      }
    }
    if (_android) {
      _pNote = await _pref<String>('bh_note_text') ?? '';
      _pSparkStatus = await _pref<String>('bh_spark_status') ?? '';
      _pSparkState = await _pref<String>('bh_spark_state') ?? '';
      _pPlan = await _pref<String>('bh_next_plan_title') ?? '';
      _pMemory = await _pref<String>('bh_memory_title') ?? '';
      _pDistance = await _pref<double>('bh_distance_km') ?? -1;
      _pHideText = await _pref<bool>('bh_hide_text') ?? false;
    }
    if (mounted) setState(() => _loaded = true);
  }

  /// One card-colour chip drawn in the colour it applies. Paid looks show a
  /// lock until owned; tapping a locked one opens the shop.
  Widget _bgChip({
    required BirdhouseWidgetKind kind,
    required String label,
    required int value,
    required FColors colors,
    required bool owned,
  }) {
    final selected = (_bg[kind] ?? 0) == value;
    final bg = _cardBg(kind, value);
    final fg = _fgColor(kind, value);
    return GestureDetector(
      onTap: owned
          ? () => _setBg(kind, value)
          : () {
              setState(
                () => _notice =
                    '$label is a shop look. Buy it, or have your partner gift it to you.',
              );
              Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const ShopPage()));
            },
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? colors.foreground : const Color(0x00000000),
            width: 1.5,
          ),
        ),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!owned)
                Padding(
                  padding: const EdgeInsets.only(right: 3),
                  child: Icon(
                    Icons.lock_outline,
                    size: 11,
                    color: fg.withValues(alpha: 0.75),
                  ),
                ),
              Text(
                label,
                style: Nest.ui(12, 16, FontWeight.w600, color: fg),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _setBg(BirdhouseWidgetKind kind, int value) async {
    setState(() => _bg[kind] = value);
    await WidgetBridge.saveStyle(
      kind,
      background: value,
      photoPath: _photo[kind],
    );
  }

  Future<void> _pickPhoto(BirdhouseWidgetKind kind) async {
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (file == null) return;
      final dir = await getApplicationSupportDirectory();
      final saved = File('${dir.path}/widget_style_${kind.target}.jpg');
      await saved.writeAsBytes(await file.readAsBytes(), flush: true);
      if (!mounted) return;
      setState(() => _photo[kind] = saved.path);
      await WidgetBridge.saveStyle(
        kind,
        background: _bg[kind] ?? 0,
        photoPath: saved.path,
      );
    } catch (_) {
      if (mounted) setState(() => _notice = 'Could not save that photo.');
    }
  }

  Future<void> _clearPhoto(BirdhouseWidgetKind kind) async {
    setState(() => _photo[kind] = '');
    await WidgetBridge.saveStyle(
      kind,
      background: _bg[kind] ?? 0,
      photoPath: '',
    );
  }

  Future<void> _add(BirdhouseWidgetKind kind) async {
    if (!_android) {
      setState(() => _notice = 'Home-screen widgets are Android only for now.');
      return;
    }
    final ok = await WidgetBridge.requestPin(kind);
    if (mounted) {
      setState(
        () => _notice = ok
            ? '${kind.label} added to your home screen.'
            : 'Your launcher does not support adding widgets from inside an app. '
                  'Add ${kind.label} from the home screen instead.',
      );
    }
  }

  Color _bgColor(int index) => switch (index) {
    1 => Nest.n0,
    2 => Nest.n900,
    3 => Nest.citron,
    4 => Nest.cobalt,
    5 => Nest.tangerineBase,
    6 => Nest.n950,
    7 => Nest.cobaltDeep,
    8 => Nest.tangerineDeep,
    9 => Nest.citronDeep,
    _ => Nest.n50,
  };

  /// The card colour a widget uses when no Widget Studio style is set.
  Color _defaultBg(BirdhouseWidgetKind kind) => switch (kind) {
    BirdhouseWidgetKind.usStreak => Nest.citron,
    BirdhouseWidgetKind.loveNote => Nest.tangerineBase,
    BirdhouseWidgetKind.dailySpark => Nest.cobalt,
    _ => Nest.n0,
  };

  Color _defaultFg(BirdhouseWidgetKind kind) =>
      kind == BirdhouseWidgetKind.dailySpark ? Nest.n0 : Nest.n900;

  Color _cardBg(BirdhouseWidgetKind kind, int index) =>
      index == 0 ? _defaultBg(kind) : _bgColor(index);

  /// Matches WidgetData.fg in WidgetCommon.kt: paper text on Ink, Cobalt
  /// and the four deep paid looks; ink on the light brand cards; paper on
  /// any photo background (over the dark scrim).
  Color _fgColor(BirdhouseWidgetKind kind, int index, {bool photo = false}) {
    if (photo) return Nest.n0;
    if (index == 0) return _defaultFg(kind);
    return switch (index) {
      2 || 4 || 6 || 7 || 8 || 9 => Nest.n0,
      _ => Nest.n900,
    };
  }

  String get _noteLine => _pHideText
      ? '${Couple.partnerName} left you a note.'
      : _pNote.isNotEmpty
      ? _pNote
      : 'your latest note';

  String get _sparkLine => _pHideText
      ? 'Today\'s Spark is waiting.'
      : _pSparkStatus.isNotEmpty
      ? _pSparkStatus
      : 'Not answered yet.';

  Widget _miniBar(double fraction, Color fg) {
    final f = fraction.clamp(0.0, 1.0).toDouble();
    return SizedBox(
      height: 3,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: fg.withValues(alpha: 0.16)),
            if (f > 0)
              Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: f,
                  heightFactor: 1,
                  child: ColoredBox(color: fg),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _miniDot(Color color, double size) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );

  Text _mini(
    String text,
    Color color,
    double size, {
    FontWeight weight = FontWeight.w600,
    int? maxLines,
    bool display = false,
  }) => Text(
    text,
    maxLines: maxLines,
    overflow: maxLines == null ? null : TextOverflow.ellipsis,
    style: display
        ? Nest.display(size, size * 1.15, weight, color: color)
        : Nest.ui(size, size * 1.25, weight, color: color),
  );

  /// A miniature of the real widget, drawn with the couple's own numbers.
  Widget _previewContent(
    BirdhouseWidgetKind kind,
    Color bg,
    Color fg,
    bool photo,
  ) {
    final dim = fg.withValues(alpha: 0.68);
    final mid = fg.withValues(alpha: 0.82);
    final days = Couple.daysTogether;
    final streak = Couple.streak;
    switch (kind) {
      case BirdhouseWidgetKind.daysTogether:
        final goal = _dayGoal(days);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _mini(
              '${Couple.selfName} + ${Couple.partnerName}',
              dim,
              7,
              weight: FontWeight.w700,
              maxLines: 1,
            ),
            const Spacer(),
            _mini('$days', fg, 26, weight: FontWeight.w800, display: true),
            _mini('days together', mid, 7),
            const SizedBox(height: 4),
            _miniBar(goal.progress, fg),
            const SizedBox(height: 2),
            _mini(goal.label, dim, 7, maxLines: 1),
          ],
        );
      case BirdhouseWidgetKind.usStreak:
        final goal = _streakGoal(streak);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _mini(
              'US STREAK',
              dim,
              7,
              weight: FontWeight.w700,
              maxLines: 1,
            ),
            const Spacer(),
            _mini('$streak', fg, 26, weight: FontWeight.w800, display: true),
            _mini('days in a row', mid, 7),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(child: _miniBar(goal.progress, fg)),
                const SizedBox(width: 4),
                _mini(goal.label, dim, 6, maxLines: 1),
              ],
            ),
          ],
        );
      case BirdhouseWidgetKind.loveNote:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _mini(
              'NOTE FROM ${Couple.partnerName}'.toUpperCase(),
              dim,
              7,
              weight: FontWeight.w700,
              maxLines: 1,
            ),
            const Spacer(),
            _mini(
              _noteLine,
              fg,
              12,
              weight: FontWeight.w700,
              maxLines: 3,
              display: true,
            ),
          ],
        );
      case BirdhouseWidgetKind.canvas:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _mini(
              '${Couple.partnerName} DREW'.toUpperCase(),
              dim,
              7,
              weight: FontWeight.w700,
              maxLines: 1,
            ),
            const Spacer(),
            _mini(
              'latest drawing',
              fg,
              11,
              weight: FontWeight.w700,
              maxLines: 2,
              display: true,
            ),
          ],
        );
      case BirdhouseWidgetKind.dailySpark:
        final pillText = photo ? Nest.n900 : bg;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: _mini(
                    'DAILY SPARK',
                    fg.withValues(alpha: 0.8),
                    7,
                    weight: FontWeight.w700,
                    maxLines: 1,
                  ),
                ),
                _miniDot(
                  fg.withValues(
                    alpha: _pSparkState == 'waiting' || _pSparkState == 'both'
                        ? 1.0
                        : 0.28,
                  ),
                  4,
                ),
                const SizedBox(width: 2),
                _miniDot(
                  fg.withValues(
                    alpha: _pSparkState == 'yours' || _pSparkState == 'both'
                        ? 1.0
                        : 0.28,
                  ),
                  4,
                ),
              ],
            ),
            const Spacer(),
            _mini(
              "today's question",
              fg,
              11,
              weight: FontWeight.w700,
              maxLines: 2,
              display: true,
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: fg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: _mini(
                  _sparkLine,
                  pillText,
                  6,
                  weight: FontWeight.w700,
                  maxLines: 1,
                ),
              ),
            ),
          ],
        );
      case BirdhouseWidgetKind.mega:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _mini(
              '${Couple.selfName} + ${Couple.partnerName}',
              dim,
              7,
              weight: FontWeight.w700,
              maxLines: 1,
            ),
            const Spacer(),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: _mini(
                    '$days days',
                    fg,
                    15,
                    weight: FontWeight.w800,
                    maxLines: 1,
                    display: true,
                  ),
                ),
                const SizedBox(width: 3),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Nest.citron,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: _mini(
                    '$streak',
                    Nest.n900,
                    7,
                    weight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            _mini(
              _noteLine,
              fg,
              9,
              weight: FontWeight.w700,
              maxLines: 2,
            ),
          ],
        );
      case BirdhouseWidgetKind.plansCountdown:
        final hasPlan = _pPlan.isNotEmpty;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _mini(
              'NEXT PLAN',
              dim,
              7,
              weight: FontWeight.w700,
              maxLines: 1,
            ),
            const Spacer(),
            _mini(
              hasPlan ? _pPlan : 'No plan yet',
              fg,
              11,
              weight: FontWeight.w700,
              maxLines: 3,
              display: true,
            ),
            const SizedBox(height: 3),
            _mini(
              hasPlan ? 'coming up' : 'tap to add one',
              mid,
              7,
              maxLines: 1,
            ),
          ],
        );
      case BirdhouseWidgetKind.liveDistance:
        final sharing = _pDistance >= 0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _mini(
              Couple.partnerName.toUpperCase(),
              dim,
              7,
              weight: FontWeight.w700,
              maxLines: 1,
            ),
            const Spacer(),
            Row(
              children: [
                _miniDot(Nest.cobalt, 5),
                const SizedBox(width: 3),
                Expanded(
                  child: Container(
                    height: 1.5,
                    color: fg.withValues(alpha: 0.24),
                  ),
                ),
                const SizedBox(width: 3),
                _miniDot(Nest.tangerineBase, 5),
              ],
            ),
            const SizedBox(height: 4),
            _mini(
              sharing ? formatNumber(_pDistance.round()) : 'Off',
              fg,
              20,
              weight: FontWeight.w800,
              display: true,
            ),
            _mini(
              sharing ? 'km apart' : 'sharing is off',
              mid,
              7,
              maxLines: 1,
            ),
          ],
        );
      case BirdhouseWidgetKind.memories:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _mini(
              'LATEST MEMORY',
              dim,
              7,
              weight: FontWeight.w700,
              maxLines: 1,
            ),
            const Spacer(),
            _mini(
              _pHideText
                  ? 'A memory is saved.'
                  : _pMemory.isNotEmpty
                  ? _pMemory
                  : 'No memory yet',
              fg,
              11,
              weight: FontWeight.w700,
              maxLines: 3,
              display: true,
            ),
          ],
        );
      case BirdhouseWidgetKind.daysCompact:
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _mini('$days', fg, 24, weight: FontWeight.w800, display: true),
              _mini('days', mid, 7, weight: FontWeight.w700),
            ],
          ),
        );
    }
  }

  Widget _previewCard(BirdhouseWidgetKind kind) {
    final index = _bg[kind] ?? 0;
    final photo = _photo[kind] ?? '';
    final hasPhoto = photo.isNotEmpty && File(photo).existsSync();
    final bg = _cardBg(kind, index);
    final fg = _fgColor(kind, index, photo: hasPhoto);
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: SizedBox(
        width: 96,
        height: 96,
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              color: bg,
            ),
            if (hasPhoto) ...[
              Image.file(
                File(photo),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
              const ColoredBox(color: Color(0x990C0C0E)),
            ],
            Padding(
              padding: const EdgeInsets.all(10),
              child: _previewContent(kind, bg, fg, hasPhoto),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: ListView(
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
            const SizedBox(height: 14),
            Text(
              'Widget Studio',
              style: Nest.display(
                32,
                36,
                FontWeight.w800,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Pick a card colour or a photo background, then add the widget '
              'to your home screen.',
              style: Nest.ui(
                15,
                21,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
            if (_notice != null) ...[
              const SizedBox(height: 12),
              Text(
                _notice!,
                style: Nest.ui(
                  14,
                  19,
                  FontWeight.w600,
                  color: colors.foreground,
                ),
              ),
            ],
            const SizedBox(height: 18),
            if (!_loaded)
              Text(
                'Loading…',
                style: Nest.ui(
                  15,
                  20,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              )
            else
              for (final kind in BirdhouseWidgetKind.values) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 14),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: colors.muted,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          _previewCard(kind),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  kind.label,
                                  style: Nest.display(
                                    19,
                                    23,
                                    FontWeight.w700,
                                    color: colors.foreground,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    for (final entry
                                        in widgetBackgrounds.entries)
                                      _bgChip(
                                        kind: kind,
                                        label: entry.key,
                                        value: entry.value,
                                        colors: colors,
                                        owned: true,
                                      ),
                                    for (final entry in paidWidgetLooks.entries)
                                      _bgChip(
                                        kind: kind,
                                        label: entry.key,
                                        value: entry.value,
                                        colors: colors,
                                        owned: eco.ownedLooks.contains(
                                          paidLookGrants[entry.value],
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          _StudioButton(
                            icon: Icons.photo_outlined,
                            label: (_photo[kind] ?? '').isEmpty
                                ? 'Photo background'
                                : 'Change photo',
                            onTap: () => _pickPhoto(kind),
                          ),
                          if ((_photo[kind] ?? '').isNotEmpty)
                            _StudioButton(
                              label: 'Remove',
                              onTap: () => _clearPhoto(kind),
                            ),
                          const Spacer(),
                          _StudioButton(
                            label: 'Add',
                            filled: true,
                            onTap: () => _add(kind),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
          ],
        ),
      ),
    );
  }
}

/// A small button in Widget Studio, drawn in the house style instead of
/// a Material text or filled button.
class _StudioButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool filled;
  final VoidCallback onTap;
  const _StudioButton({
    required this.label,
    required this.onTap,
    this.icon,
    this.filled = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return GestureDetector(
      onTap: () {
        Feel.play(Sfx.tap);
        onTap();
      },
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 18, color: colors.foreground),
              const SizedBox(width: 6),
            ],
            Container(
              padding: filled
                  ? const EdgeInsets.symmetric(horizontal: 16, vertical: 8)
                  : EdgeInsets.zero,
              decoration: filled
                  ? BoxDecoration(
                      color: colors.foreground,
                      borderRadius: BorderRadius.circular(999),
                    )
                  : null,
              child: Text(
                label,
                style: Nest.ui(
                  14,
                  18,
                  FontWeight.w700,
                  color: filled ? colors.background : colors.foreground,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One step on a count or streak goal, mirroring WidgetCommon.kt's helpers.
class _Goal {
  final String label;
  final double progress;
  const _Goal(this.label, this.progress);
}

_Goal _dayGoal(int days) {
  const milestones = [7, 30, 50, 100, 200, 365, 500, 730, 1000];
  if (days <= 0) return const _Goal('', 0.0);
  if (milestones.contains(days)) return _Goal('$days days together!', 1.0);
  final int next;
  final int prev;
  if (days > milestones.last) {
    next = (days ~/ 365 + 1) * 365;
    prev = next - 365;
  } else {
    next = milestones.firstWhere((m) => m > days);
    prev = milestones.lastWhere((m) => m < next, orElse: () => 0);
  }
  final progress = ((days - prev) / (next - prev)).clamp(0.0, 1.0).toDouble();
  return _Goal('${next - days} days to $next', progress);
}

_Goal _streakGoal(int days) {
  const milestones = [3, 7, 14, 30, 60, 100, 200, 365, 500, 730, 1000];
  final d = days < 0 ? 0 : days;
  if (d > 0 && milestones.contains(d)) return _Goal('$d in a row!', 1.0);
  final int next;
  final int prev;
  if (d < milestones.last) {
    next = milestones.firstWhere((m) => m > d);
    prev = milestones.lastWhere((m) => m < next, orElse: () => 0);
  } else {
    next = (d ~/ 365 + 1) * 365;
    prev = next - 365;
  }
  final progress = d == 0
      ? 0.0
      : ((d - prev) / (next - prev)).clamp(0.0, 1.0).toDouble();
  return _Goal('to $next days', progress);
}
