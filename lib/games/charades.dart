/// Charades, co-op draw and guess.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../format.dart';
import '../theme.dart';
import 'game_shell.dart';

class CharadesPage extends StatefulWidget {
  const CharadesPage({super.key});

  @override
  State<CharadesPage> createState() => _CharadesState();
}

class _CharadesState extends State<CharadesPage> {
  static const _roundSeconds = 60;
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

  @override
  void initState() {
    super.initState();
    _shuffleDeck();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _guessController.dispose();
    super.dispose();
  }

  void _shuffleDeck() {
    _deck = List.generate(_prompts.length, (i) => i)..shuffle(_random);
    _deckIndex = 0;
  }

  void _startDrawing() {
    setState(() {
      _phase = 1;
      _seconds = _roundSeconds;
      _feedback = null;
    });
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _phase != 1) return;
      setState(() {
        _seconds--;
        if (_seconds <= 0) _endRound(right: false, timedOut: true);
      });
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
        '${gamePlayerName(_guesser)} guessed "${_prompt.$1}" '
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

  void _submitGuess() {
    if (_phase != 1) return;
    final guess = _guessController.text.trim().toLowerCase();
    if (guess.isEmpty) return;
    setState(() {
      if (guess == _prompt.$1) {
        _endRound(right: true);
      } else {
        _feedback = 'Not "$guess". Keep drawing, ${gamePlayerName(_drawer)}.';
        _recent.add('${gamePlayerName(_guesser)} guessed "$guess". No.');
        _guessController.clear();
      }
    });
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
      _strokes.clear();
      _strokeTones.clear();
      _guessController.clear();
      _seconds = _roundSeconds;
      _feedback = null;
      _shuffleDeck();
      _recent.add('New game. ${gamePlayerName(_drawer)} draws first.');
    });
  }

  String get _timeLabel => formatClock(_seconds);

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Charades',
      subtitle: _phase == 1
          ? '${gamePlayerName(_drawer)} draws. '
                '${gamePlayerName(_guesser)} guesses. 60 seconds.'
          : 'Co-op. One draws, the other guesses. 60 seconds a round.',
      howToPlay:
          'The drawer peeks at the prompt, then draws it while the '
          'guesser watches and types guesses. No letters, no numbers. '
          'A right guess scores 100 plus 10 for every second left, '
          'and builds your streak. Roles swap every round.',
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
                    ? 'Got it, ${gamePlayerName(_drawer)}? Start when ready.'
                    : 'Pass the phone to ${gamePlayerName(_drawer)}. '
                          'No peeking, ${gamePlayerName(_guesser)}.',
              1 =>
                _feedback ??
                    'Your guess, ${gamePlayerName(_guesser)}. '
                        '${gamePlayerName(_drawer)} is drawing.',
              _ =>
                _guessedRight
                    ? 'Got it. It was "${_prompt.$1}".'
                    : _timedOut
                    ? 'Time. It was "${_prompt.$1}".'
                    : 'Skipped. It was "${_prompt.$1}".',
            },
      gameOver: _over,
      onPlayAgain: _playAgain,
      onPassTurn: () {
        if (_over) return 'The game is finished. Play again to restart.';
        if (_phase == 1) {
          setState(() => _endRound(right: false));
          return 'Round skipped. It was "${_prompt.$1}".';
        }
        if (_phase == 2) {
          _nextRound();
          return '${gamePlayerName(_drawer)} draws next.';
        }
        setState(() {
          _recent.add('${gamePlayerName(_drawer)} passed on drawing.');
          _drawer = 1 - _drawer;
          _tone = _drawer;
          _peeked = false;
        });
        return '${gamePlayerName(_drawer)} draws instead.';
      },
      onResign: () {
        if (_over) return 'The game is already finished.';
        _timer?.cancel();
        setState(() {
          _over = true;
          _recent.add('Game left at ${formatNumber(_score)}.');
        });
        return 'Game left at ${formatNumber(_score)}.';
      },
      board: _phase == 0 && !_over
          ? _peekBoard(context)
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
                gamePlayerName(_drawer)[0],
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
            _peeked ? _prompt.$1 : '${gamePlayerName(_drawer)}, your prompt',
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
                ? 'Hint for ${gamePlayerName(_guesser)}: ${_prompt.$2}'
                : '${gamePlayerName(_guesser)}, look away for a second.',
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
                : 'I am ${gamePlayerName(_drawer)}, show me',
            onTap: () {
              if (_peeked) {
                _startDrawing();
              } else {
                setState(() => _peeked = true);
              }
            },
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
                        onPanStart: _phase == 1 && !_over
                            ? (details) => setState(() {
                                _strokes.add([norm(details.localPosition)]);
                                _strokeTones.add(_tone);
                              })
                            : null,
                        onPanUpdate: _phase == 1 && !_over
                            ? (details) => setState(
                                () => _strokes.last.add(
                                  norm(details.localPosition),
                                ),
                              )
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
                    _over
                        ? 'Final drawing'
                        : '${gamePlayerName(_drawer)} is drawing',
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
                onTap: () {
                  if (_strokes.isEmpty) return;
                  setState(() {
                    _strokes.removeLast();
                    _strokeTones.removeLast();
                  });
                },
                primary: false,
              ),
              const SizedBox(width: 10),
              GameButton(
                label: 'Skip',
                onTap: () {
                  setState(() => _endRound(right: false));
                },
                primary: false,
              ),
            ],
          ),
        ] else if (!_over)
          GameButton(
            label: 'Next round, ${gamePlayerName(_guesser)} draws',
            onTap: _nextRound,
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
