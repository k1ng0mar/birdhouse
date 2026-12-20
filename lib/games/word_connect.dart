/// Word Connect, co-op crossword and letter wheel.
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

class _Puzzle {
  final String letters;
  // (word, row, col, across)
  final List<(String, int, int, bool)> words;
  final List<String> bonus;
  const _Puzzle(this.letters, this.words, this.bonus);

  int get rows =>
      words.map((w) => w.$2 + (w.$4 ? 1 : w.$1.length)).reduce(math.max);
  int get cols =>
      words.map((w) => w.$3 + (w.$4 ? w.$1.length : 1)).reduce(math.max);
}

class WordConnectPage extends StatefulWidget {
  const WordConnectPage({super.key, this.link});

  /// Non-null when the board is played from two phones.
  final GameLink? link;

  @override
  State<WordConnectPage> createState() => _WordConnectState();
}

class _WordConnectState extends State<WordConnectPage> {
  static const _puzzles = <_Puzzle>[
    // Ten words on a 10 by 9 crossword: the wheel keeps the six letters.
    _Puzzle(
      'HOMEST',
      [
        ('HOME', 0, 0, true),
        ('HOST', 0, 0, false),
        ('SOME', 2, 0, true),
        ('MESH', 2, 2, false),
        ('SHOT', 4, 2, true),
        ('THEM', 4, 5, false),
        ('HOMES', 5, 2, false),
        ('HEM', 5, 5, true),
        ('MOST', 7, 5, true),
        ('STEM', 9, 2, true),
      ],
      ['THOSE', 'MOTH', 'SHOE', 'SET', 'MET'],
    ),
    // Nine words on a 9 by 10 crossword.
    _Puzzle(
      'GARDEN',
      [
        ('GARDEN', 0, 0, true),
        ('GRADE', 0, 0, false),
        ('ANGER', 2, 0, true),
        ('RANGE', 2, 4, false),
        ('DEAR', 3, 0, true),
        ('NEAR', 0, 5, false),
        ('GEAR', 5, 4, true),
        ('AGED', 5, 6, false),
        ('DARE', 8, 6, true),
      ],
      ['DANGER', 'READ', 'END'],
    ),
    // Ten words on a 10 by 9 crossword.
    _Puzzle(
      'STREAM',
      [
        ('STREAM', 0, 0, true),
        ('SMART', 0, 0, false),
        ('MASTER', 0, 5, false),
        ('RATE', 0, 2, false),
        ('TEARS', 4, 0, true),
        ('REAM', 4, 3, false),
        ('REST', 5, 5, true),
        ('TEAM', 5, 8, false),
        ('ARMS', 6, 3, true),
        ('SEAT', 6, 6, false),
      ],
      ['MEAT', 'MATES', 'TEAR'],
    ),
  ];

  static const _kind = 'word_connect';
  final _random = math.Random();
  int _level = 0;
  int _player = 0;
  int _starter = 0;
  // Word -> who found it. Bonus words found, same shape.
  final Map<String, int> _found = {};
  final Map<String, int> _bonusFound = {};
  // Wheel order (indexes into puzzle letters) and the tapped sequence.
  List<int> _wheel = [];
  final List<int> _picked = []; // positions in _wheel
  bool _over = false;
  bool _resigned = false;
  String? _feedback;
  final List<String> _recent = [];
  GameLink? _link;

  _Puzzle get _puzzle => _puzzles[_level % _puzzles.length];
  int get _left => _puzzle.words.length - _found.length;
  int _wordsFor(int player) =>
      _found.values.where((finder) => finder == player).length;
  String get _currentWord =>
      [for (final pos in _picked) _puzzle.letters[_wheel[pos]]].join();

  @override
  void initState() {
    super.initState();
    _resetWheel();
    _link = widget.link;
    _bind();
  }

