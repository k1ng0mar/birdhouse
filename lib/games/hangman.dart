/// Hangman, partner sets the word.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../feel.dart';
import '../session.dart';
import '../theme.dart';
import '../ui_kit.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

class HangmanPage extends StatefulWidget {
  const HangmanPage({super.key, this.link});

  /// Set when the board opens on an invite or a game already under way;
  /// a fresh board hosts its own as it opens.
  final GameLink? link;

  @override
  State<HangmanPage> createState() => _HangmanState();
}

class _HangmanState extends State<HangmanPage> {
  static const _maxWrong = 6;
  static const _kind = 'hangman';
  final _wordController = TextEditingController();
  final _categoryController = TextEditingController();
  int _setter = 1; // partner sets first, as on the tile
  String _word = '';
  String _category = '';
  final Set<String> _guessed = {};
  bool _setting = true;
  bool _over = false;
  bool _guesserWon = false;
  bool _byResign = false;
  String? _hint;
  GameLink? _link;
  GameTally? _tally;
  bool _hostFailed = false;

  /// The key under the guesser's finger, on both phones.
  String? _pressed;

  static final _letter = RegExp(r'^[A-Z]$');

  int get _guesser => 1 - _setter;
  int get _wrong => _guessed.where((letter) => !_word.contains(letter)).length;
  int get _wrongLeft => _maxWrong - _wrong;
  bool get _solved =>
      _word.isNotEmpty &&
      _word.split('').every((letter) => _guessed.contains(letter));
  bool get _iGuess => _guesser == 0;
  bool get _canGuess => _link?.myTurn == true && !_setting && !_over && _iGuess;

  @override
  void initState() {
    super.initState();
    _link = widget.link;
    _bind();
    unawaited(_loadTally());
  }

