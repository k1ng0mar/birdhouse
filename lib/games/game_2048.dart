/// 2048, co-op shared board.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../feel.dart';
import '../format.dart';
import '../session.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

/// One swipe worked out ahead of drawing it: the board before the new tile
/// lands, where every tile travelled (from, to, value), which squares hold
/// a merge, and the points it earned.
typedef _Slide = ({
  List<int> next,
  List<(int, int, int)> moves,
  Set<int> merged,
  int gained,
});

class Game2048Page extends StatefulWidget {
  const Game2048Page({super.key, this.link});

  /// Non-null once the partner is invited.
  final GameLink? link;

  @override
  State<Game2048Page> createState() => _Game2048State();
}

class _Game2048State extends State<Game2048Page>
    with SingleTickerProviderStateMixin {
  static const _n = 5; // a 5x5 board, twenty-five tiles
  static const _kind = '2048';
  static const _dirs = {
    'left': (0, -1),
    'right': (0, 1),
    'up': (-1, 0),
    'down': (1, 0),
  };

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
  GameLink? _link;

  // The last swipe as it plays out on both phones: tiles slide, then the
  // merges swell and the new tile grows in.
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 230),
  )..addListener(() => setState(() {}));
  List<(int, int, int)> _moves = const [];
  Set<int> _merged = const {};
  int? _spawned;

  int get _bestTile => _cells.fold(0, math.max);

  @override
  void initState() {
    super.initState();
    _spawn();
    _spawn();
    _link = widget.link;
    _bind();
  }

  @override
  void didUpdateWidget(Game2048Page old) {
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
    _anim.dispose();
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

  // --- linked game: the server's state, the host's 0 ---

  Map<String, dynamic> _wire() {
    final flip = _link != null && !_link!.isHost;
    int f(int p) => flip ? 1 - p : p;
    return {
      'cells': [..._cells],
      'score': _score,
      'turn': f(_turn),
      'starter': f(_starter),
      'lastMove': _lastMove,
      'over': _over,
      'reached2048': _reached2048,
    };
  }

  /// Redraws from the server's state, in this phone's colours. The
  /// partner's swipe arrives as a whole board; when it is the board this
  /// phone holds slid one way plus one new tile, it plays as a slide.
  void _load() {
    final link = _link;
    if (link == null) return;
    final flip = !link.isHost;
    int f(int p) => flip ? 1 - p : p;
    final s = link.state;
    final raw = (s['cells'] as List?) ?? const [];
    final cells = List.filled(_n * _n, 0);
    for (var i = 0; i < cells.length && i < raw.length; i++) {
      final v = (raw[i] as num?)?.toInt() ?? 0;
      // Read as data: only real tiles (powers of two) are drawn.
      cells[i] = v >= 2 && v <= 1 << 20 && v & (v - 1) == 0 ? v : 0;
    }
    final lastMove = s['lastMove'] as String?;
    final before = _cells;
    _cells = cells;
    // A board with no tile would leave this phone with no move to send.
    if (_cells.every((v) => v == 0)) {
      _spawn();
      _spawn();
    }
    if (!listEquals(before, _cells)) _replay(before, lastMove);
    _score = math.max(0, (s['score'] as num?)?.toInt() ?? 0);
    _turn = f((s['turn'] as num?)?.toInt() == 1 ? 1 : 0);
    _starter = f((s['starter'] as num?)?.toInt() == 1 ? 1 : 0);
    _lastMove = _dirs.containsKey(lastMove) ? lastMove : null;
    _over = s['over'] as bool? ?? false;
    _reached2048 = s['reached2048'] as bool? ?? false;
    _resigned = false;
    // A resignation ends the game with the board still live in the state.
    if (link.status == 'finished' && !_over) {
      _over = true;
      _resigned = true;
    }
  }

  /// Animates the partner's swipe when [before] slid [label] explains the
  /// board just loaded; anything else (a rematch, a reconnect) just shows.
  void _replay(List<int> before, String? label) {
    final dir = _dirs[label];
    if (dir == null) return;
    final slide = _plan(before, dir.$1, dir.$2);
    final diff = [
      for (var i = 0; i < _n * _n; i++)
        if (slide.next[i] != _cells[i]) i,
    ];
    // A full board after the slide gets no new tile.
    if (diff.isEmpty) return _animate(slide, null);
    if (diff.length != 1 || slide.next[diff.single] != 0) return;
    _animate(slide, diff.single);
  }

  void _animate(_Slide slide, int? spawned) {
    _moves = slide.moves;
    _merged = slide.merged;
    _spawned = spawned;
    _anim.forward(from: 0);
  }

  void _fresh() {
    _cells = List.filled(_n * _n, 0);
    _score = 0;
    _turn = 0;
    _starter = 0;
    _lastMove = null;
    _over = false;
    _resigned = false;
    _reached2048 = false;
    _spawn();
    _spawn();
  }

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

  /// Places a 2 (or now and then a 4) on an empty square; returns where.
  int? _spawn() {
    final empty = [
      for (var i = 0; i < _n * _n; i++)
        if (_cells[i] == 0) i,
    ];
    if (empty.isEmpty) return null;
    final at = empty[_random.nextInt(empty.length)];
    _cells[at] = _random.nextDouble() < 0.9 ? 2 : 4;
    return at;
  }

  void _reset() {
    final link = _link;
    if (link == null) {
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
      return;
    }
    if (link.active || link.invited) return;
    unawaited(_rematch());
  }

  /// Slides [cells] towards (dr, dc), walking each line from the edge the
  /// tiles slide to, so a tile merges at most once per swipe.
  static _Slide _plan(List<int> cells, int dr, int dc) {
    final next = List<int>.filled(_n * _n, 0);
    final moves = <(int, int, int)>[];
    final merged = <int>{};
    var gained = 0;
    for (var line = 0; line < _n; line++) {
      final indexes = [
        for (var step = 0; step < _n; step++)
          dr == 0
              ? line * _n + (dc > 0 ? _n - 1 - step : step)
              : (dr > 0 ? _n - 1 - step : step) * _n + line,
      ];
      final tiles = [
        for (final i in indexes)
          if (cells[i] > 0) i,
      ];
      var slot = 0;
      for (var k = 0; k < tiles.length; k++) {
        final value = cells[tiles[k]];
        final to = indexes[slot];
        if (k + 1 < tiles.length && cells[tiles[k + 1]] == value) {
          next[to] = value * 2;
          gained += value * 2;
          merged.add(to);
          moves
            ..add((tiles[k], to, value))
            ..add((tiles[k + 1], to, value));
          k++;
        } else {
          next[to] = value;
          moves.add((tiles[k], to, value));
        }
        slot++;
      }
    }
    return (next: next, moves: moves, merged: merged, gained: gained);
  }

  /// One swipe. Direction is (dr, dc). Returns true if the board moved.
  bool _swipe(int dr, int dc, String label) {
    if (_over) return false;
    if (_link != null && !_link!.myTurn) {
      Feel.buzz(Buzz.error);
      return false;
    }
    final slide = _plan(_cells, dr, dc);
    if (listEquals(slide.next, _cells)) {
      Feel.play(Sfx.error);
      return false;
    }
    final bestBefore = _bestTile;
    var text = '';
    setState(() {
      _cells = [...slide.next];
      _score += slide.gained;
      _lastMove = label;
      final first2048 = !_reached2048 && _bestTile >= 2048;
      if (first2048) _reached2048 = true;
      text =
          '${gamePlayerName(_turn)} went $label'
          '${slide.gained > 0 ? ', +${formatNumber(slide.gained)}' : ''}.';
      _recent.add(text);
      _animate(slide, _spawn());
      _turn = 1 - _turn;
      if (!_anyMove()) {
        _over = true;
        _recent.add('No moves left. Final score ${formatNumber(_score)}.');
      }
      if (first2048) {
        Feel.play(Sfx.chime);
      } else if (_bestTile > bestBefore && _bestTile >= 256) {
        Feel.play(Sfx.coin);
      } else if (slide.merged.isNotEmpty) {
        Feel.play(Sfx.pop);
      } else {
        Feel.play(Sfx.slide);
      }
    });
    if (_link == null) return true;
    final wire = _wire();
    if (_over) {
      // Co-op: the board running out of moves has no winner.
      unawaited(_link!.finish('draw', wire));
    } else {
      unawaited(_link!.move(text, wire));
    }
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

  /// A swipe resolves the moment the finger has travelled 28 px, so there
  /// is no half-made move to stream: the partner watches the slide itself,
  /// which reaches them on the socket as the turn is handed over.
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

  String get _bannerText {
    if (_over) {
      return _resigned
          ? 'Board left at ${formatNumber(_score)}. Best tile $_bestTile.'
          : 'No moves left. ${formatNumber(_score)} together, best tile $_bestTile.';
    }
    final lead = _reached2048 ? '2048 reached together. ' : '';
    final last = _lastMove;
    if (_turn == 0) {
      return last == null
          ? '${lead}You swipe first.'
          : '$lead${gamePlayerName(1)} went $last. Your swipe.';
    }
    return last == null
        ? '$lead${gamePlayerName(1)} swipes first.'
        : '${lead}You went $last. ${gamePlayerName(1)} is swiping.';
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
      recentTurns: _link?.recent ?? _recent,
      scores: [('Score', formatNumber(_score)), ('Best tile', '$_bestTile')],
      bannerPlayer: _turn,
      bannerText: _bannerText,
      gameOver: _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: _reset,
      // The menu no longer offers a pass: turns hand over with each swipe.
      onPassTurn: () => '',
      onResign: () {
        final link = _link;
        if (link != null) {
          if (!link.active) return 'Nothing to resign.';
          unawaited(link.resign());
          return 'Board left at ${formatNumber(_score)}.';
        }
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
                  return _grid(context, cell, gap);
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _grid(BuildContext context, double cell, double gap) {
    final step = cell + gap;
    Offset at(int i) => Offset((i % _n) * step, (i ~/ _n) * step);
    final t = _anim.isAnimating ? _anim.value : 1.0;
    // The first half of the animation slides, the second swells merges
    // and grows the new tile.
    final slide = Curves.easeOutCubic.transform((t / 0.55).clamp(0, 1));
    final pop = ((t - 0.55) / 0.45).clamp(0.0, 1.0);
    final sliding = _anim.isAnimating && t < 0.55;

    Widget tile(Offset o, int value, {double scale = 1}) => Positioned(
      left: o.dx,
      top: o.dy,
      child: Transform.scale(
        scale: scale,
        child: gameNumberTile(context, value, cell),
      ),
    );

    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (var i = 0; i < _n * _n; i++)
          Positioned(
            left: at(i).dx,
            top: at(i).dy,
            child: Container(
              width: cell,
              height: cell,
              decoration: BoxDecoration(
                color: context.theme.colors.border,
                borderRadius: BorderRadius.circular(cell * 0.18),
              ),
            ),
          ),
        if (sliding)
          for (final (from, to, value) in _moves)
            tile(Offset.lerp(at(from), at(to), slide)!, value)
        else
          for (var i = 0; i < _n * _n; i++)
            if (_cells[i] > 0)
              tile(
                at(i),
                _cells[i],
                scale: !_anim.isAnimating
                    ? 1
                    : i == _spawned
                    ? Curves.easeOutBack.transform(pop)
                    : _merged.contains(i)
                    ? 1 + 0.12 * math.sin(math.pi * pop)
                    : 1,
              ),
      ],
    );
  }
}
