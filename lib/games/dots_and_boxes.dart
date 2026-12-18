/// Dots and Boxes, 6x6.
library;

import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../session.dart';
import '../theme.dart';
import 'game_shell.dart';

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
      _recent.add('New board. ${gamePlayerName(_starter)} draws first.');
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
          '${gamePlayerName(_turn)} closed $claimed '
          '${claimed == 1 ? 'box' : 'boxes'} and goes again.',
        );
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
        _recent.add('${gamePlayerName(_turn)} drew a line.');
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
    return GameShell(
      title: 'Dots and Boxes',
      subtitle: 'Versus. Bigger board, longer endgame.',
      howToPlay:
          'Tap between two dots to draw a line. Close the fourth side of '
          'a box to claim it in your colour and draw again. '
          'Most boxes on the 6 by 6 board wins.',
      recentTurns: _recent,
      scores: [
        ('${Couple.selfName} boxes', '${_boxes(0)}'),
        ('${Couple.partnerName} boxes', '${_boxes(1)}'),
        ('Left', '${_n * _n - _boxes(0) - _boxes(1)}'),
      ],
      bannerPlayer: (_winner != null && _winner! >= 0) ? _winner! : _turn,
      bannerText: _winner == -1
          ? 'Even boxes. A draw.'
          : _winner != null
          ? '${gamePlayerName(_winner!)} takes the board.'
          : _turn == 0
          ? 'Your line, ${Couple.selfName}.'
          : '${Couple.partnerName} draws next.',
      gameOver: _over,
      onPlayAgain: _reset,
      onPassTurn: () {
        if (_over) return 'The board is finished. Play again to keep going.';
        setState(() {
          _recent.add('${gamePlayerName(_turn)} passed.');
          _turn = 1 - _turn;
        });
        return 'Turn passed to ${gamePlayerName(_turn)}.';
      },
      onResign: () {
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
            text: gamePlayerName(o)[0],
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
