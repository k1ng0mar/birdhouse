import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:forui/forui.dart';
import 'package:home_widget/home_widget.dart';
import 'package:material_ui/material_ui.dart';

import 'api_client.dart';
import 'app_config.dart';
import 'auth_pages.dart';
import 'create_page.dart';
import 'draw_page.dart';
import 'feel.dart';
import 'games/games_page.dart';
import 'home_page.dart';
import 'live.dart';
import 'notes_page.dart';
import 'pair_link.dart';
import 'plans_page.dart';
import 'profile_page.dart';
import 'push.dart';
import 'seasonal.dart';
import 'session.dart';
import 'theme.dart';
import 'ui_kit.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Session.loadSettings();
  await Feel.load();
  await Advent.load();
  runApp(const BirdhouseApp());
}

bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// A widget tap carries `birdhouse://widget/<kind>`. Canvas opens Draw,
/// plans and memories open Plans; everything else, the love note included
/// (its card on Home opens the notes), lands on Home.
int tabForWidget(Uri? uri) {
  if (uri == null || uri.host != 'widget' || uri.pathSegments.isEmpty) return 0;
  return switch (uri.pathSegments.first) {
    'canvas' => 1,
    'plans-countdown' || 'memories' => 3,
    _ => 0,
  };
}

/// A push carries a type only (audit M2); the tab follows the type.
int tabForPushType(String type) => switch (type) {
  'drawing' => 1,
  'quiz' ||
  'game_invite' ||
  'game_accepted' ||
  'game_turn' ||
  'game_finished' => 2,
  'plan' || 'bucket' || 'memory' || 'promise' => 3,
  'gift' => 0,
  _ => 0,
};

class BirdhouseApp extends StatelessWidget {
  const BirdhouseApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConfig.name,
      debugShowCheckedModeBanner: false,
      builder: (context, child) {
        final brightness = MediaQuery.platformBrightnessOf(context);
        return FTheme(data: Nest.themeData(brightness), child: child!);
      },
      home: const _Gate(),
    );
  }
}

class BirdhouseShell extends StatefulWidget {
  /// Tab to open on, when a widget tap launched the app.
  final int initialTab;

  /// Open the notes thread on launch, for a widget tap that targets a note.
  final bool openNotesOnLaunch;

  /// Back to the sign-in screens; the gate owns that switch.
  final SignOut onSignOut;

  const BirdhouseShell({
    super.key,
    this.initialTab = 0,
    this.openNotesOnLaunch = false,
    required this.onSignOut,
  });

  @override
  State<BirdhouseShell> createState() => _BirdhouseShellState();
}

