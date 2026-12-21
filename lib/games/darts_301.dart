/// Darts 301, versus countdown.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../feel.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

/// Standard board order, clockwise from the top.
const _dartOrder = [
  20,
  1,
  18,
  4,
  13,
  6,
  10,
  15,
  2,
  17,
  3,
  19,
  7,
  16,
  8,
  11,
  14,
  9,
  12,
  5,
];

/// Score for a dart landing at [rel], in units of the playing radius
/// (double ring outer edge = 1). Returns (points, label).
(int, String) _dartScore(Offset rel) {
  final radius = rel.distance;
  if (radius <= 0.07) return (50, 'Bullseye');
  if (radius <= 0.16) return (25, 'Outer bull');
  if (radius > 1) return (0, 'Miss');
  var degrees = math.atan2(rel.dy, rel.dx) * 180 / math.pi; // 0 = east
  degrees = (degrees + 90 + 9) % 360; // 20 sits at the top
  final base = _dartOrder[(degrees ~/ 18) % 20];
  if (radius >= 0.90) return (base * 2, 'Double $base');
  if (radius >= 0.52 && radius <= 0.62) return (base * 3, 'Treble $base');
  return (base, '$base');
}

class Darts301Page extends StatefulWidget {
  const Darts301Page({super.key, this.link});

  /// Set when the board opens on an invite or a game already under way;
  /// a fresh board hosts its own as it opens.
  final GameLink? link;

  @override
  State<Darts301Page> createState() => _Darts301State();
}

