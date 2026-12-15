import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'demo_data.dart';
import 'theme.dart';

/// Game boards batch 1: Four in a Row, Find the Match, Dots and Boxes,
/// Tower Together. Approved boards: shots/games-boards-v19/, DIRECTION.md.
/// shortcut: local pass-and-play on one device, wire each board to the Rust
/// realtime backend when it lands so partners play from their own phones.
/// No nav bar inside a game (pushed route, ruling 2026-12-15).

String _name(int player) => player == 0 ? Demo.selfName : Demo.partnerName;

Color _color(BuildContext context, int player) =>
    player == 0 ? Nest.partnerA(context) : Nest.partnerB(context);

/// Shared chrome: back link, redesigned menu button (40px white rounded
/// square, hairline border, three dots), title, score cards, turn banner.
/// Content starts at the 60px top rule, adapted: SafeArea plus 16.
class _GameShell extends StatefulWidget {
  final String title;
  final String subtitle;
  final String howToPlay;
  final List<String> recentTurns;
  final List<(String, String)> scores; // (label, value), Dots-and-Boxes style
  final int bannerPlayer;
  final String bannerText;
  final bool gameOver;
  final VoidCallback onPlayAgain;
  final String Function() onPassTurn;
  final String Function() onResign;
  final Widget board;

  const _GameShell({
    required this.title,
    required this.subtitle,
    required this.howToPlay,
    required this.recentTurns,
    required this.scores,
    required this.bannerPlayer,
    required this.bannerText,
    required this.gameOver,
    required this.onPlayAgain,
    required this.onPassTurn,
    required this.onResign,
    required this.board,
  });

  @override
  State<_GameShell> createState() => _GameShellState();
}

class _GameShellState extends State<_GameShell> {
  // shortcut: no sound assets yet, the toggle is state only until sounds land.
  bool _muted = false;

