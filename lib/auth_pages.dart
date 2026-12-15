import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'app_config.dart';
import 'demo_data.dart';
import 'theme.dart';

/// Auth: username + password is the whole account. No email, no PIN.
///
/// Screens follow couples-app-design/login.html: sign in, create account
/// (step 1), recovery code (step 2), pairing invite (step 3), and the
/// new-device restore variant of sign in.
///
/// Integration point (main.dart `_Gate`, replacing PairingPage):
///   return AuthFlow(onComplete: () => setState(() => _paired = true));
/// Individual pages are public too, if the gate ever needs one alone.
///
/// Wired to the server via api_client.dart when AppConfig.serverUrl is
/// set: register/login, real recovery + invite codes, pairing join and
/// regenerate. The server owns hashing, uniqueness, lockout and code
/// expiry; the client never hashes or stores the password.
/// shortcut: with no server configured this is the demo flow, any filled
/// form completes and codes are placeholders, so the app runs standalone.
/// A configured but unreachable server shows an error instead of falling
/// back to demo, so a real couple never lands in fake data unknowingly.
class AuthFlow extends StatefulWidget {
  /// Called once the user is in: signed in, restored, paired, or pairing
  /// skipped for later.
  final VoidCallback onComplete;

  /// Start on the new-device restore screen instead of sign in.
  final bool newDevice;

  /// Extra hook after a successful sign in / account creation.
  final void Function(String username, String password)? onSignIn;
  final void Function(String username, String password)? onCreateAccount;

  /// Server username check. Null means format-only, assumed available.
  final Future<bool> Function(String username)? checkUsernameAvailability;

  /// shortcut: demo placeholder codes, shown only with no server
  /// configured; the server issues the real ones at account creation.
  final String recoveryCode;
  final String inviteCode;

  /// Return the new invite code; the old one is inert from that moment.
  final FutureOr<String?> Function()? onRegenerateInviteCode;

  const AuthFlow({
    super.key,
    required this.onComplete,
    this.newDevice = false,
    this.onSignIn,
    this.onCreateAccount,
    this.checkUsernameAvailability,
    this.recoveryCode = 'K7M2-Q9X4-8RDT-3PWN',
    this.inviteCode = 'K7M2Q9X4',
    this.onRegenerateInviteCode,
  });

  @override
  State<AuthFlow> createState() => _AuthFlowState();
}

enum _Step { signIn, create, recovery, pairing, newDevice }

class _AuthFlowState extends State<AuthFlow> {
  late _Step _step = widget.newDevice ? _Step.newDevice : _Step.signIn;
  String _username = Demo.selfName.toLowerCase();
  late String _recoveryCode = widget.recoveryCode;
  late String _inviteCode = api.configured ? '' : widget.inviteCode;
  int _placeholderCodes = 0;
  bool _busy = false;
  String? _error;

  String _message(Object e) =>
      e is ApiException ? e.message : 'Something went wrong. Try again.';