class _Darts301State extends State<Darts301Page>
    with SingleTickerProviderStateMixin {
  static const _kind = 'darts_301';

  /// The aim streams to the watching phone at ten a second, the most the
  /// socket comfortably carries alongside everything else.
  static const _aimGap = Duration(milliseconds: 100);
  final _random = math.Random();
  late final AnimationController _aim;
  List<int> _left = [301, 301];
  int _player = 0;
  int _dartsLeft = 3;
  int _turnStart = 301;
  int _turnScore = 0;
  // Landing spots per player, in playing-radius units from the centre.
  final Map<int, List<Offset>> _marks = {0: [], 1: []};
  double _phase = 0;
  bool _over = false;
  int? _winner;
  String? _lastThrow;
  GameLink? _link;
  GameTally? _tally;
  bool _hostFailed = false;

  /// The partner's aim as last streamed, and where this phone draws it:
  /// the drawn point eases toward the streamed one so ten frames a second
  /// still look like a steady hand.
  Offset? _partnerAim;
  Offset? _partnerAimDrawn;
  DateTime _aimSentAt = DateTime(0);

  bool get _myThrow => _link?.myTurn == true && !_over;

  @override
  void initState() {
    super.initState();
    _aim = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 5),
    )..repeat();
    _aim.addListener(_onFrame);
    _link = widget.link;
    _bind();
    unawaited(_loadTally());
  }

  @override
  void didUpdateWidget(Darts301Page old) {
    super.didUpdateWidget(old);
    if (old.link != widget.link) {
      _unbind();
      _link = widget.link;
      _bind();
    }
  }

  @override
  void dispose() {
    _unbind();
    _link?.close();
    _aim.dispose();
    super.dispose();
  }

  void _bind() {
    final link = _link;
    if (link == null) return;
    _load();
    link.addListener(_onLink);
    link.onLive = _onPartnerLive;
  }

  void _unbind() {
    _link?.removeListener(_onLink);
    _link?.onLive = null;
  }

  void _onLink() {
    if (!mounted) return;
    final wasOver = _over;
    setState(_load);
    if (_over && !wasOver) unawaited(_loadTally());
  }

  /// The running score from the server, so both phones and every rematch
  /// show the same wins.
  Future<void> _loadTally() async {
    if (!api.configured || !Couple.paired) return;
    try {
      final all = await api.gamesSummary();
      if (!mounted) return;
      setState(() => _tally = all.where((t) => t.kind == _kind).firstOrNull);
    } on ApiException {
      // The banner leaves the record out until it loads.
    }
  }

  /// One animation frame: the thrower's aim drifts and streams; the
  /// watcher's copy of it eases toward the last streamed point.
  void _onFrame() {
    if (!mounted || _over) return;
    if (_myThrow) {
      setState(() {});
      final now = DateTime.now();
      if (now.difference(_aimSentAt) >= _aimGap) {
        _aimSentAt = now;
        final a = _aimPoint;
        _link?.sendLive({
          'aim': [_round(a.dx), _round(a.dy)],
        });
      }
      return;
    }
    final target = _partnerAim;
    final drawn = _partnerAimDrawn;
    if (target == null) return;
    final next = drawn == null ? target : Offset.lerp(drawn, target, 0.25)!;
    if (drawn != null && (next - drawn).distance < 0.0005) return;
    setState(() => _partnerAimDrawn = next);
  }

  static double _round(double v) => (v * 1000).roundToDouble() / 1000;

  /// A point on the board from the wire, or null when it is not one.
  static Offset? _pointFrom(Object? raw) {
    if (raw is! List || raw.length < 2) return null;
    final (x, y) = (raw[0], raw[1]);
    if (x is! num || y is! num) return null;
    final p = Offset(x.toDouble(), y.toDouble());
    if (!p.dx.isFinite || !p.dy.isFinite || p.distance > 1.6) return null;
    return p;
  }

  void _onPartnerLive(Map<String, dynamic> live) {
    final link = _link;
    if (!mounted || link == null || link.myTurn || _over) return;
    final aim = _pointFrom(live['aim']);
    if (aim != null) {
      _partnerAim = aim;
      return;
    }
    // A dart landed on the partner's board: show it here as it happens.
    // The turn itself reaches the server after the third dart.
    final dart = _pointFrom(live['dart']);
    final left = live['left'];
    final darts = live['darts'];
    if (dart == null || left is! num || darts is! num) return;
    if (left < 0 || left > 301 || darts < 0 || darts > 2) return;
    final (points, label) = _dartScore(dart);
    setState(() {
      if (_dartsLeft == 3) _marks[1] = [];
      _marks[1]!.add(dart);
      _dartsLeft = darts.toInt();
      _left[1] = left.toInt();
      _lastThrow = '${gamePlayerName(1)} hit $label.';
    });
    _cueDart(points, label, haptic: false);
  }

  /// The sound of a dart: a thud for a score, a cheerier one for a double,
  /// treble or bull, and a miss for the wall.
  void _cueDart(int points, String label, {bool haptic = true}) {
    if (points == 0) {
      Feel.play(Sfx.miss, haptic: haptic);
    } else if (label.startsWith('Double') ||
        label.startsWith('Treble') ||
        points >= 25) {
      Feel.play(Sfx.coin, haptic: haptic, buzzAs: Buzz.heavy);
    } else {
      Feel.play(Sfx.hit, haptic: haptic);
    }
  }

  // --- linked game: the server's state, the host's 0 ---

  Map<String, dynamic> _wire() {
    final flip = _link != null && !_link!.isHost;
    int f(int p) => flip ? 1 - p : p;
    return {
      'left': [_left[f(0)], _left[f(1)]],
      'player': f(_player),
      'darts': _dartsLeft,
      'marks': [
        for (final p in [f(0), f(1)])
          [
            for (final o in _marks[p]!) [_round(o.dx), _round(o.dy)],
          ],
      ],
      'over': _over,
      'winner': _winner == null ? null : f(_winner!),
      'last': _lastThrow,
    };
  }

  /// Redraws from the server's state, in this phone's colours.
  void _load() {
    final link = _link;
    if (link == null) return;
    final flip = !link.isHost;
    int f(int p) => flip ? 1 - p : p;
    final s = link.state;
    final rawLeft = (s['left'] as List?) ?? const [];
    if (rawLeft.length == 2) {
      int at(int i) =>
          rawLeft[i] is num ? (rawLeft[i] as num).toInt().clamp(0, 301) : 301;
      _left = [at(f(0)), at(f(1))];
    }
    _player = f(((s['player'] as num?)?.toInt() ?? 0).clamp(0, 1));
    _dartsLeft = ((s['darts'] as num?)?.toInt() ?? 3).clamp(0, 3);
    final rawMarks = (s['marks'] as List?) ?? const [];
    for (var p = 0; p < 2; p++) {
      final wire = f(p);
      _marks[p] = [
        if (wire < rawMarks.length && rawMarks[wire] is List)
          for (final o in (rawMarks[wire] as List).take(3)) ?_pointFrom(o),
      ];
    }
    // Every sync lands on a turn boundary, so the new turn starts here.
    _turnScore = 0;
    _turnStart = _left[_player];
    _over = s['over'] == true;
    final w = s['winner'];
    _winner = w is num && (w == 0 || w == 1) ? f(w.toInt()) : null;
    final last = s['last'];
    _lastThrow = last is String && last.length <= 80 ? last : null;
    _partnerAim = null;
    _partnerAimDrawn = null;
    // A resignation ends the game with no winner in the state.
    if (link.status == 'finished' && _winner == null) {
      _winner = link.iWon ? 0 : 1;
      _over = true;
    }
  }

  void _fresh() {
    _player = 0;
    _left = [301, 301];
    _dartsLeft = 3;
    _turnScore = 0;
    _turnStart = 301;
    _marks[0] = [];
    _marks[1] = [];
    _over = false;
    _winner = null;
    _lastThrow = null;
  }

  /// A rematch is a fresh invite, so the partner accepts it from Games;
  /// this board leaves rather than sit on a dead board.
  Future<void> _rematch() async {
    final link = _link;
    if (link == null) return;
    _fresh();
    try {
      await link.rematch(_wire());
      if (mounted) Navigator.of(context).maybePop();
    } on ApiException catch (e) {
      _say(e.message);
    }
  }

  /// Hosts a fresh board and invites the partner as the board opens.
  Future<void> _startLinked() async {
    if (_link != null) return;
    _fresh();
    try {
      final created = await GameLink.host(_kind, _wire());
      if (!mounted) {
        created.close();
        return;
      }
      setState(() {
        _link = created;
        _bind();
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _hostFailed = true);
      _say(e.message);
    }
  }

  void _say(String message) {
    if (mounted) showToast(context, message);
  }

  /// The aim drifts in a lissajous over the board; timing the tap is
  /// the skill.
  Offset get _aimPoint {
    final t = _aim.value * 2 * math.pi;
    return Offset(
      0.78 * math.sin(2 * t + _phase),
      0.78 * math.sin(3 * t + _phase * 1.7),
    );
  }

  void _throw() {
    final link = _link;
    if (link == null || !_myThrow) return;
    // A little scatter so no two throws land the same.
    final scatter = Offset(
      (_random.nextDouble() - 0.5) * 0.05,
      (_random.nextDouble() - 0.5) * 0.05,
    );
    final landing = _aimPoint + scatter;
    final (points, label) = _dartScore(landing);
    // The partner sees each dart on the stream; the turn reaches the
    // server when it ends, since one move per dart would flip the
    // server's turn after the first.
    var text = '';
    var turnOver = false;
    var bust = false;
    setState(() {
      if (_dartsLeft == 3) _marks[_player] = [];
      _marks[_player]!.add(landing);
      _dartsLeft--;
      _turnScore += points;
      _phase = _random.nextDouble() * 2 * math.pi;
      final remaining = _left[_player] - points;
      _lastThrow = '${gamePlayerName(_player)} hit $label.';
      if (remaining == 0) {
        _left[_player] = 0;
        _over = true;
        _winner = _player;
        _lastThrow = '${gamePlayerName(_player)} checked out on $label.';
        return;
      }
      if (remaining < 0 || remaining == 1) {
        // Bust: the whole turn comes back off the board.
        bust = true;
        _left[_player] = _turnStart;
        text =
            '${gamePlayerName(_player)} bust on $label. '
            'Back to $_turnStart.';
        _lastThrow = 'Bust. ${gamePlayerName(_player)} is back to $_turnStart.';
        _endTurn();
        turnOver = true;
        return;
      }
      _left[_player] = remaining;
      if (_dartsLeft == 0) {
        text =
            '${gamePlayerName(_player)} scored $_turnScore. '
            '${_left[_player]} left.';
        _endTurn();
        turnOver = true;
      }
    });
    if (bust) {
      Feel.play(Sfx.error);
    } else if (!_over) {
      _cueDart(points, label);
    }
    if (_winner != null) {
      unawaited(link.finish('me', _wire()).then((_) => _loadTally()));
    } else if (turnOver) {
      unawaited(link.move(text, _wire()));
    } else {
      link.sendLive({
        'dart': [_round(landing.dx), _round(landing.dy)],
        'left': _left[0],
        'darts': _dartsLeft,
      });
    }
  }

  void _endTurn() {
    _player = 1 - _player;
    _dartsLeft = 3;
    _turnScore = 0;
    _turnStart = _left[_player];
  }

  void _playAgain() {
    final link = _link;
    if (link == null || link.active || link.invited) return;
    unawaited(_rematch());
  }

  String get _bannerText {
    final link = _link;
    if (link == null) {
      if (!api.configured || !Couple.paired) {
        return 'Pair with your partner to play.';
      }
      return _hostFailed
          ? 'The invite did not go through. Go back and try again.'
          : 'Inviting ${gamePlayerName(1)}…';
    }
    if (_over) {
      final w = _winner ?? _player;
      final record = _tally == null
          ? ''
          : ' Wins ${_tally!.myWins} to ${_tally!.partnerWins}.';
      return '${gamePlayerName(w)} takes the leg with '
          '${_left[1 - w]} still on the other side.$record';
    }
    final darts = '$_dartsLeft ${_dartsLeft == 1 ? 'dart' : 'darts'}';
    final last = _lastThrow == null ? '' : '$_lastThrow ';
    return _player == 0
        ? '${last}Your throw, $darts left. Tap as the aim crosses your '
              'target.'
        : '$last${gamePlayerName(1)} is throwing, $darts left.';
  }

  @override
  Widget build(BuildContext context) {
    final aim = _over
        ? null
        : _myThrow
        ? _aimPoint
        : _partnerAimDrawn;
    return GameShell(
      title: 'Darts 301',
      subtitle: 'Versus. Count down to exactly zero.',
      howToPlay:
          'Three darts a turn. The aim drifts over the board; tap '
          'anywhere on it to throw where the aim sits. Doubles and '
          'trebles count, bullseye is 50. Land on exactly zero to '
          'win. Go below zero, or leave yourself 1, and the turn '
          'busts back to where it started. Your partner watches every '
          'dart land.',
      recentTurns: _link?.recent ?? const [],
      scores: [
        ('${gamePlayerName(0)} left', '${_left[0]}'),
        ('${gamePlayerName(1)} left', '${_left[1]}'),
        ('Darts', '$_dartsLeft'),
      ],
      bannerPlayer: _over ? (_winner ?? _player) : _player,
      bannerText: _bannerText,
      gameOver: _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: _playAgain,
      // The menu no longer offers a pass; the shell still asks for one.
      onPassTurn: () => '',
      onResign: () {
        final link = _link;
        if (link == null || !link.active) return 'Nothing to resign.';
        unawaited(link.resign().then((_) => _loadTally()));
        return 'Match resigned. ${gamePlayerName(1)} takes this one.';
      },
      board: Center(
        child: AspectRatio(
          aspectRatio: 1,
          child: Semantics(
            button: true,
            label: 'Dartboard. Tap to throw.',
            child: GestureDetector(
              onTap: _throw,
              child: CustomPaint(
                size: Size.infinite,
                painter: _DartboardPainter(
                  marks: _marks,
                  aim: aim,
                  aimColor: gamePlayerColor(context, _player),
                  cobalt: Nest.partnerA(context),
                  tangerine: Nest.partnerB(context),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DartboardPainter extends CustomPainter {
  final Map<int, List<Offset>> marks;
  final Offset? aim;
  final Color aimColor;
  final Color cobalt;
  final Color tangerine;
  const _DartboardPainter({
    required this.marks,
    required this.aim,
    required this.aimColor,
    required this.cobalt,
    required this.tangerine,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outer = size.shortestSide / 2;
    final play = outer * 0.86; // playing radius, numbers sit outside it
    final black = Paint()..color = Nest.n900;
    canvas.drawCircle(center, outer, black);

    void wedge(double innerR, double outerR, int segment, Color color) {
      final start = -math.pi / 2 + (segment - 0.5) * math.pi / 10;
      const sweep = math.pi / 10;
      final path = Path()
        ..arcTo(
          Rect.fromCircle(center: center, radius: outerR),
          start,
          sweep,
          false,
        )
        ..arcTo(
          Rect.fromCircle(center: center, radius: innerR),
          start + sweep,
          -sweep,
          false,
        )
        ..close();
      canvas.drawPath(path, Paint()..color = color);
    }

    // The board is ink and paper with grey rings: colour belongs to the
    // two players, so only their darts carry it.
    for (var segment = 0; segment < 20; segment++) {
      final single = segment.isEven ? Nest.n900 : Nest.n100;
      final ring = segment.isEven ? Nest.n400 : Nest.n600;
      wedge(play * 0.16, play * 0.52, segment, single);
      wedge(play * 0.52, play * 0.62, segment, ring); // treble
      wedge(play * 0.62, play * 0.90, segment, single);
      wedge(play * 0.90, play, segment, ring); // double
      final angle = -math.pi / 2 + segment * math.pi / 10;
      final label = TextPainter(
        text: TextSpan(
          text: '${_dartOrder[segment]}',
          style: Nest.ui(
            outer * 0.085,
            outer * 0.1,
            FontWeight.w700,
            color: Nest.n0,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final at =
          center + Offset(math.cos(angle), math.sin(angle)) * (outer * 0.93);
      label.paint(canvas, at - Offset(label.width / 2, label.height / 2));
    }
    canvas.drawCircle(center, play * 0.16, Paint()..color = Nest.n500);
    canvas.drawCircle(center, play * 0.07, Paint()..color = Nest.n0);
    canvas.drawCircle(
      center,
      play * 0.07,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Nest.n900,
    );

    // Darts already thrown, in each thrower's colour.
    for (final player in [0, 1]) {
      for (final mark in marks[player] ?? const <Offset>[]) {
        final at = center + mark * play;
        canvas.drawCircle(at, outer * 0.03, Paint()..color = Nest.n0);
        canvas.drawCircle(
          at,
          outer * 0.022,
          Paint()..color = player == 0 ? cobalt : tangerine,
        );
      }
    }

    final aimPoint = aim;
    if (aimPoint != null) {
      final at = center + aimPoint * play;
      final ringPaint = Paint()
        ..color = aimColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3;
      // Dashed aim ring.
      const dashes = 10;
      for (var i = 0; i < dashes; i += 2) {
        canvas.drawArc(
          Rect.fromCircle(center: at, radius: outer * 0.055),
          i * 2 * math.pi / dashes,
          2 * math.pi / dashes,
          false,
          ringPaint,
        );
      }
      canvas.drawCircle(at, 3.5, Paint()..color = aimColor);
    }
  }

  @override
  bool shouldRepaint(_DartboardPainter old) => true;
}
