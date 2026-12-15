import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'demo_data.dart';
import 'game_boards.dart';
import 'shikaku_logic.dart';
import 'theme.dart';

/// Game boards batch 5: Shikaku, game 17, raised by Umar from the
/// Offline Games study. Co-op rectangle partition: drag a rectangle
/// around a numbered clue, its area must equal the clue, together the
/// rectangles cover the board exactly. Rectangles keep the colour of
/// whoever placed them. Same shell, standard menu, no nav in game.
/// shortcut: local pass-and-play on one device, wire to the Rust
/// realtime backend so partners solve from their own phones.

enum _Difficulty {
  easy('Easy', 5, 8, 4),
  medium('Medium', 7, 12, 6),
  hard('Hard', 9, 18, 9);

  final String label;
  final int size;
  final int maxArea;
  final int averageArea;
  const _Difficulty(this.label, this.size, this.maxArea, this.averageArea);
}

class _Placed {
  final ShikakuRect rect;
  final int player;
  const _Placed(this.rect, this.player);
}

class ShikakuPage extends StatefulWidget {
  const ShikakuPage({super.key});

  @override
  State<ShikakuPage> createState() => _ShikakuState();
}

class _ShikakuState extends State<ShikakuPage> {
  final _random = math.Random();
  _Difficulty _difficulty = _Difficulty.easy;
  late ShikakuPuzzle _puzzle;
  final List<_Placed> _placed = [];
  final List<String> _turns = [];
  int _player = 0;
  int _hints = 0;
  String? _feedback;
  ShikakuRect? _hintRect;
  // Drag in progress, in cells.
  (int, int)? _dragStart;
  (int, int)? _dragEnd;

  @override
  void initState() {
    super.initState();
    _newPuzzle(_difficulty);
  }

  void _newPuzzle(_Difficulty difficulty) {
    _difficulty = difficulty;
    _puzzle = generateShikaku(
      difficulty.size,
      difficulty.maxArea,
      difficulty.averageArea,
      _random,
    );
    _placed.clear();
    _turns.clear();
    _player = 0;
    _hints = 0;
    _feedback = null;
    _hintRect = null;
    _dragStart = null;
    _dragEnd = null;
  }

  bool get _solved => isShikakuSolved(
    [for (final p in _placed) p.rect],
    _puzzle.clues,
    _puzzle.size,
  );

  int _placedBy(int player) => _placed.where((p) => p.player == player).length;

  ShikakuRect? get _preview {
    final start = _dragStart;
    final end = _dragEnd;
    if (start == null || end == null) return null;
    final x = math.min(start.$1, end.$1);
    final y = math.min(start.$2, end.$2);
    return ShikakuRect(
      x,
      y,
      (start.$1 - end.$1).abs() + 1,
      (start.$2 - end.$2).abs() + 1,
    );
  }

  (int, int) _cellAt(Offset local, double boardSize) {
    final cell = boardSize / _puzzle.size;
    return (
      (local.dx / cell).floor().clamp(0, _puzzle.size - 1),
      (local.dy / cell).floor().clamp(0, _puzzle.size - 1),
    );
  }

  void _release() {
    final rect = _preview;
    _dragStart = null;
    _dragEnd = null;
    if (rect == null || _solved) {
      setState(() {});
      return;
    }
    // A tap on a placed rectangle removes it, whoever placed it.
    if (rect.area == 1) {
      final hit = _placed.indexWhere(
        (p) => p.rect.containsCell(rect.x, rect.y),
      );
      if (hit >= 0) {
        final removed = _placed.removeAt(hit);
        _turns.add('${gamePlayerName(_player)} lifted a ${removed.rect.area}.');
        _feedback = 'Rectangle lifted. Drag to redraw it.';
        setState(() {});
        return;
      }
    }
    final inside = cluesIn(rect, _puzzle.clues);
    if (inside.isEmpty) {
      _feedback = 'That rectangle holds no clue. Every rectangle needs one.';
    } else if (inside.length > 1) {
      _feedback = 'That holds ${inside.length} clues. One clue per rectangle.';
    } else if (rect.area != inside.single.area) {
      _feedback =
          'That clue wants ${inside.single.area} cells, '
          'you drew ${rect.area}.';
    } else if (_placed.any((p) => p.rect.overlaps(rect))) {
      _feedback = 'That overlaps a rectangle already placed.';
    } else {
      _placed.add(_Placed(rect, _player));
      _hintRect = null;
      _turns.add(
        '${gamePlayerName(_player)} placed the ${rect.area} '
        '(${rect.w} by ${rect.h}).',
      );
      _feedback = null;
      if (!_solved) _player = 1 - _player;
    }
    setState(() {});
  }