  @override
  void didUpdateWidget(WordConnectPage old) {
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
      'level': _level,
      'player': f(_player),
      'found': {for (final e in _found.entries) e.key: f(e.value)},
      'bonus': {for (final e in _bonusFound.entries) e.key: f(e.value)},
      'over': _over,
      'resigned': _resigned,
    };
  }

  /// Redraws from the server's state, in this phone's colours.
  void _load() {
    final link = _link;
    if (link == null) return;
    final flip = !link.isHost;
    int f(int p) => flip ? 1 - p : p;
    final s = link.state;
    final level = (s['level'] as num?)?.toInt();
    if (level != null) _level = level;
    _player = f((s['player'] as num?)?.toInt() ?? 0);
    _found
      ..clear()
      ..addAll({
        for (final e in ((s['found'] as Map?) ?? const {}).entries)
          if (e.key is String && e.value is num)
            e.key as String: f((e.value as num).toInt()),
      });
    _bonusFound
      ..clear()
      ..addAll({
        for (final e in ((s['bonus'] as Map?) ?? const {}).entries)
          if (e.key is String && e.value is num)
            e.key as String: f((e.value as num).toInt()),
      });
    _over = s['over'] as bool? ?? false;
    _resigned = s['resigned'] as bool? ?? false;
    // A resignation ends the game with no finish in the state.
    if (link.status == 'finished' && !_over) {
      _over = true;
      _resigned = true;
    }
  }

  void _fresh() {
    _starter = 0;
    _player = 0;
    _loadLevel(_level + 1);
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

  void _resetWheel() {
    _wheel = List.generate(_puzzle.letters.length, (i) => i)..shuffle(_random);
    _picked.clear();
  }

  void _loadLevel(int level) {
    _level = level;
    _found.clear();
    _bonusFound.clear();
    _over = false;
    _resigned = false;
    _feedback = null;
    _resetWheel();
  }

  void _playAgain() {
    final link = _link;
    if (link != null) {
      if (link.active || link.invited) return;
      unawaited(_rematch());
      return;
    }
    setState(() {
      _starter = 1 - _starter;
      _player = _starter;
      // A finished crossword rolls into the next one; a resigned one retries.
      _loadLevel(_resigned ? _level : _level + 1);
      _recent.add(
        'Crossword ${_level + 1}. ${gamePlayerName(_starter)} starts.',
      );
    });
  }

  void _tapLetter(int pos) {
    final link = _link;
    if (_over) return;
    if (link != null && !link.myTurn) return;
    String? landed;
    setState(() {
      if (_picked.isNotEmpty && _picked.last == pos) {
        _picked.removeLast();
        return;
      }
      if (_picked.contains(pos)) return;
      _picked.add(pos);
      _feedback = null;
      landed = _checkWord();
    });
    if (link == null || landed == null) return;
    // A bonus word keeps the wheel, so only a target word travels: the
    // server flips the turn on every move.
    if (_over) {
      unawaited(link.finish('me', _wire()));
    } else {
      unawaited(link.move(landed!, _wire()));
    }
  }

  /// Returns the move line when a target word lands, null otherwise.
  String? _checkWord() {
    final word = _currentWord;
    final isTarget = _puzzle.words.any((w) => w.$1 == word);
    if (isTarget && !_found.containsKey(word)) {
      _found[word] = _player;
      _feedback = '${gamePlayerName(_player)} found $word.';
      _recent.add(_feedback!);
      _picked.clear();
      if (_left == 0) {
        _over = true;
        _recent.add('Crossword complete together.');
      } else {
        _player = 1 - _player;
      }
      return _feedback;
    }
    if (_puzzle.bonus.contains(word) && !_bonusFound.containsKey(word)) {
      _bonusFound[word] = _player;
      _feedback = 'Bonus word $word. Nice, ${gamePlayerName(_player)}.';
      _recent.add(_feedback!);
      _picked.clear();
    }
    return null;
  }

  void _submit() {
    if (_over || _picked.isEmpty) return;
    // Matches land the moment the last letter is tapped, so anything
    // still standing here is not on the board.
    setState(() {
      _feedback =
          _found.containsKey(_currentWord) ||
              _bonusFound.containsKey(_currentWord)
          ? '$_currentWord is already found.'
          : '$_currentWord is not on this crossword.';
      _picked.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Word Connect',
      subtitle: 'Co-op. One wheel, one crossword, two brains.',
      howToPlay:
          'Tap letters on the wheel to spell a word, then tap the '
          'word to send it. Found words fill the crossword in the '
          'colour of whoever found them, and the turn passes. '
          'Bonus words count too. Clear the whole crossword together.',
      recentTurns: _link?.recent ?? _recent,
      scores: [
        ('${gamePlayerName(0)} words', '${_wordsFor(0)}'),
        ('${gamePlayerName(1)} words', '${_wordsFor(1)}'),
        ('Left', '$_left'),
      ],
      bannerPlayer: _player,
      bannerText: _over
          ? _resigned
                ? 'Crossword left with $_left '
                      '${_left == 1 ? 'word' : 'words'} unfound.'
                : 'Crossword complete. '
                      '${_wordsFor(0)} to ${_wordsFor(1)}, '
                      '${_bonusFound.length} bonus.'
          : _feedback ??
                (_link != null && _player != 0
                    ? '${gamePlayerName(_player)} has the wheel. '
                          '$_left to find.'
                    : 'Your word, ${gamePlayerName(_player)}. '
                          '$_left to find.'),
      gameOver: _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: _playAgain,
      onPassTurn: () {
        if (_link != null) {
          return 'Turns follow the two phones. Play to hand it over.';
        }
        if (_over) return 'The crossword is finished. Play again for more.';
        setState(() {
          _picked.clear();
          _feedback = null;
          _recent.add('${gamePlayerName(_player)} passed the wheel.');
          _player = 1 - _player;
        });
        return 'Wheel passed to ${gamePlayerName(_player)}.';
      },
      onResign: () {
        final link = _link;
        if (link != null) {
          if (!link.active) return 'Nothing to resign.';
          unawaited(link.resign());
          return 'Crossword left. The missing words are showing.';
        }
        if (_over) return 'The crossword is already finished.';
        setState(() {
          _over = true;
          _resigned = true;
          _picked.clear();
          _recent.add('Crossword left with $_left words unfound.');
        });
        return 'Crossword left. The missing words are showing.';
      },
      board: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: _crossword(context)),
          const SizedBox(height: 14),
          _currentWordBar(context),
          const SizedBox(height: 12),
          _wheelWidget(context),
        ],
      ),
    );
  }

  Widget _crossword(BuildContext context) {
    final colors = context.theme.colors;
    final puzzle = _puzzle;
    // Cell letter, and who coloured it (first finder keeps the cell).
    final letters = <(int, int), String>{};
    final owners = <(int, int), int>{};
    for (final (word, row, col, across) in puzzle.words) {
      final finder = _found[word];
      for (var i = 0; i < word.length; i++) {
        final pos = (row + (across ? 0 : i), col + (across ? i : 0));
        letters[pos] = word[i];
        if (finder != null) owners.putIfAbsent(pos, () => finder);
      }
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 4.0;
        final cell = math.min(
          (constraints.maxWidth - gap * (puzzle.cols - 1)) / puzzle.cols,
          (constraints.maxHeight - gap * (puzzle.rows - 1)) / puzzle.rows,
        );
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var r = 0; r < puzzle.rows; r++) ...[
                if (r > 0) const SizedBox(height: gap),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var c = 0; c < puzzle.cols; c++) ...[
                      if (c > 0) const SizedBox(width: gap),
                      if (!letters.containsKey((r, c)))
                        SizedBox(width: cell, height: cell)
                      else
                        Container(
                          width: cell,
                          height: cell,
                          decoration: BoxDecoration(
                            color: owners.containsKey((r, c))
                                ? gamePlayerColor(context, owners[(r, c)]!)
                                : colors.muted,
                            borderRadius: BorderRadius.circular(cell * 0.25),
                            border: owners.containsKey((r, c))
                                ? null
                                : Border.all(color: colors.border),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            owners.containsKey((r, c)) || _resigned
                                ? letters[(r, c)]!
                                : '',
                            style: Nest.display(
                              cell * 0.52,
                              cell * 0.6,
                              FontWeight.w800,
                              color: owners.containsKey((r, c))
                                  ? gameOnPlayerColor(owners[(r, c)]!)
                                  : colors.mutedForeground,
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _currentWordBar(BuildContext context) {
    final colors = context.theme.colors;
    final word = _currentWord;
    return Row(
      children: [
        GameButton(
          label: 'Shuffle',
          onTap: () {
            if (_over) return;
            setState(_resetWheel);
          },
          primary: false,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Semantics(
            button: true,
            label: word.isEmpty ? 'Current word, empty' : 'Send word $word',
            child: GestureDetector(
              onTap: _submit,
              child: Container(
                height: 48,
                decoration: BoxDecoration(
                  color: word.isEmpty
                      ? colors.muted
                      : gamePlayerColor(context, _player),
                  borderRadius: BorderRadius.circular(999),
                ),
                alignment: Alignment.center,
                child: Text(
                  word.isEmpty ? 'Tap letters to spell' : word,
                  style: word.isEmpty
                      ? Nest.ui(
                          15,
                          19,
                          FontWeight.w600,
                          color: colors.mutedForeground,
                        )
                      : Nest.display(
                          22,
                          26,
                          FontWeight.w800,
                          color: gameOnPlayerColor(_player),
                        ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        GameButton(
          label: 'Clear',
          onTap: () {
            if (_picked.isEmpty) return;
            setState(_picked.clear);
          },
          primary: false,
        ),
      ],
    );
  }

  Widget _wheelWidget(BuildContext context) {
    final colors = context.theme.colors;
    const size = 168.0;
    final count = _wheel.length;
    // Bigger crosswords take the room: the wheel is smaller than it was and
    // its tiles shrink with the letter count, so a longer wheel never
    // overlaps itself.
    final letterSize = math.min(
      46.0,
      2 * math.pi * (size / 2 - 14) / (count * 1.15),
    );
    return Center(
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          children: [
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  color: colors.muted,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            for (var pos = 0; pos < count; pos++)
              Positioned(
                left:
                    size / 2 +
                    (size / 2 - letterSize / 2 - 10) *
                        math.cos(-math.pi / 2 + pos * 2 * math.pi / count) -
                    letterSize / 2,
                top:
                    size / 2 +
                    (size / 2 - letterSize / 2 - 10) *
                        math.sin(-math.pi / 2 + pos * 2 * math.pi / count) -
                    letterSize / 2,
                child: Semantics(
                  button: true,
                  label: 'Letter ${_puzzle.letters[_wheel[pos]]}',
                  child: GestureDetector(
                    onTap: () => _tapLetter(pos),
                    child: Container(
                      width: letterSize,
                      height: letterSize,
                      decoration: BoxDecoration(
                        color: _picked.contains(pos)
                            ? gamePlayerColor(context, _player)
                            : colors.background,
                        shape: BoxShape.circle,
                        border: Border.all(color: colors.border),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        _puzzle.letters[_wheel[pos]],
                        style: Nest.display(
                          letterSize * 0.5,
                          letterSize * 0.58,
                          FontWeight.w800,
                          color: _picked.contains(pos)
                              ? gameOnPlayerColor(_player)
                              : colors.foreground,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            Center(
              child: Text(
                '${_bonusFound.length}',
                style: Nest.display(
                  20,
                  24,
                  FontWeight.w800,
                  color: colors.mutedForeground,
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: size / 2 + 16,
              child: Text(
                'bonus',
                textAlign: TextAlign.center,
                style: Nest.ui(
                  12,
                  15,
                  FontWeight.w600,
                  color: colors.mutedForeground,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
