/// Darts 301, versus countdown.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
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

  /// Non-null when the board is played from two phones.
  final GameLink? link;

  @override
  State<Darts301Page> createState() => _Darts301State();
}

class _Darts301State extends State<Darts301Page>
    with SingleTickerProviderStateMixin {
  static const _kind = 'darts_301';
  final _random = math.Random();
  late final AnimationController _aim;
  List<int> _left = [301, 301];
  int _player = 0;
  int _starter = 0;
  int _dartsLeft = 3;
  int _turnStart = 301;
  int _turnScore = 0;
  // Landing spots per player, in playing-radius units from the centre.
  final Map<int, List<Offset>> _marks = {0: [], 1: []};
  double _phase = 0;
  bool _over = false;
  int? _winner;
  String? _lastThrow;
  final List<String> _recent = [];
  GameLink? _link;

  @override
  void initState() {
    super.initState();
    _aim = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 5),
    )..repeat();
    _aim.addListener(() {
      if (mounted && !_over) setState(() {});
    });
    _link = widget.link;
    _bind();
  }

  @override
  void didUpdateWidget(Darts301Page old) {
    super.didUpdateWidget(old);
    if (old.link != widget.link) {
      _link?.removeListener(_onLink);
      _link = widget.link;
      _bind();
    }
  }

  @override
  void dispose() {
    _link?.removeListener(_onLink);
    _link?.close();
    _aim.dispose();
    super.dispose();
  }

  void _bind() {
    final link = _link;
    if (link == null) return;
    _load();
    link.addListener(_onLink);
  }

  void _onLink() {
    if (!mounted) return;
    setState(_load);
  }

  // --- linked game: the server's state, the host's 0 ---

  Map<String, dynamic> _wire() {
    final flip = _link != null && !_link!.isHost;
    int f(int p) => flip ? 1 - p : p;
    return {
      'left': _left,
      'player': f(_player),
      'darts': _dartsLeft,
      'marks': [
        for (final p in [0, 1]) [for (final o in _marks[p]!) [o.dx, o.dy]],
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
      _left = [for (final v in rawLeft) (v as num?)?.toInt() ?? 301];
    }
    _player = f((s['player'] as num?)?.toInt() ?? 0);
    _dartsLeft = (s['darts'] as num?)?.toInt() ?? 3;
    final rawMarks = (s['marks'] as List?) ?? const [];
    for (var p = 0; p < 2; p++) {
      _marks[p]!.clear();
      if (p < rawMarks.length && rawMarks[p] is List) {
        for (final o in rawMarks[p] as List) {
          if (o is List && o.length >= 2) {
            _marks[p]!.add(
              Offset((o[0] as num).toDouble(), (o[1] as num).toDouble()),
            );
          }
        }
      }
    }
    // Every sync lands on a turn boundary, so the new turn starts here.
    _turnScore = 0;
    _turnStart = _left[_player];
    _over = s['over'] as bool? ?? false;
    _winner = (s['winner'] as num?) == null
        ? null
        : f((s['winner'] as num).toInt());
    _lastThrow = s['last'] as String?;
    // A resignation ends the game with no winner in the state.
    if (link.status == 'finished' && _winner == null) {
      _winner = link.iWon ? 0 : 1;
      _over = true;
    }
  }

  void _fresh() {
    _starter = 0;
    _player = 0;
    _left = [301, 301];
    _dartsLeft = 3;
    _turnScore = 0;
    _turnStart = 301;
    _marks[0]!.clear();
    _marks[1]!.clear();
    _over = false;
    _winner = null;
    _lastThrow = null;
  }

  /// A rematch is a fresh invite from two phones, so the partner accepts it
  /// from Games; this board leaves rather than sit on a dead board.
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

  /// Hosts a fresh board with the partner (the menu's Play from two phones).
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
      _say(e.message);
    }
  }

  void _say(String message) {
    if (mounted) showToast(context, message);
  }

  /// The aim drifts in a lissajous over the board; timing the tap is
  /// the skill, exactly as the approved board puts it: aim settles,
  /// then tap.
  Offset get _aimPoint {
    final t = _aim.value * 2 * math.pi;
    return Offset(
      0.78 * math.sin(2 * t + _phase),
      0.78 * math.sin(3 * t + _phase * 1.7),
    );
  }

  void _throw() {
    final link = _link;
    if (_over) return;
    if (link != null && !link.myTurn) return;
    // A little scatter so no two throws land the same.
    final scatter = Offset(
      (_random.nextDouble() - 0.5) * 0.05,
      (_random.nextDouble() - 0.5) * 0.05,
    );
    final landing = _aimPoint + scatter;
    final (points, label) = _dartScore(landing);
    // The partner sees a turn when it ends: one move per dart would flip the
    // server's turn after the first.
    var text = '';
    var turnOver = false;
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
        _recent.add('${gamePlayerName(_player)} checked out on $label.');
        return;
      }
      if (remaining < 0 || remaining == 1) {
        // Bust: the whole turn comes back off the board.
        _left[_player] = _turnStart;
        text =
            '${gamePlayerName(_player)} bust on $label. '
            'Back to $_turnStart.';
        _recent.add(text);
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
        _recent.add(text);
        _endTurn();
        turnOver = true;
      }
    });
    if (link == null) return;
    if (_winner != null) {
      unawaited(link.finish('me', _wire()));
    } else if (turnOver) {
      unawaited(link.move(text, _wire()));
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
    if (link != null) {
      if (link.active || link.invited) return;
      unawaited(_rematch());
      return;
    }
    setState(() {
      _starter = 1 - _starter;
      _player = _starter;
      _left = [301, 301];
      _dartsLeft = 3;
      _turnScore = 0;
      _turnStart = 301;
      _marks[0] = [];
      _marks[1] = [];
      _over = false;
      _winner = null;
      _lastThrow = null;
      _recent.add('New leg. ${gamePlayerName(_starter)} throws first.');
    });
  }

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Darts 301',
      subtitle: 'Versus. Count down to exactly zero.',
      howToPlay:
          'Three darts a turn. The aim drifts over the board; tap '
          'anywhere on it to throw where the aim sits. Doubles and '
          'trebles count, bullseye is 50. Land on exactly zero to '
          'win. Go below zero, or leave yourself 1, and the turn '
          'busts back to where it started.',
      recentTurns: _link?.recent ?? _recent,
      scores: [
        ('${Couple.selfName} left', '${_left[0]}'),
        ('${Couple.partnerName} left', '${_left[1]}'),
        ('Darts', '$_dartsLeft'),
      ],
      bannerPlayer: _over ? (_winner ?? _player) : _player,
      bannerText: _over
          ? '${gamePlayerName(_winner ?? _player)} takes the leg. '
                '${_left[0]} to ${_left[1]}.'
          : _lastThrow == null
          ? (_link != null && _player != 0
                ? '${gamePlayerName(_player)} throws. Aim settles, then tap.'
                : 'Your throw, ${gamePlayerName(_player)}. '
                      'Aim settles, then tap.')
          : '$_lastThrow ${gamePlayerName(_player)} to throw, '
                '$_dartsLeft ${_dartsLeft == 1 ? 'dart' : 'darts'} left.',
      gameOver: _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: _playAgain,
      onPassTurn: () {
        if (_link != null) {
          return 'Turns follow the two phones. Play to hand it over.';
        }
        if (_over) return 'The leg is finished. Play again for another.';
        setState(() {
          _recent.add(
            '${gamePlayerName(_player)} passed with '
            '$_dartsLeft ${_dartsLeft == 1 ? 'dart' : 'darts'} unthrown.',
          );
          _lastThrow = '${gamePlayerName(_player)} passed.';
          _endTurn();
        });
        return '${gamePlayerName(_player)} to throw.';
      },
      onResign: () {
        final link = _link;
        if (link != null) {
          if (!link.active) return 'Nothing to resign.';
          unawaited(link.resign());
          return 'Match resigned. ${Couple.partnerName} takes this one.';
        }
        if (_over) return 'The leg is already finished.';
        setState(() {
          _over = true;
          _winner = 1 - _player;
          _recent.add(
            '${gamePlayerName(_player)} resigned. '
            '${gamePlayerName(_winner!)} takes the leg.',
          );
        });
        return '${gamePlayerName(_winner!)} takes the leg.';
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
                  aim: _over ? null : _aimPoint,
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

    for (var segment = 0; segment < 20; segment++) {
      final single = segment.isEven ? Nest.n900 : Nest.n100;
      final ring = segment.isEven ? cobalt : tangerine;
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
    canvas.drawCircle(center, play * 0.16, Paint()..color = tangerine);
    canvas.drawCircle(center, play * 0.07, Paint()..color = cobalt);

    // Darts already thrown, in each thrower's colour.
    for (final player in [0, 1]) {
      for (final mark in marks[player] ?? const <Offset>[]) {
        final at = center + mark * play;
        canvas.drawCircle(at, outer * 0.022, Paint()..color = Nest.n0);
        canvas.drawCircle(
          at,
          outer * 0.016,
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
      // Dashed aim ring, as drawn on the approved board.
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
