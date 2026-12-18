/// 2048, co-op shared board.
library;

import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../format.dart';
import 'game_shell.dart';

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
        '${gained > 0 ? ', +${formatNumber(gained)}' : ''}.',
      );
      _spawn();
      _turn = 1 - _turn;
      if (!_anyMove()) {
        _over = true;
        _recent.add('No moves left. Final score ${formatNumber(_score)}.');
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
      scores: [('Score', formatNumber(_score)), ('Best tile', '$_bestTile')],
      bannerPlayer: _turn,
      bannerText: _over
          ? _resigned
                ? 'Board left at ${formatNumber(_score)}. Best tile $_bestTile.'
                : 'No moves left. ${formatNumber(_score)} together, best tile $_bestTile.'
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
        return 'Board left at ${formatNumber(_score)}.';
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
                            : gameNumberTile(context, value, cell),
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
