/// Charades, co-op draw and guess.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../live.dart';
import '../feel.dart';
import '../format.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

class CharadesPage extends StatefulWidget {
  const CharadesPage({super.key, this.link});

  /// Non-null once the partner is invited.
  final GameLink? link;

  @override
  State<CharadesPage> createState() => _CharadesState();
}

/// What the sounds follow: enough of the round to tell what just changed,
/// on whichever phone the change arrived.
typedef _Cue = ({
  int phase,
  bool peeked,
  int seconds,
  int recent,
  bool right,
  bool timedOut,
});

class _CharadesState extends State<CharadesPage> {
  static const _roundSeconds = 60;
  static const _kind = 'charades';
  // A state message carries the move log; the newest lines are enough,
  // and they keep the message far under the socket's 16 KB frame.
  static const _recentSent = 30;
  // Bounds on a partner's drawing, read as data.
  static const _maxStrokes = 400;
  static const _maxPoints = 2000;
  static const _seedPrompts = <(String, String)>[
    ('house', 'somewhere you both want to live'),
    ('bicycle', 'two wheels, no engine'),
    ('rain', 'look up and it finds you'),
    ('birthday cake', 'candles, then a wish'),
    ('fishing', 'patience by the water'),
    ('dancing', 'music you can see'),
    ('airplane', 'it crosses the distance'),
    ('garden', 'things grow here slowly'),
    ('snowman', 'built in winter, gone by spring'),
    ('cooking soup', 'a big pot and a long spoon'),
    ('reading', 'a quiet trip without moving'),
    ('swimming', 'the pool, the sea, the splash'),
    ('tent', 'a house you carry'),
    ('train', 'it runs on two long lines'),
    ('sleeping cat', 'curled up, dreaming'),
    ('baking bread', 'flour, heat, patience'),
    ('kite', 'it flies but stays on a string'),
    ('lighthouse', 'it warns the ships at night'),
    ('picnic', 'a blanket and food outside'),
    ('brushing teeth', 'twice a day, minty'),
    ('umbrella', 'it opens when the sky does'),
    ('camera', 'it keeps the moment'),
    ('bridge', 'it joins two sides'),
    ('moon', 'it watches the night shift'),
  ];

  GameLink? _link;
  // The deck: the seed prompts plus any the house has written since.
  // Both phones read them in the server's order, so a deck index means
  // the same prompt on each.
  List<(String, String)> _words = List.of(_seedPrompts);
  bool _canGenerate = false;
  bool _writingWords = false;
  StreamSubscription<LiveChange>? _wordsLive;
  // Points waiting to go out with the next stroke message, so a line keeps
  // every point while the socket stays under its per-minute budget.
  final List<Offset> _pendingStroke = [];
  DateTime _lastStrokeSend = DateTime(0);
  // Bumped whenever strokes are thrown away, so a guest clears its canvas
  // on a new round instead of carrying the old drawing over.
  int _strokeEpoch = 0;
  // The host re-sends state on a clock as well as on every change, so a
  // partner who opens the game late still catches up without waiting for
  // the next button press.
  Timer? _hostClock;
  final _random = math.Random();
  final _guessController = TextEditingController();
  // Phase: 0 peek at the prompt, 1 drawing, 2 round revealed.
  int _phase = 0;
  bool _peeked = false;
  int _drawer = 1; // partner draws first
  int _starter = 1;
  List<int> _deck = [];
  int _deckIndex = 0;
  int _seconds = _roundSeconds;
  int _streak = 0;
  int _score = 0;
  bool _over = false;
  bool _guessedRight = false;
  bool _timedOut = false;
  String? _feedback;
  Timer? _timer;
  // Strokes in normalised 0..1 canvas coordinates so resizes keep the art.
  final List<List<Offset>> _strokes = [];
  // A seat (0 the host, 1 the guest) for a pen in that person's colour,
  // or 2 for ink.
  final List<int> _strokeTones = [];
  int _tone = 1;
  final List<String> _recent = [];
  _Cue? _lastCue;

  int get _guesser => 1 - _drawer;
  (String, String) get _prompt {
    if (_deck.isEmpty || _words.isEmpty) _shuffleDeck();
    return _words[_deck[_deckIndex % _words.length]];
  }

  bool get _linked => _link != null;

