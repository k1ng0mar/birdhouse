import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../feel.dart';
import '../format.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

/// Game 20, Maze Chase (build spec 2026-12-16). Asymmetric Pac-Man style
/// chase live across two phones: one player runs a single character, the
/// other steers two ghosts with both thumbs. The server owns positions,
/// speeds, orbs, the cherry, capture and the clock; this screen sends wanted
/// directions and ability triggers only, predicts its own characters for
/// responsiveness and draws the partner from snapshots.
///
/// Fullscreen landscape: this is the only game that does it. Entering turns
/// the screen and hides the system bars, leaving restores portrait.
class MazeChasePage extends StatefulWidget {
  /// Set when the board was opened from a Games invite; the link is only
  /// carrying the invite by then, the match itself is server-driven.
  final GameLink? link;

  /// Set when a live match is being rejoined from the tile.
  final String? gameId;

  const MazeChasePage({super.key, this.link, this.gameId});

  @override
  State<MazeChasePage> createState() => _MazeState();
}

/// A cell plus its fraction toward `dir`, in board coordinates: the one place
/// a character's position becomes a point, shared by the prediction and the
/// board so they cannot drift apart in how they read a snapshot.
Offset mazeCellOffset(int cols, int cell, double frac, String? dir) {
  final col = (cell % cols).toDouble();
  final row = (cell ~/ cols).toDouble();
  final (dx, dy) = switch (dir) {
    'up' => (0.0, -1.0),
    'down' => (0.0, 1.0),
    'left' => (-1.0, 0.0),
    'right' => (1.0, 0.0),
    _ => (0.0, 0.0),
  };
  return Offset(col + dx * frac, row + dy * frac);
}

/// The maps the server authors, in the order the setup screen offers them.
const _mapChoices = [
  ('classic', 'Classic', 'Even corridors'),
  ('crossroads', 'Crossroads', 'Room to escape'),
  ('deadlock', 'Deadlock', 'Chokes and dead ends'),
];

class _MazeState extends State<MazeChasePage> with WidgetsBindingObserver {
  String? _gameId;
  int? _slot;
  MazeMap? _map;
  MazeSnapshot? _snapshot;
  MazeSnapshot? _previous;
  DateTime _previousAt = DateTime.now();
  DateTime _snapshotAt = DateTime.now();

  StreamSubscription<Map<String, dynamic>>? _ws;
  Timer? _poll;
  Timer? _beat;
  Timer? _ticker;
  bool _busy = false;
  String? _error;

  // Setup, before there is a match: map and role, then the invite.
  String _chosenMap = 'classic';
  String _chosenRole = 'chaser';
  bool _invited = false;

  // Local prediction of my own characters, reconciled on every snapshot.
  final Map<String, _Predicted> _mine = {};
  DateTime _lastFrame = DateTime.now();