class _BirdhouseShellState extends State<BirdhouseShell>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late int _tab = widget.initialTab;
  // d3motion tab change: one 350ms settle curve, content slides a hair in
  // the direction of travel while the bar stays the anchor.
  late final AnimationController _tabAnim = AnimationController(
    vsync: this,
    duration: NestMotion.settle,
    value: 1,
  );
  late final CurvedAnimation _tabCurve = CurvedAnimation(
    parent: _tabAnim,
    curve: const Cubic(0.22, 0.8, 0.2, 1),
  );
  int _tabDir = 1;
  bool _navTucked = false;
  bool _chromeHidden = false;
  Timer? _idleTimer;
  StreamSubscription<Uri?>? _widgetSub;

  /// One instance per tab, built the first time that tab opens: a tab
  /// switch keeps the page's state (scroll, canvas strokes, loaded data).
  final List<Widget?> _pages = List.filled(_destinations.length, null);

  // Tab 2 is Create (label confirmed R-20): the capture home with Notes |
  // Saved drawings segmented and the canvas pushed, not a tab of its own.
  static const _destinations = [
    NestNavDestination(Icons.home_outlined, 'Home'),
    NestNavDestination(Icons.add_circle_outline, 'Create'),
    NestNavDestination(Icons.sports_esports_outlined, 'Games'),
    NestNavDestination(Icons.calendar_today_outlined, 'Plans'),
    NestNavDestination(Icons.person_outline, 'Profile'),
  ];

  @override
  void initState() {
    super.initState();
    _armIdleTimer();
    WidgetsBinding.instance.addObserver(this);
    // Taps on a home-screen widget while the app is already running.
    if (_android) _widgetSub = HomeWidget.widgetClicked.listen(_openWidget);
    // Push: init and route taps; register the token if it was granted.
    Live.start();
    if (api.configured) {
      PushService.onOpen = _openPush;
      unawaited(PushService.init());
      unawaited(PushService.registerToken());
    }
    if (widget.openNotesOnLaunch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openNotes();
      });
    }
  }

  @override
  void dispose() {
    _tabAnim.dispose();
    _tabCurve.dispose();
    _widgetSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    Live.stop();
    _idleTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The partner may have answered, sent a note or booked a plan meanwhile.
    // While away, push is the wake-up; the socket is for an open app.
    if (state == AppLifecycleState.resumed) {
      // A fresh socket asks for a quiet refresh on 'connected'; only refresh
      // directly when no socket started or one was already running.
      final wasRunning = Live.running;
      final started = Live.start();
      if (wasRunning || !started) unawaited(Session.refresh());
    } else if (state == AppLifecycleState.paused) {
      Live.stop();
    }
  }

  void _goTo(int tab) {
    if (!mounted) return;
    if (tab != _tab) {
      Feel.buzz(Buzz.tick);
      _tabDir = tab > _tab ? 1 : -1;
      if (MediaQuery.disableAnimationsOf(context)) {
        _tabAnim.value = 1;
      } else {
        _tabAnim.forward(from: 0);
      }
    }
    setState(() => _tab = tab);
  }

  void _chrome(bool hidden) {
    if (mounted && _chromeHidden != hidden) {
      setState(() => _chromeHidden = hidden);
    }
  }

  Widget _page(int index) => _pages[index] ??= switch (index) {
    0 => HomePage(onNavigate: _goTo),
    1 => const CreatePage(),
    2 => const GamesPage(),
    3 => const PlansPage(),
    _ => ProfilePage(onSignOut: widget.onSignOut),
  };

  void _openWidget(Uri? uri) {
    if (!mounted) return;
    setState(() => _tab = tabForWidget(uri));
    final kind = uri?.pathSegments.firstOrNull;
    if (uri?.host == 'widget' && kind == 'love-note') _openNotes();
    // The canvas widget opens the canvas itself, pushed from Create.
    if (uri?.host == 'widget' && kind == 'canvas') _openCanvas();
  }

  /// The canvas widget: straight onto the drawing surface.
  void _openCanvas() {
    Navigator.of(context).popUntil((route) => route.isFirst);
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => DrawPage(onFullscreenChanged: _chrome),
        ),
      ),
    );
  }

  void _openPush(String type) {
    if (!mounted) return;
    setState(() => _tab = tabForPushType(type));
    if (type == 'note') _openNotes();
  }

  /// A note push or the love-note widget goes straight to the thread.
  void _openNotes() {
    if (!api.configured) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    unawaited(
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const NotesPage())),
    );
  }

  /// After a few seconds of inactivity the bar collapses to the
  /// active icon alone, which takes less room than the full bar. Any touch
  /// brings the bar back.
  void _armIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && !_chromeHidden) setState(() => _navTucked = true);
    });
  }

  void _wake() {
    if (_navTucked) setState(() => _navTucked = false);
    _armIdleTimer();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Listener(
      onPointerDown: (_) => _wake(),
      // Snow sits over everything and takes no touches (spec 13); the
      // passthrough fit keeps the scaffold's layout exactly as it was.
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          FScaffold(
            childPad: false,
            footer: _chromeHidden
                ? null
                : TweenAnimationBuilder<double>(
                    tween: Tween(end: _navTucked ? 0.0 : 1.0),
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : NestMotion.tuck,
                    curve: Curves.easeOutCubic,
                    builder: (context, t, child) => ClipRect(
                      child: Align(
                        alignment: Alignment.topCenter,
                        heightFactor: t,
                        child: child,
                      ),
                    ),
                    child: NestNavBar(
                      destinations: _destinations,
                      index: _tab,
                      onChange: _goTo,
                    ),
                  ),
            child: SafeArea(
              child: FadeTransition(
                opacity: _tabCurve,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: Offset(_tabDir * 0.03, 0),
                    end: Offset.zero,
                  ).animate(_tabCurve),
                  child: IndexedStack(
                    index: _tab,
                    children: [
                      for (var i = 0; i < _destinations.length; i++)
                        // Only the open tab and the ones opened before are
                        // built: a tab's page is kept mounted from its first
                        // visit on.
                        _pages[i] != null || i == _tab
                            ? _page(i)
                            : const SizedBox.shrink(),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (Seasonal.inSeason())
            const Positioned.fill(child: IgnorePointer(child: Snowfall())),
          // Collapsed, the bar is one floating icon over the page: no
          // footer strip, no border line, no label.
          if (!_chromeHidden) _tuckedButton(colors),
        ],
      ),
    );
  }

  /// The collapsed bar: the active tab's icon alone, floating where that
  /// tab sits in the full bar. A tap brings the full bar back.
  Widget _tuckedButton(FColors colors) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Positioned(
      left: 16,
      right: 16,
      bottom: MediaQuery.of(context).viewPadding.bottom + 12,
      child: AnimatedSlide(
        duration: reduce
            ? Duration.zero
            : NestMotion.tuck,
        curve: Curves.easeOutCubic,
        offset: _navTucked ? Offset.zero : const Offset(0, 1.4),
        child: AnimatedOpacity(
          duration: reduce
              ? Duration.zero
              : const Duration(milliseconds: 160),
          opacity: _navTucked ? 1 : 0,
          child: IgnorePointer(
            ignoring: !_navTucked,
            child: Align(
        alignment: Alignment(-1 + _tab * 0.5, 0),
        heightFactor: 1,
        child: NestNavBar(
          destinations: _destinations,
          index: _tab,
          tucked: true,
          onExpand: () {
            Feel.buzz(Buzz.tick);
            _wake();
          },
        ),
        ),
      ),
    ),
  ),
  );
  }
}

