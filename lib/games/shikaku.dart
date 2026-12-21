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
import '../feel.dart';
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

/// Sends the newest live frame at most every [gap]: a frame that comes
/// sooner waits and a newer one replaces it, so the last always goes out
/// and the socket stays well under its 15 a second.
class _LiveThrottle {
  _LiveThrottle();
  static const gap = Duration(milliseconds: 100);
  DateTime _last = DateTime(0);
  Map<String, dynamic>? _pending;
  Timer? _timer;
  GameLink? _link;

  void send(GameLink? link, Map<String, dynamic> frame) {
    if (link == null) return;
    _link = link;
    final wait = gap - DateTime.now().difference(_last);
    if (wait <= Duration.zero && _timer == null) {
      _push(frame);
      return;
    }
    _pending = frame;
    _timer ??= Timer(wait.isNegative ? Duration.zero : wait, () {
      _timer = null;
      final next = _pending;
      _pending = null;
      if (next != null) _push(next);
    });
  }

  void _push(Map<String, dynamic> frame) {
    _last = DateTime.now();
    _link?.sendLive(frame);
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _pending = null;
  }
}

class ShikakuPage extends StatefulWidget {
  const ShikakuPage({super.key, this.link});

  /// Non-null once the partner is invited.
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
  // The rectangle the partner is drawing, streamed while their finger moves.
  ShikakuRect? _partnerRect;
  // The last turn, as the banner tells it on both phones.
  String? _last;
  final _live = _LiveThrottle();
  DateTime _lastTick = DateTime(0);
  GameLink? _link;

