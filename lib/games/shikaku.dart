/// Shikaku, co-op rectangle partition (game 17): drag a rectangle around a
/// numbered clue, its area must equal the clue, and together the rectangles
/// cover the board exactly. Rectangles keep the colour of whoever placed
/// them. Boards grow in both directions: Easy 5×6, Medium 7×8, Hard 8×9.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';
import 'shikaku_logic.dart';

enum _Difficulty {
  easy('Easy', 5, 6, 8, 4),
  medium('Medium', 7, 8, 12, 6),
  hard('Hard', 8, 9, 16, 8);

  final String label;

  /// Board cells across and down; not square, so each board keeps cells
  /// the same size on both axes.
  final int width;
  final int height;

  final int maxArea;
  final int averageArea;
  const _Difficulty(
    this.label,
    this.width,
    this.height,
    this.maxArea,
    this.averageArea,
  );
}

class _Placed {
  final ShikakuRect rect;
  final int player;
  const _Placed(this.rect, this.player);
}

class ShikakuPage extends StatefulWidget {
  const ShikakuPage({super.key, this.link});

  /// Non-null when the board is played from two phones.
  final GameLink? link;

  @override
  State<ShikakuPage> createState() => _ShikakuState();
}

class _ShikakuState extends State<ShikakuPage> {
  static const _kind = 'shikaku';
  final _random = math.Random();
  _Difficulty _difficulty = _Difficulty.easy;
  late ShikakuPuzzle _puzzle;
  final List<_Placed> _placed = [];
  final List<String> _turns = [];
  int _player = 0;
  int _hints = 0;
  bool _over = false;
  String? _feedback;
  ShikakuRect? _hintRect;
  // Drag in progress, in cells.
  (int, int)? _dragStart;
  (int, int)? _dragEnd;
  GameLink? _link;

  @override
  void initState() {
    super.initState();
    _newPuzzle(_difficulty);
    _link = widget.link;
    _bind();
  }

  @override
  void didUpdateWidget(ShikakuPage old) {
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
    super.dispose();
  }

  void _bind() {
    final link = _link;
    if (link == null) return;
    _load();
    link.addListener(_onLink);
  }

  void _onLink() {
    if (!mounted) return;
    setState(_load);
  }

  void _newPuzzle(_Difficulty difficulty) {
    _difficulty = difficulty;
    _puzzle = generateShikaku(
      difficulty.width,
      difficulty.height,
      difficulty.maxArea,
      difficulty.averageArea,
      _random,
    );
    _placed.clear();
    _turns.clear();
    _player = 0;
    _hints = 0;
    _over = false;
    _feedback = null;
    _hintRect = null;
    _dragStart = null;
    _dragEnd = null;
  }

  // --- linked game: the server's state, the host's 0 ---

  Map<String, dynamic> _wire() {
    final flip = _link != null && !_link!.isHost;
    int f(int p) => flip ? 1 - p : p;
    return {
      'difficulty': _difficulty.index,
      'puzzle': [
        _puzzle.width,
        _puzzle.height,
        [for (final c in _puzzle.clues) [c.x, c.y, c.area]],
        [for (final r in _puzzle.solution) [r.x, r.y, r.w, r.h]],
      ],
      'placed': [
        for (final p in _placed)
          [p.rect.x, p.rect.y, p.rect.w, p.rect.h, f(p.player)],
      ],
      'player': f(_player),
      'over': _over,
    };
  }