  @override
  void didUpdateWidget(HangmanPage old) {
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
    _wordController.dispose();
    _categoryController.dispose();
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
      // The cards show zero until the next finish reads them again.
    }
  }

  // --- live: the guesser's letters reach the setter as they are tapped ---

  /// The whole round travels to the server on the last guess, so the
  /// setter's phone follows the letters from this stream meanwhile.
  void _onPartnerLive(Map<String, dynamic> live) {
    final link = _link;
    if (!mounted || link == null || link.myTurn || _setting || _over) return;
    final key = live['key'];
    final pressed = key is String && _letter.hasMatch(key) ? key : null;
    final raw = live['guessed'];
    if (raw is! List) {
      if (pressed != _pressed) setState(() => _pressed = pressed);
      return;
    }
    // Read as data: only single letters, and guesses only ever grow.
    final guessed = {
      for (final g in raw)
        if (g is String && _letter.hasMatch(g)) g,
    };
    if (guessed.length != raw.length || !guessed.containsAll(_guessed)) {
      return;
    }
    final fresh = guessed.difference(_guessed);
    setState(() {
      _pressed = null;
      _guessed.addAll(guessed);
    });
    for (final letter in fresh) {
      Feel.play(_word.contains(letter) ? Sfx.pop : Sfx.miss, haptic: false);
    }
  }

  void _press(String? letter) {
    if (!_canGuess || letter == _pressed) return;
    setState(() => _pressed = letter);
    _link?.sendLive({'key': letter});
  }

  // --- linked game: the server's state, the host's 0 ---

  Map<String, dynamic> _wire() {
    final flip = _link != null && !_link!.isHost;
    int f(int p) => flip ? 1 - p : p;
    return {
      'setter': f(_setter),
      'setting': _setting,
      'word': _word,
      'category': _category,
      'guessed': _guessed.toList()..sort(),
      'over': _over,
      'guesser_won': _guesserWon,
    };
  }

  /// Redraws from the server's state, in this phone's colours.
  void _load() {
    final link = _link;
    if (link == null) return;
    final flip = !link.isHost;
    int f(int p) => flip ? 1 - p : p;
    final s = link.state;
    _setter = f(((s['setter'] as num?)?.toInt() ?? 0).clamp(0, 1));
    _setting = s['setting'] as bool? ?? true;
    final word = s['word'];
    _word = word is String && RegExp(r'^[A-Z]{3,12}$').hasMatch(word)
        ? word
        : '';
    if (_word.isEmpty) _setting = true;
    final category = s['category'];
    _category = category is String
        ? category.substring(0, math.min(category.length, 24))
        : '';
    _guessed
      ..clear()
      ..addAll({
        for (final letter in (s['guessed'] as List? ?? const []))
          if (letter is String && _letter.hasMatch(letter)) letter,
      });
    _over = s['over'] == true;
    _guesserWon = s['guesser_won'] == true;
    _byResign = false;
    _pressed = null;
    // A resignation ends the game with no round result in the state.
    if (link.status == 'finished' && !_over) {
      _over = true;
      final winner = link.isDraw ? null : (link.iWon ? 0 : 1);
      _guesserWon = winner != null && winner == _guesser;
      _byResign = true;
    }
  }

  /// A fresh round from this phone, which hosts it: [setter] 0 is this
  /// phone setting the word.
  void _fresh({int setter = 0}) {
    _setter = setter;
    _setting = true;
    _word = '';
    _category = '';
    _guessed.clear();
    _over = false;
    _guesserWon = false;
    _byResign = false;
    _hint = null;
    _wordController.clear();
    _categoryController.clear();
  }

  /// A rematch is a fresh invite, so the partner accepts it from Games;
  /// this board leaves rather than sit on a dead board. Roles swap: the
  /// last guesser sets the next word, whoever asks for the rematch.
  Future<void> _rematch() async {
    final link = _link;
    if (link == null) return;
    final nextSetter = _guesser;
    _fresh(setter: nextSetter);
    try {
      await link.rematch(
        _wire(),
        firstTurn: nextSetter == 0 ? 'me' : 'partner',
      );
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

  void _startRound() {
    final link = _link;
    if (link == null || !link.myTurn || !_setting) return;
    final word = _wordController.text.toUpperCase().replaceAll(
      RegExp('[^A-Z]'),
      '',
    );
    if (word.length < 3 || word.length > 12) {
      setState(() => _hint = 'Pick a word of 3 to 12 letters.');
      Feel.play(Sfx.error);
      return;
    }
    FocusScope.of(context).unfocus();
    var text = '';
    setState(() {
      _word = word;
      _category = _categoryController.text.trim().isEmpty
          ? 'General'
          : _categoryController.text.trim();
      _guessed.clear();
      _setting = false;
      _over = false;
      _byResign = false;
      _hint = null;
      text =
          '${gamePlayerName(_setter)} set a ${word.length}-letter word. '
          'Category: $_category.';
    });
    Feel.play(Sfx.send);
    unawaited(link.move(text, _wire()));
  }

  void _guess(String letter) {
    final link = _link;
    if (link == null || !_canGuess || _guessed.contains(letter)) return;
    final hit = _word.contains(letter);
    setState(() {
      _pressed = null;
      _guessed.add(letter);
      if (hit && _solved) {
        _over = true;
        _guesserWon = true;
      } else if (!hit && _wrong >= _maxWrong) {
        _over = true;
        _guesserWon = false;
      }
    });
    if (!_over) Feel.play(hit ? Sfx.pop : Sfx.error);
    if (!_over) {
      link.sendLive({'guessed': _guessed.toList()..sort()});
      return;
    }
    // The whole round travels on the last guess: one move per letter would
    // hand the server's turn back to the setter each time.
    unawaited(
      link
          .finish(_guesserWon ? 'me' : 'partner', _wire())
          .then((_) => _loadTally()),
    );
  }

  void _nextRound() {
    final link = _link;
    if (link == null || link.active || link.invited) return;
    unawaited(_rematch());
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
    if (_setting) {
      return _hint ??
          (_setter == 0
              ? 'Your word, ${gamePlayerName(0)}. '
                    '${gamePlayerName(1)} cannot see it.'
              : '${gamePlayerName(1)} is choosing a word for you.');
    }
    if (_over) {
      if (_byResign) {
        return '${gamePlayerName(_guesserWon ? _guesser : _setter)} '
            'takes the round on a resignation.';
      }
      return _guesserWon
          ? '${gamePlayerName(_guesser)} got it. The word was $_word.'
          : 'Out of guesses. The word was $_word.';
    }
    return _iGuess
        ? 'Your guess, ${gamePlayerName(0)}. $_wrongLeft wrong '
              '${_wrongLeft == 1 ? 'guess' : 'guesses'} left.'
        : '${gamePlayerName(1)} is guessing. $_wrongLeft wrong '
              '${_wrongLeft == 1 ? 'guess' : 'guesses'} left.';
  }

  @override
  Widget build(BuildContext context) {
    return GameShell(
      title: 'Hangman',
      subtitle: _setting || _category.isEmpty
          ? 'Versus. One of you sets the word, the other guesses it.'
          : 'Versus. The category is $_category.',
      howToPlay:
          'The setter types a word and a category. The guesser taps '
          'letters, and the setter watches each one land. Every wrong '
          'letter draws another part of the figure, and $_maxWrong wrong '
          'guesses ends the round. Roles swap each round.',
      recentTurns: _link?.recent ?? const [],
      scores: [
        ('${gamePlayerName(0)} wins', '${_tally?.myWins ?? 0}'),
        ('${gamePlayerName(1)} wins', '${_tally?.partnerWins ?? 0}'),
        ('Wrong left', _setting ? '$_maxWrong' : '$_wrongLeft'),
      ],
      bannerPlayer: _setting
          ? _setter
          : _over
          ? (_guesserWon ? _guesser : _setter)
          : _guesser,
      bannerText: _bannerText,
      gameOver: _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: _nextRound,
      // The menu no longer offers a pass; the shell still asks for one.
      onPassTurn: () => '',
      onResign: () {
        final link = _link;
        if (link == null || !link.active) return 'Nothing to resign.';
        unawaited(link.resign().then((_) => _loadTally()));
        return 'Round resigned. ${gamePlayerName(1)} takes this one.';
      },
      board: _setting ? _settingBoard(context) : _guessingBoard(context),
    );
  }

  Widget _settingBoard(BuildContext context) {
    final colors = context.theme.colors;
    final waiting = _link == null || !_link!.myTurn || _setter != 0;
    if (waiting) {
      return gamePanel(
        context,
        Center(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              _link == null
                  ? 'The word box opens once ${gamePlayerName(1)} is in.'
                  : '${gamePlayerName(1)} is thinking of a word. You get '
                        'the category and one blank for every letter.',
              textAlign: TextAlign.center,
              style: Nest.ui(
                16,
                22,
                FontWeight.w600,
                color: colors.mutedForeground,
              ),
            ),
          ),
        ),
        bordered: true,
      );
    }
    return gamePanel(
      context,
      SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Set the word',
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
            AppTextField(
              controller: _wordController,
              hint: 'The word, 3 to 12 letters',
              obscure: true,
              maxLength: 12,
              action: TextInputAction.next,
            ),
            const SizedBox(height: 12),
            AppTextField(
              controller: _categoryController,
              hint: 'Category, like Our house',
              maxLength: 24,
              action: TextInputAction.done,
              onSubmitted: (_) => _startRound(),
            ),
            const SizedBox(height: 16),
            GameButton(
              label: 'Give ${gamePlayerName(1)} the word',
              onTap: _startRound,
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
                // Colour belongs to people: the rope is ink, the figure
                // is the guesser's.
                rope: colors.mutedForeground,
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
                    // The setter knows the word, so its open letters show
                    // faintly on that phone only.
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _guessed.contains(_word[i]) || _over || !_iGuess
                            ? _word[i]
                            : ' ',
                        style: Nest.display(
                          28,
                          34,
                          FontWeight.w800,
                          color: _guessed.contains(_word[i]) || _over
                              ? colors.foreground
                              : colors.mutedForeground.withValues(alpha: 0.5),
                        ),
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
    final pressed = _pressed == letter && !guessed;
    return GestureDetector(
      onTapDown: (_) => _press(letter),
      onTapCancel: () => _press(null),
      onTap: () => _guess(letter),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        height: 50,
        decoration: BoxDecoration(
          color: correct
              ? gamePlayerColor(context, _guesser)
              : pressed
              ? gamePlayerColor(context, _guesser).withValues(alpha: 0.22)
              : colors.muted,
          borderRadius: BorderRadius.circular(14),
          border: pressed
              ? Border.all(color: gamePlayerColor(context, _guesser), width: 2)
              : null,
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
