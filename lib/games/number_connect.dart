/// Number Connect, competitive merge race, local version.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../format.dart';
import '../session.dart';
import '../theme.dart';
import 'game_shell.dart';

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

  String get _clock => formatClock(_secondsLeft);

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
                                  child: gameNumberTile(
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
