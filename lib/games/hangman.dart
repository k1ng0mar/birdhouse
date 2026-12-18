/// Hangman, partner sets the word.
library;

import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../session.dart';
import '../theme.dart';
import 'game_shell.dart';

class HangmanPage extends StatefulWidget {
  const HangmanPage({super.key});

  @override
  State<HangmanPage> createState() => _HangmanState();
}

class _HangmanState extends State<HangmanPage> {
  static const _maxWrong = 6;
  final _wordController = TextEditingController();
  final _categoryController = TextEditingController();
  int _setter = 1; // partner sets first, as on the tile
  String _word = '';
  String _category = '';
  final Set<String> _guessed = {};
  final List<int> _wins = [0, 0];
  bool _setting = true;
  bool _over = false;
  bool _guesserWon = false;
  String? _hint;
  final List<String> _recent = [];

  int get _guesser => 1 - _setter;
  int get _wrong => _guessed.where((letter) => !_word.contains(letter)).length;
  int get _wrongLeft => _maxWrong - _wrong;
  bool get _solved =>
      _word.isNotEmpty &&
      _word.split('').every((letter) => _guessed.contains(letter));

  @override
  void dispose() {
    _wordController.dispose();
    _categoryController.dispose();
    super.dispose();
  }

  void _startRound() {
    final word = _wordController.text.toUpperCase().replaceAll(
      RegExp('[^A-Z]'),
      '',
    );
    if (word.length < 3 || word.length > 12) {
      setState(() => _hint = 'Pick a word of 3 to 12 letters.');
      return;
    }
    setState(() {
      _word = word;
      _category = _categoryController.text.trim().isEmpty
          ? 'General'
          : _categoryController.text.trim();
      _guessed.clear();
      _setting = false;
      _over = false;
      _hint = null;
      _recent.add(
        '${gamePlayerName(_setter)} set a ${word.length}-letter word. '
        'Category: $_category.',
      );
    });
  }

  void _guess(String letter) {
    if (_setting || _over || _guessed.contains(letter)) return;
    setState(() {
      _guessed.add(letter);
      if (_word.contains(letter)) {
        _recent.add('${gamePlayerName(_guesser)} found $letter.');
        if (_solved) {
          _over = true;
          _guesserWon = true;
          _wins[_guesser]++;
          _recent.add('${gamePlayerName(_guesser)} got the word.');
        }
      } else {
        _recent.add(
          '${gamePlayerName(_guesser)} guessed $letter. Not in the word.',
        );
        if (_wrong >= _maxWrong) {
          _over = true;
          _guesserWon = false;
          _wins[_setter]++;
          _recent.add('Out of guesses. The word was $_word.');
        }
      }
    });
  }

