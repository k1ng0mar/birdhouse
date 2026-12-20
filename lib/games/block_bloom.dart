/// Block Bloom, Color Blocks mechanic.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../format.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

/// A tray piece: cell offsets from its top-left, plus a colour index
/// (0 cobalt, 1 tangerine, 2 black, 3 grey) so the board keeps who
/// placed what, as on the approved board.
class _Piece {
  final List<(int, int)> cells; // (row, col)
  final int tone;
  const _Piece(this.cells, this.tone);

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

class BlockBloomPage extends StatefulWidget {
  const BlockBloomPage({super.key, this.link});

  /// Non-null when the board is played from two phones.
  final GameLink? link;

  @override
  State<BlockBloomPage> createState() => _BlockBloomState();
}

class _BlockBloomState extends State<BlockBloomPage> {
  static const _n = 8;
  static const _kind = 'block_bloom';
  // Shared best, seeded from the board design. Persists for the session.
  // In memory only: the server keeps no per-board best scores.
  static int _best = 2860;

  final _random = math.Random();
  List<int> _cells = List.filled(_n * _n, -1); // -1 empty, else tone
  List<_Piece?> _tray = [null, null, null];
  int _selected = 0;
  int _score = 0;
  int _streak = 0;
  int _turn = 0;
  int? _lastPlacedBy;
  String? _hint;
  bool _over = false;
  bool _resigned = false;
  final List<String> _recent = [];
  GameLink? _link;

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

  // --- linked game: the server's state, the host's 0 ---