  // Swipe tracking by pointer, so the two halves never steal each other.
  final Map<int, _Swipe> _swipes = {};
  final Map<int, DateTime?> _lastTapHalf = {0: null, 1: null};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_enterLandscape());
    _gameId = widget.gameId ?? widget.link?.id;
    // The invite's link has done its job once the board is open: the match
    // state comes from the maze endpoints from here.
    widget.link?.close();
    _ticker = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (mounted && _snapshot?.phase == 'playing') setState(_stepLocal);
    });
    unawaited(_start());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _poll?.cancel();
    _beat?.cancel();
    if (_ws != null) {
      _ws!.cancel();
      api.releaseWs();
    }
    unawaited(_leaveLandscape());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Backgrounded mid-round is a disconnect: the server pauses the round.
    if (state == AppLifecycleState.resumed) {
      unawaited(_pullSnapshot());
      if (_gameId != null) _startBeat();
    } else {
      _beat?.cancel();
      _beat = null;
    }
  }

  static Future<void> _enterLandscape() async {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  static Future<void> _leaveLandscape() async {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }

  // --- match lifecycle ---

  Future<void> _start() async {
    final id = _gameId;
    if (id == null) {
      if (!api.configured || !Couple.paired) {
        setState(() => _error = 'Maze Chase needs your server and a partner.');
        return;
      }
      await _findOpenMatch();
      return;
    }
    await _attach(id);
  }

  /// One live Maze Chase per couple: opening the tile rejoins it.
  Future<void> _findOpenMatch() async {
    try {
      final active = await api.gamesList(status: 'active');
      final invited = await api.gamesList(status: 'invited');
      final mine = [...active, ...invited]
          .where((g) => g.kind == 'maze_chase')
          .where((g) => g.state['phase'] != 'finished')
          .firstOrNull;
      if (mine != null) {
        _gameId = mine.id;
        await _attach(mine.id);
        return;
      }
    } on ApiException {
      // No server reach: the setup screen stays, with its own message.
    }
    if (mounted) setState(() {});
  }

  Future<void> _attach(String id) async {
    _gameId = id;
    try {
      var info = await api.gameGet(id);
      if (info.status == 'invited') {
        // Mine and waiting for the partner to accept, or theirs to accept.
        if (info.mine) {
          _syncInviteChoice(info.state);
          await _holdInvite(id);
          return;
        }
        info = await api.gameAccept(id);
      }
      if (info.status == 'finished') {
        await _attachFinished(id);
        return;
      }
      final session = await api.mazeJoin(id);
      if (!mounted) return;
      setState(() {
        _map = session.map;
        _snapshot = session.snapshot;
        _slot = session.slot;
        _error = null;
      });
      _seedPrediction();
      _listen();
      _startTimers();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _attachFinished(String id) async {
    final session = await api.mazeSession(id);
    if (!mounted) return;
    setState(() {
      _map = session.map;
      _slot = session.slot;
      _snapshot = _snapshotFromSaved(session.saved);
      _error = null;
    });
  }

  /// The invite is out: keep asking the partner's phone to accept.
  Future<void> _holdInvite(String id) async {
    setState(() {
      _invited = true;
      _gameId = id;
    });
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) async {
      try {
        final info = await api.gameGet(id);
        if (!mounted) return;
        if (info.status == 'active') {
          _poll?.cancel();
          _poll = null;
          if (mounted) setState(() => _invited = false);
          await _attach(id);
        } else if (info.status == 'declined' || info.status == 'cancelled') {
          _poll?.cancel();
          _poll = null;
          if (mounted) {
            setState(() {
              _invited = false;
              _gameId = null;
              _error = 'The invite was ${info.status}.';
            });
          }
        }
      } on ApiException {
        // The next tick tries again.
      }
    });
  }

  void _syncInviteChoice(Map<String, dynamic> state) {
    final mapId = state['map_id'];
    final role = state['creator_role'];
    if (!mounted) return;
    setState(() {
      if (mapId is String && _mapChoices.any((m) => m.$1 == mapId)) {
        _chosenMap = mapId;
      }
      if (role == 'chaser' || role == 'runner') _chosenRole = role;
    });
  }

  void _startBeat() {
    _beat?.cancel();
    _beat = Timer.periodic(const Duration(milliseconds: 1500), (_) {
      final id = _gameId;
      if (id != null) unawaited(api.mazeBeat(id).catchError((_) {}));
    });
  }

  void _startTimers() {
    _startBeat();
    _poll?.cancel();
    // The socket carries every snapshot; this catches a missed one and the
    // round result after a phone slept.
    _poll = Timer.periodic(const Duration(milliseconds: 900), (_) {
      unawaited(_pullSnapshot());
    });
  }

  void _listen() {
    if (_ws != null) return;
    _ws = api.wsEvents().listen((msg) {
      if (msg['type'] != 'maze') return;
      final payload = msg['payload'];
      if (payload is! Map) return;
      final data = payload.cast<String, dynamic>();
      // A finished match keeps broadcasting for two seconds while a rematch
      // may already be open on this phone: only this match's snapshots count.
      if (data['game_id'] != _gameId) return;
      _adopt(MazeSnapshot.fromJson(data));
    });
    _startTimers();
  }

  Future<void> _pullSnapshot() async {
    final id = _gameId;
    if (id == null) return;
    try {
      final session = await api.mazeSession(id);
      if (!mounted) return;
      if (session.map.id != _map?.id) setState(() => _map = session.map);
      if (session.slot != null && session.slot != _slot) {
        setState(() => _slot = session.slot);
      }
      final snap = session.snapshot;
      if (snap != null) {
        _adopt(snap);
      } else if (session.saved != null) {
        setState(() => _snapshot = _snapshotFromSaved(session.saved));
        _poll?.cancel();
        _poll = null;
        _beat?.cancel();
        _beat = null;
      }
    } on ApiException {
      // Offline: the board holds its last frame and says so below.
    }
  }

  /// Sounds and haptics for what the snapshot changed: the countdown,
  /// the start, orbs, power, a round result and the match. Snapshot polls
  /// repeat the same state, so only real transitions make a sound.
  void _cue(MazeSnapshot? before, MazeSnapshot now) {
    if (before == null) return;
    if (before.phase != now.phase) {
      if (now.phase == 'playing') Feel.play(Sfx.confirm);
      if (now.phase == 'round_result') {
        final chaserWon = (now.result?['winner_role'] as String?) == 'chaser';
        Feel.play(chaserWon == !_iRun ? Sfx.chime : Sfx.lose);
      }
      if (now.phase == 'finished') {
        final chaserWon = (now.result?['winner_role'] as String?) == 'chaser';
        Feel.play(chaserWon != _iRun ? Sfx.win : Sfx.lose);
      }
    }
    if (now.phase == 'countdown' &&
        (now.countdownMs / 1000).ceil() != (before.countdownMs / 1000).ceil()) {
      Feel.play(Sfx.tick);
    }
    if (now.orbsLeft.length < before.orbsLeft.length) {
      Feel.play(_iRun ? Sfx.coin : Sfx.pop);
    }
    if (before.powerMs == 0 && now.powerMs > 0) Feel.play(Sfx.chime);
    if (before.cherry != 'eaten' && now.cherry == 'eaten') {
      Feel.play(Sfx.chirp);
    }
  }

  void _adopt(MazeSnapshot snap) {
    if (!mounted) return;
    // Stale snapshots are dropped by clock: a finish never walks backwards.
    final current = _snapshot;
    if (current != null &&
        current.phase == 'finished' &&
        snap.phase != 'finished') {
      return;
    }
    final showBanner = current?.banner != snap.banner;
    _cue(current, snap);
    setState(() {
      _previous = current;
      _previousAt = _snapshotAt;
      _snapshot = snap;
      _snapshotAt = DateTime.now();
      if (showBanner) {
        _bannerUntil = DateTime.now().add(const Duration(milliseconds: 2200));
      }
      _reconcile();
    });
    if (snap.phase == 'finished') {
      _poll?.cancel();
      _poll = null;
      _beat?.cancel();
      _beat = null;
    }
  }

  DateTime? _bannerUntil;

  Future<void> _invite() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final info = await api.gameCreate('maze_chase', {
        'map_id': _chosenMap,
        'creator_role': _chosenRole,
      });
      await _holdInvite(info.id);
    } on ApiException catch (e) {
      if (mounted) {
        setState(
          () => _error = e.code == 'match_in_progress'
              ? 'A Maze Chase match is already open. Open the tile to rejoin it.'
              : e.message,
        );
      }
      await _findOpenMatch();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelInvite() async {
    final id = _gameId;
    if (id == null) return;
    try {
      await api.gameCancel(id);
    } on ApiException catch (e) {
      // The partner may have accepted just now: keep the lobby open so the
      // poll can attach to the active match instead of dropping it.
      _say(e.message);
      return;
    }
    _poll?.cancel();
    _poll = null;
    if (mounted) {
      setState(() {
        _invited = false;
        _gameId = null;
      });
    }
  }

  Future<void> _resign() async {
    // Asks first (spec phase 1): the menu resigned cold. Back/dismiss keeps
    // the chase.
    final ok = await confirmGameAction(
      context,
      'Resign this match?',
      'This ends the chase for both of you and records the outcome.',
    );
    if (!ok || !mounted) return;
    final id = _gameId;
    if (id == null) return;
    try {
      await api.gameResign(id);
    } on ApiException catch (e) {
      _say(e.message);
    }
    await _back();
  }

  /// Leaving restores portrait before the next screen renders, so the Games
  /// tab never appears sideways.
  Future<void> _back() async {
    await _leaveLandscape();
    if (mounted) Navigator.of(context).pop();
  }

  void _say(String message) {
    if (mounted) showToast(context, message);
  }

  // --- part identity ---

  /// This phone's slot: 0 is the creator, 1 the partner. The server sends
  /// slots in the snapshot so one broadcast serves both screens.
  int get _mySlot => _slot ?? 0;

  bool get _iRun => (_snapshot?.runnerSlot ?? 0) == _mySlot;

  String get _runnerName => _iRun ? gamePlayerName(0) : gamePlayerName(1);

  String get _chaserName => _iRun ? gamePlayerName(1) : gamePlayerName(0);

  /// The chaser's colour, in two shades so the ghosts separate at a glance.
  /// Vacated during power mode, when both turn cobalt with scared faces.
  Color _ghostColor(BuildContext context, int index) {
    if ((_snapshot?.powerMs ?? 0) > 0) return Nest.cobalt;
    final base = _iRun ? Nest.partnerB(context) : Nest.partnerA(context);
    return index == 0 ? base : Color.lerp(base, Nest.n950, 0.45)!;
  }

  String get _partnerLabel => gamePlayerName(1);

  MazeSnapshot _snapshotFromSaved(Map<String, dynamic>? saved) =>
      MazeSnapshot.finished(saved ?? const {}, mySlot: _slot);

  // --- prediction ---

  void _seedPrediction() {
    _mine.clear();
    final snap = _snapshot;
    if (snap == null) return;
    for (final ch in snap.chars) {
      if (_ownedByMe(ch.id)) {
        _mine[ch.id] = _Predicted(
          cell: ch.cell,
          frac: ch.frac,
          dir: ch.dir,
          wanted: null,
        );
      }
    }
    _lastFrame = DateTime.now();
  }

  bool _ownedByMe(String id) {
    final snap = _snapshot;
    if (snap == null) return false;
    return _iRun ? id == 'runner' : id != 'runner';
  }

  void _reconcile() {
    final snap = _snapshot;
    final map = _map;
    if (snap == null || map == null) return;
    for (final ch in snap.chars) {
      if (!_ownedByMe(ch.id)) continue;
      final local = _mine[ch.id];
      final serverPos = _cellOffsetOf(map, ch.cell, ch.frac, ch.dir);
      if (local == null) {
        _mine[ch.id] = _Predicted(cell: ch.cell, frac: ch.frac, dir: ch.dir)
          ..setOffset(Offset.zero);
        continue;
      }
      final localPos = _cellOffsetOf(map, local.cell, local.frac, local.dir);
      final error = localPos - serverPos;
      // A stun or a respawn is taken whole; anything else keeps the local
      // position and glides the difference away over a few frames, so a
      // correction reads as a nudge and never as a teleport.
      if (ch.state == 'stunned' || error.distance > 2.5) {
        local
          ..cell = ch.cell
          ..frac = ch.frac
          ..dir = ch.dir
          ..setOffset(Offset.zero);
        continue;
      }
      local
        ..cell = ch.cell
        ..frac = ch.frac
        ..setOffset(error);
    }
  }

  /// The visual position of a character on the board: its cell plus fraction.
  Offset _cellOffsetOf(MazeMap map, int cell, double frac, String? dir) =>
      mazeCellOffset(map.cols, cell, frac, dir);

  void _stepLocal() {
    final snap = _snapshot;
    final map = _map;
    if (snap == null || map == null) return;
    final now = DateTime.now();
    final dt = now.difference(_lastFrame).inMicroseconds / 1e6;
    _lastFrame = now;
    if (dt <= 0 || dt > 0.25) return;
    for (final entry in _mine.entries) {
      final server = snap.charOf(entry.key);
      if (server == null) continue;
      entry.value.glide(dt);
      if (server.state == 'stunned') {
        entry.value
          ..cell = server.cell
          ..frac = 0
          ..dir = null
          ..setOffset(Offset.zero);
        continue;
      }
      // Dash is the only thing that changes my own speed; the server says so.
      final speed = server.speed <= 0 ? 5.2 : server.speed;
      _advance(entry.value, map, speed * dt);
    }
  }

  void _advance(_Predicted ch, MazeMap map, double dist) {
    var budget = dist;
    var guard = 0;
    while (budget > 0 && guard < 16) {
      guard++;
      if (ch.dir == null) {
        final want = ch.wanted;
        if (want != null && _open(map, ch.cell, want)) {
          ch.dir = want;
          ch.wanted = null;
          ch.frac = 0;
        } else {
          ch.wanted = null;
          return;
        }
      }
      final next = _neighbour(map, ch.cell, ch.dir!);
      if (next == null) {
        ch.dir = null;
        ch.frac = 0;
        continue;
      }
      final toEnd = 1.0 - ch.frac;
      if (budget >= toEnd) {
        budget -= toEnd;
        ch.cell = next;
        ch.frac = 0;
        final want = ch.wanted;
        if (want != null && want != ch.dir && _open(map, next, want)) {
          ch.dir = want;
          ch.wanted = null;
        }
      } else {
        ch.frac += budget;
        budget = 0;
      }
    }
  }

  // --- input ---

  /// The runner steers one character; the chaser steers the ghost whose half
  /// the swipe began in. The queued turn is applied locally first, then the
  /// server is told: positions never leave this phone.
  void _steer(String character, String dir) {
    final id = _gameId;
    final map = _map;
    if (id == null || map == null) return;
    final d = _parseDir(dir);
    if (d == null) return;
    final local = _mine[character];
    if (local != null && local.wanted != d) Feel.buzz(Buzz.tick);
    if (local != null) {
      final current = local.dir;
      if (current != null &&
          d == _opposite(current) &&
          _open(map, local.cell, current)) {
        // Reversing at once still moves the cell forward in the current
        // direction, then flips the fraction, exactly as the server does.
        final next = _neighbour(map, local.cell, current);
        if (next != null) {
          local.cell = next;
          local.frac = 1.0 - local.frac;
          local.dir = d;
          local.wanted = null;
        }
      } else if (local.dir == d) {
        local.wanted = null;
      } else {
        local.wanted = d;
      }
    }
    unawaited(
      api
          .mazeInput(id, [
            {'kind': 'dir', 'character': character, 'dir': dir},
          ])
          .catchError((_) {}),
    );
  }

  void _surge(int ghost) {
    final id = _gameId;
    if (id == null) return;
    if ((_snapshot?.surgeReadyMs ?? 1) > 0) {
      Feel.buzz(Buzz.error);
      return;
    }
    Feel.play(Sfx.whoosh, buzzAs: Buzz.heavy);
    unawaited(
      api
          .mazeInput(id, [
            {'kind': 'ability', 'character': 'ghost${ghost + 1}'},
          ])
          .catchError((_) {}),
    );
  }

  void _dash() {
    final id = _gameId;
    if (id == null) return;
    if ((_snapshot?.dashCharges ?? 0) == 0) {
      return; // nothing to spend, no error
    }
    Feel.play(Sfx.whoosh, buzzAs: Buzz.heavy);
    unawaited(
      api
          .mazeInput(id, [
            {'kind': 'ability', 'character': 'runner'},
          ])
          .catchError((_) {}),
    );
  }

  // --- gestures: swipe steers, double tap spends an ability ---

  String? _parseDir(String dir) => switch (dir) {
    'up' || 'down' || 'left' || 'right' => dir,
    _ => null,
  };

  String _opposite(String dir) => switch (dir) {
    'up' => 'down',
    'down' => 'up',
    'left' => 'right',
    _ => 'left',
  };

  int _halfFor(Offset at, double width) => at.dx < width / 2 ? 0 : 1;

  void _down(PointerDownEvent event, double width) {
    _swipes[event.pointer] = _Swipe(
      half: _halfFor(event.localPosition, width),
      origin: event.localPosition,
    );
  }

  void _move(PointerMoveEvent event) {
    final swipe = _swipes[event.pointer];
    if (swipe == null) return;
    swipe.travel = event.localPosition - swipe.origin;
  }

  /// A drag past the threshold is a swipe; two short taps on the same half
  /// inside 300ms are a double tap. A swipe never counts as a tap, however
  /// quickly it starts.
  void _up(PointerUpEvent event) {
    final swipe = _swipes.remove(event.pointer);
    if (swipe == null) return;
    final travel = swipe.travel;
    final playing = _snapshot?.phase == 'playing';
    if (travel.distance < 22) {
      final last = _lastTapHalf[swipe.half];
      final now = DateTime.now();
      if (last != null &&
          now.difference(last) < const Duration(milliseconds: 300)) {
        _lastTapHalf[swipe.half] = null;
        if (playing) _ability(swipe.half);
      } else {
        _lastTapHalf[swipe.half] = now;
      }
      return;
    }
    if (!playing) return;
    final dir = travel.dx.abs() > travel.dy.abs()
        ? (travel.dx > 0 ? 'right' : 'left')
        : (travel.dy > 0 ? 'down' : 'up');
    // The runner steers one character from a swipe anywhere; the chaser's
    // swipe names the ghost by the half it began in, so both thumbs work at
    // the same time, each tracked by its own pointer.
    _steer(_iRun ? 'runner' : (swipe.half == 0 ? 'ghost1' : 'ghost2'), dir);
  }

  void _ability(int half) {
    if (_iRun) {
      _dash();
    } else {
      _surge(half);
    }
  }

  // --- menu ---

  Future<void> _menu() async {
    final action = await showGameMenu(
      context,
      passTurn: false, // live match: no passing
      resign: _gameId != null,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'how':
        await showGameSheet(context, 'How to play', [
          Text(
            _howToPlay,
            style: Nest.ui(15, 21, FontWeight.w500, color: Nest.n300),
          ),
        ]);
      case 'sound':
        await Feel.setSound(!Feel.sound.value);
        _say(Feel.sound.value ? 'Sound on.' : 'Sound off.');
      case 'recent':
        // The engine logs public events into game_turns; read them when the
        // sheet is asked for rather than polling them during play.
        await _loadRecent();
        if (!mounted) return;
        await showRecentTurns(
          context,
          _recent,
          empty: 'Nothing yet. The first orb decides the pace.',
          limit: 10,
        );
      case 'resign':
        await _resign();
    }
  }

  final List<String> _recent = [];

  /// The engine's public move log: orb milestones, the cherry, ghosts eaten,
  /// captures and escapes. Read when Recent turns is opened.
  Future<void> _loadRecent() async {
    final id = _gameId;
    if (id == null) return;
    try {
      final turns = await api.gameTurns(id);
      _recent
        ..clear()
        ..addAll([
          for (final turn in turns)
            if (turn.move['text'] case final String text when text.isNotEmpty)
              text,
        ]);
    } on ApiException {
      // The sheet says there is nothing to show rather than inventing lines.
    }
  }

  static const _howToPlay =
      'One of you runs, the other chases with two ghosts. Two rounds, roles '
      'swap, same map, 120 seconds each.\n\n'
      'Runner: swipe anywhere to steer. Collect 14 of the 20 orbs to unlock '
      'the exit, then reach it, or survive to the whistle. Every 5 orbs earns '
      'a Dash: double tap to spend it for a short burst.\n\n'
      'Chasers: a swipe that starts on the left half steers ghost one, a '
      'swipe on the right half steers ghost two. Both thumbs at once. Double '
      'tap a half to Surge that ghost, one shared cooldown.\n\n'
      'A swipe queues a turn: your character takes it at the next corner '
      'where that way is open, and keeps going until then.\n\n'
      'The cherry drops in the middle at 30 seconds and again at 75, and '
      'either side can take it. A ghost gets a burst of speed. The runner '
      'gets power mode and can eat a ghost, sending it back to the centre, '
      'stunned.';

  // --- layout helpers ---

  @override
  Widget build(BuildContext context) {
    final Widget screen;
    if (_invited) {
      screen = _Lobby(
        mapName: _mapChoices
            .firstWhere(
              (m) => m.$1 == _chosenMap,
              orElse: () => _mapChoices.first,
            )
            .$2,
        role: _chosenRole,
        onCancel: _cancelInvite,
      );
    } else {
      final snap = _snapshot;
      if (snap == null) {
        screen = _Setup(
          error: _error,
          chosenMap: _chosenMap,
          chosenRole: _chosenRole,
          busy: _busy,
          onMap: (id) => setState(() => _chosenMap = id),
          onRole: (role) => setState(() => _chosenRole = role),
          onInvite: _invite,
          onBack: _back,
        );
      } else if (snap.phase == 'finished') {
        screen = _MatchResult(
          snapshot: snap,
          mySlot: _mySlot,
          onRematch: () {
            _poll?.cancel();
            _beat?.cancel();
            setState(() {
              _snapshot = null;
              _previous = null;
              _gameId = null;
              _error = null;
              _mine.clear();
              _recent.clear();
            });
            unawaited(_findOpenMatch());
          },
          onBack: _back,
        );
      } else {
        screen = _board(context, snap);
      }
    }
    return Scaffold(
      backgroundColor: Nest.n950,
      body: SafeArea(top: false, bottom: false, child: screen),
    );
  }

  Widget _board(BuildContext context, MazeSnapshot snap) {
    final map = _map;
    if (map == null) {
      return const Center(child: CircularProgressIndicator(color: Nest.n400));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return Listener(
          onPointerDown: (e) => _down(e, width),
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: (e) => _swipes.remove(e.pointer),
          child: Stack(
            children: [
              Positioned.fill(
                child: _MazeBoard(
                  map: map,
                  snapshot: snap,
                  previous: _previous,
                  previousAt: _previousAt,
                  snapshotAt: _snapshotAt,
                  mine: _mine,
                  frame: DateTime.now(),
                  runnerColor: Nest.citron,
                  ghostColor: (i) => _ghostColor(context, i),
                  chaserName: _chaserName,
                  runnerName: _runnerName,
                ),
              ),
              Positioned(
                top: 10,
                left: 14,
                right: 14,
                child: _Hud(
                  snapshot: snap,
                  iRun: _iRun,
                  onMenu: _menu,
                  partnerName: _partnerLabel,
                ),
              ),
              if (snap.phase == 'countdown' || snap.phase == 'lobby')
                Positioned.fill(
                  child: _Countdown(snapshot: snap, iRun: _iRun),
                ),
              if (_bannerUntil != null &&
                  DateTime.now().isBefore(_bannerUntil!) &&
                  (snap.banner ?? '').isNotEmpty &&
                  snap.phase == 'playing')
                Positioned(
                  top: 78,
                  left: 0,
                  right: 0,
                  child: Center(child: _Banner(text: snap.banner!)),
                ),
              if (snap.phase == 'round_result')
                Positioned.fill(
                  child: _RoundCard(
                    snapshot: snap,
                    mapName: map.name,
                    mySlot: _mySlot,
                    chaserName: _chaserName,
                  ),
                ),
              if (snap.reconnecting)
                Positioned(
                  bottom: 14,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: _Banner(text: 'Reconnecting', dark: true),
                  ),
                ),
              if (_error != null)
                Positioned(
                  bottom: 14,
                  left: 0,
                  right: 0,
                  child: Center(child: _Banner(text: _error!, dark: true)),
                ),
              // The ability meter sits bottom right: orbs toward the next
              // Dash for the runner, the shared Surge cooldown for the chaser.
              Positioned(
                right: 16,
                bottom: 14,
                child: _AbilityMeter(snapshot: snap, iRun: _iRun),
              ),
            ],
          ),
        );
      },
    );
  }

  bool _open(MazeMap map, int cell, String dir) =>
      _neighbour(map, cell, dir) != null;

  int? _neighbour(MazeMap map, int cell, String dir) {
    final cols = map.cols;
    final col = cell % cols;
    final row = cell ~/ cols;
    final (dx, dy) = switch (dir) {
      'up' => (0, -1),
      'down' => (0, 1),
      'left' => (-1, 0),
      _ => (1, 0),
    };
    final nc = col + dx;
    final nr = row + dy;
    if (map.wall(nc, nr)) return null;
    return nr * cols + nc;
  }
}

