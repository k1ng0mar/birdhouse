import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'coins_page.dart';
import 'location.dart';
import 'pip_page.dart';
import 'push.dart';
import 'session.dart';
import 'theme.dart';
import 'widget_studio.dart';

/// Profile, approved design 2026-12-15: the couple, partner card, settings
/// rows, unlink and delete separated at the bottom. Colour means a person:
/// cobalt is you, tangerine is your partner.
/// Every row here does something real: anniversary, widgets, notifications,
/// location sharing, recovery code, password, sign out, unlink, delete.
class ProfilePage extends StatefulWidget {
  /// Back to the sign-in screens. The gate owns the switch.
  final VoidCallback onSignOut;

  const ProfilePage({super.key, required this.onSignOut});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> with WidgetsBindingObserver {
  static const _storage = FlutterSecureStorage();

  bool _notifications = false;
  bool _locationSharing = false;
  double? _distanceKm;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _locationSharing = LocationService.enabled;
    _loadNotificationState();
    _loadDistance();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _loadDistance();
  }

  Future<void> _loadNotificationState() async {
    try {
      final stored = await _storage.read(key: 'notifications_on');
      if (mounted && stored == 'true') setState(() => _notifications = true);
    } catch (_) {
      // Default off.
    }
  }

  Future<void> _loadDistance() async {
    if (!api.configured || !LocationService.enabled) return;
    final km = await LocationService.distanceKm();
    if (mounted) setState(() => _distanceKm = km);
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _setNotifications(bool value) async {
    if (value) {
      final ok = await PushService.enable();
      if (!mounted) return;
      setState(() => _notifications = ok);
      if (ok) {
        try {
          await _storage.write(key: 'notifications_on', value: 'true');
        } catch (_) {
          // Still on for this session.
        }
      } else {
        _toast(
          'Notifications are not available: this build has no Firebase '
          'project, or permission was refused.',
        );
      }
      return;
    }
    await PushService.disable();
    try {
      await _storage.write(key: 'notifications_on', value: 'false');
    } catch (_) {
      // Fine.
    }
    if (mounted) setState(() => _notifications = false);
  }

  Future<void> _setLocation(bool value) async {
    final on = await LocationService.setEnabled(value);
    if (!mounted) return;
    setState(() {
      _locationSharing = on;
      if (!on) _distanceKm = null;
    });
    if (value && !on) {
      _toast('Location permission is needed to share where you are.');
    }
    if (on) await _loadDistance();
  }

  Future<void> _editAnniversary() async {
    if (!api.configured || !Couple.paired) {
      _toast('Pair up first to set your anniversary.');
      return;
    }
    final now = DateTime.now();
    final initial = Couple.anniversary != null
        ? DateTime.tryParse(Couple.anniversary!) ?? now
        : Couple.sinceDate ?? now;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isAfter(now) ? now : initial,
      firstDate: DateTime(now.year - 60),
      lastDate: now,
    );
    if (picked == null || !mounted) return;
    try {
      await api.setAnniversary(isoDate(picked));
      await Session.refresh();
      if (mounted) _toast('Anniversary saved. Your day counter follows it.');
    } catch (e) {
      if (mounted) {
        _toast(e is ApiException ? e.message : 'Could not save that date.');
      }
    }
  }

  Future<void> _regenerateRecovery() async {
    final password = await _askPassword(
      title: 'New recovery code',
      body:
          'Confirm your password. The old code stops working at once, and '
          'you will see the new one once.',
    );
    if (password == null || !mounted) return;
    try {
      final code = await api.regenerateRecovery(password);
      if (!mounted) return;
      await _showCode('Your new recovery code', code);
    } catch (e) {
      if (mounted) {
        _toast(e is ApiException ? e.message : 'Could not make a new code.');
      }
    }
  }

  Future<void> _changePassword() async {
    final current = await _askPassword(
      title: 'Change password',
      body: 'Enter your current password.',
    );
    if (current == null || !mounted) return;
    final next = await _askPassword(
      title: 'New password',
      body: 'At least 10 characters. Your other sessions will be signed out.',
      hint: 'New password',
    );
    if (next == null || !mounted) return;
    try {
      await api.changePassword(current, next);
      if (mounted) _toast('Password changed.');
    } catch (e) {
      if (mounted) {
        _toast(e is ApiException ? e.message : 'Could not change password.');
      }
    }
  }

