/// Find the Match.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../session.dart';
import '../theme.dart';
import 'game_shell.dart';

class FindMatchPage extends StatefulWidget {
  const FindMatchPage({super.key});

  @override
  State<FindMatchPage> createState() => _FindMatchState();
}

class _FindMatchState extends State<FindMatchPage> {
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
      _recent.add('New deck. ${gamePlayerName(_starter)} flips first.');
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
        _recent.add('${gamePlayerName(_turn)} found a pair and flips again.');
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
    } else {
      _locked = true;
      _flipBack = Timer(const Duration(milliseconds: 750), () {
        if (!mounted) return;
        setState(() {
          _faceUp = {};
          _locked = false;
          _recent.add('${gamePlayerName(_turn)} missed.');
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
    return GameShell(
      title: 'Find the Match',
      subtitle: 'Versus. Flip two, remember everything.',
      howToPlay:
          'Flip two cards. Match a pair to claim it and flip again. '
          'Miss, and the cards turn back for the other player. '
          'Most pairs when the deck runs out wins.',
      recentTurns: _recent,
      scores: [
        ('${Couple.selfName} pairs', '${_pairs(0)}'),
        ('${Couple.partnerName} pairs', '${_pairs(1)}'),
        ('Left', '${_icons.length - _pairs(0) - _pairs(1)}'),
      ],
      bannerPlayer: (_winner != null && _winner! >= 0) ? _winner! : _turn,
      bannerText: _winner == -1
          ? 'Even pairs. A draw.'
          : _winner != null
          ? '${gamePlayerName(_winner!)} takes the deck.'
          : _turn == 0
          ? 'Your flip, ${Couple.selfName}.'
          : '${Couple.partnerName} flips next.',
      gameOver: _over,
      onPlayAgain: _reset,
      onPassTurn: () {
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
    final up = owner != null || _faceUp.contains(index);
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
