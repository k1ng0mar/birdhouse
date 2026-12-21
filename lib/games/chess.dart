/// Chess, turn-based, no clock. Rules and legality come from dartchess, the board widget from chessground, themed to Nest black and white.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../feel.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

class ChessPage extends StatefulWidget {
  const ChessPage({super.key, this.link});

  /// Set when the board opens on an invite or a game already under way;
  /// a fresh board hosts its own as it opens.
  final GameLink? link;

  @override
  State<ChessPage> createState() => _ChessState();
}

class _ChessState extends State<ChessPage> {
  static const _kind = 'chess';
  dc.Position _position = dc.Chess.initial;
  late final cg.ChessboardController _controller;
  dc.Move? _lastMove;
  dc.Side _orientation = dc.Side.white;
  int _plies = 0;
  int? _winner; // player index, null while playing or drawn
  bool _draw = false;
  String? _endNote;
  int? _drawOfferedBy;
  GameLink? _link;
  GameTally? _tally;
  bool _hostFailed = false;

  /// True while this phone's next move carries a draw offer. In chess a
  /// draw is offered with a move, so the offer never costs a turn.
  bool _offering = false;

  /// The square this phone's finger lifted a piece from, and the square
  /// it is over now: streamed so the partner watches the piece move.
  dc.Square? _liftFrom;
  dc.Square? _liftOver;

  /// The same pair from the partner's stream, drawn as a ring and arrow.
  dc.Square? _partnerFrom;
  dc.Square? _partnerOver;
  DateTime _liveAt = DateTime(0);
  Timer? _liveTrail;
  DateTime _tickAt = DateTime(0);

  bool get _over => _winner != null || _draw;

  /// White is the host, gamePlayerName(0) on the host's phone.
  bool get _whiteIsMe => _link == null || _link!.isHost;
  dc.Side get _mySide => _whiteIsMe ? dc.Side.white : dc.Side.black;

  int get _turn {
    final white = _position.turn == dc.Side.white;
    return white == _whiteIsMe ? 0 : 1;
  }

  int get _moveNumber => _plies ~/ 2 + 1;
  bool get _canMove => _link?.myTurn == true && !_over && _turn == 0;

  // Nest monochrome board. Invert glyphs on pure
  // black squares, but piece images would vanish there, so the dark
  // square is Nest grey and both armies stay readable.
  static const _scheme = cg.ChessboardColorScheme(
    lightSquare: Nest.n50,
    darkSquare: Nest.n300,
    background: cg.SolidColorChessboardBackground(
      lightSquare: Nest.n50,
      darkSquare: Nest.n300,
    ),
    whiteCoordBackground: cg.SolidColorChessboardBackground(
      lightSquare: Nest.n50,
      darkSquare: Nest.n300,
      coordinates: true,
    ),
    blackCoordBackground: cg.SolidColorChessboardBackground(
      lightSquare: Nest.n50,
      darkSquare: Nest.n300,
      coordinates: true,
      orientation: dc.Side.black,
    ),
    lastMove: cg.HighlightDetails(solidColor: Color(0x552F55F5)),
    selected: cg.HighlightDetails(solidColor: Color(0x55FF6A2B)),
    validMoves: Color(0x40161619),
    validPremoves: Color(0x402F55F5),
  );

  @override
  void initState() {
    super.initState();
    _link = widget.link;
    _controller = cg.ChessboardController(game: _gameData());
    _bind();
    unawaited(_loadTally());
  }

  @override
  void didUpdateWidget(ChessPage old) {
    super.didUpdateWidget(old);
    if (old.link != widget.link) {
      _unbind();
      _link = widget.link;
      _bind();
    }
  }

  @override
  void dispose() {
    _liveTrail?.cancel();
    _unbind();
    _link?.close();
    _controller.dispose();
    super.dispose();
  }

  void _bind() {
    final link = _link;
    if (link == null) return;
    _load();
    // The partner took Black, so their board starts on their side.
    _orientation = _mySide;
    link.addListener(_onLink);
    link.onLive = _onPartnerLive;
  }

