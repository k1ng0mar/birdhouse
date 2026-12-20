/// Charades, co-op draw and guess.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../format.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

class CharadesPage extends StatefulWidget {
  const CharadesPage({super.key, this.link});

  /// Non-null when the board is played from two phones.
  final GameLink? link;

  @override
  State<CharadesPage> createState() => _CharadesState();
}

class _CharadesState extends State<CharadesPage> {
  static const _roundSeconds = 60;
  static const _kind = 'charades';
  // Universal prompts only: nothing that needs one side's references.
  static const _prompts = <(String, String)>[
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
  int _drawer = 1; // partner draws first, as on the approved board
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
  final List<int> _strokeTones = []; // 0 cobalt, 1 tangerine, 2 ink
  int _tone = 1;
  final List<String> _recent = [];

  int get _guesser => 1 - _drawer;
  (String, String) get _prompt => _prompts[_deck[_deckIndex % _deck.length]];

  bool get _linked => _link != null;

  /// This phone's seat: 0 is the host. Pass-and-play has one seat shared
  /// by both roles, so it reads as the drawer and shows both screens.
  int get _seat => _link?.isHost == true ? 0 : 1;

  bool get _iAmDrawer => !_linked || _drawer == _seat;

  /// Only the drawer puts strokes down; only the guesser types guesses.
  /// Pass-and-play is one screen for both, so it gets both.
  bool get _iGuess => !_linked || !_iAmDrawer;

  /// Player 0 is the host, so a guest's names are the other way round
  /// from the shared-screen game.
  String _name(int player) {
    if (!_linked) return gamePlayerName(player);
    final bottom = _link!.isHost ? Couple.selfName : Couple.partnerName;
    return player == 0
        ? bottom
        : (bottom == Couple.selfName ? Couple.partnerName : Couple.selfName);
  }

  @override
  void initState() {
    super.initState();
    _link = widget.link;
    if (_linked) {
      _link!.onLive = _onLive;
      _syncHostClock();
      // The host owns the deck, so an empty guest adopts it at once.
      if (!_link!.isHost) unawaited(_link!.sync());
    } else {
      _shuffleDeck();
    }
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
      _link = widget.link;
      _link?.onLive = _onLive;
      _syncHostClock();
    }
  }

  @override
  void dispose() {
    if (_link != null) _link!.onLive = null;
    _hostClock?.cancel();
    _timer?.cancel();
    _guessController.dispose();
    super.dispose();
  }

  void _shuffleDeck() {
    _deck = List.generate(_prompts.length, (i) => i)..shuffle(_random);
    _deckIndex = 0;
  }

