/// Advent calendar and the December look (spec 13): the Home card, the
/// twenty-four doors, the snowfall and the ice-blue streak flame.
///
/// The season is December alone, so every piece here keys off
/// [Seasonal.inSeason] and is absent the rest of the year. Nothing here
/// talks to the server: opening a door is local, and the opened days are
/// stored on this phone under the year they belong to.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'widgets.dart';

/// The twenty-four doors in day order: entry 0 is door 1. Kinds are the
/// spec's four: a mini quiz, a date idea, a game challenge or a small
/// gesture.
const adventDoors = <(String, String)>[
  ('Mini quiz', 'What first caught your attention about me?'),
  ('Small gesture', 'Send a photo of the view from where you are.'),
  ('Date idea', 'Eat the same dinner tonight, on a call.'),
  ('Game challenge', 'One round of Four in a Row. The loser picks the film.'),
  ('Mini quiz', 'Which song reminds you most of us?'),
  ('Small gesture', 'Text one thing you appreciated about today.'),
  ('Date idea', 'List five places you want to go together next year.'),
  ('Game challenge', 'Share a 2048 board and take alternate moves.'),
  ('Mini quiz', 'What is your favourite memory of this year?'),
  ('Small gesture', 'Send a voice note saying good morning.'),
  ('Date idea', 'Watch the same sunset and send a photo of it.'),
  ('Game challenge', 'Draw each other in 60 seconds, no peeking.'),
  ('Mini quiz', 'What small thing do I do that you love?'),
  ('Small gesture', 'Post them a card. It can be short.'),
  ('Date idea', 'Plan one day out for next month, start to finish.'),
  ('Game challenge', 'Play Crushwords. First to 20 points wins.'),
  ('Mini quiz', 'What was your first impression of me?'),
  ('Small gesture', 'Save the next treat you buy for them.'),
  ('Date idea', 'Cook the same recipe, cameras on.'),
  ('Game challenge', 'Take turns naming countries. First miss is out.'),
  ('Mini quiz', 'What do you want more of next year?'),
  ('Small gesture', 'Send a photo of something that made you smile.'),
  ('Date idea', 'Recreate your first date as best you can.'),
  ('Mini quiz', 'What is your wish for us this new year?'),
];

/// The season gate and the one colour it brings (spec 13).
abstract final class Seasonal {
  /// Ice blue: the streak flame wears it through December.
  static const ice = Color(0xFFCFE9FF);
  static const iceDeep = Color(0xFF0B4A6E);

  /// December alone. [now] exists so tests can pin the date.
  static bool inSeason([DateTime? now]) => (now ?? DateTime.now()).month == 12;

  /// The streak pill burns ice-blue in December and citron the rest of
  /// the year. Citron stays the streak's; ice is the same job, in season.
  static Color flameFill() => inSeason() ? ice : Nest.citron;
  static Color flameText() => inSeason() ? iceDeep : Nest.citronDeep;
}

/// Opening doors, local to this phone. The stored value reads
/// "2026:3,7,12", so a new December starts empty instead of inheriting
/// last year's doors.
abstract final class Advent {
  static const _storage = FlutterSecureStorage();
  static const _key = 'advent_opened';

  static final Set<int> _opened = {};

  /// True once the stored value has been read (or was absent). A failed
  /// read never gets overwritten by a partial set, so a broken keystore
  /// costs this session's doors rather than last week's.
  static bool _read = false;

  static int get openCount => _opened.length;

  static bool isOpen(int day) => _opened.contains(day);

  /// Whether the door for [day] can be opened at [now]: a day that has
  /// not arrived stays shut.
  static bool canOpen(int day, [DateTime? now]) {
    final d = now ?? DateTime.now();
    return Seasonal.inSeason(d) && day >= 1 && day <= 24 && day <= d.day;
  }

