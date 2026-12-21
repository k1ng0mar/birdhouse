/// Sling Puck, live on both phones: the host runs the board, the guest
/// draws it from snapshots and sends its fingers.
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

class _Puck {
  Offset pos; // normalised 0..1 across the board, host's view
  Offset vel; // normalised units per second
  final int owner; // 0 the host, 1 the guest
  _Puck(this.pos, this.owner) : vel = Offset.zero;
}

/// A held puck: where the finger first touched and where it is now, both
/// normalised in the host's view so either phone can draw the aim.
class _Grab {
  final _Puck puck;
  final Offset start;
  Offset current;
  _Grab(this.puck, this.start) : current = start;
}

class SlingPuckPage extends StatefulWidget {
  const SlingPuckPage({super.key, this.link});

  /// Set when the board opens on an invite or a game already under way;
  /// a fresh board hosts its own as it opens.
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
  // Pointer id -> grab. A guest's remote fingers sit on the host under
  // negative ids so they never collide with the host's own.
  final Map<int, _Grab> _grabs = {};

  /// The host's own held pucks, as the guest last saw them.
  List<_Grab> _remoteGrabs = [];
  final List<int> _rounds = [0, 0];
  final List<String> _recent = [];
  int? _winner; // absolute: 0 the host, 1 the guest
  int? _roundWinner;
  Timer? _roundTimer;
  GameLink? _link;
  GameTally? _tally;
  bool _hostFailed = false;
  Timer? _hostBeat; // the host's snapshot broadcast
  var _lastMoveSent = 0; // guest drag throttle, epoch ms

  /// Puck-on-puck knocks on the host, counted so the guest hears them too.
  int _hits = 0;
  DateTime _hitSoundAt = DateTime(0);
  int _beatsQuiet = 0;
  int _recentSent = -1;

  bool get _over => _winner != null;

  /// This phone plays the guest's end and so runs no physics.
  bool get _guest => _link != null && !_link!.isHost;

  /// This phone's seat in the sim: 0 the host at the bottom, 1 the guest.
  int get _mySeat => _guest ? 1 : 0;

  /// An absolute seat as this phone names it: 0 is always "you".
  int _rel(int seat) => seat == _mySeat ? 0 : 1;

  /// Both ends are in and the match is on.
  bool get _live => _link?.active == true && !_over;

  int get _bottomCount => _pucks.where((p) => p.pos.dy > 0.5).length;
  int get _topCount => _pucks.where((p) => p.pos.dy <= 0.5).length;
  int get _myCount => _guest ? _topCount : _bottomCount;

  @override
  void initState() {
    super.initState();
    _rack();
    _link = widget.link;
    _bind();
    _ticker = createTicker(_tick)..start();
    unawaited(_loadTally());
  }

  @override
  void didUpdateWidget(SlingPuckPage old) {
    super.didUpdateWidget(old);
    if (old.link == widget.link) return;
    _unbind();
    _link = widget.link;
    _bind();
  }

  @override
  void dispose() {
    _roundTimer?.cancel();
    _hostBeat?.cancel();
    _unbind();
    _link?.close();
    _ticker.dispose();
    super.dispose();
  }