  /// Redraws from the server's state, in this phone's colours.
  void _load() {
    final link = _link;
    if (link == null) return;
    final flip = !link.isHost;
    int f(int p) => flip ? 1 - p : p;
    final s = link.state;
    final di = (s['difficulty'] as num?)?.toInt() ?? _difficulty.index;
    if (di >= 0 && di < _Difficulty.values.length) {
      _difficulty = _Difficulty.values[di];
    }
    final raw = (s['puzzle'] as List?) ?? const [];
    if (raw.length >= 4 && raw[0] is num && raw[1] is num) {
      final clues = <ShikakuClue>[];
      for (final c in (raw[2] as List? ?? const [])) {
        if (c is List && c.length >= 3) {
          clues.add(
            ShikakuClue(
              (c[0] as num).toInt(),
              (c[1] as num).toInt(),
              (c[2] as num).toInt(),
            ),
          );
        }
      }
      final solution = <ShikakuRect>[];
      for (final r in (raw[3] as List? ?? const [])) {
        if (r is List && r.length >= 4) {
          solution.add(
            ShikakuRect(
              (r[0] as num).toInt(),
              (r[1] as num).toInt(),
              (r[2] as num).toInt(),
              (r[3] as num).toInt(),
            ),
          );
        }
      }
      _puzzle = ShikakuPuzzle(
        (raw[0] as num).toInt(),
        (raw[1] as num).toInt(),
        clues,
        solution,
      );
    }
    _placed.clear();
    for (final p in (s['placed'] as List? ?? const [])) {
      if (p is List && p.length >= 5) {
        _placed.add(
          _Placed(
            ShikakuRect(
              (p[0] as num).toInt(),
              (p[1] as num).toInt(),
              (p[2] as num).toInt(),
              (p[3] as num).toInt(),
            ),
            f((p[4] as num).toInt()),
          ),
        );
      }
    }
    _player = f((s['player'] as num?)?.toInt() ?? 0);
    _over = s['over'] as bool? ?? false;
    _feedback = null;
    _hintRect = null;
    _dragStart = null;
    _dragEnd = null;
    // A resignation ends the game with an unfinished board.
    if (link.status == 'finished' && !_over) _over = true;
  }

  void _fresh() => _newPuzzle(_difficulty);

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