/// One character predicted on this phone: the same grid rules the server
/// runs, so a swipe answers immediately instead of after a round trip.
class _Predicted {
  int cell;
  double frac;
  String? dir;
  String? wanted;

  /// What is left of the last correction, in cells, shrunk each frame so a
  /// server disagreement glides away instead of snapping.
  Offset offset = Offset.zero;

  _Predicted({required this.cell, required this.frac, this.dir, this.wanted})
    : offset = Offset.zero;

  /// Corrections fade rather than jump. A correction bigger than a couple of
  /// cells is dropped: at that point the server is simply right.
  void setOffset(Offset value) {
    offset = value.distance > 2.5 ? Offset.zero : value;
  }

  void glide(double dt) {
    if (offset == Offset.zero) return;
    final next = offset * (1 - (dt * 6).clamp(0.0, 1.0));
    offset = next.distance < 0.02 ? Offset.zero : next;
  }
}

class _Swipe {
  final int half;
  final Offset origin;
  Offset travel = Offset.zero;
  _Swipe({required this.half, required this.origin});
}

// ---------- the board ----------

class _MazeBoard extends StatelessWidget {
  final MazeMap map;
  final MazeSnapshot snapshot;
  final MazeSnapshot? previous;
  final DateTime previousAt;
  final DateTime snapshotAt;
  final Map<String, _Predicted> mine;
  final DateTime frame;
  final Color runnerColor;
  final Color Function(int) ghostColor;
  final String chaserName;
  final String runnerName;

