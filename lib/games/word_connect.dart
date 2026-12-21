/// Word Connect, co-op crossword and letter wheel.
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

/// Sends the newest live frame at most every [gap]: a frame that comes
/// sooner waits and a newer one replaces it, so the last always goes out
/// and the socket stays well under its 15 a second.
class _LiveThrottle {
  _LiveThrottle();
  static const gap = Duration(milliseconds: 100);
  DateTime _last = DateTime(0);
  Map<String, dynamic>? _pending;
  Timer? _timer;
  GameLink? _link;

  void send(GameLink? link, Map<String, dynamic> frame) {
    if (link == null) return;
    _link = link;
    final wait = gap - DateTime.now().difference(_last);
    if (wait <= Duration.zero && _timer == null) {
      _push(frame);
      return;
    }
    _pending = frame;
    _timer ??= Timer(wait.isNegative ? Duration.zero : wait, () {
      _timer = null;
      final next = _pending;
      _pending = null;
      if (next != null) _push(next);
    });
  }

  void _push(Map<String, dynamic> frame) {
    _last = DateTime.now();
    _link?.sendLive(frame);
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _pending = null;
  }
}

class WordConnectPage extends StatefulWidget {
  const WordConnectPage({super.key, this.link});

  /// Non-null once the partner is invited.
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
  static const _wheelSize = 184.0;

  final _random = math.Random();
  final _live = _LiveThrottle();
  int _level = 0;
  int _player = 0;
  int _starter = 0;
  // Word -> who found it. Bonus words found, same shape.
  final Map<String, int> _found = {};
  final Map<String, int> _bonusFound = {};
  // Wheel order (indexes into puzzle letters) and the traced sequence.
  // While the partner holds the wheel, both mirror their phone's.
  List<int> _wheel = [];
  final List<int> _picked = []; // positions in _wheel
  // The finger while tracing, for the line from the last letter to it.
  Offset? _finger;
  bool _over = false;
  bool _resigned = false;
  String? _feedback;
  String? _last;
  final List<String> _recent = [];
  GameLink? _link;