  /// This phone's seat: 0 is the host. With no partner yet the one seat
  /// plays both roles, so it reads as the drawer and shows both screens.
  int get _seat => _link?.isHost == true ? 0 : 1;

  /// The seat this phone draws in its own colour (cobalt).
  int get _me => _linked ? _seat : 0;

  /// A seat as this phone sees it: 0 is "you", 1 the partner.
  int _rel(int seat) => seat == _me ? 0 : 1;

  bool get _iAmDrawer => !_linked || _drawer == _seat;

  /// Only the drawer puts strokes down; only the guesser types guesses.
  /// With no partner yet the one screen gets both.
  bool get _iGuess => !_linked || !_iAmDrawer;

  String _name(int seat) => gamePlayerName(_rel(seat));

  Color _seatColor(BuildContext context, int seat) =>
      gamePlayerColor(context, _rel(seat));

  @override
  void initState() {
    super.initState();
    _link = widget.link;
    _shuffleDeck();
    _lastCue = _cueNow;
    _bind();
    unawaited(_loadWords());
    _wordsLive = Live.watch({'charades'}, (_) => _loadWords());
  }

  Future<void> _loadWords() async {
    if (!api.configured || !Couple.paired) return;
    try {
      final set = await api.charadesWords();
      if (!mounted || set.words.isEmpty) return;
      setState(() {
        _words = [for (final w in set.words) (w.prompt, w.hint)];
        _canGenerate = set.canGenerate;
      });
      // A deck the host made with newer prompts only means the same
      // thing once this phone has those prompts too.
      final link = _link;
      if (link != null && !link.isHost) {
        await link.sync();
        if (mounted) _adopt(link.state, restore: true);
      }
    } catch (_) {
      // The seed prompts are already in memory.
    }
  }

  Future<void> _writeWords() async {
    if (_writingWords) return;
    setState(() => _writingWords = true);
    Feel.play(Sfx.tap);
    try {
      final set = await api.charadesMore();
      if (!mounted) return;
      setState(() {
        _words = [for (final w in set.words) (w.prompt, w.hint)];
        _canGenerate = set.canGenerate;
        if (_phase == 0 && _deckIndex == 0) _shuffleDeck();
      });
      Feel.play(Sfx.chime);
      showToast(context, 'New prompts joined the deck.');
    } on ApiException catch (e) {
      Feel.play(Sfx.error);
      if (mounted) {
        showToast(
          context,
          e.code == 'too_many'
              ? 'That is plenty of new prompts for today.'
              : 'Could not write prompts just now. Try again in a minute.',
        );
      }
    } finally {
      if (mounted) setState(() => _writingWords = false);
    }
  }

  void _bind() {
    final link = _link;
    if (link == null) return;
    link.onLive = _onLive;
    link.addListener(_onLink);
    // Both seats start from the board the host invited with, so a guest
    // has the deck at once and a host reopening the game has one too.
    _adopt(link.state, restore: true);
    _tone = _drawer;
    _lastCue = _cueNow;
    _syncHostClock();
    if (!link.isHost) unawaited(link.sync());
  }

  /// The server's side of the game: a resignation from either phone ends
  /// it here as well.
  void _onLink() {
    if (!mounted) return;
    final link = _link;
    setState(() {
      if (link != null && link.over && !_over) {
        _over = true;
        _timer?.cancel();
      }
    });
    if (link != null && link.over) _hostClock?.cancel();
  }

