import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';
import 'package:share_plus/share_plus.dart';

import 'api_client.dart';
import 'app_config.dart';
import 'feel.dart';
import 'pair_link.dart';
import 'theme.dart';
import 'ui_kit.dart';
import 'widgets.dart';

/// Auth: username + password is the whole account. No email, no PIN.
///
/// Screens: sign in, create account
/// (step 1), recovery code (step 2), pairing invite (step 3), and the
/// new-device restore variant of sign in.
///
/// Integration point (main.dart `_Gate`): `AuthFlow(onComplete: ...)`, with
/// `startAtPairing` when a restored session has no partner yet.
/// Individual pages are public too, if the gate ever needs one alone.
///
/// Wired to the server via api_client.dart when AppConfig.serverUrl is
/// set: register/login, real recovery + invite codes, pairing join and
/// regenerate. The server owns hashing, uniqueness, lockout and code
/// expiry; the client never hashes or stores the password.
/// Without a server configured the flow shows a "server not configured"
/// screen instead of fake codes, so a real couple never lands in fake
/// data unknowingly.
class AuthFlow extends StatefulWidget {
  /// Called once the user is in: signed in, restored, paired, or pairing
  /// skipped for later.
  final VoidCallback onComplete;

  /// Start on the pair-up step: a restored session that has no partner yet.
  final bool startAtPairing;

  /// Extra hook after a successful sign in / account creation.
  final void Function(String username, String password)? onSignIn;
  final void Function(String username, String password)? onCreateAccount;

  /// Server username check. Null means format-only, assumed available.
  final Future<bool> Function(String username)? checkUsernameAvailability;

  /// Return the new invite code; the old one is inert from that moment.
  final FutureOr<String?> Function()? onRegenerateInviteCode;

  /// An invite code opened from a pair link or QR before this flow
  /// started; prefilled on the pairing step, never auto-joined.
  final String? initialPairCode;

  const AuthFlow({
    super.key,
    required this.onComplete,
    this.startAtPairing = false,
    this.onSignIn,
    this.onCreateAccount,
    this.checkUsernameAvailability,
    this.onRegenerateInviteCode,
    this.initialPairCode,
  });

  @override
  State<AuthFlow> createState() => _AuthFlowState();
}

enum _Step { signIn, create, recovery, firstRun, pairing, recover }