enum _Phase { restoring, auth, shell, unreachable }

/// Username+password account, then pairing. With a server configured the
/// stored session is restored first, so the app opens in the shell instead
/// of asking for the password again; with no server the auth screen just
/// says the server is not configured.
class _Gate extends StatefulWidget {
  const _Gate();

  @override
  State<_Gate> createState() => _GateState();
}

class _GateState extends State<_Gate> {
  _Phase _phase = _Phase.restoring;
  String _error = '';
  int _tab = 0;
  bool _notesOnLaunch = false;

  /// True when a restored session exists but has no partner yet, so the
  /// session continues at the pair-up step rather than at sign in.
  bool _pairingOnly = false;
  // A pair link (birdhouse://pair/<code>) opened before or during auth:
  // prefilled on the pairing step, never auto-joined.
  final _appLinks = AppLinks();
  StreamSubscription<Uri>? _linkSub;
  String? _pairCodeFromLink;

  @override
  void initState() {
    super.initState();
    Session.revision.addListener(_onRevision);
    unawaited(_initPairLinks());
    unawaited(_start());
  }

  @override
  void dispose() {
    Session.revision.removeListener(_onRevision);
    _linkSub?.cancel();
    super.dispose();
  }

  Future<void> _initPairLinks() async {
    try {
      final initial = await _appLinks.getInitialLink();
      if (initial != null) _handlePairLink(initial);
      _linkSub = _appLinks.uriLinkStream.listen(_handlePairLink);
    } catch (_) {
      // No link support on this platform: typed codes still work.
    }
  }

  void _handlePairLink(Uri uri) {
    final code = parsePairLink(uri.toString());
    if (code == null || !mounted) return;
    // Already in a house: the invite cannot apply, and nothing here
    // claims otherwise. Signed-out users keep the code through sign-in.
    if (_phase == _Phase.shell) return;
    setState(() => _pairCodeFromLink = code);
  }