  void _syncHostClock() {
    _hostClock?.cancel();
    _hostClock = null;
    if (_linked && _link!.isHost) {
      _hostClock = Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (mounted) _broadcast();
      });
    }
  }

  @override
  void didUpdateWidget(CharadesPage old) {
    super.didUpdateWidget(old);
    if (old.link != widget.link) {
      _link?.onLive = null;
      _link?.removeListener(_onLink);
      _link = widget.link;
      _bind();
    }
  }

  @override
  void dispose() {
    _wordsLive?.cancel();
    _link?.onLive = null;
    _link?.removeListener(_onLink);
    _hostClock?.cancel();
    _timer?.cancel();
    _guessController.dispose();
    super.dispose();
  }

  void _shuffleDeck() {
    _deck = List.generate(_words.length, (i) => i)..shuffle(_random);
    _deckIndex = 0;
  }

  // ---- the live protocol ----
  // The host owns the deck, the clock and the score; a guest sends only
  // strokes, guesses and commands. Strokes get their own message so a
  // drawing never has to fit inside one socket frame (16 KB ceiling).

  /// The whole board as one map: the seed a hosted game starts from and
  /// the state the partner mirrors.
  Map<String, dynamic> _wire() => {
    'phase': _phase,
    'peeked': _peeked,
    'drawer': _drawer,
    'deck': _deck,
    'deckIndex': _deckIndex,
    'seconds': _seconds,
    'score': _score,
    'streak': _streak,
    'over': _over,
    'guessedRight': _guessedRight,
    'timedOut': _timedOut,
    'feedback': _feedback,
    'recent': _recent.length <= _recentSent
        ? _recent
        : _recent.sublist(_recent.length - _recentSent),
    'strokeEpoch': _strokeEpoch,
    // The drawing as it stands, capped so the state stays well under the
    // server's limit. The live strokes keep both canvases in step; this
    // is what a host who left and came back needs to pick the round up.
    'savedStrokes': [
      for (var i = math.max(0, _strokes.length - 18); i < _strokes.length; i++)
        {
          'p': [
            for (final o in _strokes[i].skip(
              math.max(0, _strokes[i].length - 110),
            ))
              [
                double.parse(o.dx.toStringAsFixed(3)),
                double.parse(o.dy.toStringAsFixed(3)),
              ],
          ],
          't': i < _strokeTones.length ? _strokeTones[i] : 2,
        },
    ],
  };

  /// Takes the host's board. Read as data: a field of the wrong type or
  /// out of range keeps what this phone had.
  void _adopt(Map<String, dynamic> m, {bool restore = false}) {
    int whole(String key, int was, int most) {
      final v = m[key];
      return v is num ? v.toInt().clamp(0, most) : was;
    }

    bool flag(String key, bool was) {
      final v = m[key];
      return v is bool ? v : was;
    }

    final deck = m['deck'];
    if (deck is List &&
        deck.isNotEmpty &&
        deck.length <= _words.length &&
        deck.every((v) => v is int && v >= 0 && v < _words.length)) {
      _deck = deck.cast<int>().toList();
    }
    _phase = whole('phase', _phase, 2);
    _peeked = flag('peeked', _peeked);
    _drawer = whole('drawer', _drawer, 1);
    // A new drawer starts in their own colour; ink stays ink.
    if (_tone != 2) _tone = _drawer;
    _deckIndex = whole('deckIndex', _deckIndex, 1 << 20);
    _seconds = whole('seconds', _seconds, _roundSeconds);
    _score = whole('score', _score, 1 << 30);
    _streak = whole('streak', _streak, 1 << 20);
    _over = flag('over', _over);
    _guessedRight = flag('guessedRight', _guessedRight);
    _timedOut = flag('timedOut', _timedOut);
    final feedback = m['feedback'];
    _feedback = feedback is String && feedback.length <= 160 ? feedback : null;
    final recent = m['recent'];
    if (recent is List) {
      _recent
        ..clear()
        ..addAll(recent.whereType<String>().take(_recentSent));
    }
    final epoch = m['strokeEpoch'];
    if (epoch is int && epoch != _strokeEpoch) {
      _strokeEpoch = epoch;
      _strokes.clear();
      _strokeTones.clear();
    }
    // The live stream is the drawing while both phones are here; the
    // saved strokes are what a returning host needs at startup.
    if (restore && m['savedStrokes'] is List) {
      final strokes = <List<Offset>>[];
      final tones = <int>[];
      for (final raw in (m['savedStrokes'] as List).take(18)) {
        if (raw is! Map) continue;
        final pts = _points(raw['p']);
        if (pts.isEmpty) continue;
        strokes.add(pts);
        final tone = raw['t'];
        tones.add(tone is int && tone >= 0 && tone <= 2 ? tone : 2);
      }
      _strokes
        ..clear()
        ..addAll(strokes);
      _strokeTones
        ..clear()
        ..addAll(tones);
    }
  }

  String? _lastSaved;
  bool _saving = false;

  /// Saves the host's board so a host who leaves and comes back gets the
  /// same round, score and drawing, and a guest who opens the game reads
  /// the current round from the server instead of an empty board.
  Future<void> _persist() async {
    final link = _link;
    if (link == null || !link.isHost || !link.active || _saving) return;
    final state = _wire();
    final fingerprint = jsonEncode(state);
    if (fingerprint == _lastSaved) return;
    _lastSaved = fingerprint;
    _saving = true;
    final ok = await link.saveState(state);
    _saving = false;
    if (!ok) _lastSaved = null; // the next broadcast tries again
  }

  /// Host: mirrors the scalar state the partner renders from.
  void _broadcast() {
    _cue();
    if (!_linked || !_link!.isHost || _link!.over) return;
    unawaited(_persist());
    _link!.sendLive({'k': 'state', ..._wire()});
  }

  /// Runs [run] here, or asks the host to run it. The clock, deck and
  /// score only ever move on the host.
  void _command(String name, void Function() run) {
    if (!_linked) {
      run();
      _cue();
      return;
    }
    if (_link!.isHost) {
      run();
      _broadcast();
    } else {
      _link!.sendLive({'k': 'cmd', 'name': name});
    }
  }

  _Cue get _cueNow => (
    phase: _phase,
    peeked: _peeked,
    seconds: _seconds,
    recent: _recent.length,
    right: _guessedRight,
    timedOut: _timedOut,
  );

  /// Plays what just changed in the round, the same on both phones: the
  /// host calls it after every change it makes, a guest after every state
  /// message. A call that finds nothing new is silent.
  void _cue() {
    final now = _cueNow;
    final was = _lastCue;
    _lastCue = now;
    if (was == null || now == was) return;
    if (was.phase == 0 && now.phase == 1) {
      Feel.play(Sfx.whoosh);
    } else if (was.phase == 1 && now.phase == 2) {
      Feel.play(
        now.right
            ? Sfx.chime
            : now.timedOut
            ? Sfx.thud
            : Sfx.swap,
      );
    } else if (was.phase == 2 && now.phase == 0) {
      Feel.play(Sfx.flip, haptic: false);
    } else if (now.phase == 0 && now.peeked && !was.peeked && _iAmDrawer) {
      Feel.play(Sfx.flip);
    } else if (now.phase == 1 && now.recent > was.recent) {
      // Only a wrong guess adds a line mid-round.
      Feel.play(Sfx.miss, buzzAs: _iGuess ? Buzz.error : null);
    } else if (now.phase == 1 &&
        now.seconds < was.seconds &&
        now.seconds > 0 &&
        now.seconds <= 5) {
      Feel.play(Sfx.tick, haptic: false);
    }
  }

  /// A drawn point as sent, clamped to the canvas, or null when it is not
  /// a point at all.
  static Offset? _point(Object? p) {
    if (p is! List || p.length < 2 || p[0] is! num || p[1] is! num) {
      return null;
    }
    return Offset(
      (p[0] as num).toDouble().clamp(0, 1),
      (p[1] as num).toDouble().clamp(0, 1),
    );
  }

  static List<Offset> _points(Object? raw) => [
    for (final p in (raw is List ? raw : const []).take(_maxPoints)) ?_point(p),
  ];

  void _onLive(Map<String, dynamic> msg) {
    if (!mounted) return;
    switch (msg['k']) {
      case 'state':
        // Only the host's state is the board; a guest never sends one.
        if (_link!.isHost) return;
        setState(() => _adopt(msg));
        _cue();
      case 'stroke':
        if (_strokes.length >= _maxStrokes) return;
        final pts = _points(msg['pts']);
        final tone = msg['tone'];
        if (pts.isEmpty) return;
        setState(() {
          _strokes.add(pts);
          _strokeTones.add(tone is int && tone >= 0 && tone <= 2 ? tone : 2);
        });
      case 'stroke_pts':
        if (_strokes.isEmpty) return;
        final pts = _points(msg['pts']);
        if (_strokes.last.length + pts.length > _maxPoints * 4) return;
        setState(() => _strokes.last.addAll(pts));
      case 'undo':
        setState(_undoStroke);
      case 'guess':
        final text = msg['text'];
        if (_link!.isHost && text is String && text.length <= 60) {
          _judge(text);
        }
      case 'cmd':
        final name = msg['name'];
        if (_link!.isHost && name is String) _hostCommand(name);
    }
  }

  /// The host answering a guest's request. Guests never advance the round.
  void _hostCommand(String name) {
    switch (name) {
      case 'peek':
        setState(() => _peeked = true);
      case 'start':
        _startDrawing();
      case 'next':
        _nextRound();
      case 'skip':
        setState(() => _endRound(right: false));
      case 'resign':
        _resign();
    }
    _broadcast();
  }

  void _undoStroke() {
    if (_strokes.isNotEmpty) _strokes.removeLast();
    if (_strokeTones.isNotEmpty) _strokeTones.removeLast();
  }

  /// Takes back the last line on both canvases: the drawer's own at once,
  /// and the partner's by message, whichever seat is drawing.
  void _undo() {
    if (_strokes.isEmpty) return;
    Feel.play(Sfx.back);
    setState(_undoStroke);
    if (_linked) _link!.sendLive({'k': 'undo'});
  }

  void _freshGame() {
    _score = 0;
    _streak = 0;
    _over = false;
    _phase = 0;
    _peeked = false;
    _drawer = _starter;
    _tone = _drawer;
    _strokeEpoch++;
    _strokes.clear();
    _strokeTones.clear();
    _guessController.clear();
    _seconds = _roundSeconds;
    _feedback = null;
    _guessedRight = false;
    _timedOut = false;
    _recent.clear();
    _shuffleDeck();
  }

  /// Hosts a fresh game and invites the partner as the board opens.
  Future<void> _startLinked() async {
    if (_link != null) return;
    _timer?.cancel();
    setState(() {
      _freshGame();
      _recent.add('${_name(_drawer)} draws first.');
    });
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
      _broadcast();
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message);
    }
  }

  /// A finished game's Play again is a fresh invite, so the partner
  /// accepts it from Games; this board leaves rather than sit on a dead
  /// one.
  Future<void> _rematch() async {
    final link = _link;
    if (link == null) return;
    _starter = 1 - _drawer;
    _freshGame();
    try {
      await link.rematch(_wire());
      if (mounted) Navigator.of(context).maybePop();
    } on ApiException catch (e) {
      if (mounted) showToast(context, e.message);
    }
  }

  void _resign() {
    _timer?.cancel();
    setState(() {
      _over = true;
      _recent.add('Game left at ${formatNumber(_score)}.');
    });
    // The server records it so the partner's list stops offering the game.
    if (_linked && _link!.active) unawaited(_link!.resign());
  }

  void _startDrawing() {
    setState(() {
      _phase = 1;
      _seconds = _roundSeconds;
      _feedback = null;
    });
    _timer?.cancel();
    // Only the seat that owns the clock ticks it; a guest takes _seconds
    // from the host's state messages.
    if (_linked && !_link!.isHost) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _phase != 1) return;
      setState(() {
        _seconds--;
        if (_seconds <= 0) _endRound(right: false, timedOut: true);
      });
      _linked ? _broadcast() : _cue();
    });
  }

  void _endRound({required bool right, bool timedOut = false}) {
    _timer?.cancel();
    _phase = 2;
    _guessedRight = right;
    _timedOut = timedOut;
    if (right) {
      final points = 100 + _seconds * 10;
      _score += points;
      _streak++;
      _recent.add(
        '${_name(_guesser)} guessed "${_prompt.$1}" '
        'with ${_seconds}s left, +$points.',
      );
    } else {
      _streak = 0;
      _recent.add(
        timedOut
            ? 'Time ran out. It was "${_prompt.$1}".'
            : 'Skipped. It was "${_prompt.$1}".',
      );
    }
  }

  void _nextRound() {
    setState(() {
      _drawer = 1 - _drawer;
      _deckIndex++;
      _strokeEpoch++;
      if (_deckIndex >= _deck.length) _shuffleDeck();
      _phase = 0;
      _peeked = false;
      _tone = _drawer;
      _strokes.clear();
      _strokeTones.clear();
      _guessController.clear();
      _seconds = _roundSeconds;
      _feedback = null;
      _guessedRight = false;
      _timedOut = false;
    });
  }

  /// A guess and the prompt compared loosely: case, punctuation, a leading
  /// "a", "an" or "the" and a plural s do not make a right answer wrong.
  static String _loose(String text) {
    var words = text
        .toLowerCase()
        .replaceAll(RegExp('[^a-z ]'), ' ')
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isNotEmpty && const {'a', 'an', 'the'}.contains(words.first)) {
      words = words.sublist(1);
    }
    return [
      for (final w in words)
        w.length > 3 && w.endsWith('s') && !w.endsWith('ss')
            ? w.substring(0, w.length - 1)
            : w,
    ].join(' ');
  }

  /// The host is the only judge: it is the seat that holds the prompt.
  void _judge(String guess) {
    if (_phase != 1) return;
    final shown = guess.trim().toLowerCase();
    if (shown.isEmpty) return;
    setState(() {
      if (_loose(shown) == _loose(_prompt.$1)) {
        _endRound(right: true);
      } else {
        _feedback = '"$shown" is not it. Keep going.';
        _recent.add('${_name(_guesser)} guessed "$shown". No.');
        _guessController.clear();
      }
    });
    _linked ? _broadcast() : _cue();
  }

  void _submitGuess() {
    if (_phase != 1) return;
    final guess = _guessController.text.trim().toLowerCase();
    if (guess.isEmpty) return;
    Feel.play(Sfx.send);
    if (!_linked) {
      _judge(guess);
      return;
    }
    _guessController.clear();
    if (_link!.isHost) {
      _judge(guess);
    } else {
      _link!.sendLive({'k': 'guess', 'text': guess});
    }
  }

  void _playAgain() {
    if (_linked && (_link!.over || _over)) {
      unawaited(_rematch());
      return;
    }
    _timer?.cancel();
    setState(() {
      _starter = 1 - _starter;
      _freshGame();
      _recent.add('New game. ${_name(_drawer)} draws first.');
    });
  }

  String get _timeLabel => formatClock(_seconds);

  String get _bannerText {
    if (_over) return 'Game left at ${formatNumber(_score)}. Streak $_streak.';
    if (_linked && !(_link!.isHost) && !Live.partnerOnline.value) {
      return '${_name(0)} is away. The round picks up when they are back.';
    }
    return switch (_phase) {
      0 =>
        !_iAmDrawer
            ? '${_name(_drawer)} is looking at the prompt.'
            : _peeked
            ? 'Got it? Start drawing when you are ready.'
            : 'Your turn to draw. Look at the prompt when you are ready.',
      1 =>
        _feedback ??
            (_iGuess
                ? 'Your guess. ${_name(_drawer)} is drawing.'
                : 'You are drawing. ${_name(_guesser)} is guessing.'),
      _ =>
        _guessedRight
            ? 'Got it. It was "${_prompt.$1}".'
            : _timedOut
            ? 'Time. It was "${_prompt.$1}".'
            : 'Skipped. It was "${_prompt.$1}".',
    };
  }

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Charades',
      subtitle: _phase == 1
          ? '${_name(_drawer)} draws. '
                '${_name(_guesser)} guesses. 60 seconds.'
          : 'Co-op. One draws, the other guesses. 60 seconds a round.',
      howToPlay:
          'The drawer looks at the prompt, then draws it while the '
          'guesser watches the drawing appear and types guesses. Only the '
          'drawer ever sees the prompt. No letters, no numbers. A right '
          'guess scores 100 plus 10 for every second left, and builds '
          'your streak. Roles swap every round.',
      recentTurns: _recent,
      scores: [
        ('Time', _timeLabel),
        ('Streak', '$_streak'),
        ('Score', formatNumber(_score)),
      ],
      bannerPlayer: _phase == 0 ? _drawer : _guesser,
      bannerText: _bannerText,
      gameOver: _over,
      onPlayAgain: _playAgain,
      link: _link,
      absoluteSeats: true,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      // The menu no longer offers a pass: Skip ends a round instead.
      onPassTurn: () => '',
      onResign: () {
        if (_over) return 'The game is already finished.';
        _resign();
        if (_linked) {
          // The host stops its clock too, and tells the board it is over.
          _link!.isHost
              ? _broadcast()
              : _link!.sendLive({'k': 'cmd', 'name': 'resign'});
        }
        return 'Game left at ${formatNumber(_score)}.';
      },
      board: _phase == 0 && !_over
          ? (_iAmDrawer ? _peekBoard(context) : _waitBoard(context))
          : _drawingBoard(context),
    );
  }

  Widget _avatar(BuildContext context, int seat) => Center(
    child: Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        color: _seatColor(context, seat),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        initialOf(_name(seat)),
        style: Nest.ui(
          26,
          30,
          FontWeight.w800,
          color: gameOnPlayerColor(_rel(seat)),
        ),
      ),
    ),
  );

  Widget _peekBoard(BuildContext context) {
    final colors = context.theme.colors;
    return gamePanel(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _avatar(context, _drawer),
          const SizedBox(height: 20),
          Text(
            _peeked ? _prompt.$1 : 'Your prompt is ready',
            textAlign: TextAlign.center,
            style: Nest.display(
              _peeked ? 40 : 28,
              _peeked ? 44 : 34,
              FontWeight.w800,
              color: colors.foreground,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _peeked
                ? 'Hint for ${_name(_guesser)}: ${_prompt.$2}'
                : 'Only you will see it. The clock starts when you start '
                      'drawing.',
            textAlign: TextAlign.center,
            style: Nest.ui(
              15,
              21,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 28),
          GameButton(
            label: _peeked ? 'Start drawing' : 'Show me the prompt',
            onTap: () {
              if (_peeked) {
                _command('start', _startDrawing);
              } else {
                _command('peek', () => setState(() => _peeked = true));
              }
            },
          ),
          if (_canGenerate) ...[
            const SizedBox(height: 12),
            GestureDetector(
              onTap: _writingWords ? null : _writeWords,
              child: Text(
                _writingWords ? 'Writing prompts…' : 'Write new prompts',
                textAlign: TextAlign.center,
                style: Nest.ui(
                  14,
                  18,
                  FontWeight.w600,
                  color: colors.mutedForeground,
                ),
              ),
            ),
          ],
        ],
      ),
      bordered: true,
    );
  }

  /// Sends the points held since the last message. Throttled to about
  /// seven a second, which keeps the partner's canvas live without
  /// spending the socket's per-minute budget.
  void _flushStroke() {
    if (!_linked || _pendingStroke.isEmpty) return;
    _link!.sendLive({
      'k': 'stroke_pts',
      'pts': [
        for (final o in _pendingStroke) [o.dx, o.dy],
      ],
    });
    _pendingStroke.clear();
    _lastStrokeSend = DateTime.now();
  }

  /// The guessing seat has nothing to do until the drawer starts, and it
  /// must never be shown the prompt.
  Widget _waitBoard(BuildContext context) {
    final colors = context.theme.colors;
    return gamePanel(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _avatar(context, _drawer),
          const SizedBox(height: 20),
          Text(
            '${_name(_drawer)} is picking a prompt',
            textAlign: TextAlign.center,
            style: Nest.display(
              28,
              34,
              FontWeight.w800,
              color: colors.foreground,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'The drawing appears here as it is drawn.',
            textAlign: TextAlign.center,
            style: Nest.ui(
              15,
              21,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
        ],
      ),
      bordered: true,
    );
  }

  Widget _drawingBoard(BuildContext context) {
    final colors = context.theme.colors;
    final drawing = _phase == 1 && !_over && _iAmDrawer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: gamePanel(
            context,
            Stack(
              children: [
                Positioned.fill(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      Offset norm(Offset local) => Offset(
                        (local.dx / constraints.maxWidth).clamp(0, 1),
                        (local.dy / constraints.maxHeight).clamp(0, 1),
                      );
                      return GestureDetector(
                        onPanStart: drawing
                            ? (details) {
                                final pt = norm(details.localPosition);
                                setState(() {
                                  _strokes.add([pt]);
                                  _strokeTones.add(_tone);
                                });
                                if (!_linked) return;
                                _pendingStroke.clear();
                                _lastStrokeSend = DateTime.now();
                                _link!.sendLive({
                                  'k': 'stroke',
                                  'pts': [
                                    [pt.dx, pt.dy],
                                  ],
                                  'tone': _tone,
                                });
                              }
                            : null,
                        onPanUpdate: drawing
                            ? (details) {
                                if (_strokes.isEmpty) return;
                                final pt = norm(details.localPosition);
                                setState(() => _strokes.last.add(pt));
                                if (!_linked) return;
                                _pendingStroke.add(pt);
                                if (DateTime.now()
                                        .difference(_lastStrokeSend)
                                        .inMilliseconds >=
                                    150) {
                                  _flushStroke();
                                }
                              }
                            : null,
                        onPanEnd: drawing ? (_) => _flushStroke() : null,
                        child: CustomPaint(
                          size: Size.infinite,
                          painter: _SketchPainter(
                            strokes: _strokes,
                            tones: _strokeTones,
                            me: _me,
                            cobalt: Nest.partnerA(context),
                            tangerine: Nest.partnerB(context),
                            ink: colors.foreground,
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  child: Text(
                    _over
                        ? 'The last drawing'
                        : _iAmDrawer && _linked
                        ? 'Your drawing'
                        : '${_name(_drawer)} is drawing',
                    style: Nest.ui(
                      13,
                      17,
                      FontWeight.w700,
                      color: colors.mutedForeground,
                    ),
                  ),
                ),
              ],
            ),
            bordered: true,
          ),
        ),
        const SizedBox(height: 16),
        if (_phase == 1 && !_over) ...[
          if (_iGuess) ...[
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _guessController,
                    autocorrect: false,
                    textCapitalization: TextCapitalization.none,
                    textInputAction: TextInputAction.done,
                    inputFormatters: [LengthLimitingTextInputFormatter(40)],
                    onSubmitted: (_) => _submitGuess(),
                    style: Nest.ui(
                      17,
                      22,
                      FontWeight.w600,
                      color: colors.foreground,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Your guess…',
                      filled: true,
                      fillColor: colors.muted,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 16,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                GameButton(label: 'Guess', onTap: _submitGuess),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Hint: ${_prompt.$2}',
              textAlign: TextAlign.center,
              style: Nest.ui(
                14,
                19,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
          ],
          if (_iAmDrawer) ...[
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Two pens: the drawer's own colour and ink. The partner's
                // colour belongs to the partner.
                for (final (i, tone) in [_drawer, 2].indexed) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Semantics(
                    button: true,
                    selected: _tone == tone,
                    label: tone == 2 ? 'Ink pen' : 'Your colour pen',
                    child: GestureDetector(
                      onTap: () {
                        if (_tone == tone) return;
                        Feel.play(Sfx.select);
                        setState(() => _tone = tone);
                      },
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: tone == 2
                              ? colors.foreground
                              : _seatColor(context, tone),
                          shape: BoxShape.circle,
                          border: _tone == tone
                              ? Border.all(color: colors.foreground, width: 3)
                              : Border.all(color: colors.border),
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 18),
                GameButton(label: 'Undo', onTap: _undo, primary: false),
                const SizedBox(width: 10),
                GameButton(
                  label: 'Skip',
                  onTap: () => _command('skip', () {
                    setState(() => _endRound(right: false));
                  }),
                  primary: false,
                ),
              ],
            ),
          ],
        ] else if (!_over)
          GameButton(
            label: _linked && _iGuess
                ? 'Next round, you draw'
                : 'Next round, ${_name(_guesser)} draws',
            onTap: () => _command('next', _nextRound),
          ),
      ],
    );
  }
}

class _SketchPainter extends CustomPainter {
  final List<List<Offset>> strokes;
  final List<int> tones;

  /// The seat this phone draws in cobalt; the other seat is tangerine.
  final int me;
  final Color cobalt;
  final Color tangerine;
  final Color ink;
  const _SketchPainter({
    required this.strokes,
    required this.tones,
    required this.me,
    required this.cobalt,
    required this.tangerine,
    required this.ink,
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < strokes.length && i < tones.length; i++) {
      final tone = tones[i];
      final paint = Paint()
        ..color = tone == 2
            ? ink
            : tone == me
            ? cobalt
            : tangerine
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final points = [
        for (final p in strokes[i])
          Offset(p.dx * size.width, p.dy * size.height),
      ];
      if (points.isEmpty) continue;
      if (points.length == 1) {
        canvas.drawCircle(points.first, 3, paint..style = PaintingStyle.fill);
      } else {
        final path = Path()..moveTo(points.first.dx, points.first.dy);
        for (final point in points.skip(1)) {
          path.lineTo(point.dx, point.dy);
        }
        canvas.drawPath(path, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_SketchPainter old) => true;
}
