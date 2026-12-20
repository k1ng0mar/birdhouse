/// Find the Match.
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

class FindMatchPage extends StatefulWidget {
  const FindMatchPage({super.key, this.link});

  /// Non-null when the board is played from two phones.
  final GameLink? link;

  @override
  State<FindMatchPage> createState() => _FindMatchState();
}

class _FindMatchState extends State<FindMatchPage> {
  static const _kind = 'find_the_match';
  // Twelve pairs, twenty-four cards on a 4 by 6 board.
  static const _icons = [
    Icons.local_florist,
    Icons.star,
    Icons.music_note,
    Icons.wb_sunny,
    Icons.pets,
    Icons.rocket_launch,
    Icons.cake,
    Icons.bolt,
    Icons.anchor,
    Icons.coffee,
    Icons.umbrella,
    Icons.favorite,
  ];
  List<int> _deck = []; // pair id per card
  Set<int> _faceUp = {};
  // Cards a partner should still see after a miss, until the next flip.
  Set<int> _missed = {};
  Map<int, int> _matchedBy = {}; // card index -> player who claimed the pair
  int _turn = 0;
  int _starter = 0;
  int? _winner;
  bool _locked = false;
  Timer? _flipBack;
  final List<String> _recent = [];
  GameLink? _link;

  int _pairs(int player) =>
      _matchedBy.values.where((p) => p == player).length ~/ 2;
  bool get _over => _winner != null || _matchedBy.length == _deck.length;

  @override
  void initState() {
    super.initState();
    _deal();
    _link = widget.link;
    _bind();
  }

