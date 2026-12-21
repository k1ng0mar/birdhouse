/// Four in a Row.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../feel.dart';
import '../session.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

class FourInRowPage extends StatefulWidget {
  const FourInRowPage({super.key, this.link});

  /// Set when the board opens on an invite or a game already under way;
  /// a fresh board hosts its own as it opens.
  final GameLink? link;

  @override
  State<FourInRowPage> createState() => _FourInRowState();
}

class _FourInRowState extends State<FourInRowPage> {
  static const _cols = 7;
  static const _rows = 6;
  static const _kind = 'four_in_a_row';

  /// The watching phone's preview is a courtesy, so the stream stays well
  /// under the socket's limit.
  static const _liveGap = Duration(milliseconds: 100);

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

  /// The cell of the latest disc, so it can fall into place on both phones.
  int? _last;
  GameLink? _link;
  GameTally? _tally;
  bool _hostFailed = false;

  /// The column under this phone's finger while it is its turn.
  int? _hover;

  /// The column the partner's finger is over, from their live stream.
  int? _partnerHover;
  DateTime _liveAt = DateTime(0);
  Timer? _liveTrail;

  int get _moves => _cells.where((c) => c >= 0).length;
  bool get _over => _winner != null || _draw;
  bool get _canPlay => _link?.myTurn == true && !_over;

  @override
  void initState() {
    super.initState();
    _link = widget.link;
    _bind();
    unawaited(_loadTally());
  }

  @override
  void didUpdateWidget(FourInRowPage old) {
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

  void _onLink() {
    if (!mounted) return;
    final moves = _moves;
    final wasOver = _over;
    setState(_load);
    // The partner's disc landed here: the same thud the mover heard. The
    // shell's turn chime carries the buzz. The mover's own echo of its
    // move changes no count, so it stays quiet.
    if (_moves == moves + 1) Feel.play(Sfx.drop, haptic: false);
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
      // The cards show zero until the next finish reads them again.
    }
  }

  // --- live: the column the mover is aiming at ---

  void _onPartnerLive(Map<String, dynamic> live) {
    final link = _link;
    if (!mounted || link == null || link.myTurn || _over) return;
    final raw = live['col'];
    final col = raw is num ? raw.toInt() : null;
    // Read as data: anything off the board clears the preview instead.
    final next = col != null && col >= 0 && col < _cols ? col : null;
    if (next != _partnerHover) setState(() => _partnerHover = next);
  }

  void _streamHover() {
    final link = _link;
    if (link == null || !link.myTurn) return;
    final wait = _liveGap - DateTime.now().difference(_liveAt);
    _liveTrail?.cancel();
    void send() {
      final l = _link;
      if (!mounted || l == null || !l.myTurn) return;
      _liveAt = DateTime.now();
      l.sendLive({'col': _hover});
    }

    if (wait <= Duration.zero) {
      send();
    } else {
      _liveTrail = Timer(wait, send);
    }
  }

