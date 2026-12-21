/// Battleship, versus (game 18). Each player lays out a fleet that stays
/// sealed on the server until the match ends, and the server referees every
/// shot (server/src/sealed_games.rs). The rules this phone needs live in
/// battleship/fleet.dart and the drawing in battleship/art.dart.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../feel.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'battleship/art.dart';
import 'battleship/fleet.dart';
import 'game_link.dart';
import 'game_shell.dart';

class BattleshipPage extends StatefulWidget {
  const BattleshipPage({super.key, this.link});
  final GameLink? link;

  @override
  State<BattleshipPage> createState() => _BattleshipState();
}

/// The two boards a player switches between during the battle.
enum _View { fleet, theirs }

class _BattleshipState extends State<BattleshipPage>
    with SingleTickerProviderStateMixin {
  GameLink? _link;

  /// My fleet: the draft while placing, then the locked or revealed one.
  Fleet _fleet = {};
  bool _busy = false;
  _View _view = _View.theirs;
  final _rng = math.Random();

  // Aiming. My reticle sits on their waters; the partner's arrives over
  // the socket and sits on my fleet.
  int? _aim;
  int? _partnerAim;
  bool _partnerFired = false;
  int? _pending;
  DateTime _lastLive = DateTime(0);
  Timer? _liveTimer;
  DateTime _lastTick = DateTime(0);

  // What this phone has learnt about the enemy fleet. Public state only
  // says hit or miss; the turn log names the ship a shot sank.
  final Map<String, int> _enemySunkAt = {};
  int _logSeq = 0;
  Future<void> _logChain = Future.value();

  // Shots already on the board, so only new ones animate.
  final Set<String> _seen = {};
  final Map<String, int> _landedAt = {};
  final Map<String, int> _sankAt = {};
  final List<(_View, ShotFx)> _fx = [];

  // The board clock: it ticks only while something animates.
  final Stopwatch _watch = Stopwatch()..start();
  final ValueNotifier<int> _clock = ValueNotifier(0);
  late final Ticker _ticker;
  int _animUntil = 0;

  // Placement drag.
  final GlobalKey _gridKey = GlobalKey();
  Ghost? _ghost;
  int? _ghostOrigin;
  Timer? _ghostClear;

  Timer? _viewTimer;
  bool? _wasMyTurn;
  String? _wasStatus;
  String? _wasPhase;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    _attach(widget.link, closeOld: false);
  }

  @override
  void didUpdateWidget(BattleshipPage old) {
    super.didUpdateWidget(old);
    if (old.link != widget.link) _attach(widget.link);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _liveTimer?.cancel();
    _viewTimer?.cancel();
    _ghostClear?.cancel();
    _clock.dispose();
    _link?.removeListener(_changed);
    _link?.close();
    super.dispose();
  }

  int get _now => _watch.elapsedMilliseconds;

  void _animate(int ms) {
    _animUntil = math.max(_animUntil, _now + ms);
    if (!_ticker.isActive) _ticker.start();
  }

  void _tick(Duration _) {
    _clock.value = _now;
    if (_now > _animUntil) {
      _ticker.stop();
      _fx.removeWhere((f) => _now - f.$2.start > f.$2.duration);
    }
  }

  // --- the link ---

  void _attach(GameLink? link, {bool closeOld = true}) {
    if (_link == link) return;
    final old = _link;
    old?.removeListener(_changed);
    old?.onLive = null;
    if (closeOld) old?.close();
    _link = link;
    _enemySunkAt.clear();
    _logSeq = 0;
    _logChain = Future.value();
    _seen.clear();
    _landedAt.clear();
    _sankAt.clear();
    _fx.clear();
    _aim = null;
    _partnerAim = null;
    _partnerFired = false;
    _pending = null;
    _viewTimer?.cancel();
    _wasMyTurn = link?.myTurn;
    _wasStatus = link?.status;
    _wasPhase = _phase;
    if (link == null) return;
    link.addListener(_changed);
    link.onLive = _onPartnerLive;
    _readFleet();
    for (final shot in _shots) {
      _seen.add(shot.key);
    }
    _view = link.myTurn || link.over ? _View.theirs : _View.fleet;
    unawaited(_pullLog());
  }

  void _changed() {
    if (!mounted || _link == null) return;
    _readFleet();
    final incoming = _takeShots();
    _takeTurn(incoming: incoming);
    setState(() {});
  }

  /// Takes my fleet from the server once it is locked: my secret while the
  /// match runs, then the reveal (the secrets are deleted at the end).
  void _readFleet() {
    final link = _link;
    if (link == null) return;
    final secret = link.privateSecret;
    final next = secret != null
        ? parseFleet(secret['ships'])
        : _phase == 'reveal'
        ? parseFleet(_revealed(_mySlot))
        : const <String, Placement>{};
    if (next.length == fleetSpecs.length) _fleet = Map.of(next);
  }

  Object? _revealed(int slot) {
    final state = _link?.state ?? const {};
    final players = state['players'];
    final revealed = state['revealed'];
    if (players is! List || players.length <= slot || revealed is! Map) {
      return null;
    }
    return revealed[players[slot].toString()];
  }

  /// Lands every shot this phone has not drawn yet. Returns whether one of
  /// them was the partner's, so a turn handed over by a shot does not also
  /// chime as a pass.
  bool _takeShots() {
    var incoming = false;
    for (final shot in _shots) {
      if (!_seen.add(shot.key)) continue;
      _landedAt[shot.key] = _now;
      if (shot.by == _mySlot) {
        _landMine(shot);
      } else {
        incoming = true;
        _landIncoming(shot);
      }
    }
    return incoming;
  }

  void _landIncoming(Shot shot) {
    _partnerAim = null;
    _partnerFired = false;
    _viewTimer?.cancel();
    _view = _View.fleet;
    if (!shot.hit) {
      _addFx(_View.fleet, shot.cell, FxKind.splash);
      Feel.play(Sfx.miss, buzzAs: Buzz.tick);
      return;
    }
    final sunk = sunkShips(_fleet, _hitsOn(_View.fleet));
    final ship = _fleet.entries
        .where(
          (e) =>
              e.value.cells(specById(e.key)!.length)?.contains(shot.cell) ??
              false,
        )
        .firstOrNull
        ?.key;
    if (ship != null && sunk.contains(ship)) {
      _sankAt['mine:$ship'] = _now;
      _addFx(_View.fleet, shot.cell, FxKind.sink);
      Feel.play(Sfx.sink);
    } else {
      _addFx(_View.fleet, shot.cell, FxKind.explode);
      Feel.play(Sfx.hit, buzzAs: Buzz.heavy);
    }
  }

  /// My shot came back. A miss splashes at once; a hit shows its blast at
  /// once but waits for the turn log to learn whether it sank a ship, so
  /// it sounds once, as a hit or as a sinking.
  void _landMine(Shot shot) {
    _pending = null;
    if (!shot.hit) {
      _addFx(_View.theirs, shot.cell, FxKind.splash);
      Feel.play(Sfx.miss, buzzAs: Buzz.tick);
      return;
    }
    _addFx(_View.theirs, shot.cell, FxKind.explode);
    final link = _link;
    unawaited(() async {
      await _pullLog().timeout(const Duration(seconds: 2), onTimeout: () {});
      if (!mounted || _link != link) return;
      final sank = _enemySunkAt.entries
          .where((e) => e.value == shot.cell)
          .firstOrNull
          ?.key;
      if (sank != null) {
        _sankAt['theirs:$sank'] = _now;
        _addFx(_View.theirs, shot.cell, FxKind.sink);
        Feel.play(Sfx.sink);
      } else {
        Feel.play(Sfx.hit, buzzAs: Buzz.heavy);
      }
      setState(() {});
    }());
  }

  void _addFx(_View board, int cell, FxKind kind) {
    _fx.add((board, ShotFx(cell, kind, _now)));
    _animate(1000);
  }

  void _takeTurn({required bool incoming}) {
    final link = _link!;
    final mine = link.myTurn;
    final phase = _phase;
    final status = link.status;
    if (status == 'finished' && _wasStatus == 'active') {
      _aim = null;
      _partnerAim = null;
      _switchView(_View.theirs, 1600);
      final won = link.iWon;
      Timer(const Duration(milliseconds: 900), () {
        if (mounted) Feel.play(won ? Sfx.win : Sfx.lose);
      });
    } else if (phase == 'battle' && _wasPhase == 'setup') {
      _viewTimer?.cancel();
      _view = mine ? _View.theirs : _View.fleet;
      if (mine) Feel.play(Sfx.turn, buzzAs: Buzz.click);
    } else if (phase == 'battle' && mine && _wasMyTurn == false) {
      _partnerAim = null;
      _partnerFired = false;
      if (incoming) {
        _switchView(_View.theirs, 1500);
      } else {
        // The partner passed: nothing landed, so say it is my turn.
        Feel.play(Sfx.turn, buzzAs: Buzz.click);
        _switchView(_View.theirs, 0);
      }
    } else if (phase == 'battle' && !mine && _wasMyTurn == true) {
      _aim = null;
      _switchView(_View.fleet, 1500);
    }
    _wasMyTurn = mine;
    _wasStatus = status;
    _wasPhase = phase;
  }

  void _switchView(_View view, int delayMs) {
    _viewTimer?.cancel();
    if (delayMs <= 0) {
      _view = view;
      return;
    }
    _viewTimer = Timer(Duration(milliseconds: delayMs), () {
      if (mounted) setState(() => _view = view);
    });
  }

  /// Reads the turn log after the last turn seen, for the ships my shots
  /// sank. Chained so two calls never read the same turns twice.
  Future<void> _pullLog() {
    final link = _link;
    if (link == null) return Future.value();
    return _logChain = _logChain.then((_) async {
      if (_link != link) return;
      try {
        final turns = await api.gameTurns(link.id, afterSeq: _logSeq);
        if (_link != link) return;
        for (final turn in turns) {
          if (turn.seq > _logSeq) _logSeq = turn.seq;
          final move = turn.move;
          final cell = move['cell'];
          if (!turn.mine || move['type'] != 'fire') continue;
          if (cell is! int || cell < 0 || cell >= gridSize * gridSize) {
            continue;
          }
          final sunk = move['sunk'];
          final spec = sunk is String ? specByName(sunk) : null;
          if (spec != null) _enemySunkAt[spec.id] = cell;
          // The link logs my shot with the line I sent, which cannot know
          // the result; the server's line says hit, miss or which ship.
          final text = move['text'];
          if (text is String && text.isNotEmpty) {
            final i = link.recent.lastIndexOf(_fireText(cell));
            if (i >= 0) link.recent[i] = text;
          }
        }
        if (mounted && turns.isNotEmpty) setState(() {});
      } on ApiException {
        // The next landed shot reads the log again.
      }
    });
  }

  // --- reading the board ---

  String get _phase => _link?.state['phase'] as String? ?? 'setup';
  int get _mySlot => _link?.isHost == false ? 1 : 0;
  bool get _pairedReady => api.configured && Couple.paired;
  List<Shot> get _shots => parseShots(_link?.state['shots']);

  bool get _needsFleet {
    final link = _link;
    return link == null ||
        (link.active && _phase == 'setup' && link.privateSecret == null);
  }

  bool get _inBattle {
    final link = _link;
    return link != null &&
        (link.status == 'finished' || (link.active && _phase == 'battle'));
  }

  bool get _canAim {
    final link = _link;
    return link != null &&
        link.myTurn &&
        _phase == 'battle' &&
        !_busy &&
        _pending == null;
  }

  /// Shots landed on [board]: the partner's on my fleet, mine on theirs.
  List<Shot> _shotsOn(_View board) => [
    for (final s in _shots)
      if ((s.by == _mySlot) == (board == _View.theirs)) s,
  ];

  Set<int> _hitsOn(_View board) => {
    for (final s in _shotsOn(board))
      if (s.hit) s.cell,
  };

  /// The enemy fleet as far as this phone knows it: all of it once
  /// revealed, otherwise only the sunk ships whose squares are certain.
  Fleet get _enemyKnown {
    final revealed = parseFleet(_revealed(1 - _mySlot));
    if (revealed.length == fleetSpecs.length) return revealed;
    return inferSunk(_enemySunkAt, _hitsOn(_View.theirs));
  }

  Set<String> get _enemySunk {
    final revealed = parseFleet(_revealed(1 - _mySlot));
    if (revealed.length == fleetSpecs.length) {
      return sunkShips(revealed, _hitsOn(_View.theirs));
    }
    return _enemySunkAt.keys.toSet();
  }

  Set<String> get _mySunk => sunkShips(_fleet, _hitsOn(_View.fleet));

  // --- placing the fleet ---

  (int, int)? _originAt(Offset global, double cell) {
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final local = box.globalToLocal(global);
    return ((local.dy / cell).round(), (local.dx / cell).round());
  }

  /// The squares a ship would cover from [row], [col], clipped to the grid,
  /// and whether it may land there.
  Ghost? _ghostFor(ShipSpec spec, int row, int col, bool vertical) {
    final cells = <int>[];
    var inside = true;
    for (var i = 0; i < spec.length; i++) {
      final r = row + (vertical ? i : 0);
      final c = col + (vertical ? 0 : i);
      if (r < 0 || c < 0 || r >= gridSize || c >= gridSize) {
        inside = false;
      } else {
        cells.add(r * gridSize + c);
      }
    }
    if (cells.isEmpty) return null;
    final ok =
        inside && fits(_fleet, spec, Placement(row * gridSize + col, vertical));
    return Ghost(cells, ok);
  }

  void _hover(String id, Offset global, double cell) {
    final spec = specById(id);
    final at = _originAt(global, cell);
    if (spec == null || at == null) return;
    final vertical = _fleet[id]?.vertical ?? false;
    final origin = at.$1 * 100 + at.$2;
    if (origin == _ghostOrigin) return;
    _ghostOrigin = origin;
    _tickHaptic();
    _ghostClear?.cancel();
    setState(() => _ghost = _ghostFor(spec, at.$1, at.$2, vertical));
  }

  void _drop(String id, Offset global, double cell) {
    final spec = specById(id);
    final at = _originAt(global, cell);
    _ghostOrigin = null;
    if (spec == null || at == null) return;
    final vertical = _fleet[id]?.vertical ?? false;
    final ghost = _ghostFor(spec, at.$1, at.$2, vertical);
    if (ghost != null && ghost.ok) {
      setState(() {
        _ghost = null;
        _fleet[id] = Placement(at.$1 * gridSize + at.$2, vertical);
      });
      Feel.play(Sfx.place);
    } else {
      Feel.play(Sfx.error);
      _flash(ghost);
    }
  }

  /// Shows a refused spot in red for a moment, so the player sees why the
  /// ship went back.
  void _flash(Ghost? ghost) {
    _ghostClear?.cancel();
    setState(() => _ghost = ghost == null ? null : Ghost(ghost.cells, false));
    _ghostClear = Timer(const Duration(milliseconds: 420), () {
      if (mounted) setState(() => _ghost = null);
    });
  }

  void _rotate(ShipSpec spec) {
    final next = rotated(_fleet, spec);
    if (next == null) {
      Feel.play(Sfx.error);
      final now = _fleet[spec.id]!;
      _flash(
        _ghostFor(
          spec,
          now.origin ~/ gridSize,
          now.origin % gridSize,
          !now.vertical,
        ),
      );
      return;
    }
    setState(() => _fleet[spec.id] = next);
    Feel.play(Sfx.swap);
  }

  /// A ship tapped in the harbour goes to a free spot at random.
  void _autoPlace(ShipSpec spec) {
    final options = [
      for (var origin = 0; origin < gridSize * gridSize; origin++)
        for (final vertical in const [false, true])
          if (fits(_fleet, spec, Placement(origin, vertical)))
            Placement(origin, vertical),
    ];
    if (options.isEmpty) {
      Feel.play(Sfx.error);
      _say('There is no room left for the ${spec.name.toLowerCase()}.');
      return;
    }
    setState(() => _fleet[spec.id] = options[_rng.nextInt(options.length)]);
    Feel.play(Sfx.place);
  }

  void _shuffle() {
    setState(() {
      _ghost = null;
      _fleet = randomFleet(_rng);
    });
    Feel.play(Sfx.place);
  }

  void _clearFleet() {
    if (_fleet.isEmpty) return;
    setState(() {
      _ghost = null;
      _fleet = {};
    });
    Feel.play(Sfx.clear);
  }

  void _tickHaptic() {
    final now = DateTime.now();
    if (now.difference(_lastTick).inMilliseconds < 60) return;
    _lastTick = now;
    Feel.buzz(Buzz.tick);
  }

  Future<void> _host() async {
    if (_busy || !_pairedReady || _fleet.length != fleetSpecs.length) return;
    setState(() => _busy = true);
    try {
      final link = await GameLink.host(
        'battleship',
        const {},
        secret: fleetSecret(_fleet),
      );
      if (!mounted) {
        link.close();
        return;
      }
      Feel.play(Sfx.send);
      setState(() => _attach(link));
    } on ApiException catch (e) {
      Feel.play(Sfx.error);
      _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _lockFleet() async {
    final link = _link;
    if (_busy || link == null || _fleet.length != fleetSpecs.length) return;
    setState(() => _busy = true);
    final locked = await link.lockSecret(fleetSecret(_fleet));
    if (!mounted) return;
    setState(() => _busy = false);
    if (locked) {
      Feel.play(Sfx.confirm);
    } else {
      Feel.play(Sfx.error);
      if (link.error != null) _say(link.error!);
    }
  }

  // --- aiming and firing ---

  /// The square under [global] on the board built at [board], or null.
  int? _cellAtGlobal(BuildContext board, Offset global) {
    final box = board.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final local = box.globalToLocal(global);
    final cell = box.size.width / gridSize;
    final col = (local.dx / cell).floor();
    final row = (local.dy / cell).floor();
    if (row < 0 || col < 0 || row >= gridSize || col >= gridSize) return null;
    return row * gridSize + col;
  }

  void _aimAt(int? cell) {
    if (cell == null || !_canAim || cell == _aim) return;
    setState(() => _aim = cell);
    _tickHaptic();
    _streamAim();
  }

  void _tapTarget(BuildContext board, Offset global) {
    final cell = _cellAtGlobal(board, global);
    if (cell == null || !_canAim) return;
    if (cell == _aim) {
      unawaited(_fire());
    } else {
      _aimAt(cell);
    }
  }

  /// Sends my reticle to the partner, about ten times a second at most:
  /// the socket allows fifteen, and the last position always goes out.
  void _streamAim() {
    final since = DateTime.now().difference(_lastLive).inMilliseconds;
    if (since >= 100) {
      _liveTimer?.cancel();
      _liveTimer = null;
      _sendAim();
      return;
    }
    _liveTimer ??= Timer(Duration(milliseconds: 100 - since), () {
      _liveTimer = null;
      _sendAim();
    });
  }

  void _sendAim({bool fired = false}) {
    final link = _link;
    if (link == null || !link.myTurn || _phase != 'battle') return;
    _lastLive = DateTime.now();
    link.sendLive({'aim': _aim ?? -1, if (fired) 'fired': true});
  }

  /// The partner's reticle. It arrives from the socket, so anything that is
  /// not a square on the grid is dropped.
  void _onPartnerLive(Map<String, dynamic> live) {
    final link = _link;
    if (!mounted || link == null || link.myTurn || !link.active) return;
    if (_phase != 'battle') return;
    final raw = live['aim'];
    final cell = raw is int && raw >= 0 && raw < gridSize * gridSize
        ? raw
        : null;
    final fired = cell != null && live['fired'] == true;
    if (fired && !_partnerFired) Feel.play(Sfx.whoosh, haptic: false);
    setState(() {
      _partnerAim = cell;
      _partnerFired = fired;
    });
  }

  String _fireText(int cell) => 'Fired at ${coordinate(cell)}.';

  Future<void> _fire() async {
    final link = _link;
    final cell = _aim;
    if (link == null || cell == null || !_canAim) return;
    if (_shotsOn(_View.theirs).any((s) => s.cell == cell)) {
      Feel.play(Sfx.error);
      return;
    }
    _liveTimer?.cancel();
    _liveTimer = null;
    _sendAim(fired: true);
    setState(() {
      _busy = true;
      _pending = cell;
    });
    Feel.play(Sfx.whoosh, buzzAs: Buzz.click);
    final sent = await link.move(
      _fireText(cell),
      link.state,
      action: {'type': 'fire', 'cell': cell},
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!sent) _pending = null;
    });
  }

  /// A wasted shot (build spec): the turn moves on without firing.
  Future<void> _pass() async {
    final link = _link;
    if (_busy || link == null || !link.myTurn) return;
    setState(() => _busy = true);
    await link.move('Passed the turn.', link.state, action: {'type': 'pass'});
    if (mounted) setState(() => _busy = false);
  }

  void _say(String text) {
    if (mounted) showToast(context, text);
  }

  // --- menu ---

  Future<void> _menu() async {
    final link = _link;
    final action = await showGameMenu(
      context,
      passTurn: link?.active == true && link!.myTurn && _phase == 'battle',
      resign: link?.active == true,
      rematch: link?.over == true,
      cancel: link?.invited == true,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'how':
        await showGameSheet(context, 'How to play', [
          Text(
            'Drag your five ships onto the grid, tap one to turn it, and '
            'lock your fleet in. Ships may touch but never overlap. Once '
            'both fleets are locked, whoever locked second fires first.\n\n'
            'Take turns aiming at a square in their waters and firing. A '
            'flame marks a hit and a white ring marks a miss. A ship sinks '
            'when every square of it has been hit, and the first to sink '
            'the whole fleet wins.',
            style: Nest.ui(15, 21, FontWeight.w500, color: Nest.n300),
          ),
        ]);
      case 'sound':
        await Feel.setSound(!Feel.sound.value);
        _say(Feel.sound.value ? 'Sound on.' : 'Sound off.');
      case 'recent':
        await showRecentTurns(
          context,
          link?.recent ?? const [],
          empty: 'No shots have been fired yet.',
        );
      case 'pass':
        await _pass();
      case 'resign':
        if (link != null && await _confirmResign()) await link.resign();
      case 'rematch':
        _rematch();
      case 'cancel':
        await link?.cancel();
        _say('Invite cancelled.');
    }
  }

  /// Asked in the game's own sheet rather than a system dialog.
  Future<bool> _confirmResign() async {
    var resign = false;
    await showGameSheet(context, 'Resign this match?', [
      Text(
        '${gamePlayerName(1)} wins this game, and both fleets are shown.',
        style: Nest.ui(15, 21, FontWeight.w500, color: Nest.n300),
      ),
      const SizedBox(height: 16),
      _SheetButton(
        label: 'Resign match',
        color: Nest.redDark,
        onTap: () {
          resign = true;
          Navigator.of(context).pop();
        },
      ),
      const SizedBox(height: 8),
      _SheetButton(
        label: 'Keep playing',
        color: Nest.n0,
        onTap: () => Navigator.of(context).pop(),
      ),
    ]);
    return resign;
  }

  /// A new match from the same fleet: it stays on the grid as the draft,
  /// to shuffle or send as it is.
  void _rematch() {
    setState(() {
      _attach(null);
      _view = _View.theirs;
      _ghost = null;
    });
  }

  // --- text ---

  String get _statusText {
    final link = _link;
    final partner = gamePlayerName(1);
    if (link == null) {
      return _pairedReady
          ? 'Lay out your fleet, then invite $partner to a match.'
          : 'Pair with your partner and connect to the server to start a '
                'match.';
    }
    switch (link.status) {
      case 'invited':
        return 'Your fleet is locked in. Waiting for $partner to accept '
            'the invite.';
      case 'declined':
        return '$partner declined this match.';
      case 'cancelled':
        return 'This invite was cancelled.';
      case 'finished':
        if (_phase != 'reveal') {
          return link.iWon
              ? '$partner resigned before the battle began.'
              : 'You resigned before the battle began.';
        }
        final allTheirs = _enemySunk.length == fleetSpecs.length;
        final allMine = _mySunk.length == fleetSpecs.length;
        final how = link.iWon
            ? allTheirs
                  ? 'You sank every ship in $partner\'s fleet.'
                  : '$partner resigned, so the match is yours.'
            : allMine
            ? '$partner sank your last ship.'
            : 'You resigned this match.';
        return '$how Both fleets are shown now.';
    }
    if (_phase == 'setup') {
      if (link.privateSecret != null) {
        return 'Your fleet is locked in. Waiting for $partner to lay out '
            'theirs.';
      }
      return 'Lay out your fleet and lock it in. $partner is ready, so '
          'you take the first shot.';
    }
    if (link.myTurn) {
      if (_pending != null) return 'Shell away at ${coordinate(_pending!)}.';
      return _aim == null
          ? 'Your turn. Tap a square in their waters to aim.'
          : 'Aiming at ${coordinate(_aim!)}. Tap it again or press Fire.';
    }
    if (_partnerFired && _partnerAim != null) {
      return '$partner fired at ${coordinate(_partnerAim!)}.';
    }
    return _partnerAim != null
        ? '$partner is aiming at ${coordinate(_partnerAim!)}.'
        : 'It is $partner\'s turn to fire.';
  }

  String _afloatText(bool theirs) {
    final sunk = theirs ? _enemySunk : _mySunk;
    final afloat = fleetSpecs.length - sunk.length;
    final whose = theirs ? 'their' : 'your';
    if (afloat == fleetSpecs.length) {
      return 'All five of $whose ships are afloat.';
    }
    if (afloat == 0) {
      return theirs
          ? 'Their whole fleet is on the seabed.'
          : 'Your whole fleet is on the seabed.';
    }
    return afloat == 1
        ? 'One of $whose ships is still afloat.'
        : '$afloat of $whose ${fleetSpecs.length} ships are still afloat.';
  }

  // --- build ---

  @override
  Widget build(BuildContext context) {
    final link = _link;
    return Scaffold(
      backgroundColor: context.theme.colors.background,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final cell = ((constraints.maxWidth - _gutter) / gridSize)
                  .floorToDouble();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GameHeader(
                    title: 'Battleship',
                    subtitle: 'Hide your fleet, then hunt for theirs.',
                    onMenu: _menu,
                  ),
                  const SizedBox(height: 18),
                  GameStatusCard(text: _statusText, error: link?.error),
                  const SizedBox(height: 16),
                  if (_needsFleet)
                    ..._placing(context, cell)
                  else if (_inBattle)
                    ..._battle(context, cell)
                  else
                    ..._waiting(context, cell),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  static const double _gutter = 20;

  List<Widget> _placing(BuildContext context, double cell) {
    final colors = context.theme.colors;
    final look = SeaLook.of(context);
    final me = Nest.partnerA(context);
    final left = [
      for (final spec in fleetSpecs)
        if (!_fleet.containsKey(spec.id)) spec,
    ];
    final ready = _fleet.length == fleetSpecs.length;
    return [
      _framed(
        context,
        cell,
        DragTarget<String>(
          onWillAcceptWithDetails: (d) => specById(d.data) != null,
          onMove: (d) => _hover(d.data, d.offset, cell),
          onLeave: (_) {
            _ghostOrigin = null;
            setState(() => _ghost = null);
          },
          onAcceptWithDetails: (d) => _drop(d.data, d.offset, cell),
          builder: (context, _, _) => SizedBox.square(
            dimension: cell * gridSize,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    key: _gridKey,
                    painter: BoardPainter(
                      look: look,
                      clock: _clock,
                      ghost: _ghost,
                      ghostColor: me,
                      badColor: Nest.red,
                    ),
                  ),
                ),
                for (final spec in fleetSpecs)
                  if (_fleet[spec.id] case final at?)
                    Positioned(
                      key: ValueKey('board:${spec.id}'),
                      left: at.origin % gridSize * cell,
                      top: at.origin ~/ gridSize * cell,
                      width: (at.vertical ? 1 : spec.length) * cell,
                      height: (at.vertical ? spec.length : 1) * cell,
                      child: _dragShip(
                        spec,
                        cell,
                        look,
                        me,
                        vertical: at.vertical,
                        onTap: () => _rotate(spec),
                        onLost: () {
                          setState(() => _fleet.remove(spec.id));
                          Feel.play(Sfx.slide);
                        },
                      ),
                    ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 16),
      Container(
        constraints: BoxConstraints(minHeight: cell * 2 + 28),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colors.muted,
          borderRadius: BorderRadius.circular(22),
        ),
        alignment: Alignment.centerLeft,
        child: left.isEmpty
            ? Text(
                'Your whole fleet is on the grid. Lock it in when you are '
                'happy with it.',
                style: Nest.ui(
                  14,
                  19,
                  FontWeight.w600,
                  color: colors.foreground,
                ),
              )
            : Wrap(
                spacing: cell * 0.5,
                runSpacing: cell * 0.35,
                children: [
                  for (final spec in left)
                    SizedBox(
                      key: ValueKey('dock:${spec.id}'),
                      width: spec.length * cell,
                      height: cell,
                      child: _dragShip(
                        spec,
                        cell,
                        look,
                        me,
                        onTap: () => _autoPlace(spec),
                      ),
                    ),
                ],
              ),
      ),
      const SizedBox(height: 10),
      Text(
        'Drag each ship onto the grid, or tap it to drop it somewhere free. '
        'Tap a placed ship to turn it, or drag it off the grid to take it '
        'back.',
        style: Nest.ui(13, 18, FontWeight.w500, color: colors.mutedForeground),
      ),
      const SizedBox(height: 16),
      Row(
        children: [
          Expanded(
            child: GameButton(
              label: 'Shuffle',
              primary: false,
              onTap: _busy ? null : _shuffle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: GameButton(
              label: 'Clear',
              primary: false,
              onTap: _busy || _fleet.isEmpty ? null : _clearFleet,
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      GameButton(
        label: _link == null ? 'Invite ${gamePlayerName(1)}' : 'Lock fleet',
        onTap: !_pairedReady || !ready || _busy
            ? null
            : _link == null
            ? _host
            : _lockFleet,
        busy: _busy,
      ),
    ];
  }

  Widget _dragShip(
    ShipSpec spec,
    double cell,
    SeaLook look,
    Color accent, {
    bool vertical = false,
    required VoidCallback onTap,
    VoidCallback? onLost,
  }) {
    final size = Size(
      (vertical ? 1 : spec.length) * cell,
      (vertical ? spec.length : 1) * cell,
    );
    final ship = CustomPaint(
      size: size,
      painter: ShipPainter(
        spec,
        look: look,
        accent: accent,
        vertical: vertical,
      ),
    );
    return Semantics(
      label: '${spec.name}, ${spec.length} squares',
      button: true,
      child: Draggable<String>(
        data: spec.id,
        dragAnchorStrategy: childDragAnchorStrategy,
        feedback: CustomPaint(
          size: size,
          painter: ShipPainter(
            spec,
            look: look,
            accent: accent,
            vertical: vertical,
            lifted: true,
          ),
        ),
        childWhenDragging: SizedBox.fromSize(size: size),
        onDragStarted: () {
          _ghostOrigin = null;
          Feel.buzz(Buzz.tick);
        },
        onDragEnd: (_) {
          _ghostOrigin = null;
          if (_ghostClear?.isActive != true) setState(() => _ghost = null);
        },
        onDraggableCanceled: (_, _) => onLost?.call(),
        child: GestureDetector(onTap: onTap, child: ship),
      ),
    );
  }

  List<Widget> _battle(BuildContext context, double cell) {
    final link = _link!;
    final colors = context.theme.colors;
    final theirs = _view == _View.theirs;
    final firedThere =
        _aim != null && _shotsOn(_View.theirs).any((s) => s.cell == _aim);
    return [
      _Segments(
        left: 'Your fleet',
        right: 'Their waters',
        rightSelected: theirs,
        onChanged: (right) {
          _viewTimer?.cancel();
          if (right == theirs) return;
          Feel.play(Sfx.select);
          setState(() => _view = right ? _View.theirs : _View.fleet);
        },
      ),
      const SizedBox(height: 14),
      _framed(
        context,
        cell,
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          child: KeyedSubtree(
            key: ValueKey(_view),
            child: _seaBoard(context, _view, cell),
          ),
        ),
      ),
      const SizedBox(height: 14),
      _Roster(
        sunk: theirs ? _enemySunk : _mySunk,
        accent: theirs ? Nest.partnerB(context) : Nest.partnerA(context),
        look: SeaLook.of(context),
      ),
      const SizedBox(height: 8),
      Text(
        _afloatText(theirs),
        style: Nest.ui(14, 18, FontWeight.w600, color: colors.mutedForeground),
      ),
      if (link.over) ...[
        const SizedBox(height: 16),
        GameButton(label: 'Set up rematch', onTap: _rematch),
      ] else if (link.myTurn) ...[
        const SizedBox(height: 16),
        if (theirs)
          GameButton(
            label: _pending != null
                ? 'Firing at ${coordinate(_pending!)}'
                : _aim == null
                ? 'Pick a square to aim at'
                : firedThere
                ? 'You have fired at ${coordinate(_aim!)}'
                : 'Fire at ${coordinate(_aim!)}',
            onTap: _canAim && _aim != null && !firedThere
                ? () => unawaited(_fire())
                : null,
            busy: _busy,
          )
        else
          GameButton(
            label: 'Aim at their waters',
            onTap: () {
              _viewTimer?.cancel();
              setState(() => _view = _View.theirs);
            },
          ),
      ],
    ];
  }

  List<Widget> _waiting(BuildContext context, double cell) {
    final link = _link;
    return [
      _framed(context, cell, _seaBoard(context, _View.fleet, cell)),
      if (link != null && link.invited) ...[
        const SizedBox(height: 16),
        GameButton(
          label: 'Back to Games',
          primary: false,
          onTap: () => Navigator.of(context).maybePop(),
        ),
      ] else if (link != null && link.over) ...[
        const SizedBox(height: 16),
        GameButton(label: 'Set up a new match', onTap: _rematch),
      ],
    ];
  }

  /// One board in play: my fleet with the partner's shots and reticle, or
  /// their waters with mine.
  Widget _seaBoard(BuildContext context, _View board, double cell) {
    final look = SeaLook.of(context);
    final mine = board == _View.fleet;
    final fleet = mine ? _fleet : _enemyKnown;
    final sunk = mine ? _mySunk : _enemySunk;
    final accent = mine ? Nest.partnerA(context) : Nest.partnerB(context);
    final prefix = mine ? 'mine' : 'theirs';
    final sunkCells = <int>{
      for (final id in sunk)
        if (fleet[id] case final at?) ...?at.cells(specById(id)!.length),
    };
    final ships = [
      for (final spec in fleetSpecs)
        if (fleet[spec.id] case final at?)
          ShipSprite(
            spec,
            at,
            accent: accent,
            sunk: sunk.contains(spec.id),
            sinkStart: _sankAt['$prefix:${spec.id}'],
          ),
    ];
    final marks = [
      for (final s in _shotsOn(board))
        ShotMark(
          s.cell,
          s.hit,
          burnt: sunkCells.contains(s.cell),
          start: _landedAt[s.key],
        ),
    ];
    final reticle = mine ? _partnerAim : (_pending ?? _aim);
    final locked = mine ? _partnerFired : _pending != null;
    final reticleColor = mine ? Nest.partnerB(context) : Nest.partnerA(context);
    Widget child = SizedBox.square(
      dimension: cell * gridSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: BoardPainter(
                look: look,
                clock: _clock,
                ships: ships,
                marks: marks,
                fx: [
                  for (final (view, f) in _fx)
                    if (view == board) f,
                ],
              ),
            ),
          ),
          if (reticle != null)
            AnimatedPositioned(
              duration: const Duration(milliseconds: 90),
              left: reticle % gridSize * cell,
              top: reticle ~/ gridSize * cell,
              width: cell,
              height: cell,
              child: IgnorePointer(
                child: CustomPaint(
                  painter: ReticlePainter(reticleColor, locked: locked),
                ),
              ),
            ),
        ],
      ),
    );
    if (!mine) {
      final board = child;
      // The drag recogniser only joins while I may aim, so on the
      // partner's turn a drag across this board still scrolls the page.
      child = Builder(
        builder: (context) => RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: {
            TapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                  TapGestureRecognizer.new,
                  (r) =>
                      r.onTapUp = (d) => _tapTarget(context, d.globalPosition),
                ),
            if (_canAim)
              ImmediateMultiDragGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                    ImmediateMultiDragGestureRecognizer
                  >(
                    ImmediateMultiDragGestureRecognizer.new,
                    (r) => r.onStart = (position) {
                      if (!_canAim) return null;
                      _aimAt(_cellAtGlobal(context, position));
                      return _AimDrag((g) => _aimAt(_cellAtGlobal(context, g)));
                    },
                  ),
          },
          child: board,
        ),
      );
    }
    return Semantics(label: mine ? 'Your fleet' : 'Their waters', child: child);
  }

  /// A board with its column letters along the top and row numbers down
  /// the side.
  Widget _framed(BuildContext context, double cell, Widget board) {
    final label = Nest.ui(
      11,
      13,
      FontWeight.w700,
      color: context.theme.colors.mutedForeground,
    );
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: _gutter),
              for (var c = 0; c < gridSize; c++)
                SizedBox(
                  width: cell,
                  height: 18,
                  child: Center(
                    child: Text(String.fromCharCode(65 + c), style: label),
                  ),
                ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(
                children: [
                  for (var r = 0; r < gridSize; r++)
                    SizedBox(
                      width: _gutter,
                      height: cell,
                      child: Center(child: Text('${r + 1}', style: label)),
                    ),
                ],
              ),
              board,
            ],
          ),
        ],
      ),
    );
  }
}