  Future<String?> _askPassword({
    required String title,
    required String body,
    String hint = 'Password',
  }) async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(body),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              obscureText: true,
              autofocus: true,
              decoration: InputDecoration(hintText: hint),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (value == null || value.isEmpty) return null;
    return value;
  }

  Future<void> _showCode(String title, String code) async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              code,
              style: Nest.display(24, 30, FontWeight.w800),
            ),
            const SizedBox(height: 8),
            const Text(
              'Shown once. Save it somewhere safe: with no email reset, this '
              'code is the only way back into your house.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: code));
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Copy and close'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmUnlink() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Unlink partner?'),
        content: const Text(
          'This ends the house for both of you and deletes everything you '
          'share in it: notes, plans, drawings, photos, memories, the bucket '
          'list and the game history. Your day count and streak start fresh '
          'if you pair again.\n\n'
          'Both accounts stay, and either of you can create or join a new '
          'house afterwards.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              backgroundColor: context.theme.colors.destructive,
              foregroundColor: context.theme.colors.destructiveForeground,
            ),
            child: const Text('Unlink'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await Session.unlink();
      if (mounted) widget.onSignOut();
    } catch (e) {
      if (mounted) {
        _toast(e is ApiException ? e.message : 'Could not unlink.');
      }
    }
  }

  Future<void> _confirmDeleteAccount() async {
    if (Couple.paired) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Delete account?'),
          content: const Text(
            'Unlink your partner first. Deleting the account while paired '
            'would erase your partner\'s house too.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
      return;
    }
    final password = await _askPassword(
      title: 'Delete account?',
      body:
          'This deletes your account for good. Confirm your password to '
          'continue.',
    );
    if (password == null || !mounted) return;
    try {
      await api.deleteAccount(password);
      await Session.signOut();
      if (mounted) widget.onSignOut();
    } catch (e) {
      if (mounted) {
        _toast(e is ApiException ? e.message : 'Could not delete the account.');
      }
    }
  }

  Future<void> _confirmSignOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text(
          'The home-screen widgets go back to their setup placeholder and '
          'this phone forgets the session. Your house, notes, drawings and '
          'streak stay on the server, waiting for you to sign in again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed == true) widget.onSignOut();
  }

  Future<void> _showPartner() async {
    final km = _distanceKm ?? await LocationService.distanceKm();
    if (mounted) setState(() => _distanceKm = km);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) {
        final colors = context.theme.colors;
        return AlertDialog(
          title: Text(Couple.partnerName),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                Couple.partnerOnline
                    ? 'Online now'
                    : Couple.partnerLastSeen != null
                    ? 'Last seen ${_ago(Couple.partnerLastSeen!)}'
                    : 'Not seen yet',
                style: Nest.ui(
                  16,
                  21,
                  FontWeight.w600,
                  color: colors.foreground,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                km == null
                    ? 'Location sharing is off on one of your phones.'
                    : '${km.round()} km apart right now',
                style: Nest.ui(
                  15,
                  21,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final configured = api.configured;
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
        const SizedBox(height: 24),
        Row(
          children: [
            SizedBox(
              width: 122,
              height: 72,
              child: Stack(
                children: [
                  _Avatar(
                    initial: _initial(Couple.selfName),
                    color: Nest.partnerA(context),
                    textColor: Nest.n0,
                    size: 72,
                  ),
                  Positioned(
                    left: 50,
                    child: _Avatar(
                      initial: _initial(Couple.partnerName),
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
                    '${Couple.selfName} + ${Couple.partnerName}',
                    style: Nest.display(
                      28,
                      34,
                      FontWeight.w700,
                      color: colors.foreground,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Together since ${Couple.togetherSince} · '
                    '${Couple.daysTogether} days',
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
        GestureDetector(
          onTap: _showPartner,
          behavior: HitTestBehavior.opaque,
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colors.muted,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              children: [
                _Avatar(
                  initial: _initial(Couple.partnerName),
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
                        Couple.partnerName,
                        style: Nest.ui(
                          19,
                          24,
                          FontWeight.w700,
                          color: colors.foreground,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        configured
                            ? (Couple.partnerOnline
                                  ? 'online now'
                                  : Couple.partnerLastSeen != null
                                  ? 'last seen ${_ago(Couple.partnerLastSeen!)}'
                                  : 'not seen yet')
                            : 'demo mode',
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
        ),
        const SizedBox(height: 12),
        _Row(
          label: 'Pip',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const PipPage()),
          ),
          trailing: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [_Chevron()],
          ),
        ),
        _Row(
          label: 'Love Coins',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const CoinsPage()),
          ),
          trailing: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [_Value('Coins & shop'), _Chevron()],
          ),
        ),
        _Row(
          label: 'Widgets',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const WidgetStudioPage()),
          ),
          trailing: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [_Value('Studio'), _Chevron()],
          ),
        ),
        // Security audit M3: widgets are public on the home screen, so the
        // note text is a setting. Off means the widgets show that a note
        // exists and nothing else.
        _Row(
          label: 'Hide note text on widgets',
          trailing: _Toggle(
            value: Session.hideText,
            onChanged: (value) async {
              await Session.setHideText(value);
              if (mounted) setState(() {});
            },
          ),
        ),
        _Row(
          label: 'Anniversary',
          onTap: _editAnniversary,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [_Value(Couple.togetherSince), const _Chevron()],
          ),
        ),
        _Row(
          label: 'Notifications',
          trailing: _Toggle(
            value: _notifications,
            onChanged: configured ? _setNotifications : null,
          ),
        ),
        _Row(
          label: 'Location sharing',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Only ${Couple.partnerName} sees it',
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
                onChanged: configured ? _setLocation : null,
              ),
            ],
          ),
        ),
        _Row(
          label: 'Recovery code',
          onTap: configured ? _regenerateRecovery : null,
          trailing: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [_Value('New code'), _Chevron()],
          ),
        ),
        _Row(
          label: 'Password',
          onTap: configured ? _changePassword : null,
          trailing: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [_Value('Change'), _Chevron()],
          ),
        ),
        const SizedBox(height: 20),
        _Row(label: 'Sign out', onTap: _confirmSignOut),
        _Row(
          label: 'Unlink partner',
          labelColor: colors.destructive,
          onTap: configured && Couple.paired ? _confirmUnlink : null,
        ),
        _Row(
          label: 'Delete account',
          labelColor: colors.destructive,
          divider: false,
          onTap: configured ? _confirmDeleteAccount : null,
        ),
      ],
    );
  }
}

String _initial(String name) => name.isEmpty ? '?' : name[0].toUpperCase();

String _ago(DateTime then) {
  final diff = DateTime.now().difference(then);
  if (diff.inMinutes < 1) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} h ago';
  if (diff.inDays == 1) return 'yesterday';
  return '${diff.inDays} days ago';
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
  final ValueChanged<bool>? onChanged;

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
