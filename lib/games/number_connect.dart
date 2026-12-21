/// Number Connect, a versus merge on one shared board.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../feel.dart';
import '../session.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

class NumberConnectPage extends StatefulWidget {
  const NumberConnectPage({super.key, this.link});

  /// Set when the board opens on an invite or a game already under way;
  /// a fresh board hosts its own as it opens.
  final GameLink? link;

  @override
  State<NumberConnectPage> createState() => _NumberConnectState();
}

class _NumberConnectState extends State<NumberConnectPage> {
  static const _cols = 5;
  static const _rows = 6;
  static const _kind = 'number_connect';

  /// Merges each. The game used to count merges against a clock, but with
  /// turns alternating the counts could only ever differ by one, so the
  /// starter won or it was a draw. Scoring the merged value makes the
  /// choice of merge the game: take the big one, and leave the partner
  /// nothing worth having.
  static const _mergesEach = 10;
  final _random = math.Random();
  List<int> _cells = [];
  int? _selected;
  final List<int> _points = [0, 0];
  int _made = 0; // merges made by both, toward 2 * _mergesEach
  int _turn = 0;
  int _starter = 0;
  bool _over = false;
  int? _winner; // -1 draw
  int? _last; // the cell the latest merge landed on
  GameLink? _link;
  GameTally? _tally;
  bool _hostFailed = false;

  /// The tile the partner has picked up, from their live stream.
  int? _partnerSelected;

  bool get _canPlay => _link?.myTurn == true && !_over;
  int get _mergesLeft => math.max(0, 2 * _mergesEach - _made);

  int _randomTile() {
    // Weighted low so equal neighbours stay findable.
    const pool = [2, 2, 2, 4, 4, 4, 8, 8, 16, 16, 32, 64, 128];
    return pool[_random.nextInt(pool.length)];
  }

  bool _hasMove(List<int> cells) {
    for (var r = 0; r < _rows; r++) {
      for (var c = 0; c < _cols; c++) {
        for (var dr = -1; dr <= 1; dr++) {
          for (var dc = -1; dc <= 1; dc++) {
            if (dr == 0 && dc == 0) continue;
            final nr = r + dr;
            final nc = c + dc;
            if (nr < 0 || nr >= _rows || nc < 0 || nc >= _cols) continue;
            if (cells[nr * _cols + nc] == cells[r * _cols + c]) return true;
          }
        }
      }
    }
    return false;
  }

  void _deal() {
    do {
      _cells = [for (var i = 0; i < _cols * _rows; i++) _randomTile()];
    } while (!_hasMove(_cells));
  }

  @override
  void initState() {
    super.initState();
    _deal();
    _link = widget.link;
    _bind();
    unawaited(_loadTally());
  }

  @override
  void didUpdateWidget(NumberConnectPage old) {
    super.didUpdateWidget(old);
    if (old.link != widget.link) {
      _unbind();
      _link = widget.link;
      _bind();
    }
  }

