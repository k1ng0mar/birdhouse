/// Block Bloom, Color Blocks mechanic.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../feel.dart';
import '../format.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

/// A tray piece: cell offsets from its top-left. It takes the colour of
/// whoever places it, so the board keeps who placed what.
class _Piece {
  final List<(int, int)> cells; // (row, col)
  const _Piece(this.cells);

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

class BlockBloomPage extends StatefulWidget {
  const BlockBloomPage({super.key, this.link});

  /// Non-null once the partner is invited.
  final GameLink? link;

  @override
  State<BlockBloomPage> createState() => _BlockBloomState();
}

class _BlockBloomState extends State<BlockBloomPage>
    with SingleTickerProviderStateMixin {
  static const _n = 8;
  static const _gap = 3.0;
  static const _kind = 'block_bloom';

  /// How far above the finger a dragged piece rides, so the finger never
  /// hides where it will land.
  static const _lift = 56.0;

  // Best score this session, in memory only: the server keeps no
  // per-board best scores.
  static int _best = 0;

  final _random = math.Random();
  final _gridKey = GlobalKey();
  final _live = _LiveThrottle();
  late final AnimationController _clearAnim =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 420),
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _clearing = {});
        }
      });
  // Cells that just cleared, with the colour they were. The new board is
  // already underneath; this is the flash and shrink that leaves it.
  Map<int, Color> _clearing = {};
  List<List<int>> _lastCleared = const [];
  int _lastClearVersion = -1;
  // -1 empty, 0 this phone's player, 1 the partner, 2 an older board's
  // neutral block.
  List<int> _cells = List.filled(_n * _n, -1);
  List<_Piece?> _tray = [null, null, null];
  int _selected = 0;
  int _score = 0;
  int _streak = 0;
  int _turn = 0;
  String? _last;
  String? _hint;
  bool _over = false;
  bool _resigned = false;
  final List<String> _recent = [];
  GameLink? _link;

  // The piece being dragged, by whoever holds the turn: (tray slot, row,
  // col of its top-left). The watching phone fills it from the stream.
  (int, int, int)? _ghost;
  double _cell = 32;
  DateTime _lastTick = DateTime(0);

  bool get _canPlay => !_over && (_link == null || _link!.myTurn);

  @override
  void initState() {
    super.initState();
    _refill();
    _link = widget.link;
    _bind();
  }

  @override
  void didUpdateWidget(BlockBloomPage old) {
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
    _clearAnim.dispose();
    super.dispose();
  }

  void _bind() {
    final link = _link;
    if (link == null) return;
    _load();
    link.addListener(_onLink);
    link.onLive = _onPartnerDrag;
  }

  void _onLink() {
    if (!mounted) return;
    setState(_load);
  }

  /// The placer's tray pick and dragged piece, drawn on the watching phone.
  /// Read as data: a slot or square that makes no sense is dropped.
  void _onPartnerDrag(Map<String, dynamic> live) {
    final link = _link;
    if (!mounted || link == null || link.myTurn || _over) return;
    int? whole(Object? v) => v is num && v.isFinite ? v.toInt() : null;
    final sel = whole(live['sel']);
    if (sel == null || sel < 0 || sel > 2 || _tray[sel] == null) return;
    final r = whole(live['r']);
    final c = whole(live['c']);
    final onBoard =
        r != null && c != null && r > -_n && r < _n && c > -_n && c < _n;
    setState(() {
      _selected = sel;
      _ghost = onBoard ? (sel, r, c) : null;
    });
  }

  // --- linked game: the server's state, the host's 0 ---

  Map<String, dynamic> _wire() {
    final flip = _link != null && !_link!.isHost;
    int f(int p) => flip ? 1 - p : p;
    return {
      'cells': [
        for (final v in _cells)
          v < 0
              ? -1
              : v > 1
              ? 2
              : f(v),
      ],
      'tray': [
        for (final p in _tray)
          p == null
              ? null
              : {
                  'cells': [
                    for (final (r, c) in p.cells) [r, c],
                  ],
                },
      ],
      'score': _score,
      'streak': _streak,
      'turn': f(_turn),
      'last': _last,
      'over': _over,
      'cleared': _lastCleared,
    };
  }

  /// Redraws from the server's state, in this phone's colours.
  void _load() {
    final link = _link;
    if (link == null) return;
    final flip = !link.isHost;
    int f(int p) => flip ? 1 - p : p;
    final s = link.state;
    final raw = (s['cells'] as List?) ?? const [];
    final cells = List.filled(_n * _n, -1);
    for (var i = 0; i < cells.length && i < raw.length; i++) {
      final v = (raw[i] as num?)?.toInt() ?? -1;
      // Seats 0 and 1 are people; an older board's tones 2 and 3 stay
      // neutral rather than borrow somebody's colour.
      cells[i] = v < 0
          ? -1
          : v > 1
          ? 2
          : f(v);
    }
    _cells = cells;
    _tray = _readTray(s['tray']);
    // An empty tray would leave this phone with no piece to place.
    if (_tray.every((p) => p == null)) _refill();
    // The mover leaves the tray on the first piece they could still place.
    _selected = _tray.indexWhere((p) => p != null);
    _score = math.max(0, (s['score'] as num?)?.toInt() ?? 0);
    _streak = math.max(0, (s['streak'] as num?)?.toInt() ?? 0);
    _turn = f((s['turn'] as num?)?.toInt() == 1 ? 1 : 0);
    final last = s['last'];
    _last = last is String && last.length <= 120 ? last : null;
    _over = s['over'] as bool? ?? false;
    // The last move's cleared cells, so the watching phone sees the same
    // flash rather than a line silently disappearing.
    final cleared = s['cleared'];
    final version = _link?.version ?? -1;
    if (cleared is List && version != _lastClearVersion) {
      _lastClearVersion = version;
      final cells = <int, Color>{};
      for (final c in cleared.take(64)) {
        if (c is! List || c.length < 2 || c[0] is! num || c[1] is! num) {
          continue;
        }
        final i = (c[0] as num).toInt();
        final player = (c[1] as num).toInt();
        if (i < 0 || i >= _n * _n || player < 0 || player > 1) continue;
        cells[i] = _cellColor(context, player);
      }
      if (cells.isNotEmpty) _startClear(cells);
    }
    if (_score > _best) _best = _score;
    _hint = null;
    _ghost = null;
    _resigned = false;
    // A resignation ends the game with the board still live in the state.
    if (link.status == 'finished' && !_over) {
      _over = true;
      _resigned = true;
    }
  }

  /// The three tray slots as sent: a null slot or a piece's cells. A
  /// partner's state is read as data, so a slot that would not render
  /// (no cells, or cells outside a 5 by 5 box) comes back empty.
  List<_Piece?> _readTray(Object? raw) {
    final list = raw is List ? raw : const [];
    final tray = <_Piece?>[];
    for (var i = 0; i < 3; i++) {
      final slot = i < list.length ? list[i] : null;
      if (slot is! Map) {
        tray.add(null);
        continue;
      }
      final cells = <(int, int)>{};
      var sound = true;
      for (final c in (slot['cells'] as List? ?? const [])) {
        if (c is! List || c.length < 2 || c[0] is! num || c[1] is! num) {
          sound = false;
          break;
        }
        final cell = ((c[0] as num).toInt(), (c[1] as num).toInt());
        if (cell.$1 < 0 || cell.$1 > 4 || cell.$2 < 0 || cell.$2 > 4) {
          sound = false;
          break;
        }
        cells.add(cell);
      }
      tray.add(sound && cells.isNotEmpty ? _Piece(cells.toList()) : null);
    }
    return tray;
  }

  void _fresh() {
    _cells = List.filled(_n * _n, -1);
    _score = 0;
    _streak = 0;
    _turn = 0;
    _last = null;
    _hint = null;
    _ghost = null;
    _over = false;
    _resigned = false;
    _lastCleared = const [];
    _clearing = {};
    _refill();
  }

  void _startClear(Map<int, Color> cells) {
    _clearing = cells;
    _clearAnim.forward(from: 0);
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

  void _refill() {
    _tray = [
      for (var i = 0; i < 3; i++)
        _Piece(_shapes[_random.nextInt(_shapes.length)]),
    ];
    _selected = 0;
  }

  void _reset() {
    final link = _link;
    if (link == null) {
      setState(() {
        _fresh();
        _recent.add('New board. ${gamePlayerName(0)} places first.');
      });
      return;
    }
    if (link.active || link.invited) return;
    unawaited(_rematch());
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

  /// Rows and columns that would be full with [extra] squares filled.
  (List<int>, List<int>) _fullLines(Set<int> extra) {
    bool filled(int i) => _cells[i] >= 0 || extra.contains(i);
    return (
      [
        for (var r = 0; r < _n; r++)
          if (List.generate(_n, (c) => r * _n + c).every(filled)) r,
      ],
      [
        for (var c = 0; c < _n; c++)
          if (List.generate(_n, (r) => r * _n + c).every(filled)) c,
      ],
    );
  }

  void _select(int index) {
    if (_tray[index] == null) return;
    if (!_canPlay) {
      Feel.buzz(Buzz.error);
      return;
    }
    Feel.play(Sfx.select);
    setState(() {
      _selected = index;
      _hint = null;
    });
    _live.send(_link, {'sel': index});
  }

  void _place(int trayIndex, int row, int col) {
    if (_over) return;
    if (_link != null && !_link!.myTurn) {
      Feel.buzz(Buzz.error);
      return;
    }
    if (trayIndex < 0 || trayIndex > 2) return;
    final piece = _tray[trayIndex];
    if (piece == null) return;
    if (!_fits(piece, row, col)) {
      Feel.play(Sfx.error);
      setState(() => _hint = 'That piece does not fit there.');
      return;
    }
    _live.cancel();
    var text = '';
    var lines = 0;
    final clearedCells = <int, Color>{};
    final clearedPlayers = <int, int>{};
    setState(() {
      _ghost = null;
      final squares = {
        for (final (dr, dc) in piece.cells) (row + dr) * _n + col + dc,
      };
      for (final i in squares) {
        _cells[i] = _turn;
      }
      _tray[trayIndex] = null;
      _hint = null;
      // Full rows and columns clear together.
      final (fullRows, fullCols) = _fullLines(const {});
      lines = fullRows.length + fullCols.length;
      if (lines > 0) {
        _streak++;
        for (final r in fullRows) {
          for (var c = 0; c < _n; c++) {
            final i = r * _n + c;
            if (_cells[i] >= 0) {
              clearedCells[i] = _cellColor(context, _cells[i]);
              clearedPlayers[i] = _cells[i];
            }
            _cells[i] = -1;
          }
        }
        for (final c in fullCols) {
          for (var r = 0; r < _n; r++) {
            final i = r * _n + c;
            if (_cells[i] >= 0 && !clearedCells.containsKey(i)) {
              clearedCells[i] = _cellColor(context, _cells[i]);
              clearedPlayers[i] = _cells[i];
            }
            _cells[i] = -1;
          }
        }
      } else {
        _streak = 0;
      }
      _lastCleared = [
        for (final i in clearedCells.keys) [i, clearedPlayers[i] ?? _turn],
      ];
      final gained =
          piece.cells.length * 10 + lines * 80 * math.max<int>(1, _streak);
      _score += gained;
      if (_score > _best) _best = _score;
      text = lines > 0
          ? '${gamePlayerName(_turn)} cleared $lines '
                '${lines == 1 ? 'line' : 'lines'}, streak x$_streak.'
          : '${gamePlayerName(_turn)} placed a piece.';
      _last = text;
      _recent.add(text);
      if (_tray.every((p) => p == null)) _refill();
      _selected = _tray.indexWhere((p) => p != null);
      _turn = 1 - _turn;
      if (!_anyFit()) {
        _over = true;
        _recent.add('Nothing fits. Final score ${formatNumber(_score)}.');
      }
    });
    Feel.play(lines > 0 ? Sfx.clear : Sfx.place);
    if (clearedCells.isNotEmpty) _startClear(clearedCells);
    if (_link == null) return;
    final wire = _wire();
    if (_over) {
      // Co-op: a board with nothing left to fit has no winner.
      unawaited(_link!.finish('draw', wire));
    } else {
      unawaited(_link!.move(text, wire));
    }
  }

  // --- dragging a piece, streamed to the partner ---

  Offset _anchor(_Piece piece) {
    final step = _cell + _gap;
    return Offset(piece.cols * step / 2, piece.rows * step + _lift);
  }

  /// Follows the floating piece: its top-left square snaps to the nearest
  /// board square, and the watching phone gets the same square.
  void _dragTo(int index, Offset global) {
    final piece = _tray[index];
    final box = _gridKey.currentContext?.findRenderObject();
    if (piece == null || box is! RenderBox || !_canPlay) return;
    final local = box.globalToLocal(global - _anchor(piece));
    final step = _cell + _gap;
    final r = (local.dy / step).round();
    final c = (local.dx / step).round();
    final onBoard = r > -_n && r < _n && c > -_n && c < _n;
    final next = onBoard ? (index, r, c) : null;
    if (next == _ghost) return;
    setState(() => _ghost = next);
    final now = DateTime.now();
    if (next != null && now.difference(_lastTick).inMilliseconds >= 60) {
      _lastTick = now;
      Feel.play(Sfx.tick);
    }
    _live.send(_link, {
      'sel': index,
      if (next != null) ...{'r': r, 'c': c},
    });
  }

  void _dragDone(int index) {
    final ghost = _ghost;
    if (ghost == null || ghost.$1 != index) {
      setState(() => _ghost = null);
      _live.send(_link, {'sel': index});
      return;
    }
    final piece = _tray[index];
    if (piece != null && _fits(piece, ghost.$2, ghost.$3)) {
      _place(index, ghost.$2, ghost.$3);
      return;
    }
    Feel.play(Sfx.error);
    setState(() {
      _ghost = null;
      _hint = 'That piece does not fit there.';
    });
    _live.send(_link, {'sel': index});
  }

  Color _cellColor(BuildContext context, int value) => switch (value) {
    0 => Nest.partnerA(context),
    1 => Nest.partnerB(context),
    _ => Nest.n300,
  };

  Widget _piecePreview(
    BuildContext context,
    _Piece piece,
    double step,
    double size,
    Color color,
  ) {
    return SizedBox(
      width: piece.cols * step,
      height: piece.rows * step,
      child: Stack(
        children: [
          for (final (r, c) in piece.cells)
            Positioned(
              left: c * step,
              top: r * step,
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(size * 0.22),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String get _bannerText {
    if (_over) {
      return _resigned
          ? 'Board left at ${formatNumber(_score)}. Best together is ${formatNumber(_best)}.'
          : 'Nothing fits. ${formatNumber(_score)} together.';
    }
    if (_hint != null) return _hint!;
    final last = _last == null ? '' : '$_last ';
    return _turn == 0
        ? '${last}Your turn. Drag a piece onto the board.'
        : '$last${gamePlayerName(1)} is placing a piece.';
  }

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Block Bloom',
      subtitle: 'Co-op. Drag pieces in, clear rows and columns.',
      howToPlay:
          'Drag a piece from the tray onto the board, or pick one and tap '
          'a square to place its top-left corner there. Fill a whole row '
          'or column to clear it. Clearing on back-to-back turns builds '
          'the streak multiplier. The board ends when no piece fits.',
      recentTurns: _link?.recent ?? _recent,
      scores: [
        ('Score', formatNumber(_score)),
        ('Best', formatNumber(_best)),
        ('Streak', 'x$_streak'),
      ],
      bannerPlayer: _turn,
      bannerText: _bannerText,
      gameOver: _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: _reset,
      // The menu no longer offers a pass: turns hand over with each piece.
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
                      _cell = (constraints.maxWidth - _gap * (_n - 1)) / _n;
                      return _board(context);
                    },
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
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

  Widget _board(BuildContext context) {
    final colors = context.theme.colors;
    final placer = gamePlayerColor(context, _turn);
    // Where the dragged piece would land, whether it fits there, and the
    // lines it would clear.
    final ghost = _ghost;
    final piece = ghost == null ? null : _tray[ghost.$1];
    final squares = <int>{};
    var fits = false;
    if (ghost != null && piece != null) {
      fits = _fits(piece, ghost.$2, ghost.$3);
      for (final (dr, dc) in piece.cells) {
        final r = ghost.$2 + dr;
        final c = ghost.$3 + dc;
        if (r >= 0 && r < _n && c >= 0 && c < _n) squares.add(r * _n + c);
      }
    }
    final clearing = <int>{};
    if (fits) {
      final (rows, cols) = _fullLines(squares);
      for (final r in rows) {
        for (var c = 0; c < _n; c++) {
          clearing.add(r * _n + c);
        }
      }
      for (final c in cols) {
        for (var r = 0; r < _n; r++) {
          clearing.add(r * _n + c);
        }
      }
    }
    return Wrap(
      key: _gridKey,
      spacing: _gap,
      runSpacing: _gap,
      children: [
        for (var i = 0; i < _n * _n; i++)
          GestureDetector(
            onTap: () => _place(_selected, i ~/ _n, i % _n),
            child: Stack(
              children: [
                Container(
                  width: _cell,
                  height: _cell,
                  decoration: BoxDecoration(
                    color: _cells[i] >= 0
                        ? _cellColor(
                            context,
                            _cells[i],
                          ).withValues(alpha: clearing.contains(i) ? 0.55 : 1)
                        : squares.contains(i) && fits
                        ? placer.withValues(alpha: 0.45)
                        : colors.background,
                    borderRadius: BorderRadius.circular(7),
                    border: squares.contains(i) && !fits
                        ? Border.all(color: Nest.red, width: 2)
                        : _cells[i] < 0
                        ? Border.all(color: colors.border)
                        : null,
                  ),
                ),
                if (_clearing.containsKey(i))
                  AnimatedBuilder(
                    animation: _clearAnim,
                    builder: (context, _) {
                      final t = Curves.easeOut.transform(_clearAnim.value);
                      return Opacity(
                        opacity: 1 - t,
                        child: Transform.scale(
                          scale: 1 + 0.35 * t,
                          child: Container(
                            width: _cell,
                            height: _cell,
                            decoration: BoxDecoration(
                              color: _clearing[i],
                              borderRadius: BorderRadius.circular(7),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _traySlot(BuildContext context, int index) {
    final colors = context.theme.colors;
    final piece = _tray[index];
    final selected = index == _selected && piece != null;
    final color = gamePlayerColor(context, _turn);
    final slot = Container(
      height: 88,
      decoration: BoxDecoration(
        color: selected ? colors.foreground : colors.muted,
        borderRadius: BorderRadius.circular(24),
      ),
      alignment: Alignment.center,
      child: piece == null
          ? null
          : _piecePreview(context, piece, 19, 16, color),
    );
    if (piece == null) return slot;
    final anchor = _anchor(piece);
    return Semantics(
      button: true,
      selected: selected,
      label: 'Piece ${index + 1}, ${piece.cells.length} squares',
      child: GestureDetector(
        onTap: () => _select(index),
        child: Draggable<int>(
          data: index,
          maxSimultaneousDrags: _canPlay ? 1 : 0,
          dragAnchorStrategy: (_, _, _) => anchor,
          onDragStarted: () => _select(index),
          onDragUpdate: (d) => _dragTo(index, d.globalPosition),
          onDragEnd: (_) => _dragDone(index),
          feedback: IgnorePointer(
            child: _piecePreview(context, piece, _cell + _gap, _cell, color),
          ),
          childWhenDragging: Opacity(opacity: 0.35, child: slot),
          child: slot,
        ),
      ),
    );
  }
}