  void _unbind() {
    _link?.removeListener(_onLink);
    _link?.onLive = null;
  }

  void _onLink() {
    if (!mounted) return;
    final before = _position;
    final plies = _plies;
    final wasOver = _over;
    setState(_load);
    // The partner's move lands here with the sound it made on their phone;
    // the shell's chime carries the buzz.
    final move = _lastMove;
    if (_plies == plies + 1 && move != null) {
      try {
        final (_, san) = before.makeSan(move);
        _cueMove(san, haptic: false);
      } catch (_) {
        // A move this board cannot replay is drawn without a sound.
      }
    }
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

  /// The sound a move makes, read from its notation: check, a capture, a
  /// castle, a promotion, or a piece set down.
  void _cueMove(String san, {bool haptic = true}) {
    if (san.contains('+') || san.contains('#')) {
      Feel.play(Sfx.question, haptic: haptic, buzzAs: Buzz.double);
    } else if (san.contains('=')) {
      Feel.play(Sfx.chime, haptic: haptic);
    } else if (san.contains('x')) {
      Feel.play(Sfx.hit, haptic: haptic);
    } else if (san.startsWith('O-O')) {
      Feel.play(Sfx.swap, haptic: haptic, buzzAs: Buzz.click);
    } else {
      Feel.play(Sfx.place, haptic: haptic, buzzAs: Buzz.click);
    }
  }

  // --- live: the piece the mover has lifted, and where it is heading ---

  void _onPartnerLive(Map<String, dynamic> live) {
    final link = _link;
    if (!mounted || link == null || link.myTurn || _over) return;
    dc.Square? square(Object? raw) =>
        raw is String ? dc.Square.parse(raw) : null;
    var from = square(live['from']);
    var over = square(live['to']);
    // Read as data: only a piece of the partner's own colour can be lifted.
    final piece = from == null ? null : _position.board.pieceAt(from);
    if (piece == null || piece.color == _mySide) {
      from = null;
      over = null;
    }
    if (from == _partnerFrom && over == _partnerOver) return;
    setState(() {
      _partnerFrom = from;
      _partnerOver = over;
    });
  }

  void _streamLift() {
    final link = _link;
    if (link == null || !link.myTurn) return;
    _liveTrail?.cancel();
    void send() {
      final l = _link;
      if (!mounted || l == null || !l.myTurn) return;
      _liveAt = DateTime.now();
      l.sendLive({'from': _liftFrom?.name, 'to': _liftOver?.name});
    }

    final wait =
        const Duration(milliseconds: 100) - DateTime.now().difference(_liveAt);
    if (wait <= Duration.zero) {
      send();
    } else {
      _liveTrail = Timer(wait, send);
    }
  }

  /// The square under [local] on a board [size] wide, as this phone sees it.
  dc.Square? _squareAt(Offset local, double size) {
    final step = size / 8;
    final x = (local.dx / step).floor();
    final y = (local.dy / step).floor();
    if (x < 0 || x > 7 || y < 0 || y > 7) return null;
    final white = _orientation == dc.Side.white;
    final file = white ? x : 7 - x;
    final rank = white ? 7 - y : y;
    return dc.Square(file + rank * 8);
  }

  void _pointerDown(Offset local, double size) {
    if (!_canMove) return;
    final square = _squareAt(local, size);
    final piece = square == null ? null : _position.board.pieceAt(square);
    if (piece == null || piece.color != _mySide) {
      // A tap on an empty square or a capture keeps the lifted piece in
      // view until the move lands.
      if (_liftFrom != null && square != null && square != _liftOver) {
        _liftOver = square;
        _streamLift();
      }
      return;
    }
    _liftFrom = square;
    _liftOver = null;
    Feel.buzz(Buzz.tick);
    _streamLift();
  }

  void _pointerMove(Offset local, double size) {
    if (!_canMove || _liftFrom == null) return;
    final square = _squareAt(local, size);
    if (square == _liftOver || square == _liftFrom) return;
    _liftOver = square;
    // A tick for each new square, never more than one per 60ms.
    final now = DateTime.now();
    if (now.difference(_tickAt) > const Duration(milliseconds: 60)) {
      _tickAt = now;
      Feel.buzz(Buzz.tick);
    }
    _streamLift();
  }

  void _clearLift({bool stream = true}) {
    if (_liftFrom == null && _liftOver == null) return;
    _liftFrom = null;
    _liftOver = null;
    if (stream) _streamLift();
  }

  cg.GameData _gameData() {
    return cg.GameData(
      fen: _position.fen,
      lastMove: _lastMove,
      // Only this phone's own pieces, and only on its turn.
      playerSide: !_canMove
          ? cg.PlayerSide.none
          : _mySide == dc.Side.white
          ? cg.PlayerSide.white
          : cg.PlayerSide.black,
      validMoves: dc.makeLegalMoves(_position),
      sideToMove: _position.turn,
      kingSquareInCheck: _position.isCheck
          ? _position.board.kingOf(_position.turn)
          : null,
    );
  }

  // --- linked game: the server's state, the host's 0 ---

  /// Parses a FEN without the legality check: the board keeps positions
  /// it played even when an older build left one it would not start from.
  dc.Position _positionFrom(String fen) {
    final setup = dc.Setup.parseFen(fen);
    return dc.Chess(
      board: setup.board,
      pockets: setup.pockets,
      turn: setup.turn,
      castles: dc.Castles.fromSetup(setup),
      epSquare: setup.epSquare,
      halfmoves: setup.halfmoves,
      fullmoves: setup.fullmoves,
    );
  }

  Map<String, dynamic> _wire() {
    final flip = _link != null && !_link!.isHost;
    int f(int p) => flip ? 1 - p : p;
    return {
      'fen': _position.fen,
      'lastMove': _lastMove?.uci,
      'plies': _plies,
      'winner': _winner == null ? null : f(_winner!),
      'draw': _draw,
      'endNote': _endNote,
      'drawOfferedBy': _drawOfferedBy == null ? null : f(_drawOfferedBy!),
    };
  }

  /// Redraws from the server's state, in this phone's colours.
  void _load() {
    final link = _link;
    if (link == null) return;
    final flip = !link.isHost;
    int f(int p) => flip ? 1 - p : p;
    final s = link.state;
    final fen = s['fen'];
    if (fen is String) {
      try {
        _position = _positionFrom(fen);
      } catch (_) {
        // A state this board cannot draw keeps the local position.
        return;
      }
    }
    final lm = s['lastMove'];
    try {
      _lastMove = lm is String && lm.length >= 4 && lm.length <= 5
          ? dc.Move.parse(lm)
          : null;
    } catch (_) {
      _lastMove = null;
    }
    _plies = ((s['plies'] as num?)?.toInt() ?? 0).clamp(0, 10000);
    final w = s['winner'];
    _winner = w is num && (w == 0 || w == 1) ? f(w.toInt()) : null;
    _draw = s['draw'] == true;
    final note = s['endNote'];
    _endNote = note is String && note.length <= 80 ? note : null;
    final offer = s['drawOfferedBy'];
    _drawOfferedBy = offer is num && (offer == 0 || offer == 1)
        ? f(offer.toInt())
        : null;
    _partnerFrom = null;
    _partnerOver = null;
    if (!link.myTurn) {
      _offering = false;
      _clearLift(stream: false);
    }
    // A resignation ends the game with no winner in the state.
    if (link.status == 'finished' && _winner == null && !_draw) {
      if (link.isDraw) {
        _draw = true;
      } else {
        _winner = link.iWon ? 0 : 1;
        _endNote ??= '${gamePlayerName(1 - _winner!)} resigned.';
      }
    }
    _controller.updatePosition(_gameData(), animate: true, resetPremove: true);
  }

  void _fresh() {
    _position = dc.Chess.initial;
    _lastMove = null;
    _plies = 0;
    _winner = null;
    _draw = false;
    _endNote = null;
    _drawOfferedBy = null;
    _offering = false;
  }

  void _onMove(dc.Move move, {bool? viaDragAndDrop}) {
    final link = _link;
    if (link == null || !_canMove || !_position.isLegal(move)) return;
    final mover = _turn;
    final (next, san) = _position.makeSan(move);
    var text = '';
    setState(() {
      _position = next;
      _lastMove = move;
      _plies++;
      _clearLift(stream: false);
      // Moving declines the partner's offer; this phone's own offer, if
      // it made one, travels with the move.
      _drawOfferedBy = _offering ? mover : null;
      text =
          '${_plies.isOdd ? '${(_plies + 1) ~/ 2}.' : '${_plies ~/ 2}...'} '
          '${gamePlayerName(mover)} played $san'
          '${_offering ? ' and offered a draw' : ''}.';
      _offering = false;
      if (_position.isCheckmate) {
        _winner = mover;
        _endNote = 'Checkmate.';
      } else if (_position.isStalemate) {
        _draw = true;
        _endNote = 'Stalemate.';
      } else if (_position.isInsufficientMaterial) {
        _draw = true;
        _endNote = 'Not enough material to mate.';
      }
    });
    _controller.updatePosition(_gameData());
    _cueMove(san);
    final wire = _wire();
    if (_winner != null) {
      unawaited(link.finish('me', wire).then((_) => _loadTally()));
    } else if (_draw) {
      unawaited(link.finish('draw', wire).then((_) => _loadTally()));
    } else {
      unawaited(link.move(text, wire));
    }
  }

  /// The draw button: accept the partner's offer, or put one on this
  /// phone's next move.
  void _drawButton() {
    final link = _link;
    if (link == null || !_canMove) return;
    if (_drawOfferedBy == 1) {
      setState(() {
        _draw = true;
        _endNote = 'Draw agreed.';
        _drawOfferedBy = null;
      });
      _controller.updatePosition(_gameData());
      Feel.play(Sfx.confirm);
      unawaited(link.finish('draw', _wire()).then((_) => _loadTally()));
      return;
    }
    setState(() => _offering = !_offering);
    Feel.play(Sfx.toggle);
  }

  void _reset() {
    final link = _link;
    if (link == null || link.active || link.invited) return;
    unawaited(_rematch());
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

  /// Captured pieces as glyphs, in a row of score cards.
  /// Promotion can make a count negative; clamp it, the glyph row is a
  /// glanceable summary, not an audit.
  String _capturedBy(int player) {
    const initial = {
      dc.Role.pawn: 8,
      dc.Role.knight: 2,
      dc.Role.bishop: 2,
      dc.Role.rook: 2,
      dc.Role.queen: 1,
    };
    const whiteGlyphs = {
      dc.Role.pawn: '♙',
      dc.Role.knight: '♘',
      dc.Role.bishop: '♗',
      dc.Role.rook: '♖',
      dc.Role.queen: '♕',
    };
    const blackGlyphs = {
      dc.Role.pawn: '♟',
      dc.Role.knight: '♞',
      dc.Role.bishop: '♝',
      dc.Role.rook: '♜',
      dc.Role.queen: '♛',
    };
    final board = _position.board;
    final sets = {
      dc.Role.pawn: board.pawns,
      dc.Role.knight: board.knights,
      dc.Role.bishop: board.bishops,
      dc.Role.rook: board.rooks,
      dc.Role.queen: board.queens,
    };
    // Pieces this player has taken are the opponent's missing pieces.
    // White sits with the host.
    final isWhite = (player == 0) == _whiteIsMe;
    final opponent = isWhite ? board.black : board.white;
    final glyphs = isWhite ? blackGlyphs : whiteGlyphs;
    final taken = StringBuffer();
    for (final role in initial.keys) {
      final remaining = (sets[role]! & opponent).size;
      final missing = math.max(0, initial[role]! - remaining);
      taken.write(glyphs[role]! * missing);
    }
    return taken.isEmpty ? '—' : taken.toString();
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
    final record = _tally == null
        ? ''
        : ' Wins ${_tally!.myWins} to ${_tally!.partnerWins}.';
    if (_draw) return 'A draw. ${_endNote ?? ''}$record';
    if (_winner != null) {
      return '${gamePlayerName(_winner!)} wins. ${_endNote ?? ''}$record';
    }
    final side = _turn == 0
        ? (_whiteIsMe ? 'White' : 'Black')
        : (_whiteIsMe ? 'Black' : 'White');
    if (_turn == 1) {
      return _position.isCheck
          ? 'Check. ${gamePlayerName(1)} has to answer it.'
          : '${gamePlayerName(1)} is thinking, playing $side.';
    }
    if (_drawOfferedBy == 1) {
      return '${gamePlayerName(1)} offers a draw. Accept it, or move to '
          'play on.';
    }
    if (_position.isCheck) return 'Check. Your move, ${gamePlayerName(0)}.';
    return _offering
        ? 'Your move carries a draw offer.'
        : 'Your move, ${gamePlayerName(0)}, playing $side.';
  }

  /// The partner's lifted piece: a ring on it and an arrow to where their
  /// finger is, in their colour.
  Set<cg.Shape> get _partnerShapes {
    final from = _partnerFrom;
    if (from == null) return const {};
    final colour = Nest.partnerB(context).withValues(alpha: 0.8);
    final over = _partnerOver;
    return {
      cg.Circle(color: colour, orig: from),
      if (over != null && over != from)
        cg.Arrow(color: colour, orig: from, dest: over, scale: 0.7),
    };
  }

  @override
  Widget build(BuildContext context) {
    final canDraw = _canMove;
    return GameShell(
      title: 'Chess',
      subtitle: 'Versus. One move at a time, no clock.',
      howToPlay:
          'The one who opens the game plays White. Tap a piece to see '
          'where it can go, or drag it. Castling, en passant and promotion '
          'all work; promotion asks which piece you want. Your partner sees '
          'the piece you pick up as you move it. To offer a draw, tap '
          'Offer a draw before your move and it travels with it. Your '
          'partner accepts, or plays on.',
      recentTurns: _link?.recent ?? const [],
      scores: [
        ('${gamePlayerName(0)} took', _capturedBy(0)),
        ('${gamePlayerName(1)} took', _capturedBy(1)),
        ('Move', '$_moveNumber'),
      ],
      bannerPlayer: _winner ?? _turn,
      bannerText: _bannerText,
      gameOver: _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: _reset,
      // The menu no longer offers a pass; the shell still asks for one.
      onPassTurn: () => '',
      onResign: () {
        final link = _link;
        if (link == null || !link.active) return 'Nothing to resign.';
        unawaited(link.resign().then((_) => _loadTally()));
        return 'Match resigned. ${gamePlayerName(1)} takes this one.';
      },
      board: Column(
        children: [
          Expanded(
            child: Center(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = math.min(
                    constraints.maxWidth,
                    constraints.maxHeight,
                  );
                  return Listener(
                    onPointerDown: (e) => _pointerDown(e.localPosition, size),
                    onPointerMove: (e) => _pointerMove(e.localPosition, size),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: cg.Chessboard(
                        controller: _controller,
                        size: size,
                        orientation: _orientation,
                        onMove: _onMove,
                        shapes: _partnerShapes,
                        settings: const cg.ChessboardSettings(
                          colorScheme: _scheme,
                          enableCoordinates: true,
                          enablePremoves: false,
                          pieceShiftMethod: cg.PieceShiftMethod.either,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 12),
          GameButton(
            label: _drawOfferedBy == 1 && canDraw
                ? 'Accept the draw'
                : _offering
                ? 'Draw offer on, tap to take it back'
                : 'Offer a draw',
            onTap: canDraw ? _drawButton : null,
            primary: _offering,
          ),
        ],
      ),
    );
  }
}
