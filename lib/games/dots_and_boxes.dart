/// Dots and Boxes, 6x6.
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

class DotsBoxesPage extends StatefulWidget {
  const DotsBoxesPage({super.key, this.link});

  /// Set when the board opens on an invite or a game already under way;
  /// a fresh board hosts its own as it opens.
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
  GameLink? _link;
  GameTally? _tally;
  bool _hostFailed = false;

  /// The edge under this phone's finger before it lets go.
  (bool, int, int)? _aim;

  /// The edge under the partner's finger, from their live stream.
  (bool, int, int)? _partnerAim;
  DateTime _liveAt = DateTime(0);
  Timer? _liveTrail;

  int _boxes(int player) =>
      _owner.expand((r) => r).where((o) => o == player).length;
  bool get _over => _winner != null || _boxes(0) + _boxes(1) == _n * _n;
  bool get _canPlay => _link?.myTurn == true && !_over;

  @override
  void initState() {
    super.initState();
    _clear();
    _link = widget.link;
    _bind();
    unawaited(_loadTally());
  }

  @override
  void didUpdateWidget(DotsBoxesPage old) {
    super.didUpdateWidget(old);
    if (old.link != widget.link) {
      _unbind();
      _link = widget.link;
      _bind();
    }
  }

  @override
  void dispose() {
    _liveTrail?.cancel();
    _unbind();
    _link?.close();
    super.dispose();
  }

  void _bind() {
    final link = _link;
    if (link == null) return;
    _load();
    link.addListener(_onLink);
    link.onLive = _onPartnerLive;
  }

  void _unbind() {
    _link?.removeListener(_onLink);
    _link?.onLive = null;
  }

  int get _drawn =>
      _h.expand((r) => r).where((e) => e).length +
      _v.expand((r) => r).where((e) => e).length;

  void _onLink() {
    if (!mounted) return;
    final drawn = _drawn;
    final wasOver = _over;
    setState(_load);
    // The partner's closing line lands here; the shell's chime carries
    // the buzz, so this is sound only. The mover's own echo adds nothing.
    if (_drawn > drawn) Feel.play(Sfx.place, haptic: false);
    if (_over && !wasOver) unawaited(_loadTally());
  }

  /// The running score from the server, so both phones and every rematch
  /// show the same wins.
  Future<void> _loadTally() async {
    if (!api.configured || !Couple.paired) return;
    try {
      final all = await api.gamesSummary();
      if (!mounted) return;
      setState(() => _tally = all.where((t) => t.kind == _kind).firstOrNull);
    } on ApiException {
      // The card shows zero until the next finish reads it again.
    }
  }

  // --- live: the line being traced, and boxes closed mid-turn ---

  /// An edge from the wire, or null when it is not on this board.
  (bool, int, int)? _edgeFrom(Object? raw) {
    if (raw is! List || raw.length < 3) return null;
    final (a, b, c) = (raw[0], raw[1], raw[2]);
    if (a is! num || b is! num || c is! num) return null;
    final horizontal = a == 1;
    final r = b.toInt();
    final col = c.toInt();
    final rows = horizontal ? _n + 1 : _n;
    final cols = horizontal ? _n : _n + 1;
    if (r < 0 || r >= rows || col < 0 || col >= cols) return null;
    return (horizontal, r, col);
  }

  void _onPartnerLive(Map<String, dynamic> live) {
    final link = _link;
    if (!mounted || link == null || link.myTurn || _over) return;
    final board = live['board'];
    if (board is Map<String, dynamic>) {
      // A box closed keeps the partner's turn, so the board itself streams
      // until the line that hands it over.
      final before = _boxes(1);
      final drawn = _drawn;
      if (!_readBoard(board, !link.isHost)) return;
      setState(() => _partnerAim = null);
      if (_boxes(1) > before) {
        Feel.play(Sfx.coin, haptic: false);
      } else if (_drawn > drawn) {
        Feel.play(Sfx.place, haptic: false);
      }
      return;
    }
    final aim = _edgeFrom(live['aim']);
    if (aim != _partnerAim) setState(() => _partnerAim = aim);
  }

  void _stream(Map<String, dynamic> live, {bool now = false}) {
    final link = _link;
    if (link == null || !link.myTurn) return;
    _liveTrail?.cancel();
    void send() {
      final l = _link;
      if (!mounted || l == null || !l.myTurn) return;
      _liveAt = DateTime.now();
      l.sendLive(live);
    }

    final wait =
        const Duration(milliseconds: 100) - DateTime.now().difference(_liveAt);
    if (now || wait <= Duration.zero) {
      send();
    } else {
      _liveTrail = Timer(wait, send);
    }
  }