  /// Reads the saved days from the phone. Anything unreadable leaves the
  /// doors open for this session only.
  static Future<void> load() async {
    try {
      final raw = await _storage.read(key: _key);
      _read = true;
      if (raw == null) return;
      final parts = raw.split(':');
      if (parts.length != 2 || int.tryParse(parts[0]) != DateTime.now().year) {
        return;
      }
      for (final part in parts[1].split(',')) {
        final day = int.tryParse(part);
        if (day != null && day >= 1 && day <= 24) _opened.add(day);
      }
    } catch (_) {
      // No keystore on this platform: the set stays as this session left it.
    }
  }

  /// Records a door as opened. The day joins the set before the write, so
  /// the UI can show it even when storage fails.
  static Future<void> open(int day) async {
    assert(day >= 1 && day <= 24);
    _opened.add(day);
    if (!_read) return;
    try {
      await _storage.write(
        key: _key,
        value: '${DateTime.now().year}:${_opened.join(',')}',
      );
    } catch (_) {
      // The door stays open for this session; the next launch re-reads.
    }
  }
}

/// The advent calendar: twenty-four doors in a grid. Today's and past
/// days open, future days stay shut, and every opening is local.
class AdventPage extends StatefulWidget {
  const AdventPage({super.key});

  @override
  State<AdventPage> createState() => _AdventPageState();
}

class _AdventPageState extends State<AdventPage> {
  void _tap(int day) {
    if (!Advent.canOpen(day)) {
      showToast(context, 'Door $day opens on $day December.');
      return;
    }
    final (kind, text) = adventDoors[day - 1];
    if (!Advent.isOpen(day)) {
      unawaited(Advent.open(day));
      setState(() {});
    }
    _showDoor(day, kind, text);
  }

