/// Sling Puck, live local.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

class _Puck {
  Offset pos; // normalised 0..1 across the board
  Offset vel; // normalised units per second
  final int owner;
  _Puck(this.pos, this.owner) : vel = Offset.zero;
}

class SlingPuckPage extends StatefulWidget {
  const SlingPuckPage({super.key, this.link});

  /// Two phones on one shared board; null is pass-and-play on this phone.
  final GameLink? link;

  @override
  State<SlingPuckPage> createState() => _SlingPuckState();
}

class _SlingPuckState extends State<SlingPuckPage>
    with SingleTickerProviderStateMixin {
  static const _puckRadius = 18.0;
  static const _gapHalf = 40.0; // half the divider gap, px
  static const _roundsToWin = 3;
  static const _beat = Duration(milliseconds: 100); // 10Hz, the wire ceiling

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
  GameLink? _link;
  Timer? _hostBeat; // the host's snapshot broadcast
  var _lastMoveSent = 0; // guest drag throttle, epoch ms

  bool get _over => _winner != null;

  /// This phone plays the guest's end and so runs no physics.
  bool get _guest => _link != null && !_link!.isHost;

  int get _bottomCount => _pucks.where((p) => p.pos.dy > 0.5).length;
  int get _topCount => _pucks.where((p) => p.pos.dy <= 0.5).length;

  /// The end this phone plays: the bottom for the host, the top for the
  /// guest, so the count behind "On your side" is the right one.
  int get _myCount => _guest ? _topCount : _bottomCount;

  @override
  void initState() {
    super.initState();
    _rack();
    _link = widget.link;
    _bind();
    _ticker = createTicker(_tick)..start();
  }

  @override
  void didUpdateWidget(SlingPuckPage old) {
    super.didUpdateWidget(old);
    if (old.link == widget.link) return;
    _link?.onLive = null;
    _link = widget.link;
    _bind();
  }

  @override
  void dispose() {
    _roundTimer?.cancel();
    _hostBeat?.cancel();
    _link?.onLive = null;
    _link?.close();
    _ticker.dispose();
    super.dispose();
  }

  void _bind() {
    final link = _link;
    link?.onLive = _onLive;
    _hostBeat?.cancel();
    _hostBeat = null;
    // Only the host moves the sim, so only the host broadcasts it.
    if (link != null && link.isHost) {
      _hostBeat = Timer.periodic(_beat, (_) => _link?.sendLive(_snapshot()));
    }
  }

  /// Player 0 is the host at the bottom, player 1 the guest at the top:
  /// each phone leads with its own name, pass-and-play with the self name.
  String _name(int player) {
    final bottom = (_link == null || _link!.isHost)
        ? Couple.selfName
        : Couple.partnerName;
    return player == 0
        ? bottom
        : (bottom == Couple.selfName ? Couple.partnerName : Couple.selfName);
  }

  Map<String, dynamic> _snapshot() => {
    't': 'state',
    'pucks': [
      for (final p in _pucks) [p.pos.dx, p.pos.dy, p.vel.dx, p.vel.dy, p.owner],
    ],
    'rounds': [_rounds[0], _rounds[1]],
    'roundWinner': _roundWinner,
    'winner': _winner,
    'recent': _recent.length <= 12
        ? _recent
        : _recent.sublist(_recent.length - 12),
  };

  Map<String, dynamic> _wireState() => {
    'rounds': [_rounds[0], _rounds[1]],
    'winner': _winner,
  };

  void _onLive(Map<String, dynamic> live) {
    if (!mounted || _link == null) return;
    if (_link!.isHost) {
      _hostInput(live);
    } else {
      _applyState(live);
    }
  }

  /// A normalised point from the guest, in this board's pixels.
  Offset _point(dynamic raw) {
    if (raw is! List || raw.length < 2) return Offset.zero;
    return Offset(
      (raw[0] as num).toDouble() * _boardSize.width,
      (raw[1] as num).toDouble() * _boardSize.height,
    );
  }

  /// The guest's input, applied to this board. The host owns the sim, so
  /// the guest only ever says what its finger did.
  void _hostInput(Map<String, dynamic> live) {
    if (_boardSize == Size.zero) return;
    final id = (live['id'] as num?)?.toInt() ?? -1;
    final type = live['t'];
    if (type == 'down') {
      if (_over || _roundWinner != null) return;
      final point = _point(live['pt']);
      // The guest plays the end labeled with its name: the top half.
      if (point.dy > _boardSize.height / 2) return;
      final puck = _nearestGrab(point);
      if (puck == null) return;
      setState(() {
        puck.vel = Offset.zero;
        _grabs[-1 - id] = (puck, point, point);
      });
    } else if (type == 'move') {
      final grab = _grabs[-1 - id];
      if (grab == null) return;
      final point = _point(live['pt']);
      setState(() => _grabs[-1 - id] = (grab.$1, grab.$2, point));
    } else if (type == 'up') {
      final grab = _grabs.remove(-1 - id);
      if (grab == null) return;
      final v = live['v'];
      setState(() {
        if (v is List && v.length >= 2) {
          grab.$1.vel = Offset(
            (v[0] as num).toDouble(),
            (v[1] as num).toDouble(),
          );
        }
      });
    } else if (type == 'resign') {
      if (_over) return;
      _roundTimer?.cancel();
      setState(() {
        _winner = 0;
        _recent.add('${_name(1)} resigned.');
      });
      unawaited(_link!.finish('me', _wireState()));
    } else if (type == 'again') {
      _resetMatch();
    }
  }

  /// The host's snapshot: this phone renders it and runs no physics.
  void _applyState(Map<String, dynamic> live) {
    final raw = live['pucks'];
    if (raw is! List || raw.length != _pucks.length) return;
    setState(() {
      for (var i = 0; i < _pucks.length; i++) {
        final p = raw[i];
        if (p is! List || p.length < 5) continue;
        // Owner is implied by the rack order both phones share.
        _pucks[i].pos = Offset(
          (p[0] as num).toDouble(),
          (p[1] as num).toDouble(),
        );
        _pucks[i].vel = Offset(
          (p[2] as num).toDouble(),
          (p[3] as num).toDouble(),
        );
      }
      final rounds = live['rounds'];
      if (rounds is List && rounds.length == 2) {
        _rounds[0] = (rounds[0] as num).toInt();
        _rounds[1] = (rounds[1] as num).toInt();
      }
      _roundWinner = (live['roundWinner'] as num?)?.toInt();
      _winner = (live['winner'] as num?)?.toInt();
      final recent = live['recent'];
      if (recent is List) {
        _recent
          ..clear()
          ..addAll(recent.whereType<String>());
      }
    });
  }

  void _resetMatch() => setState(() {
    _rounds[0] = 0;
    _rounds[1] = 0;
    _winner = null;
    _rack();
    _recent.add('New match. First to $_roundsToWin rounds.');
  });

  void _rack() {
    _grabs.clear();
    _roundWinner = null;
    _pucks = [
      for (var i = 0; i < 5; i++) _Puck(Offset(0.18 + i * 0.16, 0.82), 0),
      for (var i = 0; i < 5; i++) _Puck(Offset(0.18 + i * 0.16, 0.18), 1),
    ];
  }

  void _tick(Duration elapsed) {
    // The host owns the sim; a guest renders the snapshots it is sent.
    if (_guest) return;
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
        '${_name(winner)} cleared their side. '
        'Rounds ${_rounds[0]} to ${_rounds[1]}.',
      );
      if (_rounds[winner] >= _roundsToWin) _winner = winner;
    });
    // Only the host ends a match, and it tells the server: it is player 0.
    final link = _link;
    if (_over && link != null && link.isHost) {
      unawaited(link.finish(_winner == 0 ? 'me' : 'partner', _wireState()));
    }
    if (!_over) {
      _roundTimer = Timer(const Duration(milliseconds: 1400), () {
        if (mounted) setState(_rack);
      });
    }
  }

  /// The puck under a point on the touched half, ignoring ones already
  /// held. Both the finger path and the guest's remote grabs use it.
  _Puck? _nearestGrab(Offset point) {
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
    return nearest;
  }

  void _pointerDown(PointerDownEvent event) {
    if (_over || _roundWinner != null || _boardSize == Size.zero) return;
    final point = event.localPosition;
    // Two phones: each one slings from the end labeled with its name.
    if (_guest && point.dy > _boardSize.height / 2) return;
    final nearest = _nearestGrab(point);
    if (nearest == null) return;
    setState(() {
      nearest.vel = Offset.zero;
      _grabs[event.pointer] = (nearest, point, point);
    });
    _toHost({
      't': 'down',
      'id': event.pointer,
      'pt': [point.dx / _boardSize.width, point.dy / _boardSize.height],
    });
  }

  void _pointerMove(PointerMoveEvent event) {
    final grab = _grabs[event.pointer];
    if (grab == null) return;
    setState(
      () => _grabs[event.pointer] = (grab.$1, grab.$2, event.localPosition),
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastMoveSent < 100) return; // 10Hz, the wire ceiling
    _lastMoveSent = now;
    final p = event.localPosition;
    _toHost({
      't': 'move',
      'id': event.pointer,
      'pt': [p.dx / _boardSize.width, p.dy / _boardSize.height],
    });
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
    final launch = launchPx.distance > 60
        ? Offset(
            launchPx.dx / _boardSize.width,
            launchPx.dy / _boardSize.height,
          )
        : Offset.zero;
    setState(() {
      if (launch != Offset.zero) puck.vel = launch;
    });
    // The host applies the launch to its own sim, so only a guest reports.
    if (_guest) {
      _toHost({
        't': 'up',
        'id': event.pointer,
        'v': [launch.dx, launch.dy],
      });
    }
  }

  /// One message from this phone to the host. A no-op without a link or
  /// on the host itself.
  void _toHost(Map<String, dynamic> live) {
    final link = _link;
    if (link == null || link.isHost) return;
    link.sendLive(live);
  }

  /// Hosts a fresh match from two phones (the menu's Play from two
  /// phones). The invite is what makes the partner's card appear.
  Future<void> _startLinked() async {
    if (_link != null) return;
    _resetMatch();
    try {
      final created = await GameLink.host('sling_puck', _snapshot());
      if (!mounted) {
        created.close();
        return;
      }
      setState(() {
        _link = created;
        _bind();
      });
      _link?.sendLive(_snapshot());
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final linked = _link != null;
    return GameShell(
      title: 'Sling Puck',
      subtitle: linked
          ? 'Two phones, one shared board. First to clear their side.'
          : 'Versus, live on this screen. First to clear their side.',
      howToPlay:
          '${linked ? 'You are on one of two phones, one at each end. ' : ''}'
          'Both of you play at once, one at each end. Grab a puck on '
          'your half, pull back and release to sling it through the gap '
          'in the divider. First to get every puck off their side takes '
          'the round, first to $_roundsToWin rounds takes the match.',
      recentTurns: _recent,
      scores: [
        ('${_name(0)} rounds', '${_rounds[0]}'),
        ('${_name(1)} rounds', '${_rounds[1]}'),
        ('On your side', '$_myCount'),
      ],
      bannerPlayer: _winner ?? _roundWinner ?? 0,
      bannerText: _winner != null
          ? '${_name(_winner!)} takes the match '
                '${_rounds[_winner!]} rounds to ${_rounds[1 - _winner!]}.'
          : _roundWinner != null
          ? '${_name(_roundWinner!)} cleared their side. Re-racking.'
          : 'Pull back and release to sling. '
                '${_name(1)} plays from the top.',
      gameOver: _over,
      link: _link,
      absoluteSeats: true,
      onPlayAgain: () {
        // A guest asks, the host resets and the snapshot carries it back.
        if (_guest) {
          _toHost(const {'t': 'again'});
          return;
        }
        _resetMatch();
      },
      onLink: _startLinked,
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
        // Pass-and-play: the partner (player 1) takes it. Linked, the
        // host records the result itself; a guest asks the host to.
        final winner = _link == null || _link!.isHost ? 1 : 0;
        setState(() {
          _winner = winner;
          _recent.add('${_name(1 - winner)} resigned.');
        });
        final link = _link;
        if (link != null) {
          if (link.isHost) {
            unawaited(link.finish('partner', _wireState()));
          } else {
            link.sendLive(const {'t': 'resign'});
          }
        }
        return 'Match resigned. ${_name(winner)} takes this one.';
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
                      child: gameEndLabel(_name(1)),
                    ),
                    Positioned(
                      bottom: 12,
                      left: 14,
                      child: gameEndLabel(_name(0)),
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