class _AuthFlowState extends State<AuthFlow> {
  late _Step _step = widget.startAtPairing ? _Step.pairing : _Step.signIn;
  String _username = '';
  String _recoveryCode = '';
  String _inviteCode = '';
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Restored session with no partner: show whatever the server can give
    // this account, which is the "make a new code" affordance.
    if (widget.startAtPairing && api.configured) _loadInviteCode();
  }

  String _message(Object e) =>
      e is ApiException ? e.message : 'Something went wrong. Try again.';

  /// The device's IANA timezone, or null when it cannot be read.
  static Future<String?> deviceTimezone() async {
    try {
      final dynamic tz = await FlutterTimezone.getLocalTimezone();
      final name = tz is String ? tz : tz.identifier as String;
      return name.isEmpty ? null : name;
    } catch (_) {
      return null;
    }
  }

  Future<void> _signedIn(String username, String password) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await api.login(username, password);
      widget.onSignIn?.call(username, password);
      final tz = await deviceTimezone();
      if (tz != null) {
        try {
          await api.setTimezone(tz);
        } catch (_) {
          // The server's fallback offset still applies until next resume.
        }
      }
      final me = await api.me();
      if (!mounted) return;
      Feel.play(Sfx.confirm);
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
      Feel.play(Sfx.error);
      if (mounted) setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _created(String username, String password) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _recoveryCode = await api.register(
        username,
        password,
        timezone: await deviceTimezone(),
      );
      widget.onCreateAccount?.call(username, password);
      if (mounted) {
        Feel.play(Sfx.confirm);
        setState(() {
          _username = username;
          _step = _Step.recovery;
        });
      }
    } catch (e) {
      Feel.play(Sfx.error);
      if (mounted) setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Invite code for the pairing step. The server stores only a hash, so
  /// an existing house cannot re-show its code. It is not regenerated here
  /// either: regenerating marks the old code inert and deactivates both
  /// members, which would silently kill a code already sent to the partner
  /// every time this account signed in. The page offers "New code" instead,
  /// with the consequences spelled out.
  Future<void> _loadInviteCode() async {
    try {
      final code = await api.pairingCreate();
      if (mounted) setState(() => _inviteCode = code);
    } on ApiException catch (e) {
      if (e.code != 'already_has_house') {
        Feel.play(Sfx.error);
        if (mounted) setState(() => _error = e.message);
        return;
      }
      if (mounted) setState(() => _inviteCode = '');
    }
  }

  /// After a successful recovery: this phone is signed in already, so go to
  /// the house when paired, or to the pair-up step when not.
  Future<void> _recovered(String username) async {
    try {
      final me = await api.me();
      if (!mounted) return;
      if (me.paired) {
        widget.onComplete();
      } else {
        setState(() {
          _username = username;
          _error = null;
          _step = _Step.pairing;
        });
        await _loadInviteCode();
      }
    } catch (e) {
      Feel.play(Sfx.error);
      if (mounted) setState(() => _error = _message(e));
    }
  }

  Future<void> _saveFirstRun(
    String character,
    String? houseName,
    String? surprise,
  ) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await api.setFirstRun(
        character: character,
        houseName: houseName,
        surprise: surprise,
      );
      if (!mounted) return;
      setState(() {
        _error = null;
        _step = _Step.pairing;
      });
      await _loadInviteCode();
    } catch (e) {
      Feel.play(Sfx.error);
      if (mounted) setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pair(String code) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await api.pairingJoin(code);
      if (mounted) {
        Feel.play(Sfx.confirm);
        widget.onComplete();
      }
    } catch (e) {
      Feel.play(Sfx.error);
      if (mounted) setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!api.configured) {
      final colors = context.theme.colors;
      return _Page(
        children: [
          const SizedBox(height: 14),
          const Center(child: BirdhouseMark(size: 88)),
          const SizedBox(height: 16),
          const Center(child: Wordmark(size: 34)),
          const SizedBox(height: 28),
          _Headline('No house server connected', size: 30),
          const SizedBox(height: 12),
          Center(
            child: Text(
              'Ask the person who set up Birdhouse for help signing in.',
              textAlign: TextAlign.center,
              style: Nest.ui(
                15,
                21,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
          ),
        ],
      );
    }
    return switch (_step) {
      _Step.signIn => SignInPage(
        errorText: _error,
        onSignIn: _signedIn,
        onForgotPassword: () => setState(() {
          _error = null;
          _step = _Step.recover;
        }),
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
        onContinue: () => setState(() {
          _error = null;
          _step = _Step.firstRun;
        }),
      ),
      _Step.firstRun => FirstRunFlow(
        busy: _busy,
        errorText: _error,
        onBack: () => setState(() {
          _error = null;
          _step = _Step.recovery;
        }),
        onDone: _saveFirstRun,
      ),
      _Step.pairing => PairingInvitePage(
        inviteCode: _inviteCode,
        errorText: _error,
        initialPartnerCode: widget.initialPairCode,
        backLabel: widget.startAtPairing ? 'Sign in' : 'Recovery code',
        onBack: () => setState(() {
          _error = null;
          // A restored session has no recovery step behind it.
          _step = widget.startAtPairing ? _Step.signIn : _Step.recovery;
        }),
        onPair: _pair,
        onSkip: widget.onComplete,
        onRegenerateCode: () async {
          final next = await widget.onRegenerateInviteCode?.call();
          if (next != null && next.isNotEmpty) return next;
          try {
            final code = await api.pairingRegenerate();
            if (mounted) setState(() => _inviteCode = code);
            return code;
          } catch (e) {
            Feel.play(Sfx.error);
            if (mounted) setState(() => _error = _message(e));
            return null;
          }
        },
      ),
      _Step.recover => RecoverPasswordPage(
        initialUsername: _username,
        onRecovered: _recovered,
        onBack: () => setState(() {
          _error = null;
          _step = _Step.signIn;
        }),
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
          icon: Icons.person_outline,
          title: 'Your username is your sign-in name',
          body:
              'Your partner sees this username inside your house. Pick one you are happy to share with them.',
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
        'That username format is valid.',
        colors.mutedForeground,
      ),
      _Availability.checking => ('Checking the format…', colors.mutedForeground),
      _Availability.taken => (
        '$username is taken. Try another.',
        colors.destructive,
      ),
      _Availability.invalid => (
        'Use 3 to 32 letters, numbers, dots, dashes or underscores.',
        colors.destructive,
      ),
      _Availability.unknown => (
        'Could not check that format. Try again.',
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
    if (mounted) {
      Feel.play(Sfx.confirm);
      _snack(context, 'Recovery code copied.');
    }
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
                'Your recovery code',
                style: Nest.ui(
                  13,
                  17,
                  FontWeight.w600,
                  color: colors.background.withValues(alpha: 0.6),
                ),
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
                'For username ${widget.username}. Shown once.',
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
                onTap:
                    widget.onSaveCode ??
                    () => SharePlus.instance.share(
                      ShareParams(
                        text:
                            'Birdhouse recovery code for ${widget.username}: '
                            '${widget.recoveryCode}\n\n'
                            'Keep it somewhere safe: it is the only way back '
                            'in if you forget your password.',
                      ),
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
            onTap: () {
              Feel.play(Sfx.toggle);
              setState(() => _saved = !_saved);
            },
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

/// First-run guide for a new account: pick a character, name the house and
/// leave one surprise for the partner. Each step keeps the house style and
/// can go back. The parent saves the choices and then opens the existing
/// pairing step; sign-in and pairing rules do not change.
class FirstRunFlow extends StatefulWidget {
  /// Saves the choices, then moves the parent to the pairing step.
  final Future<void> Function(
    String character,
    String? houseName,
    String? surprise,
  )
  onDone;
  final VoidCallback onBack;
  final bool busy;
  final String? errorText;

  const FirstRunFlow({
    super.key,
    required this.onDone,
    required this.onBack,
    this.busy = false,
    this.errorText,
  });

  @override
  State<FirstRunFlow> createState() => _FirstRunFlowState();
}

class _FirstRunFlowState extends State<FirstRunFlow> {
  int _step = 0;
  String? _character;
  late final _house = TextEditingController(text: 'Our house');
  final _surprise = TextEditingController();

  @override
  void dispose() {
    _house.dispose();
    _surprise.dispose();
    super.dispose();
  }

  void _next() {
    if (widget.busy) return;
    Feel.play(Sfx.tap);
    setState(() => _step++);
  }

  void _back() {
    if (widget.busy) return;
    setState(() => _step--);
  }

  String get _stepLabel => switch (_step) {
    0 => 'Your character',
    1 => 'Your house',
    _ => 'First surprise',
  };

  void _finish({required bool withSurprise}) {
    final pick = _character;
    if (pick == null || widget.busy) return;
    final house = _house.text.trim();
    final note = withSurprise ? _surprise.text.trim() : '';
    widget.onDone(pick, house.isEmpty ? null : house, note.isEmpty ? null : note);
  }

  @override
  Widget build(BuildContext context) {
    if (_step == 0) return _characterStep(context);
    if (_step == 1) return _houseStep(context);
    return _surpriseStep(context);
  }

  Widget _characterStep(BuildContext context) {
    final colors = context.theme.colors;
    final picked = characterById(_character);
    return _Page(
      children: [
        _BackLink('Recovery code', onTap: widget.onBack),
        _Steps(step: 1, label: _stepLabel),
        const SizedBox(height: 24),
        const _Headline('Pick your\ncharacter'),
        const SizedBox(height: 8),
        const _Sub(
          'This is you in the house. Your partner picks their own.'
        ),
        const SizedBox(height: 22),
        for (final c in characters) ...[
          Semantics(
            button: true,
            selected: _character == c.id,
            label: '${c.name}, ${c.blurb}',
            child: InkWell(
              onTap: () {
                Feel.play(Sfx.toggle);
                setState(() => _character = c.id);
              },
              borderRadius: BorderRadius.circular(18),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: _character == c.id
                      ? c.color.withValues(alpha: 0.14)
                      : colors.muted,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: _character == c.id ? c.color : colors.border,
                    width: 2,
                  ),
                ),
                child: Row(
                  children: [
                    CharacterAvatar(
                      character: c.id,
                      initial: c.name[0],
                      color: Nest.partnerA(context),
                      size: 48,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            c.name,
                            style: Nest.ui(
                              17,
                              22,
                              FontWeight.w700,
                              color: colors.foreground,
                            ),
                          ),
                          const SizedBox(height: 2),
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
                    if (_character == c.id)
                      Icon(Icons.check, color: c.color, size: 24),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        const SizedBox(height: 8),
        const _NoteCard(
          icon: Icons.people_outline,
          title: 'Two characters, one house',
          body:
              'You can change this later. Your partner sees your pick on Home.',
        ),
        const Spacer(),
        const SizedBox(height: 16),
        _Button(
          label: 'Continue',
          onTap: _character == null ? null : _next,
        ),
        if (picked == null) ...[
          const SizedBox(height: 10),
          Center(
            child: Text(
              'Pick one of the four to continue.',
              style: Nest.ui(
                14,
                19,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _houseStep(BuildContext context) {
    final colors = context.theme.colors;
    final picked = characterById(_character);
    return _Page(
      children: [
        _BackLink('Character', onTap: _back),
        _Steps(step: 2, label: _stepLabel),
        const SizedBox(height: 24),
        const _Headline('Set up\nyour house'),
        const SizedBox(height: 8),
        const _Sub(
          'Give your shared house a name. It shows on Home once you are paired.'
        ),
        const SizedBox(height: 22),
        _Field(
          label: 'House name',
          controller: _house,
          hint: 'Our house',
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 16),
        if (picked != null)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: colors.muted,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              children: [
                CharacterAvatar(
                  character: picked.id,
                  initial: picked.name[0],
                  color: Nest.partnerA(context),
                  size: 44,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Your partner sees you as ${picked.name}.',
                    style: Nest.ui(
                      15,
                      21,
                      FontWeight.w600,
                      color: colors.foreground,
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 18),
        const _NoteCard(
          icon: Icons.home_outlined,
          title: 'A name you both see',
          body:
              'You can keep the default, or use a nickname only the two of you know.',
        ),
        const Spacer(),
        const SizedBox(height: 16),
        _Button(
          label: 'Continue',
          onTap: _house.text.trim().isEmpty ? null : _next,
        ),
      ],
    );
  }

  Widget _surpriseStep(BuildContext context) {
    final colors = context.theme.colors;
    return _Page(
      children: [
        _BackLink('House', onTap: _back),
        _Steps(step: 3, label: _stepLabel),
        const SizedBox(height: 24),
        const _Headline('Prepare a\nsurprise'),
        const SizedBox(height: 8),
        const _Sub(
          'Write a short note for your partner. It stays sealed until you pair, '
          'then it arrives as your first love note.'
        ),
        const SizedBox(height: 22),
        const _FieldLabel('Your note'),
        const SizedBox(height: 8),
        TextField(
          controller: _surprise,
          maxLines: 4,
          maxLength: 500,
          textCapitalization: TextCapitalization.sentences,
          style: Nest.ui(16, 22, FontWeight.w500, color: colors.foreground),
          decoration: InputDecoration(
            hintText: 'Something you want them to read first.',
            hintStyle: Nest.ui(
              16,
              22,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 15,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: colors.border, width: 1.5),
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: colors.border, width: 1.5),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Nest.partnerA(context), width: 2),
            ),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 6),
        const _NoteCard(
          icon: Icons.mark_email_unread_outlined,
          title: 'Sealed until you pair',
          body:
              'Your partner gets it the moment your house joins. You can skip '
              'this and send a note later.',
        ),
        if (widget.errorText != null) ...[
          const SizedBox(height: 14),
          _ErrorText(widget.errorText!),
        ],
        const Spacer(),
        const SizedBox(height: 16),
        _Button(
          label: widget.busy ? 'Saving…' : 'Finish setup',
          onTap: widget.busy || _surprise.text.trim().isEmpty
              ? null
              : () => _finish(withSurprise: true),
        ),
        const SizedBox(height: 12),
        Center(
          child: _Link(
            'Skip for now',
            onTap: widget.busy ? () {} : () => _finish(withSurprise: false),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Next, invite your partner to your house.',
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

  /// A code opened from a pair link or QR: prefilled, never auto-joined.
  final String? initialPartnerCode;

  /// Share-sheet hook; receives the current code. Null copies it instead.
  final void Function(String inviteCode)? onShareCode;

  /// Return the new code once the server has made the old one inert.
  final FutureOr<String?> Function()? onRegenerateCode;
  final String? errorText;

  /// What the back link says: a restored session came from sign in, not
  /// from the recovery code.
  final String backLabel;

  const PairingInvitePage({
    super.key,
    required this.inviteCode,
    required this.onPair,
    this.onBack,
    this.onSkip,
    this.onShareCode,
    this.onRegenerateCode,
    this.errorText,
    this.initialPartnerCode,
    this.backLabel = 'Recovery code',
  });

  @override
  State<PairingInvitePage> createState() => _PairingInvitePageState();
}

class _PairingInvitePageState extends State<PairingInvitePage> {
  late String _inviteCode = widget.inviteCode;

  final _partnerCode = TextEditingController();
  final _partnerFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    final initial = widget.initialPartnerCode;
    if (initial != null && initial.isNotEmpty) {
      _partnerCode.text = initial;
    }
  }

  @override
  void didUpdateWidget(PairingInvitePage old) {
    super.didUpdateWidget(old);
    if (widget.inviteCode != old.inviteCode && widget.inviteCode.isNotEmpty) {
      _inviteCode = widget.inviteCode;
    }
    final initial = widget.initialPartnerCode;
    if (initial != null &&
        initial.isNotEmpty &&
        initial != old.initialPartnerCode) {
      _partnerCode.text = initial;
    }
  }

  @override
  void dispose() {
    _partnerCode.dispose();
    _partnerFocus.dispose();
    super.dispose();
  }

  Future<void> _share() async {
    if (_inviteCode.isEmpty) {
      Feel.play(Sfx.error);
      _snack(context, 'Make a new code first, then send it.');
      return;
    }
    if (widget.onShareCode != null) {
      widget.onShareCode!(_inviteCode);
      return;
    }
    // Share sheet: the pair link plus the code as a fallback. The code is
    // the whole invite (single use, 24h); the link only carries it.
    await sharePairInvite(_inviteCode);
  }

  /// Scan the partner's invite QR: fills the code field, never joins.
  Future<void> _scan() async {
    final code = await scanPairCode(context);
    if (code == null || !mounted) return;
    setState(() => _partnerCode.text = code);
    _snack(context, 'Code filled in. Tap Pair our house to join.');
  }

  Future<void> _regenerate() async {
    final confirmed = await confirmSheet(
      context,
      title: 'Make a new code?',
      body:
          'The old code stops working straight away. If you are already '
          'paired, making a new code disconnects both of you.\n\n'
          'Nothing is deleted: your house, drawings, notes and streak stay '
          'exactly as they are, and you reconnect with the new code.',
      confirm: 'New code',
    );
    if (confirmed != true || !mounted) return;
    final next = await widget.onRegenerateCode?.call();
    if (!mounted) return;
    if (next != null && next.isNotEmpty) {
      Feel.play(Sfx.confirm);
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
          _BackLink(widget.backLabel, onTap: widget.onBack!),
        const _Steps(step: 3, label: 'Pair up'),
        const SizedBox(height: 24),
        _Headline(AppConfig.tagline),
        const SizedBox(height: 8),
        const _Sub(
          'Send your partner your code, or enter theirs. Everything you '
          'did before pairing still counts.',
        ),
        const SizedBox(height: 26),
        const _FieldLabel('Your invite code'),
        const SizedBox(height: 12),
        _CodeBoxes(code: _inviteCode),
        const SizedBox(height: 13),
        Row(
          children: [
            Icon(
              _inviteCode.isEmpty ? Icons.info_outline : Icons.schedule,
              size: 18,
              color: colors.mutedForeground,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                // A code cannot be shown twice: only its hash is stored.
                _inviteCode.isEmpty
                    ? 'No live code. Make a new one for your partner.'
                    : 'Expires in 24 hours. Works once.',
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
        if (_inviteCode.isNotEmpty) ...[
          Center(child: PairQrView(code: _inviteCode)),
          const SizedBox(height: 10),
          Text(
            'Your partner can scan this with Birdhouse, or open the '
            'shared link. It carries the same code.',
            textAlign: TextAlign.center,
            style: Nest.ui(
              13,
              18,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 16),
        ],
        _Button(label: 'Share invite code', onTap: _share),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(child: Divider(color: colors.border, thickness: 1.5)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Text(
                'or',
                style: Nest.ui(
                  13,
                  17,
                  FontWeight.w700,
                  color: colors.mutedForeground,
                ),
              ),
            ),
            Expanded(child: Divider(color: colors.border, thickness: 1.5)),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            const Expanded(child: _FieldLabel("Your partner's code")),
            _Link('Scan QR', size: 14, onTap: _scan),
          ],
        ),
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

/// 05 Forgot password: username + recovery code + new password. There is
/// no email reset, so the recovery code is the only way back. On success
/// the server issues a fresh code (shown once) and signs this phone in.
class RecoverPasswordPage extends StatefulWidget {
  final String initialUsername;
  final void Function(String username) onRecovered;
  final VoidCallback onBack;

  const RecoverPasswordPage({
    super.key,
    required this.initialUsername,
    required this.onRecovered,
    required this.onBack,
  });

  @override
  State<RecoverPasswordPage> createState() => _RecoverPasswordPageState();
}

class _RecoverPasswordPageState extends State<RecoverPasswordPage> {
  late final _username = TextEditingController(text: widget.initialUsername);
  final _code = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;
  String? _newCode;
  String _recoveredUser = '';

  bool get _ready =>
      _username.text.trim().isNotEmpty &&
      _code.text.trim().isNotEmpty &&
      _password.text.length >= 10;

  @override
  void dispose() {
    _username.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_ready || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final username = _username.text.trim();
      final code = await api.recover(
        username,
        _code.text.trim(),
        _password.text,
      );
      if (!mounted) return;
      setState(() {
        _newCode = code;
        _recoveredUser = username;
        _busy = false;
      });
      Feel.play(Sfx.confirm);
    } catch (e) {
      if (mounted) {
        Feel.play(Sfx.error);
        setState(() {
          _busy = false;
          _error = e is ApiException
              ? e.message
              : 'Could not recover. Try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final code = _newCode;
    if (code != null) {
      return _Page(
        children: [
          const SizedBox(height: 14),
          const _Headline('Your new\nrecovery code'),
          const SizedBox(height: 8),
          const _Sub(
            'Your password is changed and this phone is signed in. The old '
            'recovery code is dead. Save this one somewhere safe.',
          ),
          const SizedBox(height: 22),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
            decoration: BoxDecoration(
              color: colors.foreground,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Your new recovery code',
                  style: Nest.ui(
                    12,
                    16,
                    FontWeight.w700,
                    color: colors.background.withValues(alpha: 0.7),
                  ),
                ),
                const SizedBox(height: 8),
                SelectableText(
                  code,
                  style: Nest.display(
                    24,
                    29,
                    FontWeight.w800,
                    color: colors.background,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _Button(
            label: 'Copy code',
            ghost: true,
            icon: Icons.content_copy_outlined,
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: code));
              if (context.mounted) {
                Feel.play(Sfx.confirm);
                _snack(context, 'Recovery code copied.');
              }
            },
          ),
          const Spacer(),
          _Button(
            label: 'Continue',
            onTap: () => widget.onRecovered(_recoveredUser),
          ),
        ],
      );
    }
    return _Page(
      children: [
        const SizedBox(height: 14),
        const _Headline('Use your\nrecovery code'),
        const SizedBox(height: 8),
        const _Sub(
          'There is no email reset. Enter the recovery code you saved at '
          'setup and choose a new password. You will get a fresh recovery '
          'code afterwards.',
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
          label: 'Recovery code',
          controller: _code,
          hint: 'XXXX-XXXX-XXXX-XXXX',
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 18),
        _Field(
          label: 'New password',
          controller: _password,
          hint: 'At least 10 characters',
          password: true,
          autofillHints: const [AutofillHints.newPassword],
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
        ),
        if (_error != null) ...[
          const SizedBox(height: 14),
          _ErrorText(_error!),
        ],
        const Spacer(),
        const SizedBox(height: 16),
        _Button(
          label: _busy ? 'Checking…' : 'Set new password',
          onTap: _ready && !_busy ? _submit : null,
        ),
        const SizedBox(height: 12),
        Center(child: _Link('Back to sign in', onTap: widget.onBack)),
      ],
    );
  }
}

// Shared pieces, matching login.html.

void _snack(BuildContext context, String message) =>
    showToast(context, message);

/// There is no email reset; the recovery code is the only way back.
/// (Sign-in links to [RecoverPasswordPage] through `onForgotPassword`.)
Future<void> _recoveryHelp(BuildContext context) async {
  await showAppSheet<void>(
    context,
    builder: (context) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHeader(
            'Use your recovery code',
            body:
                'There is no email reset. The recovery code you saved at setup is '
                'the only way back into your house if you forget your password.\n\n'
                'If you are still signed in, you can make a new recovery code in '
                'Profile.',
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
              // IntrinsicHeight stays: pages with flex children need a
              // bounded height inside the scroll view. Descendants that
              // contain a LayoutBuilder (the invite QR) must short-circuit
              // intrinsic queries behind tight constraints — see
              // PairQrView in lib/pair_link.dart.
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

class _FieldLabel extends StatelessWidget {
  final String text;
  const _FieldLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Nest.ui(
        13,
        17,
        FontWeight.w600,
        color: context.theme.colors.mutedForeground,
      ),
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
                ? Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: _Link(
                      _obscured ? 'Show' : 'Hide',
                      size: 14,
                      onTap: () {
                        Feel.play(Sfx.toggle);
                        setState(() => _obscured = !_obscured);
                      },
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
    // AppButton has no icon slot, so the few buttons that carry one are
    // drawn in the same house style here.
    if (icon == null) {
      return AppButton(label, onTap: onTap, primary: !ghost);
    }
    final colors = context.theme.colors;
    final enabled = onTap != null;
    final fg = !enabled
        ? colors.mutedForeground
        : ghost
        ? colors.foreground
        : colors.background;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: GestureDetector(
        onTap: enabled
            ? () {
                Feel.play(Sfx.tap);
                onTap!();
              }
            : null,
        child: Container(
          height: 54,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: ghost || !enabled ? colors.muted : colors.foreground,
            borderRadius: BorderRadius.circular(999),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 19, color: fg),
                const SizedBox(width: 8),
                Text(label, style: Nest.ui(16, 20, FontWeight.w600, color: fg)),
              ],
            ),
          ),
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
              // Padding keeps a wide glyph off the border: eight boxes
              // share the row, so a letter at full size would touch it.
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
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
