import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';
import 'package:path_provider/path_provider.dart';

import 'api_client.dart';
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
    if (mounted) setState(() => _loaded = true);
  }

  /// One card-colour chip. Paid looks show a lock until owned; tapping a
  /// locked one opens the shop.
  Widget _bgChip({
    required BirdhouseWidgetKind kind,
    required String label,
    required int value,
    required FColors colors,
    required bool owned,
  }) {
    final selected = (_bg[kind] ?? 0) == value;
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
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? colors.foreground : colors.background,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!owned)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Icon(
                  Icons.lock_outline,
                  size: 12,
                  color: selected ? colors.background : colors.mutedForeground,
                ),
              ),
            Text(
              label,
              style: Nest.ui(
                12,
                16,
                FontWeight.w600,
                color: selected ? colors.background : colors.mutedForeground,
              ),
            ),
          ],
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

  Color _bgColor(BuildContext context, int index) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return switch (index) {
      1 => Nest.n0,
      2 => Nest.n900,
      3 => Nest.citron,
      4 => Nest.cobalt,
      5 => Nest.tangerineBase,
      6 => Nest.n950,
      7 => Nest.cobaltDeep,
      8 => Nest.tangerineDeep,
      9 => Nest.citronDeep,
      _ => dark ? Nest.n900 : Nest.n50,
    };
  }

  Color _fgColor(BuildContext context, int index) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return switch (index) {
      // Matches WidgetData.fg in WidgetCommon.kt: paper text on Ink, Cobalt,
      // and the four deep paid looks; ink on the light brand cards.
      2 || 4 || 6 || 7 || 8 || 9 => Nest.n0,
      1 || 3 || 5 => Nest.n900,
      _ => dark ? Nest.n50 : Nest.n900,
    };
  }

  String _preview(BirdhouseWidgetKind kind) => switch (kind) {
    BirdhouseWidgetKind.daysTogether => '${Couple.daysTogether} days',
    BirdhouseWidgetKind.usStreak => '${Couple.streak} day streak',
    BirdhouseWidgetKind.loveNote => 'your latest note',
    BirdhouseWidgetKind.canvas => 'latest drawing',
    BirdhouseWidgetKind.dailySpark => 'today\'s question',
    BirdhouseWidgetKind.mega => '${Couple.daysTogether} days + note',
    BirdhouseWidgetKind.plansCountdown => 'next plan',
    BirdhouseWidgetKind.liveDistance => 'km apart',
    BirdhouseWidgetKind.memories => 'latest memory',
    BirdhouseWidgetKind.daysCompact => '${Couple.daysTogether}',
  };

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
                          Container(
                            width: 96,
                            height: 96,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: _bgColor(context, _bg[kind] ?? 0),
                              borderRadius: BorderRadius.circular(22),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              _preview(kind),
                              textAlign: TextAlign.center,
                              style: Nest.display(
                                16,
                                20,
                                FontWeight.w700,
                                color: _fgColor(context, _bg[kind] ?? 0),
                              ),
                            ),
                          ),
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