  bool get _canPlay => !_over && (_link == null || _link!.myTurn);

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
    _live.cancel();
    _link?.removeListener(_onLink);
    _link?.close();
    super.dispose();
  }

  void _bind() {
    final link = _link;
    if (link == null) return;
    _load();
    link.addListener(_onLink);
    link.onLive = _onPartnerDrag;
  }

  /// The drawer's rectangle in progress, drawn on the watching phone in
  /// their colour. Read as data: a rectangle off the board is dropped.
  void _onPartnerDrag(Map<String, dynamic> live) {
    final link = _link;
    if (!mounted || link == null || link.myTurn || _over) return;
    final r = live['r'];
    ShikakuRect? rect;
    if (r is List && r.length == 4 && r.every((v) => v is num)) {
      final [x, y, w, h] = [for (final v in r) (v as num).toInt()];
      if (x >= 0 &&
          y >= 0 &&
          w >= 1 &&
          h >= 1 &&
          x + w <= _puzzle.width &&
          y + h <= _puzzle.height) {
        rect = ShikakuRect(x, y, w, h);
      }
    }
    if (rect == _partnerRect) return;
    setState(() => _partnerRect = rect);
  }

  /// Streams the rectangle under the finger, and ticks as it grows.
  void _streamDrag() {
    final rect = _preview;
    final now = DateTime.now();
    if (rect != null && now.difference(_lastTick).inMilliseconds >= 60) {
      _lastTick = now;
      Feel.play(Sfx.tick);
    }
    _live.send(_link, {
      'r': rect == null ? null : [rect.x, rect.y, rect.w, rect.h],
    });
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
    _partnerRect = null;
    _last = null;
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
        [
          for (final c in _puzzle.clues) [c.x, c.y, c.area],
        ],
        [
          for (final r in _puzzle.solution) [r.x, r.y, r.w, r.h],
        ],
      ],
      'placed': [
        for (final p in _placed)
          [p.rect.x, p.rect.y, p.rect.w, p.rect.h, f(p.player)],
      ],
      'player': f(_player),
      'hints': _hints,
      'last': _last,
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
    final puzzle = _readPuzzle(raw);
    if (puzzle != null) _puzzle = puzzle;
    _placed.clear();
    for (final p in (s['placed'] as List? ?? const [])) {
      final rect = _readRect(p, _puzzle.width, _puzzle.height);
      if (rect == null || p is! List || p.length < 5 || p[4] is! num) continue;
      final player = (p[4] as num).toInt();
      if (player != 0 && player != 1) continue;
      if (_placed.any((q) => q.rect.overlaps(rect))) continue;
      _placed.add(_Placed(rect, f(player)));
    }
    _player = f((s['player'] as num?)?.toInt() == 1 ? 1 : 0);
    _hints = math.max(0, (s['hints'] as num?)?.toInt() ?? 0);
    final last = s['last'];
    _last = last is String && last.length <= 120 ? last : null;
    _over = s['over'] as bool? ?? false;
    _feedback = null;
    _hintRect = null;
    _dragStart = null;
    _dragEnd = null;
    _partnerRect = null;
    // A resignation ends the game with an unfinished board.
    if (link.status == 'finished' && !_over) _over = true;
  }

  /// A rectangle as sent, or null when any part of it is off a
  /// [width] by [height] board.
  static ShikakuRect? _readRect(Object? raw, int width, int height) {
    if (raw is! List || raw.length < 4) return null;
    if (!raw.take(4).every((v) => v is num)) return null;
    final [x, y, w, h] = [for (final v in raw.take(4)) (v as num).toInt()];
    if (x < 0 || y < 0 || w < 1 || h < 1) return null;
    if (x + w > width || y + h > height) return null;
    return ShikakuRect(x, y, w, h);
  }

  /// The partner's puzzle, read as data: a board of a sane size whose
  /// clues sit on it, or null so this phone keeps the one it has.
  static ShikakuPuzzle? _readPuzzle(List raw) {
    if (raw.length < 4 || raw[0] is! num || raw[1] is! num) return null;
    final width = (raw[0] as num).toInt();
    final height = (raw[1] as num).toInt();
    if (width < 2 || height < 2 || width > 12 || height > 12) return null;
    final clues = <ShikakuClue>[];
    for (final c in (raw[2] is List ? raw[2] as List : const [])) {
      if (c is! List || c.length < 3 || !c.take(3).every((v) => v is num)) {
        return null;
      }
      final [x, y, area] = [for (final v in c.take(3)) (v as num).toInt()];
      if (x < 0 || y < 0 || x >= width || y >= height) return null;
      if (area < 1 || area > width * height) return null;
      clues.add(ShikakuClue(x, y, area));
    }
    if (clues.isEmpty) return null;
    final solution = [
      for (final r in (raw[3] is List ? raw[3] as List : const []))
        ?_readRect(r, width, height),
    ];
    return ShikakuPuzzle(width, height, clues, solution);
  }

  void _fresh() => _newPuzzle(_difficulty);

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
    _live.cancel();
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
        _last = text;
        _feedback = link == null
            ? 'Rectangle lifted. Drag to redraw it.'
            : null;
        // Linked: the server flips the turn on every move, so the lift
        // hands the board to the partner.
        if (link != null) _player = 1 - _player;
        setState(() {});
        Feel.play(Sfx.pop);
        if (link != null) unawaited(link.move(text, _wire()));
        return;
      }
      // A tap on an empty square is not a rectangle worth judging.
      if (cluesIn(rect, _puzzle.clues).isEmpty) {
        _live.send(link, {'r': null});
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
      text =
          '${gamePlayerName(_player)} placed the ${rect.area} '
          '(${rect.w} by ${rect.h}).';
      _turns.add(text);
      _last = text;
      _feedback = null;
      if (!_solved) _player = 1 - _player;
    }
    setState(() {});
    if (text == null) {
      // Turned down: the partner's preview goes too.
      Feel.play(Sfx.error);
      _live.send(link, {'r': null});
      return;
    }
    Feel.play(Sfx.place);
    if (link == null) return;
    if (_solved) {
      // Co-op: a solved board is won together, so it has no winner.
      unawaited(link.finish('draw', _wire()));
    } else {
      unawaited(link.move(text, _wire()));
    }
  }

  /// Takes back the last rectangle. Linked, that is a turn like any other
  /// (the server hands every move to the partner), so the board passes.
  void _undo() {
    final link = _link;
    if (_placed.isEmpty || _over) return;
    if (link != null && !link.myTurn) {
      Feel.buzz(Buzz.error);
      return;
    }
    final removed = _placed.removeLast();
    final String text;
    if (link == null) {
      _player = removed.player;
      text = 'Undone. ${gamePlayerName(_player)} draws again.';
      _feedback = text;
    } else {
      text = '${gamePlayerName(_player)} took back the ${removed.rect.area}.';
      _player = 1 - _player;
      _feedback = null;
    }
    _turns.add(text);
    _last = text;
    setState(() {});
    Feel.play(Sfx.back);
    if (link != null) unawaited(link.move(text, _wire()));
  }

  void _hint() {
    if (_over) return;
    final hint = shikakuHint(_puzzle, [for (final p in _placed) p.rect]);
    if (hint == null) return;
    // Counted once per rectangle shown, not per tap on the same outline.
    if (hint != _hintRect) _hints++;
    _hintRect = hint;
    _feedback = _placed.any((p) => p.rect.overlaps(hint))
        ? 'A placed rectangle is in the way of the outline. Lift it to fit this one.'
        : 'One rectangle is outlined. Drag over it to place it.';
    setState(() {});
    Feel.play(Sfx.question);
  }

  /// New board: a fresh puzzle, or a rematch invite once a linked board
  /// is over. A board in play has to be finished or resigned first.
  void _newBoard(_Difficulty difficulty) {
    final link = _link;
    if (link == null) {
      Feel.play(Sfx.select);
      setState(() => _newPuzzle(difficulty));
      return;
    }
    if (link.invited) return;
    if (link.active) {
      _say('Finish or resign this board to start another.');
      return;
    }
    Feel.play(Sfx.select);
    setState(() => _difficulty = difficulty);
    unawaited(_rematch());
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final solved = _solved;
    return GameShell(
      title: 'Shikaku',
      subtitle: 'Co-op. One board, two colours.',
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
                '${_last == null ? '' : '$_last '}'
                    '${_player == 0 ? 'Your turn. Drag a rectangle around a clue.' : '${gamePlayerName(1)} is drawing a rectangle.'}',
      gameOver: solved || _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: () => _newBoard(_difficulty),
      // The menu no longer offers a pass: turns hand over with each move.
      onPassTurn: () => '',
      onResign: () {
        final link = _link;
        if (link != null) {
          if (!link.active) return 'Nothing to resign.';
          unawaited(link.resign());
          return 'Board left unfinished.';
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
                      onPanStart: (d) {
                        if (!_canPlay) {
                          Feel.buzz(Buzz.error);
                          return;
                        }
                        setState(() {
                          _dragStart = _cellAt(d.localPosition, board);
                          _dragEnd = _dragStart;
                        });
                        _streamDrag();
                      },
                      onPanUpdate: (d) {
                        if (_dragStart == null) return;
                        final cell = _cellAt(d.localPosition, board);
                        if (cell == _dragEnd) return;
                        setState(() => _dragEnd = cell);
                        _streamDrag();
                      },
                      onPanEnd: (_) => _release(),
                      // Lifting a rectangle is a tap, and the pan can win
                      // the arena after a short press, so a cancelled drag
                      // must not leave its preview on the board.
                      onPanCancel: () {
                        if (_dragStart == null) return;
                        setState(() {
                          _dragStart = null;
                          _dragEnd = null;
                        });
                        _live.send(_link, {'r': null});
                      },
                      // Lift on a real tap only. onTapDown fires at the 100ms
                      // press deadline even when the pan goes on to win, so
                      // pausing before a drag over a placed rectangle lifted
                      // it and then drew over the gap.
                      onTapUp: (d) {
                        if (!_canPlay) {
                          Feel.buzz(Buzz.error);
                          return;
                        }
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
                          preview: _preview ?? _partnerRect,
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

    // Hint outline: white, since citron belongs to the streak alone.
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
          ..color = Nest.n0.withValues(alpha: 0.75),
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