  bool get _solved => isShikakuSolved(
    [for (final p in _placed) p.rect],
    _puzzle.clues,
    _puzzle.width,
    _puzzle.height,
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

  (int, int) _cellAt(Offset local, Size board) {
    final pad = _boardPad(board.shortestSide);
    final cellX = (board.width - pad * 2) / _puzzle.width;
    final cellY = (board.height - pad * 2) / _puzzle.height;
    return (
      ((local.dx - pad) / cellX).floor().clamp(0, _puzzle.width - 1),
      ((local.dy - pad) / cellY).floor().clamp(0, _puzzle.height - 1),
    );
  }

  void _release() {
    final link = _link;
    final rect = _preview;
    _dragStart = null;
    _dragEnd = null;
    if (rect == null || _solved || (link != null && !link.myTurn)) {
      setState(() {});
      return;
    }
    String? text;
    // A tap on a placed rectangle removes it, whoever placed it.
    if (rect.area == 1) {
      final hit = _placed.indexWhere(
        (p) => p.rect.containsCell(rect.x, rect.y),
      );
      if (hit >= 0) {
        final removed = _placed.removeAt(hit);
        text = '${gamePlayerName(_player)} lifted a ${removed.rect.area}.';
        _turns.add(text);
        _feedback = 'Rectangle lifted. Drag to redraw it.';
        // Linked: the server flips the turn on every move, so the lift
        // hands the wheel to the partner.
        if (link != null) _player = 1 - _player;
        setState(() {});
        if (link != null) unawaited(link.move(text, _wire()));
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
      text =
          '${gamePlayerName(_player)} placed the ${rect.area} '
          '(${rect.w} by ${rect.h}).';
      _turns.add(text);
      _feedback = null;
      if (!_solved) _player = 1 - _player;
    }
    setState(() {});
    if (link == null || text == null) return;
    if (_solved) {
      unawaited(link.finish('me', _wire()));
    } else {
      unawaited(link.move(text, _wire()));
    }
  }

  void _undo() {
    final link = _link;
    if (_placed.isEmpty) return;
    if (link != null && !link.myTurn) return;
    final removed = _placed.removeLast();
    _player = removed.player;
    final text = 'Undone. ${gamePlayerName(_player)} draws again.';
    _feedback = text;
    setState(() {});
    if (link != null) unawaited(link.move(text, _wire()));
  }

  void _hint() {
    final hint = shikakuHint(_puzzle, [for (final p in _placed) p.rect]);
    if (hint == null) return;
    _hints++;
    _hintRect = hint;
    _feedback = 'One rectangle is outlined. Drag over it to place it.';
    setState(() {});
  }

  /// New board: a fresh puzzle on one phone, a rematch invite from two.
  void _newBoard(_Difficulty difficulty) {
    final link = _link;
    if (link == null) {
      setState(() => _newPuzzle(difficulty));
      return;
    }
    if (link.active || link.invited) return;
    setState(() => _difficulty = difficulty);
    unawaited(_rematch());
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
      recentTurns: _link?.recent ?? _turns,
      scores: [
        ('Placed', '${_placed.length} of ${_puzzle.clues.length}'),
        (gamePlayerName(0), '${_placedBy(0)}'),
        (gamePlayerName(1), '${_placedBy(1)}'),
      ],
      bannerPlayer: _player,
      bannerText: solved
          ? 'Solved together${_hints == 0 ? ', no hints' : ', $_hints hint${_hints == 1 ? '' : 's'}'}. '
                '${gamePlayerName(0)} ${_placedBy(0)}, ${gamePlayerName(1)} ${_placedBy(1)}.'
          : _over
          ? 'Board left unfinished. Play again for a fresh one.'
          : _feedback ??
                '${gamePlayerName(_player)}, drag a rectangle around a clue.',
      gameOver: solved || _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: () => _newBoard(_difficulty),
      onPassTurn: () {
        if (_link != null) {
          return 'Turns follow the two phones. Play to hand it over.';
        }
        if (solved) return 'Already solved. Play again for a new board.';
        setState(() => _player = 1 - _player);
        _turns.add('${gamePlayerName(1 - _player)} passed.');
        return '${gamePlayerName(_player)} to draw.';
      },
      onResign: () {
        final link = _link;
        if (link != null) {
          if (!link.active) return 'Nothing to resign.';
          unawaited(link.resign());
          return 'Board left unfinished. ${gamePlayerName(1)} takes this one.';
        }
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
                    onTap: () => _newBoard(difficulty),
                    child: Container(
                      // §17: touch targets are at least 48 high.
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.symmetric(
                        vertical: 14,
                        horizontal: 8,
                      ),
                      decoration: BoxDecoration(
                        color: difficulty == _difficulty
                            ? colors.foreground
                            : colors.muted,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      alignment: Alignment.center,
                      // Three chips share one row on a narrow phone, so the
                      // label scales down rather than clipping "Medium 7×8".
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${difficulty.label} '
                          '${difficulty.width}×${difficulty.height}',
                          maxLines: 1,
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
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: Center(
              child: AspectRatio(
                // Boards are rectangular (5x6, 7x8, 8x9), so the widget
                // follows the grid instead of forcing a square.
                aspectRatio: _puzzle.width / _puzzle.height,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final board = constraints.biggest;
                    return GestureDetector(
                      onPanStart: (d) => setState(() {
                        _dragStart = _cellAt(d.localPosition, board);
                        _dragEnd = _dragStart;
                      }),
                      onPanUpdate: (d) => setState(
                        () => _dragEnd = _cellAt(d.localPosition, board),
                      ),
                      onPanEnd: (_) => _release(),
                      // Lifting a rectangle is a tap, and the pan can win
                      // the arena after a short press, so a cancelled drag
                      // must not leave its preview on the board.
                      onPanCancel: () => setState(() {
                        _dragStart = null;
                        _dragEnd = null;
                      }),
                      // Lift on a real tap only. onTapDown fires at the 100ms
                      // press deadline even when the pan goes on to win, so
                      // pausing before a drag over a placed rectangle lifted
                      // it and then drew over the gap.
                      onTapUp: (d) {
                        final cell = _cellAt(d.localPosition, board);
                        _dragStart = cell;
                        _dragEnd = cell;
                        _release();
                      },
                      child: CustomPaint(
                        size: board,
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
                  () => _newBoard(_difficulty),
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
        // §17: touch targets are at least 48 high.
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(vertical: 14),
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

double _boardPad(double size) => math.max(14.0, size * 0.045);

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

  // Slight shade shift per rectangle so neighbours separate.
  Color _shade(Color base, ShikakuRect r) {
    final step = ((r.x * 7 + r.y * 13 + r.w) % 3) - 1;
    if (step == 0) return base;
    return Color.lerp(base, step > 0 ? Colors.white : Colors.black, 0.1)!;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final pad = _boardPad(size.shortestSide);
    final cellX = (size.width - pad * 2) / puzzle.width;
    final cellY = (size.height - pad * 2) / puzzle.height;
    final cell = math.min(cellX, cellY);
    final gap = math.max(2.5, cell * 0.09);
    final radius = Radius.circular(cell * 0.22);

    Rect cellRect(int x, int y, int w, int h) => Rect.fromLTWH(
      pad + x * cellX,
      pad + y * cellY,
      w * cellX,
      h * cellY,
    ).deflate(gap / 2);

    // Thick dark frame, darker panel inside.
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(30)),
      Paint()..color = Nest.n700,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          pad * 0.45,
          pad * 0.45,
          size.width - pad * 0.9,
          size.height - pad * 0.9,
        ),
        const Radius.circular(24),
      ),
      Paint()..color = Nest.n950,
    );

    // Unplaced cells: dark rounded tiles with chunky gaps.
    for (var y = 0; y < puzzle.height; y++) {
      for (var x = 0; x < puzzle.width; x++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(cellRect(x, y, 1, 1), radius),
          Paint()..color = Nest.n800,
        );
      }
    }

    // Placed rectangles: saturated fill in the placer's colour.
    for (final p in placed) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          cellRect(p.rect.x, p.rect.y, p.rect.w, p.rect.h),
          radius,
        ),
        Paint()..color = _shade(_playerColor(p.player), p.rect),
      );
    }

    // Hint outline.
    final hintRect = hint;
    if (hintRect != null) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          cellRect(hintRect.x, hintRect.y, hintRect.w, hintRect.h),
          radius,
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5
          ..color = Nest.citron,
      );
    }

    // Drag preview: saturated fill, white edge.
    final previewRect = preview;
    if (previewRect != null) {
      final r = RRect.fromRectAndRadius(
        cellRect(previewRect.x, previewRect.y, previewRect.w, previewRect.h),
        radius,
      );
      canvas.drawRRect(
        r,
        Paint()..color = _playerColor(previewPlayer).withValues(alpha: 0.85),
      );
      canvas.drawRRect(
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = Colors.white,
      );
    }

    // Bold clue numbers on top.
    for (final clue in puzzle.clues) {
      final placedRect = placed
          .where((p) => p.rect.containsCell(clue.x, clue.y))
          .firstOrNull;
      final color = placedRect == null
          ? Colors.white
          : placedRect.player == 0
          ? Colors.white
          : Colors.black;
      final painter = TextPainter(
        text: TextSpan(
          text: '${clue.area}',
          style: Nest.display(
            cell * 0.5,
            cell * 0.5,
            FontWeight.w800,
            color: color,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(
        canvas,
        Offset(
          pad + clue.x * cellX + (cellX - painter.width) / 2,
          pad + clue.y * cellY + (cellY - painter.height) / 2,
        ),
      );
    }
  }

  @override
  bool shouldRepaint(_ShikakuPainter old) => true;
}
