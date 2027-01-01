import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api_client.dart';

/// One game played from two phones: the server owns the board state, whose
/// turn it is and the version a turn must name. A board holds one link,
/// sends each turn with the whole new state, and redraws from [state] when
/// the partner's turn lands.
/// shortcut: no offline queue, a turn needs both phones reachable. The push
/// wakes a closed app; this socket catches up an app that is open.
class GameLink extends ChangeNotifier {
  GameLink._(
    this.id,
    this.kind,
    this.isHost,
    this._status,
    this._myTurn,
    this._version,
    this._state, {
    required this._isDraw,
    required this._iWon,
    this._privateSecret,
  }) {
    _open.add(this);
    _listen();
  }

  static final Set<GameLink> _open = {};

  /// True while a board for game [id] is on screen on this phone.
  static bool isOpen(String id) => _open.any((l) => l.id == id && !l._closed);

  /// Hosts a new game with [state] and invites the partner.
  static Future<GameLink> host(
    String kind,
    Map<String, dynamic> state, {
    String firstTurn = 'me',
    Map<String, dynamic>? secret,
  }) async {
    final g = await api.gameCreate(
      kind,
      state,
      firstTurn: firstTurn,
      secret: secret,
    );
    return _wrap(g, host: true);
  }

  /// Accepts the partner's invite and loads the board.
  static Future<GameLink> join(String id) async =>
      _wrap(await api.gameAccept(id));

  /// Reopens an active game this phone was already in.
  static Future<GameLink> open(String id) async => _wrap(await api.gameGet(id));

  static GameLink _wrap(GameInfo g, {bool? host}) => GameLink._(
    g.id,
    g.kind,
    host ?? g.mine,
    g.status,
    g.myTurn,
    g.version,
    g.state,
    isDraw: g.isDraw,
    iWon: g.iWon,
    privateSecret: g.privateSecret,
  );

  /// Closes every link (sign-out, unlink): the socket is released and the
  /// timers stop, so nothing of the house keeps running.
  static void closeAll() {
    for (final link in [..._open]) {
      link.close();
    }
  }

  /// The server's game id; it changes on a rematch.
  String id;

  /// The server's kind (GAME_KINDS in server/src/house.rs).
  final String kind;

  /// True when this phone made the game: it is index 0 in the board state.
  final bool isHost;

  String _status;
  bool _myTurn;
  int _version;
  Map<String, dynamic> _state;
  bool _isDraw;
  bool _iWon;
  Map<String, dynamic>? _privateSecret;

  /// The move log as lines ("You dropped in column 4"), oldest first.
  final List<String> recent = [];

  String? error;

  /// Set by a board played live on both phones: the partner's payloads for
  /// this game arrive here, and [sendLive] pushes one of ours. Both ride
  /// the socket relay, which the server never stores.
  void Function(Map<String, dynamic> live)? onLive;

  int _seq = 0; // last turn this phone has logged
  bool _syncing = false;
  bool _closed = false;
  Future<void> _stateQueue = Future.value();
  StreamSubscription<Map<String, dynamic>>? _ws;
  Timer? _poll;

  /// A turn shown from the mover's socket preview before the server's
  /// copy arrived; the next sync reads the move log for it.
  bool _logBehind = false;

  String get status => _status;
  bool get myTurn => _myTurn && _status == 'active';
  int get version => _version;
  Map<String, dynamic> get state => _state;
  Map<String, dynamic>? get privateSecret => _privateSecret;
  bool get isDraw => _isDraw;
  bool get iWon => _iWon;

  bool get invited => _status == 'invited';
  bool get active => _status == 'active';
  bool get over =>
      _status == 'finished' || _status == 'declined' || _status == 'cancelled';

  void _adopt(GameInfo g) {
    _status = g.status;
    _myTurn = g.myTurn;
    _version = g.version;
    _state = g.state;
    _privateSecret = g.privateSecret;
    _isDraw = g.isDraw;
    _iWon = g.iWon;
    error = null;
    notifyListeners();
  }