  @override
  void didUpdateWidget(FindMatchPage old) {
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
    _flipBack?.cancel();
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
      'deck': _deck,
      'faceUp': _faceUp.toList()..sort(),
      'missed': _missed.toList()..sort(),
      'matched': [for (final e in _matchedBy.entries) ...[e.key, f(e.value)]],
      'turn': f(_turn),
      'starter': f(_starter),
      'winner': _winner == null || _winner! < 0 ? _winner : f(_winner!),
    };
  }

  /// Redraws from the server's state, in this phone's colours.
  void _load() {
    final link = _link;
    if (link == null) return;
    // A miss is still flipping back; that timer owns the turn.
    if (_flipBack?.isActive ?? false) return;
    final flip = !link.isHost;
    int f(int p) => flip ? 1 - p : p;
    final s = link.state;
    final deck = [
      for (final v in (s['deck'] as List? ?? const []))
        if (v is num) v.toInt(),
    ];
    if (deck.length == _icons.length * 2 &&
        deck.every((d) => d >= 0 && d < _icons.length)) {
      _deck = deck;
    }
    Set<int> cards(String key) => {
      for (final v in (s[key] as List? ?? const []))
        if (v is num) v.toInt(),
    };
    _faceUp = cards('faceUp');
    _missed = cards('missed');
    final matched = (s['matched'] as List?) ?? const [];
    final claimed = <int, int>{};
    for (var i = 0; i + 1 < matched.length; i += 2) {
      final card = matched[i];
      final by = matched[i + 1];
      if (card is num && by is num) claimed[card.toInt()] = f(by.toInt());
    }
    if (claimed.keys.every((c) => c >= 0 && c < _deck.length)) {
      _matchedBy = claimed;
    }
    _turn = f((s['turn'] as num?)?.toInt() ?? 0);
    _starter = f((s['starter'] as num?)?.toInt() ?? 0);
    final w = (s['winner'] as num?)?.toInt();
    _winner = w == null ? null : (w < 0 ? -1 : f(w));
    _locked = false;
    // A resignation ends the game with no winner in the state.
    if (link.status == 'finished' && _winner == null) {
      _winner = link.isDraw ? -1 : (link.iWon ? 0 : 1);
    }
  }

  void _fresh() {
    _flipBack?.cancel();
    _deal();
    _turn = 0;
    _starter = 0;
  }

  void _deal() {
    _deck = [
      for (var i = 0; i < _icons.length; i++) ...[i, i],
    ]..shuffle(math.Random());
    _faceUp = {};
    _missed = {};
    _matchedBy = {};
    _winner = null;
    _locked = false;
  }

  void _reset() {
    final link = _link;
    if (link == null) {
      _flipBack?.cancel();
      setState(() {
        _deal();
        _starter = 1 - _starter;
        _turn = _starter;
        _recent.add('New deck. ${gamePlayerName(_starter)} flips first.');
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

  void _flip(int index) {
    final link = _link;
    if (_over ||
        _locked ||
        _faceUp.contains(index) ||
        _matchedBy.containsKey(index)) {
      return;
    }
    if (link != null && !link.myTurn) return;
    setState(() {
      _missed = {};
      _faceUp.add(index);
    });
    if (_faceUp.length < 2) return;
    final picks = _faceUp.toList();
    if (_deck[picks[0]] == _deck[picks[1]]) {
      var text = '';
      setState(() {
        _matchedBy[picks[0]] = _turn;
        _matchedBy[picks[1]] = _turn;
        _faceUp = {};
        text = '${gamePlayerName(_turn)} found a pair and flips again.';
        _recent.add(text);
        if (_matchedBy.length == _deck.length) {
          _winner = _pairs(0) == _pairs(1)
              ? -1
              : (_pairs(0) > _pairs(1) ? 0 : 1);
          _recent.add(
            _winner == -1
                ? 'Even pairs. A draw.'
                : '${gamePlayerName(_winner!)} takes the deck.',
          );
        }
      });
      if (link == null) return;
      // A match keeps the flip, so the wire waits for the miss that ends
      // the turn; that state carries every pair found along the way.
      if (_winner != null) {
        unawaited(
          link.finish(
            _winner! < 0 ? 'draw' : _winner == 0 ? 'me' : 'partner',
            _wire(),
          ),
        );
      }
    } else {
      _locked = true;
      _flipBack = Timer(const Duration(milliseconds: 750), () {
        if (!mounted) return;
        var text = '';
        setState(() {
          // Linked: the tried cards stay up for the partner until their
          // next flip. Pass-and-play turns them back as always.
          if (_link != null) _missed = picks.toSet();
          _faceUp = {};
          _locked = false;
          text = '${gamePlayerName(_turn)} missed.';
          _recent.add(text);
          _turn = 1 - _turn;
        });
        final open = _link;
        if (open != null) unawaited(open.move(text, _wire()));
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
    return GameShell(
      title: 'Find the Match',
      subtitle: 'Versus. Flip two, remember everything.',
      howToPlay:
          'Flip two cards. Match a pair to claim it and flip again. '
          'Miss, and the cards turn back for the other player. '
          'Most pairs when the deck runs out wins.',
      recentTurns: _link?.recent ?? _recent,
      scores: [
        ('${gamePlayerName(0)} pairs', '${_pairs(0)}'),
        ('${gamePlayerName(1)} pairs', '${_pairs(1)}'),
        ('Left', '${_icons.length - _pairs(0) - _pairs(1)}'),
      ],
      bannerPlayer: (_winner != null && _winner! >= 0) ? _winner! : _turn,
      bannerText: _winner == -1
          ? 'Even pairs. A draw.'
          : _winner != null
          ? '${gamePlayerName(_winner!)} takes the deck.'
          : _turn == 0
          ? 'Your flip, ${gamePlayerName(0)}.'
          : '${gamePlayerName(1)} flips next.',
      gameOver: _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: _reset,
      onPassTurn: () {
        if (_link != null) {
          return 'Turns follow the two phones. Play to hand it over.';
        }
        if (_over) return 'The deck is finished. Play again to keep going.';
        _flipBack?.cancel();
        setState(() {
          _faceUp = {};
          _locked = false;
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
        if (_over) return 'The deck is already finished.';
        _flipBack?.cancel();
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
            const gap = 8.0;
            const cols = 4;
            final rows = (_deck.length / cols).ceil();
            final w = (constraints.maxWidth - gap * (cols - 1)) / cols;
            final h = (constraints.maxHeight - gap * (rows - 1)) / rows;
            final cardW = math.min(w, h * 0.78);
            final cardH = cardW / 0.78;
            return Center(
              child: SizedBox(
                width: cardW * cols + gap * (cols - 1),
                height: cardH * rows + gap * (rows - 1),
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
    final up =
        owner != null || _faceUp.contains(index) || _missed.contains(index);
    final (bg, fg) = _faceColors(context, _deck[index]);
    return GestureDetector(
      onTap: () => _flip(index),
      child: Container(
        width: w,
        height: h,
        decoration: BoxDecoration(
          color: up ? bg : colors.foreground,
          borderRadius: BorderRadius.circular(math.min(18, w * 0.28)),
          border: owner != null
              ? Border.all(color: gamePlayerColor(context, owner), width: 3)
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
