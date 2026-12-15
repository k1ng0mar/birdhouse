import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';
import 'package:home_widget/home_widget.dart';

import 'demo_data.dart';
import 'pip_page.dart';
import 'theme.dart';

// Values Demo does not carry yet.
const _pipStatus = 'Level 6 · full belly';
const _language = 'English';

/// Profile, approved design 2026-12-15: the couple, partner card, settings
/// rows, unlink and delete separated at the bottom. Colour means a person:
/// cobalt is you, tangerine is your partner.
/// shortcut: toggles and row destinations are local-only until settings and
/// the backend land; the widget count is already real on Android.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> with WidgetsBindingObserver {
  bool _notifications = true;
  bool _locationSharing = true;

  /// Installed home-screen widgets, null while loading or unavailable
  /// (off Android, or the platform call failed) and shown as a dash.
  int? _widgetCount;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadWidgetCount();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Pick up widgets added or removed on the home screen meanwhile.
    if (state == AppLifecycleState.resumed) _loadWidgetCount();
  }

  Future<void> _loadWidgetCount() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final widgets = await HomeWidget.getInstalledWidgets();
      if (mounted) setState(() => _widgetCount = widgets.length);
    } catch (_) {
      // Keep the last known count; the dash covers never-loaded.
    }
  }

  Future<void> _confirm({
    required String title,
    required String body,
    required String action,
  }) async {
    final colors = context.theme.colors;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            // shortcut: confirm only closes for now, wire the real
            // unlink/delete to the backend when it lands.
            onPressed: () => Navigator.of(context).pop(),
            style: FilledButton.styleFrom(
              backgroundColor: colors.destructive,
              foregroundColor: colors.destructiveForeground,
            ),
            child: Text(action),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
      children: [
        Text(
          'Profile',
          style: Nest.display(
            40,
            44,
            FontWeight.w800,
            color: colors.foreground,
          ),
        ),
        const SizedBox(height: 28),
        Row(
          children: [
            SizedBox(
              width: 122,
              height: 72,
              child: Stack(
                children: [
                  _Avatar(
                    initial: Demo.selfName[0],
                    color: Nest.partnerA(context),
                    textColor: Nest.n0,
                    size: 72,
                  ),
                  Positioned(
                    left: 50,
                    child: _Avatar(
                      initial: Demo.partnerName[0],
                      color: Nest.partnerB(context),
                      textColor: Nest.n900,
                      size: 72,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${Demo.selfName} + ${Demo.partnerName}',
                    style: Nest.display(
                      28,
                      34,
                      FontWeight.w700,
                      color: colors.foreground,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Together since ${Demo.togetherSince} · '
                    '${Demo.daysTogether} days',
                    style: Nest.ui(
                      15,
                      20,
                      FontWeight.w400,
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: colors.muted,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            children: [
              _Avatar(
                initial: Demo.partnerName[0],
                color: Nest.partnerB(context),
                textColor: Nest.n900,
                size: 56,
                ring: false,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      Demo.partnerName,
                      style: Nest.ui(
                        19,
                        24,
                        FontWeight.w700,
                        color: colors.foreground,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${Demo.partnerCity} · online now · '
                      '${Demo.distanceKm} km away',
                      style: Nest.ui(
                        15,
                        20,
                        FontWeight.w400,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: colors.foreground),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _Row(
          label: 'Your name and colour',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: Nest.partnerA(context),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              _Value(Demo.selfName),
              const _Chevron(),
            ],
          ),
        ),
        _Row(
          label: 'Pip',
          onTap: () =>
              Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const PipPage())),
          trailing: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [_Value(_pipStatus), _Chevron()],
          ),
        ),
        _Row(
          label: 'Widgets',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _Value(_widgetCount == null ? '—' : '$_widgetCount active'),
              const _Chevron(),
            ],
          ),
        ),
        const _Row(
          label: 'Anniversary',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [_Value(Demo.togetherSince), _Chevron()],
          ),
        ),
        _Row(
          label: 'Notifications',
          trailing: _Toggle(
            value: _notifications,
            onChanged: (value) => setState(() => _notifications = value),
          ),
        ),
        _Row(
          label: 'Location sharing',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Only ${Demo.partnerName} sees it',
                style: Nest.ui(
                  16,
                  21,
                  FontWeight.w400,
                  color: colors.mutedForeground,
                ),
              ),
              const SizedBox(width: 14),
              _Toggle(
                value: _locationSharing,
                onChanged: (value) => setState(() => _locationSharing = value),
              ),
            ],
          ),
        ),
        const _Row(
          label: 'Language',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [_Value(_language), _Chevron()],
          ),
        ),
        const _Row(label: 'Help and feedback', trailing: _Chevron()),
        const SizedBox(height: 20),
        _Row(
          label: 'Unlink partner',
          labelColor: colors.destructive,
          onTap: () => _confirm(
            title: 'Unlink partner?',
            body: 'This unlinks you and ${Demo.partnerName}.',
            action: 'Unlink',
          ),
        ),
        _Row(
          label: 'Delete account',
          labelColor: colors.destructive,
          divider: false,
          onTap: () => _confirm(
            title: 'Delete account?',
            body: "This deletes your account. It can't be undone.",
            action: 'Delete',
          ),
        ),
      ],
    );
  }
}

class _Avatar extends StatelessWidget {
  final String initial;
  final Color color;
  final Color textColor;
  final double size;
  final bool ring;

  const _Avatar({
    required this.initial,
    required this.color,
    required this.textColor,
    required this.size,
    this.ring = true,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: ring
            ? Border.all(color: context.theme.colors.background, width: 3)
            : null,
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: Nest.ui(
          size * 0.42,
          size * 0.5,
          FontWeight.w700,
          color: textColor,
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  final String label;
  final Widget? trailing;
  final Color? labelColor;
  final bool divider;
  final VoidCallback? onTap;

  const _Row({
    required this.label,
    this.trailing,
    this.labelColor,
    this.divider = true,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final row = Container(
      constraints: const BoxConstraints(minHeight: 60),
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: divider
          ? BoxDecoration(
              border: Border(bottom: BorderSide(color: colors.border)),
            )
          : null,
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: Nest.ui(
                17,
                22,
                FontWeight.w500,
                color: labelColor ?? colors.foreground,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
    if (onTap == null) return row;
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ExcludeSemantics(child: row),
      ),
    );
  }
}

class _Value extends StatelessWidget {
  final String text;
  const _Value(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Nest.ui(
        16,
        21,
        FontWeight.w400,
        color: context.theme.colors.mutedForeground,
      ),
    );
  }
}

class _Chevron extends StatelessWidget {
  const _Chevron();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Icon(
        Icons.chevron_right,
        size: 20,
        color: context.theme.colors.mutedForeground,
      ),
    );
  }
}

class _Toggle extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;

  const _Toggle({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Material(
      type: MaterialType.transparency,
      child: Switch(
        value: value,
        onChanged: onChanged,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        activeThumbColor: colors.background,
        activeTrackColor: colors.foreground,
        inactiveThumbColor: colors.background,
        inactiveTrackColor: colors.mutedForeground,
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    );
  }
}