/// Follows a finger across their waters once a drag has won the gesture.
class _AimDrag extends Drag {
  _AimDrag(this.onMove);
  final ValueChanged<Offset> onMove;

  @override
  void update(DragUpdateDetails details) => onMove(details.globalPosition);
}

/// Two halves of one switch: which board is in front.
class _Segments extends StatelessWidget {
  const _Segments({
    required this.left,
    required this.right,
    required this.rightSelected,
    required this.onChanged,
  });
  final String left;
  final String right;
  final bool rightSelected;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    Widget half(String label, bool isRight) {
      final selected = rightSelected == isRight;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          child: GestureDetector(
            onTap: () => onChanged(isRight),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              constraints: const BoxConstraints(minHeight: 40),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected ? colors.foreground : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                label,
                style: Nest.ui(
                  14,
                  18,
                  FontWeight.w700,
                  color: selected ? colors.background : colors.foreground,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(children: [half(left, false), half(right, true)]),
    );
  }
}

/// The five ships of one fleet in a row, the sunk ones broken and dark.
class _Roster extends StatelessWidget {
  const _Roster({required this.sunk, required this.accent, required this.look});
  final Set<String> sunk;
  final Color accent;
  final SeaLook look;

  @override
  Widget build(BuildContext context) {
    const cell = 15.0;
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      children: [
        for (final spec in fleetSpecs)
          Semantics(
            label: sunk.contains(spec.id)
                ? '${spec.name}, sunk'
                : '${spec.name}, afloat',
            child: Opacity(
              opacity: sunk.contains(spec.id) ? 0.6 : 1,
              child: CustomPaint(
                size: Size(spec.length * cell, cell),
                painter: ShipPainter(
                  spec,
                  look: look,
                  accent: accent,
                  sunk: sunk.contains(spec.id),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// A full-width choice inside the dark game sheet.
class _SheetButton extends StatelessWidget {
  const _SheetButton({
    required this.label,
    required this.color,
    required this.onTap,
  });
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: GestureDetector(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 46),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Nest.n800,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          label,
          style: Nest.ui(15, 19, FontWeight.w700, color: color),
        ),
      ),
    ),
  );
}
