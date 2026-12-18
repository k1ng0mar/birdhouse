/// Sling Puck, live local.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../session.dart';
import '../theme.dart';
import 'game_shell.dart';

class _Puck {
  Offset pos; // normalised 0..1 across the board
  Offset vel; // normalised units per second
  final int owner;
  _Puck(this.pos, this.owner) : vel = Offset.zero;
}

class SlingPuckPage extends StatefulWidget {
  const SlingPuckPage({super.key});

  @override
  State<SlingPuckPage> createState() => _SlingPuckState();
}

class _SlingPuckState extends State<SlingPuckPage>
    with SingleTickerProviderStateMixin {
  static const _puckRadius = 18.0;
  static const _gapHalf = 40.0; // half the divider gap, px
  static const _roundsToWin = 3;

  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  Size _boardSize = Size.zero;
  List<_Puck> _pucks = [];
  // pointer id -> (puck, grab point px, current point px)
  final Map<int, (_Puck, Offset, Offset)> _grabs = {};
  final List<int> _rounds = [0, 0];
  final List<String> _recent = [];
  int? _winner;
  int? _roundWinner;
  Timer? _roundTimer;

  bool get _over => _winner != null;
  int get _bottomCount => _pucks.where((p) => p.pos.dy > 0.5).length;
  int get _topCount => _pucks.where((p) => p.pos.dy <= 0.5).length;

  @override
  void initState() {
    super.initState();
    _rack();
    _ticker = createTicker(_tick)..start();
  }

  @override
  void dispose() {
    _roundTimer?.cancel();
    _ticker.dispose();
    super.dispose();
  }

  void _rack() {
    _grabs.clear();
    _roundWinner = null;
    _pucks = [
      for (var i = 0; i < 5; i++) _Puck(Offset(0.18 + i * 0.16, 0.82), 0),
      for (var i = 0; i < 5; i++) _Puck(Offset(0.18 + i * 0.16, 0.18), 1),
    ];
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (dt <= 0 || dt > 0.05 || _boardSize == Size.zero) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    if (_over || _roundWinner != null) return;
    final moving = _pucks.any((p) => p.vel.distance > 0.001);
    if (!moving && _grabs.isEmpty) return;
    setState(() => _step(dt));
    _checkRound();
  }

  void _step(double dt) {
    final w = _boardSize.width;
    final h = _boardSize.height;
    final grabbed = {for (final grab in _grabs.values) grab.$1};
    for (final puck in _pucks) {
      if (grabbed.contains(puck)) continue;
      final prev = puck.pos;
      var pos = puck.pos + puck.vel * dt;
      var vel = puck.vel * math.pow(0.35, dt).toDouble(); // friction
      if (vel.distance < 0.01) vel = Offset.zero;
      // Walls.
      final rx = _puckRadius / w;
      final ry = _puckRadius / h;
      if (pos.dx < rx) {
        pos = Offset(rx, pos.dy);
        vel = Offset(-vel.dx * 0.82, vel.dy);
      } else if (pos.dx > 1 - rx) {
        pos = Offset(1 - rx, pos.dy);
        vel = Offset(-vel.dx * 0.82, vel.dy);
      }
      if (pos.dy < ry) {
        pos = Offset(pos.dx, ry);
        vel = Offset(vel.dx, -vel.dy * 0.82);
      } else if (pos.dy > 1 - ry) {
        pos = Offset(pos.dx, 1 - ry);
        vel = Offset(vel.dx, -vel.dy * 0.82);
      }
      // Divider: a bar across the middle with a gap in the centre. A
      // puck outside the gap bounces back to the side it came from.
      final midY = h / 2;
      final yPx = pos.dy * h;
      final xPx = pos.dx * w;
      if ((xPx - w / 2).abs() > _gapHalf &&
          (yPx - midY).abs() < _puckRadius + 3) {
        final fromBelow = prev.dy > 0.5;
        pos = Offset(
          pos.dx,
          (midY + (fromBelow ? _puckRadius + 3 : -_puckRadius - 3)) / h,
        );
        vel = Offset(vel.dx, -vel.dy * 0.82);
      }
      puck.pos = pos;
      puck.vel = vel;
    }
    // Puck against puck: equal mass, swap the velocity along the line
    // between centres. Good enough for wooden discs.
    for (var i = 0; i < _pucks.length; i++) {
      for (var j = i + 1; j < _pucks.length; j++) {
        final a = _pucks[i];
        final b = _pucks[j];
        final deltaPx = Offset(
          (b.pos.dx - a.pos.dx) * w,
          (b.pos.dy - a.pos.dy) * h,
        );
        final dist = deltaPx.distance;
        if (dist == 0 || dist >= _puckRadius * 2) continue;
        final normal = deltaPx / dist;
        final push = (_puckRadius * 2 - dist) / 2;
        if (!grabbed.contains(a)) {
          a.pos -= Offset(normal.dx * push / w, normal.dy * push / h);
        }
        if (!grabbed.contains(b)) {
          b.pos += Offset(normal.dx * push / w, normal.dy * push / h);
        }
        final aVelPx = Offset(a.vel.dx * w, a.vel.dy * h);
        final bVelPx = Offset(b.vel.dx * w, b.vel.dy * h);
        final along =
            (bVelPx - aVelPx).dx * normal.dx + (bVelPx - aVelPx).dy * normal.dy;
        if (along < 0) {
          final impulse = normal * along;
          if (!grabbed.contains(a)) {
            final v = aVelPx + impulse;
            a.vel = Offset(v.dx / w, v.dy / h);
          }
          if (!grabbed.contains(b)) {
            final v = bVelPx - impulse;
            b.vel = Offset(v.dx / w, v.dy / h);
          }
        }
      }
    }
  }

  void _checkRound() {
    if (_over || _roundWinner != null || _pucks.isEmpty) return;
    // A puck still in the gap has not cleared anything yet.
    if (_pucks.any((p) => (p.pos.dy - 0.5).abs() < 0.07)) return;
    // First to clear their own side takes the round.
    final winner = _bottomCount == 0
        ? 0
        : _topCount == 0
        ? 1
        : null;
    if (winner == null) return;
    setState(() {
      _roundWinner = winner;
      _rounds[winner]++;
      _recent.add(
        '${gamePlayerName(winner)} cleared their side. '
        'Rounds ${_rounds[0]} to ${_rounds[1]}.',
      );
      if (_rounds[winner] >= _roundsToWin) _winner = winner;
    });
    if (!_over) {
      _roundTimer = Timer(const Duration(milliseconds: 1400), () {
        if (mounted) setState(_rack);
      });
    }
  }

  void _pointerDown(PointerDownEvent event) {
    if (_over || _roundWinner != null || _boardSize == Size.zero) return;
    final point = event.localPosition;
    _Puck? nearest;
    var best = 52.0;
    for (final puck in _pucks) {
      if (_grabs.values.any((grab) => grab.$1 == puck)) continue;
      // You sling from your own end: only pucks on your half.
      final puckPx = Offset(
        puck.pos.dx * _boardSize.width,
        puck.pos.dy * _boardSize.height,
      );
      final sameHalf =
          (point.dy > _boardSize.height / 2) ==
          (puckPx.dy > _boardSize.height / 2);
      if (!sameHalf) continue;
      final dist = (puckPx - point).distance;
      if (dist < best) {
        best = dist;
        nearest = puck;
      }
    }
    if (nearest == null) return;
    setState(() {
      nearest!.vel = Offset.zero;
      _grabs[event.pointer] = (nearest, point, point);
    });
  }

  void _pointerMove(PointerMoveEvent event) {
    final grab = _grabs[event.pointer];
    if (grab == null) return;
    setState(
      () => _grabs[event.pointer] = (grab.$1, grab.$2, event.localPosition),
    );
  }

  void _pointerUp(PointerEvent event) {
    final grab = _grabs.remove(event.pointer);
    if (grab == null) return;
    final (puck, start, current) = grab;
    // Pull back, release: launch opposite the pull.
    var launchPx = (start - current) * 6.5;
    if (launchPx.distance > 1500) {
      launchPx = launchPx / launchPx.distance * 1500;
    }
    setState(() {
      if (launchPx.distance > 60) {
        puck.vel = Offset(
          launchPx.dx / _boardSize.width,
          launchPx.dy / _boardSize.height,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return GameShell(
      title: 'Sling Puck',
      subtitle: 'Versus, live on this screen. First to clear their side.',
      howToPlay:
          'Both of you play at once, one at each end. Grab a puck on '
          'your half, pull back and release to sling it through the gap '
          'in the divider. First to get every puck off their side takes '
          'the round, first to $_roundsToWin rounds takes the match.',
      recentTurns: _recent,
      scores: [
        ('${Couple.selfName} rounds', '${_rounds[0]}'),
        ('${Couple.partnerName} rounds', '${_rounds[1]}'),
        ('On your side', '$_bottomCount'),
      ],
      bannerPlayer: _winner ?? _roundWinner ?? 0,
      bannerText: _winner != null
          ? '${gamePlayerName(_winner!)} takes the match '
                '${_rounds[_winner!]} rounds to ${_rounds[1 - _winner!]}.'
          : _roundWinner != null
          ? '${gamePlayerName(_roundWinner!)} cleared their side. Re-racking.'
          : 'Pull back and release to sling. '
                '${Couple.partnerName} plays from the top.',
      gameOver: _over,
      onPlayAgain: () => setState(() {
        _rounds[0] = 0;
        _rounds[1] = 0;
        _winner = null;
        _rack();
        _recent.add('New match. First to $_roundsToWin rounds.');
      }),
      onPassTurn: () {
        if (_over) return 'The match is finished. Play again to keep going.';
        // Live game, no turns: passing re-racks a stuck round instead.
        _roundTimer?.cancel();
        setState(_rack);
        return 'No turns here, it is live. Round re-racked.';
      },
      onResign: () {
        if (_over) return 'The match is already finished.';
        _roundTimer?.cancel();
        setState(() {
          _winner = 1;
          _recent.add('${Couple.selfName} resigned.');
        });
        return 'Match resigned. ${Couple.partnerName} takes this one.';
      },
      board: LayoutBuilder(
        builder: (context, constraints) {
          _boardSize = Size(constraints.maxWidth, constraints.maxHeight);
          return Listener(
            onPointerDown: _pointerDown,
            onPointerMove: _pointerMove,
            onPointerUp: _pointerUp,
            onPointerCancel: _pointerUp,
            child: Container(
              decoration: BoxDecoration(
                color: colors.background,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: colors.border, width: 2),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(26),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _SlingPainter(
                          pucks: _pucks,
                          grabs: _grabs.values.toList(),
                          radius: _puckRadius,
                          gapHalf: _gapHalf,
                          colorA: Nest.partnerA(context),
                          colorB: Nest.partnerB(context),
                          ink: colors.foreground,
                          faint: colors.border,
                        ),
                      ),
                    ),
                    Positioned(
                      top: 12,
                      left: 14,
                      child: gameEndLabel(Couple.partnerName),
                    ),
                    Positioned(
                      bottom: 12,
                      left: 14,
                      child: gameEndLabel(Couple.selfName),
                    ),
                    Positioned(top: 12, right: 14, child: gameEndLabel('LIVE')),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SlingPainter extends CustomPainter {
  final List<_Puck> pucks;
  final List<(_Puck, Offset, Offset)> grabs;
  final double radius;
  final double gapHalf;
  final Color colorA;
  final Color colorB;
  final Color ink;
  final Color faint;

  const _SlingPainter({
    required this.pucks,
    required this.grabs,
    required this.radius,
    required this.gapHalf,
    required this.colorA,
    required this.colorB,
    required this.ink,
    required this.faint,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height / 2;
    // Centre circle and divider with its gap.
    canvas.drawCircle(
      Offset(size.width / 2, midY),
      gapHalf,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = faint,
    );
    final bar = Paint()..color = ink;
    canvas.drawRect(
      Rect.fromLTWH(0, midY - 3, size.width / 2 - gapHalf, 6),
      bar,
    );
    canvas.drawRect(
      Rect.fromLTWH(
        size.width / 2 + gapHalf,
        midY - 3,
        size.width / 2 - gapHalf,
        6,
      ),
      bar,
    );
    // Aim lines for held pucks.
    for (final (puck, start, current) in grabs) {
      final centre = Offset(
        puck.pos.dx * size.width,
        puck.pos.dy * size.height,
      );
      final aim = centre + (start - current);
      canvas.drawLine(
        centre,
        aim,
        Paint()
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..color = (puck.owner == 0 ? colorA : colorB).withValues(alpha: 0.55),
      );
    }
    for (final puck in pucks) {
      final centre = Offset(
        puck.pos.dx * size.width,
        puck.pos.dy * size.height,
      );
      canvas.drawCircle(
        centre,
        radius,
        Paint()..color = puck.owner == 0 ? colorA : colorB,
      );
      canvas.drawCircle(
        centre,
        radius * 0.55,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = Nest.n0.withValues(alpha: 0.75),
      );
    }
  }

  @override
  bool shouldRepaint(_SlingPainter old) => true;
}
