/// Four in a Row.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../session.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

class FourInRowPage extends StatefulWidget {
  const FourInRowPage({super.key, this.link});

  /// Non-null when the board is played from two phones.
  final GameLink? link;

  @override
  State<FourInRowPage> createState() => _FourInRowState();
}

class _FourInRowState extends State<FourInRowPage> {
  static const _cols = 7;
  static const _rows = 6;
  static const _kind = 'four_in_a_row';
  // -1 empty, else player. Index row * _cols + col, row 0 at the top.
  // In memory 0 is always this phone; a linked game carries the host as 0,
  // so a guest flips the state on the way in and on the way out.
  List<int> _cells = List.filled(_cols * _rows, -1);
  Set<int> _winning = {};
  int _turn = 0;
  int _starter = 0;
  int? _winner;
  bool _draw = false;
  bool _byResign = false;
  final List<int> _wins = [0, 0];
  final List<String> _recent = [];
  GameLink? _link;

  int get _moves => _cells.where((c) => c >= 0).length;
  bool get _over => _winner != null || _draw;

  @override
  void initState() {
    super.initState();
    _link = widget.link;
    _bind();
  }

  @override
  void didUpdateWidget(FourInRowPage old) {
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
      'cells': [for (final c in _cells) c < 0 ? -1 : f(c)],
      'turn': f(_turn),
      'starter': f(_starter),
      'winner': _winner == null ? null : f(_winner!),
      'winning': _winning.toList()..sort(),
      'draw': _draw,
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
    final cells = List.filled(_cols * _rows, -1);
    for (var i = 0; i < cells.length && i < raw.length; i++) {
      final v = (raw[i] as num?)?.toInt() ?? -1;
      cells[i] = v < 0 ? -1 : f(v);
    }
    _cells = cells;
    _turn = f((s['turn'] as num?)?.toInt() ?? 0);
    _starter = f((s['starter'] as num?)?.toInt() ?? 0);
    _winner = (s['winner'] as num?) == null
        ? null
        : f((s['winner'] as num).toInt());
    _draw = s['draw'] as bool? ?? false;
    _winning = {
      for (final i in (s['winning'] as List? ?? const []))
        if (i is num) i.toInt(),
    };
    _byResign = false;
    // A resignation ends the game with no winning line in the state.
    if (link.status == 'finished' && _winner == null) {
      if (link.isDraw) {
        _draw = true;
      } else {
        _winner = link.iWon ? 0 : 1;
        _byResign = true;
      }
    }
  }

  void _fresh() {
    _cells = List.filled(_cols * _rows, -1);
    _winning = {};
    _turn = 0;
    _starter = 0;
    _winner = null;
    _draw = false;
    _byResign = false;
  }

  void _reset() {
    final link = _link;
    if (link == null) {
      setState(() {
        _cells = List.filled(_cols * _rows, -1);
        _winning = {};
        _starter = 1 - _starter;
        _turn = _starter;
        _winner = null;
        _draw = false;
        _byResign = false;
        _recent.add('New board. ${gamePlayerName(_starter)} starts.');
      });
      return;
    }
    if (link.active || link.invited) return;
    unawaited(_rematch());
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

  void _drop(int col) {
    final link = _link;
    if (_over) return;
    if (link != null && !link.myTurn) return;
    var row = _rows - 1;
    while (row >= 0 && _cells[row * _cols + col] >= 0) {
      row--;
    }
    if (row < 0) return;
    var text = '';
    setState(() {
      _cells[row * _cols + col] = _turn;
      _winning = _lineThrough(row, col);
      if (_winning.isNotEmpty) {
        _winner = _turn;
        _wins[_turn]++;
        text = '${gamePlayerName(_turn)} connected four.';
        _recent.add(text);
      } else if (_moves == _cols * _rows) {
        _draw = true;
        text = 'Board full. A draw.';
        _recent.add(text);
      } else {
        text = '${gamePlayerName(_turn)} dropped in column ${col + 1}.';
        _recent.add(text);
        _turn = 1 - _turn;
      }
    });
    if (link == null) return;
    final wire = _wire();
    if (_winner != null) {
      unawaited(link.finish('me', wire));
    } else if (_draw) {
      unawaited(link.finish('draw', wire));
    } else {
      unawaited(link.move(text, wire));
    }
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
    return GameShell(
      title: 'Four in a Row',
      subtitle: 'Versus. Drop a disc, connect four.',
      howToPlay:
          'Tap a column to drop your disc. First to line up four of their '
          'colour, across, down or diagonally, takes the board.',
      recentTurns: _link?.recent ?? _recent,
      scores: [
        ('${gamePlayerName(0)} wins', '${_wins[0]}'),
        ('${gamePlayerName(1)} wins', '${_wins[1]}'),
        ('Moves', '$_moves'),
      ],
      bannerPlayer: _winner ?? _turn,
      bannerText: _draw
          ? 'A draw. Nobody blinked.'
          : _winner != null
          ? (_byResign
                ? '${gamePlayerName(_winner!)} takes it on a resignation.'
                : '${gamePlayerName(_winner!)} connected four.')
          : _turn == 0
          ? 'Your drop, ${gamePlayerName(0)}.'
          : '${gamePlayerName(1)} drops next.',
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
          _recent.add('${gamePlayerName(_turn)} passed.');
          _turn = 1 - _turn;
        });
        return 'Turn passed to ${gamePlayerName(_turn)}.';
      },
      onResign: () {
        final link = _link;
        if (link != null) {
          if (!link.active) return 'Nothing to resign.';
          unawaited(link.resign());
          return 'Match resigned. ${gamePlayerName(1)} takes this one.';
        }
        if (_over) return 'The board is already finished.';
        setState(() {
          _winner = 1 - _turn;
          _wins[_winner!]++;
          _byResign = true;
          _recent.add('${gamePlayerName(_turn)} resigned.');
        });
        return 'Match resigned. ${gamePlayerName(_winner!)} takes this one.';
      },
      // Panel hugs the 7x6 grid instead of stretching to the full
      // board area, which left tall empty bands above and below.
      board: Center(
        child: AspectRatio(
          aspectRatio: _cols / _rows,
          child: gamePanel(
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
                                                : gamePlayerColor(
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