  const _MazeBoard({
    required this.map,
    required this.snapshot,
    required this.previous,
    required this.previousAt,
    required this.snapshotAt,
    required this.mine,
    required this.frame,
    required this.runnerColor,
    required this.ghostColor,
    required this.chaserName,
    required this.runnerName,
  });

  /// Partner characters interpolate between the last two snapshots, drawn one
  /// snapshot interval behind the server so motion reads smoothly instead of
  /// stepping ten times a second. Never predicted: only what arrived.
  Offset? _partnerCell(String id) {
    final cur = snapshot.charOf(id);
    if (cur == null) return null;
    final prev = previous?.charOf(id);
    if (prev == null) return _cellOffset(cur.cell, cur.frac, cur.dir);
    final span = snapshotAt.difference(previousAt).inMilliseconds;
    if (span <= 0) return _cellOffset(cur.cell, cur.frac, cur.dir);
    // One snapshot of delay: at the moment this snapshot landed the previous
    // one is drawn, and it catches up as the next one is due.
    final lagged = frame.difference(previousAt).inMilliseconds - span;
    final t = (lagged / span).clamp(0.0, 1.0).toDouble();
    final a = _cellOffset(prev.cell, prev.frac, prev.dir);
    final b = _cellOffset(cur.cell, cur.frac, cur.dir);
    // A jump no character could have walked is a respawn: no glide across the
    // board for it.
    if ((a - b).distance > 2.5) return b;
    return Offset.lerp(a, b, t)!;
  }