  void _listen() {
    _ws = api.wsEvents().listen((msg) {
      // A reconnect may have missed a turn: read the board again.
      if (msg['type'] == 'connected') {
        unawaited(sync());
        return;
      }
      if (msg['type'] != 'game') return;
      final payload = msg['payload'] as Map<String, dynamic>? ?? const {};
      if (payload['game_id'] != id) return;
      // A live board keeps its sim out of [state]; its payloads go straight
      // to the board instead of an HTTP sync that would fight the frames.
      final live = payload['live'];
      if (live is Map<String, dynamic>) {
        // A board reads the partner's frame as data; one it cannot read
        // is dropped rather than taking the socket listener down.
        try {
          onLive?.call(live);
        } catch (e) {
          debugPrint('live frame dropped: $e');
        }
        return;
      }
      final commit = payload['commit'];
      if (commit is Map<String, dynamic>) {
        _applyCommit(commit);
        return;
      }
      unawaited(sync());
    });

    // The socket covers an open app; this catches anything it missed while
    // the phone slept, and idles once the game is mine or over.
    _poll = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!_closed && !over && !myTurn) unawaited(sync());
    });
    unawaited(_pullTurns());
  }

  /// Relays one live-board payload to the partner over the socket.
  void sendLive(Map<String, dynamic> live) =>
      api.wsSend('game', {'game_id': id, 'live': live});

  /// Sends one turn: [text] for the move log and [next], the whole board
  /// after the move. Returns true when the partner has it; a conflict (the
  /// board already moved on) re-syncs instead of failing. Guess Who's
  /// elimination is bookkeeping, legal on either turn, so [bookkeeping]
  /// lifts the my-turn guard for it; the server is the judge either way.
  Future<bool> move(
    String text,
    Map<String, dynamic> next, {
    Map<String, dynamic>? action,
    bool bookkeeping = false,
    String nextTurn = 'partner',
  }) async {
    if (!myTurn && !bookkeeping) return false;
    final optimistic = action == null && !bookkeeping;
    if (optimistic) {
      _myTurn = false;
      _state = next;
      notifyListeners();
    }
    try {
      final res = await api.gameTurn(
        id,
        action ?? {'text': text},
        next,
        _version,
        nextTurn: nextTurn,
      );
      _seq = res.seq;
      if (!bookkeeping) recent.add(text);
      _adopt(res.game);
      // The partner's board takes over only after the server accepted the
      // turn, so a failed or raced move is never shown as real.
      if (optimistic) {
        api.wsSend('game', {
          'game_id': id,
          'commit': {'state': res.game.state, 'version': res.game.version},
        });
      }
      return true;
    } on ApiException catch (e) {
      if (e.code == 'version_conflict' || e.code == 'not_your_turn') {
        await sync();
        return false;
      }
      error = e.message;
      notifyListeners();
      await sync();
      return false;
    }
  }

  /// Saves board state without changing whose turn it is. For co-op
  /// boards: a Charades round, a Word Connect bonus word, a Shikaku lift.
  /// Saves are queued, so two quick ones cannot conflict with each
  /// other, and a conflict re-syncs instead of overwriting a newer board.
  Future<bool> saveState(Map<String, dynamic> next) {
    final result = _stateQueue.then((_) => _saveState(next));
    _stateQueue = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<bool> _saveState(Map<String, dynamic> next) async {
    if (!active || id.isEmpty) return false;
    try {
      final g = await api.gameState(id, next, _version);
      _adopt(g);
      return true;
    } on ApiException catch (e) {
      if (e.code == 'version_conflict') {
        await sync();
        return false;
      }
      // Saving side state must not replace a playable board with an
      // error; the next save or turn catches it up.
      return false;
    }
  }

  /// Locks the private setup once; the server starts play when both partners
  /// have locked and gives the second locker the first turn.
  Future<bool> lockSecret(Map<String, dynamic> secret) async {
    try {
      _adopt(await api.gameLockSecret(id, secret));
      return true;
    } on ApiException catch (e) {
      error = e.message;
      notifyListeners();
      return false;
    }
  }

  /// Finishes the game: 'me', 'partner' or 'draw'. The server pays the
  /// arcade reward when the game met its thresholds.
  Future<void> finish(String winner, Map<String, dynamic> state) =>
      _act(() => api.gameFinish(id, winner, state: state));

  Future<void> resign() => _act(() => api.gameResign(id));

  /// The recipient turns the invite down.
  Future<void> decline() => _act(() => api.gameDecline(id));

  /// The sender takes the invite back before it is accepted.
  Future<void> cancel() => _act(() => api.gameCancel(id));

  Future<void> _act(Future<GameInfo> Function() call) async {
    try {
      _adopt(await call());
    } on ApiException catch (e) {
      if (e.code != 'invalid_state') {
        error = e.message;
        notifyListeners();
      }
      await sync();
    }
  }

  /// A fresh board from the same two phones: a new invite, so the partner
  /// accepts it from Games. This link follows the new game.
  Future<void> rematch(
    Map<String, dynamic> state, {
    String firstTurn = 'me',
    Map<String, dynamic>? secret,
  }) async {
    final g = await api.gameCreate(
      kind,
      state,
      firstTurn: firstTurn,
      secret: secret,
    );
    id = g.id;
    _seq = 0;
    recent.clear();
    _adopt(g);
  }

  /// The partner's turn as previewed on the socket. Only a preview that
  /// follows the version this phone holds is taken; anything else waits
  /// for the server's copy.
  void _applyCommit(Map<String, dynamic> commit) {
    final next = commit['state'];
    final version = (commit['version'] as num?)?.toInt();
    if (next is! Map<String, dynamic> || version != _version + 1) {
      unawaited(sync());
      return;
    }
    if (_closed || over || _myTurn) return;
    _state = next;
    _version = version!;
    _myTurn = true;
    _logBehind = true;
    notifyListeners();
  }

  /// Re-reads the game and catches up the move log. The socket and the poll
  /// timer call this; a sync that finds nothing new changes nothing.
  Future<void> sync() async {
    if (_syncing || _closed || over) return;
    _syncing = true;
    try {
      final g = await api.gameGet(id);
      final moved =
          g.version != _version || g.status != _status || g.myTurn != _myTurn;
      if (moved) _adopt(g);
      if (moved || _logBehind) {
        _logBehind = false;
        await _pullTurns();
      }
    } on ApiException catch (e) {
      if (e.code != 'offline') {
        error = e.message;
        notifyListeners();
      }
    } finally {
      _syncing = false;
    }
  }

  /// Logs the turns after the last one seen as lines.
  Future<void> _pullTurns() async {
    try {
      final turns = await api.gameTurns(id, afterSeq: _seq);
      if (turns.isEmpty) return;
      for (final turn in turns) {
        _seq = turn.seq;
        final text = turn.move['text'];
        if (text is String && text.isNotEmpty) recent.add(text);
      }
      notifyListeners();
    } on ApiException {
      // The next sync catches up.
    }
  }

  /// Leaves the game screen: the socket is released and the timers stop.
  void close() {
    if (_closed) return;
    _closed = true;
    onLive = null;
    _open.remove(this);
    _poll?.cancel();
    _poll = null;
    _ws?.cancel();
    _ws = null;
    api.releaseWs();
  }

  @override
  void dispose() {
    close();
    super.dispose();
  }
}
