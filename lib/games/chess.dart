/// Chess, turn-based, no clock. Rules and legality come from dartchess, the board widget from chessground, themed to Nest black and white.
library;

import 'dart:math' as math;

import 'package:chessground/chessground.dart' as cg;
import 'package:dartchess/dartchess.dart' as dc;
import 'package:material_ui/material_ui.dart';

import '../session.dart';
import '../theme.dart';
import 'game_shell.dart';

class ChessPage extends StatefulWidget {
  const ChessPage({super.key});

  @override
  State<ChessPage> createState() => _ChessState();
}

class _ChessState extends State<ChessPage> {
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

  bool get _over => _winner != null || _draw;
  int get _turn => _position.turn == dc.Side.white ? 0 : 1;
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
    _controller = cg.ChessboardController(game: _gameData());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  cg.GameData _gameData() {
    return cg.GameData(
      fen: _position.fen,
      lastMove: _lastMove,
      // Local pass-and-play: whoever is to move may move. White is
      // Couple.selfName, black is Couple.partnerName.
      playerSide: _over ? cg.PlayerSide.none : cg.PlayerSide.both,
      validMoves: dc.makeLegalMoves(_position),
      sideToMove: _position.turn,
      kingSquareInCheck: _position.isCheck
          ? _position.board.kingOf(_position.turn)
          : null,
    );
  }

  void _onMove(dc.Move move, {bool? viaDragAndDrop}) {
    if (_over || !_position.isLegal(move)) return;
    final mover = _turn;
    final (next, san) = _position.makeSan(move);
    setState(() {
      _position = next;
      _lastMove = move;
      _plies++;
      _drawOfferedBy = null; // moving declines a draw offer
      _recent.add(
        '${_plies.isOdd ? '${(_plies + 1) ~/ 2}.' : '${_plies ~/ 2}...'} '
        '${gamePlayerName(mover)} played $san.',
      );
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
  }

  void _reset() {
    setState(() {
      _position = dc.Chess.initial;
      _lastMove = null;
      _plies = 0;
      _winner = null;
      _draw = false;
      _endNote = null;
      _drawOfferedBy = null;
      _orientation = dc.Side.white;
      _recent.add('New game. ${Couple.selfName} has White.');
    });
    _controller.updatePosition(_gameData(), animate: false, resetPremove: true);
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
    final opponent = player == 0 ? board.black : board.white;
    final glyphs = player == 0 ? blackGlyphs : whiteGlyphs;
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
          '${Couple.selfName} plays White, ${Couple.partnerName} plays '
          'Black, on this screen. Tap a piece to see where it can go, '
          'or drag it. Castling, en passant and promotion all work; '
          'promotion asks which piece you want. Flip the board when '
          'you hand the phone over. Offer a draw and your partner '
          'accepts or just moves.',
      recentTurns: _recent,
      scores: [
        ('${Couple.selfName} took', _capturedBy(0)),
        ('${Couple.partnerName} took', _capturedBy(1)),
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
      onPlayAgain: _reset,
      onPassTurn: () => _over
          ? 'The game is finished. Play again to keep going.'
          : 'No passing in chess. Move, offer a draw, or resign.',
      onResign: () {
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
                      : () => setState(() {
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
                          }
                        }),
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