  void _setHover(int? col) {
    if (col == _hover) return;
    setState(() => _hover = col);
    if (col != null) Feel.buzz(Buzz.tick);
    _streamHover();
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
      'last': _last,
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
      final v = raw[i];
      final p = v is num ? v.toInt() : -1;
      cells[i] = p == 0 || p == 1 ? f(p) : -1;
    }
    _cells = cells;
    _turn = f(((s['turn'] as num?)?.toInt() ?? 0).clamp(0, 1));
    _starter = f(((s['starter'] as num?)?.toInt() ?? 0).clamp(0, 1));
    final w = s['winner'];
    _winner = w is num && (w == 0 || w == 1) ? f(w.toInt()) : null;
    _draw = s['draw'] == true;
    _winning = {
      for (final i in (s['winning'] as List? ?? const []))
        if (i is num && i >= 0 && i < _cols * _rows) i.toInt(),
    };
    final last = s['last'];
    _last = last is num && last >= 0 && last < _cols * _rows
        ? last.toInt()
        : null;
    _byResign = false;
    _partnerHover = null;
    if (!link.myTurn) _hover = null;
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
    _last = null;
    _hover = null;
    _partnerHover = null;
  }

  void _reset() {
    final link = _link;
    if (link == null || link.active || link.invited) return;
    unawaited(_rematch());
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
      if (mounted) setState(() => _hostFailed = true);
      _say(e.message);
    }
  }

  void _say(String message) {
    if (mounted) showToast(context, message);
  }

  /// The row a disc would land on in [col], or -1 when it is full.
  int _landing(int col) {
    var row = _rows - 1;
    while (row >= 0 && _cells[row * _cols + col] >= 0) {
      row--;
    }
    return row;
  }

  void _drop(int col) {
    final link = _link;
    if (link == null || !_canPlay) return;
    final row = _landing(col);
    if (row < 0) {
      Feel.play(Sfx.error);
      return;
    }
    var text = '';
    setState(() {
      _hover = null;
      _cells[row * _cols + col] = _turn;
      _last = row * _cols + col;
      _winning = _lineThrough(row, col);
      if (_winning.isNotEmpty) {
        _winner = _turn;
        text = '${gamePlayerName(_turn)} connected four.';
      } else if (_moves == _cols * _rows) {
        _draw = true;
        text = 'Board full. A draw.';
      } else {
        text = '${gamePlayerName(_turn)} dropped in column ${col + 1}.';
        _turn = 1 - _turn;
      }
    });
    Feel.play(Sfx.drop);
    final wire = _wire();
    if (_winner != null) {
      unawaited(link.finish('me', wire).then((_) => _loadTally()));
    } else if (_draw) {
      unawaited(link.finish('draw', wire).then((_) => _loadTally()));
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
    if (_draw) return 'A draw. Nobody blinked.';
    if (_winner != null) {
      return _byResign
          ? '${gamePlayerName(_winner!)} takes it on a resignation.'
          : '${gamePlayerName(_winner!)} connected four.';
    }
    return _turn == 0
        ? 'Your turn, ${gamePlayerName(0)}. Slide to aim and let go to drop.'
        : _partnerHover != null
        ? '${gamePlayerName(1)} is lining up column ${_partnerHover! + 1}.'
        : '${gamePlayerName(1)} drops next.';
  }

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Four in a Row',
      subtitle: 'Versus. Drop a disc, connect four.',
      howToPlay:
          'Touch a column and slide to aim, then let go to drop your disc. '
          'First to line up four of their colour, across, down or '
          'diagonally, takes the board.',
      recentTurns: _link?.recent ?? const [],
      scores: [
        ('${gamePlayerName(0)} wins', '${_tally?.myWins ?? 0}'),
        ('${gamePlayerName(1)} wins', '${_tally?.partnerWins ?? 0}'),
        ('Moves', '$_moves'),
      ],
      bannerPlayer: _winner ?? _turn,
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
                final width = cell * _cols;
                int? colAt(Offset p) => p.dx < 0 || p.dx >= width
                    ? null
                    : (p.dx / cell).floor().clamp(0, _cols - 1);
                return Center(
                  child: Listener(
                    onPointerDown: (e) {
                      if (_canPlay) _setHover(colAt(e.localPosition));
                    },
                    onPointerMove: (e) {
                      if (_canPlay) _setHover(colAt(e.localPosition));
                    },
                    onPointerUp: (e) {
                      final col = _hover;
                      if (col != null && _canPlay) {
                        _drop(col);
                      } else {
                        _setHover(null);
                      }
                    },
                    onPointerCancel: (_) => _setHover(null),
                    child: SizedBox(
                      width: width,
                      height: cell * _rows,
                      child: Row(
                        children: [
                          for (var col = 0; col < _cols; col++)
                            _column(context, col, cell),
                        ],
                      ),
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

  Widget _column(BuildContext context, int col, double cell) {
    final colors = context.theme.colors;
    // The aiming player's column is shaded, with a ghost disc where it
    // would land: this phone's finger, or the partner's from the stream.
    final aimer = _hover == col
        ? 0
        : _partnerHover == col
        ? 1
        : null;
    final ghostRow = aimer == null ? -1 : _landing(col);
    return Container(
      width: cell,
      decoration: BoxDecoration(
        color: aimer == null
            ? null
            : gamePlayerColor(context, aimer).withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(cell * 0.5),
      ),
      child: Column(
        children: [
          for (var row = 0; row < _rows; row++)
            SizedBox(
              width: cell,
              height: cell,
              child: Center(
                child: _disc(context, colors, row, col, cell, ghostRow, aimer),
              ),
            ),
        ],
      ),
    );
  }

  Widget _disc(
    BuildContext context,
    FColors colors,
    int row,
    int col,
    double cell,
    int ghostRow,
    int? aimer,
  ) {
    final index = row * _cols + col;
    final owner = _cells[index];
    final ghost = owner < 0 && row == ghostRow && aimer != null;
    final disc = Container(
      width: cell * 0.8,
      height: cell * 0.8,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: owner >= 0
            ? gamePlayerColor(context, owner)
            : ghost
            ? gamePlayerColor(context, aimer).withValues(alpha: 0.35)
            : colors.background,
        border: _winning.contains(index)
            ? Border.all(color: colors.foreground, width: 3)
            : null,
      ),
    );
    if (index != _last || owner < 0) return disc;
    // The newest disc falls from above the board on both phones.
    return TweenAnimationBuilder<double>(
      key: ValueKey('drop-$index-$_moves'),
      tween: Tween(begin: -(row + 1) * cell, end: 0),
      duration: Duration(milliseconds: 160 + row * 45),
      curve: Curves.easeIn,
      builder: (context, dy, child) =>
          Transform.translate(offset: Offset(0, dy), child: child),
      child: disc,
    );
  }
}