  void _nextRound() {
    setState(() {
      _setter = 1 - _setter;
      _setting = true;
      _over = false;
      _word = '';
      _category = '';
      _guessed.clear();
      _hint = null;
      _wordController.clear();
      _categoryController.clear();
      _recent.add('${gamePlayerName(_setter)} sets the next word.');
    });
  }

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Hangman',
      subtitle: _setting
          ? 'Versus. One of you sets the word, the other guesses it.'
          : 'Versus. ${gamePlayerName(_setter)} set the word. '
                'Category: $_category.',
      howToPlay:
          'The setter types a word and a category, then hands the phone '
          'over. The guesser taps letters. Every wrong letter draws '
          'another part of the figure, and $_maxWrong wrong guesses '
          'ends the round. Roles swap each round.',
      recentTurns: _recent,
      scores: [
        ('${Couple.selfName} wins', '${_wins[0]}'),
        ('${Couple.partnerName} wins', '${_wins[1]}'),
        ('Wrong left', _setting ? '$_maxWrong' : '$_wrongLeft'),
      ],
      bannerPlayer: _setting
          ? _setter
          : _over
          ? (_guesserWon ? _guesser : _setter)
          : _guesser,
      bannerText: _setting
          ? _hint ??
                '${gamePlayerName(_setter)} sets the word. No peeking, '
                    '${gamePlayerName(_guesser)}.'
          : _over
          ? _guesserWon
                ? '${gamePlayerName(_guesser)} got it. The word was $_word.'
                : 'Out of guesses. The word was $_word.'
          : 'Your guess, ${gamePlayerName(_guesser)}. '
                '${gamePlayerName(_setter)} is watching.',
      gameOver: _over,
      onPlayAgain: _nextRound,
      onPassTurn: () {
        if (_over) return 'The round is finished. Play again to swap roles.';
        if (_setting) {
          setState(() {
            _recent.add('${gamePlayerName(_setter)} passed on setting.');
            _setter = 1 - _setter;
          });
          return '${gamePlayerName(_setter)} sets the word instead.';
        }
        return 'No passing mid-word. Guess a letter, or resign the round.';
      },
      onResign: () {
        if (_over) return 'The round is already finished.';
        if (_setting) return 'Set a word first, then the round can end.';
        setState(() {
          _over = true;
          _guesserWon = false;
          _wins[_setter]++;
          _recent.add(
            '${gamePlayerName(_guesser)} resigned. The word was $_word.',
          );
        });
        return 'Round resigned. The word was $_word.';
      },
      board: _setting ? _settingBoard(context) : _guessingBoard(context),
    );
  }

  Widget _settingBoard(BuildContext context) {
    final colors = context.theme.colors;
    InputDecoration field(String label, String hint) => InputDecoration(
      labelText: label,
      hintText: hint,
      filled: true,
      fillColor: colors.muted,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide.none,
      ),
    );
    return gamePanel(
      context,
      SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${gamePlayerName(_setter)}, set the word',
              style: Nest.display(
                24,
                30,
                FontWeight.w800,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Any word you both know. The category is the only clue '
              '${gamePlayerName(_guesser)} gets.',
              style: Nest.ui(
                15,
                21,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _wordController,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.characters,
              maxLength: 12,
              style: Nest.ui(18, 24, FontWeight.w700, color: colors.foreground),
              decoration: field('Word', '3 to 12 letters'),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _categoryController,
              autocorrect: false,
              textCapitalization: TextCapitalization.sentences,
              maxLength: 24,
              style: Nest.ui(18, 24, FontWeight.w700, color: colors.foreground),
              decoration: field('Category', 'Our house'),
            ),
            const SizedBox(height: 8),
            GestureDetector(
              onTap: _startRound,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 16),
                decoration: BoxDecoration(
                  color: colors.foreground,
                  borderRadius: BorderRadius.circular(999),
                ),
                alignment: Alignment.center,
                child: Text(
                  'Set word, hand over to ${gamePlayerName(_guesser)}',
                  style: Nest.ui(
                    16,
                    20,
                    FontWeight.w700,
                    color: colors.background,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      bordered: true,
    );
  }

  Widget _guessingBoard(BuildContext context) {
    final colors = context.theme.colors;
    const rows = ['QWERTYUIOP', 'ASDFGHJKL', 'ZXCVBNM'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: gamePanel(
            context,
            CustomPaint(
              size: Size.infinite,
              painter: _GallowsPainter(
                wrong: _wrong,
                frame: colors.foreground,
                rope: Nest.partnerB(context),
                figure: gamePlayerColor(context, _guesser),
              ),
            ),
            bordered: true,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            for (var i = 0; i < _word.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: Column(
                  children: [
                    Text(
                      _guessed.contains(_word[i]) || _over ? _word[i] : '',
                      style: Nest.display(
                        28,
                        34,
                        FontWeight.w800,
                        color: colors.foreground,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      height: 4,
                      decoration: BoxDecoration(
                        color: _guessed.contains(_word[i])
                            ? colors.foreground
                            : Nest.n300,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        for (final (rowIndex, row) in rows.indexed) ...[
          if (rowIndex > 0) const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < row.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(child: _key(context, row[i])),
              ],
              // Keep the short last row the same key width as the rest.
              if (rowIndex == 2) ...[
                const SizedBox(width: 6),
                const Expanded(child: SizedBox()),
                const SizedBox(width: 6),
                const Expanded(child: SizedBox()),
                const SizedBox(width: 6),
                const Expanded(child: SizedBox()),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _key(BuildContext context, String letter) {
    final colors = context.theme.colors;
    final guessed = _guessed.contains(letter);
    final correct = guessed && _word.contains(letter);
    return GestureDetector(
      onTap: () => _guess(letter),
      child: Container(
        height: 50,
        decoration: BoxDecoration(
          color: correct ? gamePlayerColor(context, _guesser) : colors.muted,
          borderRadius: BorderRadius.circular(14),
        ),
        alignment: Alignment.center,
        child: Text(
          letter,
          style:
              Nest.ui(
                17,
                21,
                FontWeight.w700,
                color: correct
                    ? (_guesser == 0 ? Nest.n0 : Nest.n900)
                    : guessed
                    ? colors.mutedForeground
                    : colors.foreground,
              ).copyWith(
                decoration: guessed && !correct
                    ? TextDecoration.lineThrough
                    : null,
              ),
        ),
      ),
    );
  }
}

class _GallowsPainter extends CustomPainter {
  final int wrong;
  final Color frame;
  final Color rope;
  final Color figure;
  const _GallowsPainter({
    required this.wrong,
    required this.frame,
    required this.rope,
    required this.figure,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final unit = math.min(size.width / 320, size.height / 200);
    final origin = Offset(
      (size.width - 320 * unit) / 2,
      (size.height - 200 * unit) / 2,
    );
    Offset point(double x, double y) => origin + Offset(x * unit, y * unit);
    void line(Offset a, Offset b, Color color, double width) {
      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = color
          ..strokeWidth = width * unit
          ..strokeCap = StrokeCap.round,
      );
    }

    // Gallows frame, always drawn.
    line(point(40, 190), point(280, 190), frame, 8); // base
    line(point(90, 190), point(90, 20), frame, 8); // post
    line(point(90, 20), point(230, 20), frame, 8); // beam
    line(point(90, 70), point(140, 20), frame, 7); // brace
    line(point(230, 20), point(230, 52), rope, 7); // rope

    // One figure part per wrong guess.
    final headCentre = point(230, 82);
    if (wrong >= 1) {
      canvas.drawCircle(
        headCentre,
        30 * unit,
        Paint()
          ..color = figure
          ..style = PaintingStyle.stroke
          ..strokeWidth = 8 * unit,
      );
    }
    if (wrong >= 2) line(point(230, 112), point(230, 152), figure, 8);
    if (wrong >= 3) line(point(230, 122), point(196, 146), figure, 8);
    if (wrong >= 4) line(point(230, 122), point(264, 146), figure, 8);
    if (wrong >= 5) line(point(230, 152), point(204, 184), figure, 8);
    if (wrong >= 6) line(point(230, 152), point(256, 184), figure, 8);
  }

  @override
  bool shouldRepaint(_GallowsPainter old) =>
      old.wrong != wrong || old.figure != figure;
}
