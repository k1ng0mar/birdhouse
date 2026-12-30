import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'coins_page.dart';
import 'economy.dart';
import 'feel.dart';
import 'format.dart';
import 'location.dart';
import 'pip_page.dart';
import 'push.dart';
import 'session.dart';
import 'theme.dart';
import 'ui_kit.dart';
import 'widget_studio.dart';
import 'widgets.dart';

/// Profile: the couple, partner card, settings
/// rows, unlink and delete separated at the bottom. Colour means a person:
/// cobalt is you, tangerine is your partner.
/// Every row here does something real: anniversary, widgets, notifications,
/// location sharing, recovery code, password, sign out, unlink, delete.
enum _SignOutChoice { thisPhone, everywhere }

class ProfilePage extends StatefulWidget {
  /// Back to the sign-in screens. The gate owns the switch.
  final SignOut onSignOut;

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

  void _toast(String message) => showToast(context, message);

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
      _toast('Distance needs location permission on this phone.');
    }
    if (on) await _loadDistance();
  }

  Future<void> _editCharacter() async {
    final picked = await showAppSheet<String>(
      context,
      builder: (context) {
        final colors = context.theme.colors;
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHeader(
                'Your character',
                body: 'This is what your partner sees on Home and Profile.',
              ),
              const SizedBox(height: 18),
              for (final c in characters) ...[
                Semantics(
                  button: true,
                  selected: Couple.selfCharacter == c.id,
                  label: '${c.name}, ${c.blurb}',
                  child: InkWell(
                    onTap: () => Navigator.of(context).pop(c.id),
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: Couple.selfCharacter == c.id
                            ? c.color.withValues(alpha: 0.14)
                            : colors.muted,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: Couple.selfCharacter == c.id
                              ? c.color
                              : colors.border,
                          width: 2,
                        ),
                      ),
                      child: Row(
                        children: [
                          CharacterAvatar(
                            character: c.id,
                            initial: c.name[0],
                            color: Nest.partnerA(context),
                            size: 44,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  c.name,
                                  style: Nest.ui(
                                    16,
                                    21,
                                    FontWeight.w700,
                                    color: colors.foreground,
                                  ),
                                ),
                                Text(
                                  c.blurb,
                                  style: Nest.ui(
                                    14,
                                    19,
                                    FontWeight.w500,
                                    color: colors.mutedForeground,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (Couple.selfCharacter == c.id)
                            Icon(Icons.check, color: c.color, size: 22),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
              AppButton(
                'Close',
                primary: false,
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        );
      },
    );
    if (picked == null || picked == Couple.selfCharacter) return;
    try {
      await api.setCharacter(picked);
      Couple.selfCharacter = picked;
      Session.revision.value++;
      if (mounted) {
        setState(() {});
        _toast('Character changed.');
      }
    } on ApiException catch (e) {
      if (mounted) _toast(e.message);
    }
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
    final picked = await pickDateSheet(
      context,
      title: 'Anniversary',
      initial: initial.isAfter(now) ? now : initial,
      first: DateTime(now.year - 60),
      last: now,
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
    final value = await promptSheet(
      context,
      title: title,
      body: body,
      hint: hint,
      action: 'Continue',
      obscure: true,
    );
    if (value == null || value.isEmpty) return null;
    return value;
  }

  Future<void> _showCode(String title, String code) async {
    await showAppSheet<void>(
      context,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(title),
            const SizedBox(height: 16),
            SelectableText(code, style: Nest.display(24, 30, FontWeight.w800)),
            const SizedBox(height: 8),
            Text(
              'Shown once. Save it somewhere safe: with no email reset, this '
              'code is the only way back into your house.',
              style: Nest.ui(
                15,
                21,
                FontWeight.w500,
                color: context.theme.colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 22),
            AppButton(
              'Copy and close',
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: code));
                if (context.mounted) Navigator.of(context).pop();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmUnlink() async {
    final ok = await confirmSheet(
      context,
      title: 'Unlink partner?',
      body:
          'This ends the house for both of you and deletes everything you '
          'share in it: notes, plans, drawings, photos, memories, the bucket '
          'list and the game history. Your day count and streak start fresh '
          'if you pair again.\n\n'
          'Both accounts stay, and either of you can create or join a new '
          'house afterwards.',
      confirm: 'Unlink',
      destructive: true,
    );
    if (!ok || !mounted) return;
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
      await showAppSheet<void>(
        context,
        builder: (context) => Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHeader(
                'Delete account?',
                body:
                    'Unlink your partner first. Deleting the account while '
                    'paired would erase your partner\'s house too.',
              ),
              const SizedBox(height: 22),
              AppButton(
                'Close',
                primary: false,
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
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
      if (mounted) widget.onSignOut();
    } catch (e) {
      if (mounted) {
        _toast(e is ApiException ? e.message : 'Could not delete the account.');
      }
    }
  }

  Future<void> _confirmSignOut() async {
    final choice = await showAppSheet<_SignOutChoice>(
      context,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHeader(
              'Sign out?',
              body:
                  'The home-screen widgets go back to their setup placeholder '
                  'and this phone forgets the session. Your house, notes, '
                  'drawings and streak stay on the server, waiting for you '
                  'to sign in again.\n\n'
                  'Everywhere also signs out every other phone using this '
                  'account.',
            ),
            const SizedBox(height: 22),
            AppButton(
              'Sign out',
              onTap: () => Navigator.of(context).pop(_SignOutChoice.thisPhone),
            ),
            const SizedBox(height: 10),
            AppButton(
              'Everywhere',
              primary: false,
              onTap: api.configured
                  ? () => Navigator.of(context).pop(_SignOutChoice.everywhere)
                  : null,
            ),
            const SizedBox(height: 10),
            AppButton(
              'Cancel',
              primary: false,
              onTap: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
    if (choice == null) return;
    widget.onSignOut(everywhere: choice == _SignOutChoice.everywhere);
  }

  Future<void> _showPartner() async {
    final km = _distanceKm ?? await LocationService.distanceKm();
    if (mounted) setState(() => _distanceKm = km);
    if (!mounted) return;
    await showAppSheet<void>(
      context,
      builder: (context) {
        final colors = context.theme.colors;
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(Couple.partnerName),
              const SizedBox(height: 16),
              Text(
                Couple.partnerOnline
                    ? 'Online now'
                    : Couple.partnerLastSeen != null
                    ? 'Last seen ${formatAgo(Couple.partnerLastSeen!)}'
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
                    ? 'Distance is off for one of you.'
                    : '${km.round()} km apart right now',
                style: Nest.ui(
                  15,
                  21,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              ),
              const SizedBox(height: 22),
              AppButton(
                'Close',
                primary: false,
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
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
                  CharacterAvatar(
                    character: Couple.selfCharacter,
                    initial: initialOf(Couple.selfName),
                    color: Nest.partnerA(context),
                    textColor: Nest.n0,
                    size: 72,
                    ring: true,
                    ringWidth: 3,
                  ),
                  Positioned(
                    left: 50,
                    child: CharacterAvatar(
                      character: Couple.partnerCharacter,
                      initial: initialOf(Couple.partnerName),
                      color: Nest.partnerB(context),
                      textColor: Nest.n900,
                      size: 72,
                      ring: true,
                      ringWidth: 3,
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
                    '${Couple.daysTogether} days together, since '
                    '${Couple.togetherSince}',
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
                CharacterAvatar(
                  character: Couple.partnerCharacter,
                  initial: initialOf(Couple.partnerName),
                  color: Nest.partnerB(context),
                  textColor: Nest.n900,
                  size: 56,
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
                                  ? 'last seen ${formatAgo(Couple.partnerLastSeen!)}'
                                  : 'not seen yet')
                            : 'no server configured',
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
          label: eco.petName,
          onTap: () =>
              Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const PipPage())),
          trailing: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [_Chevron()],
          ),
        ),
        _Row(
          label: 'Coins',
          onTap: () =>
              Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const CoinsPage())),
          trailing: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [_Value('Coins & shop'), _Chevron()],
          ),
        ),
        _Row(
          label: 'Widgets',
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const WidgetStudioPage())),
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
          label: 'Character',
          onTap: configured ? _editCharacter : null,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _Value(
                characterById(Couple.selfCharacter)?.name ?? 'Not picked',
              ),
              const _Chevron(),
            ],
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
          label: 'Sound',
          trailing: ValueListenableBuilder<bool>(
            valueListenable: Feel.sound,
            builder: (context, value, _) =>
                _Toggle(value: value, onChanged: (on) => Feel.setSound(on)),
          ),
        ),
        _Row(
          label: 'Haptics',
          trailing: ValueListenableBuilder<bool>(
            valueListenable: Feel.haptics,
            builder: (context, value, _) =>
                _Toggle(value: value, onChanged: (on) => Feel.setHaptics(on)),
          ),
        ),
        _Row(
          label: 'Distance',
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
    final enabled = onChanged != null;
    return Semantics(
      toggled: value,
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => onChanged!(!value) : null,
        child: SizedBox(
          width: 56,
          height: 44,
          child: Center(
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 150),
              opacity: enabled ? 1 : 0.45,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                width: 50,
                height: 30,
                padding: const EdgeInsets.all(3),
                alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                decoration: BoxDecoration(
                  color: value ? colors.foreground : colors.mutedForeground,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: colors.background,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
