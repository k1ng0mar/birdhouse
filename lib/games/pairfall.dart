/// Pairfall, co-op falling blocks.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../format.dart';
import 'game_shell.dart';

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
      _recent.add('Stack topped out at ${formatNumber(_score)}.');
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
          '+${formatNumber(points)}.';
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
        ('Score', formatNumber(_score)),
        ('Best', formatNumber(math.max(_best, _score))),
        ('Lines', '$_lines'),
      ],
      bannerPlayer: _player,
      bannerText: _over
          ? _resigned
                ? 'Stack left at ${formatNumber(_score)}, $_lines lines together.'
                : 'Topped out. ${formatNumber(_score)} together, $_lines lines.'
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
        return 'Stack left at ${formatNumber(_score)}.';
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
