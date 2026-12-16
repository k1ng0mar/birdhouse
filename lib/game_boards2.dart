import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'game_boards.dart';
import 'session.dart';
import 'theme.dart';

/// Game boards batch 2: 2048, Block Bloom, Hangman, Number Connect.
/// Approved boards: shots/games-boards-v19/, DIRECTION.md. Same shell,
/// standard menu and score cards as batch 1, no nav bar inside a game.
/// shortcut: local pass-and-play on one device, wire each board to the
/// Rust realtime backend when it lands so partners play from their own
/// phones. No fake live partner anywhere here.

String _fmt(int value) {
  final digits = '$value';
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

/// Tile colours from the approved boards: cobalt and tangerine tints
/// low, solid partner colours mid, black high. Citron stays with the
/// streak, so the 128 tile is grey here, not citron as drawn.
(Color, Color) _tileColors(BuildContext context, int value) {
  final colors = context.theme.colors;
  return switch (value) {
    2 => (colors.background, colors.foreground),
    4 => (
      Nest.partnerA(context).withValues(alpha: 0.14),
      Nest.partnerAText(context),
    ),
    8 => (
      Nest.partnerB(context).withValues(alpha: 0.18),
      Nest.partnerBText(context),
    ),
    16 => (Nest.partnerB(context), Nest.n900),
    32 => (Nest.partnerA(context), Nest.n0),
    64 => (colors.foreground, colors.background),
    128 => (Nest.n300, Nest.n900),
    256 => (colors.foreground, colors.background),
    512 => (Nest.cobaltDeep, Nest.n0),
    1024 => (Nest.tangerineDeep, Nest.n0),
    _ => (Nest.partnerA(context), Nest.n0),
  };
}

Widget _numberTile(
  BuildContext context,
  int value,
  double size, {
  bool selected = false,
}) {
  final colors = context.theme.colors;
  final (bg, fg) = _tileColors(context, value);
  return Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(size * 0.18),
      border: selected
          ? Border.all(color: colors.foreground, width: 3)
          : value == 2
          ? Border.all(color: colors.border)
          : null,
    ),
    alignment: Alignment.center,
    child: Text(
      '$value',
      style: Nest.display(
        value >= 1000 ? size * 0.3 : size * 0.36,
        size * 0.42,
        FontWeight.w800,
        color: fg,
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// 2048, co-op shared board
// ---------------------------------------------------------------------------

class Game2048Page extends StatefulWidget {
  const Game2048Page({super.key});

  @override
  State<Game2048Page> createState() => _Game2048State();
}

class _Game2048State extends State<Game2048Page> {
  static const _n = 5; // a 5x5 board, twenty-five tiles
  final _random = math.Random();
  List<int> _cells = List.filled(_n * _n, 0); // 0 empty, row-major
  int _score = 0;
  int _turn = 0;
  int _starter = 0;
  String? _lastMove;
  bool _over = false;
  bool _resigned = false;
  bool _reached2048 = false;
  Offset _drag = Offset.zero;
  bool _dragUsed = false;
  final List<String> _recent = [];

  int get _bestTile => _cells.fold(0, math.max);

  @override
  void initState() {
    super.initState();
    _spawn();
    _spawn();
  }

  void _spawn() {
    final empty = [
      for (var i = 0; i < _n * _n; i++)
        if (_cells[i] == 0) i,
    ];
    if (empty.isEmpty) return;
    _cells[empty[_random.nextInt(empty.length)]] = _random.nextDouble() < 0.9
        ? 2
        : 4;
  }

  void _reset() {
    setState(() {
      _cells = List.filled(_n * _n, 0);
      _score = 0;
      _starter = 1 - _starter;
      _turn = _starter;
      _lastMove = null;
      _over = false;
      _resigned = false;
      _reached2048 = false;
      _spawn();
      _spawn();
      _recent.add('New board. ${gamePlayerName(_starter)} swipes first.');
    });
  }

  /// One swipe. Direction is (dr, dc). Returns true if the board moved.
  bool _swipe(int dr, int dc, String label) {
    if (_over) return false;
    final next = List<int>.filled(_n * _n, 0);
    var gained = 0;
    // Walk each line from the edge tiles slide towards.
    for (var line = 0; line < _n; line++) {
      final indexes = [
        for (var step = 0; step < _n; step++)
          dr == 0
              ? line * _n + (dc > 0 ? _n - 1 - step : step)
              : (dr > 0 ? _n - 1 - step : step) * _n + line,
      ];
      final tiles = [
        for (final i in indexes)
          if (_cells[i] > 0) _cells[i],
      ];
      final merged = <int>[];
      for (var i = 0; i < tiles.length; i++) {
        if (i + 1 < tiles.length && tiles[i] == tiles[i + 1]) {
          merged.add(tiles[i] * 2);
          gained += tiles[i] * 2;
          i++;
        } else {
          merged.add(tiles[i]);
        }
      }
      for (var step = 0; step < merged.length; step++) {
        next[indexes[step]] = merged[step];
      }
    }
    if (next.toString() == _cells.toString()) return false;
    setState(() {
      _cells = next;
      _score += gained;
      _lastMove = label;
      if (_bestTile >= 2048) _reached2048 = true;
      _recent.add(
        '${gamePlayerName(_turn)} went $label'
        '${gained > 0 ? ', +${_fmt(gained)}' : ''}.',
      );
      _spawn();
      _turn = 1 - _turn;
      if (!_anyMove()) {
        _over = true;
        _recent.add('No moves left. Final score ${_fmt(_score)}.');
      }
    });
    return true;
  }

  bool _anyMove() {
    for (var r = 0; r < _n; r++) {
      for (var c = 0; c < _n; c++) {
        final value = _cells[r * _n + c];
        if (value == 0) return true;
        if (c < _n - 1 && _cells[r * _n + c + 1] == value) return true;
        if (r < _n - 1 && _cells[(r + 1) * _n + c] == value) return true;
      }
    }
    return false;
  }

  void _onDrag(Offset delta) {
    if (_dragUsed) return;
    _drag += delta;
    if (_drag.distance < 28) return;
    _dragUsed = true;
    if (_drag.dx.abs() > _drag.dy.abs()) {
      _swipe(0, _drag.dx > 0 ? 1 : -1, _drag.dx > 0 ? 'right' : 'left');
    } else {
      _swipe(_drag.dy > 0 ? 1 : -1, 0, _drag.dy > 0 ? 'down' : 'up');
    }
  }

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: '2048',
      subtitle: 'One board, two brains. Take turns swiping.',
      howToPlay:
          'Swipe the board in any direction. Matching tiles merge into '
          'their double, and a new tile lands after every swipe. You '
          'alternate swipes on the same board. Reach 2048 together, '
          'and keep going until no move is left.',
      recentTurns: _recent,
      scores: [('Score', _fmt(_score)), ('Best tile', '$_bestTile')],
      bannerPlayer: _turn,
      bannerText: _over
          ? _resigned
                ? 'Board left at ${_fmt(_score)}. Best tile $_bestTile.'
                : 'No moves left. ${_fmt(_score)} together, best tile $_bestTile.'
          : _reached2048
          ? '2048 reached. ${gamePlayerName(_turn)} keeps it going.'
          : _lastMove == null
          ? '${gamePlayerName(_turn)} swipes first.'
          : 'Your swipe, ${gamePlayerName(_turn)}. '
                '${gamePlayerName(1 - _turn)} went $_lastMove.',
      gameOver: _over,
      onPlayAgain: _reset,
      onPassTurn: () {
        if (_over) return 'The board is finished. Play again to keep going.';
        setState(() {
          _recent.add('${gamePlayerName(_turn)} passed the swipe.');
          _turn = 1 - _turn;
        });
        return 'Swipe passed to ${gamePlayerName(_turn)}.';
      },
      onResign: () {
        if (_over) return 'The board is already finished.';
        setState(() {
          _over = true;
          _resigned = true;
          _recent.add('${gamePlayerName(_turn)} left the board.');
        });
        return 'Board left at ${_fmt(_score)}.';
      },
      board: Center(
        child: AspectRatio(
          aspectRatio: 1,
          child: GestureDetector(
            onPanStart: (_) {
              _drag = Offset.zero;
              _dragUsed = false;
            },
            onPanUpdate: (details) => _onDrag(details.delta),
            child: gamePanel(
              context,
              LayoutBuilder(
                builder: (context, constraints) {
                  const gap = 6.0;
                  final cell = (constraints.maxWidth - gap * (_n - 1)) / _n;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final value in _cells)
                        value == 0
                            ? Container(
                                width: cell,
                                height: cell,
                                decoration: BoxDecoration(
                                  color: context.theme.colors.border,
                                  borderRadius: BorderRadius.circular(
                                    cell * 0.18,
                                  ),
                                ),
                              )
                            : _numberTile(context, value, cell),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Block Bloom, Color Blocks mechanic
// ---------------------------------------------------------------------------

/// A tray piece: cell offsets from its top-left, plus a colour index
/// (0 cobalt, 1 tangerine, 2 black, 3 grey) so the board keeps who
/// placed what, as on the approved board.
class _Piece {
  final List<(int, int)> cells; // (row, col)
  final int tone;
  const _Piece(this.cells, this.tone);

  int get rows => cells.map((c) => c.$1).reduce(math.max) + 1;
  int get cols => cells.map((c) => c.$2).reduce(math.max) + 1;
}

const _shapes = <List<(int, int)>>[
  [(0, 0)],
  [(0, 0), (0, 1)],
  [(0, 0), (1, 0)],
  [(0, 0), (0, 1), (0, 2)],
  [(0, 0), (1, 0), (2, 0)],
  [(0, 0), (0, 1), (0, 2), (0, 3)],
  [(0, 0), (1, 0), (2, 0), (3, 0)],
  [(0, 0), (0, 1), (1, 0), (1, 1)],
  [(0, 0), (0, 1), (0, 2), (1, 1)], // T
  [(0, 0), (1, 0), (1, 1)], // corner
  [(0, 1), (1, 0), (1, 1)],
  [(0, 0), (0, 1), (1, 0)],
  [(0, 0), (0, 1), (1, 1)],
  [(0, 0), (0, 1), (0, 2), (1, 0), (1, 1), (1, 2)], // 2x3
  [(0, 0), (1, 0), (2, 0), (0, 1), (1, 1), (2, 1)], // 3x2
  [(0, 0), (0, 1), (1, 0), (1, 1), (2, 0), (2, 1), (2, 2)], // big L
];

class BlockBloomPage extends StatefulWidget {
  const BlockBloomPage({super.key});

  @override
  State<BlockBloomPage> createState() => _BlockBloomState();
}

class _BlockBloomState extends State<BlockBloomPage> {
  static const _n = 8;
  // Shared best, seeded from the board design. Persists for the session.
  // shortcut: in-memory only, move to the backend profile when sync lands.
  static int _best = 2860;

  final _random = math.Random();
  List<int> _cells = List.filled(_n * _n, -1); // -1 empty, else tone
  List<_Piece?> _tray = [null, null, null];
  int _selected = 0;
  int _score = 0;
  int _streak = 0;
  int _turn = 0;
  int? _lastPlacedBy;
  String? _hint;
  bool _over = false;
  bool _resigned = false;
  final List<String> _recent = [];

  @override
  void initState() {
    super.initState();
    _refill();
  }

  void _refill() {
    _tray = [
      for (var i = 0; i < 3; i++)
        _Piece(_shapes[_random.nextInt(_shapes.length)], _random.nextInt(4)),
    ];
    _selected = 0;
  }

  void _reset() {
    setState(() {
      _cells = List.filled(_n * _n, -1);
      _score = 0;
      _streak = 0;
      _turn = 0;
      _lastPlacedBy = null;
      _hint = null;
      _over = false;
      _resigned = false;
      _refill();
      _recent.add('New board. ${Couple.selfName} places first.');
    });
  }

  bool _fits(_Piece piece, int row, int col) {
    for (final (dr, dc) in piece.cells) {
      final r = row + dr;
      final c = col + dc;
      if (r < 0 || r >= _n || c < 0 || c >= _n) return false;
      if (_cells[r * _n + c] >= 0) return false;
    }
    return true;
  }

  bool _anyFit() {
    for (final piece in _tray) {
      if (piece == null) continue;
      for (var r = 0; r < _n; r++) {
        for (var c = 0; c < _n; c++) {
          if (_fits(piece, r, c)) return true;
        }
      }
    }
    return false;
  }

  void _place(int trayIndex, int row, int col) {
    if (_over) return;
    final piece = _tray[trayIndex];
    if (piece == null) return;
    if (!_fits(piece, row, col)) {
      setState(() => _hint = 'That piece does not fit there.');
      return;
    }
    setState(() {
      for (final (dr, dc) in piece.cells) {
        _cells[(row + dr) * _n + col + dc] = piece.tone;
      }
      _tray[trayIndex] = null;
      _lastPlacedBy = _turn;
      _hint = null;
      // Full rows and columns clear together.
      final fullRows = [
        for (var r = 0; r < _n; r++)
          if (List.generate(_n, (c) => _cells[r * _n + c]).every((v) => v >= 0))
            r,
      ];
      final fullCols = [
        for (var c = 0; c < _n; c++)
          if (List.generate(_n, (r) => _cells[r * _n + c]).every((v) => v >= 0))
            c,
      ];
      final lines = fullRows.length + fullCols.length;
      if (lines > 0) {
        _streak++;
        for (final r in fullRows) {
          for (var c = 0; c < _n; c++) {
            _cells[r * _n + c] = -1;
          }
        }
        for (final c in fullCols) {
          for (var r = 0; r < _n; r++) {
            _cells[r * _n + c] = -1;
          }
        }
      } else {
        _streak = 0;
      }
      final gained =
          piece.cells.length * 10 + lines * 80 * math.max<int>(1, _streak);
      _score += gained;
      if (_score > _best) _best = _score;
      _recent.add(
        lines > 0
            ? '${gamePlayerName(_turn)} cleared $lines '
                  '${lines == 1 ? 'line' : 'lines'}, streak x$_streak.'
            : '${gamePlayerName(_turn)} placed a piece.',
      );
      if (_tray.every((p) => p == null)) _refill();
      _selected = _tray.indexWhere((p) => p != null);
      _turn = 1 - _turn;
      if (!_anyFit()) {
        _over = true;
        _recent.add('Nothing fits. Final score ${_fmt(_score)}.');
      }
    });
  }

  Color _toneColor(BuildContext context, int tone) => switch (tone) {
    0 => Nest.partnerA(context),
    1 => Nest.partnerB(context),
    2 => context.theme.colors.foreground,
    _ => Nest.n300,
  };

  Widget _piecePreview(BuildContext context, _Piece piece, double cell) {
    return SizedBox(
      width: piece.cols * cell,
      height: piece.rows * cell,
      child: Stack(
        children: [
          for (final (r, c) in piece.cells)
            Positioned(
              left: c * cell,
              top: r * cell,
              child: Container(
                width: cell - 3,
                height: cell - 3,
                decoration: BoxDecoration(
                  color: _toneColor(context, piece.tone),
                  borderRadius: BorderRadius.circular(5),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return GameShell(
      title: 'Block Bloom',
      subtitle: 'Co-op. Drag pieces in, clear rows and columns.',
      howToPlay:
          'Pick a piece from the tray, then drag it onto the board or '
          'tap a square to place it there. Fill a whole row or column '
          'to clear it. Clearing on back-to-back turns builds the '
          'streak multiplier. The board ends when no piece fits.',
      recentTurns: _recent,
      scores: [
        ('Score', _fmt(_score)),
        ('Best', _fmt(_best)),
        ('Streak', 'x$_streak'),
      ],
      bannerPlayer: _turn,
      bannerText: _over
          ? _resigned
                ? 'Board left at ${_fmt(_score)}. Best together is ${_fmt(_best)}.'
                : 'Nothing fits. ${_fmt(_score)} together.'
          : _hint ?? 'Your piece, ${gamePlayerName(_turn)}.',
      gameOver: _over,
      onPlayAgain: _reset,
      onPassTurn: () {
        if (_over) return 'The board is finished. Play again to keep going.';
        setState(() {
          _recent.add('${gamePlayerName(_turn)} passed the piece.');
          _turn = 1 - _turn;
        });
        return 'Piece passed to ${gamePlayerName(_turn)}.';
      },
      onResign: () {
        if (_over) return 'The board is already finished.';
        setState(() {
          _over = true;
          _resigned = true;
          _recent.add('${gamePlayerName(_turn)} left the board.');
        });
        return 'Board left at ${_fmt(_score)}.';
      },
      board: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: 1,
                child: gamePanel(
                  context,
                  LayoutBuilder(
                    builder: (context, constraints) {
                      const gap = 3.0;
                      final cell = (constraints.maxWidth - gap * 7) / _n;
                      return Wrap(
                        spacing: gap,
                        runSpacing: gap,
                        children: [
                          for (var i = 0; i < _n * _n; i++)
                            DragTarget<int>(
                              onAcceptWithDetails: (details) =>
                                  _place(details.data, i ~/ _n, i % _n),
                              builder: (context, candidate, rejected) =>
                                  GestureDetector(
                                    onTap: () =>
                                        _place(_selected, i ~/ _n, i % _n),
                                    child: Container(
                                      width: cell,
                                      height: cell,
                                      decoration: BoxDecoration(
                                        color: _cells[i] < 0
                                            ? colors.background
                                            : _toneColor(context, _cells[i]),
                                        borderRadius: BorderRadius.circular(7),
                                        border: _cells[i] < 0
                                            ? Border.all(color: colors.border)
                                            : candidate.isNotEmpty
                                            ? Border.all(
                                                color: colors.foreground,
                                                width: 2,
                                              )
                                            : null,
                                      ),
                                    ),
                                  ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  'DRAG A PIECE IN',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Nest.ui(
                    12,
                    16,
                    FontWeight.w700,
                    color: colors.mutedForeground,
                  ).copyWith(letterSpacing: 1.1),
                ),
              ),
              if (_lastPlacedBy != null)
                Text(
                  '${gamePlayerName(_lastPlacedBy!).toUpperCase()} PLACED LAST',
                  style: Nest.ui(
                    12,
                    16,
                    FontWeight.w700,
                    color: _lastPlacedBy == 0
                        ? Nest.partnerAText(context)
                        : Nest.partnerBText(context),
                  ).copyWith(letterSpacing: 1.1),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(child: _traySlot(context, i)),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _traySlot(BuildContext context, int index) {
    final colors = context.theme.colors;
    final piece = _tray[index];
    final selected = index == _selected && piece != null;
    final slot = Container(
      height: 88,
      decoration: BoxDecoration(
        color: selected ? colors.foreground : colors.muted,
        borderRadius: BorderRadius.circular(24),
      ),
      alignment: Alignment.center,
      child: piece == null ? null : _piecePreview(context, piece, 19),
    );
    if (piece == null) return slot;
    return GestureDetector(
      onTap: () => setState(() {
        _selected = index;
        _hint = null;
      }),
      child: Draggable<int>(
        data: index,
        feedback: Material(
          color: Colors.transparent,
          child: _piecePreview(context, piece, 34),
        ),
        childWhenDragging: Opacity(opacity: 0.35, child: slot),
        child: slot,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Hangman, partner sets the word
// ---------------------------------------------------------------------------

class HangmanPage extends StatefulWidget {
  const HangmanPage({super.key});

  @override
  State<HangmanPage> createState() => _HangmanState();
}

class _HangmanState extends State<HangmanPage> {
  static const _maxWrong = 6;
  final _wordController = TextEditingController();
  final _categoryController = TextEditingController();
  int _setter = 1; // partner sets first, as on the tile
  String _word = '';
  String _category = '';
  final Set<String> _guessed = {};
  final List<int> _wins = [0, 0];
  bool _setting = true;
  bool _over = false;
  bool _guesserWon = false;
  String? _hint;
  final List<String> _recent = [];

  int get _guesser => 1 - _setter;
  int get _wrong => _guessed.where((letter) => !_word.contains(letter)).length;
  int get _wrongLeft => _maxWrong - _wrong;
  bool get _solved =>
      _word.isNotEmpty &&
      _word.split('').every((letter) => _guessed.contains(letter));

  @override
  void dispose() {
    _wordController.dispose();
    _categoryController.dispose();
    super.dispose();
  }

  void _startRound() {
    final word = _wordController.text.toUpperCase().replaceAll(
      RegExp('[^A-Z]'),
      '',
    );
    if (word.length < 3 || word.length > 12) {
      setState(() => _hint = 'Pick a word of 3 to 12 letters.');
      return;
    }
    setState(() {
      _word = word;
      _category = _categoryController.text.trim().isEmpty
          ? 'General'
          : _categoryController.text.trim();
      _guessed.clear();
      _setting = false;
      _over = false;
      _hint = null;
      _recent.add(
        '${gamePlayerName(_setter)} set a ${word.length}-letter word. '
        'Category: $_category.',
      );
    });
  }

  void _guess(String letter) {
    if (_setting || _over || _guessed.contains(letter)) return;
    setState(() {
      _guessed.add(letter);
      if (_word.contains(letter)) {
        _recent.add('${gamePlayerName(_guesser)} found $letter.');
        if (_solved) {
          _over = true;
          _guesserWon = true;
          _wins[_guesser]++;
          _recent.add('${gamePlayerName(_guesser)} got the word.');
        }
      } else {
        _recent.add(
          '${gamePlayerName(_guesser)} guessed $letter. Not in the word.',
        );
        if (_wrong >= _maxWrong) {
          _over = true;
          _guesserWon = false;
          _wins[_setter]++;
          _recent.add('Out of guesses. The word was $_word.');
        }
      }
    });
  }

  void _nextRound() {
    setState(() {
      _setter = 1 - _setter;
      _setting = true;
      _over = false;
      _word = '';
      _category = '';
      _guessed.clear();
      _hint = null;
      _wordController.clear();
      _categoryController.clear();
      _recent.add('${gamePlayerName(_setter)} sets the next word.');
    });
  }

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Hangman',
      subtitle: _setting
          ? 'Versus. One of you sets the word, the other guesses it.'
          : 'Versus. ${gamePlayerName(_setter)} set the word. '
                'Category: $_category.',
      howToPlay:
          'The setter types a word and a category, then hands the phone '
          'over. The guesser taps letters. Every wrong letter draws '
          'another part of the figure, and $_maxWrong wrong guesses '
          'ends the round. Roles swap each round.',
      recentTurns: _recent,
      scores: [
        ('${Couple.selfName} wins', '${_wins[0]}'),
        ('${Couple.partnerName} wins', '${_wins[1]}'),
        ('Wrong left', _setting ? '$_maxWrong' : '$_wrongLeft'),
      ],
      bannerPlayer: _setting
          ? _setter
          : _over
          ? (_guesserWon ? _guesser : _setter)
          : _guesser,
      bannerText: _setting
          ? _hint ??
                '${gamePlayerName(_setter)} sets the word. No peeking, '
                    '${gamePlayerName(_guesser)}.'
          : _over
          ? _guesserWon
                ? '${gamePlayerName(_guesser)} got it. The word was $_word.'
                : 'Out of guesses. The word was $_word.'
          : 'Your guess, ${gamePlayerName(_guesser)}. '
                '${gamePlayerName(_setter)} is watching.',
      gameOver: _over,
      onPlayAgain: _nextRound,
      onPassTurn: () {
        if (_over) return 'The round is finished. Play again to swap roles.';
        if (_setting) {
          setState(() {
            _recent.add('${gamePlayerName(_setter)} passed on setting.');
            _setter = 1 - _setter;
          });
          return '${gamePlayerName(_setter)} sets the word instead.';
        }
        return 'No passing mid-word. Guess a letter, or resign the round.';
      },
      onResign: () {
        if (_over) return 'The round is already finished.';
        if (_setting) return 'Set a word first, then the round can end.';
        setState(() {
          _over = true;
          _guesserWon = false;
          _wins[_setter]++;
          _recent.add(
            '${gamePlayerName(_guesser)} resigned. The word was $_word.',
          );
        });
        return 'Round resigned. The word was $_word.';
      },
      board: _setting ? _settingBoard(context) : _guessingBoard(context),
    );
  }

  Widget _settingBoard(BuildContext context) {
    final colors = context.theme.colors;
    InputDecoration field(String label, String hint) => InputDecoration(
      labelText: label,
      hintText: hint,
      filled: true,
      fillColor: colors.muted,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide.none,
      ),
    );
    return gamePanel(
      context,
      SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${gamePlayerName(_setter)}, set the word',
              style: Nest.display(
                24,
                30,
                FontWeight.w800,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Any word you both know. The category is the only clue '
              '${gamePlayerName(_guesser)} gets.',
              style: Nest.ui(
                15,
                21,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _wordController,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.characters,
              maxLength: 12,
              style: Nest.ui(18, 24, FontWeight.w700, color: colors.foreground),
              decoration: field('Word', '3 to 12 letters'),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _categoryController,
              autocorrect: false,
              textCapitalization: TextCapitalization.sentences,
              maxLength: 24,
              style: Nest.ui(18, 24, FontWeight.w700, color: colors.foreground),
              decoration: field('Category', 'Our house'),
            ),
            const SizedBox(height: 8),
            GestureDetector(
              onTap: _startRound,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 16),
                decoration: BoxDecoration(
                  color: colors.foreground,
                  borderRadius: BorderRadius.circular(999),
                ),
                alignment: Alignment.center,
                child: Text(
                  'Set word, hand over to ${gamePlayerName(_guesser)}',
                  style: Nest.ui(
                    16,
                    20,
                    FontWeight.w700,
                    color: colors.background,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      bordered: true,
    );
  }

  Widget _guessingBoard(BuildContext context) {
    final colors = context.theme.colors;
    const rows = ['QWERTYUIOP', 'ASDFGHJKL', 'ZXCVBNM'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: gamePanel(
            context,
            CustomPaint(
              size: Size.infinite,
              painter: _GallowsPainter(
                wrong: _wrong,
                frame: colors.foreground,
                rope: Nest.partnerB(context),
                figure: gamePlayerColor(context, _guesser),
              ),
            ),
            bordered: true,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            for (var i = 0; i < _word.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: Column(
                  children: [
                    Text(
                      _guessed.contains(_word[i]) || _over ? _word[i] : '',
                      style: Nest.display(
                        28,
                        34,
                        FontWeight.w800,
                        color: colors.foreground,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      height: 4,
                      decoration: BoxDecoration(
                        color: _guessed.contains(_word[i])
                            ? colors.foreground
                            : Nest.n300,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        for (final (rowIndex, row) in rows.indexed) ...[
          if (rowIndex > 0) const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < row.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(child: _key(context, row[i])),
              ],
              // Keep the short last row the same key width as the rest.
              if (rowIndex == 2) ...[
                const SizedBox(width: 6),
                const Expanded(child: SizedBox()),
                const SizedBox(width: 6),
                const Expanded(child: SizedBox()),
                const SizedBox(width: 6),
                const Expanded(child: SizedBox()),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _key(BuildContext context, String letter) {
    final colors = context.theme.colors;
    final guessed = _guessed.contains(letter);
    final correct = guessed && _word.contains(letter);
    return GestureDetector(
      onTap: () => _guess(letter),
      child: Container(
        height: 50,
        decoration: BoxDecoration(
          color: correct ? gamePlayerColor(context, _guesser) : colors.muted,
          borderRadius: BorderRadius.circular(14),
        ),
        alignment: Alignment.center,
        child: Text(
          letter,
          style:
              Nest.ui(
                17,
                21,
                FontWeight.w700,
                color: correct
                    ? (_guesser == 0 ? Nest.n0 : Nest.n900)
                    : guessed
                    ? colors.mutedForeground
                    : colors.foreground,
              ).copyWith(
                decoration: guessed && !correct
                    ? TextDecoration.lineThrough
                    : null,
              ),
        ),
      ),
    );
  }
}

class _GallowsPainter extends CustomPainter {
  final int wrong;
  final Color frame;
  final Color rope;
  final Color figure;
  const _GallowsPainter({
    required this.wrong,
    required this.frame,
    required this.rope,
    required this.figure,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final unit = math.min(size.width / 320, size.height / 200);
    final origin = Offset(
      (size.width - 320 * unit) / 2,
      (size.height - 200 * unit) / 2,
    );
    Offset point(double x, double y) => origin + Offset(x * unit, y * unit);
    void line(Offset a, Offset b, Color color, double width) {
      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = color
          ..strokeWidth = width * unit
          ..strokeCap = StrokeCap.round,
      );
    }

    // Gallows frame, always drawn.
    line(point(40, 190), point(280, 190), frame, 8); // base
    line(point(90, 190), point(90, 20), frame, 8); // post
    line(point(90, 20), point(230, 20), frame, 8); // beam
    line(point(90, 70), point(140, 20), frame, 7); // brace
    line(point(230, 20), point(230, 52), rope, 7); // rope

    // One figure part per wrong guess.
    final headCentre = point(230, 82);
    if (wrong >= 1) {
      canvas.drawCircle(
        headCentre,
        30 * unit,
        Paint()
          ..color = figure
          ..style = PaintingStyle.stroke
          ..strokeWidth = 8 * unit,
      );
    }
    if (wrong >= 2) line(point(230, 112), point(230, 152), figure, 8);
    if (wrong >= 3) line(point(230, 122), point(196, 146), figure, 8);
    if (wrong >= 4) line(point(230, 122), point(264, 146), figure, 8);
    if (wrong >= 5) line(point(230, 152), point(204, 184), figure, 8);
    if (wrong >= 6) line(point(230, 152), point(256, 184), figure, 8);
  }

  @override
  bool shouldRepaint(_GallowsPainter old) =>
      old.wrong != wrong || old.figure != figure;
}

// ---------------------------------------------------------------------------
// Number Connect, competitive merge race, local version
// ---------------------------------------------------------------------------

class NumberConnectPage extends StatefulWidget {
  const NumberConnectPage({super.key});

  @override
  State<NumberConnectPage> createState() => _NumberConnectState();
}

class _NumberConnectState extends State<NumberConnectPage> {
  static const _cols = 5;
  static const _rows = 6;
  static const _roundSeconds = 90;
  final _random = math.Random();
  List<int> _cells = [];
  int? _selected;
  final List<int> _merges = [0, 0];
  int _turn = 0;
  int _starter = 0;
  int _secondsLeft = _roundSeconds;
  bool _started = false;
  bool _over = false;
  int? _winner; // -1 draw
  Timer? _timer;
  final List<String> _recent = [];

  int _randomTile() {
    // Weighted low so equal neighbours stay findable.
    const pool = [2, 2, 2, 4, 4, 4, 8, 8, 16, 16, 32, 64, 128];
    return pool[_random.nextInt(pool.length)];
  }

  bool _hasMove(List<int> cells) {
    for (var r = 0; r < _rows; r++) {
      for (var c = 0; c < _cols; c++) {
        for (var dr = -1; dr <= 1; dr++) {
          for (var dc = -1; dc <= 1; dc++) {
            if (dr == 0 && dc == 0) continue;
            final nr = r + dr;
            final nc = c + dc;
            if (nr < 0 || nr >= _rows || nc < 0 || nc >= _cols) continue;
            if (cells[nr * _cols + nc] == cells[r * _cols + c]) return true;
          }
        }
      }
    }
    return false;
  }

  void _deal() {
    do {
      _cells = [for (var i = 0; i < _cols * _rows; i++) _randomTile()];
    } while (!_hasMove(_cells));
  }

  @override
  void initState() {
    super.initState();
    _deal();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startClock() {
    if (_started || _over) return;
    _started = true;
    // shortcut: one shared local clock. The live race runs the same
    // seed on both phones with the clock on the backend.
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _over) return;
      // Hold the clock while the menu or a sheet is over the board.
      if (ModalRoute.of(context)?.isCurrent != true) return;
      setState(() {
        _secondsLeft--;
        if (_secondsLeft <= 0) {
          _secondsLeft = 0;
          _finish();
        }
      });
    });
  }

  void _finish() {
    _over = true;
    _timer?.cancel();
    _winner = _merges[0] == _merges[1] ? -1 : (_merges[0] > _merges[1] ? 0 : 1);
    _recent.add(
      _winner == -1
          ? 'Time. Even merges, a draw.'
          : 'Time. ${gamePlayerName(_winner!)} wins '
                '${_merges[_winner!]} to ${_merges[1 - _winner!]}.',
    );
  }

  void _reset() {
    _timer?.cancel();
    setState(() {
      _deal();
      _selected = null;
      _merges[0] = 0;
      _merges[1] = 0;
      _starter = 1 - _starter;
      _turn = _starter;
      _secondsLeft = _roundSeconds;
      _started = false;
      _over = false;
      _winner = null;
      _recent.add('New board. ${gamePlayerName(_starter)} merges first.');
    });
  }

  bool _adjacent(int a, int b) {
    final dr = (a ~/ _cols - b ~/ _cols).abs();
    final dc = (a % _cols - b % _cols).abs();
    return dr <= 1 && dc <= 1 && a != b;
  }

  void _tap(int index) {
    if (_over) return;
    _startClock();
    final selected = _selected;
    if (selected == null || selected == index) {
      setState(() => _selected = selected == index ? null : index);
      return;
    }
    if (_adjacent(selected, index) && _cells[selected] == _cells[index]) {
      setState(() {
        final merged = _cells[index] * 2;
        _cells[index] = merged;
        // The emptied square refills small, keeping the race moving.
        _cells[selected] = _random.nextBool() ? 2 : 4;
        _selected = null;
        _merges[_turn]++;
        _recent.add('${gamePlayerName(_turn)} merged into $merged.');
        if (!_hasMove(_cells)) {
          _deal();
          _recent.add('Board had no merges left. Fresh board dealt.');
        }
        _turn = 1 - _turn;
      });
    } else {
      setState(() => _selected = index);
    }
  }

  String get _clock =>
      '${_secondsLeft ~/ 60}:${(_secondsLeft % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return GameShell(
      title: 'Number Connect',
      subtitle: 'Versus race. Most merges in 90 seconds wins.',
      howToPlay:
          'Tap a tile, then tap an equal tile next to it, diagonals '
          'count, to merge them into their double. The empty square '
          'refills. You alternate merges on one board against a '
          '90-second clock that starts on the first tap.',
      recentTurns: _recent,
      scores: [
        ('${Couple.selfName} merges', '${_merges[0]}'),
        ('${Couple.partnerName} merges', '${_merges[1]}'),
      ],
      bannerPlayer: (_winner != null && _winner! >= 0) ? _winner! : _turn,
      bannerText: _over
          ? _winner == -1
                ? 'Time. Even merges, a draw.'
                : 'Time. ${gamePlayerName(_winner!)} takes it '
                      '${_merges[_winner!]} to ${_merges[1 - _winner!]}.'
          : !_started
          ? '${gamePlayerName(_turn)} merges first. Clock starts on the first tap.'
          : '${gamePlayerName(_turn)} merges next.',
      gameOver: _over,
      onPlayAgain: _reset,
      onPassTurn: () {
        if (_over) return 'The race is finished. Play again to run it back.';
        setState(() {
          _selected = null;
          _recent.add('${gamePlayerName(_turn)} passed.');
          _turn = 1 - _turn;
        });
        return 'Turn passed to ${gamePlayerName(_turn)}.';
      },
      onResign: () {
        if (_over) return 'The race is already finished.';
        setState(() {
          _timer?.cancel();
          _over = true;
          _winner = 1 - _turn;
          _recent.add('${gamePlayerName(_turn)} resigned the race.');
        });
        return 'Race resigned. ${gamePlayerName(_winner!)} takes this one.';
      },
      board: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'ONE BOARD, TAKE TURNS',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Nest.ui(
                    12,
                    16,
                    FontWeight.w700,
                    color: colors.mutedForeground,
                  ).copyWith(letterSpacing: 1.1),
                ),
              ),
              Text(
                _clock,
                style: Nest.display(
                  22,
                  26,
                  FontWeight.w800,
                  color: _secondsLeft <= 10 && _started && !_over
                      ? Nest.red
                      : colors.foreground,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: _cols / _rows,
                child: gamePanel(
                  context,
                  LayoutBuilder(
                    builder: (context, constraints) {
                      const gap = 7.0;
                      final cell = math.min(
                        (constraints.maxWidth - gap * (_cols - 1)) / _cols,
                        (constraints.maxHeight - gap * (_rows - 1)) / _rows,
                      );
                      return Center(
                        child: SizedBox(
                          width: cell * _cols + gap * (_cols - 1),
                          height: cell * _rows + gap * (_rows - 1),
                          child: Wrap(
                            spacing: gap,
                            runSpacing: gap,
                            children: [
                              for (var i = 0; i < _cells.length; i++)
                                GestureDetector(
                                  onTap: () => _tap(i),
                                  child: _numberTile(
                                    context,
                                    _cells[i],
                                    cell,
                                    selected: _selected == i,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