  Map<String, dynamic> _wire() {
    final flip = _link != null && !_link!.isHost;
    int f(int p) => flip ? 1 - p : p;
    return {
      'cells': [..._cells],
      'tray': [
        for (final p in _tray)
          p == null
              ? null
              : {
                  'tone': p.tone,
                  'cells': [
                    for (final (r, c) in p.cells) [r, c],
                  ],
                },
      ],
      'score': _score,
      'streak': _streak,
      'turn': f(_turn),
      'lastPlacedBy': _lastPlacedBy == null ? null : f(_lastPlacedBy!),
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
    final raw = (s['cells'] as List?) ?? const [];
    final cells = List.filled(_n * _n, -1);
    for (var i = 0; i < cells.length && i < raw.length; i++) {
      cells[i] = (raw[i] as num?)?.toInt() ?? -1;
    }
    _cells = cells;
    _tray = _readTray(s['tray']);
    // A partner's state is read as data: an empty tray would leave this
    // phone with no piece to place, so it refills.
    if (_tray.every((p) => p == null)) _refill();
    // The mover leaves the tray on the first piece they could still place.
    _selected = _tray.indexWhere((p) => p != null);
    _score = (s['score'] as num?)?.toInt() ?? 0;
    _streak = (s['streak'] as num?)?.toInt() ?? 0;
    _turn = f((s['turn'] as num?)?.toInt() ?? 0);
    final last = (s['lastPlacedBy'] as num?)?.toInt();
    _lastPlacedBy = last == null ? null : f(last);
    _over = s['over'] as bool? ?? false;
    _hint = null;
    _resigned = false;
    // A resignation ends the game with the board still live in the state.
    if (link.status == 'finished' && !_over) {
      _over = true;
      _resigned = true;
    }
  }

  /// The three tray slots as sent: a null slot or a piece's tone and cells.
  /// A partner's state is read as data, so a slot that would not render
  /// (no cells) comes back empty rather than crashing the board.
  List<_Piece?> _readTray(Object? raw) {
    final list = raw is List ? raw : const [];
    final tray = <_Piece?>[];
    for (var i = 0; i < 3; i++) {
      final slot = i < list.length ? list[i] : null;
      if (slot is! Map) {
        tray.add(null);
        continue;
      }
      final cells = <(int, int)>[];
      for (final c in (slot['cells'] as List? ?? const [])) {
        if (c is List && c.length >= 2) {
          cells.add(((c[0] as num).toInt(), (c[1] as num).toInt()));
        }
      }
      tray.add(
        cells.isEmpty
            ? null
            : _Piece(cells, (slot['tone'] as num?)?.toInt() ?? 0),
      );
    }
    return tray;
  }

  void _fresh() {
    _cells = List.filled(_n * _n, -1);
    _score = 0;
    _streak = 0;
    _turn = 0;
    _lastPlacedBy = null;
    _hint = null;
    _over = false;
    _resigned = false;
    _refill();
  }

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

  void _refill() {
    _tray = [
      for (var i = 0; i < 3; i++)
        _Piece(_shapes[_random.nextInt(_shapes.length)], _random.nextInt(4)),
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

  void _place(int trayIndex, int row, int col) {
    if (_over) return;
    if (_link != null && !_link!.myTurn) return;
    final piece = _tray[trayIndex];
    if (piece == null) return;
    if (!_fits(piece, row, col)) {
      setState(() => _hint = 'That piece does not fit there.');
      return;
    }
    var text = '';
    setState(() {
      for (final (dr, dc) in piece.cells) {
        _cells[(row + dr) * _n + col + dc] = piece.tone;
      }
      _tray[trayIndex] = null;
      _lastPlacedBy = _turn;
      _hint = null;
      // Full rows and columns clear together.
      final fullRows = [
        for (var r = 0; r < _n; r++)
          if (List.generate(_n, (c) => _cells[r * _n + c]).every((v) => v >= 0))
            r,
      ];
      final fullCols = [
        for (var c = 0; c < _n; c++)
          if (List.generate(_n, (r) => _cells[r * _n + c]).every((v) => v >= 0))
            c,
      ];
      final lines = fullRows.length + fullCols.length;
      if (lines > 0) {
        _streak++;
        for (final r in fullRows) {
          for (var c = 0; c < _n; c++) {
            _cells[r * _n + c] = -1;
          }
        }
        for (final c in fullCols) {
          for (var r = 0; r < _n; r++) {
            _cells[r * _n + c] = -1;
          }
        }
      } else {
        _streak = 0;
      }
      final gained =
          piece.cells.length * 10 + lines * 80 * math.max<int>(1, _streak);
      _score += gained;
      if (_score > _best) _best = _score;
      text = lines > 0
          ? '${gamePlayerName(_turn)} cleared $lines '
                '${lines == 1 ? 'line' : 'lines'}, streak x$_streak.'
          : '${gamePlayerName(_turn)} placed a piece.';
      _recent.add(text);
      if (_tray.every((p) => p == null)) _refill();
      _selected = _tray.indexWhere((p) => p != null);
      _turn = 1 - _turn;
      if (!_anyFit()) {
        _over = true;
        _recent.add('Nothing fits. Final score ${formatNumber(_score)}.');
      }
    });
    if (_link == null) return;
    final wire = _wire();
    if (_over) {
      unawaited(_link!.finish('me', wire));
    } else {
      unawaited(_link!.move(text, wire));
    }
  }

  Color _toneColor(BuildContext context, int tone) => switch (tone) {
    0 => Nest.partnerA(context),
    1 => Nest.partnerB(context),
    2 => context.theme.colors.foreground,
    _ => Nest.n300,
  };

  Widget _piecePreview(BuildContext context, _Piece piece, double cell) {
    return SizedBox(
      width: piece.cols * cell,
      height: piece.rows * cell,
      child: Stack(
        children: [
          for (final (r, c) in piece.cells)
            Positioned(
              left: c * cell,
              top: r * cell,
              child: Container(
                width: cell - 3,
                height: cell - 3,
                decoration: BoxDecoration(
                  color: _toneColor(context, piece.tone),
                  borderRadius: BorderRadius.circular(5),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return GameShell(
      title: 'Block Bloom',
      subtitle: 'Co-op. Drag pieces in, clear rows and columns.',
      howToPlay:
          'Pick a piece from the tray, then drag it onto the board or '
          'tap a square to place it there. Fill a whole row or column '
          'to clear it. Clearing on back-to-back turns builds the '
          'streak multiplier. The board ends when no piece fits.',
      recentTurns: _link?.recent ?? _recent,
      scores: [
        ('Score', formatNumber(_score)),
        ('Best', formatNumber(_best)),
        ('Streak', 'x$_streak'),
      ],
      bannerPlayer: _turn,
      bannerText: _over
          ? _resigned
                ? 'Board left at ${formatNumber(_score)}. Best together is ${formatNumber(_best)}.'
                : 'Nothing fits. ${formatNumber(_score)} together.'
          : _hint ?? 'Your piece, ${gamePlayerName(_turn)}.',
      gameOver: _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: _reset,
      onPassTurn: () {
        if (_link != null) {
          return 'Turns follow the two phones. Play to hand it over.';
        }
        if (_over) return 'The board is finished. Play again to keep going.';
        setState(() {
          _recent.add('${gamePlayerName(_turn)} passed the piece.');
          _turn = 1 - _turn;
        });
        return 'Piece passed to ${gamePlayerName(_turn)}.';
      },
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
                      const gap = 3.0;
                      final cell = (constraints.maxWidth - gap * 7) / _n;
                      return Wrap(
                        spacing: gap,
                        runSpacing: gap,
                        children: [
                          for (var i = 0; i < _n * _n; i++)
                            DragTarget<int>(
                              onAcceptWithDetails: (details) =>
                                  _place(details.data, i ~/ _n, i % _n),
                              builder: (context, candidate, rejected) =>
                                  GestureDetector(
                                    onTap: () =>
                                        _place(_selected, i ~/ _n, i % _n),
                                    child: Container(
                                      width: cell,
                                      height: cell,
                                      decoration: BoxDecoration(
                                        color: _cells[i] < 0
                                            ? colors.background
                                            : _toneColor(context, _cells[i]),
                                        borderRadius: BorderRadius.circular(7),
                                        border: _cells[i] < 0
                                            ? Border.all(color: colors.border)
                                            : candidate.isNotEmpty
                                            ? Border.all(
                                                color: colors.foreground,
                                                width: 2,
                                              )
                                            : null,
                                      ),
                                    ),
                                  ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  'DRAG A PIECE IN',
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
              if (_lastPlacedBy != null)
                Text(
                  '${gamePlayerName(_lastPlacedBy!).toUpperCase()} PLACED LAST',
                  style: Nest.ui(
                    12,
                    16,
                    FontWeight.w700,
                    color: _lastPlacedBy == 0
                        ? Nest.partnerAText(context)
                        : Nest.partnerBText(context),
                  ).copyWith(letterSpacing: 1.1),
                ),
            ],
          ),
          const SizedBox(height: 10),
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

  Widget _traySlot(BuildContext context, int index) {
    final colors = context.theme.colors;
    final piece = _tray[index];
    final selected = index == _selected && piece != null;
    final slot = Container(
      height: 88,
      decoration: BoxDecoration(
        color: selected ? colors.foreground : colors.muted,
        borderRadius: BorderRadius.circular(24),
      ),
      alignment: Alignment.center,
      child: piece == null ? null : _piecePreview(context, piece, 19),
    );
    if (piece == null) return slot;
    return GestureDetector(
      onTap: () => setState(() {
        _selected = index;
        _hint = null;
      }),
      child: Draggable<int>(
        data: index,
        feedback: Material(
          color: Colors.transparent,
          child: _piecePreview(context, piece, 34),
        ),
        childWhenDragging: Opacity(opacity: 0.35, child: slot),
        child: slot,
      ),
    );
  }
}
