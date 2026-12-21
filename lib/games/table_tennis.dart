/// Table Tennis, live on both phones: the host runs the table, the guest
/// draws it from snapshots and sends its paddle. Each phone plays from the
/// bottom of its own screen.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../feel.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

class TableTennisPage extends StatefulWidget {
  const TableTennisPage({super.key, this.link});

  /// Set when the board opens on an invite or a game already under way;
  /// a fresh board hosts its own as it opens.
  final GameLink? link;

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
  // Paddle centre x, normalised in the host's view. Index 0 is the host
  // at the bottom of the host's table, 1 the guest at the top of it.
  final List<double> _paddles = [0.5, 0.5];
  final List<double> _paddleVel = [0, 0]; // px per second, for spin

  /// The partner's paddle as drawn: it eases toward [_paddles] so a paddle
  /// that arrives ten times a second still slides.
  double _drawnPartnerPaddle = 0.5;
  final Map<int, int> _pointerPaddle = {}; // pointer id -> player
  Offset _ball = const Offset(0.5, 0.85);
  Offset _ballVel = Offset.zero; // px per second on the host
  Offset _ballVelN = Offset.zero; // normalised per second, for the glide
  bool _waiting = true; // between points, serve coming
  int? _winner; // absolute: 0 the host, 1 the guest
  Timer? _serveTimer;
  GameLink? _link;
  GameTally? _tally;
  bool _hostFailed = false;
  Timer? _broadcast; // host: snapshots to the guest, 10 a second
  Timer? _paddleSend; // guest: one paddle message per 100ms

  /// Paddle touches per player and wall bounces, counted on the host so
  /// the guest hears the same rally.
  final List<int> _hits = [0, 0];
  int _walls = 0;
  int _recentSent = -1;

  bool get _over => _winner != null;

  /// The host runs the board and decides the points. With no link yet this
  /// phone holds that role, but nothing moves until the partner is in.
  bool get _host => _link?.isHost ?? true;
  bool get _guest => !_host;
  int get _mySeat => _guest ? 1 : 0;
  int _rel(int seat) => seat == _mySeat ? 0 : 1;
  bool get _live => _link?.active == true && !_over;

  /// Serve swaps every two points, every point once both reach ten.
  int get _server {
    final total = _points[0] + _points[1];
    return (_points[0] >= 10 && _points[1] >= 10)
        ? total % 2
        : (total ~/ 2) % 2;
  }

  @override
  void initState() {
    super.initState();
    _link = widget.link;
    _bind();
    _ticker = createTicker(_tick)..start();
    _queueServe();
    unawaited(_loadTally());
  }

  @override
  void didUpdateWidget(TableTennisPage old) {
    super.didUpdateWidget(old);
    if (old.link == widget.link) return;
    _unbind();
    _link = widget.link;
    _bind();
  }

  @override
  void dispose() {
    _broadcast?.cancel();
    _paddleSend?.cancel();
    _unbind();
    _link?.close();
    _serveTimer?.cancel();
    _ticker.dispose();
    super.dispose();
  }