  void _undo() {
    if (_placed.isEmpty) return;
    final removed = _placed.removeLast();
    _player = removed.player;
    _feedback = 'Undone. ${gamePlayerName(_player)} draws again.';
    setState(() {});
  }

  void _hint() {
    final hint = shikakuHint(_puzzle, [for (final p in _placed) p.rect]);
    if (hint == null) return;
    _hints++;
    _hintRect = hint;
    _feedback = 'One rectangle is outlined. Drag over it to place it.';
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final solved = _solved;
    return GameShell(
      title: 'Shikaku',
      subtitle: 'Co-op · one board, two colours',
      howToPlay:
          'Drag a rectangle around a numbered clue. The rectangle must '
          'cover exactly that many cells and hold no other clue. Together '
          'your rectangles must cover the whole board with no gaps and no '
          'overlaps. Tap a placed rectangle to lift it. You take turns '
          'placing, and each rectangle keeps the colour of whoever drew it.',
      recentTurns: _turns,
      scores: [
        ('Placed', '${_placed.length} of ${_puzzle.clues.length}'),
        (Demo.selfName, '${_placedBy(0)}'),
        (Demo.partnerName, '${_placedBy(1)}'),
      ],
      bannerPlayer: _player,
      bannerText: solved
          ? 'Solved together${_hints == 0 ? ', no hints' : ', $_hints hint${_hints == 1 ? '' : 's'}'}. '
                '${Demo.selfName} ${_placedBy(0)}, ${Demo.partnerName} ${_placedBy(1)}.'
          : _feedback ??
                '${gamePlayerName(_player)}, drag a rectangle around a clue.',
      gameOver: solved,
      onPlayAgain: () => setState(() => _newPuzzle(_difficulty)),
      onPassTurn: () {
        if (solved) return 'Already solved. Play again for a new board.';
        setState(() => _player = 1 - _player);
        _turns.add('${gamePlayerName(1 - _player)} passed.');
        return '${gamePlayerName(_player)} to draw.';
      },
      onResign: () {
        setState(() => _newPuzzle(_difficulty));
        return 'Board cleared. Fresh puzzle, same size.';
      },
      board: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              for (final difficulty in _Difficulty.values) ...[
                if (difficulty != _Difficulty.easy) const SizedBox(width: 8),
                Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _newPuzzle(difficulty)),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: difficulty == _difficulty
                            ? colors.foreground
                            : colors.muted,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '${difficulty.label} ${difficulty.size}×${difficulty.size}',
                        style: Nest.ui(
                          14,
                          18,
                          FontWeight.w700,
                          color: difficulty == _difficulty
                              ? colors.background
                              : colors.foreground,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: 1,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final boardSize = constraints.maxWidth;
                    return GestureDetector(
                      onPanStart: (d) => setState(() {
                        _dragStart = _cellAt(d.localPosition, boardSize);
                        _dragEnd = _dragStart;
                      }),
                      onPanUpdate: (d) => setState(
                        () => _dragEnd = _cellAt(d.localPosition, boardSize),
                      ),
                      onPanEnd: (_) => _release(),
                      onTapDown: (d) {
                        final cell = _cellAt(d.localPosition, boardSize);
                        _dragStart = cell;
                        _dragEnd = cell;
                        _release();
                      },
                      child: CustomPaint(
                        size: Size.square(boardSize),
                        painter: _ShikakuPainter(
                          puzzle: _puzzle,
                          placed: _placed,
                          preview: _preview,
                          previewPlayer: _player,
                          hint: _hintRect,
                          colors: colors,
                          partnerA: Nest.partnerA(context),
                          partnerB: Nest.partnerB(context),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: _action(colors, 'Undo', _undo)),
              const SizedBox(width: 8),
              Expanded(child: _action(colors, 'Hint', _hint)),
              const SizedBox(width: 8),
              Expanded(
                child: _action(
                  colors,
                  'New puzzle',
                  () => setState(() => _newPuzzle(_difficulty)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _action(FColors colors, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: colors.muted,
          borderRadius: BorderRadius.circular(999),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: Nest.ui(15, 19, FontWeight.w700, color: colors.foreground),
        ),
      ),
    );
  }
}

class _ShikakuPainter extends CustomPainter {
  final ShikakuPuzzle puzzle;
  final List<_Placed> placed;
  final ShikakuRect? preview;
  final int previewPlayer;
  final ShikakuRect? hint;
  final FColors colors;
  final Color partnerA;
  final Color partnerB;

  const _ShikakuPainter({
    required this.puzzle,
    required this.placed,
    required this.preview,
    required this.previewPlayer,
    required this.hint,
    required this.colors,
    required this.partnerA,
    required this.partnerB,
  });

  Color _playerColor(int player) => player == 0 ? partnerA : partnerB;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / puzzle.size;
    final board = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(20),
    );
    canvas.drawRRect(board, Paint()..color = colors.muted);
    canvas.save();
    canvas.clipRRect(board);

    // Placed rectangles, tinted by whoever drew them.
    for (final p in placed) {
      final rect = Rect.fromLTWH(
        p.rect.x * cell,
        p.rect.y * cell,
        p.rect.w * cell,
        p.rect.h * cell,
      );
      canvas.drawRect(
        rect,
        Paint()..color = _playerColor(p.player).withValues(alpha: 0.22),
      );
      canvas.drawRect(
        rect.deflate(1.25),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = _playerColor(p.player),
      );
    }

    // Grid.
    final grid = Paint()
      ..strokeWidth = 1
      ..color = colors.border;
    for (var i = 1; i < puzzle.size; i++) {
      canvas.drawLine(Offset(i * cell, 0), Offset(i * cell, size.height), grid);
      canvas.drawLine(Offset(0, i * cell), Offset(size.width, i * cell), grid);
    }

    // Hint outline.
    final hintRect = hint;
    if (hintRect != null) {
      canvas.drawRect(
        Rect.fromLTWH(
          hintRect.x * cell,
          hintRect.y * cell,
          hintRect.w * cell,
          hintRect.h * cell,
        ).deflate(2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = colors.foreground,
      );
    }

    // Drag preview in the current player's colour.
    final previewRect = preview;
    if (previewRect != null) {
      final rect = Rect.fromLTWH(
        previewRect.x * cell,
        previewRect.y * cell,
        previewRect.w * cell,
        previewRect.h * cell,
      );
      canvas.drawRect(
        rect,
        Paint()..color = _playerColor(previewPlayer).withValues(alpha: 0.3),
      );
      canvas.drawRect(
        rect.deflate(1.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = _playerColor(previewPlayer),
      );
    }

    // Clues on top of everything.
    for (final clue in puzzle.clues) {
      final placedRect = placed
          .where((p) => p.rect.containsCell(clue.x, clue.y))
          .firstOrNull;
      final painter = TextPainter(
        text: TextSpan(
          text: '${clue.area}',
          style: Nest.display(
            cell * 0.42,
            cell * 0.42,
            FontWeight.w800,
            color: placedRect == null
                ? colors.foreground
                : _playerColor(placedRect.player),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(
        canvas,
        Offset(
          clue.x * cell + (cell - painter.width) / 2,
          clue.y * cell + (cell - painter.height) / 2,
        ),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ShikakuPainter old) => true;
}
