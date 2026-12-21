/// Find the Match.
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

class FindMatchPage extends StatefulWidget {
  const FindMatchPage({super.key, this.link});

  /// Set when the board opens on an invite or a game already under way;
  /// a fresh board hosts its own as it opens.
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
  GameLink? _link;
  GameTally? _tally;
  bool _hostFailed = false;

  int _pairs(int player) =>
      _matchedBy.values.where((p) => p == player).length ~/ 2;
  bool get _over => _winner != null || _matchedBy.length == _deck.length;
  bool get _canPlay => _link?.myTurn == true && !_over && !_locked;

  @override
  void initState() {
    super.initState();
    _deal();
    _link = widget.link;
    _bind();
    unawaited(_loadTally());
  }

  @override
  void didUpdateWidget(FindMatchPage old) {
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
    _flipBack?.cancel();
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
    final wasOver = _over;
    setState(_load);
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

  // --- live: every flip shows on the watching phone as it happens ---

  /// Cards from the wire that are on this deck, or null for bad data.
  Set<int>? _cardsFrom(Object? raw) {
    if (raw is! List || raw.length > _deck.length) return null;
    final cards = <int>{};
    for (final v in raw) {
      if (v is! num || v < 0 || v >= _deck.length) return null;
      cards.add(v.toInt());
    }
    return cards;
  }

  /// The partner's turn so far: the cards they hold face up and the pairs
  /// they have claimed. Their turn only reaches the server on a miss, so
  /// this is how the watching phone keeps up with a run of pairs.
  void _onPartnerLive(Map<String, dynamic> live) {
    final link = _link;
    if (!mounted || link == null || link.myTurn || _over) return;
    final up = _cardsFrom(live['up']);
    final claimed = _cardsFrom(live['claimed']);
    if (up == null || claimed == null || up.length > 2) return;
    // A claim must be a real pair of unclaimed cards.
    final pairsOk =
        claimed.every(
          (c) => !_matchedBy.containsKey(c) || _matchedBy[c] == 1,
        ) &&
        claimed.every(
          (c) => claimed.where((d) => _deck[d] == _deck[c]).length == 2,
        );
    if (!pairsOk) return;
    final newUp = up.difference(_faceUp).isNotEmpty;
    final newPair = claimed.any((c) => !_matchedBy.containsKey(c));
    setState(() {
      _missed = {};
      _faceUp = up;
      for (final c in claimed) {
        _matchedBy[c] = 1;
      }
    });
    if (newPair) {
      Feel.play(Sfx.coin, haptic: false);
    } else if (newUp) {
      Feel.play(Sfx.flip, haptic: false);
    }
  }

  /// The cards this turn has claimed so far; card indices are the same on
  /// both phones, only the players flip.
  final Set<int> _claimedThisTurn = {};

  void _streamTurn() {
    final link = _link;
    if (link == null || !link.myTurn) return;
    link.sendLive({
      'up': _faceUp.toList()..sort(),
      'claimed': _claimedThisTurn.toList()..sort(),
    });
  }

  // --- linked game: the server's state, the host's 0 ---

  Map<String, dynamic> _wire() {
    final flip = _link != null && !_link!.isHost;
    int f(int p) => flip ? 1 - p : p;
    return {
      'deck': _deck,
      'faceUp': _faceUp.toList()..sort(),
      'missed': _missed.toList()..sort(),
      'matched': [
        for (final e in _matchedBy.entries) ...[e.key, f(e.value)],
      ],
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
    _faceUp = cards('faceUp').where((c) => c < _deck.length).toSet();
    _missed = cards('missed').where((c) => c < _deck.length).toSet();
    final matched = (s['matched'] as List?) ?? const [];
    final claimed = <int, int>{};
    for (var i = 0; i + 1 < matched.length; i += 2) {
      final card = matched[i];
      final by = matched[i + 1];
      if (card is num && (by == 0 || by == 1)) {
        claimed[card.toInt()] = f((by as num).toInt());
      }
    }
    if (claimed.keys.every((c) => c >= 0 && c < _deck.length)) {
      _matchedBy = claimed;
    }
    _turn = f(((s['turn'] as num?)?.toInt() ?? 0).clamp(0, 1));
    _starter = f(((s['starter'] as num?)?.toInt() ?? 0).clamp(0, 1));
    final w = (s['winner'] as num?)?.toInt();
    _winner = w == null ? null : (w < 0 ? -1 : f(w.clamp(0, 1)));
    _locked = false;
    _claimedThisTurn.clear();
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
    _claimedThisTurn.clear();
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

  void _flip(int index) {
    final link = _link;
    if (link == null ||
        !_canPlay ||
        _faceUp.contains(index) ||
        _matchedBy.containsKey(index)) {
      return;
    }
    setState(() {
      _missed = {};
      _faceUp.add(index);
    });
    if (_faceUp.length < 2) {
      Feel.play(Sfx.flip, buzzAs: Buzz.tick);
      _streamTurn();
      return;
    }
    final picks = _faceUp.toList();
    if (_deck[picks[0]] == _deck[picks[1]]) {
      setState(() {
        _matchedBy[picks[0]] = _turn;
        _matchedBy[picks[1]] = _turn;
        _claimedThisTurn.addAll(picks);
        _faceUp = {};
        if (_matchedBy.length == _deck.length) {
          _winner = _pairs(0) == _pairs(1)
              ? -1
              : (_pairs(0) > _pairs(1) ? 0 : 1);
        }
      });
      Feel.play(Sfx.coin, buzzAs: Buzz.double);
      // A match keeps the flip, so the turn waits for the miss that ends
      // it; that state carries every pair found along the way, and the
      // stream shows each one to the partner meanwhile.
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
      } else {
        _streamTurn();
      }
    } else {
      Feel.play(Sfx.flip, buzzAs: Buzz.tick);
      _streamTurn();
      _locked = true;
      _flipBack = Timer(const Duration(milliseconds: 900), () {
        if (!mounted) return;
        final pairs = _claimedThisTurn.length ~/ 2;
        setState(() {
          // The tried cards stay faintly up for the partner until their
          // next flip, so a miss can be remembered.
          _missed = picks.toSet();
          _faceUp = {};
          _locked = false;
          _turn = 1 - _turn;
        });
        Feel.play(Sfx.miss, haptic: false);
        final text = pairs == 0
            ? '${gamePlayerName(1 - _turn)} missed.'
            : '${gamePlayerName(1 - _turn)} found $pairs '
                  '${pairs == 1 ? 'pair' : 'pairs'}, then missed.';
        final open = _link;
        if (open != null) unawaited(open.move(text, _wire()));
      });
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
    if (_winner == -1) return 'Even pairs. A draw.';
    if (_winner != null) return '${gamePlayerName(_winner!)} takes the deck.';
    if (_turn == 0) {
      return _claimedThisTurn.isEmpty
          ? 'Your flip, ${gamePlayerName(0)}.'
          : 'A pair. Flip again, ${gamePlayerName(0)}.';
    }
    return '${gamePlayerName(1)} is flipping.';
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
      recentTurns: _link?.recent ?? const [],
      scores: [
        ('${gamePlayerName(0)} pairs', '${_pairs(0)}'),
        ('${gamePlayerName(1)} pairs', '${_pairs(1)}'),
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
        _flipBack?.cancel();
        unawaited(link.resign().then((_) => _loadTally()));
        return 'Match resigned. ${gamePlayerName(1)} takes this one.';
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
    final missed = _missed.contains(index);
    final up = owner != null || _faceUp.contains(index) || missed;
    final (bg, fg) = _faceColors(context, _deck[index]);
    final radius = BorderRadius.circular(math.min(18, w * 0.28));
    final face = up
        ? Container(
            key: const ValueKey('face'),
            width: w,
            height: h,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: radius,
              border: owner != null
                  ? Border.all(color: gamePlayerColor(context, owner), width: 3)
                  : bg == colors.background
                  ? Border.all(color: colors.border)
                  : null,
            ),
            alignment: Alignment.center,
            child: Icon(_icons[_deck[index]], size: w * 0.42, color: fg),
          )
        : Container(
            key: const ValueKey('back'),
            width: w,
            height: h,
            decoration: BoxDecoration(
              color: colors.foreground,
              borderRadius: radius,
            ),
            alignment: Alignment.center,
            // A quiet inset frame, the same on every back.
            child: Container(
              width: w * 0.62,
              height: h * 0.62,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(math.min(12, w * 0.18)),
                border: Border.all(
                  color: colors.background.withValues(alpha: 0.22),
                  width: 1.5,
                ),
              ),
            ),
          );
    return GestureDetector(
      onTap: () => _flip(index),
      // A miss stays up faintly as a reminder, so it never reads as a
      // card still in play.
      child: AnimatedOpacity(
        opacity: missed && owner == null ? 0.45 : 1,
        duration: const Duration(milliseconds: 200),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          transitionBuilder: (child, anim) => ScaleTransition(
            scale: Tween(begin: 0.85, end: 1.0).animate(anim),
            child: FadeTransition(opacity: anim, child: child),
          ),
          child: face,
        ),
      ),
    );
  }
}
