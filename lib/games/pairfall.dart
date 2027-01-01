/// Pairfall, co-op falling blocks.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../feel.dart';
import '../format.dart';
import '../session.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

class PairfallPage extends StatefulWidget {
  const PairfallPage({super.key, this.link});

  /// The shared game; null only before the invite, or with no server.
  final GameLink? link;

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
  static const _kind = 'pairfall';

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
  GameLink? _link;

  @override
  void initState() {
    super.initState();
    _resetBoard();
    _startTimer();
    _link = widget.link;
    _bind();
  }

  @override
  void didUpdateWidget(PairfallPage old) {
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
    _timer?.cancel();
    super.dispose();
  }

  void _bind() {
    final link = _link;
    if (link == null) return;
    _load();
    link.addListener(_onLink);
    link.onLive = _onPartnerPiece;
  }

  /// The placer's falling piece, streamed while it moves so the watching
  /// phone sees the same fall instead of a frozen spawn.
  void _onPartnerPiece(Map<String, dynamic> live) {
    final link = _link;
    if (!mounted || link == null || _over) return;
    // Synced pause (spec): either phone pauses both. Handled before the
    // myTurn guard so the placer's gravity also stops when the watcher
    // pauses; the banner copy already reads correctly on both phones.
    final pause = live['pause'];
    if (pause is bool) {
      setState(() => _paused = pause);
      return;
    }
    if (link.myTurn) return;
    final piece = live['piece'];
    if (piece is! List) return;
    final cells = [
      for (final p in piece)
        if (p is List && p.length >= 2)
          ((p[0] as num).toInt(), (p[1] as num).toInt()),
    ];
    final px = (live['px'] as num?)?.toInt() ?? _px;
    final py = (live['py'] as num?)?.toInt() ?? _py;
    // Read as data: a frame that would sit outside the well is ignored.
    final inside = cells.every(
      (c) => px + c.$2 >= 0 && px + c.$2 < _cols && py + c.$1 < _rows,
    );
    if (cells.isEmpty || !inside) return;
    setState(() {
      _piece = cells;
      _px = px;
      _py = py;
    });
  }

  void _streamPiece() {
    final link = _link;
    if (link == null || !link.myTurn || _over) return;
    link.sendLive({
      'piece': [
        for (final (r, c) in _piece) [r, c],
      ],
      'px': _px,
      'py': _py,
    });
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
      'grid': [
        for (final row in _grid)
          for (final c in row) c < 0 ? -1 : f(c),
      ],
      'piece': [
        for (final (r, c) in _piece) [r, c],
      ],
      'px': _px,
      'py': _py,
      'player': f(_player),
      'starter': f(_starter),
      'score': _score,
      'lines': _lines,
      'over': _over,
      'lastEvent': _lastEvent,
    };
  }

  /// Redraws from the server's state, in this phone's colours.
  void _load() {
    final link = _link;
    if (link == null) return;
    final flip = !link.isHost;
    int f(int p) => flip ? 1 - p : p;
    final s = link.state;
    final raw = (s['grid'] as List?) ?? const [];
    _grid = List.generate(_rows, (r) {
      return List.generate(_cols, (c) {
        final i = r * _cols + c;
        final v = i < raw.length ? (raw[i] as num?)?.toInt() ?? -1 : -1;
        return v < 0 ? -1 : f(v);
      });
    });
    final piece = (s['piece'] as List?) ?? const [];
    _piece = [
      for (final p in piece)
        if (p is List && p.length >= 2)
          ((p[0] as num).toInt(), (p[1] as num).toInt()),
    ];
    _px = (s['px'] as num?)?.toInt() ?? 0;
    _py = (s['py'] as num?)?.toInt() ?? 0;
    // A partner's state is read as data: a piece outside the well would
    // index past the grid the first time it locks, so it respawns instead.
    final placed =
        _piece.isNotEmpty &&
        _piece.every((c) => _px + c.$2 >= 0 && _px + c.$2 < _cols) &&
        _piece.every((c) => _py + c.$1 < _rows);
    if (!placed) _spawn();
    _player = f((s['player'] as num?)?.toInt() ?? 0);
    _starter = f((s['starter'] as num?)?.toInt() ?? 0);
    _score = (s['score'] as num?)?.toInt() ?? 0;
    _lines = (s['lines'] as num?)?.toInt() ?? 0;
    _lastEvent = s['lastEvent'] as String?;
    _over = s['over'] as bool? ?? false;
    _resigned = false;
    // A resignation ends the game with the stack still live in the state.
    if (link.status == 'finished' && !_over) {
      _over = true;
      _resigned = true;
    }
  }

  void _fresh() {
    _starter = 0;
    _resetBoard();
    _startTimer();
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

  /// Hosts a fresh board with the partner.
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

  /// One placement is one turn: the well after the lock goes to the partner.
  void _dispatch() {
    final link = _link;
    if (link == null) return;
    final wire = _wire();
    if (_over) {
      unawaited(link.finish('draw', wire));
    } else {
      unawaited(link.move(_lastEvent ?? 'Placed a piece.', wire));
    }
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
    final link = _link;
    if (link == null) {
      setState(() {
        _starter = 1 - _starter;
        _resetBoard();
        _recent.add('New stack. ${gamePlayerName(_starter)} places first.');
      });
      _startTimer();
      return;
    }
    if (link.active || link.invited) return;
    unawaited(_rematch());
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
    // Only the placer's phone runs gravity; the other one draws the
    // frames it streams (_onPartnerPiece).
    if (_link != null && !_link!.myTurn) return;
    var locked = false;
    final lines = _lines;
    setState(() {
      if (!_collides(_piece, _px, _py + 1)) {
        _py++;
      } else {
        _lock();
        locked = true;
      }
    });
    if (locked) {
      Feel.play(_lines > lines ? Sfx.clear : Sfx.place);
      _dispatch();
    } else {
      _streamPiece();
    }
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
    if (_link != null && !_link!.myTurn) return _notYours();
    final free = !_collides(_piece, _px + dx, _py);
    free ? Feel.play(Sfx.tick) : Feel.buzz(Buzz.tick);
    setState(() {
      if (!_collides(_piece, _px + dx, _py)) _px += dx;
    });
    _streamPiece();
  }

  /// A control pressed while the partner is placing: felt, not heard.
  void _notYours() => Feel.buzz(Buzz.error);

  void _rotate() {
    if (_over || _paused) return;
    if (_link != null && !_link!.myTurn) return _notYours();
    Feel.play(Sfx.swap);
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
    _streamPiece();
  }

  void _drop() {
    if (_over || _paused) return;
    if (_link != null && !_link!.myTurn) return _notYours();
    final lines = _lines;
    setState(() {
      while (!_collides(_piece, _px, _py + 1)) {
        _py++;
        _score += 1;
      }
      _lock();
    });
    Feel.play(_lines > lines ? Sfx.clear : Sfx.drop);
    _dispatch();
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
      recentTurns: _link?.recent ?? _recent,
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
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: _playAgain,
      onPassTurn: () {
        if (_link != null) {
          return '';
        }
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
        final link = _link;
        if (link != null) {
          if (!link.active) return 'Nothing to resign.';
          unawaited(link.resign());
          return 'Stack left at ${formatNumber(_score)}.';
        }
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
                  if (_over) return;
                  Feel.play(Sfx.toggle);
                  setState(() => _paused = !_paused);
                  // Synced pause: the partner applies the same state, so
                  // the fall stops (or resumes) on both screens together.
                  _link?.sendLive({'pause': _paused});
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
