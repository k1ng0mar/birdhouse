/// Dots and Boxes, 6x6.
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

class DotsBoxesPage extends StatefulWidget {
  const DotsBoxesPage({super.key, this.link});

  /// Non-null when the board is played from two phones.
  final GameLink? link;

  @override
  State<DotsBoxesPage> createState() => _DotsBoxesState();
}

class _DotsBoxesState extends State<DotsBoxesPage> {
  static const _n = 6; // boxes per side
  static const _kind = 'dots_and_boxes';
  // h[row][col]: edge above box row, row 0..6. v[row][col]: left of box col.
  List<List<bool>> _h = [];
  List<List<bool>> _v = [];
  List<List<int>> _owner = []; // -1 unclaimed, else player
  (bool, int, int, int)? _lastEdge; // (horizontal, row, col, player)
  int _turn = 0;
  int _starter = 0;
  int? _winner;
  final List<String> _recent = [];
  GameLink? _link;

  int _boxes(int player) =>
      _owner.expand((r) => r).where((o) => o == player).length;
  bool get _over => _winner != null || _boxes(0) + _boxes(1) == _n * _n;

  @override
  void initState() {
    super.initState();
    _clear();
    _link = widget.link;
    _bind();
  }

  @override
  void didUpdateWidget(DotsBoxesPage old) {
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
      'h': [for (final row in _h) [...row]],
      'v': [for (final row in _v) [...row]],
      'owner': [
        for (final row in _owner) [for (final o in row) o < 0 ? -1 : f(o)],
      ],
      'lastEdge': _lastEdge == null
          ? null
          : [_lastEdge!.$1, _lastEdge!.$2, _lastEdge!.$3, f(_lastEdge!.$4)],
      'turn': f(_turn),
      'starter': f(_starter),
      'winner': _winner == null || _winner! < 0 ? _winner : f(_winner!),
    };
  }

  /// Redraws from the server's state, in this phone's colours.
  void _load() {
    final link = _link;
    if (link == null) return;
    final flip = !link.isHost;
    int f(int p) => flip ? 1 - p : p;
    bool grid(Object? list, int rows, int size) =>
        list is List &&
        list.length == rows &&
        list.every((r) => r is List && r.length == size);
    final s = link.state;
    final h = s['h'];
    final v = s['v'];
    final owner = s['owner'];
    // A state this board cannot draw keeps the local one instead.
    if (!grid(h, _n + 1, _n) || !grid(v, _n, _n + 1) || !grid(owner, _n, _n)) {
      return;
    }
    _h = [
      for (final row in h as List) [for (final e in row as List) e == true],
    ];
    _v = [
      for (final row in v as List) [for (final e in row as List) e == true],
    ];
    _owner = [
      for (final row in owner as List)
        [
          for (final e in row as List)
            ((e as num?)?.toInt() ?? -1) < 0 ? -1 : f((e as num).toInt()),
        ],
    ];
    final le = s['lastEdge'] as List?;
    _lastEdge = le == null || le.length < 4
        ? null
        : (
            (le[0] as bool?) ?? false,
            (le[1] as num?)?.toInt() ?? 0,
            (le[2] as num?)?.toInt() ?? 0,
            f((le[3] as num?)?.toInt() ?? 0),
          );
    _turn = f((s['turn'] as num?)?.toInt() ?? 0);
    _starter = f((s['starter'] as num?)?.toInt() ?? 0);
    final w = (s['winner'] as num?)?.toInt();
    _winner = w == null ? null : (w < 0 ? -1 : f(w));
    // A resignation ends the game with no winner in the state.
    if (link.status == 'finished' && _winner == null) {
      _winner = link.isDraw ? -1 : (link.iWon ? 0 : 1);
    }
  }

  void _fresh() {
    _clear();
    _turn = 0;
    _starter = 0;
  }

  void _clear() {
    _h = List.generate(_n + 1, (_) => List.filled(_n, false));
    _v = List.generate(_n, (_) => List.filled(_n + 1, false));
    _owner = List.generate(_n, (_) => List.filled(_n, -1));
    _lastEdge = null;
    _winner = null;
  }

  void _reset() {
    final link = _link;
    if (link == null) {
      setState(() {
        _clear();
        _starter = 1 - _starter;
        _turn = _starter;
        _recent.add('New board. ${gamePlayerName(_starter)} draws first.');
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

  bool _boxClosed(int r, int c) =>
      _h[r][c] && _h[r + 1][c] && _v[r][c] && _v[r][c + 1];

  void _play(bool horizontal, int r, int c) {
    final link = _link;
    if (_over) return;
    if (link != null && !link.myTurn) return;
    if (horizontal ? _h[r][c] : _v[r][c]) return;
    var text = '';
    var again = false;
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
        text =
            '${gamePlayerName(_turn)} closed $claimed '
            '${claimed == 1 ? 'box' : 'boxes'} and goes again.';
        _recent.add(text);
        again = true;
        if (_boxes(0) + _boxes(1) == _n * _n) {
          _winner = _boxes(0) == _boxes(1)
              ? -1
              : (_boxes(0) > _boxes(1) ? 0 : 1);
          _recent.add(
            _winner == -1
                ? 'Even boxes. A draw.'
                : '${gamePlayerName(_winner!)} takes the board.',
          );
        }
      } else {
        text = '${gamePlayerName(_turn)} drew a line.';
        _recent.add(text);
        _turn = 1 - _turn;
      }
    });
    if (link == null) return;
    // A claimed box keeps the turn, so the wire waits for the turn to end:
    // the link hands the turn over, and the partner would draw the line.
    if (_winner != null) {
      unawaited(
        link.finish(
          _winner! < 0 ? 'draw' : _winner == 0 ? 'me' : 'partner',
          _wire(),
        ),
      );
    } else if (!again) {
      unawaited(link.move(text, _wire()));
    }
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
    return GameShell(
      title: 'Dots and Boxes',
      subtitle: 'Versus. Bigger board, longer endgame.',
      howToPlay:
          'Tap between two dots to draw a line. Close the fourth side of '
          'a box to claim it in your colour and draw again. '
          'Most boxes on the 6 by 6 board wins.',
      recentTurns: _link?.recent ?? _recent,
      scores: [
        ('${gamePlayerName(0)} boxes', '${_boxes(0)}'),
        ('${gamePlayerName(1)} boxes', '${_boxes(1)}'),
        ('Left', '${_n * _n - _boxes(0) - _boxes(1)}'),
      ],
      bannerPlayer: (_winner != null && _winner! >= 0) ? _winner! : _turn,
      bannerText: _winner == -1
          ? 'Even boxes. A draw.'
          : _winner != null
          ? '${gamePlayerName(_winner!)} takes the board.'
          : _turn == 0
          ? 'Your line, ${gamePlayerName(0)}.'
          : '${gamePlayerName(1)} draws next.',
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
          _recent.add('${gamePlayerName(_turn)} resigned.');
        });
        return 'Match resigned. ${gamePlayerName(_winner!)} takes this one.';
      },
      board: gamePanel(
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
            text: initialOf(gamePlayerName(o)),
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