  Offset _cellOffset(int cell, double frac, String? dir) =>
      mazeCellOffset(map.cols, cell, frac, dir);

  @override
  Widget build(BuildContext context) {
    final chars = <_DrawnChar>[];
    for (final ch in snapshot.chars) {
      final local = mine[ch.id];
      final pos = local != null
          ? _cellOffset(local.cell, local.frac, local.dir) + local.offset
          : (_partnerCell(ch.id) ?? _cellOffset(ch.cell, ch.frac, ch.dir));
      final ghostIndex = ch.id == 'ghost1' ? 0 : 1;
      chars.add(
        _DrawnChar(
          position: pos,
          runner: ch.id == 'runner',
          color: ch.id == 'runner' ? runnerColor : ghostColor(ghostIndex),
          name: ch.id == 'runner' ? runnerName : chaserName,
          scared: ch.state == 'vulnerable',
          stunned: ch.state == 'stunned',
          fast: ch.state == 'dashing' || ch.state == 'boosted',
        ),
      );
    }
    return CustomPaint(
      painter: _MazePainter(
        map: map,
        snapshot: snapshot,
        chars: chars,
        exitOpen: snapshot.exitOpen,
        cherry: snapshot.cherry,
      ),
      child: const SizedBox.expand(),
    );
  }
}

class _DrawnChar {
  final Offset position;
  final bool runner;
  final Color color;
  final String name;
  final bool scared;
  final bool stunned;
  final bool fast;
  const _DrawnChar({
    required this.position,
    required this.runner,
    required this.color,
    required this.name,
    this.scared = false,
    this.stunned = false,
    this.fast = false,
  });
}

class _MazePainter extends CustomPainter {
  final MazeMap map;
  final MazeSnapshot snapshot;
  final List<_DrawnChar> chars;
  final bool exitOpen;
  final String cherry;

  const _MazePainter({
    required this.map,
    required this.snapshot,
    required this.chars,
    required this.exitOpen,
    required this.cherry,
  });

  static const _red = Nest.red; // the cherry, and its timer bar

