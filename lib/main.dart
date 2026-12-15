import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'app_config.dart';
import 'draw_page.dart';
import 'games_page.dart';
import 'home_page.dart';
import 'auth_pages.dart';
import 'plans_page.dart';
import 'profile_page.dart';
import 'theme.dart';

void main() {
  runApp(const BirdhouseApp());
}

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
  const BirdhouseShell({super.key});

  @override
  State<BirdhouseShell> createState() => _BirdhouseShellState();
}

class _BirdhouseShellState extends State<BirdhouseShell> {
  int _tab = 0;
  bool _navTucked = false;
  bool _chromeHidden = false;
  Timer? _idleTimer;

  static const _icons = [
    Icons.home_outlined,
    Icons.gesture,
    Icons.sports_esports_outlined,
    Icons.calendar_today_outlined,
    Icons.person_outline,
  ];
  static const _labels = ['Home', 'Draw', 'Games', 'Plans', 'Profile'];

  @override
  void initState() {
    super.initState();
    _armIdleTimer();
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    super.dispose();
  }

  /// Nav ruling: after a few seconds of inactivity the bar tucks under the
  /// active page button, leaving a floating button. Any touch expands it.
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
    final pages = [
      const HomePage(),
      DrawPage(
        onFullscreenChanged: (hidden) => setState(() => _chromeHidden = hidden),
      ),
      const GamesPage(),
      const PlansPage(),
      const ProfilePage(),
    ];
    return Listener(
      onPointerDown: (_) => _wake(),
      child: FScaffold(
        childPad: false,
        footer: _chromeHidden
            ? null
            : _navTucked
            ? _tuckedButton(colors)
            : FBottomNavigationBar(
                index: _tab,
                onChange: (i) => setState(() => _tab = i),
                children: [
                  for (var i = 0; i < _labels.length; i++)
                    FBottomNavigationBarItem(
                      icon: Icon(_icons[i]),
                      label: Text(_labels[i]),
                    ),
                ],
              ),
        child: SafeArea(child: pages[_tab]),
      ),
    );
  }

  /// Floating active-page button, sitting where its tab was.
  Widget _tuckedButton(FColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Align(
        alignment: Alignment(-1 + _tab * 0.5, 0),
        child: GestureDetector(
          onTap: _wake,
          child: Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: colors.foreground,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: colors.foreground.withValues(alpha: 0.25),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Icon(_icons[_tab], color: colors.background, size: 26),
          ),
        ),
      ),
    );
  }
}

/// Username+password account, then pairing. shortcut: local flag until
/// backend session state lands.
class _Gate extends StatefulWidget {
  const _Gate();

  @override
  State<_Gate> createState() => _GateState();
}

class _GateState extends State<_Gate> {
  bool _paired = false;

  @override
  Widget build(BuildContext context) {
    if (!_paired) {
      return AuthFlow(onComplete: () => setState(() => _paired = true));
    }
    return const BirdhouseShell();
  }
}
