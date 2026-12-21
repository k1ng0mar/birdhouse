/// Advent calendar and the December look (spec 13): the Home card, the
/// twenty-four doors, the snowfall and the ice-blue streak flame.
///
/// The season is December alone, so every piece here keys off
/// [Seasonal.inSeason] and is absent the rest of the year. The doors are
/// shared: the server keeps which are open and which the two of you did
/// (/v1/advent), so both phones show the same calendar. Each door has
/// something to do: answer it as a note, put it on the bucket list,
/// start the game it names, or mark it done.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'api_client.dart';
import 'draw_page.dart';
import 'feel.dart';
import 'games/games_page.dart';
import 'live.dart';
import 'session.dart';
import 'theme.dart';
import 'ui_kit.dart';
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

/// What a door asks the house to do, by door (entry 0 is door 1).
enum AdventAction { answer, gesture, bucket, game, draw }

const adventActions = <(AdventAction, String?)>[
  (AdventAction.answer, null),
  (AdventAction.gesture, null),
  (AdventAction.bucket, null),
  (AdventAction.game, 'four_in_a_row'),
  (AdventAction.answer, null),
  (AdventAction.answer, null),
  (AdventAction.bucket, null),
  (AdventAction.game, '2048'),
  (AdventAction.answer, null),
  (AdventAction.gesture, null),
  (AdventAction.bucket, null),
  (AdventAction.draw, null),
  (AdventAction.answer, null),
  (AdventAction.gesture, null),
  (AdventAction.bucket, null),
  (AdventAction.game, 'crushwords'),
  (AdventAction.answer, null),
  (AdventAction.gesture, null),
  (AdventAction.bucket, null),
  (AdventAction.gesture, null),
  (AdventAction.answer, null),
  (AdventAction.gesture, null),
  (AdventAction.bucket, null),
  (AdventAction.answer, null),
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

/// The shared calendar, cached here so Home's card and the page agree.
abstract final class Advent {
  static final ValueNotifier<AdventState?> state = ValueNotifier(null);

  static int get openCount => state.value?.doors.length ?? 0;

  static bool isOpen(int day) => state.value?.doors.containsKey(day) ?? false;

  static bool isDone(int day) => state.value?.doors[day]?.done ?? false;

  /// Whether the door for [day] can be opened at [now]: a day that has
  /// not arrived stays shut.
  static bool canOpen(int day, [DateTime? now]) {
    final d = now ?? DateTime.now();
    return Seasonal.inSeason(d) && day >= 1 && day <= 24 && day <= d.day;
  }

  /// Reads the house's doors. Kept from main() for the old call site;
  /// nothing is stored on the phone any more.
  static Future<void> load() async {
    if (!api.configured || !Couple.paired || !Seasonal.inSeason()) return;
    try {
      state.value = await api.advent();
    } catch (_) {
      // Offline: the calendar shows what it last knew.
    }
  }
}

/// The advent calendar: twenty-four doors in a grid. Today's and past
/// days open, future days stay shut. Opening and doing are shared.
class AdventPage extends StatefulWidget {
  const AdventPage({super.key});

  @override
  State<AdventPage> createState() => _AdventPageState();
}

class _AdventPageState extends State<AdventPage> {
  StreamSubscription<LiveChange>? _live;

  @override
  void initState() {
    super.initState();
    Advent.state.addListener(_redraw);
    unawaited(Advent.load());
    _live = Live.watch({'advent'}, (_) => Advent.load());
  }

  @override
  void dispose() {
    Advent.state.removeListener(_redraw);
    _live?.cancel();
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  Future<void> _run(Future<AdventState> Function() call) async {
    try {
      Advent.state.value = await call();
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message);
    }
  }

  Future<void> _tap(int day) async {
    if (!Advent.canOpen(day)) {
      Feel.play(Sfx.error, haptic: false);
      Feel.buzz(Buzz.tick);
      showToast(context, 'Door $day opens on $day December.');
      return;
    }
    if (!Advent.isOpen(day)) {
      Feel.play(Sfx.open, buzzAs: Buzz.double);
      if (api.configured && Couple.paired) {
        unawaited(_run(() => api.adventOpen(day)));
      }
    } else {
      Feel.play(Sfx.tap);
    }
    await _showDoor(day);
  }

  Future<void> _markDone(int day, {bool done = true}) async {
    Feel.play(done ? Sfx.confirm : Sfx.toggle);
    await _run(() => api.adventDone(day, done: done));
  }

  Future<void> _act(int day) async {
    final (kind, text) = adventDoors[day - 1];
    final (action, game) = adventActions[day - 1];
    final nav = Navigator.of(context);
    switch (action) {
      case AdventAction.answer:
        final answer = await promptSheet(
          context,
          title: text,
          body:
              'Your answer goes to ${_partner()} as a note, with the '
              'question on top.',
          hint: 'Your answer',
          action: 'Send',
          maxLength: 1500,
          maxLines: 4,
        );
        if (answer == null || !mounted) return;
        try {
          await api.createNote('Door $day: $text\n\n$answer');
          Feel.play(Sfx.send);
          await _markDone(day);
          if (mounted) showToast(context, 'Sent to ${_partner()}.');
        } on ApiException catch (e) {
          if (mounted) showToast(context, e.message);
        }
      case AdventAction.bucket:
        try {
          await api.createBucketItem(title: text);
          await _markDone(day);
          if (mounted) showToast(context, 'It is on your bucket list.');
        } on ApiException catch (e) {
          if (mounted) showToast(context, e.message);
        }
      case AdventAction.game:
        if (game == null) return;
        await _markDone(day);
        if (mounted) await startGameKind(context, game);
      case AdventAction.draw:
        await _markDone(day);
        if (!mounted) return;
        await nav.push(
          MaterialPageRoute(
            builder: (context) => Scaffold(
              backgroundColor: context.theme.colors.background,
              body: const SafeArea(child: DrawPage()),
            ),
          ),
        );
      case AdventAction.gesture:
        await _markDone(day, done: !Advent.isDone(day));
    }
    // `kind` is the door's category, shown on the sheet.
    assert(kind.isNotEmpty);
  }

  String _partner() =>
      Couple.partnerName.isEmpty ? 'your partner' : Couple.partnerName;

  Future<void> _showDoor(int day) {
    final (kind, text) = adventDoors[day - 1];
    final (action, game) = adventActions[day - 1];
    final shared = api.configured && Couple.paired;
    return showAppSheet<void>(
      context,
      builder: (sheet) => ValueListenableBuilder<AdventState?>(
        valueListenable: Advent.state,
        builder: (sheet, _, _) {
          final colors = sheet.theme.colors;
          final done = Advent.isDone(day);
          final label = switch (action) {
            AdventAction.answer => done ? 'Answer again' : 'Answer it',
            AdventAction.bucket => 'Add to the bucket list',
            AdventAction.game => 'Play ${gameTitle(game ?? '')}',
            AdventAction.draw => 'Open the canvas',
            AdventAction.gesture => done ? 'Not done yet' : 'We did it',
          };
          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Door $day, $kind',
                  style: Nest.ui(
                    15,
                    20,
                    FontWeight.w600,
                    color: colors.mutedForeground,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  text,
                  style: Nest.display(
                    24,
                    30,
                    FontWeight.w800,
                    color: colors.foreground,
                  ),
                ),
                if (done) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(
                        Icons.check_circle,
                        size: 18,
                        color: colors.foreground,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Done together',
                        style: Nest.ui(
                          14,
                          18,
                          FontWeight.w600,
                          color: colors.foreground,
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 22),
                if (shared)
                  AppButton(
                    label,
                    primary: !(action == AdventAction.gesture && done),
                    onTap: () {
                      Navigator.of(sheet).pop();
                      unawaited(_act(day));
                    },
                  ),
                if (shared && action != AdventAction.gesture && !done) ...[
                  const SizedBox(height: 10),
                  AppButton(
                    'Mark as done',
                    primary: false,
                    onTap: () => _markDone(day),
                  ),
                ],
                if (!shared)
                  Text(
                    'Pair up to open doors together.',
                    style: Nest.ui(
                      14,
                      19,
                      FontWeight.w500,
                      color: colors.mutedForeground,
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final today = DateTime.now().day;
    final doneCount =
        Advent.state.value?.doors.values.where((d) => d.done).length ?? 0;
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
              'A door a day until the 24th, the same calendar on both '
              'phones. Each one has something small for the two of you '
              'to do: answer it, play it, plan it or just do it. '
              '$doneCount of ${adventDoors.length} done so far.',
              style: Nest.ui(
                15,
                21,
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
  /// doors keep the page colour behind a border, and done doors carry a
  /// check.
  Widget _door(int day, int today, FColors colors) {
    final opened = Advent.isOpen(day);
    final done = Advent.isDone(day);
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
        label: done
            ? 'Door $day, done'
            : opened
            ? 'Door $day, opened'
            : day <= today
            ? 'Door $day, open it'
            : 'Door $day, opens $day December',
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          decoration: BoxDecoration(
            color: ready
                ? colors.foreground
                : opened
                ? colors.background
                : colors.muted,
            borderRadius: BorderRadius.circular(16),
            border: opened
                ? Border.all(color: colors.border, width: 1.5)
                : null,
          ),
          alignment: Alignment.center,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$day',
                style: Nest.display(22, 26, FontWeight.w800, color: ink),
              ),
              if (done) ...[
                const SizedBox(height: 2),
                Icon(Icons.check, size: 14, color: colors.foreground),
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
    final title = ready
        ? (Advent.isOpen(day)
              ? 'Advent door $day is open'
              : 'Advent door $day is ready')
        : 'Every advent door is open';
    final sub = ready
        ? 'Something small for the two of you today.'
        : 'Catch up on any you missed.';
    return GestureDetector(
      onTap: () =>
          Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const AdventPage())),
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

  _SnowPainter({
    required this.phase,
    required this.flakes,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (final flake in flakes) {
      // phase is one loop of 24 seconds; each flake falls at its own rate.
      final seconds = phase * 24;
      final y = ((seconds * flake.speed + flake.y) % 1) * size.height;
      final x =
          flake.x * size.width +
          math.sin(phase * math.pi * 4 + flake.phase) * flake.sway;
      paint.color = color.withValues(alpha: flake.alpha);
      canvas.drawCircle(Offset(x, y), flake.radius, paint);
    }
  }

  @override
  bool shouldRepaint(_SnowPainter old) =>
      old.phase != phase || old.color != color;
}
