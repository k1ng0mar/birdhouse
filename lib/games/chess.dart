/// Chess, turn-based, no clock. Rules and legality come from dartchess, the board widget from chessground, themed to Nest black and white.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

class ChessPage extends StatefulWidget {
  const ChessPage({super.key, this.link});

  /// Non-null when the board is played from two phones.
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
  final List<String> _recent = [];
  int _plies = 0;
  int? _winner; // player index, null while playing or drawn
  bool _draw = false;
  String? _endNote;
  int? _drawOfferedBy;
  GameLink? _link;

  bool get _over => _winner != null || _draw;

  /// White is gamePlayerName(0): this phone in pass-and-play, the host
  /// across two phones.
  bool get _whiteIsMe => _link == null || _link!.isHost;

  int get _turn {
    final white = _position.turn == dc.Side.white;
    return white == _whiteIsMe ? 0 : 1;
  }

  int get _moveNumber => _plies ~/ 2 + 1;

  // Nest monochrome board. The approved mock inverts glyphs on pure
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
  }

  @override
  void didUpdateWidget(ChessPage old) {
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
    _controller.dispose();
    super.dispose();
  }

  void _bind() {
    final link = _link;
    if (link == null) return;
    _load();
    // The partner took Black, so their board starts on their side.
    if (!link.isHost) _orientation = dc.Side.black;
    link.addListener(_onLink);
  }

  void _onLink() {
    if (!mounted) return;
    setState(_load);
  }

  cg.GameData _gameData() {
    return cg.GameData(
      fen: _position.fen,
      lastMove: _lastMove,
      // Pass-and-play: whoever is to move may move. Linked: only this
      // phone's turn, so the partner's pieces stay put. White is
      // gamePlayerName(0), black is gamePlayerName(1).
      playerSide: _over || (_link != null && !_link!.myTurn)
          ? cg.PlayerSide.none
          : cg.PlayerSide.both,
      validMoves: dc.makeLegalMoves(_position),
      sideToMove: _position.turn,
      kingSquareInCheck: _position.isCheck
          ? _position.board.kingOf(_position.turn)
          : null,
    );
  }

  // --- linked game: the server's state, the host's 0 ---

  /// Parses a FEN without the legality check: the board keeps positions
  /// this phone played, including one a draw offer passed mid-check.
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

  /// A linked draw offer hands the turn to the partner, so the board
  /// passes with it: the side to move flips without a move being played.
  dc.Position _passTurn() {
    final parts = _position.fen.split(' ');
    parts[1] = parts[1] == 'w' ? 'b' : 'w';
    parts[3] = '-'; // the pass gives up any en passant
    return _positionFrom(parts.join(' '));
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
    final fen = s['fen'] as String?;
    if (fen != null) {
      try {
        _position = _positionFrom(fen);
      } catch (_) {
        // A state this board cannot draw keeps the local position.
        return;
      }
    }
    final lm = s['lastMove'] as String?;
    _lastMove = lm != null && lm.length >= 4 ? dc.Move.parse(lm) : null;
    _plies = (s['plies'] as num?)?.toInt() ?? 0;
    _winner = (s['winner'] as num?) == null
        ? null
        : f((s['winner'] as num).toInt());
    _draw = s['draw'] as bool? ?? false;
    _endNote = s['endNote'] as String?;
    _drawOfferedBy = (s['drawOfferedBy'] as num?) == null
        ? null
        : f((s['drawOfferedBy'] as num).toInt());
    // A resignation ends the game with no winner in the state.
    if (link.status == 'finished' && _winner == null && !_draw) {
      if (link.isDraw) {
        _draw = true;
      } else {
        _winner = link.iWon ? 0 : 1;
        _endNote ??= '${gamePlayerName(1 - _winner!)} resigned.';
      }
    }
    _controller.updatePosition(_gameData(), animate: false, resetPremove: true);
  }

  void _fresh() {
    _position = dc.Chess.initial;
    _lastMove = null;
    _plies = 0;
    _winner = null;
    _draw = false;
    _endNote = null;
    _drawOfferedBy = null;
  }

  void _onMove(dc.Move move, {bool? viaDragAndDrop}) {
    final link = _link;
    if (_over || !_position.isLegal(move)) return;
    if (link != null && !link.myTurn) return;
    final mover = _turn;
    final (next, san) = _position.makeSan(move);
    var text = '';
    setState(() {
      _position = next;
      _lastMove = move;
      _plies++;
      _drawOfferedBy = null; // moving declines a draw offer
      text =
          '${_plies.isOdd ? '${(_plies + 1) ~/ 2}.' : '${_plies ~/ 2}...'} '
          '${gamePlayerName(mover)} played $san.';
      _recent.add(text);
      if (_position.isCheckmate) {
        _winner = mover;
        _endNote = 'Checkmate.';
        _recent.add('${gamePlayerName(mover)} wins by checkmate.');
      } else if (_position.isStalemate) {
        _draw = true;
        _endNote = 'Stalemate.';
        _recent.add('Stalemate. A draw.');
      } else if (_position.isInsufficientMaterial) {
        _draw = true;
        _endNote = 'Not enough material to mate.';
        _recent.add('Insufficient material. A draw.');
      }
    });
    _controller.updatePosition(_gameData());
    if (link == null) return;
    final wire = _wire();
    if (_winner != null) {
      unawaited(link.finish('me', wire));
    } else if (_draw) {
      unawaited(link.finish('draw', wire));
    } else {
      unawaited(link.move(text, wire));
    }
  }

  void _reset() {
    final link = _link;
    if (link == null) {
      setState(() {
        _position = dc.Chess.initial;
        _lastMove = null;
        _plies = 0;
        _winner = null;
        _draw = false;
        _endNote = null;
        _drawOfferedBy = null;
        _orientation = dc.Side.white;
        _recent.add('New game. ${gamePlayerName(0)} has White.');
      });
      _controller.updatePosition(
        _gameData(),
        animate: false,
        resetPremove: true,
      );
      return;
    }
    if (link.active || link.invited) return;
    unawaited(_rematch());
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

  /// Captured pieces as glyphs, like the approved board's score cards.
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
    // White sits with player 0 in pass-and-play and with the host in a
    // linked game.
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

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Chess',
      subtitle: 'Versus. One move at a time, no clock.',
      howToPlay:
          '${gamePlayerName(0)} plays White, ${gamePlayerName(1)} plays '
          'Black, on this screen. Tap a piece to see where it can go, '
          'or drag it. Castling, en passant and promotion all work; '
          'promotion asks which piece you want. Flip the board when '
          'you hand the phone over. Offer a draw and your partner '
          'accepts or just moves.',
      recentTurns: _link?.recent ?? _recent,
      scores: [
        ('${gamePlayerName(0)} took', _capturedBy(0)),
        ('${gamePlayerName(1)} took', _capturedBy(1)),
        ('Move', '$_moveNumber'),
      ],
      bannerPlayer: _winner ?? _turn,
      bannerText: _draw
          ? 'A draw. ${_endNote ?? ''}'
          : _winner != null
          ? '${gamePlayerName(_winner!)} wins. ${_endNote ?? ''}'
          : _drawOfferedBy != null
          ? '${gamePlayerName(_drawOfferedBy!)} offers a draw. '
                '${gamePlayerName(_turn)}, accept below or move to decline.'
          : _position.isCheck
          ? 'Check. Your move, ${gamePlayerName(_turn)}.'
          : 'Your move, ${gamePlayerName(_turn)}'
                '${_turn == 0 ? ' (White)' : ' (Black)'}.',
      gameOver: _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: _reset,
      onPassTurn: () {
        if (_link != null) {
          return 'Turns follow the two phones. Play to hand it over.';
        }
        if (_over) return 'The game is finished. Play again to keep going.';
        return 'No passing in chess. Move, offer a draw, or resign.';
      },
      onResign: () {
        final link = _link;
        if (link != null) {
          if (!link.active) return 'Nothing to resign.';
          unawaited(link.resign());
          return 'Match resigned. ${gamePlayerName(1)} takes this one.';
        }
        if (_over) return 'The game is already finished.';
        setState(() {
          _winner = 1 - _turn;
          _endNote = '${gamePlayerName(_turn)} resigned.';
          _recent.add('${gamePlayerName(_turn)} resigned.');
        });
        _controller.updatePosition(_gameData());
        return 'Match resigned. ${gamePlayerName(_winner!)} takes this one.';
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
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: cg.Chessboard(
                      controller: _controller,
                      size: size,
                      orientation: _orientation,
                      onMove: _onMove,
                      settings: const cg.ChessboardSettings(
                        colorScheme: _scheme,
                        enableCoordinates: true,
                        enablePremoves: false,
                        pieceShiftMethod: cg.PieceShiftMethod.either,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: GameButton(
                  label: 'Flip board',
                  onTap: () => setState(
                    () => _orientation = _orientation == dc.Side.white
                        ? dc.Side.black
                        : dc.Side.white,
                  ),
                  primary: false,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GameButton(
                  label: _drawOfferedBy != null ? 'Accept draw' : 'Offer draw',
                  onTap: _over
                      ? null
                      : () {
                          final link = _link;
                          if (link != null && !link.myTurn) return;
                          setState(() {
                            if (_drawOfferedBy != null) {
                              _draw = true;
                              _endNote = 'Draw agreed.';
                              _recent.add('Draw agreed.');
                              _controller.updatePosition(_gameData());
                            } else {
                              _drawOfferedBy = _turn;
                              _recent.add(
                                '${gamePlayerName(_turn)} offered a draw.',
                              );
                              // The offer hands the turn over, so the board
                              // passes with it.
                              if (link != null) {
                                _position = _passTurn();
                                _controller.updatePosition(_gameData());
                              }
                            }
                          });
                          if (link == null) return;
                          final wire = _wire();
                          if (_draw) {
                            unawaited(link.finish('draw', wire));
                          } else {
                            unawaited(
                              link.move(
                                '${gamePlayerName(_drawOfferedBy!)} '
                                'offered a draw.',
                                wire,
                              ),
                            );
                          }
                        },
                  primary: false,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