  Future<void> _signedIn(String username, String password) async {
    if (_busy) return;
    if (!api.configured) {
      widget.onSignIn?.call(username, password);
      widget.onComplete();
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await api.login(username, password);
      widget.onSignIn?.call(username, password);
      final me = await api.me();
      if (!mounted) return;
      if (me.paired) {
        widget.onComplete();
      } else {
        // Signed in but not paired (or disconnected): show a code to
        // share and a box for theirs.
        setState(() {
          _username = username;
          _step = _Step.pairing;
        });
        await _loadInviteCode();
      }
    } catch (e) {
      if (mounted) setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _created(String username, String password) async {
    if (_busy) return;
    if (!api.configured) {
      widget.onCreateAccount?.call(username, password);
      setState(() {
        _username = username;
        _step = _Step.recovery;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _recoveryCode = await api.register(username, password);
      widget.onCreateAccount?.call(username, password);
      if (mounted) {
        setState(() {
          _username = username;
          _step = _Step.recovery;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Invite code for the pairing step. The server stores only a hash, so
  /// an existing house cannot re-show its code: regenerate is the only
  /// way to display one, and the previous code goes inert.
  Future<void> _loadInviteCode() async {
    try {
      final code = await api.pairingCreate();
      if (mounted) setState(() => _inviteCode = code);
    } on ApiException catch (e) {
      if (e.code != 'already_has_house') {
        if (mounted) setState(() => _error = e.message);
        return;
      }
      try {
        final code = await api.pairingRegenerate();
        if (mounted) setState(() => _inviteCode = code);
      } catch (e) {
        if (mounted) setState(() => _error = _message(e));
      }
    }
  }

  Future<void> _pair(String code) async {
    if (_busy) return;
    if (!api.configured) {
      widget.onComplete();
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await api.pairingJoin(code);
      if (mounted) widget.onComplete();
    } catch (e) {
      if (mounted) setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return switch (_step) {
      _Step.signIn => SignInPage(
        errorText: _error,
        onSignIn: _signedIn,
        onCreateAccount: () => setState(() => _step = _Step.create),
      ),
      _Step.create => CreateAccountPage(
        initialUsername: _username,
        checkUsernameAvailability: widget.checkUsernameAvailability,
        errorText: _error,
        onSignIn: () => setState(() {
          _error = null;
          _step = _Step.signIn;
        }),
        onCreateAccount: _created,
      ),
      _Step.recovery => RecoveryCodePage(
        username: _username,
        recoveryCode: _recoveryCode,
        onBack: () => setState(() => _step = _Step.create),
        onContinue: () {
          setState(() => _step = _Step.pairing);
          if (api.configured) _loadInviteCode();
        },
      ),
      _Step.pairing => PairingInvitePage(
        inviteCode: _inviteCode,
        errorText: _error,
        onBack: () => setState(() => _step = _Step.recovery),
        onPair: _pair,
        onSkip: widget.onComplete,
        onRegenerateCode: () async {
          final next = await widget.onRegenerateInviteCode?.call();
          if (next != null && next.isNotEmpty) return next;
          if (api.configured) {
            try {
              _inviteCode = await api.pairingRegenerate();
              return _inviteCode;
            } catch (e) {
              if (mounted) setState(() => _error = _message(e));
              return null;
            }
          }
          // shortcut: demo mode cycles placeholder codes.
          const placeholders = ['R4T8WN2K', 'P3X6KD9Q', 'W9Q2HT7M'];
          _inviteCode = placeholders[_placeholderCodes++ % placeholders.length];
          return _inviteCode;
        },
      ),
      _Step.newDevice => NewDeviceSignInPage(
        initialUsername: _username,
        errorText: _error,
        onSignIn: _signedIn,
      ),
    };
  }
}

/// 01 Welcome / sign in.
class SignInPage extends StatefulWidget {
  final void Function(String username, String password) onSignIn;
  final VoidCallback onCreateAccount;
  final VoidCallback? onForgotPassword;
  final String? errorText;

  const SignInPage({
    super.key,
    required this.onSignIn,
    required this.onCreateAccount,
    this.onForgotPassword,
    this.errorText,
  });

  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  final _username = TextEditingController();
  final _password = TextEditingController();

  bool get _ready =>
      _username.text.trim().isNotEmpty && _password.text.isNotEmpty;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    if (_ready) widget.onSignIn(_username.text.trim(), _password.text);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return _Page(
      children: [
        const SizedBox(height: 14),
        const Center(child: BirdhouseMark(size: 88)),
        const SizedBox(height: 16),
        const Center(child: Wordmark(size: 34)),
        const SizedBox(height: 5),
        Text(
          AppConfig.tagline,
          textAlign: TextAlign.center,
          style: Nest.ui(
            15,
            21,
            FontWeight.w500,
            color: colors.mutedForeground,
          ),
        ),
        const SizedBox(height: 36),
        _Headline('Sign in', size: 30),
        const SizedBox(height: 22),
        _Field(
          label: 'Username',
          controller: _username,
          hint: 'Your username',
          autofillHints: const [AutofillHints.username],
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 18),
        _Field(
          label: 'Password',
          controller: _password,
          hint: 'Your password',
          password: true,
          autofillHints: const [AutofillHints.password],
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerRight,
          child: _Link(
            'Forgot your password?',
            size: 14,
            onTap: widget.onForgotPassword ?? () => _recoveryHelp(context),
          ),
        ),
        if (widget.errorText != null) ...[
          const SizedBox(height: 14),
          _ErrorText(widget.errorText!),
        ],
        const SizedBox(height: 22),
        _Button(label: 'Sign in', onTap: _ready ? _submit : null),
        const Spacer(),
        const SizedBox(height: 22),
        Text(
          'New here?',
          textAlign: TextAlign.center,
          style: Nest.ui(
            14,
            19,
            FontWeight.w500,
            color: colors.mutedForeground,
          ),
        ),
        const SizedBox(height: 12),
        _Button(
          label: 'Create your house',
          ghost: true,
          onTap: widget.onCreateAccount,
        ),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.favorite, size: 16, color: colors.mutedForeground),
            const SizedBox(width: 6),
            Text(
              'Just the two of us',
              style: Nest.ui(
                14,
                19,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 02 Create account, step 1 of 3.
class CreateAccountPage extends StatefulWidget {
  final void Function(String username, String password) onCreateAccount;
  final VoidCallback onSignIn;
  final String initialUsername;

  /// Server username check. Null means format-only, assumed available.
  /// shortcut: the server has no availability endpoint, so uniqueness is
  /// only confirmed at account creation (username_taken error).
  final Future<bool> Function(String username)? checkUsernameAvailability;
  final String? errorText;

  const CreateAccountPage({
    super.key,
    required this.onCreateAccount,
    required this.onSignIn,
    this.initialUsername = '',
    this.checkUsernameAvailability,
    this.errorText,
  });

  @override
  State<CreateAccountPage> createState() => _CreateAccountPageState();
}

enum _Availability { idle, checking, available, taken, invalid, unknown }

class _CreateAccountPageState extends State<CreateAccountPage> {
  static final _usernameShape = RegExp(r'^[A-Za-z0-9_.-]{3,32}$');

  late final _username = TextEditingController(text: widget.initialUsername);
  final _password = TextEditingController();
  _Availability _availability = _Availability.idle;
  Timer? _debounce;
  int _checkToken = 0;

  @override
  void initState() {
    super.initState();
    if (_username.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _checkUsername(_username.text),
      );
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  void _checkUsername(String raw) {
    final username = raw.trim();
    _debounce?.cancel();
    final token = ++_checkToken;
    if (username.isEmpty) {
      setState(() => _availability = _Availability.idle);
      return;
    }
    if (!_usernameShape.hasMatch(username)) {
      setState(() => _availability = _Availability.invalid);
      return;
    }
    final check = widget.checkUsernameAvailability;
    if (check == null) {
      // Format only; uniqueness is enforced server-side at creation.
      setState(() => _availability = _Availability.available);
      return;
    }
    setState(() => _availability = _Availability.checking);
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      try {
        final available = await check(username);
        if (!mounted || token != _checkToken) return;
        setState(
          () => _availability = available
              ? _Availability.available
              : _Availability.taken,
        );
      } catch (_) {
        if (!mounted || token != _checkToken) return;
        setState(() => _availability = _Availability.unknown);
      }
    });
  }

  int get _strength {
    final password = _password.text;
    if (password.isEmpty) return 0;
    var score = 0;
    if (password.length >= 10) score++;
    if (password.length >= 14) score++;
    if (RegExp(r'[A-Za-z]').hasMatch(password) &&
        RegExp(r'[0-9]').hasMatch(password)) {
      score++;
    }
    if (RegExp(r'[^A-Za-z0-9]').hasMatch(password) ||
        (RegExp(r'[a-z]').hasMatch(password) &&
            RegExp(r'[A-Z]').hasMatch(password))) {
      score++;
    }
    return score == 0 ? 1 : score;
  }

  bool get _ready =>
      _availability == _Availability.available && _password.text.length >= 10;

  void _submit() {
    if (_ready) {
      widget.onCreateAccount(_username.text.trim(), _password.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final username = _username.text.trim();
    return _Page(
      children: [
        _BackLink('Sign in', onTap: widget.onSignIn),
        const _Steps(step: 1, label: 'Your account'),
        const SizedBox(height: 24),
        const _Headline('Create your house'),
        const SizedBox(height: 8),
        const _Sub(
          'Pick a username and a password. Together they are your whole account.',
        ),
        const SizedBox(height: 22),
        _Field(
          label: 'Username',
          controller: _username,
          hint: 'Pick a username',
          autofillHints: const [AutofillHints.newUsername],
          trailing: _availability == _Availability.available
              ? Container(
                  width: 24,
                  height: 24,
                  margin: const EdgeInsets.only(right: 14),
                  decoration: BoxDecoration(
                    color: Nest.online(context),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.check, size: 15, color: Nest.n0),
                )
              : null,
          onChanged: _checkUsername,
        ),
        ..._availabilityHints(context, username),
        const SizedBox(height: 18),
        _Field(
          label: 'Password',
          controller: _password,
          hint: 'Pick a password',
          password: true,
          autofillHints: const [AutofillHints.newPassword],
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            for (final (index, _) in List.filled(4, 0).indexed) ...[
              if (index > 0) const SizedBox(width: 6),
              Expanded(
                child: Container(
                  height: 5,
                  decoration: BoxDecoration(
                    color: index < _strength
                        ? (_strength == 1
                              ? colors.destructive
                              : Nest.partnerA(context))
                        : colors.border,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Text.rich(
          TextSpan(
            children: [
              if (_strength > 0)
                TextSpan(
                  text: '${_strengthLabel(_strength)}. ',
                  style: Nest.ui(
                    14,
                    19,
                    FontWeight.w700,
                    color: colors.foreground,
                  ),
                ),
              const TextSpan(
                text: 'Use 10 characters or more. A short phrase you can picture works well.',
              ),
            ],
          ),
          style: Nest.ui(
            14,
            19,
            FontWeight.w500,
            color: colors.mutedForeground,
          ),
        ),
        const SizedBox(height: 20),
        const _NoteCard(
          icon: Icons.lock_outline,
          title: 'Your username stays private',
          body:
              'It is how you sign in, and it is never shown to anyone. '
              'Your partner sees the name you choose inside the house.',
        ),
        if (widget.errorText != null) ...[
          const SizedBox(height: 14),
          _ErrorText(widget.errorText!),
        ],
        const Spacer(),
        const SizedBox(height: 16),
        _Button(label: 'Create account', onTap: _ready ? _submit : null),
        const SizedBox(height: 16),
        Center(
          child: Text.rich(
            TextSpan(
              text: 'Already have a house? ',
              children: [
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: _Link('Sign in', onTap: widget.onSignIn),
                ),
              ],
            ),
            style: Nest.ui(
              14,
              19,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
        ),
      ],
    );
  }

  String _strengthLabel(int strength) => switch (strength) {
    1 => 'Weak',
    2 => 'Okay',
    3 => 'Strong',
    _ => 'Very strong',
  };

  List<Widget> _availabilityHints(BuildContext context, String username) {
    final colors = context.theme.colors;
    final (String? status, Color statusColor) = switch (_availability) {
      _Availability.available => (
        '$username is available.',
        Nest.online(context),
      ),
      _Availability.checking => ('Checking…', colors.mutedForeground),
      _Availability.taken => (
        '$username is taken. Try another.',
        colors.destructive,
      ),
      _Availability.invalid => (
        'Use 3 to 32 letters, numbers, dots, dashes or underscores.',
        colors.destructive,
      ),
      _Availability.unknown => (
        'Could not check that username. Try again in a moment.',
        colors.destructive,
      ),
      _Availability.idle => (null, colors.mutedForeground),
    };
    return [
      if (status != null) ...[
        const SizedBox(height: 8),
        Text(
          status,
          style: Nest.ui(14, 19, FontWeight.w600, color: statusColor),
        ),
      ],
      const SizedBox(height: 3),
      Text(
        'Usernames are unique, so yours has to be one nobody else has '
        'taken. Pick one you will remember.',
        style: Nest.ui(14, 19, FontWeight.w500, color: colors.mutedForeground),
      ),
    ];
  }
}

/// 03 Recovery code, step 2 of 3. Shown once; continue stays locked until
/// the user confirms they saved it.
class RecoveryCodePage extends StatefulWidget {
  final String username;
  final String recoveryCode;
  final VoidCallback onContinue;
  final VoidCallback? onBack;

  /// Save-to-file/share hook. Null shows a not-wired-up message.
  final VoidCallback? onSaveCode;

  const RecoveryCodePage({
    super.key,
    required this.username,
    required this.recoveryCode,
    required this.onContinue,
    this.onBack,
    this.onSaveCode,
  });

  @override
  State<RecoveryCodePage> createState() => _RecoveryCodePageState();
}

class _RecoveryCodePageState extends State<RecoveryCodePage> {
  bool _saved = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.recoveryCode));
    if (mounted) _snack(context, 'Recovery code copied.');
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return _Page(
      children: [
        if (widget.onBack != null)
          _BackLink('Create account', onTap: widget.onBack!),
        const _Steps(step: 2, label: 'Recovery code'),
        const SizedBox(height: 24),
        const _Headline('Save your\nrecovery code'),
        const SizedBox(height: 8),
        const _Sub(
          'This code appears once, here at setup. Keep it somewhere safe, '
          'away from this phone.',
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: colors.foreground,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'RECOVERY CODE',
                style: Nest.ui(
                  13,
                  17,
                  FontWeight.w600,
                  color: colors.background.withValues(alpha: 0.6),
                ).copyWith(letterSpacing: 1),
              ),
              const SizedBox(height: 12),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  widget.recoveryCode,
                  style: Nest.display(
                    24,
                    29,
                    FontWeight.w800,
                    color: colors.background,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'For username ${widget.username} · shown once',
                style: Nest.ui(
                  14,
                  19,
                  FontWeight.w600,
                  color: colors.background.withValues(alpha: 0.75),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _Button(
                label: 'Copy code',
                ghost: true,
                icon: Icons.content_copy_outlined,
                onTap: _copy,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _Button(
                label: 'Save code',
                ghost: true,
                icon: Icons.file_download_outlined,
                // shortcut: no file/share wiring yet; copy is the path.
                onTap:
                    widget.onSaveCode ??
                    () => _snack(
                      context,
                      'Saving to a file is not wired up yet. Copy the code instead.',
                    ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        const _NoteCard(
          warn: true,
          title: 'Without this code, a forgotten password stays forgotten',
          body:
              'There is no email reset to fall back on. This code is the '
              'only way back into your house.',
        ),
        const SizedBox(height: 18),
        Semantics(
          button: true,
          checked: _saved,
          label: 'I saved my recovery code somewhere safe',
          child: InkWell(
            onTap: () => setState(() => _saved = !_saved),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    margin: const EdgeInsets.only(top: 1),
                    decoration: BoxDecoration(
                      color: _saved ? Nest.partnerA(context) : null,
                      border: _saved
                          ? null
                          : Border.all(color: _strongLine(context), width: 2),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: _saved
                        ? const Icon(Icons.check, size: 17, color: Nest.n0)
                        : null,
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'I saved my recovery code somewhere safe',
                          style: Nest.ui(
                            16,
                            21,
                            FontWeight.w600,
                            color: colors.foreground,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Written down, or stored in a place I can reach '
                          'without this phone.',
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
                ],
              ),
            ),
          ),
        ),
        const Spacer(),
        const SizedBox(height: 16),
        _Button(label: 'Continue', onTap: _saved ? widget.onContinue : null),
        const SizedBox(height: 14),
        Text(
          'You can make a new code later in Profile, while signed in.',
          textAlign: TextAlign.center,
          style: Nest.ui(
            14,
            19,
            FontWeight.w500,
            color: colors.mutedForeground,
          ),
        ),
      ],
    );
  }
}

/// 04 Pairing invite, step 3 of 3. Invite codes expire in 24 hours and
/// work once; regenerating renders the previous code inert and
/// disconnects both sides without deleting any house data.
class PairingInvitePage extends StatefulWidget {
  final String inviteCode;
  final void Function(String partnerCode) onPair;
  final VoidCallback? onBack;
  final VoidCallback? onSkip;

  /// Share-sheet hook; receives the current code. Null copies it instead.
  final void Function(String inviteCode)? onShareCode;

  /// Return the new code once the server has made the old one inert.
  final FutureOr<String?> Function()? onRegenerateCode;
  final String? errorText;

  const PairingInvitePage({
    super.key,
    required this.inviteCode,
    required this.onPair,
    this.onBack,
    this.onSkip,
    this.onShareCode,
    this.onRegenerateCode,
    this.errorText,
  });

  @override
  State<PairingInvitePage> createState() => _PairingInvitePageState();
}

class _PairingInvitePageState extends State<PairingInvitePage> {
  late String _inviteCode = widget.inviteCode;

  @override
  void didUpdateWidget(PairingInvitePage old) {
    super.didUpdateWidget(old);
    if (widget.inviteCode != old.inviteCode && widget.inviteCode.isNotEmpty) {
      _inviteCode = widget.inviteCode;
    }
  }

  final _partnerCode = TextEditingController();
  final _partnerFocus = FocusNode();

  @override
  void dispose() {
    _partnerCode.dispose();
    _partnerFocus.dispose();
    super.dispose();
  }

  Future<void> _share() async {
    if (widget.onShareCode != null) {
      widget.onShareCode!(_inviteCode);
      return;
    }
    // shortcut: clipboard until a share sheet is wired in.
    await Clipboard.setData(ClipboardData(text: _inviteCode));
    if (mounted) {
      _snack(context, 'Invite code copied. Send it to your partner.');
    }
  }

  Future<void> _regenerate() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Make a new code?'),
        content: const Text(
          'The old code stops working straight away. If you are already '
          'paired, making a new code disconnects both of you.\n\n'
          'Nothing is deleted: your house, drawings, notes and streak stay '
          'exactly as they are, and you reconnect with the new code.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('New code'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final next = await widget.onRegenerateCode?.call();
    if (!mounted) return;
    if (next != null && next.isNotEmpty) {
      setState(() => _inviteCode = next);
      _snack(context, 'New code ready. The old code no longer works.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return _Page(
      children: [
        if (widget.onBack != null)
          _BackLink('Recovery code', onTap: widget.onBack!),
        const _Steps(step: 3, label: 'Pair up'),
        const SizedBox(height: 24),
        _Headline(AppConfig.tagline),
        const SizedBox(height: 8),
        const _Sub(
          'Send your partner your code, or enter theirs. Everything you '
          'did before pairing still counts.',
        ),
        const SizedBox(height: 26),
        const _CapsLabel('Your invite code'),
        const SizedBox(height: 12),
        _CodeBoxes(code: _inviteCode),
        const SizedBox(height: 13),
        Row(
          children: [
            Icon(Icons.schedule, size: 18, color: colors.mutedForeground),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Expires in 24 hours · works once',
                style: Nest.ui(
                  14,
                  19,
                  FontWeight.w600,
                  color: colors.mutedForeground,
                ),
              ),
            ),
            const SizedBox(width: 8),
            _Link('New code', size: 14, onTap: _regenerate),
          ],
        ),
        const SizedBox(height: 16),
        _Button(label: 'Share invite code', onTap: _share),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(child: Divider(color: colors.border, thickness: 1.5)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Text(
                'OR',
                style: Nest.ui(
                  13,
                  17,
                  FontWeight.w700,
                  color: colors.mutedForeground,
                ).copyWith(letterSpacing: 1),
              ),
            ),
            Expanded(child: Divider(color: colors.border, thickness: 1.5)),
          ],
        ),
        const SizedBox(height: 18),
        const _CapsLabel("Your partner's code"),
        const SizedBox(height: 12),
        Stack(
          children: [
            _CodeBoxes(
              code: _partnerCode.text,
              activeIndex: _partnerFocus.hasFocus
                  ? _partnerCode.text.length
                  : null,
            ),
            Positioned.fill(
              child: Opacity(
                opacity: 0,
                child: TextField(
                  controller: _partnerCode,
                  focusNode: _partnerFocus,
                  maxLength: 8,
                  textCapitalization: TextCapitalization.characters,
                  autocorrect: false,
                  enableSuggestions: false,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')),
                    TextInputFormatter.withFunction(
                      (_, next) => next.copyWith(text: next.text.toUpperCase()),
                    ),
                  ],
                  decoration: const InputDecoration(
                    counterText: '',
                    border: InputBorder.none,
                    hintText: "Partner's code",
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _Button(
          label: 'Pair our house',
          onTap: _partnerCode.text.length == 8
              ? () => widget.onPair(_partnerCode.text)
              : null,
        ),
        if (widget.errorText != null) ...[
          const SizedBox(height: 14),
          _ErrorText(widget.errorText!),
        ],
        const Spacer(),
        if (widget.onSkip != null) ...[
          Center(child: _Link('I will pair later', onTap: widget.onSkip!)),
          const SizedBox(height: 14),
        ],
        Text(
          'Only the two of you can see any of this.',
          textAlign: TextAlign.center,
          style: Nest.ui(
            14,
            19,
            FontWeight.w500,
            color: colors.mutedForeground,
          ),
        ),
      ],
    );
  }
}

/// 05 New-device sign in: same username + password, house restores, the
/// other device is signed out (server revokes its session).
class NewDeviceSignInPage extends StatefulWidget {
  final void Function(String username, String password) onSignIn;
  final String initialUsername;
  final VoidCallback? onUseRecoveryCode;
  final String? errorText;

  const NewDeviceSignInPage({
    super.key,
    required this.onSignIn,
    this.initialUsername = '',
    this.onUseRecoveryCode,
    this.errorText,
  });

  @override
  State<NewDeviceSignInPage> createState() => _NewDeviceSignInPageState();
}

class _NewDeviceSignInPageState extends State<NewDeviceSignInPage> {
  late final _username = TextEditingController(
    // shortcut: demo name until the gate passes the known username.
    text: widget.initialUsername.isEmpty
        ? Demo.selfName.toLowerCase()
        : widget.initialUsername,
  );
  final _password = TextEditingController();

  bool get _ready =>
      _username.text.trim().isNotEmpty && _password.text.isNotEmpty;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    if (_ready) widget.onSignIn(_username.text.trim(), _password.text);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return _Page(
      children: [
        Row(
          children: [
            const BirdhouseMark(size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Wordmark(size: 24),
                  Text(
                    AppConfig.tagline,
                    style: Nest.ui(
                      14,
                      18,
                      FontWeight.w500,
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: Nest.partnerA(context).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                'New device',
                style: Nest.ui(
                  13,
                  17,
                  FontWeight.w700,
                  color: Nest.partnerAText(context),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 34),
        const _Headline('New phone,\nsame house'),
        const SizedBox(height: 8),
        const _Sub(
          'Sign in and your house restores from your server. Drawings, '
          'notes, plans and your streak all come back with you.',
        ),
        const SizedBox(height: 26),
        _Field(
          label: 'Username',
          controller: _username,
          hint: 'Your username',
          autofillHints: const [AutofillHints.username],
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 18),
        _Field(
          label: 'Password',
          controller: _password,
          hint: 'Your password',
          password: true,
          autofillHints: const [AutofillHints.password],
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 24),
        const _NoteCard(
          icon: Icons.smartphone_outlined,
          title: 'One device at a time',
          body:
              'Signing in here signs out your other device. Your partner '
              'stays signed in on theirs.',
        ),
        if (widget.errorText != null) ...[
          const SizedBox(height: 14),
          _ErrorText(widget.errorText!),
        ],
        const Spacer(),
        const SizedBox(height: 16),
        _Button(label: 'Sign in and restore', onTap: _ready ? _submit : null),
        const SizedBox(height: 16),
        Center(
          child: Text.rich(
            TextSpan(
              text: 'Forgot your password? ',
              children: [
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: _Link(
                    'Use your recovery code',
                    onTap:
                        widget.onUseRecoveryCode ??
                        () => _recoveryHelp(context),
                  ),
                ),
              ],
            ),
            style: Nest.ui(
              14,
              19,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
        ),
      ],
    );
  }
}

// Shared pieces, matching login.html and pairing_page.dart.

void _snack(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
  );
}

/// There is no email reset; the recovery code is the only way back.
/// shortcut: explanation only; the recover endpoint exists but has no
/// screen yet (username + recovery code + new password).
void _recoveryHelp(BuildContext context) {
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Use your recovery code'),
      content: const Text(
        'There is no email reset. The recovery code you saved at setup is '
        'the only way back into your house if you forget your password.\n\n'
        'If you are still signed in on another device, you can make a new '
        'recovery code in Profile.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

Color _strongLine(BuildContext context) =>
    MediaQuery.platformBrightnessOf(context) == Brightness.dark
    ? Nest.n700
    : Nest.n200;

class _Page extends StatelessWidget {
  final List<Widget> children;
  const _Page({required this.children});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: IntrinsicHeight(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 14, 24, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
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

class _Headline extends StatelessWidget {
  final String text;
  final double size;
  const _Headline(this.text, {this.size = 32});

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Nest.display(
        size,
        size * 1.16,
        FontWeight.w800,
        color: context.theme.colors.foreground,
      ),
    );
  }
}

class _Sub extends StatelessWidget {
  final String text;
  const _Sub(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Nest.ui(
        15,
        21,
        FontWeight.w500,
        color: context.theme.colors.mutedForeground,
      ),
    );
  }
}

class _CapsLabel extends StatelessWidget {
  final String text;
  const _CapsLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: Nest.ui(
        13,
        17,
        FontWeight.w600,
        color: context.theme.colors.mutedForeground,
      ).copyWith(letterSpacing: 1),
    );
  }
}

class _BackLink extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _BackLink(this.label, {required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Text(
            '‹ $label',
            style: Nest.ui(
              16,
              21,
              FontWeight.w600,
              color: context.theme.colors.mutedForeground,
            ),
          ),
        ),
      ),
    );
  }
}

class _Steps extends StatelessWidget {
  final int step;
  final String label;
  const _Steps({required this.step, required this.label});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Column(
      children: [
        const SizedBox(height: 22),
        Row(
          children: [
            for (final index in [1, 2, 3]) ...[
              if (index > 1) const SizedBox(width: 6),
              Expanded(
                child: Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: index <= step
                        ? Nest.partnerA(context)
                        : colors.border,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Text(
              label,
              style: Nest.ui(
                13,
                17,
                FontWeight.w600,
                color: colors.mutedForeground,
              ),
            ),
            const Spacer(),
            Text(
              'Step $step of 3',
              style: Nest.ui(
                13,
                17,
                FontWeight.w600,
                color: colors.mutedForeground,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Field extends StatefulWidget {
  final String label;
  final TextEditingController controller;
  final String hint;
  final bool password;
  final Widget? trailing;
  final List<String>? autofillHints;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  const _Field({
    required this.label,
    required this.controller,
    required this.hint,
    this.password = false,
    this.trailing,
    this.autofillHints,
    this.textInputAction = TextInputAction.next,
    this.onChanged,
    this.onSubmitted,
  });

  @override
  State<_Field> createState() => _FieldState();
}

class _FieldState extends State<_Field> {
  bool _obscured = true;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: colors.border, width: 1.5),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: Nest.ui(14, 18, FontWeight.w600, color: colors.foreground),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: widget.controller,
          obscureText: widget.password && _obscured,
          obscuringCharacter: '•',
          autocorrect: false,
          enableSuggestions: !widget.password,
          autofillHints: widget.autofillHints,
          textInputAction: widget.textInputAction,
          inputFormatters: widget.password
              ? null
              : [FilteringTextInputFormatter.deny(RegExp(r'\s'))],
          style: Nest.ui(16, 20, FontWeight.w500, color: colors.foreground),
          decoration: InputDecoration(
            hintText: widget.hint,
            hintStyle: Nest.ui(
              16,
              20,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 17,
            ),
            enabledBorder: border,
            border: border,
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Nest.partnerA(context), width: 2),
            ),
            suffixIcon: widget.password
                ? TextButton(
                    onPressed: () => setState(() => _obscured = !_obscured),
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.only(right: 16),
                    ),
                    child: Text(
                      _obscured ? 'Show' : 'Hide',
                      style: Nest.ui(
                        14,
                        18,
                        FontWeight.w700,
                        color: Nest.partnerAText(context),
                      ),
                    ),
                  )
                : widget.trailing,
            suffixIconConstraints: const BoxConstraints(minHeight: 0),
          ),
          onChanged: widget.onChanged,
          onSubmitted: widget.onSubmitted,
        ),
      ],
    );
  }
}

class _Button extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool ghost;
  final IconData? icon;

  const _Button({
    required this.label,
    required this.onTap,
    this.ghost = false,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return FilledButton(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        backgroundColor: ghost ? colors.muted : colors.foreground,
        foregroundColor: ghost ? colors.foreground : colors.background,
        disabledBackgroundColor: colors.muted,
        disabledForegroundColor: colors.mutedForeground,
        shape: const StadiumBorder(),
        elevation: 0,
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 19),
              const SizedBox(width: 8),
            ],
            Text(label, style: Nest.ui(16, 20, FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

class _Link extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final double size;
  const _Link(this.label, {required this.onTap, this.size = 15});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
        child: Text(
          label,
          style: Nest.ui(
            size,
            size * 1.27,
            FontWeight.w700,
            color: Nest.partnerAText(context),
          ),
        ),
      ),
    );
  }
}

class _NoteCard extends StatelessWidget {
  final String title;
  final String body;
  final IconData? icon;
  final bool warn;

  const _NoteCard({
    required this.title,
    required this.body,
    this.icon,
    this.warn = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: warn
            ? Nest.partnerB(context).withValues(alpha: 0.14)
            : colors.muted,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: colors.background,
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: warn
                ? Text(
                    '!',
                    style: Nest.display(
                      20,
                      24,
                      FontWeight.w800,
                      color: Nest.partnerBText(context),
                    ),
                  )
                : Icon(icon, size: 20, color: colors.foreground),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Nest.ui(
                    16,
                    21,
                    FontWeight.w600,
                    color: colors.foreground,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  body,
                  style: Nest.ui(
                    14,
                    20,
                    FontWeight.w500,
                    color: colors.foreground.withValues(alpha: 0.72),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorText extends StatelessWidget {
  final String text;
  const _ErrorText(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Nest.ui(
        14,
        19,
        FontWeight.w600,
        color: context.theme.colors.destructive,
      ),
    );
  }
}

class _CodeBoxes extends StatelessWidget {
  final String code;
  final int? activeIndex;
  const _CodeBoxes({required this.code, this.activeIndex});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Row(
      children: [
        for (final index in [0, 1, 2, 3, 4, 5, 6, 7]) ...[
          if (index > 0) const SizedBox(width: 8),
          Expanded(
            child: Container(
              height: 64,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colors.background,
                border: Border.all(
                  color: index == activeIndex
                      ? Nest.partnerA(context)
                      : index < code.length
                      ? colors.foreground
                      : _strongLine(context),
                  width: 2,
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: index < code.length
                  ? FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        code[index],
                        style: Nest.display(
                          29,
                          34,
                          FontWeight.w800,
                          color: colors.foreground,
                        ),
                      ),
                    )
                  : index == activeIndex
                  ? Container(
                      width: 2.5,
                      height: 28,
                      decoration: BoxDecoration(
                        color: Nest.partnerA(context),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    )
                  : null,
            ),
          ),
        ],
      ],
    );
  }
}