  void _setAim((bool, int, int)? aim) {
    if (aim == _aim) return;
    setState(() => _aim = aim);
    if (aim != null) Feel.buzz(Buzz.tick);
    final a = _aim;
    _stream({
      'aim': a == null ? null : [a.$1 ? 1 : 0, a.$2, a.$3],
    });
  }

  // --- linked game: the server's state, the host's 0 ---

  Map<String, dynamic> _wire() {
    final flip = _link != null && !_link!.isHost;
    int f(int p) => flip ? 1 - p : p;
    return {
      'h': [
        for (final row in _h) [...row],
      ],
      'v': [
        for (final row in _v) [...row],
      ],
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

  /// Reads the lines and boxes from [s], in this phone's colours. A state
  /// this board cannot draw is refused and the local one stays.
  bool _readBoard(Map<String, dynamic> s, bool flip) {
    int f(int p) => flip ? 1 - p : p;
    bool grid(Object? list, int rows, int size) =>
        list is List &&
        list.length == rows &&
        list.every((r) => r is List && r.length == size);
    final h = s['h'];
    final v = s['v'];
    final owner = s['owner'];
    if (!grid(h, _n + 1, _n) || !grid(v, _n, _n + 1) || !grid(owner, _n, _n)) {
      return false;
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
            e is num && (e == 0 || e == 1) ? f(e.toInt()) : -1,
        ],
    ];
    final le = s['lastEdge'];
    final edge = _edgeFrom(
      le is List && le.isNotEmpty
          ? [le[0] == true ? 1 : 0, ...le.skip(1)]
          : null,
    );
    final by = le is List && le.length >= 4 && le[3] is num
        ? f((le[3] as num).toInt().clamp(0, 1))
        : 0;
    _lastEdge = edge == null ? null : (edge.$1, edge.$2, edge.$3, by);
    return true;
  }

  /// Redraws from the server's state, in this phone's colours.
  void _load() {
    final link = _link;
    if (link == null) return;
    final flip = !link.isHost;
    int f(int p) => flip ? 1 - p : p;
    final s = link.state;
    if (!_readBoard(s, flip)) return;
    _turn = f(((s['turn'] as num?)?.toInt() ?? 0).clamp(0, 1));
    _starter = f(((s['starter'] as num?)?.toInt() ?? 0).clamp(0, 1));
    final w = s['winner'];
    _winner = w is! num
        ? null
        : w < 0
        ? -1
        : f(w.toInt().clamp(0, 1));
    _partnerAim = null;
    if (!link.myTurn) _aim = null;
    // A resignation ends the game with no winner in the state.
    if (link.status == 'finished' && _winner == null) {
      _winner = link.isDraw ? -1 : (link.iWon ? 0 : 1);
    }
  }

  void _fresh() {
    _clear();
    _turn = 0;
    _starter = 0;
    _aim = null;
    _partnerAim = null;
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
    if (link == null || link.active || link.invited) return;
    unawaited(_rematch());
  }

  /// A rematch is a fresh invite, so the partner accepts it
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
      if (mounted) setState(() => _hostFailed = true);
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
    if (link == null || !_canPlay) return;
    if (horizontal ? _h[r][c] : _v[r][c]) return;
    var text = '';
    var again = false;
    var claimed = 0;
    setState(() {
      _aim = null;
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
        again = true;
        if (_boxes(0) + _boxes(1) == _n * _n) {
          _winner = _boxes(0) == _boxes(1)
              ? -1
              : (_boxes(0) > _boxes(1) ? 0 : 1);
        }
      } else {
        text = '${gamePlayerName(_turn)} drew a line.';
        _turn = 1 - _turn;
      }
    });
    Feel.play(
      claimed > 1
          ? Sfx.chime
          : claimed == 1
          ? Sfx.coin
          : Sfx.place,
      buzzAs: claimed > 0 ? Buzz.double : Buzz.click,
    );
    // A claimed box keeps the turn, so the turn itself waits for the line
    // that hands it over; the board streams to the partner meanwhile.
    if (_winner != null) {
      unawaited(
        link
            .finish(
              _winner! < 0
                  ? 'draw'
                  : _winner == 0
                  ? 'me'
                  : 'partner',
              _wire(),
            )
            .then((_) => _loadTally()),
      );
    } else if (again) {
      _stream({'board': _wire()}, now: true);
    } else {
      unawaited(link.move(text, _wire()));
    }
  }

  /// The edge nearest [local], or null over the middle of a box.
  (bool, int, int)? _edgeAt(Offset local, double size) {
    if (local.dx < -12 ||
        local.dy < -12 ||
        local.dx > size + 12 ||
        local.dy > size + 12) {
      return null;
    }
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
    if (math.min(dh, dv) > 0.42) return null;
    final edge = dh <= dv ? (true, hr, hc) : (false, vr, vc);
    final taken = edge.$1 ? _h[edge.$2][edge.$3] : _v[edge.$2][edge.$3];
    return taken ? null : edge;
  }

  String get _bannerText {
    final link = _link;
    if (link == null) {
      if (!api.configured || !Couple.paired) {
        return 'Pair with your partner to play.';
      }
      return _hostFailed
          ? 'The invite did not go through. Go back and try again.'
          : 'Inviting ${gamePlayerName(1)}…';
    }
    if (_winner == -1) return 'Even boxes. A draw.';
    if (_winner != null) return '${gamePlayerName(_winner!)} takes the board.';
    return _turn == 0
        ? 'Your line, ${gamePlayerName(0)}. Touch between two dots and let go.'
        : '${gamePlayerName(1)} draws next.';
  }

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Dots and Boxes',
      subtitle: 'Versus. Bigger board, longer endgame.',
      howToPlay:
          'Touch between two dots and let go to draw a line; slide first '
          'if the wrong one lights up. Close the fourth side of a box to '
          'claim it in your colour and draw again. Most boxes on the 6 by '
          '6 board wins.',
      recentTurns: _link?.recent ?? const [],
      scores: [
        ('${gamePlayerName(0)} boxes', '${_boxes(0)}'),
        ('${gamePlayerName(1)} boxes', '${_boxes(1)}'),
        ('Wins', '${_tally?.myWins ?? 0}–${_tally?.partnerWins ?? 0}'),
      ],
      bannerPlayer: (_winner != null && _winner! >= 0) ? _winner! : _turn,
      bannerText: _bannerText,
      gameOver: _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: _reset,
      // The menu no longer offers a pass; the shell still asks for one.
      onPassTurn: () => '',
      onResign: () {
        final link = _link;
        if (link == null || !link.active) return 'Nothing to resign.';
        unawaited(link.resign().then((_) => _loadTally()));
        return 'Match resigned. ${gamePlayerName(1)} takes this one.';
      },
      board: gamePanel(
        context,
        LayoutBuilder(
          builder: (context, constraints) {
            // Room around the grid so the outer dots are not on the edge.
            final size =
                math.min(constraints.maxWidth, constraints.maxHeight) - 12;
            return Center(
              child: Listener(
                onPointerDown: (e) {
                  if (_canPlay) _setAim(_edgeAt(e.localPosition, size));
                },
                onPointerMove: (e) {
                  if (_canPlay) _setAim(_edgeAt(e.localPosition, size));
                },
                onPointerUp: (_) {
                  final aim = _aim;
                  if (aim != null && _canPlay) {
                    _play(aim.$1, aim.$2, aim.$3);
                  } else {
                    _setAim(null);
                  }
                },
                onPointerCancel: (_) => _setAim(null),
                child: CustomPaint(
                  size: Size.square(size),
                  painter: _DotsPainter(
                    h: _h,
                    v: _v,
                    owner: _owner,
                    lastEdge: _lastEdge,
                    lastPlayer: _lastEdge?.$4 ?? _turn,
                    aim: _aim ?? _partnerAim,
                    aimPlayer: _aim != null ? 0 : 1,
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

  /// The line a finger is on but has not drawn, and whose finger it is.
  final (bool, int, int)? aim;
  final int aimPlayer;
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
    required this.aim,
    required this.aimPlayer,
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
    final a = aim;
    if (a != null) {
      final (horizontal, r, c) = a;
      canvas.drawLine(
        dot(r, c),
        horizontal ? dot(r, c + 1) : dot(r + 1, c),
        Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 7
          ..color = (aimPlayer == 0 ? partnerA : partnerB).withValues(
            alpha: 0.45,
          ),
      );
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