  @override
  void paint(Canvas canvas, Size size) {
    final cell = math.min(size.width / map.cols, size.height / map.rows);
    final boardW = cell * map.cols;
    final boardH = cell * map.rows;
    final origin = Offset(
      (size.width - boardW) / 2,
      (size.height - boardH) / 2,
    );
    Rect cellRect(int col, int row) => Rect.fromLTWH(
      origin.dx + col * cell,
      origin.dy + row * cell,
      cell,
      cell,
    );

    // The board itself: a dark panel with a heavy cobalt maze.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(origin.dx, origin.dy, boardW, boardH),
        Radius.circular(cell * 0.6),
      ),
      Paint()..color = const Color(0xFF07070A),
    );

    // Walls: chunky cobalt blocks with lighter tops, small gaps between
    // neighbours so the tiling reads as the design's blocks.
    final gap = cell * 0.055;
    final wallRadius = Radius.circular(cell * 0.22);
    for (var row = 0; row < map.rows; row++) {
      for (var col = 0; col < map.cols; col++) {
        if (!map.wall(col, row)) continue;
        final r = cellRect(col, row).deflate(gap);
        canvas.drawRRect(
          RRect.fromRectAndRadius(r, wallRadius),
          Paint()..color = Nest.cobaltDeep,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(r.left, r.top, r.width, r.height * 0.30),
            wallRadius,
          ),
          Paint()..color = Nest.cobalt.withValues(alpha: 0.92),
        );
      }
    }

    // Orbs left on the board, glowing citron.
    for (final index in snapshot.orbsLeft) {
      final col = index % map.cols;
      final row = index ~/ map.cols;
      final centre = cellRect(col, row).center;
      canvas.drawCircle(
        centre,
        cell * 0.30,
        Paint()..color = Nest.citron.withValues(alpha: 0.16),
      );
      canvas.drawCircle(centre, cell * 0.135, Paint()..color = Nest.citron);
    }

    // The exit: fixed, visible from the start, grey while locked and green
    // with an arrow the moment the fourteenth orb lands.
    final exitCell = _findCell('E');
    if (exitCell != null) {
      final r = cellRect(exitCell.$1, exitCell.$2).deflate(cell * 0.12);
      final colour = exitOpen ? Nest.green : Nest.n600;
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, Radius.circular(cell * 0.18)),
        Paint()..color = colour,
      );
      final arrow = Path()
        ..moveTo(r.center.dx - r.width * 0.16, r.center.dy)
        ..lineTo(r.center.dx, r.center.dy - r.height * 0.2)
        ..lineTo(r.center.dx + r.width * 0.16, r.center.dy)
        ..lineTo(r.center.dx, r.center.dy + r.height * 0.2)
        ..close();
      canvas.drawPath(arrow, Paint()..color = exitOpen ? Nest.n950 : Nest.n300);
    }

    // The contested cherry, at orb scale and only a little bigger.
    if (cherry == 'spawned') {
      final cherryCell = _findCell('C');
      if (cherryCell != null) {
        final centre = cellRect(cherryCell.$1, cherryCell.$2).center;
        canvas.drawCircle(
          centre,
          cell * 0.34,
          Paint()..color = _red.withValues(alpha: 0.18),
        );
        canvas.drawCircle(centre, cell * 0.19, Paint()..color = _red);
        canvas.drawCircle(
          centre + Offset(-cell * 0.05, -cell * 0.05),
          cell * 0.05,
          Paint()..color = Colors.white.withValues(alpha: 0.55),
        );
      }
    }

    // Characters, each with its own name above it. Never colour alone.
    for (final ch in chars) {
      final centre = Offset(
        origin.dx + (ch.position.dx + 0.5) * cell,
        origin.dy + (ch.position.dy + 0.5) * cell,
      );
      if (ch.fast) {
        canvas.drawCircle(
          centre,
          cell * 0.55,
          Paint()..color = ch.color.withValues(alpha: 0.22),
        );
      }
      if (ch.runner) {
        _runner(canvas, centre, cell, ch.color);
      } else {
        _ghost(canvas, centre, cell, ch.color, ch.scared, ch.stunned);
      }
      if (ch.stunned) {
        _stars(canvas, centre, cell);
      }
      _label(canvas, centre, cell, ch.name, ch.color);
    }
  }

  void _runner(Canvas canvas, Offset centre, double cell, Color colour) {
    // A round body with a small snout and eyes: no white outline, ever.
    final radius = cell * 0.34;
    final body = Rect.fromCircle(center: centre, radius: radius);
    canvas.drawOval(body, Paint()..color = colour);
    canvas.drawCircle(
      centre + Offset(radius * 0.42, -radius * 0.30),
      radius * 0.16,
      Paint()..color = Nest.n950,
    );
    canvas.drawCircle(
      centre + Offset(radius * 0.30, -radius * 0.30),
      radius * 0.16,
      Paint()..color = Nest.n950,
    );
  }

  void _ghost(
    Canvas canvas,
    Offset centre,
    double cell,
    Color colour,
    bool scared,
    bool stunned,
  ) {
    final r = cell * 0.34;
    final path = Path()
      ..moveTo(centre.dx - r, centre.dy + r * 0.55)
      ..lineTo(centre.dx - r, centre.dy - r * 0.15)
      ..arcToPoint(
        Offset(centre.dx + r, centre.dy - r * 0.15),
        radius: Radius.circular(r),
        clockwise: true,
      )
      ..lineTo(centre.dx + r, centre.dy + r * 0.55)
      ..lineTo(centre.dx + r * 0.55, centre.dy + r * 0.85)
      ..lineTo(centre.dx + r * 0.15, centre.dy + r * 0.55)
      ..lineTo(centre.dx - r * 0.25, centre.dy + r * 0.85)
      ..lineTo(centre.dx - r * 0.6, centre.dy + r * 0.55)
      ..close();
    canvas.drawPath(
      path,
      Paint()..color = stunned ? Color.lerp(colour, Nest.n950, 0.45)! : colour,
    );
    final eyeColour = scared ? Nest.n0 : Nest.n950;
    if (scared) {
      // Scared faces in power mode: wide eyes and a small mouth.
      for (final dx in [-0.42, 0.42]) {
        canvas.drawCircle(
          centre + Offset(r * dx, -r * 0.22),
          r * 0.19,
          Paint()..color = eyeColour,
        );
        canvas.drawCircle(
          centre + Offset(r * dx, -r * 0.22),
          r * 0.09,
          Paint()..color = Nest.cobaltDeep,
        );
      }
      final mouth = Path()
        ..moveTo(centre.dx - r * 0.3, centre.dy + r * 0.18)
        ..quadraticBezierTo(
          centre.dx,
          centre.dy + r * 0.02,
          centre.dx + r * 0.3,
          centre.dy + r * 0.18,
        );
      canvas.drawPath(
        mouth,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * 0.12
          ..color = eyeColour,
      );
    } else {
      for (final dx in [-0.38, 0.38]) {
        canvas.drawCircle(
          centre + Offset(r * dx, -r * 0.25),
          r * 0.2,
          Paint()..color = eyeColour,
        );
      }
    }
  }

  void _stars(Canvas canvas, Offset centre, double cell) {
    for (var i = 0; i < 3; i++) {
      final angle = i * 2.1;
      final at =
          centre + Offset(math.cos(angle), math.sin(angle)) * cell * 0.42;
      canvas.drawCircle(at, cell * 0.045, Paint()..color = Nest.citron);
    }
  }

  void _label(
    Canvas canvas,
    Offset centre,
    double cell,
    String name,
    Color colour,
  ) {
    final painter = TextPainter(
      text: TextSpan(
        text: name,
        style: Nest.ui(
          math.max(9, cell * 0.26),
          math.max(11, cell * 0.3),
          FontWeight.w700,
          color: Nest.n0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: cell * 3);
    final pad = cell * 0.08;
    final box = Rect.fromLTWH(
      centre.dx - painter.width / 2 - pad,
      centre.dy - cell * 0.62 - painter.height - pad * 0.6,
      painter.width + pad * 2,
      painter.height + pad * 1.2,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, Radius.circular(box.height / 2)),
      Paint()..color = Nest.n950.withValues(alpha: 0.82),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          box.left + box.width * 0.3,
          box.bottom - 1.5,
          box.width * 0.4,
          3,
        ),
        const Radius.circular(2),
      ),
      Paint()..color = colour,
    );
    painter.paint(canvas, Offset(box.left + pad, box.top + pad * 0.6));
  }

  /// The fixed cells are authored into the grid by the server, so the client
  /// finds them the same way it draws everything else.
  (int, int)? _findCell(String marker) {
    for (var row = 0; row < map.grid.length; row++) {
      final line = map.grid[row];
      final col = line.indexOf(marker);
      if (col >= 0) return (col, row);
    }
    return null;
  }

  @override
  bool shouldRepaint(_MazePainter old) => true;
}

// ---------- chrome ----------

class _Hud extends StatelessWidget {
  final MazeSnapshot snapshot;
  final bool iRun;
  final VoidCallback onMenu;
  final String partnerName;

  const _Hud({
    required this.snapshot,
    required this.iRun,
    required this.onMenu,
    required this.partnerName,
  });

  String get _clock {
    final secs = (snapshot.clockMs / 1000).ceil().clamp(0, 999).toInt();
    return formatClock(secs);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // The runner is always citron; the chaser is the viewer's partner in
    // tangerine when they run, or the viewer cobalt when they chase.
    final runnerName = iRun ? gamePlayerName(0) : partnerName;
    final chaserName = iRun ? partnerName : gamePlayerName(0);
    final chaserColor = iRun ? Nest.partnerB(context) : Nest.partnerA(context);
    // The row is width-limited on a phone held sideways, so the names take
    // what is left after the fixed pills rather than forcing an overflow.
    return Row(
      children: [
        Text(
          'Maze Chase',
          style: Nest.display(18, 22, FontWeight.w800, color: Nest.n0),
        ),
        const SizedBox(width: 10),
        Flexible(child: _chip(runnerName, Nest.citron, dark: true)),
        const SizedBox(width: 6),
        Flexible(child: _chip(chaserName, chaserColor, dark: iRun || isDark)),
        const Spacer(),
        _pill('R${snapshot.round}'),
        const SizedBox(width: 6),
        _pill(_clock, red: snapshot.clockMs < 15_000),
        const SizedBox(width: 6),
        _pill(snapshot.exitOpen ? 'OPEN' : 'LOCKED', green: snapshot.exitOpen),
        const SizedBox(width: 6),
        _pill('${snapshot.orbsBanked}/${snapshot.orbsToOpen}'),
        const Spacer(),
        if (snapshot.powerMs > 0) ...[
          _power(snapshot),
          const SizedBox(width: 8),
        ],
        Semantics(
          button: true,
          label: 'Game menu',
          child: GestureDetector(
            onTap: onMenu,
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: colors.background,
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: colors.border),
              ),
              child: Icon(Icons.more_horiz, size: 22, color: colors.foreground),
            ),
          ),
        ),
      ],
    );
  }

  Widget _power(MazeSnapshot snap) {
    final secs = (snap.powerMs / 1000).toStringAsFixed(1);
    final fraction = (snap.powerMs / 6000).clamp(0.0, 1.0).toDouble();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Nest.n950.withValues(alpha: 0.82),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Nest.red),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.circle, size: 10, color: Nest.red),
          const SizedBox(width: 6),
          Text(
            'Power mode $secs',
            style: Nest.ui(12, 15, FontWeight.w700, color: Nest.n0),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 54,
            height: 4,
            child: Stack(
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: Nest.n700,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                FractionallySizedBox(
                  widthFactor: fraction,
                  child: Container(
                    decoration: BoxDecoration(
                      color: Nest.red,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, Color colour, {required bool dark}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: colour,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Nest.ui(
          11,
          14,
          FontWeight.w700,
          color: dark ? Nest.n950 : Nest.n0,
        ),
      ),
    );
  }

  Widget _pill(String label, {bool green = false, bool red = false}) {
    final colour = green
        ? Nest.green
        : red
        ? Nest.red
        : Nest.n0.withValues(alpha: 0.10);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: colour,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Nest.n0.withValues(alpha: 0.12)),
      ),
      child: Text(
        label,
        style: Nest.ui(11, 14, FontWeight.w700, color: Nest.n0),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  final String text;
  final bool dark;
  const _Banner({required this.text, this.dark = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: dark ? Nest.n950.withValues(alpha: 0.9) : Nest.n0,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: Nest.ui(
          13,
          17,
          FontWeight.w700,
          color: dark ? Nest.n0 : Nest.n950,
        ),
      ),
    );
  }
}