  void _onRevision() {
    if (!mounted || _phase != _Phase.shell || Couple.paired) return;
    // The partner unlinked the house while this phone was open: close any
    // pushed screen above the shell and continue at the pair-up step.
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() {
      _phase = _Phase.auth;
      _pairingOnly = true;
      _notesOnLaunch = false;
    });
  }

  Future<void> _start() async {
    if (!api.configured) {
      // No server built in: the auth screen says so instead of running on
      // stand-in data.
      if (mounted) setState(() => _phase = _Phase.auth);
      return;
    }
    await _readWidgetLaunch();
    if (!await api.hasSession) {
      if (mounted) setState(() => _phase = _Phase.auth);
      return;
    }
    try {
      final me = await Session.restore();
      if (!mounted) return;
      setState(() {
        // A house with no partner yet continues at the pair-up step rather
        // than at sign in: the session is already valid.
        _phase = me.paired ? _Phase.shell : _Phase.auth;
        _pairingOnly = !me.paired;
      });
      if (me.paired) unawaited(Session.publishWidgets());
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'offline') {
        // Never fall back to stand-in data behind a real couple's back.
        setState(() {
          _phase = _Phase.unreachable;
          _error = e.message;
        });
        return;
      }
      await api.forgetSession();
      if (mounted) setState(() => _phase = _Phase.auth);
    } catch (_) {
      // Anything unexpected at launch lands on the sign-in screens rather
      // than a blank gate.
      if (mounted) setState(() => _phase = _Phase.auth);
    }
  }

  Future<void> _readWidgetLaunch() async {
    if (!_android) return;
    try {
      final uri = await HomeWidget.initiallyLaunchedFromHomeWidget();
      _tab = tabForWidget(uri);
      _notesOnLaunch =
          uri?.host == 'widget' &&
          uri?.pathSegments.firstOrNull == 'love-note';
    } catch (_) {
      // No widget tap: open on Home.
    }
  }

  Future<void> _enterShell() async {
    if (api.configured) {
      try {
        await Session.restore();
      } on ApiException catch (e) {
        // Never enter the shell on a failed read: the couple is still empty
        // and the widgets would publish blank names.
        if (!mounted) return;
        setState(() {
          _phase = _Phase.unreachable;
          _error = e.message;
        });
        return;
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _phase = _Phase.unreachable;
          _error = 'Could not load your house.';
        });
        return;
      }
      unawaited(Session.publishWidgets());
    }
    if (!mounted) return;
    setState(() {
      _phase = _Phase.shell;
      _pairingOnly = false;
    });
  }

  Future<void> _signOut({bool everywhere = false}) async {
    await Session.signOut(everywhere: everywhere);
    if (!mounted) return;
    setState(() {
      _phase = _Phase.auth;
      _pairingOnly = false;
      _notesOnLaunch = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return switch (_phase) {
      _Phase.restoring => const _Splash(),
      _Phase.unreachable => _Unreachable(
        message: _error,
        onRetry: () {
          setState(() => _phase = _Phase.restoring);
          unawaited(_start());
        },
        onSignIn: () async {
          await api.forgetSession();
          if (!mounted) return;
          setState(() => _phase = _Phase.auth);
        },
      ),
      _Phase.shell => BirdhouseShell(
        initialTab: _tab,
        openNotesOnLaunch: _notesOnLaunch,
        onSignOut: ({everywhere = false}) =>
            unawaited(_signOut(everywhere: everywhere)),
      ),
      _Phase.auth => AuthFlow(
        startAtPairing: _pairingOnly,
        initialPairCode: _pairCodeFromLink,
        onComplete: () => unawaited(_enterShell()),
      ),
    };
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Scaffold(
      backgroundColor: colors.background,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BirdhouseMark(size: 88),
            const SizedBox(height: 18),
            const Wordmark(size: 30),
          ],
        ),
      ),
    );
  }
}

/// A stored session whose server cannot be reached. Deliberately not stand-in
/// data: a couple who paired must never be shown someone else's day.
class _Unreachable extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  final VoidCallback onSignIn;

  const _Unreachable({
    required this.message,
    required this.onRetry,
    required this.onSignIn,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: BirdhouseMark(size: 72)),
              const SizedBox(height: 28),
              Text(
                'Your server is out of reach',
                textAlign: TextAlign.center,
                style: Nest.display(
                  26,
                  32,
                  FontWeight.w700,
                  color: colors.foreground,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                message,
                textAlign: TextAlign.center,
                style: Nest.ui(
                  16,
                  24,
                  FontWeight.w400,
                  color: colors.mutedForeground,
                ),
              ),
              const SizedBox(height: 28),
              AppButton('Try again', onTap: onRetry),
              const SizedBox(height: 10),
              AppButton(
                'Sign in with another account',
                primary: false,
                onTap: onSignIn,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