  void _say(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _sheet(String heading, List<Widget> children) {
    return showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        alignment: Alignment.topRight,
        insetPadding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
        backgroundColor: Nest.n900,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: SizedBox(
          width: 280,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  heading,
                  style: Nest.display(19, 23, FontWeight.w700, color: Nest.n0),
                ),
                const SizedBox(height: 8),
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _menu() async {
    final action = await showDialog<String>(
      context: context,
      builder: (context) => Dialog(
        alignment: Alignment.topRight,
        insetPadding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
        backgroundColor: Nest.n900,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: SizedBox(
          width: 260,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _menuRow(context, Icons.help_outline, 'How to play', 'how'),
                _menuRow(
                  context,
                  Icons.volume_off_outlined,
                  'Mute sounds',
                  'mute',
                  trailing: _muted
                      ? const Icon(Icons.check, size: 19, color: Nest.n0)
                      : null,
                ),
                _menuRow(context, Icons.history, 'Recent turns', 'recent'),
                _menuRow(context, Icons.swap_horiz, 'Pass turn', 'pass'),
                _menuRow(
                  context,
                  Icons.flag_outlined,
                  'Resign match',
                  'resign',
                  color: Nest.redDark,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'how':
        await _sheet('How to play', [
          Text(
            widget.howToPlay,
            style: Nest.ui(15, 21, FontWeight.w500, color: Nest.n300),
          ),
        ]);
      case 'mute':
        setState(() => _muted = !_muted);
        _say(_muted ? 'Sounds muted.' : 'Sounds on.');
      case 'recent':
        await _sheet('Recent turns', [
          if (widget.recentTurns.isEmpty)
            Text(
              'No turns yet. The first one is yours.',
              style: Nest.ui(15, 21, FontWeight.w500, color: Nest.n300),
            )
          else
            for (final turn in widget.recentTurns.reversed.take(8))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(
                  turn,
                  style: Nest.ui(15, 20, FontWeight.w500, color: Nest.n300),
                ),
              ),
        ]);
      case 'pass':
        _say(widget.onPassTurn());
      case 'resign':
        _say(widget.onResign());
    }
  }

  Widget _menuRow(
    BuildContext context,
    IconData icon,
    String label,
    String action, {
    Color color = Nest.n0,
    Widget? trailing,
  }) {
    return GestureDetector(
      onTap: () => Navigator.of(context).pop(action),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        child: Row(
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: Nest.ui(16, 20, FontWeight.w600, color: color),
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Semantics(
                    button: true,
                    label: 'Back to Games',
                    child: GestureDetector(
                      onTap: () => Navigator.of(context).pop(),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.chevron_left,
                            size: 20,
                            color: colors.mutedForeground,
                          ),
                          Text(
                            'Games',
                            style: Nest.ui(
                              16,
                              20,
                              FontWeight.w700,
                              color: colors.mutedForeground,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Spacer(),
                  Semantics(
                    button: true,
                    label: 'Game menu',
                    child: GestureDetector(
                      onTap: _menu,
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: colors.background,
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(color: colors.border),
                        ),
                        child: Icon(
                          Icons.more_horiz,
                          size: 22,
                          color: colors.foreground,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                widget.title,
                style: Nest.display(
                  32,
                  36,
                  FontWeight.w800,
                  color: colors.foreground,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                widget.subtitle,
                style: Nest.ui(
                  15,
                  20,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  for (final (i, score) in widget.scores.indexed) ...[
                    if (i > 0) const SizedBox(width: 12),
                    Expanded(child: _ScoreCard(score.$1, score.$2)),
                  ],
                ],
              ),
              const SizedBox(height: 16),
              Expanded(child: widget.board),
              const SizedBox(height: 16),
              _TurnBanner(
                player: widget.bannerPlayer,
                text: widget.bannerText,
                gameOver: widget.gameOver,
                onPlayAgain: widget.onPlayAgain,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScoreCard extends StatelessWidget {
  final String label;
  final String value;
  const _ScoreCard(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 13, 16, 14),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Nest.ui(
              14,
              18,
              FontWeight.w600,
              color: colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 2),
          // Four-figure scores shrink instead of wrapping in a 3-card row.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: Nest.display(
                28,
                32,
                FontWeight.w800,
                color: colors.foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TurnBanner extends StatelessWidget {
  final int player;
  final String text;
  final bool gameOver;
  final VoidCallback onPlayAgain;
  const _TurnBanner({
    required this.player,
    required this.text,
    required this.gameOver,
    required this.onPlayAgain,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: colors.foreground,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: _color(context, player),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Text(
              _name(player)[0],
              style: Nest.ui(
                16,
                20,
                FontWeight.w700,
                color: player == 0 ? Nest.n0 : Nest.n900,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: Nest.ui(16, 21, FontWeight.w600, color: colors.background),
            ),
          ),
          if (gameOver)
            GestureDetector(
              onTap: onPlayAgain,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: colors.background,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'Play again',
                  style: Nest.ui(
                    14,
                    18,
                    FontWeight.w700,
                    color: colors.foreground,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Board panel shared by the three grid boards.
Widget _panel(BuildContext context, Widget child, {bool bordered = false}) {
  final colors = context.theme.colors;
  return Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: bordered ? colors.background : colors.muted,
      borderRadius: BorderRadius.circular(28),
      border: bordered ? Border.all(color: colors.border) : null,
    ),
    child: child,
  );
}

// ---------------------------------------------------------------------------
// Four in a Row
// ---------------------------------------------------------------------------

class FourInRowPage extends StatefulWidget {
  const FourInRowPage({super.key});

  @override
  State<FourInRowPage> createState() => _FourInRowState();
}

class _FourInRowState extends State<FourInRowPage> {
  static const _cols = 7;
  static const _rows = 6;
  // -1 empty, else player. Index row * _cols + col, row 0 at the top.
  List<int> _cells = List.filled(_cols * _rows, -1);
  Set<int> _winning = {};
  int _turn = 0;
  int _starter = 0;
  int? _winner;
  bool _draw = false;
  final List<int> _wins = [0, 0];
  final List<String> _recent = [];

  int get _moves => _cells.where((c) => c >= 0).length;
  bool get _over => _winner != null || _draw;

  void _reset() {
    setState(() {
      _cells = List.filled(_cols * _rows, -1);
      _winning = {};
      _starter = 1 - _starter;
      _turn = _starter;
      _winner = null;
      _draw = false;
      _recent.add('New board. ${_name(_starter)} starts.');
    });
  }

  void _drop(int col) {
    if (_over) return;
    var row = _rows - 1;
    while (row >= 0 && _cells[row * _cols + col] >= 0) {
      row--;
    }
    if (row < 0) return;
    setState(() {
      _cells[row * _cols + col] = _turn;
      _recent.add('${_name(_turn)} dropped in column ${col + 1}.');
      _winning = _lineThrough(row, col);
      if (_winning.isNotEmpty) {
        _winner = _turn;
        _wins[_turn]++;
        _recent.add('${_name(_turn)} connected four.');
      } else if (_moves == _cols * _rows) {
        _draw = true;
        _recent.add('Board full. A draw.');
      } else {
        _turn = 1 - _turn;
      }
    });
  }

  Set<int> _lineThrough(int row, int col) {
    final player = _cells[row * _cols + col];
    for (final (dr, dc) in [(0, 1), (1, 0), (1, 1), (1, -1)]) {
      final line = <int>{row * _cols + col};
      for (final sign in [1, -1]) {
        var r = row + dr * sign;
        var c = col + dc * sign;
        while (r >= 0 &&
            r < _rows &&
            c >= 0 &&
            c < _cols &&
            _cells[r * _cols + c] == player) {
          line.add(r * _cols + c);
          r += dr * sign;
          c += dc * sign;
        }
      }
      if (line.length >= 4) return line;
    }
    return {};
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return _GameShell(
      title: 'Four in a Row',
      subtitle: 'Versus. Drop a disc, connect four.',
      howToPlay:
          'Tap a column to drop your disc. First to line up four of their '
          'colour, across, down or diagonally, takes the board.',
      recentTurns: _recent,
      scores: [
        ('${Demo.selfName} wins', '${_wins[0]}'),
        ('${Demo.partnerName} wins', '${_wins[1]}'),
        ('Moves', '$_moves'),
      ],
      bannerPlayer: _winner ?? _turn,
      bannerText: _draw
          ? 'A draw. Nobody blinked.'
          : _winner != null
          ? '${_name(_winner!)} connected four.'
          : _turn == 0
          ? 'Your drop, ${Demo.selfName}.'
          : '${Demo.partnerName} drops next.',
      gameOver: _over,
      onPlayAgain: _reset,
      onPassTurn: () {
        if (_over) return 'The board is finished. Play again to keep going.';
        setState(() {
          _recent.add('${_name(_turn)} passed.');
          _turn = 1 - _turn;
        });
        return 'Turn passed to ${_name(_turn)}.';
      },
      onResign: () {
        if (_over) return 'The board is already finished.';
        setState(() {
          _winner = 1 - _turn;
          _wins[_winner!]++;
          _recent.add('${_name(_turn)} resigned.');
        });
        return 'Match resigned. ${_name(_winner!)} takes this one.';
      },
      // Panel hugs the 7x6 grid instead of stretching to the full
      // board area, which left tall empty bands above and below.
      board: Center(
        child: AspectRatio(
          aspectRatio: _cols / _rows,
          child: _panel(
            context,
            LayoutBuilder(
              builder: (context, constraints) {
                final cell = math.min(
                  constraints.maxWidth / _cols,
                  constraints.maxHeight / _rows,
                );
                return Center(
                  child: SizedBox(
                    width: cell * _cols,
                    height: cell * _rows,
                    child: Row(
                      children: [
                        for (var col = 0; col < _cols; col++)
                          GestureDetector(
                            onTap: () => _drop(col),
                            child: SizedBox(
                              width: cell,
                              child: Column(
                                children: [
                                  for (var row = 0; row < _rows; row++)
                                    SizedBox(
                                      width: cell,
                                      height: cell,
                                      child: Center(
                                        child: Container(
                                          width: cell * 0.8,
                                          height: cell * 0.8,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: _cells[row * _cols + col] < 0
                                                ? colors.background
                                                : _color(
                                                    context,
                                                    _cells[row * _cols + col],
                                                  ),
                                            border:
                                                _winning.contains(
                                                  row * _cols + col,
                                                )
                                                ? Border.all(
                                                    color: colors.foreground,
                                                    width: 3,
                                                  )
                                                : null,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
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
    );
  }
}

// ---------------------------------------------------------------------------
// Find the Match
// ---------------------------------------------------------------------------

class FindMatchPage extends StatefulWidget {
  const FindMatchPage({super.key});

  @override
  State<FindMatchPage> createState() => _FindMatchState();
}

class _FindMatchState extends State<FindMatchPage> {
  static const _icons = [
    Icons.local_florist,
    Icons.star,
    Icons.music_note,
    Icons.wb_sunny,
    Icons.pets,
    Icons.rocket_launch,
  ];
  List<int> _deck = []; // pair id per card
  Set<int> _faceUp = {};
  Map<int, int> _matchedBy = {}; // card index -> player who claimed the pair
  int _turn = 0;
  int _starter = 0;
  int? _winner;
  bool _locked = false;
  Timer? _flipBack;
  final List<String> _recent = [];

  int _pairs(int player) =>
      _matchedBy.values.where((p) => p == player).length ~/ 2;
  bool get _over => _winner != null || _matchedBy.length == _deck.length;

  @override
  void initState() {
    super.initState();
    _deal();
  }

  @override
  void dispose() {
    _flipBack?.cancel();
    super.dispose();
  }

  void _deal() {
    _deck = [
      for (var i = 0; i < _icons.length; i++) ...[i, i],
    ]..shuffle(math.Random());
    _faceUp = {};
    _matchedBy = {};
    _winner = null;
    _locked = false;
  }

  void _reset() {
    _flipBack?.cancel();
    setState(() {
      _deal();
      _starter = 1 - _starter;
      _turn = _starter;
      _recent.add('New deck. ${_name(_starter)} flips first.');
    });
  }

  void _flip(int index) {
    if (_over ||
        _locked ||
        _faceUp.contains(index) ||
        _matchedBy.containsKey(index)) {
      return;
    }
    setState(() => _faceUp.add(index));
    if (_faceUp.length < 2) return;
    final picks = _faceUp.toList();
    if (_deck[picks[0]] == _deck[picks[1]]) {
      setState(() {
        _matchedBy[picks[0]] = _turn;
        _matchedBy[picks[1]] = _turn;
        _faceUp = {};
        _recent.add('${_name(_turn)} found a pair and flips again.');
        if (_matchedBy.length == _deck.length) {
          _winner = _pairs(0) == _pairs(1)
              ? -1
              : (_pairs(0) > _pairs(1) ? 0 : 1);
          _recent.add(
            _winner == -1
                ? 'Even pairs. A draw.'
                : '${_name(_winner!)} takes the deck.',
          );
        }
      });
    } else {
      _locked = true;
      _flipBack = Timer(const Duration(milliseconds: 750), () {
        if (!mounted) return;
        setState(() {
          _faceUp = {};
          _locked = false;
          _recent.add('${_name(_turn)} missed.');
          _turn = 1 - _turn;
        });
      });
    }
  }

  // Pair faces cycle the couple's colours, as on the board design.
  (Color, Color) _faceColors(BuildContext context, int pair) {
    final colors = context.theme.colors;
    return switch (pair % 4) {
      0 => (Nest.partnerA(context), Nest.n0),
      1 => (Nest.partnerB(context), Nest.n900),
      2 => (colors.foreground, colors.background),
      _ => (colors.background, colors.foreground),
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return _GameShell(
      title: 'Find the Match',
      subtitle: 'Versus. Flip two, remember everything.',
      howToPlay:
          'Flip two cards. Match a pair to claim it and flip again. '
          'Miss, and the cards turn back for the other player. '
          'Most pairs when the deck runs out wins.',
      recentTurns: _recent,
      scores: [
        ('${Demo.selfName} pairs', '${_pairs(0)}'),
        ('${Demo.partnerName} pairs', '${_pairs(1)}'),
        ('Left', '${_icons.length - _pairs(0) - _pairs(1)}'),
      ],
      bannerPlayer: (_winner != null && _winner! >= 0) ? _winner! : _turn,
      bannerText: _winner == -1
          ? 'Even pairs. A draw.'
          : _winner != null
          ? '${_name(_winner!)} takes the deck.'
          : _turn == 0
          ? 'Your flip, ${Demo.selfName}.'
          : '${Demo.partnerName} flips next.',
      gameOver: _over,
      onPlayAgain: _reset,
      onPassTurn: () {
        if (_over) return 'The deck is finished. Play again to keep going.';
        _flipBack?.cancel();
        setState(() {
          _faceUp = {};
          _locked = false;
          _recent.add('${_name(_turn)} passed.');
          _turn = 1 - _turn;
        });
        return 'Turn passed to ${_name(_turn)}.';
      },
      onResign: () {
        if (_over) return 'The deck is already finished.';
        _flipBack?.cancel();
        setState(() {
          _winner = 1 - _turn;
          _recent.add('${_name(_turn)} resigned.');
        });
        return 'Match resigned. ${_name(_winner!)} takes this one.';
      },
      board: _panel(
        context,
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = 10.0;
            final w = (constraints.maxWidth - gap * 3) / 4;
            final h = (constraints.maxHeight - gap * 2) / 3;
            final cardW = math.min(w, h * 0.78);
            final cardH = cardW / 0.78;
            return Center(
              child: SizedBox(
                width: cardW * 4 + gap * 3,
                height: cardH * 3 + gap * 2,
                child: Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (var i = 0; i < _deck.length; i++)
                      _card(context, colors, i, cardW, cardH),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _card(
    BuildContext context,
    FColors colors,
    int index,
    double w,
    double h,
  ) {
    final owner = _matchedBy[index];
    final up = owner != null || _faceUp.contains(index);
    final (bg, fg) = _faceColors(context, _deck[index]);
    return GestureDetector(
      onTap: () => _flip(index),
      child: Container(
        width: w,
        height: h,
        decoration: BoxDecoration(
          color: up ? bg : colors.foreground,
          borderRadius: BorderRadius.circular(18),
          border: owner != null
              ? Border.all(color: _color(context, owner), width: 3)
              : up && bg == colors.background
              ? Border.all(color: colors.border)
              : null,
        ),
        alignment: Alignment.center,
        child: up
            ? Icon(_icons[_deck[index]], size: w * 0.42, color: fg)
            : Container(width: 6, height: 6, color: colors.background),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Dots and Boxes, 6x6
// ---------------------------------------------------------------------------

class DotsBoxesPage extends StatefulWidget {
  const DotsBoxesPage({super.key});

  @override
  State<DotsBoxesPage> createState() => _DotsBoxesState();
}

class _DotsBoxesState extends State<DotsBoxesPage> {
  static const _n = 6; // boxes per side
  // h[row][col]: edge above box row, row 0..6. v[row][col]: left of box col.
  List<List<bool>> _h = [];
  List<List<bool>> _v = [];
  List<List<int>> _owner = []; // -1 unclaimed, else player
  (bool, int, int, int)? _lastEdge; // (horizontal, row, col, player)
  int _turn = 0;
  int _starter = 0;
  int? _winner;
  final List<String> _recent = [];

  int _boxes(int player) =>
      _owner.expand((r) => r).where((o) => o == player).length;
  bool get _over => _winner != null || _boxes(0) + _boxes(1) == _n * _n;

  @override
  void initState() {
    super.initState();
    _clear();
  }

  void _clear() {
    _h = List.generate(_n + 1, (_) => List.filled(_n, false));
    _v = List.generate(_n, (_) => List.filled(_n + 1, false));
    _owner = List.generate(_n, (_) => List.filled(_n, -1));
    _lastEdge = null;
    _winner = null;
  }

  void _reset() {
    setState(() {
      _clear();
      _starter = 1 - _starter;
      _turn = _starter;
      _recent.add('New board. ${_name(_starter)} draws first.');
    });
  }

  bool _boxClosed(int r, int c) =>
      _h[r][c] && _h[r + 1][c] && _v[r][c] && _v[r][c + 1];

  void _play(bool horizontal, int r, int c) {
    if (_over) return;
    if (horizontal ? _h[r][c] : _v[r][c]) return;
    setState(() {
      if (horizontal) {
        _h[r][c] = true;
      } else {
        _v[r][c] = true;
      }
      _lastEdge = (horizontal, r, c, _turn);
      // The boxes this edge can close.
      final candidates = horizontal
          ? [(r - 1, c), (r, c)]
          : [(r, c - 1), (r, c)];
      var claimed = 0;
      for (final (br, bc) in candidates) {
        if (br >= 0 &&
            br < _n &&
            bc >= 0 &&
            bc < _n &&
            _owner[br][bc] < 0 &&
            _boxClosed(br, bc)) {
          _owner[br][bc] = _turn;
          claimed++;
        }
      }
      if (claimed > 0) {
        _recent.add(
          '${_name(_turn)} closed $claimed '
          '${claimed == 1 ? 'box' : 'boxes'} and goes again.',
        );
        if (_boxes(0) + _boxes(1) == _n * _n) {
          _winner = _boxes(0) == _boxes(1)
              ? -1
              : (_boxes(0) > _boxes(1) ? 0 : 1);
          _recent.add(
            _winner == -1
                ? 'Even boxes. A draw.'
                : '${_name(_winner!)} takes the board.',
          );
        }
      } else {
        _recent.add('${_name(_turn)} drew a line.');
        _turn = 1 - _turn;
      }
    });
  }

  void _tap(Offset local, double size) {
    final step = size / _n;
    final gx = local.dx / step;
    final gy = local.dy / step;
    // Nearest horizontal edge (row snapped, col floored) vs vertical edge.
    final hr = gy.round().clamp(0, _n);
    final hc = gx.floor().clamp(0, _n - 1);
    final vr = gy.floor().clamp(0, _n - 1);
    final vc = gx.round().clamp(0, _n);
    final dh = (gy - hr).abs();
    final dv = (gx - vc).abs();
    if (math.min(dh, dv) > 0.42) return; // tapped a box middle, not an edge
    if (dh <= dv) {
      _play(true, hr, hc);
    } else {
      _play(false, vr, vc);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _GameShell(
      title: 'Dots and Boxes',
      subtitle: 'Versus. Bigger board, longer endgame.',
      howToPlay:
          'Tap between two dots to draw a line. Close the fourth side of '
          'a box to claim it in your colour and draw again. '
          'Most boxes on the 6 by 6 board wins.',
      recentTurns: _recent,
      scores: [
        ('${Demo.selfName} boxes', '${_boxes(0)}'),
        ('${Demo.partnerName} boxes', '${_boxes(1)}'),
        ('Left', '${_n * _n - _boxes(0) - _boxes(1)}'),
      ],
      bannerPlayer: (_winner != null && _winner! >= 0) ? _winner! : _turn,
      bannerText: _winner == -1
          ? 'Even boxes. A draw.'
          : _winner != null
          ? '${_name(_winner!)} takes the board.'
          : _turn == 0
          ? 'Your line, ${Demo.selfName}.'
          : '${Demo.partnerName} draws next.',
      gameOver: _over,
      onPlayAgain: _reset,
      onPassTurn: () {
        if (_over) return 'The board is finished. Play again to keep going.';
        setState(() {
          _recent.add('${_name(_turn)} passed.');
          _turn = 1 - _turn;
        });
        return 'Turn passed to ${_name(_turn)}.';
      },
      onResign: () {
        if (_over) return 'The board is already finished.';
        setState(() {
          _winner = 1 - _turn;
          _recent.add('${_name(_turn)} resigned.');
        });
        return 'Match resigned. ${_name(_winner!)} takes this one.';
      },
      board: _panel(
        context,
        LayoutBuilder(
          builder: (context, constraints) {
            final size = math.min(constraints.maxWidth, constraints.maxHeight);
            return Center(
              child: GestureDetector(
                onTapDown: (d) => _tap(d.localPosition, size),
                child: CustomPaint(
                  size: Size.square(size),
                  painter: _DotsPainter(
                    h: _h,
                    v: _v,
                    owner: _owner,
                    lastEdge: _lastEdge,
                    lastPlayer: _lastEdge?.$4 ?? _turn,
                    colors: context.theme.colors,
                    partnerA: Nest.partnerA(context),
                    partnerB: Nest.partnerB(context),
                    textA: Nest.partnerAText(context),
                    textB: Nest.partnerBText(context),
                  ),
                ),
              ),
            );
          },
        ),
        bordered: true,
      ),
    );
  }
}

class _DotsPainter extends CustomPainter {
  final List<List<bool>> h;
  final List<List<bool>> v;
  final List<List<int>> owner;
  final (bool, int, int, int)? lastEdge;
  final int lastPlayer;
  final FColors colors;
  final Color partnerA;
  final Color partnerB;
  final Color textA;
  final Color textB;

  const _DotsPainter({
    required this.h,
    required this.v,
    required this.owner,
    required this.lastEdge,
    required this.lastPlayer,
    required this.colors,
    required this.partnerA,
    required this.partnerB,
    required this.textA,
    required this.textB,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final n = owner.length;
    final step = size.width / n;
    Offset dot(int r, int c) => Offset(c * step, r * step);

    // Claimed boxes: partner tint plus initial.
    for (var r = 0; r < n; r++) {
      for (var c = 0; c < n; c++) {
        final o = owner[r][c];
        if (o < 0) continue;
        final rect = Rect.fromLTWH(
          c * step + 4,
          r * step + 4,
          step - 8,
          step - 8,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(8)),
          Paint()
            ..color = (o == 0 ? partnerA : partnerB).withValues(alpha: 0.14),
        );
        final text = TextPainter(
          text: TextSpan(
            text: _name(o)[0],
            style: Nest.display(
              step * 0.34,
              step * 0.4,
              FontWeight.w800,
              color: o == 0 ? textA : textB,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        text.paint(
          canvas,
          rect.center - Offset(text.width / 2, text.height / 2),
        );
      }
    }

    void edge(Offset a, Offset b, bool drawn, bool isLast) {
      canvas.drawLine(
        a,
        b,
        Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = drawn ? 5 : 2
          ..color = !drawn
              ? colors.border
              : isLast
              ? (lastPlayer == 0 ? partnerA : partnerB)
              : colors.foreground,
      );
    }

    for (var r = 0; r <= n; r++) {
      for (var c = 0; c < n; c++) {
        edge(
          dot(r, c),
          dot(r, c + 1),
          h[r][c],
          lastEdge?.$1 == true && lastEdge?.$2 == r && lastEdge?.$3 == c,
        );
      }
    }
    for (var r = 0; r < n; r++) {
      for (var c = 0; c <= n; c++) {
        edge(
          dot(r, c),
          dot(r + 1, c),
          v[r][c],
          lastEdge?.$1 == false && lastEdge?.$2 == r && lastEdge?.$3 == c,
        );
      }
    }
    for (var r = 0; r <= n; r++) {
      for (var c = 0; c <= n; c++) {
        canvas.drawCircle(dot(r, c), 5, Paint()..color = colors.foreground);
      }
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => true;
}

// ---------------------------------------------------------------------------
// Tower Together
// ---------------------------------------------------------------------------

class _Block {
  double x; // centre
  double z;
  double w; // footprint along x
  double d; // footprint along z
  final int player; // who dropped it, -1 for the base
  _Block(this.x, this.z, this.w, this.d, this.player);
}

class _Falling {
  final _Block block;
  final int level;
  double drop = 0; // how far it has fallen, in levels
  _Falling(this.block, this.level);
}

class TowerTogetherPage extends StatefulWidget {
  const TowerTogetherPage({super.key});

  @override
  State<TowerTogetherPage> createState() => _TowerState();
}

class _TowerState extends State<TowerTogetherPage>
    with SingleTickerProviderStateMixin {
  static const _full = 3.0; // starting footprint
  static const _range = 3.0; // slide travel each way
  static const _perfectWindow = 0.14;
  // Shared best, seeded from the board design. Persists for the session.
  // shortcut: in-memory only, move to the backend profile when sync lands.
  static int _best = 23;

  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  List<_Block> _layers = [];
  final List<_Falling> _falling = [];
  int _turn = 0;
  double _pos = -_range; // moving block centre along its axis
  int _dir = 1;
  int _combo = 0;
  int _perfects = 0;
  double _ring = 1; // perfect ring flash progress, 1 = done
  double _camera = 0; // smoothed tower height the camera follows
  bool _over = false;
  bool _resigned = false;
  final List<String> _recent = [];

  int get _height => _layers.length - 1;
  bool get _slideX => _layers.length.isOdd; // axis alternates each layer
  double get _speed => math.min(1.15 + _height * 0.09, 3.4);

  @override
  void initState() {
    super.initState();
    _resetTower();
    _ticker = createTicker(_tick)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _resetTower() {
    _layers = [_Block(0, 0, _full, _full, -1)];
    _falling.clear();
    _turn = 0;
    _pos = -_range;
    _dir = 1;
    _combo = 0;
    _perfects = 0;
    _ring = 1;
    _camera = 0;
    _over = false;
    _resigned = false;
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (dt <= 0 || dt > 0.1) return;
    // Hold still while the menu or a sheet is over the board.
    if (ModalRoute.of(context)?.isCurrent != true) return;
    setState(() {
      if (!_over) {
        _pos += _dir * _speed * dt;
        if (_pos > _range) {
          _pos = _range;
          _dir = -1;
        } else if (_pos < -_range) {
          _pos = -_range;
          _dir = 1;
        }
      }
      if (_ring < 1) _ring = math.min(1, _ring + dt * 1.8);
      _falling.removeWhere((f) => (f.drop += dt * 2.6) > 3);
      _camera += (_height - _camera) * math.min(1, dt * 4);
    });
  }

  _Block get _moving {
    final top = _layers.last;
    return _slideX
        ? _Block(_pos, top.z, top.w, top.d, _turn)
        : _Block(top.x, _pos, top.w, top.d, _turn);
  }

  void _drop() {
    if (_over) return;
    final top = _layers.last;
    final block = _moving;
    final delta = _slideX ? block.x - top.x : block.z - top.z;
    final size = _slideX ? top.w : top.d;
    final overlap = size - delta.abs();
    setState(() {
      if (overlap <= 0) {
        // Complete miss: the whole block falls, the tower ends.
        _falling.add(_Falling(block, _layers.length));
        _finish(resigned: false);
        _recent.add('${_name(_turn)} missed. Tower ends at $_height.');
        return;
      }
      if (delta.abs() <= _perfectWindow) {
        _combo++;
        _perfects++;
        _ring = 0;
        // Combo regrows the footprint along the slide axis, capped full.
        final grown = math.min(_full, size + 0.1 * _combo);
        if (_slideX) {
          block
            ..x = top.x
            ..w = grown;
        } else {
          block
            ..z = top.z
            ..d = grown;
        }
        _recent.add('${_name(_turn)} dropped it perfect. Combo x$_combo.');
      } else {
        _combo = 0;
        // Slice the overhang: keep the overlap, drop the rest.
        final keptCentre = (_slideX ? top.x : top.z) + delta / 2;
        final overhang = size - overlap;
        final sliceCentre =
            keptCentre + (delta > 0 ? 1 : -1) * (overlap + overhang) / 2;
        final slice = _slideX
            ? _Block(sliceCentre, top.z, overhang, top.d, _turn)
            : _Block(top.x, sliceCentre, top.w, overhang, _turn);
        _falling.add(_Falling(slice, _layers.length));
        if (_slideX) {
          block
            ..x = keptCentre
            ..w = overlap;
        } else {
          block
            ..z = keptCentre
            ..d = overlap;
        }
        _recent.add('${_name(_turn)} placed layer ${_height + 1}.');
      }
      _layers.add(block);
      if (_height > _best) _best = _height;
      _turn = 1 - _turn;
      _pos = _dir > 0 ? -_range : _range;
    });
  }

  void _finish({required bool resigned}) {
    _over = true;
    _resigned = resigned;
    if (_height > _best) _best = _height;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return _GameShell(
      title: 'Tower Together',
      subtitle: 'Co-op. Take turns dropping blocks. How high can you two go?',
      howToPlay:
          'The block slides back and forth, switching direction each '
          'layer. Tap the board to drop it. Whatever hangs over the edge '
          'slices off and falls. Land it dead on for a perfect ring, and '
          'a combo grows the block back. Miss completely and the tower ends.',
      recentTurns: _recent,
      scores: [
        ('Height', '$_height'),
        ('Best', '$_best'),
        ('Perfect', '$_perfects'),
      ],
      bannerPlayer: _turn,
      bannerText: _over
          ? _resigned
                ? 'Tower left at $_height. Best together is $_best.'
                : 'It fell at $_height. Best together is $_best.'
          : _combo > 1
          ? 'Combo x$_combo. ${_name(_turn)} drops next.'
          : '${_name(_turn)} drops next. Tap the board when it lines up.',
      gameOver: _over,
      onPlayAgain: () => setState(() {
        _resetTower();
        _recent.add('New tower. ${Demo.selfName} drops first.');
      }),
      onPassTurn: () {
        if (_over) return 'The tower is finished. Play again to rebuild.';
        setState(() {
          _recent.add('${_name(_turn)} passed the drop.');
          _turn = 1 - _turn;
        });
        return 'Drop passed to ${_name(_turn)}.';
      },
      onResign: () {
        if (_over) return 'The tower is already finished.';
        setState(() {
          _finish(resigned: true);
          _recent.add('${_name(_turn)} left the tower at $_height.');
        });
        return 'Tower left standing at $_height.';
      },
      board: GestureDetector(
        onTap: _drop,
        child: Container(
          decoration: BoxDecoration(
            color: Nest.partnerA(context).withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: colors.border),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(28),
            child: CustomPaint(
              size: Size.infinite,
              painter: _TowerPainter(
                layers: _layers,
                moving: _over ? null : _moving,
                falling: _falling,
                camera: _camera,
                ring: _ring,
                partnerA: Nest.partnerA(context),
                partnerB: Nest.partnerB(context),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TowerPainter extends CustomPainter {
  final List<_Block> layers;
  final _Block? moving;
  final List<_Falling> falling;
  final double camera;
  final double ring;
  final Color partnerA;
  final Color partnerB;

  const _TowerPainter({
    required this.layers,
    required this.moving,
    required this.falling,
    required this.camera,
    required this.ring,
    required this.partnerA,
    required this.partnerB,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Widest projection: slide centre 3 + half footprint 1.5 against
    // the opposite edge at -1.5 gives (x - z) = 6, times 0.866 either
    // side of centre. 11.6 keeps that inside with margin at both
    // slide extremes; 9.8 clipped the block at the panel edge.
    final scale = size.width / 11.6;
    final layerH = scale * 0.42;
    // Camera rises with the tower: the top stays in the upper half.
    final origin = Offset(size.width / 2, size.height * 0.64 + camera * layerH);

    Offset project(double x, double z, double level) => Offset(
      origin.dx + (x - z) * 0.866 * scale,
      origin.dy + (x + z) * 0.5 * scale - level * layerH,
    );

    void block(_Block b, double level, {double alpha = 1}) {
      final base = b.player == 0
          ? partnerA
          : b.player == 1
          ? partnerB
          : partnerB; // base layer tangerine, drops alternate from cobalt
      // Shade shifts a little with height, within the partner colour.
      final shade = (level.round() % 4) / 4;
      final top = Color.lerp(base, Nest.n0, 0.18 + shade * 0.14)!;
      final left = Color.lerp(base, Nest.n950, 0.34)!;
      final right = Color.lerp(base, Nest.n950, 0.12)!;
      final x0 = b.x - b.w / 2;
      final x1 = b.x + b.w / 2;
      final z0 = b.z - b.d / 2;
      final z1 = b.z + b.d / 2;
      final drop = Offset(0, layerH);
      final corners = [
        project(x0, z0, level),
        project(x1, z0, level),
        project(x1, z1, level),
        project(x0, z1, level),
      ];
      void face(List<Offset> points, Color color) {
        canvas.drawPath(
          Path()..addPolygon(points, true),
          Paint()..color = color.withValues(alpha: alpha),
        );
      }

      face([
        corners[3],
        corners[2],
        corners[2] + drop,
        corners[3] + drop,
      ], left);
      face([
        corners[1],
        corners[2],
        corners[2] + drop,
        corners[1] + drop,
      ], right);
      face(corners, top);
    }

    // Only the visible stretch of tower, bottom up.
    final first = math.max(0, layers.length - 14);
    for (var i = first; i < layers.length; i++) {
      block(layers[i], i.toDouble());
    }
    for (final f in falling) {
      block(f.block, f.level - f.drop, alpha: (1 - f.drop / 3).clamp(0, 1));
    }
    if (moving != null) block(moving!, layers.length.toDouble());

    // Perfect ring flash expanding off the top face.
    if (ring < 1 && layers.length > 1) {
      final top = layers.last;
      final grow = ring * 0.9;
      final corners = [
        project(
          top.x - top.w / 2 - grow,
          top.z - top.d / 2 - grow,
          layers.length - 1,
        ),
        project(
          top.x + top.w / 2 + grow,
          top.z - top.d / 2 - grow,
          layers.length - 1,
        ),
        project(
          top.x + top.w / 2 + grow,
          top.z + top.d / 2 + grow,
          layers.length - 1,
        ),
        project(
          top.x - top.w / 2 - grow,
          top.z + top.d / 2 + grow,
          layers.length - 1,
        ),
      ];
      canvas.drawPath(
        Path()..addPolygon(corners, true),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = Nest.n0.withValues(alpha: (1 - ring) * 0.9),
      );
    }
  }

  @override
  bool shouldRepaint(_TowerPainter old) => true;
}

/// Batch 2 boards (game_boards2.dart) reuse this shell, score cards,
/// menu and turn banner instead of duplicating them.
typedef GameShell = _GameShell;

String gamePlayerName(int player) => _name(player);

Color gamePlayerColor(BuildContext context, int player) =>
    _color(context, player);

Widget gamePanel(BuildContext context, Widget child, {bool bordered = false}) =>
    _panel(context, child, bordered: bordered);