  _Puzzle get _puzzle => _puzzles[_level % _puzzles.length];
  int get _left => _puzzle.words.length - _found.length;
  bool get _canPlay => !_over && (_link == null || _link!.myTurn);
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
    _live.cancel();
    _link?.removeListener(_onLink);
    _link?.close();
    super.dispose();
  }

  void _bind() {
    final link = _link;
    if (link == null) return;
    _load();
    link.addListener(_onLink);
    link.onLive = _onPartnerTrace;
  }

  void _onLink() {
    if (!mounted) return;
    setState(_load);
  }

  int Function(int) get _flip {
    final flip = _link != null && !_link!.isHost;
    return (int p) => flip ? 1 - p : p;
  }

  /// The wheel as the partner sees it: its order, the letters traced so
  /// far and the bonus words found this turn (they do not end the turn,
  /// so they would otherwise wait for the next real word).
  void _stream() {
    final f = _flip;
    _live.send(_link, {
      'wheel': [..._wheel],
      'picked': [..._picked],
      'bonus': {for (final e in _bonusFound.entries) e.key: f(e.value)},
    });
  }

  /// The partner tracing on the wheel. Read as data: a wheel that is not
  /// this puzzle's letters, or a path that repeats or leaves it, is
  /// dropped.
  void _onPartnerTrace(Map<String, dynamic> live) {
    final link = _link;
    if (!mounted || link == null || link.myTurn || _over) return;
    final n = _puzzle.letters.length;
    final wheel = live['wheel'];
    final picked = live['picked'];
    if (wheel is! List || picked is! List) return;
    if (wheel.length != n || !wheel.every((v) => v is int)) return;
    final order = wheel.cast<int>();
    if (order.toSet().length != n || order.any((v) => v < 0 || v >= n)) {
      return;
    }
    if (picked.length > n || !picked.every((v) => v is int)) return;
    final path = picked.cast<int>();
    if (path.toSet().length != path.length ||
        path.any((v) => v < 0 || v >= n)) {
      return;
    }
    final grew = path.length > _picked.length;
    String? bonusWord;
    final bonus = live['bonus'];
    if (bonus is Map) {
      final f = _flip;
      for (final e in bonus.entries) {
        final word = e.key;
        final who = e.value;
        if (word is! String || who is! int || (who != 0 && who != 1)) continue;
        if (!_puzzle.bonus.contains(word) || _bonusFound.containsKey(word)) {
          continue;
        }
        _bonusFound[word] = f(who);
        bonusWord = word;
      }
    }
    setState(() {
      _wheel = [...order];
      _picked
        ..clear()
        ..addAll(path);
      if (bonusWord != null) {
        _feedback = '${gamePlayerName(1)} found the bonus word $bonusWord.';
      }
    });
    if (bonusWord != null) {
      Feel.play(Sfx.coin, haptic: false);
    } else if (grew) {
      Feel.play(Sfx.tick, haptic: false);
    }
  }

  // --- linked game: the server's state, the host's 0 ---

  Map<String, dynamic> _wire() {
    final f = _flip;
    return {
      'level': _level,
      'player': f(_player),
      'found': {for (final e in _found.entries) e.key: f(e.value)},
      'bonus': {for (final e in _bonusFound.entries) e.key: f(e.value)},
      'last': _last,
      'over': _over,
      'resigned': _resigned,
    };
  }

  /// Redraws from the server's state, in this phone's colours.
  void _load() {
    final link = _link;
    if (link == null) return;
    final f = _flip;
    final s = link.state;
    final level = (s['level'] as num?)?.toInt();
    if (level != null && level >= 0 && level != _level) {
      _level = level;
      _resetWheel();
    }
    _player = f((s['player'] as num?)?.toInt() == 1 ? 1 : 0);
    // Read as data: only this puzzle's words, found by one of the two.
    Map<String, int> finders(Object? raw, List<String> allowed) => {
      for (final e in (raw is Map ? raw : const {}).entries)
        if (e.key is String &&
            allowed.contains(e.key) &&
            (e.value == 0 || e.value == 1))
          e.key as String: f(e.value as int),
    };
    _found
      ..clear()
      ..addAll(finders(s['found'], [for (final w in _puzzle.words) w.$1]));
    _bonusFound
      ..clear()
      ..addAll(finders(s['bonus'], _puzzle.bonus));
    final last = s['last'];
    _last = last is String && last.length <= 120 ? last : null;
    _over = s['over'] as bool? ?? false;
    _resigned = s['resigned'] as bool? ?? false;
    _picked.clear();
    _finger = null;
    _feedback = null;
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
    _last = null;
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

  /// Adds the letter at wheel [pos] to the word, or takes back the last
  /// one when it is the letter before (tracing backwards). Returns
  /// whether the word changed.
  bool _trace(int pos) {
    if (_picked.length >= 2 && _picked[_picked.length - 2] == pos) {
      _picked.removeLast();
      Feel.buzz(Buzz.tick);
      return true;
    }
    if (_picked.contains(pos)) return false;
    _picked.add(pos);
    _feedback = null;
    Feel.play(Sfx.tick);
    return true;
  }

  void _tapLetter(int pos) {
    if (!_canPlay) {
      if (!_over) Feel.buzz(Buzz.error);
      return;
    }
    setState(() {
      if (_picked.isNotEmpty && _picked.last == pos) {
        _picked.removeLast();
        Feel.buzz(Buzz.tick);
      } else {
        _trace(pos);
      }
    });
    _stream();
  }

  /// Sends the word spelled so far. Words land only when sent (a tap on
  /// the word, or lifting the finger after a trace), so HOME never lands
  /// on the way to HOMES and TEAR never swallows TEARS.
  void _submit() {
    final link = _link;
    if (_over || _picked.isEmpty) return;
    if (!_canPlay) {
      Feel.buzz(Buzz.error);
      return;
    }
    final word = _currentWord;
    final isTarget = _puzzle.words.any((w) => w.$1 == word);
    String? landed;
    var sound = Sfx.error;
    setState(() {
      _picked.clear();
      _finger = null;
      if (isTarget && !_found.containsKey(word)) {
        _found[word] = _player;
        landed = '${gamePlayerName(_player)} found $word.';
        _recent.add(landed!);
        _last = landed;
        _feedback = link == null ? landed : null;
        sound = Sfx.chime;
        if (_left == 0) {
          _over = true;
          _recent.add('Crossword complete together.');
        } else {
          _player = 1 - _player;
        }
      } else if (_puzzle.bonus.contains(word) &&
          !_bonusFound.containsKey(word)) {
        _bonusFound[word] = _player;
        _feedback = 'Bonus word $word. It does not end your turn.';
        _recent.add('${gamePlayerName(_player)} found the bonus word $word.');
        sound = Sfx.coin;
      } else if (_found.containsKey(word) || _bonusFound.containsKey(word)) {
        _feedback = '$word is already found.';
        sound = Sfx.miss;
      } else {
        _feedback = '$word is not on this crossword.';
      }
    });
    Feel.play(sound, buzzAs: sound == Sfx.miss ? Buzz.error : null);
    if (landed == null) {
      // A bonus word does not end the turn, but it still belongs to the
      // shared board: save it so a phone that reconnects has it.
      if (link != null && sound == Sfx.coin) {
        unawaited(link.saveState(_wire()));
      }
      _stream();
      return;
    }
    _live.cancel();
    if (link == null) return;
    if (_over) {
      // Co-op: a finished crossword is solved together, with no winner.
      unawaited(link.finish('draw', _wire()));
    } else {
      unawaited(link.move(landed!, _wire()));
    }
  }

  String get _bannerText {
    if (_over) {
      return _resigned
          ? 'Crossword left with $_left '
                '${_left == 1 ? 'word' : 'words'} unfound.'
          : 'Crossword complete. '
                '${_wordsFor(0)} to ${_wordsFor(1)}, '
                '${_bonusFound.length} bonus.';
    }
    if (_feedback != null) return _feedback!;
    final last = _last == null ? '' : '$_last ';
    final toFind = '$_left to find.';
    return _player == 0
        ? '${last}Your word. $toFind'
        : '$last${gamePlayerName(1)} has the wheel. $toFind';
  }

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Word Connect',
      subtitle: 'Co-op. One wheel, one crossword, two brains.',
      howToPlay:
          'Trace a word on the wheel and lift your finger to send it, or '
          'tap the letters one by one and then tap the word. Found words '
          'fill the crossword in the colour of whoever found them, and '
          'the turn passes. Bonus words count too and keep your turn. '
          'Clear the whole crossword together.',
      recentTurns: _link?.recent ?? _recent,
      scores: [
        ('${gamePlayerName(0)} words', '${_wordsFor(0)}'),
        ('${gamePlayerName(1)} words', '${_wordsFor(1)}'),
        ('Left', '$_left'),
      ],
      bannerPlayer: _player,
      bannerText: _bannerText,
      gameOver: _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: _playAgain,
      // The menu no longer offers a pass: turns hand over with each word.
      onPassTurn: () => '',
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
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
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
          onTap: _canPlay
              ? () {
                  Feel.play(Sfx.swap);
                  setState(_resetWheel);
                  _stream();
                }
              : null,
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
                  word.isEmpty
                      ? _canPlay
                            ? 'Trace or tap letters'
                            : ''
                      : word,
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
          onTap: _canPlay && _picked.isNotEmpty
              ? () {
                  Feel.play(Sfx.back);
                  setState(_picked.clear);
                  _stream();
                }
              : null,
          primary: false,
        ),
      ],
    );
  }

  double get _letterSize => math.min(
    46.0,
    2 * math.pi * (_wheelSize / 2 - 14) / (_wheel.length * 1.15),
  );

  Offset _letterCentre(int pos) {
    const half = _wheelSize / 2;
    final r = half - _letterSize / 2 - 10;
    final a = -math.pi / 2 + pos * 2 * math.pi / _wheel.length;
    return Offset(half + r * math.cos(a), half + r * math.sin(a));
  }

  /// The wheel letter under [local], with a little slack so a quick trace
  /// does not skip one.
  int? _letterAt(Offset local) {
    for (var pos = 0; pos < _wheel.length; pos++) {
      if ((local - _letterCentre(pos)).distance <= _letterSize * 0.62) {
        return pos;
      }
    }
    return null;
  }

  void _traceStart(Offset local) {
    if (!_canPlay) {
      if (!_over) Feel.buzz(Buzz.error);
      return;
    }
    setState(() {
      _picked.clear();
      _feedback = null;
      _finger = local;
      final pos = _letterAt(local);
      if (pos != null) _trace(pos);
    });
    _stream();
  }

  void _traceMove(Offset local) {
    if (_finger == null) return;
    final pos = _letterAt(local);
    var changed = false;
    setState(() {
      _finger = local;
      if (pos != null) changed = _trace(pos);
    });
    if (changed) _stream();
  }

  void _traceEnd() {
    if (_finger == null) return;
    if (_picked.length >= 2) {
      _submit();
      return;
    }
    setState(() {
      _finger = null;
      _picked.clear();
    });
    _stream();
  }

  Widget _wheelWidget(BuildContext context) {
    final colors = context.theme.colors;
    final count = _wheel.length;
    // Bigger crosswords take the room: the wheel's tiles shrink with the
    // letter count, so a longer wheel never overlaps itself.
    final letterSize = _letterSize;
    final pathColor = gamePlayerColor(context, _player);
    return Center(
      child: GestureDetector(
        onPanStart: (d) => _traceStart(d.localPosition),
        onPanUpdate: (d) => _traceMove(d.localPosition),
        onPanEnd: (_) => _traceEnd(),
        onPanCancel: _traceEnd,
        onTapUp: (d) {
          final pos = _letterAt(d.localPosition);
          if (pos != null) _tapLetter(pos);
        },
        child: SizedBox(
          width: _wheelSize,
          height: _wheelSize,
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
              Positioned.fill(
                child: CustomPaint(
                  painter: _PathPainter(
                    points: [for (final pos in _picked) _letterCentre(pos)],
                    finger: _finger,
                    color: pathColor,
                  ),
                ),
              ),
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${_bonusFound.length}',
                      style: Nest.display(
                        20,
                        24,
                        FontWeight.w800,
                        color: colors.mutedForeground,
                      ),
                    ),
                    Text(
                      'bonus',
                      style: Nest.ui(
                        12,
                        15,
                        FontWeight.w600,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              for (var pos = 0; pos < count; pos++)
                Positioned(
                  left: _letterCentre(pos).dx - letterSize / 2,
                  top: _letterCentre(pos).dy - letterSize / 2,
                  child: Semantics(
                    button: true,
                    label: 'Letter ${_puzzle.letters[_wheel[pos]]}',
                    onTap: () => _tapLetter(pos),
                    child: Container(
                      width: letterSize,
                      height: letterSize,
                      decoration: BoxDecoration(
                        color: _picked.contains(pos)
                            ? pathColor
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
            ],
          ),
        ),
      ),
    );
  }
}

/// The traced path: a line through the picked letters and on to the
/// finger while it is still down.
class _PathPainter extends CustomPainter {
  final List<Offset> points;
  final Offset? finger;
  final Color color;
  const _PathPainter({
    required this.points,
    required this.finger,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    final tip = finger;
    if (tip != null) path.lineTo(tip.dx, tip.dy);
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: 0.7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_PathPainter old) =>
      old.points.length != points.length ||
      old.finger != finger ||
      old.color != color ||
      !Iterable.generate(points.length)
          .every((i) => old.points[i] == points[i]);
}