  void _bind() {
    final link = _link;
    _hostBeat?.cancel();
    _hostBeat = null;
    if (link == null) return;
    link.onLive = _onLive;
    link.addListener(_onLink);
    // Only the host moves the sim, so only the host broadcasts it.
    if (link.isHost) _hostBeat = Timer.periodic(_beat, (_) => _sendBeat());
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
      _roundTimer?.cancel();
      _grabs.clear();
      _winner = link.isDraw
          ? null
          : link.iWon
          ? _mySeat
          : 1 - _mySeat;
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
        () => _tally = all.where((t) => t.kind == 'sling_puck').firstOrNull,
      );
    } on ApiException {
      // The banner leaves the record out until it loads.
    }
  }

  // --- the wire ---

  /// Ten a second while anything moves, once a second at rest, so the
  /// guest stays current without the relay carrying idle frames.
  void _sendBeat() {
    final link = _link;
    if (!mounted || link == null || !link.active) return;
    final moving = _pucks.any((p) => p.vel.distance > 0.001);
    if (!moving && _grabs.isEmpty && _beatsQuiet < 9) {
      _beatsQuiet++;
      return;
    }
    _beatsQuiet = 0;
    link.sendLive(_snapshot());
  }

  static double _r(double v) => (v * 10000).roundToDouble() / 10000;

  Map<String, dynamic> _snapshot() {
    final sendRecent = _recent.length != _recentSent;
    _recentSent = _recent.length;
    return {
      't': 'state',
      'pucks': [
        for (final p in _pucks)
          [_r(p.pos.dx), _r(p.pos.dy), _r(p.vel.dx), _r(p.vel.dy)],
      ],
      // The host's own aims; the guest draws its own from its fingers.
      'grabs': [
        for (final e in _grabs.entries)
          if (e.key >= 0)
            [
              _pucks.indexOf(e.value.puck),
              _r(e.value.start.dx),
              _r(e.value.start.dy),
              _r(e.value.current.dx),
              _r(e.value.current.dy),
            ],
      ],
      'rounds': [_rounds[0], _rounds[1]],
      'roundWinner': _roundWinner,
      'winner': _winner,
      'hits': _hits,
      if (sendRecent)
        'recent': _recent.length <= 12
            ? _recent
            : _recent.sublist(_recent.length - 12),
    };
  }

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

  /// A normalised point from the wire, clamped to the board, or null.
  static Offset? _point(Object? raw) {
    if (raw is! List || raw.length < 2) return null;
    final (x, y) = (raw[0], raw[1]);
    if (x is! num || y is! num) return null;
    final p = Offset(x.toDouble(), y.toDouble());
    if (!p.dx.isFinite || !p.dy.isFinite) return null;
    return Offset(p.dx.clamp(0.0, 1.0), p.dy.clamp(0.0, 1.0));
  }

  /// A velocity from the wire, normalised units a second, capped at a
  /// speed no real sling reaches; anything that is not a number is still.
  static Offset _speed(Object? x, Object? y) {
    if (x is! num || y is! num) return Offset.zero;
    final v = Offset(x.toDouble(), y.toDouble());
    if (!v.dx.isFinite || !v.dy.isFinite) return Offset.zero;
    return v.distance > 8 ? v / v.distance * 8 : v;
  }

  /// The guest's input, applied to this board. The host owns the sim, so
  /// the guest only ever says what its finger did.
  void _hostInput(Map<String, dynamic> live) {
    if (_boardSize == Size.zero) return;
    final rawId = live['id'];
    final id = rawId is num ? rawId.toInt().clamp(0, 1 << 20) : 0;
    final key = -1 - id;
    final type = live['t'];
    if (type == 'down') {
      if (!_live || _roundWinner != null) return;
      final point = _point(live['pt']);
      // The guest plays the top half of the host's board.
      if (point == null || point.dy > 0.5) return;
      final puck = _nearestGrab(point);
      if (puck == null) return;
      setState(() {
        puck.vel = Offset.zero;
        _grabs[key] = _Grab(puck, point);
      });
    } else if (type == 'move') {
      final grab = _grabs[key];
      final point = _point(live['pt']);
      if (grab == null || point == null) return;
      setState(() => grab.current = point);
    } else if (type == 'up') {
      final grab = _grabs.remove(key);
      if (grab == null) return;
      final v = live['v'];
      // Read as data: no launch faster than a real pull could make.
      setState(() {
        if (v is List && v.length >= 2) grab.puck.vel = _speed(v[0], v[1]);
      });
    } else if (type == 'resign') {
      // The guest resigned on the server; this phone stops the sim. The
      // link's own update confirms the result a moment later.
      if (_over) return;
      _roundTimer?.cancel();
      setState(() {
        _winner = 0;
        _grabs.clear();
        _recent.add('${gamePlayerName(1)} resigned.');
      });
    }
  }

  /// The host's snapshot: this phone renders it and runs no physics, only
  /// a glide between snapshots so ten a second still looks smooth.
  void _applyState(Map<String, dynamic> live) {
    final raw = live['pucks'];
    if (raw is! List || raw.length != _pucks.length) return;
    final oldRound = _roundWinner;
    final oldHits = _hits;
    setState(() {
      for (var i = 0; i < _pucks.length; i++) {
        final p = raw[i];
        if (p is! List || p.length < 4) continue;
        final pos = _point(p);
        if (pos == null) continue;
        _pucks[i].pos = pos;
        _pucks[i].vel = _speed(p[2], p[3]);
      }
      final grabs = live['grabs'];
      _remoteGrabs = [
        if (grabs is List)
          for (final g in grabs.take(10))
            if (g is List &&
                g.length >= 5 &&
                g[0] is num &&
                (g[0] as num) >= 0 &&
                (g[0] as num) < _pucks.length)
              if ((_point([g[1], g[2]]), _point([g[3], g[4]])) case (
                final Offset start,
                final Offset current,
              ))
                _Grab(_pucks[(g[0] as num).toInt()], start)..current = current,
      ];
      final rounds = live['rounds'];
      if (rounds is List &&
          rounds.length == 2 &&
          rounds[0] is num &&
          rounds[1] is num) {
        _rounds[0] = (rounds[0] as num).toInt().clamp(0, _roundsToWin);
        _rounds[1] = (rounds[1] as num).toInt().clamp(0, _roundsToWin);
      }
      int? seat(Object? v) => v is num && (v == 0 || v == 1) ? v.toInt() : null;
      _roundWinner = seat(live['roundWinner']);
      _winner ??= seat(live['winner']);
      final hits = live['hits'];
      if (hits is num) _hits = hits.toInt();
      final recent = live['recent'];
      if (recent is List) {
        _recent
          ..clear()
          ..addAll(recent.whereType<String>().take(12));
      }
    });
    if (_hits > oldHits) Feel.play(Sfx.hit, haptic: false);
    if (_roundWinner != null && oldRound == null) _cueRound(_roundWinner!);
  }

  void _cueRound(int winner) {
    if (_over) return; // the shell plays the match result
    if (winner == _mySeat) {
      Feel.play(Sfx.clear);
    } else {
      Feel.play(Sfx.miss, buzzAs: Buzz.click);
    }
  }

  void _rack() {
    _grabs.clear();
    _remoteGrabs = [];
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
    if (!_live || _roundWinner != null) return;
    final moving = _pucks.any((p) => p.vel.distance > 0.001);
    if (_guest) {
      // Glide each puck along its last known velocity until the next
      // snapshot puts it right; walls only, collisions are the host's.
      if (moving) setState(() => _glide(dt));
      return;
    }
    if (ModalRoute.of(context)?.isCurrent != true) return;
    if (!moving && _grabs.isEmpty) return;
    setState(() => _step(dt));
    _checkRound();
  }

  void _glide(double dt) {
    final held = {for (final g in _grabs.values) g.puck};
    for (final puck in _pucks) {
      if (held.contains(puck)) continue;
      final pos = puck.pos + puck.vel * dt;
      puck.vel = puck.vel * math.pow(0.35, dt).toDouble();
      puck.pos = Offset(pos.dx.clamp(0.0, 1.0), pos.dy.clamp(0.0, 1.0));
    }
  }

  void _step(double dt) {
    final w = _boardSize.width;
    final h = _boardSize.height;
    final grabbed = {for (final grab in _grabs.values) grab.puck};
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
    var knocked = false;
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
          // A real knock, not two pucks resting against each other.
          if (along < -120) knocked = true;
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
    final now = DateTime.now();
    if (knocked && now.difference(_hitSoundAt).inMilliseconds > 90) {
      _hitSoundAt = now;
      _hits++;
      Feel.play(Sfx.hit, haptic: false);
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
      _grabs.clear();
      _rounds[winner]++;
      _recent.add(
        '${gamePlayerName(_rel(winner))} cleared their side. '
        'Rounds ${_rounds[0]} to ${_rounds[1]}.',
      );
      if (_rounds[winner] >= _roundsToWin) _winner = winner;
    });
    _cueRound(winner);
    // Only the host ends a match, and it tells the server: it is player 0.
    final link = _link;
    if (_over && link != null && link.isHost) {
      link.sendLive(_snapshot());
      unawaited(
        link
            .finish(_winner == 0 ? 'me' : 'partner', _wireState())
            .then((_) => _loadTally()),
      );
    }
    if (!_over) {
      _roundTimer = Timer(const Duration(milliseconds: 1400), () {
        if (mounted) setState(_rack);
      });
    }
  }

  // --- fingers: this phone's view and the host's sim coordinates ---

  /// A point on this phone's board, in the host's normalised view. The
  /// guest's board is turned around so its own end is at the bottom.
  Offset _toSim(Offset local) {
    final n = Offset(local.dx / _boardSize.width, local.dy / _boardSize.height);
    return _guest ? Offset(1 - n.dx, 1 - n.dy) : n;
  }

  /// A sim point in this phone's pixels.
  Offset _toView(Offset sim) {
    final v = _guest ? Offset(1 - sim.dx, 1 - sim.dy) : sim;
    return Offset(v.dx * _boardSize.width, v.dy * _boardSize.height);
  }

  /// The puck under a sim point on the touched half, ignoring ones already
  /// held. Both the finger path and the guest's remote grabs use it.
  _Puck? _nearestGrab(Offset sim) {
    _Puck? nearest;
    var best = 52.0;
    final at = _toView(sim);
    for (final puck in _pucks) {
      if (_grabs.values.any((grab) => grab.puck == puck)) continue;
      // You sling from your own end: only pucks on your half.
      if ((sim.dy > 0.5) != (puck.pos.dy > 0.5)) continue;
      final dist = (_toView(puck.pos) - at).distance;
      if (dist < best) {
        best = dist;
        nearest = puck;
      }
    }
    return nearest;
  }

  void _pointerDown(PointerDownEvent event) {
    if (!_live || _roundWinner != null || _boardSize == Size.zero) return;
    final sim = _toSim(event.localPosition);
    // Each phone slings from its own end: the bottom of its screen.
    if (_guest ? sim.dy > 0.5 : sim.dy < 0.5) return;
    final nearest = _nearestGrab(sim);
    if (nearest == null) return;
    setState(() {
      nearest.vel = Offset.zero;
      _grabs[event.pointer] = _Grab(nearest, sim);
    });
    Feel.buzz(Buzz.tick);
    _toHost({
      't': 'down',
      'id': event.pointer,
      'pt': [_r(sim.dx), _r(sim.dy)],
    });
  }

  void _pointerMove(PointerMoveEvent event) {
    final grab = _grabs[event.pointer];
    if (grab == null) return;
    final sim = _toSim(event.localPosition);
    setState(() => grab.current = sim);
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastMoveSent < 100) return; // 10Hz, the wire ceiling
    _lastMoveSent = now;
    _toHost({
      't': 'move',
      'id': event.pointer,
      'pt': [_r(sim.dx), _r(sim.dy)],
    });
  }

  void _pointerUp(PointerEvent event) {
    final grab = _grabs.remove(event.pointer);
    if (grab == null) return;
    // Pull back, release: launch opposite the pull, in this phone's
    // pixels so a pull feels the same on any screen.
    final w = _boardSize.width;
    final h = _boardSize.height;
    final pull = grab.start - grab.current;
    var launchPx = Offset(pull.dx * w, pull.dy * h) * 6.5;
    if (launchPx.distance > 1500) {
      launchPx = launchPx / launchPx.distance * 1500;
    }
    final launch = launchPx.distance > 60
        ? Offset(launchPx.dx / w, launchPx.dy / h)
        : Offset.zero;
    setState(() {
      if (launch != Offset.zero) grab.puck.vel = launch;
    });
    if (launch != Offset.zero) Feel.play(Sfx.whoosh, buzzAs: Buzz.click);
    // The host applies the launch to its own sim, so only a guest reports.
    if (_guest) {
      _toHost({
        't': 'up',
        'id': event.pointer,
        'v': [_r(launch.dx), _r(launch.dy)],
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

  /// Hosts a fresh match and invites the partner as the board opens.
  Future<void> _startLinked() async {
    if (_link != null) return;
    try {
      final created = await GameLink.host('sling_puck', _wireState());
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
        'rounds': [0, 0],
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
      return '${gamePlayerName(_rel(w))} takes the match '
          '${_rounds[w]} rounds to ${_rounds[1 - w]}.$record';
    }
    if (_roundWinner != null) {
      return '${gamePlayerName(_rel(_roundWinner!))} cleared their side. '
          'Re-racking.';
    }
    return 'Pull a puck back and let go to sling it through the gap.';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final myRounds = _rounds[_mySeat];
    final theirRounds = _rounds[1 - _mySeat];
    return GameShell(
      title: 'Sling Puck',
      subtitle: 'Versus, live. First to clear your side wins the round.',
      howToPlay:
          'You both play at once, each from the bottom of your own screen. '
          'Grab a puck on your half, pull back and let go to sling it '
          'through the gap in the divider. First to get every puck off '
          'their side takes the round, first to $_roundsToWin rounds takes '
          'the match.',
      recentTurns: _recent,
      scores: [
        ('${gamePlayerName(0)} rounds', '$myRounds'),
        ('${gamePlayerName(1)} rounds', '$theirRounds'),
        ('On your side', '$_myCount'),
      ],
      bannerPlayer: _rel(_winner ?? _roundWinner ?? _mySeat),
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
        _roundTimer?.cancel();
        setState(() {
          _winner = 1 - _mySeat;
          _grabs.clear();
          _recent.add('${gamePlayerName(0)} resigned.');
        });
        // The server records it from either phone; the host also hears it
        // on the relay so its sim stops at once.
        if (_guest) link.sendLive(const {'t': 'resign'});
        unawaited(link.resign().then((_) => _loadTally()));
        return 'Match resigned. ${gamePlayerName(1)} takes this one.';
      },
      board: LayoutBuilder(
        builder: (context, constraints) {
          _boardSize = Size(constraints.maxWidth, constraints.maxHeight);
          final mineColour = Nest.partnerA(context);
          final theirColour = Nest.partnerB(context);
          Color colourOf(_Puck p) =>
              p.owner == _mySeat ? mineColour : theirColour;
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
                          pucks: [
                            for (final p in _pucks)
                              (_toView(p.pos), colourOf(p)),
                          ],
                          aims: [
                            for (final g in [..._grabs.values, ..._remoteGrabs])
                              (
                                _toView(g.puck.pos),
                                _toView(g.puck.pos) +
                                    (_toView(g.start) - _toView(g.current)),
                                colourOf(g.puck),
                              ),
                          ],
                          radius: _puckRadius,
                          gapHalf: _gapHalf,
                          ink: colors.foreground,
                          faint: colors.border,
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

class _SlingPainter extends CustomPainter {
  /// Puck centres in this phone's pixels, each with its player's colour.
  final List<(Offset, Color)> pucks;

  /// Aim lines: from the puck to where the pull points, and the colour.
  final List<(Offset, Offset, Color)> aims;
  final double radius;
  final double gapHalf;
  final Color ink;
  final Color faint;

  const _SlingPainter({
    required this.pucks,
    required this.aims,
    required this.radius,
    required this.gapHalf,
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
    // Aim lines for held pucks, on both phones.
    for (final (centre, aim, colour) in aims) {
      canvas.drawLine(
        centre,
        aim,
        Paint()
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..color = colour.withValues(alpha: 0.55),
      );
    }
    for (final (centre, colour) in pucks) {
      canvas.drawCircle(centre, radius, Paint()..color = colour);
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