  @override
  void dispose() {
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
    final made = _made;
    final wasOver = _over;
    setState(_load);
    // The partner's merge lands here; the shell's chime carries the buzz.
    if (_made > made) Feel.play(Sfx.pop, haptic: false);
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
      // The banner leaves the record out until it loads.
    }
  }

  // --- live: the tile the mover has picked up ---

  void _onPartnerLive(Map<String, dynamic> live) {
    final link = _link;
    if (!mounted || link == null || link.myTurn || _over) return;
    final raw = live['sel'];
    final sel = raw is num && raw >= 0 && raw < _cols * _rows
        ? raw.toInt()
        : null;
    if (sel != _partnerSelected) setState(() => _partnerSelected = sel);
  }

  /// One message per tap, so no throttle is needed.
  void _streamSelected() {
    final link = _link;
    if (link == null || !link.myTurn) return;
    link.sendLive({'sel': _selected});
  }

  // --- linked game: the server's state, the host's 0 ---

  Map<String, dynamic> _wire() {
    final flip = _link != null && !_link!.isHost;
    int f(int p) => flip ? 1 - p : p;
    return {
      'cells': [..._cells],
      'points': [_points[f(0)], _points[f(1)]],
      'made': _made,
      'turn': f(_turn),
      'starter': f(_starter),
      'over': _over,
      'winner': _winner == null || _winner! < 0 ? _winner : f(_winner!),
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
    final cells = <int>[
      for (final v in raw)
        if (v is num && v >= 2 && v <= 1 << 20) v.toInt(),
    ];
    if (cells.length == _cols * _rows) _cells = cells;
    _selected = null;
    _partnerSelected = null;
    final p = (s['points'] as List?) ?? const [];
    int at(int i) => i < p.length && p[i] is num
        ? (p[i] as num).toInt().clamp(0, 1 << 30)
        : 0;
    _points[0] = at(f(0));
    _points[1] = at(f(1));
    _made = ((s['made'] as num?)?.toInt() ?? 0).clamp(0, 2 * _mergesEach);
    _turn = f(((s['turn'] as num?)?.toInt() ?? 0).clamp(0, 1));
    _starter = f(((s['starter'] as num?)?.toInt() ?? 0).clamp(0, 1));
    _over = s['over'] == true;
    final w = (s['winner'] as num?)?.toInt();
    _winner = w == null ? null : (w < 0 ? -1 : f(w.clamp(0, 1)));
    final last = s['last'];
    _last = last is num && last >= 0 && last < _cols * _rows
        ? last.toInt()
        : null;
    // A resignation ends the game with no winner in the state.
    if (link.status == 'finished' && _winner == null) {
      _winner = link.isDraw ? -1 : (link.iWon ? 0 : 1);
      _over = true;
    }
  }

  void _fresh() {
    _deal();
    _selected = null;
    _partnerSelected = null;
    _points[0] = 0;
    _points[1] = 0;
    _made = 0;
    _turn = 0;
    _starter = 0;
    _over = false;
    _winner = null;
    _last = null;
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

  bool _adjacent(int a, int b) {
    final dr = (a ~/ _cols - b ~/ _cols).abs();
    final dc = (a % _cols - b % _cols).abs();
    return dr <= 1 && dc <= 1 && a != b;
  }

  void _tap(int index) {
    final link = _link;
    if (link == null || !_canPlay) return;
    final selected = _selected;
    if (selected == null || selected == index) {
      setState(() => _selected = selected == index ? null : index);
      Feel.play(Sfx.select);
      _streamSelected();
      return;
    }
    if (!_adjacent(selected, index) || _cells[selected] != _cells[index]) {
      // A different tile picks that one up instead; a wrong pair says so.
      setState(() => _selected = index);
      Feel.play(_adjacent(selected, index) ? Sfx.error : Sfx.select);
      _streamSelected();
      return;
    }
    var text = '';
    final merged = _cells[index] * 2;
    setState(() {
      _cells[index] = merged;
      // The emptied square refills small, keeping the board moving.
      _cells[selected] = _random.nextBool() ? 2 : 4;
      _selected = null;
      _last = index;
      _points[_turn] += merged;
      _made++;
      text = '${gamePlayerName(_turn)} merged into $merged.';
      if (!_hasMove(_cells)) _deal();
      if (_made >= 2 * _mergesEach) {
        _over = true;
        _winner = _points[0] == _points[1]
            ? -1
            : (_points[0] > _points[1] ? 0 : 1);
      } else {
        _turn = 1 - _turn;
      }
    });
    Feel.play(merged >= 128 ? Sfx.chime : Sfx.pop);
    if (_over) {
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
    } else {
      unawaited(link.move(text, _wire()));
    }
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
    if (_over) {
      final record = _tally == null
          ? ''
          : ' Wins ${_tally!.myWins} to ${_tally!.partnerWins}.';
      return _winner == -1
          ? 'Level on points. A draw.$record'
          : '${gamePlayerName(_winner!)} takes it ${_points[_winner!]} to '
                '${_points[1 - _winner!]}.$record';
    }
    if (_turn == 1) return '${gamePlayerName(1)} is choosing a merge.';
    return _selected == null
        ? 'Your merge, ${gamePlayerName(0)}. Tap a tile, then an equal '
              'neighbour.'
        : 'Now tap an equal tile next to it, diagonals too.';
  }

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Number Connect',
      subtitle: 'Versus. Ten merges each, biggest total wins.',
      howToPlay:
          'Tap a tile, then tap an equal tile next to it, diagonals '
          'count, to merge them into their double. The merged value is '
          'your score for the turn, and the empty square refills small. '
          'You take turns on one board, $_mergesEach merges each, and the '
          'higher total wins. A big merge you leave behind is one your '
          'partner can take.',
      recentTurns: _link?.recent ?? const [],
      scores: [
        (gamePlayerName(0), '${_points[0]}'),
        (gamePlayerName(1), '${_points[1]}'),
        ('Merges left', '$_mergesLeft'),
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
        return 'Game resigned. ${gamePlayerName(1)} takes this one.';
      },
      board: Center(
        child: AspectRatio(
          aspectRatio: _cols / _rows,
          child: gamePanel(
            context,
            LayoutBuilder(
              builder: (context, constraints) {
                const gap = 7.0;
                final cell = math.min(
                  (constraints.maxWidth - gap * (_cols - 1)) / _cols,
                  (constraints.maxHeight - gap * (_rows - 1)) / _rows,
                );
                return Center(
                  child: SizedBox(
                    width: cell * _cols + gap * (_cols - 1),
                    height: cell * _rows + gap * (_rows - 1),
                    child: Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (var i = 0; i < _cells.length; i++)
                          GestureDetector(
                            onTap: () => _tap(i),
                            child: _tile(context, i, cell),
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

  Widget _tile(BuildContext context, int i, double cell) {
    final partnerPick = _partnerSelected == i;
    Widget tile = gameNumberTile(
      context,
      _cells[i],
      cell,
      selected: _selected == i,
    );
    if (partnerPick) {
      // The partner's pick is ringed in their colour on this phone.
      tile = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(cell * 0.18),
          border: Border.all(color: gamePlayerColor(context, 1), width: 3),
        ),
        child: tile,
      );
    }
    if (i != _last) return tile;
    // The latest merge pops on both phones.
    return TweenAnimationBuilder<double>(
      key: ValueKey('merge-$i-$_made'),
      tween: Tween(begin: 0.7, end: 1),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutBack,
      builder: (context, scale, child) =>
          Transform.scale(scale: scale, child: child),
      child: tile,
    );
  }
}