  // ---- two-phone protocol ----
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
    'recent': _recent,
    'strokeEpoch': _strokeEpoch,
  };

  /// Host: mirrors the scalar state the partner renders from.
  void _broadcast() {
    if (!_linked || !_link!.isHost) return;
    _link!.sendLive({'k': 'state', ..._wire()});
  }

  /// Runs [run] here, or asks the host to run it. The clock, deck and
  /// score only ever move on the host.
  void _command(String name, void Function() run) {
    if (!_linked) {
      run();
      return;
    }
    if (_link!.isHost) {
      run();
      _broadcast();
    } else {
      _link!.sendLive({'k': 'cmd', 'name': name});
    }
  }

  void _onLive(Map<String, dynamic> msg) {
    if (!mounted) return;
    switch (msg['k']) {
      case 'state':
        setState(() {
          _phase = msg['phase'] as int;
          _peeked = msg['peeked'] as bool;
          _drawer = msg['drawer'] as int;
          _deck = (msg['deck'] as List).cast<int>();
          _deckIndex = msg['deckIndex'] as int;
          _seconds = msg['seconds'] as int;
          _score = msg['score'] as int;
          _streak = msg['streak'] as int;
          _over = msg['over'] as bool;
          _guessedRight = msg['guessedRight'] as bool;
          _timedOut = msg['timedOut'] as bool;
          _feedback = msg['feedback'] as String?;
          _recent
            ..clear()
            ..addAll((msg['recent'] as List).cast<String>());
          final epoch = msg['strokeEpoch'] as int;
          if (epoch != _strokeEpoch) {
            _strokeEpoch = epoch;
            _strokes.clear();
            _strokeTones.clear();
          }
        });
      case 'stroke':
        final pts = (msg['pts'] as List)
            .map((p) => Offset((p as List)[0] as double, p[1] as double))
            .toList();
        setState(() {
          _strokes.add(pts);
          _strokeTones.add(msg['tone'] as int);
        });
      case 'stroke_pts':
        if (_strokes.isEmpty) return;
        setState(() {
          for (final p in msg['pts'] as List) {
            _strokes.last.add(Offset((p as List)[0] as double, p[1] as double));
          }
        });
      case 'undo':
        setState(() {
          if (_strokes.isNotEmpty) _strokes.removeLast();
          if (_strokeTones.isNotEmpty) _strokeTones.removeLast();
        });
      case 'guess':
        if (_link!.isHost) _judge((msg['text'] as String).toLowerCase());
      case 'cmd':
        if (_link!.isHost) _hostCommand(msg['name'] as String);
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
        _endRound(right: false);
      case 'again':
        _playAgain();
      case 'undo':
        setState(() {
          if (_strokes.isNotEmpty) _strokes.removeLast();
          if (_strokeTones.isNotEmpty) _strokeTones.removeLast();
        });
      case 'pass':
        _passTurn();
      case 'resign':
        _resign();
    }
    _broadcast();
  }

  /// The one place a pass actually happens, so both seats run the same
  /// rules. Returns the message GameShell shows.
  String _passTurn() {
    if (_over) return 'The game is finished. Play again to restart.';
    if (_phase == 1) {
      setState(() => _endRound(right: false));
      return 'Round skipped. It was "${_prompt.$1}".';
    }
    if (_phase == 2) {
      _nextRound();
      return '${_name(_guesser)} draws next.';
    }
    setState(() {
      _recent.add('${_name(_drawer)} passed on drawing.');
      _drawer = 1 - _drawer;
      _tone = _drawer;
      _peeked = false;
    });
    return '${_name(_drawer)} draws instead.';
  }

  /// Hosts a fresh game from two phones (the menu's Play from two phones).
  Future<void> _startLinked() async {
    if (_link != null) return;
    _timer?.cancel();
    setState(() {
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
      _recent.clear();
      _shuffleDeck();
      _recent.add('Two phones. ${_name(_drawer)} draws first.');
    });
    try {
      final created = await GameLink.host(_kind, _wire());
      if (!mounted) {
        created.close();
        return;
      }
      setState(() {
        _link = created;
        _link!.onLive = _onLive;
      });
      _syncHostClock();
      _broadcast();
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
    if (_linked) unawaited(_link!.resign());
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
      _broadcast();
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
    });
  }

  /// The host is the only judge: it is the seat that holds the prompt.
  void _judge(String guess) {
    if (_phase != 1) return;
    setState(() {
      if (guess == _prompt.$1) {
        _endRound(right: true);
      } else {
        _feedback = 'Not "$guess". Keep drawing, ${_name(_drawer)}.';
        _recent.add('${_name(_guesser)} guessed "$guess". No.');
        _guessController.clear();
      }
    });
    if (_linked) _broadcast();
  }

  void _submitGuess() {
    if (_phase != 1) return;
    final guess = _guessController.text.trim().toLowerCase();
    if (guess.isEmpty) return;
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
    _timer?.cancel();
    setState(() {
      _starter = 1 - _starter;
      _drawer = _starter;
      _score = 0;
      _streak = 0;
      _over = false;
      _phase = 0;
      _peeked = false;
      _tone = _drawer;
      _strokeEpoch++;
      _strokes.clear();
      _strokeTones.clear();
      _guessController.clear();
      _seconds = _roundSeconds;
      _feedback = null;
      _shuffleDeck();
      _recent.add('New game. ${_name(_drawer)} draws first.');
    });
  }

  String get _timeLabel => formatClock(_seconds);

  @override
  Widget build(BuildContext context) {
    // On two phones the prompt never leaves the drawer's screen, so say so.
    final seats = _linked
        ? ' Each phone has one seat: the drawer sees the prompt, the '
              'guesser never does.'
        : '';
    return GameShell(
      title: 'Charades',
      subtitle: _phase == 1
          ? '${_name(_drawer)} draws. '
                '${_name(_guesser)} guesses. 60 seconds.'
          : _linked
          ? 'Co-op across two phones. One draws, the other guesses.'
          : 'Co-op. One draws, the other guesses. 60 seconds a round.',
      howToPlay:
          'The drawer peeks at the prompt, then draws it while the '
          'guesser watches and types guesses. No letters, no numbers. '
          'A right guess scores 100 plus 10 for every second left, '
          'and builds your streak. Roles swap every round.$seats',
      recentTurns: _recent,
      scores: [
        ('Time', _timeLabel),
        ('Streak', '$_streak'),
        ('Score', formatNumber(_score)),
      ],
      bannerPlayer: _phase == 0 ? _drawer : _guesser,
      bannerText: _over
          ? 'Game left at ${formatNumber(_score)}. Streak $_streak.'
          : switch (_phase) {
              0 =>
                _peeked
                    ? 'Got it, ${_name(_drawer)}? Start when ready.'
                    : 'Pass the phone to ${_name(_drawer)}. '
                          'No peeking, ${_name(_guesser)}.',
              1 =>
                _feedback ??
                    'Your guess, ${_name(_guesser)}. '
                        '${_name(_drawer)} is drawing.',
              _ =>
                _guessedRight
                    ? 'Got it. It was "${_prompt.$1}".'
                    : _timedOut
                    ? 'Time. It was "${_prompt.$1}".'
                    : 'Skipped. It was "${_prompt.$1}".',
            },
      gameOver: _over,
      onPlayAgain: () => _command('again', _playAgain),
      link: _link,
      absoluteSeats: true,
      onLink: _startLinked,
      onPassTurn: () {
        if (!_linked) return _passTurn();
        if (!_link!.isHost) {
          _link!.sendLive({'k': 'cmd', 'name': 'pass'});
          return 'Asked ${_name(1 - _seat)} to run that. One moment.';
        }
        final message = _passTurn();
        _broadcast();
        return message;
      },
      onResign: () {
        if (_over) return 'The game is already finished.';
        if (_linked && !_link!.isHost) {
          _link!.sendLive({'k': 'cmd', 'name': 'resign'});
          return 'Asked ${_name(1 - _seat)} to call it.';
        }
        _resign();
        if (_linked) _broadcast();
        return 'Game left at ${formatNumber(_score)}.';
      },
      board: _phase == 0 && !_over
          ? (_iAmDrawer ? _peekBoard(context) : _waitBoard(context))
          : _drawingBoard(context),
    );
  }

  Widget _peekBoard(BuildContext context) {
    final colors = context.theme.colors;
    return gamePanel(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Center(
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: gamePlayerColor(context, _drawer),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Text(
                initialOf(_name(_drawer)),
                style: Nest.ui(
                  26,
                  30,
                  FontWeight.w800,
                  color: gameOnPlayerColor(_drawer),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            _peeked ? _prompt.$1 : '${_name(_drawer)}, your prompt',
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
                : '${_name(_guesser)}, look away for a second.',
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
            label: _peeked
                ? 'Start drawing'
                : 'I am ${_name(_drawer)}, show me',
            onTap: () {
              if (_peeked) {
                _command('start', _startDrawing);
              } else {
                _command('peek', () => setState(() => _peeked = true));
              }
            },
          ),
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
          Center(
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: gamePlayerColor(context, _drawer),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Text(
                initialOf(_name(_drawer)),
                style: Nest.ui(
                  26,
                  30,
                  FontWeight.w800,
                  color: gameOnPlayerColor(_drawer),
                ),
              ),
            ),
          ),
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
            'No peeking. The drawing starts in a moment.',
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
                        onPanStart: _phase == 1 && !_over && _iAmDrawer
                            ? (details) {
                                final pt = norm(details.localPosition);
                                setState(() {
                                  _strokes.add([pt]);
                                  _strokeTones.add(_tone);
                                });
                                if (!_linked) return;
                                _pendingStroke
                                  ..clear()
                                  ..add(pt);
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
                        onPanUpdate: _phase == 1 && !_over && _iAmDrawer
                            ? (details) {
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
                        onPanEnd: _phase == 1 && !_over && _iAmDrawer
                            ? (_) => _flushStroke()
                            : null,
                        child: CustomPaint(
                          size: Size.infinite,
                          painter: _SketchPainter(
                            strokes: _strokes,
                            tones: _strokeTones,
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
                    _over ? 'Final drawing' : '${_name(_drawer)} is drawing',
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
                for (var tone = 0; tone < 3; tone++) ...[
                  if (tone > 0) const SizedBox(width: 10),
                  Semantics(
                    button: true,
                    label: ['Cobalt pen', 'Tangerine pen', 'Ink pen'][tone],
                    child: GestureDetector(
                      onTap: () => setState(() => _tone = tone),
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: [
                            Nest.partnerA(context),
                            Nest.partnerB(context),
                            colors.foreground,
                          ][tone],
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
                GameButton(
                  label: 'Undo',
                  onTap: () => _command('undo', () {
                    if (_strokes.isEmpty) return;
                    setState(() {
                      _strokes.removeLast();
                      _strokeTones.removeLast();
                    });
                  }),
                  primary: false,
                ),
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
            label: 'Next round, ${_name(_guesser)} draws',
            onTap: () => _command('next', _nextRound),
          ),
      ],
    );
  }
}

class _SketchPainter extends CustomPainter {
  final List<List<Offset>> strokes;
  final List<int> tones;
  final Color cobalt;
  final Color tangerine;
  final Color ink;
  const _SketchPainter({
    required this.strokes,
    required this.tones,
    required this.cobalt,
    required this.tangerine,
    required this.ink,
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < strokes.length; i++) {
      final paint = Paint()
        ..color = [cobalt, tangerine, ink][tones[i]]
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final points = [
        for (final p in strokes[i])
          Offset(p.dx * size.width, p.dy * size.height),
      ];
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
