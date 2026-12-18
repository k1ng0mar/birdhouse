/// Table Tennis, live local.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../session.dart';
import '../theme.dart';
import 'game_shell.dart';

class TableTennisPage extends StatefulWidget {
  const TableTennisPage({super.key});

  @override
  State<TableTennisPage> createState() => _TableTennisState();
}

class _TableTennisState extends State<TableTennisPage>
    with SingleTickerProviderStateMixin {
  static const _ballRadius = 11.0;
  static const _paddleWidth = 92.0;
  static const _paddleInset = 34.0; // paddle centre from each end, px

  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  Size _boardSize = Size.zero;
  final List<int> _points = [0, 0];
  final List<String> _recent = [];
  // Paddle centre x, normalised. Index 0 is the bottom player.
  final List<double> _paddles = [0.5, 0.5];
  final List<double> _paddleVel = [0, 0]; // px per second, for spin
  final Map<int, int> _pointerPaddle = {}; // pointer id -> player
  Offset _ball = const Offset(0.5, 0.85);
  Offset _ballVel = Offset.zero; // px per second
  bool _waiting = true; // between points, serve coming
  bool _serveFlip = false; // pass turn hands the serve over once
  int? _winner;
  Timer? _serveTimer;

  bool get _over => _winner != null;

  /// Serve swaps every two points, every point once both reach ten.
  int get _server {
    final total = _points[0] + _points[1];
    final base = (_points[0] >= 10 && _points[1] >= 10)
        ? total % 2
        : (total ~/ 2) % 2;
    return _serveFlip ? 1 - base : base;
  }

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
    _queueServe();
  }

  @override
  void dispose() {
    _serveTimer?.cancel();
    _ticker.dispose();
    super.dispose();
  }

  void _queueServe() {
    _waiting = true;
    _ballVel = Offset.zero;
    _serveTimer?.cancel();
    _serveTimer = Timer(const Duration(milliseconds: 1100), _serve);
  }

  void _serve() {
    if (!mounted || _over || _boardSize == Size.zero) {
      // Board not laid out yet on the first serve: try again shortly.
      if (mounted && !_over) {
        _serveTimer = Timer(const Duration(milliseconds: 300), _serve);
      }
      return;
    }
    final server = _server;
    setState(() {
      _waiting = false;
      _ball = Offset(
        _paddles[server],
        server == 0
            ? 1 - (_paddleInset + 26) / _boardSize.height
            : (_paddleInset + 26) / _boardSize.height,
      );
      // Angle alternates with the score so serves do not repeat.
      final angle = ((_points[0] + _points[1]) % 3 - 1) * 90.0;
      _ballVel = Offset(angle, server == 0 ? -430 : 430);
    });
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (dt <= 0 || dt > 0.05 || _boardSize == Size.zero) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    if (_over) return;
    if (_waiting) {
      // Ball rests on the server's paddle while they line up.
      final server = _server;
      final resting = Offset(
        _paddles[server],
        server == 0
            ? 1 - (_paddleInset + 26) / _boardSize.height
            : (_paddleInset + 26) / _boardSize.height,
      );
      if (resting != _ball) setState(() => _ball = resting);
      return;
    }
    setState(() => _step(dt));
  }

  void _step(double dt) {
    final w = _boardSize.width;
    final h = _boardSize.height;
    var pos = Offset(
      _ball.dx + _ballVel.dx * dt / w,
      _ball.dy + _ballVel.dy * dt / h,
    );
    var vel = _ballVel;
    // Side walls bounce: arcade simplification, keeps rallies alive on a
    // phone-width table instead of ending on every wide ball.
    if (pos.dx * w < _ballRadius) {
      pos = Offset(_ballRadius / w, pos.dy);
      vel = Offset(-vel.dx, vel.dy);
    } else if (pos.dx * w > w - _ballRadius) {
      pos = Offset(1 - _ballRadius / w, pos.dy);
      vel = Offset(-vel.dx, vel.dy);
    }
    // Paddles.
    for (final player in [0, 1]) {
      final paddleY = player == 0 ? h - _paddleInset : _paddleInset;
      final movingToward = player == 0 ? vel.dy > 0 : vel.dy < 0;
      final crossed = player == 0
          ? _ball.dy * h < paddleY && pos.dy * h >= paddleY - _ballRadius
          : _ball.dy * h > paddleY && pos.dy * h <= paddleY + _ballRadius;
      if (!movingToward || !crossed) continue;
      final offsetPx = pos.dx * w - _paddles[player] * w;
      if (offsetPx.abs() > _paddleWidth / 2 + _ballRadius) continue;
      final speed = math.min(vel.dy.abs() * 1.06 + 24, 980.0);
      vel = Offset(
        (offsetPx / (_paddleWidth / 2) * 330 + _paddleVel[player] * 0.35).clamp(
          -560,
          560,
        ),
        player == 0 ? -speed : speed,
      );
      pos = Offset(
        pos.dx,
        (paddleY + (player == 0 ? -_ballRadius - 1 : _ballRadius + 1)) / h,
      );
    }
    _ball = pos;
    _ballVel = vel;
    if (pos.dy * h < -_ballRadius) {
      _point(0);
    } else if (pos.dy * h > h + _ballRadius) {
      _point(1);
    }
  }

  void _point(int scorer) {
    _points[scorer]++;
    _serveFlip = false;
    _recent.add(
      '${gamePlayerName(scorer)} takes the point. ${_points[0]} to ${_points[1]}.',
    );
    final other = 1 - scorer;
    if (_points[scorer] >= 11 && _points[scorer] - _points[other] >= 2) {
      _winner = scorer;
      _recent.add('${gamePlayerName(scorer)} wins the game.');
    } else {
      _queueServe();
    }
  }

  void _movePaddle(int player, double xPx, double dtSeconds) {
    final w = _boardSize.width;
    if (w == 0) return;
    final next = (xPx / w).clamp(
      _paddleWidth / 2 / w,
      1 - _paddleWidth / 2 / w,
    );
    if (dtSeconds > 0) {
      _paddleVel[player] = (next - _paddles[player]) * w / dtSeconds;
    }
    _paddles[player] = next;
  }

  void _pointerDown(PointerDownEvent event) {
    if (_over || _boardSize == Size.zero) return;
    final player = event.localPosition.dy > _boardSize.height / 2 ? 0 : 1;
    _pointerPaddle[event.pointer] = player;
    setState(() => _movePaddle(player, event.localPosition.dx, 0));
  }

  void _pointerMove(PointerMoveEvent event) {
    final player = _pointerPaddle[event.pointer];
    if (player == null) return;
    setState(
      // Pointer move cadence is roughly a frame; exact spin timing
      // does not need more precision than that.
      () => _movePaddle(player, event.localPosition.dx, 0.016),
    );
  }

  void _pointerUp(PointerEvent event) {
    final player = _pointerPaddle.remove(event.pointer);
    if (player != null) _paddleVel[player] = 0;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return GameShell(
      title: 'Table Tennis',
      subtitle: 'Versus, live on this screen. Fast hands, faster mouths.',
      howToPlay:
          'Both of you play at once, one paddle at each end. Drag on '
          'your half to move your paddle. Where the ball lands on the '
          'paddle sets its angle, and a moving paddle adds spin. Serve '
          'swaps every two points. First to 11, clear by two.',
      recentTurns: _recent,
      scores: [
        (Couple.selfName, '${_points[0]}'),
        (Couple.partnerName, '${_points[1]}'),
        ('Serve', gamePlayerName(_server)),
      ],
      bannerPlayer: _winner ?? _server,
      bannerText: _winner != null
          ? '${gamePlayerName(_winner!)} wins ${_points[_winner!]} to '
                '${_points[1 - _winner!]}.'
          : _waiting
          ? '${gamePlayerName(_server)} serves. Drag your paddle, '
                '${_server == 0 ? Couple.partnerName : Couple.selfName}, get ready.'
          : 'Rally on. Do not let it past your end.',
      gameOver: _over,
      onPlayAgain: () => setState(() {
        _points[0] = 0;
        _points[1] = 0;
        _winner = null;
        _serveFlip = false;
        _recent.add('New game. First to 11.');
        _queueServe();
      }),
      onPassTurn: () {
        if (_over) return 'The game is finished. Play again to keep going.';
        if (!_waiting) return 'Mid-rally. Pass the serve between points.';
        setState(() => _serveFlip = !_serveFlip);
        return 'Serve handed to ${gamePlayerName(_server)}.';
      },
      onResign: () {
        if (_over) return 'The game is already finished.';
        _serveTimer?.cancel();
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
                color: colors.muted,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: colors.border, width: 2),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(26),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _TablePainter(
                          paddles: _paddles,
                          ball: _ball,
                          ballRadius: _ballRadius,
                          paddleWidth: _paddleWidth,
                          paddleInset: _paddleInset,
                          colorA: Nest.partnerA(context),
                          colorB: Nest.partnerB(context),
                          ink: colors.foreground,
                          faint: colors.border,
                          ballColor: colors.background,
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

class _TablePainter extends CustomPainter {
  final List<double> paddles;
  final Offset ball;
  final double ballRadius;
  final double paddleWidth;
  final double paddleInset;
  final Color colorA;
  final Color colorB;
  final Color ink;
  final Color faint;
  final Color ballColor;

  const _TablePainter({
    required this.paddles,
    required this.ball,
    required this.ballRadius,
    required this.paddleWidth,
    required this.paddleInset,
    required this.colorA,
    required this.colorB,
    required this.ink,
    required this.faint,
    required this.ballColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Table lines: centre line and the net across the middle.
    canvas.drawLine(
      Offset(size.width / 2, 0),
      Offset(size.width / 2, size.height),
      Paint()
        ..strokeWidth = 2
        ..color = faint,
    );
    final netPaint = Paint()
      ..strokeWidth = 4
      ..color = ink;
    for (var x = 6.0; x < size.width - 6; x += 18) {
      canvas.drawLine(
        Offset(x, size.height / 2),
        Offset(math.min(x + 10, size.width - 6), size.height / 2),
        netPaint,
      );
    }
    // Paddles.
    for (final player in [0, 1]) {
      final centre = Offset(
        paddles[player] * size.width,
        player == 0 ? size.height - paddleInset : paddleInset,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: centre, width: paddleWidth, height: 13),
          const Radius.circular(7),
        ),
        Paint()..color = player == 0 ? colorA : colorB,
      );
    }
    // Ball.
    final centre = Offset(ball.dx * size.width, ball.dy * size.height);
    canvas.drawCircle(centre, ballRadius, Paint()..color = ballColor);
    canvas.drawCircle(
      centre,
      ballRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = ink,
    );
  }

  @override
  bool shouldRepaint(_TablePainter old) => true;
}