  /// Gives the link its inbox and, on the host, starts the snapshot clock.
  /// Ten a second is the ceiling the relay allows.
  void _bind() {
    _broadcast?.cancel();
    _broadcast = null;
    _paddleSend?.cancel();
    _paddleSend = null;
    final link = _link;
    if (link == null) return;
    link.onLive = _onLive;
    link.addListener(_onLink);
    if (link.isHost) {
      _broadcast = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (mounted && _link?.active == true) _link?.sendLive(_snapshot());
      });
    }
  }

  void _unbind() {
    _link?.onLive = null;
    _link?.removeListener(_onLink);
  }

  /// The link's own news: the partner accepting, or the server's result
  /// (a resignation from either phone lands here).
  void _onLink() {
    final link = _link;
    if (!mounted || link == null) return;
    if (link.status == 'finished' && !_over) {
      _serveTimer?.cancel();
      _winner = link.iWon ? _mySeat : 1 - _mySeat;
    }
    if (link.over) unawaited(_loadTally());
    setState(() {});
  }

  /// The running score from the server, so both phones and every rematch
  /// show the same wins.
  Future<void> _loadTally() async {
    if (!api.configured || !Couple.paired) return;
    try {
      final all = await api.gamesSummary();
      if (!mounted) return;
      setState(
        () => _tally = all.where((t) => t.kind == 'table_tennis').firstOrNull,
      );
    } on ApiException {
      // The banner leaves the record out until it loads.
    }
  }

  // --- two phones: the host runs the board, the guest draws it ---

  Map<String, dynamic> _wire() => {
    'points': [_points[0], _points[1]],
    'winner': _winner,
  };

  static double _r(double v) => (v * 10000).roundToDouble() / 10000;

  Map<String, dynamic> _snapshot() {
    final w = _boardSize.width == 0 ? 1.0 : _boardSize.width;
    final h = _boardSize.height == 0 ? 1.0 : _boardSize.height;
    final sendRecent = _recent.length != _recentSent;
    _recentSent = _recent.length;
    return {
      't': 'snap',
      'bx': _r(_ball.dx),
      'by': _r(_ball.dy),
      // Normalised, since the two tables are not the same size in pixels.
      'nvx': _r(_ballVel.dx / w),
      'nvy': _r(_ballVel.dy / h),
      'p0': _r(_paddles[0]),
      'pts': [_points[0], _points[1]],
      'wait': _waiting,
      'winner': _winner,
      'hits': [_hits[0], _hits[1]],
      'walls': _walls,
      if (sendRecent)
        'recent': _recent.length > 8
            ? _recent.sublist(_recent.length - 8)
            : List<String>.of(_recent),
    };
  }

  void _onLive(Map<String, dynamic> live) {
    if (!mounted) return;
    final type = live['t'];
    if (type == 'paddle') {
      _takePaddle(live);
    } else if (type == 'resign') {
      _takeResign();
    } else if (_guest) {
      _takeSnapshot(live);
    }
  }

  static double? _finite(Object? v) =>
      v is num && v.toDouble().isFinite ? v.toDouble() : null;

  /// The guest's paddle, applied to the sim that decides the points.
  void _takePaddle(Map<String, dynamic> live) {
    final x = _finite(live['x']);
    if (!_host || x == null || _boardSize == Size.zero) return;
    // Read as data: on the table, and no faster than a hand.
    final v = (_finite(live['v']) ?? 0).clamp(-4000.0, 4000.0);
    setState(() {
      _movePaddle(1, x.clamp(0.0, 1.0) * _boardSize.width, 0);
      _paddleVel[1] = v;
    });
  }

  /// A resignation the guest sent over the relay: it has told the server
  /// itself, so this phone only stops the table.
  void _takeResign() {
    if (!_host || _over) return;
    _serveTimer?.cancel();
    setState(() {
      _winner = 0;
      _recent.add('${gamePlayerName(1)} resigned.');
    });
  }

  /// The host's board, drawn here without being run here. Paddle 1 is this
  /// phone's own: the host echoes it back a frame late, so the finger stays
  /// the source for it.
  void _takeSnapshot(Map<String, dynamic> live) {
    final pts = live['pts'];
    final hits = live['hits'];
    final walls = live['walls'];
    final before = [_points[0], _points[1]];
    final beforeHits = [_hits[0], _hits[1]];
    final beforeWalls = _walls;
    final wasWaiting = _waiting;
    setState(() {
      final bx = _finite(live['bx']);
      final by = _finite(live['by']);
      if (bx != null && by != null) {
        _ball = Offset(bx.clamp(-0.2, 1.2), by.clamp(-0.2, 1.2));
      }
      _ballVelN = Offset(
        (_finite(live['nvx']) ?? 0).clamp(-5.0, 5.0),
        (_finite(live['nvy']) ?? 0).clamp(-5.0, 5.0),
      );
      final p0 = _finite(live['p0']);
      if (p0 != null) _paddles[0] = p0.clamp(0.0, 1.0);
      if (pts is List && pts.length == 2 && pts[0] is num && pts[1] is num) {
        _points[0] = (pts[0] as num).toInt().clamp(0, 99);
        _points[1] = (pts[1] as num).toInt().clamp(0, 99);
      }
      if (hits is List &&
          hits.length == 2 &&
          hits[0] is num &&
          hits[1] is num) {
        _hits[0] = (hits[0] as num).toInt();
        _hits[1] = (hits[1] as num).toInt();
      }
      if (walls is num) _walls = walls.toInt();
      _waiting = live['wait'] == true;
      final w = live['winner'];
      _winner ??= w is num && (w == 0 || w == 1) ? w.toInt() : null;
      final recent = live['recent'];
      if (recent is List) {
        _recent
          ..clear()
          ..addAll([
            for (final line in recent.take(8))
              if (line is String) line,
          ]);
      }
    });
    // The same rally sounds on this phone; only this phone's own paddle
    // carries a buzz.
    if (_hits[1] > beforeHits[1]) Feel.play(Sfx.paddle);
    if (_hits[0] > beforeHits[0]) Feel.play(Sfx.paddle, haptic: false);
    if (_walls > beforeWalls) Feel.play(Sfx.tick, haptic: false);
    if (wasWaiting && !_waiting) {
      Feel.play(Sfx.whoosh, haptic: _server == _mySeat, buzzAs: Buzz.tick);
    }
    if (!_over) {
      if (_points[1] > before[1]) _cuePoint(1);
      if (_points[0] > before[0]) _cuePoint(0);
    }
  }

  /// A point to [scorer]: a bright sound for this phone's point, a miss
  /// for the partner's.
  void _cuePoint(int scorer) {
    if (scorer == _mySeat) {
      Feel.play(Sfx.coin);
    } else {
      Feel.play(Sfx.miss, buzzAs: Buzz.click);
    }
  }

  /// The guest's paddle, at most ten messages a second.
  void _sendPaddle() {
    if (_paddleSend != null) return;
    _paddleSend = Timer(const Duration(milliseconds: 100), () {
      _paddleSend = null;
      final link = _link;
      if (!mounted || link == null || link.isHost) return;
      link.sendLive({
        't': 'paddle',
        'x': _r(_paddles[1]),
        'v': _paddleVel[1].roundToDouble(),
      });
    });
  }

  void _queueServe() {
    _waiting = true;
    _ballVel = Offset.zero;
    _serveTimer?.cancel();
    _serveTimer = Timer(const Duration(milliseconds: 1100), _serve);
  }

  void _serve() {
    if (!_host) return; // the guest's board comes from snapshots
    if (!mounted || _over) return;
    if (!_live || _boardSize == Size.zero) {
      // Nobody serves to an empty table: wait for the partner and layout.
      _serveTimer = Timer(const Duration(milliseconds: 300), _serve);
      return;
    }
    final server = _server;
    setState(() {
      _waiting = false;
      _ball = _restingBall(server);
      // Angle alternates with the score so serves do not repeat.
      final angle = ((_points[0] + _points[1]) % 3 - 1) * 90.0;
      _ballVel = Offset(angle, server == 0 ? -430 : 430);
    });
    Feel.play(Sfx.whoosh, haptic: server == _mySeat, buzzAs: Buzz.tick);
  }

  Offset _restingBall(int server) => Offset(
    _paddles[server],
    server == 0
        ? 1 - (_paddleInset + 26) / _boardSize.height
        : (_paddleInset + 26) / _boardSize.height,
  );

  void _tick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (dt <= 0 || dt > 0.05 || _boardSize == Size.zero) return;
    // The partner's paddle slides toward its last known place.
    final partner = 1 - _mySeat;
    final gap = _paddles[partner] - _drawnPartnerPaddle;
    final easing = gap.abs() > 0.0005;
    if (easing) _drawnPartnerPaddle += gap * math.min(1, dt * 14);
    if (_guest) {
      // Glide the ball along its last velocity between snapshots, never
      // past a paddle line: the host decides what happens there.
      if (_live && !_waiting && _ballVelN != Offset.zero) {
        final top = _paddleInset / _boardSize.height;
        final bottom = 1 - top;
        var next = _ball + _ballVelN * dt;
        final rx = _ballRadius / _boardSize.width;
        if (next.dx < rx || next.dx > 1 - rx) {
          _ballVelN = Offset(-_ballVelN.dx, _ballVelN.dy);
          next = Offset(next.dx.clamp(rx, 1 - rx), next.dy);
        }
        if (_ball.dy >= top && _ball.dy <= bottom) {
          next = Offset(next.dx, next.dy.clamp(top, bottom));
        }
        setState(() => _ball = next);
      } else if (easing) {
        setState(() {});
      }
      return;
    }
    if (ModalRoute.of(context)?.isCurrent != true) return;
    if (_over) return;
    if (_waiting) {
      // Ball rests on the server's paddle while they line up.
      final resting = _restingBall(_server);
      if (resting != _ball || easing) setState(() => _ball = resting);
      return;
    }
    if (!_live) return;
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
      _walls++;
      Feel.play(Sfx.tick, haptic: false);
    } else if (pos.dx * w > w - _ballRadius) {
      pos = Offset(1 - _ballRadius / w, pos.dy);
      vel = Offset(-vel.dx, vel.dy);
      _walls++;
      Feel.play(Sfx.tick, haptic: false);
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
      _hits[player]++;
      Feel.play(Sfx.paddle, haptic: player == _mySeat);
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
    _recent.add(
      '${gamePlayerName(_rel(scorer))} takes the point. '
      '${_points[0]} to ${_points[1]}.',
    );
    final other = 1 - scorer;
    if (_points[scorer] >= 11 && _points[scorer] - _points[other] >= 2) {
      _winner = scorer;
      _ballVel = Offset.zero;
      // Only the host ends a match; the guest draws the result it sends.
      final link = _link;
      if (link != null && link.isHost) {
        link.sendLive(_snapshot());
        unawaited(
          link
              .finish(_winner == 0 ? 'me' : 'partner', _wire())
              .then((_) => _loadTally()),
        );
      }
    } else {
      _cuePoint(scorer);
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
    if (!_host) _sendPaddle();
  }

  /// A finger's x on this phone, in the host's pixels: the guest's table
  /// is turned around, so left and right swap with it.
  double _simX(Offset local) => _guest ? _boardSize.width - local.dx : local.dx;

  void _pointerDown(PointerDownEvent event) {
    if (!_live || _boardSize == Size.zero) return;
    // Each end belongs to one phone: a drag anywhere moves this one's.
    final player = _mySeat;
    _pointerPaddle[event.pointer] = player;
    setState(() => _movePaddle(player, _simX(event.localPosition), 0));
  }

  void _pointerMove(PointerMoveEvent event) {
    final player = _pointerPaddle[event.pointer];
    if (player == null) return;
    setState(
      // Pointer move cadence is roughly a frame; exact spin timing
      // does not need more precision than that.
      () => _movePaddle(player, _simX(event.localPosition), 0.016),
    );
  }

  void _pointerUp(PointerEvent event) {
    final player = _pointerPaddle.remove(event.pointer);
    if (player == null) return;
    _paddleVel[player] = 0;
    if (!_host) _sendPaddle();
  }

  /// Hosts a fresh match and invites the partner as the board opens.
  Future<void> _startLinked() async {
    if (_link != null) return;
    try {
      final created = await GameLink.host('table_tennis', _wire());
      if (!mounted) {
        created.close();
        return;
      }
      setState(() {
        _link = created;
        _bind();
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _hostFailed = true);
        showToast(context, e.message);
      }
    }
  }

  /// A rematch is a fresh invite from whichever phone asks, so the partner
  /// accepts it from Games; this board leaves rather than sit on a dead one.
  Future<void> _rematch() async {
    final link = _link;
    if (link == null || link.active || link.invited) return;
    try {
      await link.rematch({
        'points': [0, 0],
        'winner': null,
      });
      if (mounted) Navigator.of(context).maybePop();
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message);
    }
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
    final w = _winner;
    if (w != null) {
      final record = _tally == null
          ? ''
          : ' Wins ${_tally!.myWins} to ${_tally!.partnerWins}.';
      return '${gamePlayerName(_rel(w))} wins ${_points[w]} to '
          '${_points[1 - w]}.$record';
    }
    if (_waiting) {
      return _server == _mySeat
          ? 'Your serve. Line up your paddle.'
          : '${gamePlayerName(1)} serves. Get ready.';
    }
    return 'Rally on. Do not let it past your end.';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return GameShell(
      title: 'Table Tennis',
      subtitle: 'Versus, live. Fast hands, faster mouths.',
      howToPlay:
          'One table, one paddle each, and you both play from the bottom '
          'of your own screen. Drag anywhere to move your paddle. Where the '
          'ball lands on the paddle sets its angle, and a moving paddle '
          'adds spin. Serve swaps every two points. First to 11, clear by '
          'two.',
      recentTurns: _recent,
      scores: [
        (gamePlayerName(0), '${_points[_mySeat]}'),
        (gamePlayerName(1), '${_points[1 - _mySeat]}'),
        ('Serve', gamePlayerName(_rel(_server))),
      ],
      bannerPlayer: _rel(_winner ?? _server),
      bannerText: _bannerText,
      gameOver: _over,
      link: _link,
      onPlayAgain: () => unawaited(_rematch()),
      onLink: api.configured && Couple.paired ? _startLinked : null,
      // The menu no longer offers a pass; the shell still asks for one.
      onPassTurn: () => '',
      onResign: () {
        final link = _link;
        if (_over || link == null || !link.active) {
          return 'Nothing to resign.';
        }
        _serveTimer?.cancel();
        setState(() {
          _winner = 1 - _mySeat;
          _recent.add('${gamePlayerName(0)} resigned.');
        });
        // The server records it from either phone; the host also hears it
        // on the relay so its table stops at once.
        if (_guest) link.sendLive(const {'t': 'resign'});
        unawaited(link.resign().then((_) => _loadTally()));
        return 'Match resigned. ${gamePlayerName(1)} takes this one.';
      },
      board: LayoutBuilder(
        builder: (context, constraints) {
          _boardSize = Size(constraints.maxWidth, constraints.maxHeight);
          // This phone's view: its own paddle at the bottom, the table
          // turned around on the guest.
          double viewX(double x) => _guest ? 1 - x : x;
          final ball = _guest ? Offset(1 - _ball.dx, 1 - _ball.dy) : _ball;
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
                          mine: viewX(_paddles[_mySeat]),
                          theirs: viewX(_drawnPartnerPaddle),
                          ball: ball,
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
                      child: gameEndLabel(gamePlayerName(1)),
                    ),
                    Positioned(
                      bottom: 12,
                      left: 14,
                      child: gameEndLabel(gamePlayerName(0)),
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
  /// Paddle centres in this phone's view: its own at the bottom.
  final double mine;
  final double theirs;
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
    required this.mine,
    required this.theirs,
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
    // Paddles: this phone's in cobalt at the bottom, the partner's on top.
    for (final (x, y, colour) in [
      (mine, size.height - paddleInset, colorA),
      (theirs, paddleInset, colorB),
    ]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(x * size.width, y),
            width: paddleWidth,
            height: 13,
          ),
          const Radius.circular(7),
        ),
        Paint()..color = colour,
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