/// The ability meter, bottom right on both screens. The runner sees orbs
/// toward the next Dash charge and a full citron READY state; the chaser
/// sees the shared Surge cooldown. No charge and no error either way.
class _AbilityMeter extends StatelessWidget {
  final MazeSnapshot snapshot;
  final bool iRun;
  const _AbilityMeter({required this.snapshot, required this.iRun});

  @override
  Widget build(BuildContext context) {
    if (iRun) {
      final ready = snapshot.dashCharges > 0;
      final toward = snapshot.dashToward.clamp(0, 5).toInt();
      final fraction = ready ? 1.0 : toward / 5;
      return _ring(
        fraction: fraction,
        filled: ready,
        label: ready ? 'DOUBLE TAP TO DASH' : 'Dash $toward/5',
        caption: 'DASH',
      );
    }
    // One cooldown shared by both ghosts.
    final cooling = snapshot.surgeReadyMs > 0;
    final fraction = cooling
        ? 1.0 - (snapshot.surgeReadyMs / 12000).clamp(0.0, 1.0).toDouble()
        : 1.0;
    final label = cooling
        ? 'Surge ${(snapshot.surgeReadyMs / 1000).ceil()}s'
        : 'SURGE READY';
    return _ring(
      fraction: fraction,
      filled: !cooling,
      label: label,
      caption: 'SURGE',
    );
  }

  Widget _ring({
    required double fraction,
    required bool filled,
    required String label,
    required String caption,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            color: filled ? Nest.citron : Nest.n950.withValues(alpha: 0.86),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: Nest.n0.withValues(alpha: 0.14)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CircularProgressIndicator(
                      value: fraction,
                      strokeWidth: 3,
                      backgroundColor: filled
                          ? Nest.n950.withValues(alpha: 0.25)
                          : Nest.n700,
                      valueColor: AlwaysStoppedAnimation(
                        filled ? Nest.n950 : Nest.citron,
                      ),
                    ),
                    Icon(
                      filled ? Icons.bolt : Icons.circle,
                      size: 9,
                      color: filled ? Nest.n950 : Nest.citron,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: Nest.ui(
                  11,
                  14,
                  FontWeight.w700,
                  color: filled ? Nest.n950 : Nest.n0,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 3),
        Text(caption, style: Nest.ui(9, 12, FontWeight.w700, color: Nest.n500)),
      ],
    );
  }
}

/// The pre-round countdown: the one place the two-thumb halves are taught,
/// alongside How to play. The maze itself stays clean.
class _Countdown extends StatelessWidget {
  final MazeSnapshot snapshot;
  final bool iRun;
  const _Countdown({required this.snapshot, required this.iRun});

  @override
  Widget build(BuildContext context) {
    final secs = (snapshot.countdownMs / 1000).ceil().clamp(1, 3).toInt();
    final ready = snapshot.phase == 'lobby';
    return Container(
      color: Nest.n950.withValues(alpha: 0.72),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            ready ? 'You and ${gamePlayerName(1)} join to start.' : '$secs',
            style: Nest.display(64, 66, FontWeight.w800, color: Nest.n0),
          ),
          const SizedBox(height: 8),
          Text(
            iRun
                ? 'Swipe anywhere to steer. Double tap to Dash.'
                : 'Left thumb steers ghost one. Right thumb steers ghost two.',
            textAlign: TextAlign.center,
            style: Nest.ui(14, 19, FontWeight.w600, color: Nest.n300),
          ),
          if (!ready) ...[
            const SizedBox(height: 4),
            Text(
              iRun ? 'Collect the orbs.' : 'Catch the runner.',
              style: Nest.ui(13, 18, FontWeight.w500, color: Nest.n500),
            ),
          ],
        ],
      ),
    );
  }
}

/// The round result: winner, capture or escape time, orbs banked, cherries
/// and ghosts eaten, exactly the facts the server recorded.
class _RoundCard extends StatelessWidget {
  final MazeSnapshot snapshot;
  final String mapName;
  final int mySlot;
  final String chaserName;
  const _RoundCard({
    required this.snapshot,
    required this.mapName,
    required this.mySlot,
    required this.chaserName,
  });

  @override
  Widget build(BuildContext context) {
    final result = snapshot.result;
    final reason = result?['reason'] as String? ?? 'time';
    final chaserWon = (result?['winner_role'] as String?) == 'chaser';
    final secs = ((result?['time_ms'] as num?)?.toInt() ?? 0) ~/ 1000;
    final orbs =
        (result?['orbs_banked'] as num?)?.toInt() ?? snapshot.orbsBanked;
    final wins = snapshot.wins;
    final myWins = mySlot < wins.length ? wins[mySlot] : 0;
    final theirWins = (1 - mySlot) < wins.length ? wins[1 - mySlot] : 0;
    final headline = switch (reason) {
      'capture' => 'Chasers take round ${snapshot.round}.',
      'escape' => 'Runner escapes round ${snapshot.round}.',
      _ => 'Runner survives round ${snapshot.round}.',
    };
    return Container(
      color: Nest.n950.withValues(alpha: 0.62),
      alignment: Alignment.center,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 560),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Nest.n0,
          borderRadius: BorderRadius.circular(30),
        ),
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Round ${snapshot.round}, $mapName',
                    style: Nest.ui(11, 14, FontWeight.w700, color: Nest.n500),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    headline,
                    style: Nest.display(
                      26,
                      30,
                      FontWeight.w800,
                      color: Nest.n950,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      _stat(
                        formatClock(secs),
                        chaserWon ? 'Capture time' : 'Escape time',
                      ),
                      const SizedBox(width: 18),
                      _stat('$orbs/${snapshot.orbsToOpen}', 'Orbs banked'),
                      const SizedBox(width: 18),
                      _stat('$myWins–$theirWins', 'Rounds'),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    snapshot.round < 2
                        ? 'Round ${snapshot.round + 1} starts in a moment, roles swapped.'
                        : 'Match result comes next.',
                    style: Nest.ui(12, 16, FontWeight.w600, color: Nest.n600),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              flex: 2,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Nest.n950,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Round ${snapshot.round} note',
                      style: Nest.ui(10, 13, FontWeight.w700, color: Nest.n500),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      chaserWon
                          ? '$chaserName closed both sides of the maze.'
                          : 'Orbs routing, then the door.',
                      style: Nest.ui(14, 18, FontWeight.w700, color: Nest.n0),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      chaserWon
                          ? 'Two ghosts, both thumbs. A queued turn at the corner is what made the catch.'
                          : 'Fourteen orbs, then the exit. Anything less and the clock is the only friend.',
                      style: Nest.ui(11, 15, FontWeight.w500, color: Nest.n300),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String value, String label) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(value, style: Nest.ui(16, 20, FontWeight.w700, color: Nest.n950)),
      Text(label, style: Nest.ui(10, 13, FontWeight.w500, color: Nest.n500)),
    ],
  );
}

