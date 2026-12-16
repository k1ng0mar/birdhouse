import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'game_boards.dart';
import 'session.dart';
import 'theme.dart';

/// Game boards batch 3: Pairfall, Charades, Word Connect, Darts 301.
/// Approved boards: games.html (pairfall, charades, word-connect, darts),
/// DIRECTION.md. Same shell, standard menu and score cards as batches 1-2,
/// no nav bar inside a game.
/// shortcut: local pass-and-play on one device, wire each board to the Rust
/// realtime backend when it lands so partners play from their own phones.

String _fmt(int value) {
  final digits = '$value';
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

/// Text colour that reads on a partner colour fill.
Color _onPartner(int player) => player == 0 ? Nest.n0 : Nest.n900;

/// Pill button in the house style: black filled, or muted for secondary.
Widget _pill(
  BuildContext context,
  String label,
  VoidCallback? onTap, {
  bool filled = true,
}) {
  final colors = context.theme.colors;
  return GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
      decoration: BoxDecoration(
        color: filled ? colors.foreground : colors.muted,
        borderRadius: BorderRadius.circular(999),
      ),
      alignment: Alignment.center,
      child: Text(
        label,
        style: Nest.ui(
          15,
          19,
          FontWeight.w700,
          color: filled ? colors.background : colors.foreground,
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Pairfall, co-op falling blocks
// ---------------------------------------------------------------------------

class PairfallPage extends StatefulWidget {
  const PairfallPage({super.key});

  @override
  State<PairfallPage> createState() => _PairfallState();
}

class _PairfallState extends State<PairfallPage> {
  // A bigger well than the classic 8 by 12: ten wide, fourteen deep.
  static const _cols = 10;
  static const _rows = 14;
  // Tetrominoes as (row, col) cells, normalised to the top-left.
  static const _shapes = <List<(int, int)>>[
    [(0, 0), (0, 1), (0, 2), (0, 3)], // I
    [(0, 0), (0, 1), (1, 0), (1, 1)], // O
    [(0, 0), (0, 1), (0, 2), (1, 1)], // T
    [(0, 1), (0, 2), (1, 0), (1, 1)], // S
    [(0, 0), (0, 1), (1, 1), (1, 2)], // Z
    [(0, 0), (1, 0), (1, 1), (1, 2)], // J
    [(0, 2), (1, 0), (1, 1), (1, 2)], // L
  ];
  static const _linePoints = [0, 100, 300, 500, 800];

  final _random = math.Random();
  // Settled cells: -1 empty, otherwise the player who placed the piece.
  List<List<int>> _grid = [];
  List<(int, int)> _piece = const [];
  int _px = 0;
  int _py = 0;
  int _player = 0;
  int _starter = 0;
  int _score = 0;
  int _best = 0;
  int _lines = 0;
  bool _over = false;
  bool _resigned = false;
  bool _paused = false;
  String? _lastEvent;
  Timer? _timer;
  final List<String> _recent = [];

  @override
  void initState() {
    super.initState();
    _resetBoard();
    _startTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startTimer() {
    _timer?.cancel();
    // Gravity quickens as lines clear, floor at a still-playable pace.
    final ms = math.max(300, 640 - _lines * 10);
    _timer = Timer.periodic(Duration(milliseconds: ms), (_) => _tick());
  }

  void _resetBoard() {
    _grid = List.generate(_rows, (_) => List.filled(_cols, -1));
    _score = 0;
    _lines = 0;
    _player = _starter;
    _over = false;
    _resigned = false;
    _paused = false;
    _lastEvent = null;
    _spawn();
  }

  void _playAgain() {
    setState(() {
      _starter = 1 - _starter;
      _resetBoard();
      _recent.add('New stack. ${gamePlayerName(_starter)} places first.');
    });
    _startTimer();
  }

  bool _collides(List<(int, int)> cells, int px, int py) {
    for (final (r, c) in cells) {
      final row = py + r;
      final col = px + c;
      if (col < 0 || col >= _cols || row >= _rows) return true;
      if (row >= 0 && _grid[row][col] >= 0) return true;
    }
    return false;
  }

  void _spawn() {
    _piece = _shapes[_random.nextInt(_shapes.length)];
    final width = _piece.map((c) => c.$2).reduce(math.max) + 1;
    _px = (_cols - width) ~/ 2;
    _py = 0;
    if (_collides(_piece, _px, _py)) {
      _over = true;
      _best = math.max(_best, _score);
      _timer?.cancel();
      _recent.add('Stack topped out at ${_fmt(_score)}.');
    }
  }

  void _tick() {
    if (_over || _paused || !mounted) return;
    setState(() {
      if (!_collides(_piece, _px, _py + 1)) {
        _py++;
      } else {
        _lock();
      }
    });
  }

  void _lock() {
    for (final (r, c) in _piece) {
      final row = _py + r;
      if (row >= 0) _grid[row][_px + c] = _player;
    }
    final full = [
      for (var r = 0; r < _rows; r++)
        if (_grid[r].every((cell) => cell >= 0)) r,
    ];
    if (full.isNotEmpty) {
      for (final r in full.reversed) {
        _grid.removeAt(r);
        _grid.insert(0, List.filled(_cols, -1));
      }
      final points = _linePoints[full.length];
      _score += points;
      _lines += full.length;
      _lastEvent =
          '${gamePlayerName(_player)} cleared '
          '${full.length} ${full.length == 1 ? 'line' : 'lines'}, '
          '+${_fmt(points)}.';
      _recent.add(_lastEvent!);
      _startTimer();
    } else {
      _score += 10;
      _lastEvent = '${gamePlayerName(_player)} placed a piece.';
    }
    _player = 1 - _player;
    _spawn();
  }

  void _move(int dx) {
    if (_over || _paused) return;
    setState(() {
      if (!_collides(_piece, _px + dx, _py)) _px += dx;
    });
  }

  void _rotate() {
    if (_over || _paused) return;
    final height = _piece.map((c) => c.$1).reduce(math.max) + 1;
    final rotated = [for (final (r, c) in _piece) (c, height - 1 - r)];
    setState(() {
      // Small wall kicks so rotation still works against the stack.
      for (final kick in const [0, -1, 1, -2, 2]) {
        if (!_collides(rotated, _px + kick, _py)) {
          _piece = rotated;
          _px += kick;
          return;
        }
      }
    });
  }

  void _drop() {
    if (_over || _paused) return;
    setState(() {
      while (!_collides(_piece, _px, _py + 1)) {
        _py++;
        _score += 1;
      }
      _lock();
    });
  }

  int get _ghostY {
    var y = _py;
    while (!_collides(_piece, _px, y + 1)) {
      y++;
    }
    return y;
  }

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Pairfall',
      subtitle: 'Co-op. Stack together, clear together.',
      howToPlay:
          'Pieces fall one at a time and you take turns placing them: '
          'the piece wears the colour of whoever is placing. Move it, '
          'spin it, drop it. Fill a whole row to clear it. The stack '
          'speeds up as you clear lines, and the game ends when it '
          'reaches the top.',
      recentTurns: _recent,
      scores: [
        ('Score', _fmt(_score)),
        ('Best', _fmt(math.max(_best, _score))),
        ('Lines', '$_lines'),
      ],
      bannerPlayer: _player,
      bannerText: _over
          ? _resigned
                ? 'Stack left at ${_fmt(_score)}, $_lines lines together.'
                : 'Topped out. ${_fmt(_score)} together, $_lines lines.'
          : _paused
          ? 'Paused. Tap play when you are ready.'
          : _lastEvent == null
          ? '${gamePlayerName(_player)} places the first piece.'
          : '$_lastEvent ${gamePlayerName(_player)} is placing.',
      gameOver: _over,
      onPlayAgain: _playAgain,
      onPassTurn: () {
        if (_over) return 'The stack is finished. Play again to restart.';
        setState(() {
          _recent.add(
            '${gamePlayerName(_player)} handed the piece to '
            '${gamePlayerName(1 - _player)}.',
          );
          _player = 1 - _player;
        });
        return '${gamePlayerName(_player)} places this piece instead.';
      },
      onResign: () {
        if (_over) return 'The stack is already finished.';
        setState(() {
          _over = true;
          _resigned = true;
          _best = math.max(_best, _score);
          _recent.add('${gamePlayerName(_player)} left the stack.');
        });
        _timer?.cancel();
        return 'Stack left at ${_fmt(_score)}.';
      },
      board: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: _board(context)),
          const SizedBox(height: 16),
          Row(
            children: [
              _control(context, Icons.arrow_back, 'Move left', () => _move(-1)),
              const SizedBox(width: 10),
              _control(context, Icons.rotate_right, 'Rotate', _rotate),
              const SizedBox(width: 10),
              _control(
                context,
                Icons.arrow_forward,
                'Move right',
                () => _move(1),
              ),
              const SizedBox(width: 10),
              _control(context, Icons.arrow_downward, 'Drop', _drop),
              const SizedBox(width: 10),
              _control(
                context,
                _paused ? Icons.play_arrow : Icons.pause,
                _paused ? 'Resume' : 'Pause',
                () {
                  if (!_over) setState(() => _paused = !_paused);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _control(
    BuildContext context,
    IconData icon,
    String label,
    VoidCallback onTap,
  ) {
    final colors = context.theme.colors;
    return Expanded(
      child: Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            height: 54,
            decoration: BoxDecoration(
              color: colors.muted,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(icon, size: 24, color: colors.foreground),
          ),
        ),
      ),
    );
  }

  Widget _board(BuildContext context) {
    final falling = {
      for (final (r, c) in _piece)
        if (!_over) (_py + r, _px + c),
    };
    final ghost = {
      for (final (r, c) in _piece)
        if (!_over) (_ghostY + r, _px + c),
    };
    return gamePanel(
      context,
      LayoutBuilder(
        builder: (context, constraints) {
          const gap = 4.0;
          final cell = math.min(
            (constraints.maxWidth - gap * (_cols - 1)) / _cols,
            (constraints.maxHeight - gap * (_rows - 1)) / _rows,
          );
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var r = 0; r < _rows; r++) ...[
                  if (r > 0) const SizedBox(height: gap),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var c = 0; c < _cols; c++) ...[
                        if (c > 0) const SizedBox(width: gap),
                        _cell(context, r, c, cell, falling, ghost),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _cell(
    BuildContext context,
    int r,
    int c,
    double size,
    Set<(int, int)> falling,
    Set<(int, int)> ghost,
  ) {
    final colors = context.theme.colors;
    final settled = _grid[r][c];
    final isFalling = falling.contains((r, c));
    final isGhost = !isFalling && settled < 0 && ghost.contains((r, c));
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: isFalling
            ? gamePlayerColor(context, _player)
            : settled >= 0
            ? gamePlayerColor(context, settled)
            : colors.border,
        borderRadius: BorderRadius.circular(size * 0.22),
        border: isGhost
            ? Border.all(color: gamePlayerColor(context, _player), width: 2)
            : null,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Charades, co-op draw and guess
// ---------------------------------------------------------------------------

class CharadesPage extends StatefulWidget {
  const CharadesPage({super.key});

  @override
  State<CharadesPage> createState() => _CharadesState();
}

class _CharadesState extends State<CharadesPage> {
  static const _roundSeconds = 60;
  // Universal prompts only: nothing that needs one side's references.
  static const _prompts = <(String, String)>[
    ('house', 'somewhere you both want to live'),
    ('bicycle', 'two wheels, no engine'),
    ('rain', 'look up and it finds you'),
    ('birthday cake', 'candles, then a wish'),
    ('fishing', 'patience by the water'),
    ('dancing', 'music you can see'),
    ('airplane', 'it crosses the distance'),
    ('garden', 'things grow here slowly'),
    ('snowman', 'built in winter, gone by spring'),
    ('cooking soup', 'a big pot and a long spoon'),
    ('reading', 'a quiet trip without moving'),
    ('swimming', 'the pool, the sea, the splash'),
    ('tent', 'a house you carry'),
    ('train', 'it runs on two long lines'),
    ('sleeping cat', 'curled up, dreaming'),
    ('baking bread', 'flour, heat, patience'),
    ('kite', 'it flies but stays on a string'),
    ('lighthouse', 'it warns the ships at night'),
    ('picnic', 'a blanket and food outside'),
    ('brushing teeth', 'twice a day, minty'),
    ('umbrella', 'it opens when the sky does'),
    ('camera', 'it keeps the moment'),
    ('bridge', 'it joins two sides'),
    ('moon', 'it watches the night shift'),
  ];

  final _random = math.Random();
  final _guessController = TextEditingController();
  // Phase: 0 peek at the prompt, 1 drawing, 2 round revealed.
  int _phase = 0;
  bool _peeked = false;
  int _drawer = 1; // partner draws first, as on the approved board
  int _starter = 1;
  List<int> _deck = [];
  int _deckIndex = 0;
  int _seconds = _roundSeconds;
  int _streak = 0;
  int _score = 0;
  bool _over = false;
  bool _guessedRight = false;
  bool _timedOut = false;
  String? _feedback;
  Timer? _timer;
  // Strokes in normalised 0..1 canvas coordinates so resizes keep the art.
  final List<List<Offset>> _strokes = [];
  final List<int> _strokeTones = []; // 0 cobalt, 1 tangerine, 2 ink
  int _tone = 1;
  final List<String> _recent = [];

  int get _guesser => 1 - _drawer;
  (String, String) get _prompt => _prompts[_deck[_deckIndex % _deck.length]];

  @override
  void initState() {
    super.initState();
    _shuffleDeck();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _guessController.dispose();
    super.dispose();
  }

  void _shuffleDeck() {
    _deck = List.generate(_prompts.length, (i) => i)..shuffle(_random);
    _deckIndex = 0;
  }

  void _startDrawing() {
    setState(() {
      _phase = 1;
      _seconds = _roundSeconds;
      _feedback = null;
    });
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _phase != 1) return;
      setState(() {
        _seconds--;
        if (_seconds <= 0) _endRound(right: false, timedOut: true);
      });
    });
  }

  void _endRound({required bool right, bool timedOut = false}) {
    _timer?.cancel();
    _phase = 2;
    _guessedRight = right;
    _timedOut = timedOut;
    if (right) {
      final points = 100 + _seconds * 10;
      _score += points;
      _streak++;
      _recent.add(
        '${gamePlayerName(_guesser)} guessed "${_prompt.$1}" '
        'with ${_seconds}s left, +$points.',
      );
    } else {
      _streak = 0;
      _recent.add(
        timedOut
            ? 'Time ran out. It was "${_prompt.$1}".'
            : 'Skipped. It was "${_prompt.$1}".',
      );
    }
  }

  void _nextRound() {
    setState(() {
      _drawer = 1 - _drawer;
      _deckIndex++;
      if (_deckIndex >= _deck.length) _shuffleDeck();
      _phase = 0;
      _peeked = false;
      _tone = _drawer;
      _strokes.clear();
      _strokeTones.clear();
      _guessController.clear();
      _seconds = _roundSeconds;
      _feedback = null;
    });
  }

  void _submitGuess() {
    if (_phase != 1) return;
    final guess = _guessController.text.trim().toLowerCase();
    if (guess.isEmpty) return;
    setState(() {
      if (guess == _prompt.$1) {
        _endRound(right: true);
      } else {
        _feedback = 'Not "$guess". Keep drawing, ${gamePlayerName(_drawer)}.';
        _recent.add('${gamePlayerName(_guesser)} guessed "$guess". No.');
        _guessController.clear();
      }
    });
  }

  void _playAgain() {
    _timer?.cancel();
    setState(() {
      _starter = 1 - _starter;
      _drawer = _starter;
      _score = 0;
      _streak = 0;
      _over = false;
      _phase = 0;
      _peeked = false;
      _tone = _drawer;
      _strokes.clear();
      _strokeTones.clear();
      _guessController.clear();
      _seconds = _roundSeconds;
      _feedback = null;
      _shuffleDeck();
      _recent.add('New game. ${gamePlayerName(_drawer)} draws first.');
    });
  }

  String get _timeLabel =>
      '${_seconds ~/ 60}:${(_seconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Charades',
      subtitle: _phase == 1
          ? '${gamePlayerName(_drawer)} draws. '
                '${gamePlayerName(_guesser)} guesses. 60 seconds.'
          : 'Co-op. One draws, the other guesses. 60 seconds a round.',
      howToPlay:
          'The drawer peeks at the prompt, then draws it while the '
          'guesser watches and types guesses. No letters, no numbers. '
          'A right guess scores 100 plus 10 for every second left, '
          'and builds your streak. Roles swap every round.',
      recentTurns: _recent,
      scores: [
        ('Time', _timeLabel),
        ('Streak', '$_streak'),
        ('Score', _fmt(_score)),
      ],
      bannerPlayer: _phase == 0 ? _drawer : _guesser,
      bannerText: _over
          ? 'Game left at ${_fmt(_score)}. Streak $_streak.'
          : switch (_phase) {
              0 =>
                _peeked
                    ? 'Got it, ${gamePlayerName(_drawer)}? Start when ready.'
                    : 'Pass the phone to ${gamePlayerName(_drawer)}. '
                          'No peeking, ${gamePlayerName(_guesser)}.',
              1 =>
                _feedback ??
                    'Your guess, ${gamePlayerName(_guesser)}. '
                        '${gamePlayerName(_drawer)} is drawing.',
              _ =>
                _guessedRight
                    ? 'Got it. It was "${_prompt.$1}".'
                    : _timedOut
                    ? 'Time. It was "${_prompt.$1}".'
                    : 'Skipped. It was "${_prompt.$1}".',
            },
      gameOver: _over,
      onPlayAgain: _playAgain,
      onPassTurn: () {
        if (_over) return 'The game is finished. Play again to restart.';
        if (_phase == 1) {
          setState(() => _endRound(right: false));
          return 'Round skipped. It was "${_prompt.$1}".';
        }
        if (_phase == 2) {
          _nextRound();
          return '${gamePlayerName(_drawer)} draws next.';
        }
        setState(() {
          _recent.add('${gamePlayerName(_drawer)} passed on drawing.');
          _drawer = 1 - _drawer;
          _tone = _drawer;
          _peeked = false;
        });
        return '${gamePlayerName(_drawer)} draws instead.';
      },
      onResign: () {
        if (_over) return 'The game is already finished.';
        _timer?.cancel();
        setState(() {
          _over = true;
          _recent.add('Game left at ${_fmt(_score)}.');
        });
        return 'Game left at ${_fmt(_score)}.';
      },
      board: _phase == 0 && !_over
          ? _peekBoard(context)
          : _drawingBoard(context),
    );
  }

  Widget _peekBoard(BuildContext context) {
    final colors = context.theme.colors;
    return gamePanel(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Center(
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: gamePlayerColor(context, _drawer),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Text(
                gamePlayerName(_drawer)[0],
                style: Nest.ui(
                  26,
                  30,
                  FontWeight.w800,
                  color: _onPartner(_drawer),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            _peeked ? _prompt.$1 : '${gamePlayerName(_drawer)}, your prompt',
            textAlign: TextAlign.center,
            style: Nest.display(
              _peeked ? 40 : 28,
              _peeked ? 44 : 34,
              FontWeight.w800,
              color: colors.foreground,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _peeked
                ? 'Hint for ${gamePlayerName(_guesser)}: ${_prompt.$2}'
                : '${gamePlayerName(_guesser)}, look away for a second.',
            textAlign: TextAlign.center,
            style: Nest.ui(
              15,
              21,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 28),
          _pill(
            context,
            _peeked
                ? 'Start drawing'
                : 'I am ${gamePlayerName(_drawer)}, show me',
            () {
              if (_peeked) {
                _startDrawing();
              } else {
                setState(() => _peeked = true);
              }
            },
          ),
        ],
      ),
      bordered: true,
    );
  }

  Widget _drawingBoard(BuildContext context) {
    final colors = context.theme.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: gamePanel(
            context,
            Stack(
              children: [
                Positioned.fill(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      Offset norm(Offset local) => Offset(
                        (local.dx / constraints.maxWidth).clamp(0, 1),
                        (local.dy / constraints.maxHeight).clamp(0, 1),
                      );
                      return GestureDetector(
                        onPanStart: _phase == 1 && !_over
                            ? (details) => setState(() {
                                _strokes.add([norm(details.localPosition)]);
                                _strokeTones.add(_tone);
                              })
                            : null,
                        onPanUpdate: _phase == 1 && !_over
                            ? (details) => setState(
                                () => _strokes.last.add(
                                  norm(details.localPosition),
                                ),
                              )
                            : null,
                        child: CustomPaint(
                          size: Size.infinite,
                          painter: _SketchPainter(
                            strokes: _strokes,
                            tones: _strokeTones,
                            cobalt: Nest.partnerA(context),
                            tangerine: Nest.partnerB(context),
                            ink: colors.foreground,
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  child: Text(
                    _over
                        ? 'Final drawing'
                        : '${gamePlayerName(_drawer)} is drawing',
                    style: Nest.ui(
                      13,
                      17,
                      FontWeight.w700,
                      color: colors.mutedForeground,
                    ),
                  ),
                ),
              ],
            ),
            bordered: true,
          ),
        ),
        const SizedBox(height: 16),
        if (_phase == 1 && !_over) ...[
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _guessController,
                  autocorrect: false,
                  textCapitalization: TextCapitalization.none,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submitGuess(),
                  style: Nest.ui(
                    17,
                    22,
                    FontWeight.w600,
                    color: colors.foreground,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Your guess…',
                    filled: true,
                    fillColor: colors.muted,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 16,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(999),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              _pill(context, 'Guess', _submitGuess),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Hint: ${_prompt.$2}',
            textAlign: TextAlign.center,
            style: Nest.ui(
              14,
              19,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var tone = 0; tone < 3; tone++) ...[
                if (tone > 0) const SizedBox(width: 10),
                Semantics(
                  button: true,
                  label: ['Cobalt pen', 'Tangerine pen', 'Ink pen'][tone],
                  child: GestureDetector(
                    onTap: () => setState(() => _tone = tone),
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: [
                          Nest.partnerA(context),
                          Nest.partnerB(context),
                          colors.foreground,
                        ][tone],
                        shape: BoxShape.circle,
                        border: _tone == tone
                            ? Border.all(color: colors.foreground, width: 3)
                            : Border.all(color: colors.border),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 18),
              _pill(context, 'Undo', () {
                if (_strokes.isEmpty) return;
                setState(() {
                  _strokes.removeLast();
                  _strokeTones.removeLast();
                });
              }, filled: false),
              const SizedBox(width: 10),
              _pill(context, 'Skip', () {
                setState(() => _endRound(right: false));
              }, filled: false),
            ],
          ),
        ] else if (!_over)
          _pill(
            context,
            'Next round, ${gamePlayerName(_guesser)} draws',
            _nextRound,
          ),
      ],
    );
  }
}

class _SketchPainter extends CustomPainter {
  final List<List<Offset>> strokes;
  final List<int> tones;
  final Color cobalt;
  final Color tangerine;
  final Color ink;
  const _SketchPainter({
    required this.strokes,
    required this.tones,
    required this.cobalt,
    required this.tangerine,
    required this.ink,
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < strokes.length; i++) {
      final paint = Paint()
        ..color = [cobalt, tangerine, ink][tones[i]]
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final points = [
        for (final p in strokes[i])
          Offset(p.dx * size.width, p.dy * size.height),
      ];
      if (points.length == 1) {
        canvas.drawCircle(points.first, 3, paint..style = PaintingStyle.fill);
      } else {
        final path = Path()..moveTo(points.first.dx, points.first.dy);
        for (final point in points.skip(1)) {
          path.lineTo(point.dx, point.dy);
        }
        canvas.drawPath(path, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_SketchPainter old) => true;
}

// ---------------------------------------------------------------------------
// Word Connect, co-op crossword and letter wheel
// ---------------------------------------------------------------------------

class _Puzzle {
  final String letters;
  // (word, row, col, across)
  final List<(String, int, int, bool)> words;
  final List<String> bonus;
  const _Puzzle(this.letters, this.words, this.bonus);

  int get rows =>
      words.map((w) => w.$2 + (w.$4 ? 1 : w.$1.length)).reduce(math.max);
  int get cols =>
      words.map((w) => w.$3 + (w.$4 ? w.$1.length : 1)).reduce(math.max);
}

class WordConnectPage extends StatefulWidget {
  const WordConnectPage({super.key});

  @override
  State<WordConnectPage> createState() => _WordConnectState();
}

class _WordConnectState extends State<WordConnectPage> {
  static const _puzzles = <_Puzzle>[
    // Ten words on a 10 by 9 crossword: the wheel keeps the six letters.
    _Puzzle(
      'HOMEST',
      [
        ('HOME', 0, 0, true),
        ('HOST', 0, 0, false),
        ('SOME', 2, 0, true),
        ('MESH', 2, 2, false),
        ('SHOT', 4, 2, true),
        ('THEM', 4, 5, false),
        ('HOMES', 5, 2, false),
        ('HEM', 5, 5, true),
        ('MOST', 7, 5, true),
        ('STEM', 9, 2, true),
      ],
      ['THOSE', 'MOTH', 'SHOE', 'SET', 'MET'],
    ),
    // Nine words on a 9 by 10 crossword.
    _Puzzle(
      'GARDEN',
      [
        ('GARDEN', 0, 0, true),
        ('GRADE', 0, 0, false),
        ('ANGER', 2, 0, true),
        ('RANGE', 2, 4, false),
        ('DEAR', 3, 0, true),
        ('NEAR', 0, 5, false),
        ('GEAR', 5, 4, true),
        ('AGED', 5, 6, false),
        ('DARE', 8, 6, true),
      ],
      ['DANGER', 'READ', 'END'],
    ),
    // Ten words on a 10 by 9 crossword.
    _Puzzle(
      'STREAM',
      [
        ('STREAM', 0, 0, true),
        ('SMART', 0, 0, false),
        ('MASTER', 0, 5, false),
        ('RATE', 0, 2, false),
        ('TEARS', 4, 0, true),
        ('REAM', 4, 3, false),
        ('REST', 5, 5, true),
        ('TEAM', 5, 8, false),
        ('ARMS', 6, 3, true),
        ('SEAT', 6, 6, false),
      ],
      ['MEAT', 'MATES', 'TEAR'],
    ),
  ];

  final _random = math.Random();
  int _level = 0;
  int _player = 0;
  int _starter = 0;
  // Word -> who found it. Bonus words found, same shape.
  final Map<String, int> _found = {};
  final Map<String, int> _bonusFound = {};
  // Wheel order (indexes into puzzle letters) and the tapped sequence.
  List<int> _wheel = [];
  final List<int> _picked = []; // positions in _wheel
  bool _over = false;
  bool _resigned = false;
  String? _feedback;
  final List<String> _recent = [];

  _Puzzle get _puzzle => _puzzles[_level % _puzzles.length];
  int get _left => _puzzle.words.length - _found.length;
  int _wordsFor(int player) =>
      _found.values.where((finder) => finder == player).length;
  String get _currentWord =>
      [for (final pos in _picked) _puzzle.letters[_wheel[pos]]].join();

  @override
  void initState() {
    super.initState();
    _resetWheel();
  }

  void _resetWheel() {
    _wheel = List.generate(_puzzle.letters.length, (i) => i)..shuffle(_random);
    _picked.clear();
  }

  void _loadLevel(int level) {
    _level = level;
    _found.clear();
    _bonusFound.clear();
    _over = false;
    _resigned = false;
    _feedback = null;
    _resetWheel();
  }

  void _playAgain() {
    setState(() {
      _starter = 1 - _starter;
      _player = _starter;
      // A finished crossword rolls into the next one; a resigned one retries.
      _loadLevel(_resigned ? _level : _level + 1);
      _recent.add(
        'Crossword ${_level + 1}. ${gamePlayerName(_starter)} starts.',
      );
    });
  }

  void _tapLetter(int pos) {
    if (_over) return;
    setState(() {
      if (_picked.isNotEmpty && _picked.last == pos) {
        _picked.removeLast();
        return;
      }
      if (_picked.contains(pos)) return;
      _picked.add(pos);
      _feedback = null;
      _checkWord();
    });
  }

  void _checkWord() {
    final word = _currentWord;
    final isTarget = _puzzle.words.any((w) => w.$1 == word);
    if (isTarget && !_found.containsKey(word)) {
      _found[word] = _player;
      _feedback = '${gamePlayerName(_player)} found $word.';
      _recent.add(_feedback!);
      _picked.clear();
      if (_left == 0) {
        _over = true;
        _recent.add('Crossword complete together.');
      } else {
        _player = 1 - _player;
      }
      return;
    }
    if (_puzzle.bonus.contains(word) && !_bonusFound.containsKey(word)) {
      _bonusFound[word] = _player;
      _feedback = 'Bonus word $word. Nice, ${gamePlayerName(_player)}.';
      _recent.add(_feedback!);
      _picked.clear();
    }
  }

  void _submit() {
    if (_over || _picked.isEmpty) return;
    // Matches land the moment the last letter is tapped, so anything
    // still standing here is not on the board.
    setState(() {
      _feedback =
          _found.containsKey(_currentWord) ||
              _bonusFound.containsKey(_currentWord)
          ? '$_currentWord is already found.'
          : '$_currentWord is not on this crossword.';
      _picked.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Word Connect',
      subtitle: 'Co-op. One wheel, one crossword, two brains.',
      howToPlay:
          'Tap letters on the wheel to spell a word, then tap the '
          'word to send it. Found words fill the crossword in the '
          'colour of whoever found them, and the turn passes. '
          'Bonus words count too. Clear the whole crossword together.',
      recentTurns: _recent,
      scores: [
        ('${Couple.selfName} words', '${_wordsFor(0)}'),
        ('${Couple.partnerName} words', '${_wordsFor(1)}'),
        ('Left', '$_left'),
      ],
      bannerPlayer: _player,
      bannerText: _over
          ? _resigned
                ? 'Crossword left with $_left '
                      '${_left == 1 ? 'word' : 'words'} unfound.'
                : 'Crossword complete. '
                      '${_wordsFor(0)} to ${_wordsFor(1)}, '
                      '${_bonusFound.length} bonus.'
          : _feedback ??
                'Your word, ${gamePlayerName(_player)}. '
                    '$_left to find.',
      gameOver: _over,
      onPlayAgain: _playAgain,
      onPassTurn: () {
        if (_over) return 'The crossword is finished. Play again for more.';
        setState(() {
          _picked.clear();
          _feedback = null;
          _recent.add('${gamePlayerName(_player)} passed the wheel.');
          _player = 1 - _player;
        });
        return 'Wheel passed to ${gamePlayerName(_player)}.';
      },
      onResign: () {
        if (_over) return 'The crossword is already finished.';
        setState(() {
          _over = true;
          _resigned = true;
          _picked.clear();
          _recent.add('Crossword left with $_left words unfound.');
        });
        return 'Crossword left. The missing words are showing.';
      },
      board: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: _crossword(context)),
          const SizedBox(height: 14),
          _currentWordBar(context),
          const SizedBox(height: 12),
          _wheelWidget(context),
        ],
      ),
    );
  }

  Widget _crossword(BuildContext context) {
    final colors = context.theme.colors;
    final puzzle = _puzzle;
    // Cell letter, and who coloured it (first finder keeps the cell).
    final letters = <(int, int), String>{};
    final owners = <(int, int), int>{};
    for (final (word, row, col, across) in puzzle.words) {
      final finder = _found[word];
      for (var i = 0; i < word.length; i++) {
        final pos = (row + (across ? 0 : i), col + (across ? i : 0));
        letters[pos] = word[i];
        if (finder != null) owners.putIfAbsent(pos, () => finder);
      }
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 4.0;
        final cell = math.min(
          (constraints.maxWidth - gap * (puzzle.cols - 1)) / puzzle.cols,
          (constraints.maxHeight - gap * (puzzle.rows - 1)) / puzzle.rows,
        );
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var r = 0; r < puzzle.rows; r++) ...[
                if (r > 0) const SizedBox(height: gap),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var c = 0; c < puzzle.cols; c++) ...[
                      if (c > 0) const SizedBox(width: gap),
                      if (!letters.containsKey((r, c)))
                        SizedBox(width: cell, height: cell)
                      else
                        Container(
                          width: cell,
                          height: cell,
                          decoration: BoxDecoration(
                            color: owners.containsKey((r, c))
                                ? gamePlayerColor(context, owners[(r, c)]!)
                                : colors.muted,
                            borderRadius: BorderRadius.circular(cell * 0.25),
                            border: owners.containsKey((r, c))
                                ? null
                                : Border.all(color: colors.border),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            owners.containsKey((r, c)) || _resigned
                                ? letters[(r, c)]!
                                : '',
                            style: Nest.display(
                              cell * 0.52,
                              cell * 0.6,
                              FontWeight.w800,
                              color: owners.containsKey((r, c))
                                  ? _onPartner(owners[(r, c)]!)
                                  : colors.mutedForeground,
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _currentWordBar(BuildContext context) {
    final colors = context.theme.colors;
    final word = _currentWord;
    return Row(
      children: [
        _pill(context, 'Shuffle', () {
          if (_over) return;
          setState(_resetWheel);
        }, filled: false),
        const SizedBox(width: 10),
        Expanded(
          child: Semantics(
            button: true,
            label: word.isEmpty ? 'Current word, empty' : 'Send word $word',
            child: GestureDetector(
              onTap: _submit,
              child: Container(
                height: 48,
                decoration: BoxDecoration(
                  color: word.isEmpty
                      ? colors.muted
                      : gamePlayerColor(context, _player),
                  borderRadius: BorderRadius.circular(999),
                ),
                alignment: Alignment.center,
                child: Text(
                  word.isEmpty ? 'Tap letters to spell' : word,
                  style: word.isEmpty
                      ? Nest.ui(
                          15,
                          19,
                          FontWeight.w600,
                          color: colors.mutedForeground,
                        )
                      : Nest.display(
                          22,
                          26,
                          FontWeight.w800,
                          color: _onPartner(_player),
                        ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        _pill(context, 'Clear', () {
          if (_picked.isEmpty) return;
          setState(_picked.clear);
        }, filled: false),
      ],
    );
  }

  Widget _wheelWidget(BuildContext context) {
    final colors = context.theme.colors;
    const size = 168.0;
    final count = _wheel.length;
    // Bigger crosswords take the room: the wheel is smaller than it was and
    // its tiles shrink with the letter count, so a longer wheel never
    // overlaps itself.
    final letterSize = math.min(
      46.0,
      2 * math.pi * (size / 2 - 14) / (count * 1.15),
    );
    return Center(
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          children: [
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  color: colors.muted,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            for (var pos = 0; pos < count; pos++)
              Positioned(
                left:
                    size / 2 +
                    (size / 2 - letterSize / 2 - 10) *
                        math.cos(-math.pi / 2 + pos * 2 * math.pi / count) -
                    letterSize / 2,
                top:
                    size / 2 +
                    (size / 2 - letterSize / 2 - 10) *
                        math.sin(-math.pi / 2 + pos * 2 * math.pi / count) -
                    letterSize / 2,
                child: Semantics(
                  button: true,
                  label: 'Letter ${_puzzle.letters[_wheel[pos]]}',
                  child: GestureDetector(
                    onTap: () => _tapLetter(pos),
                    child: Container(
                      width: letterSize,
                      height: letterSize,
                      decoration: BoxDecoration(
                        color: _picked.contains(pos)
                            ? gamePlayerColor(context, _player)
                            : colors.background,
                        shape: BoxShape.circle,
                        border: Border.all(color: colors.border),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        _puzzle.letters[_wheel[pos]],
                        style: Nest.display(
                          letterSize * 0.5,
                          letterSize * 0.58,
                          FontWeight.w800,
                          color: _picked.contains(pos)
                              ? _onPartner(_player)
                              : colors.foreground,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            Center(
              child: Text(
                '${_bonusFound.length}',
                style: Nest.display(
                  20,
                  24,
                  FontWeight.w800,
                  color: colors.mutedForeground,
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: size / 2 + 16,
              child: Text(
                'bonus',
                textAlign: TextAlign.center,
                style: Nest.ui(
                  12,
                  15,
                  FontWeight.w600,
                  color: colors.mutedForeground,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Darts 301, versus countdown
// ---------------------------------------------------------------------------

/// Standard board order, clockwise from the top.
const _dartOrder = [
  20,
  1,
  18,
  4,
  13,
  6,
  10,
  15,
  2,
  17,
  3,
  19,
  7,
  16,
  8,
  11,
  14,
  9,
  12,
  5,
];

/// Score for a dart landing at [rel], in units of the playing radius
/// (double ring outer edge = 1). Returns (points, label).
(int, String) _dartScore(Offset rel) {
  final radius = rel.distance;
  if (radius <= 0.07) return (50, 'Bullseye');
  if (radius <= 0.16) return (25, 'Outer bull');
  if (radius > 1) return (0, 'Miss');
  var degrees = math.atan2(rel.dy, rel.dx) * 180 / math.pi; // 0 = east
  degrees = (degrees + 90 + 9) % 360; // 20 sits at the top
  final base = _dartOrder[(degrees ~/ 18) % 20];
  if (radius >= 0.90) return (base * 2, 'Double $base');
  if (radius >= 0.52 && radius <= 0.62) return (base * 3, 'Treble $base');
  return (base, '$base');
}

class Darts301Page extends StatefulWidget {
  const Darts301Page({super.key});

  @override
  State<Darts301Page> createState() => _Darts301State();
}

class _Darts301State extends State<Darts301Page>
    with SingleTickerProviderStateMixin {
  final _random = math.Random();
  late final AnimationController _aim;
  List<int> _left = [301, 301];
  int _player = 0;
  int _starter = 0;
  int _dartsLeft = 3;
  int _turnStart = 301;
  int _turnScore = 0;
  // Landing spots per player, in playing-radius units from the centre.
  final Map<int, List<Offset>> _marks = {0: [], 1: []};
  double _phase = 0;
  bool _over = false;
  int? _winner;
  String? _lastThrow;
  final List<String> _recent = [];

  @override
  void initState() {
    super.initState();
    _aim = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 5),
    )..repeat();
    _aim.addListener(() {
      if (mounted && !_over) setState(() {});
    });
  }

  @override
  void dispose() {
    _aim.dispose();
    super.dispose();
  }

  /// The aim drifts in a lissajous over the board; timing the tap is
  /// the skill, exactly as the approved board puts it: aim settles,
  /// then tap.
  Offset get _aimPoint {
    final t = _aim.value * 2 * math.pi;
    return Offset(
      0.78 * math.sin(2 * t + _phase),
      0.78 * math.sin(3 * t + _phase * 1.7),
    );
  }

  void _throw() {
    if (_over) return;
    // A little scatter so no two throws land the same.
    final scatter = Offset(
      (_random.nextDouble() - 0.5) * 0.05,
      (_random.nextDouble() - 0.5) * 0.05,
    );
    final landing = _aimPoint + scatter;
    final (points, label) = _dartScore(landing);
    setState(() {
      if (_dartsLeft == 3) _marks[_player] = [];
      _marks[_player]!.add(landing);
      _dartsLeft--;
      _turnScore += points;
      _phase = _random.nextDouble() * 2 * math.pi;
      final remaining = _left[_player] - points;
      _lastThrow = '${gamePlayerName(_player)} hit $label.';
      if (remaining == 0) {
        _left[_player] = 0;
        _over = true;
        _winner = _player;
        _recent.add('${gamePlayerName(_player)} checked out on $label.');
        return;
      }
      if (remaining < 0 || remaining == 1) {
        // Bust: the whole turn comes back off the board.
        _left[_player] = _turnStart;
        _recent.add(
          '${gamePlayerName(_player)} bust on $label. '
          'Back to $_turnStart.',
        );
        _lastThrow = 'Bust. ${gamePlayerName(_player)} is back to $_turnStart.';
        _endTurn();
        return;
      }
      _left[_player] = remaining;
      if (_dartsLeft == 0) {
        _recent.add(
          '${gamePlayerName(_player)} scored $_turnScore. '
          '${_left[_player]} left.',
        );
        _endTurn();
      }
    });
  }

  void _endTurn() {
    _player = 1 - _player;
    _dartsLeft = 3;
    _turnScore = 0;
    _turnStart = _left[_player];
  }

  void _playAgain() {
    setState(() {
      _starter = 1 - _starter;
      _player = _starter;
      _left = [301, 301];
      _dartsLeft = 3;
      _turnScore = 0;
      _turnStart = 301;
      _marks[0] = [];
      _marks[1] = [];
      _over = false;
      _winner = null;
      _lastThrow = null;
      _recent.add('New leg. ${gamePlayerName(_starter)} throws first.');
    });
  }

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Darts 301',
      subtitle: 'Versus. Count down to exactly zero.',
      howToPlay:
          'Three darts a turn. The aim drifts over the board; tap '
          'anywhere on it to throw where the aim sits. Doubles and '
          'trebles count, bullseye is 50. Land on exactly zero to '
          'win. Go below zero, or leave yourself 1, and the turn '
          'busts back to where it started.',
      recentTurns: _recent,
      scores: [
        ('${Couple.selfName} left', '${_left[0]}'),
        ('${Couple.partnerName} left', '${_left[1]}'),
        ('Darts', '$_dartsLeft'),
      ],
      bannerPlayer: _over ? (_winner ?? _player) : _player,
      bannerText: _over
          ? '${gamePlayerName(_winner ?? _player)} takes the leg. '
                '${_left[0]} to ${_left[1]}.'
          : _lastThrow == null
          ? 'Your throw, ${gamePlayerName(_player)}. '
                'Aim settles, then tap.'
          : '$_lastThrow ${gamePlayerName(_player)} to throw, '
                '$_dartsLeft ${_dartsLeft == 1 ? 'dart' : 'darts'} left.',
      gameOver: _over,
      onPlayAgain: _playAgain,
      onPassTurn: () {
        if (_over) return 'The leg is finished. Play again for another.';
        setState(() {
          _recent.add(
            '${gamePlayerName(_player)} passed with '
            '$_dartsLeft ${_dartsLeft == 1 ? 'dart' : 'darts'} unthrown.',
          );
          _lastThrow = '${gamePlayerName(_player)} passed.';
          _endTurn();
        });
        return '${gamePlayerName(_player)} to throw.';
      },
      onResign: () {
        if (_over) return 'The leg is already finished.';
        setState(() {
          _over = true;
          _winner = 1 - _player;
          _recent.add(
            '${gamePlayerName(_player)} resigned. '
            '${gamePlayerName(_winner!)} takes the leg.',
          );
        });
        return '${gamePlayerName(_winner!)} takes the leg.';
      },
      board: Center(
        child: AspectRatio(
          aspectRatio: 1,
          child: Semantics(
            button: true,
            label: 'Dartboard. Tap to throw.',
            child: GestureDetector(
              onTap: _throw,
              child: CustomPaint(
                size: Size.infinite,
                painter: _DartboardPainter(
                  marks: _marks,
                  aim: _over ? null : _aimPoint,
                  aimColor: gamePlayerColor(context, _player),
                  cobalt: Nest.partnerA(context),
                  tangerine: Nest.partnerB(context),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DartboardPainter extends CustomPainter {
  final Map<int, List<Offset>> marks;
  final Offset? aim;
  final Color aimColor;
  final Color cobalt;
  final Color tangerine;
  const _DartboardPainter({
    required this.marks,
    required this.aim,
    required this.aimColor,
    required this.cobalt,
    required this.tangerine,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outer = size.shortestSide / 2;
    final play = outer * 0.86; // playing radius, numbers sit outside it
    final black = Paint()..color = Nest.n900;
    canvas.drawCircle(center, outer, black);

    void wedge(double innerR, double outerR, int segment, Color color) {
      final start = -math.pi / 2 + (segment - 0.5) * math.pi / 10;
      const sweep = math.pi / 10;
      final path = Path()
        ..arcTo(
          Rect.fromCircle(center: center, radius: outerR),
          start,
          sweep,
          false,
        )
        ..arcTo(
          Rect.fromCircle(center: center, radius: innerR),
          start + sweep,
          -sweep,
          false,
        )
        ..close();
      canvas.drawPath(path, Paint()..color = color);
    }

    for (var segment = 0; segment < 20; segment++) {
      final single = segment.isEven ? Nest.n900 : Nest.n100;
      final ring = segment.isEven ? cobalt : tangerine;
      wedge(play * 0.16, play * 0.52, segment, single);
      wedge(play * 0.52, play * 0.62, segment, ring); // treble
      wedge(play * 0.62, play * 0.90, segment, single);
      wedge(play * 0.90, play, segment, ring); // double
      final angle = -math.pi / 2 + segment * math.pi / 10;
      final label = TextPainter(
        text: TextSpan(
          text: '${_dartOrder[segment]}',
          style: Nest.ui(
            outer * 0.085,
            outer * 0.1,
            FontWeight.w700,
            color: Nest.n0,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final at =
          center + Offset(math.cos(angle), math.sin(angle)) * (outer * 0.93);
      label.paint(canvas, at - Offset(label.width / 2, label.height / 2));
    }
    canvas.drawCircle(center, play * 0.16, Paint()..color = tangerine);
    canvas.drawCircle(center, play * 0.07, Paint()..color = cobalt);

    // Darts already thrown, in each thrower's colour.
    for (final player in [0, 1]) {
      for (final mark in marks[player] ?? const <Offset>[]) {
        final at = center + mark * play;
        canvas.drawCircle(at, outer * 0.022, Paint()..color = Nest.n0);
        canvas.drawCircle(
          at,
          outer * 0.016,
          Paint()..color = player == 0 ? cobalt : tangerine,
        );
      }
    }

    final aimPoint = aim;
    if (aimPoint != null) {
      final at = center + aimPoint * play;
      final ringPaint = Paint()
        ..color = aimColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3;
      // Dashed aim ring, as drawn on the approved board.
      const dashes = 10;
      for (var i = 0; i < dashes; i += 2) {
        canvas.drawArc(
          Rect.fromCircle(center: at, radius: outer * 0.055),
          i * 2 * math.pi / dashes,
          2 * math.pi / dashes,
          false,
          ringPaint,
        );
      }
      canvas.drawCircle(at, 3.5, Paint()..color = aimColor);
    }
  }

  @override
  bool shouldRepaint(_DartboardPainter old) => true;
}