  void _showDoor(int day, String kind, String text) {
    final colors = context.theme.colors;
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Door $day'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                kind.toUpperCase(),
                style: Nest.ui(
                  12,
                  16,
                  FontWeight.w700,
                  color: colors.mutedForeground,
                ).copyWith(letterSpacing: 1.1),
              ),
              const SizedBox(height: 8),
              Text(
                text,
                style: Nest.display(20, 26, FontWeight.w700),
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final today = DateTime.now().day;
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
                    'Home',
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
              'Advent',
              style: Nest.display(
                36,
                40,
                FontWeight.w800,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '${Advent.openCount} of ${adventDoors.length} doors open',
              style: Nest.ui(
                14,
                19,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 18),
            GridView.count(
              crossAxisCount: 4,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (var day = 1; day <= adventDoors.length; day++)
                  _door(day, today, colors),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Shut doors sit quiet, ready doors take the inverting fill, opened
  /// doors keep the page colour behind a border and a check.
  Widget _door(int day, int today, FColors colors) {
    final opened = Advent.isOpen(day);
    final ready = !opened && day <= today;
    final ink = ready
        ? colors.background
        : opened
        ? colors.foreground
        : colors.mutedForeground;
    return GestureDetector(
      onTap: () => _tap(day),
      behavior: HitTestBehavior.opaque,
      child: Semantics(
        button: true,
        label: opened
            ? 'Door $day, opened'
            : day <= today
            ? 'Door $day, open it'
            : 'Door $day, opens $day December',
        child: Container(
          decoration: BoxDecoration(
            color: ready
                ? colors.foreground
                : opened
                ? colors.background
                : colors.muted,
            borderRadius: BorderRadius.circular(16),
            border: opened ? Border.all(color: colors.border, width: 1.5) : null,
          ),
          alignment: Alignment.center,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$day',
                style: Nest.display(22, 26, FontWeight.w800, color: ink),
              ),
              if (opened) ...[
                const SizedBox(height: 2),
                Icon(Icons.check, size: 14, color: colors.mutedForeground),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Home's seasonal card (spec 4): one card through December, nothing the
/// rest of the year, so the layout never shifts for it. The line comes
/// from the date alone, so it is right without waiting on any state.
class SeasonalCard extends StatelessWidget {
  const SeasonalCard({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final day = DateTime.now().day;
    final ready = day <= 24;
    final title = ready ? 'Door $day is ready' : 'All 24 doors are open';
    final sub = ready
        ? 'One door a day, opened together'
        : 'Catch up on any you missed';
    return GestureDetector(
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const AdventPage())),
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: colors.muted,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: colors.foreground,
                borderRadius: BorderRadius.circular(15),
              ),
              child: Icon(
                Icons.card_giftcard_outlined,
                size: 21,
                color: colors.background,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'ADVENT CALENDAR',
                    style: Nest.ui(
                      12,
                      16,
                      FontWeight.w700,
                      color: colors.mutedForeground,
                    ).copyWith(letterSpacing: 1.2),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    title,
                    style: Nest.ui(
                      16,
                      21,
                      FontWeight.w600,
                      color: colors.foreground,
                    ),
                  ),
                  Text(
                    sub,
                    style: Nest.ui(
                      13,
                      18,
                      FontWeight.w500,
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: colors.mutedForeground),
          ],
        ),
      ),
    );
  }
}

/// A light snowfall over the shell (spec 13). One ticker, twenty-six
/// flakes, one repaint layer. Static under reduce-motion, and stopped
/// while the app sits in the background.
class Snowfall extends StatefulWidget {
  const Snowfall({super.key});

  @override
  State<Snowfall> createState() => _SnowfallState();
}

class _SnowfallState extends State<Snowfall>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker;
  final _phase = ValueNotifier<double>(0);
  late final List<_Flake> _flakes;
  Duration _last = Duration.zero;

  bool get _moving => !MediaQuery.disableAnimationsOf(context);

  bool get _visible {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  @override
  void initState() {
    super.initState();
    final random = math.Random();
    _flakes = List.generate(26, (_) => _Flake(random));
    _ticker = createTicker(_onTick);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _sync();
  }

  void _sync() {
    if (_moving && _visible && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if ((!_moving || !_visible) && _ticker.isActive) {
      // Stop where the flakes are; starting again carries on from there.
      _ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    // A resumed app hands over a huge gap; skip it instead of jumping.
    if (dt <= 0 || dt > 0.2) return;
    _phase.value = (_phase.value + dt / 24) % 1;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final light = MediaQuery.platformBrightnessOf(context) == Brightness.light;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _phase,
        builder: (context, _) => CustomPaint(
          painter: _SnowPainter(
            phase: _phase.value,
            flakes: _flakes,
            // Pale blue reads as snow on white, white on black.
            color: light ? const Color(0xFF7FB2E0) : Nest.n0,
          ),
        ),
      ),
    );
  }
}

class _Flake {
  final double x;
  final double y;
  final double speed; // screen falls per second: 20 to 50 seconds each
  final double radius;
  final double sway;
  final double phase;
  final double alpha;

  _Flake(math.Random random)
    : x = random.nextDouble(),
      y = random.nextDouble(),
      speed = 0.02 + random.nextDouble() * 0.03,
      radius = 1.5 + random.nextDouble() * 2,
      sway = 4 + random.nextDouble() * 10,
      phase = random.nextDouble() * math.pi * 2,
      alpha = 0.3 + random.nextDouble() * 0.35;
}

class _SnowPainter extends CustomPainter {
  final double phase;
  final List<_Flake> flakes;
  final Color color;

  _SnowPainter({required this.phase, required this.flakes, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (final flake in flakes) {
      // phase is one loop of 24 seconds; each flake falls at its own rate.
      final seconds = phase * 24;
      final y = ((seconds * flake.speed + flake.y) % 1) * size.height;
      final x =
          flake.x * size.width + math.sin(phase * math.pi * 4 + flake.phase) * flake.sway;
      paint.color = color.withValues(alpha: flake.alpha);
      canvas.drawCircle(Offset(x, y), flake.radius, paint);
    }
  }

  @override
  bool shouldRepaint(_SnowPainter old) =>
      old.phase != phase || old.color != color;
}