class _MatchResult extends StatelessWidget {
  final MazeSnapshot snapshot;
  final int mySlot;
  final VoidCallback onRematch;
  final VoidCallback onBack;
  const _MatchResult({
    required this.snapshot,
    required this.mySlot,
    required this.onRematch,
    required this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    final wins = snapshot.wins;
    final myWins = mySlot < wins.length ? wins[mySlot] : 0;
    final theirWins = (1 - mySlot) < wins.length ? wins[1 - mySlot] : 0;
    final iWon = myWins > theirWins;
    final draw = myWins == theirWins;
    final headline = draw
        ? 'A draw. Rematch?'
        : iWon
        ? 'You take the match.'
        : '${gamePlayerName(1)} takes the match.';
    return Container(
      color: Nest.n950,
      alignment: Alignment.center,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 620),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: Nest.n0,
          borderRadius: BorderRadius.circular(30),
        ),
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'MATCH OVER',
                    style: Nest.ui(11, 14, FontWeight.w700, color: Nest.n500),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    headline,
                    style: Nest.display(
                      28,
                      32,
                      FontWeight.w800,
                      color: Nest.n950,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Rounds $myWins–$theirWins. '
                    'Ties go to orbs banked as runner, then the faster capture.',
                    style: Nest.ui(12, 17, FontWeight.w500, color: Nest.n500),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      GestureDetector(
                        onTap: onRematch,
                        child: _button('Rematch', filled: true),
                      ),
                      const SizedBox(width: 10),
                      GestureDetector(
                        onTap: onBack,
                        child: _button('Back to Games'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 20),
            Expanded(
              flex: 2,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Nest.n950,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'A live match leaves no turn log to chase. The rounds you '
                  'just played are the record, and a new match is a fresh '
                  'maze.',
                  style: Nest.ui(12, 16, FontWeight.w500, color: Nest.n300),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _button(String label, {bool filled = false}) => Container(
    constraints: const BoxConstraints(minHeight: 48),
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    decoration: BoxDecoration(
      color: filled ? Nest.n950 : Nest.n100,
      borderRadius: BorderRadius.circular(999),
    ),
    alignment: Alignment.center,
    child: Text(
      label,
      style: Nest.ui(
        14,
        18,
        FontWeight.w700,
        color: filled ? Nest.n0 : Nest.n950,
      ),
    ),
  );
}

/// Setup, before there is a match: the map, the role, and the invite.
class _Setup extends StatelessWidget {
  final String? error;
  final String chosenMap;
  final String chosenRole;
  final bool busy;
  final void Function(String) onMap;
  final void Function(String) onRole;
  final VoidCallback onInvite;
  final VoidCallback onBack;

  const _Setup({
    required this.error,
    required this.chosenMap,
    required this.chosenRole,
    required this.busy,
    required this.onMap,
    required this.onRole,
    required this.onInvite,
    required this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 720),
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: Nest.n0,
            borderRadius: BorderRadius.circular(28),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    'Maze Chase',
                    style: Nest.display(
                      24,
                      28,
                      FontWeight.w800,
                      color: Nest.n950,
                    ),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: onBack,
                    child: Text(
                      'Games',
                      style: Nest.ui(13, 17, FontWeight.w700, color: Nest.n500),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Two rounds on one map, roles swap. The runner collects orbs '
                'to open the exit; the chasers have two ghosts and both thumbs.',
                style: Nest.ui(13, 18, FontWeight.w500, color: Nest.n600),
              ),
              const SizedBox(height: 18),
              Text(
                'MAP',
                style: Nest.ui(11, 14, FontWeight.w700, color: Nest.n500),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (id, name, note) in _mapChoices)
                    GestureDetector(
                      onTap: () => onMap(id),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 48),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: chosenMap == id ? Nest.n950 : Nest.n100,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              style: Nest.ui(
                                14,
                                18,
                                FontWeight.w700,
                                color: chosenMap == id ? Nest.n0 : Nest.n950,
                              ),
                            ),
                            Text(
                              note,
                              style: Nest.ui(
                                10,
                                13,
                                FontWeight.w500,
                                color: chosenMap == id ? Nest.n400 : Nest.n500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              Text(
                'YOUR ROLE IN ROUND ONE',
                style: Nest.ui(11, 14, FontWeight.w700, color: Nest.n500),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final (role, label, note) in [
                    ('chaser', 'Chase', 'Two ghosts, both thumbs'),
                    ('runner', 'Run', 'One character, collect orbs'),
                  ]) ...[
                    if (role == 'runner') const SizedBox(width: 8),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => onRole(role),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: chosenRole == role ? Nest.n950 : Nest.n100,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                label,
                                style: Nest.ui(
                                  14,
                                  18,
                                  FontWeight.w700,
                                  color: chosenRole == role
                                      ? Nest.n0
                                      : Nest.n950,
                                ),
                              ),
                              Text(
                                note,
                                style: Nest.ui(
                                  10,
                                  13,
                                  FontWeight.w500,
                                  color: chosenRole == role
                                      ? Nest.n400
                                      : Nest.n500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 18),
              if (error != null) ...[
                Text(
                  error!,
                  style: Nest.ui(12, 16, FontWeight.w600, color: Nest.red),
                ),
                const SizedBox(height: 8),
              ],
              GestureDetector(
                onTap: busy ? null : onInvite,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 50),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  decoration: BoxDecoration(
                    color: busy ? Nest.n400 : Nest.n950,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    busy
                        ? 'Inviting…'
                        : 'Invite ${gamePlayerName(1)} to run this maze',
                    style: Nest.ui(14, 18, FontWeight.w700, color: Nest.n0),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Maze Chase plays in landscape, fullscreen.',
                style: Nest.ui(11, 15, FontWeight.w500, color: Nest.n500),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Lobby extends StatelessWidget {
  final String mapName;
  final String role;
  final VoidCallback onCancel;
  const _Lobby({
    required this.mapName,
    required this.role,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Maze Chase',
            style: Nest.display(26, 30, FontWeight.w800, color: Nest.n0),
          ),
          const SizedBox(height: 6),
          Text(
            'You ${role == 'chaser' ? 'chase' : 'run'} in round one on '
            '$mapName.',
            style: Nest.ui(13, 18, FontWeight.w500, color: Nest.n300),
          ),
          const SizedBox(height: 16),
          Text(
            'Waiting for ${gamePlayerName(1)} to accept…',
            style: Nest.ui(15, 20, FontWeight.w600, color: Nest.n0),
          ),
          const SizedBox(height: 20),
          GestureDetector(
            onTap: onCancel,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              decoration: BoxDecoration(
                color: Nest.n0,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                'Cancel invite',
                style: Nest.ui(14, 18, FontWeight.w700, color: Nest.n950),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
