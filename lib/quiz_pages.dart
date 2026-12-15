import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'demo_data.dart';
import 'theme.dart';

/// Quiz packs: answer apart, sealed until both finish, then in-sync
/// results. Pushed routes, so no nav bar inside any of these pages.
/// Content is universal by ruling: culture can be the subject of a
/// question, never a prerequisite for answering it.
/// shortcut: questions, partner answers and progress are local demo data,
/// wire to the Rust backend (packs served + cached, answers sealed
/// server-side) when it lands; the waiting page's demo finish link goes
/// away then, replaced by the partner actually finishing.

/// Entry point for the Quizzes pack list in games_page.dart.
Widget quizPageForPack(String name) => switch (name) {
  'Relationship Rules' => _ResultsPage(_relationshipRules),
  _ => _PlayPage(_packs[name] ?? _packs.values.first),
};

enum _Kind { choice, rank, slider }

class _Q {
  final _Kind kind;
  final String prompt;
  final List<String> options; // choices, or items to rank
  final String left; // slider ends
  final String right;
  const _Q.choice(this.prompt, this.options)
    : kind = _Kind.choice,
      left = '',
      right = '';
  const _Q.rank(this.prompt, this.options)
    : kind = _Kind.rank,
      left = '',
      right = '';
  const _Q.slider(this.prompt, {this.left = 'Disagree', this.right = 'Agree'})
    : kind = _Kind.slider,
      options = const [];
}

class _Pack {
  final String name;
  final String how;
  final List<_Q> questions;
  // Answers are int (choice), double 0..1 (slider) or List<String> (rank).
  final List<Object> partnerAnswers;
  final bool partnerDone;
  final String partnerProgress; // where the partner is, for waiting states
  const _Pack(
    this.name,
    this.how,
    this.questions,
    this.partnerAnswers, {
    this.partnerDone = false,
    this.partnerProgress = '',
  });
}

final _packs = <String, _Pack>{
  'Guess My Answer': _Pack(
    'Guess My Answer',
    'Guess what ${Demo.partnerName} would pick. '
        '${Demo.partnerName} answers the same questions about you, '
        'and neither of you sees a thing until both lists are sealed.',
    [
      _Q.choice(
        'What would ${Demo.partnerName} order at a new restaurant?',
        const [
          'The spiciest thing on the menu',
          'Whatever you are having',
          'The safest familiar dish',
          'Dessert first, always',
        ],
      ),
      _Q.choice('A free rainy afternoon. ${Demo.partnerName} picks:', const [
        'A film marathon under a blanket',
        'Baking something complicated',
        'A long nap, phone off',
        'Out anyway, umbrella optional',
      ]),
      _Q.choice('Pick a superpower for ${Demo.partnerName}:', const [
        'Teleport anywhere',
        'Pause time',
        'Speak every language',
        'Never need sleep',
      ]),
      _Q.choice(
        'Packing for a weekend away, ${Demo.partnerName} always forgets:',
        const [
          'Charger',
          'Toothbrush',
          'A warm layer',
          'Nothing. A list exists',
        ],
      ),
      _Q.choice('Movie night snack, ${Demo.partnerName} reaches for:', const [
        'Popcorn, extra salt',
        'Something sweet',
        'Fruit, being sensible',
        'Whatever you are holding',
      ]),
    ],
    const [0, 0, 2, 3, 3],
    partnerProgress: 'on question 5 of 5',
  ),
  'Rank It': _Pack(
    'Rank It',
    'Drag each list into your order, best first. '
        '${Demo.partnerName} ranks the same lists. '
        'You see each other\'s order only after both are locked in.',
    const [
      _Q.rank('Rank these perfect Sundays. Best first.', [
        'Sleep in, no alarm',
        'Long walk, nowhere to be',
        'Cook something slow together',
        'Film marathon under a blanket',
      ]),
      _Q.rank('Rank these small joys. Best first.', [
        'First coffee or tea of the day',
        'A message from an old friend',
        'Sunset, nowhere to rush to',
        'Your song coming on by chance',
      ]),
      _Q.rank('Rank a free hour. Best first.', [
        'A walk with music',
        'Twenty pages of a book',
        'Calling someone you miss',
        'Doing absolutely nothing',
      ]),
    ],
    const [
      [
        'Long walk, nowhere to be',
        'Sleep in, no alarm',
        'Cook something slow together',
        'Film marathon under a blanket',
      ],
      [
        'A message from an old friend',
        'First coffee or tea of the day',
        'Your song coming on by chance',
        'Sunset, nowhere to rush to',
      ],
      [
        'Calling someone you miss',
        'A walk with music',
        'Doing absolutely nothing',
        'Twenty pages of a book',
      ],
    ],
    partnerDone: true,
  ),
  'Agree or Disagree': _Pack(
    'Agree or Disagree',
    'Slide to where you stand. ${Demo.partnerName} answers the same '
        'statements, and both sliders stay sealed until you have both '
        'finished.',
    const [
      _Q.slider('Couples should share phone passwords.'),
      _Q.slider('Never go to bed angry.'),
      _Q.slider('It is okay to keep small secrets from your partner.'),
      _Q.slider('A good-morning text matters, every day.'),
      _Q.slider('Holidays are better spent with family than alone.'),
      _Q.slider('A shared calendar helps more than it annoys.'),
      _Q.slider('Saying sorry first is a strength, not a loss.'),
      _Q.slider('Long distance can make a couple stronger.'),
    ],
    const [0.3, 0.85, 0.35, 0.9, 0.55, 0.7, 0.95, 0.8],
    partnerProgress: 'on question 6 of 8',
  ),
  'How Much Would It Take?': _Pack(
    'How Much Would It Take?',
    'Slide to what it would take. ${Demo.partnerName} prices the same '
        'challenges, sealed until both lists are in.',
    const [
      _Q.slider(
        'Sing one song in front of strangers.',
        left: 'Not at any price',
        right: 'I would do it free',
      ),
      _Q.slider(
        'A whole weekend with no phone.',
        left: 'Not at any price',
        right: 'I would do it free',
      ),
      _Q.slider(
        'A cold shower every morning for a month.',
        left: 'Not at any price',
        right: 'I would do it free',
      ),
      _Q.slider(
        'Wake at 5am every day for a month.',
        left: 'Not at any price',
        right: 'I would do it free',
      ),
    ],
    const [0.4, 0.65, 0.2, 0.55],
    partnerProgress: 'on question 3 of 4',
  ),
  'Never Have I Ever': _Pack(
    'Never Have I Ever',
    'Answer honestly. ${Demo.partnerName} answers the same list, and '
        'nothing shows until both are sealed.',
    const [
      _Q.choice('Slept under the stars.', [
        'I have',
        'I have not',
        'I want to, with you',
      ]),
      _Q.choice('Cooked a meal for ten people.', [
        'I have',
        'I have not',
        'I want to, with you',
      ]),
      _Q.choice('Stayed up all night talking.', [
        'I have',
        'I have not',
        'I want to, with you',
      ]),
      _Q.choice('Danced in the rain on purpose.', [
        'I have',
        'I have not',
        'I want to, with you',
      ]),
      _Q.choice('Written someone a letter by hand.', [
        'I have',
        'I have not',
        'I want to, with you',
      ]),
    ],
    const [0, 1, 0, 2, 0],
    partnerProgress: 'on question 4 of 5',
  ),
};

/// Answered pack from the design: 18 statements, positions tuned so the
/// closeness score lands on the 82% the pack list already shows.
final _relationshipRules = _Results('Relationship Rules', [
  _Entry('Couples should share phone passwords.', 0.25, 0.30),
  _Entry('Never go to bed angry.', 0.80, 0.70),
  _Entry('It is okay to keep secrets from your partner.', 0.20, 0.35),
  _Entry('A good-morning text matters, every day.', 0.90, 0.70),
  _Entry('Holidays are better spent with family.', 0.45, 0.75),
  _Entry('A shared calendar helps more than it annoys.', 0.65, 0.70),
  _Entry('Saying sorry first is a strength.', 0.95, 0.55),
  _Entry('Long distance can make a couple stronger.', 0.85, 0.75),
  _Entry('Surprises beat planned gifts.', 0.60, 0.35),
  _Entry('Every couple needs time apart.', 0.75, 0.90),
  _Entry('Money talks should happen monthly.', 0.55, 0.90),
  _Entry('Meeting the family early is a good sign.', 0.70, 0.78),
  _Entry('Jealousy means you care.', 0.15, 0.27),
  _Entry('Big decisions need both signatures.', 0.92, 0.64),
  _Entry('A weekly date night is non-negotiable.', 0.68, 0.50),
  _Entry('Phones stay off the table at dinner.', 0.88, 0.66),
  _Entry('Forgiving quickly matters more than being right.', 0.94, 0.88),
  _Entry('Home is wherever the two of you are.', 0.90, 0.70),
]);

// ---------------------------------------------------------------- results

/// One breakdown row. Positions are 0..1 on a track when both are set;
/// otherwise the two labels carry the answers (choice packs).
class _Entry {
  final String prompt;
  final double? selfPos;
  final double? partnerPos;
  final String selfLabel;
  final String partnerLabel;
  final String left;
  final String right;
  final double closeness; // 0..1, feeds the in-sync score
  _Entry(
    this.prompt,
    this.selfPos,
    this.partnerPos, {
    this.left = 'Disagree',
    this.right = 'Agree',
    this.selfLabel = '',
    this.partnerLabel = '',
  }) : closeness = 1 - ((selfPos ?? 0) - (partnerPos ?? 0)).abs();
  const _Entry.choice(
    this.prompt,
    this.selfLabel,
    this.partnerLabel,
    this.closeness,
  ) : selfPos = null,
      partnerPos = null,
      left = '',
      right = '';
}

class _Results {
  final String name;
  final List<_Entry> entries;
  const _Results(this.name, this.entries);
  int get percent =>
      (100 * entries.fold(0.0, (s, e) => s + e.closeness) / entries.length)
          .round();
  int get close => entries.where((e) => e.closeness >= 0.75).length;
}

_Results _resultsFor(_Pack pack, List<Object?> answers) {
  final entries = <_Entry>[];
  for (var i = 0; i < pack.questions.length; i++) {
    final q = pack.questions[i];
    final mine = answers[i];
    final theirs = pack.partnerAnswers[i];
    switch (q.kind) {
      case _Kind.choice:
        entries.add(
          _Entry.choice(
            q.prompt,
            q.options[mine as int],
            q.options[theirs as int],
            mine == theirs ? 1 : 0,
          ),
        );
      case _Kind.slider:
        entries.add(
          _Entry(
            q.prompt,
            mine as double,
            theirs as double,
            left: q.left,
            right: q.right,
          ),
        );
      case _Kind.rank:
        final myOrder = mine as List<String>;
        final theirOrder = theirs as List<String>;
        for (final item in q.options) {
          final myRank = myOrder.indexOf(item);
          final theirRank = theirOrder.indexOf(item);
          entries.add(
            _Entry(
              item,
              1 - myRank / (q.options.length - 1),
              1 - theirRank / (q.options.length - 1),
              left: 'Last',
              right: 'First',
              selfLabel: 'You #${myRank + 1}',
              partnerLabel: '${Demo.partnerName} #${theirRank + 1}',
            ),
          );
        }
    }
  }
  return _Results(pack.name, entries);
}

// ----------------------------------------------------------------- chrome

Widget _backLink(BuildContext context, FColors colors, String label) {
  return Semantics(
    button: true,
    label: 'Back to $label',
    child: GestureDetector(
      onTap: () => Navigator.of(context).pop(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.chevron_left, size: 20, color: colors.mutedForeground),
          Text(
            label,
            style: Nest.ui(
              16,
              20,
              FontWeight.w700,
              color: colors.mutedForeground,
            ),
          ),
        ],
      ),
    ),
  );
}

Widget _eyebrow(FColors colors, String text) => Text(
  text.toUpperCase(),
  style: Nest.ui(
    12,
    16,
    FontWeight.w700,
    color: colors.mutedForeground,
  ).copyWith(letterSpacing: 1.1),
);

Widget _avatar(String initial, Color color, double size) => Container(
  width: size,
  height: size,
  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  alignment: Alignment.center,
  child: Text(
    initial,
    style: Nest.ui(size * 0.42, size * 0.5, FontWeight.w700, color: Nest.n0),
  ),
);

Widget _primaryButton(FColors colors, String label, VoidCallback? onPressed) =>
    FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: colors.foreground,
        foregroundColor: colors.background,
        disabledBackgroundColor: colors.muted,
        disabledForegroundColor: colors.mutedForeground,
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 15),
      ),
      child: Text(label, style: Nest.ui(16, 20, FontWeight.w600)),
    );

/// Standard game menu, top right, black sheet. No send feedback, by ruling.
class _GameMenu extends StatefulWidget {
  final String how;
  const _GameMenu({required this.how});

  @override
  State<_GameMenu> createState() => _GameMenuState();
}

class _GameMenuState extends State<_GameMenu> {
  bool _muted = false;

  void _say(String message) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
  );

  Future<void> _open() async {
    final action = await showDialog<String>(
      context: context,
      builder: (context) => Dialog(
        alignment: Alignment.topRight,
        insetPadding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
        backgroundColor: Nest.n900,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: SizedBox(
          width: 260,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _row(context, Icons.help_outline, 'How to play', 'how'),
                _row(
                  context,
                  Icons.volume_off_outlined,
                  'Mute sounds',
                  'mute',
                  trailing: _muted
                      ? const Icon(Icons.check, size: 19, color: Nest.n0)
                      : null,
                ),
                _row(context, Icons.history, 'Recent turns', 'recent'),
                _row(context, Icons.swap_horiz, 'Pass turn', 'pass'),
                _row(
                  context,
                  Icons.flag_outlined,
                  'Resign match',
                  'resign',
                  color: Nest.redDark,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'how':
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(
              'How to play',
              style: Nest.display(22, 27, FontWeight.w700),
            ),
            content: Text(widget.how, style: Nest.ui(15, 22, FontWeight.w500)),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Got it'),
              ),
            ],
          ),
        );
      case 'mute':
        setState(() => _muted = !_muted);
        _say(_muted ? 'Sounds muted.' : 'Sounds on.');
      case 'recent':
        _say(
          '${Demo.partnerName} answered last. Your answers stay sealed '
          'until you both finish.',
        );
      case 'pass':
        _say('Turn passed to ${Demo.partnerName}.');
        Navigator.of(context).pop();
      case 'resign':
        _say('Match resigned. ${Demo.partnerName} takes this one.');
        Navigator.of(context).pop();
    }
  }

  Widget _row(
    BuildContext context,
    IconData icon,
    String label,
    String action, {
    Color color = Nest.n0,
    Widget? trailing,
  }) => GestureDetector(
    onTap: () => Navigator.of(context).pop(action),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              label,
              style: Nest.ui(16, 20, FontWeight.w600, color: color),
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Semantics(
      button: true,
      label: 'Game menu',
      child: GestureDetector(
        onTap: _open,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: colors.muted,
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.more_horiz, size: 24, color: colors.foreground),
        ),
      ),
    );
  }
}

/// Header shared by play, waiting and results: back, progress, menu.
Widget _header(
  BuildContext context,
  FColors colors, {
  required String backLabel,
  String? progress,
  required String how,
}) => Row(
  children: [
    _backLink(context, colors, backLabel),
    const Spacer(),
    if (progress != null)
      Text(
        progress,
        style: Nest.ui(15, 20, FontWeight.w600, color: colors.mutedForeground),
      ),
    const SizedBox(width: 12),
    _GameMenu(how: how),
  ],
);

// ------------------------------------------------------------------- play

class _PlayPage extends StatefulWidget {
  final _Pack pack;
  const _PlayPage(this.pack);

  @override
  State<_PlayPage> createState() => _PlayPageState();
}

class _PlayPageState extends State<_PlayPage> {
  int _index = 0;
  late final List<Object?> _answers = [
    for (final q in widget.pack.questions)
      if (q.kind == _Kind.rank) List<String>.of(q.options) else null,
  ];

  _Q get _q => widget.pack.questions[_index];
  bool get _last => _index == widget.pack.questions.length - 1;
  bool get _answered => _answers[_index] != null;

  void _next() {
    if (!_last) {
      setState(() => _index++);
      return;
    }
    final pack = widget.pack;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => pack.partnerDone
            ? _ResultsPage(_resultsFor(pack, _answers), how: pack.how)
            : _WaitingPage(pack, _answers),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final pack = widget.pack;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(
                context,
                colors,
                backLabel: 'Quizzes',
                progress: '${_index + 1} of ${pack.questions.length}',
                how: pack.how,
              ),
              const SizedBox(height: 18),
              // Progress: one segment per question, filled in your colour.
              Row(
                children: [
                  for (var i = 0; i < pack.questions.length; i++) ...[
                    if (i > 0) const SizedBox(width: 6),
                    Expanded(
                      child: Container(
                        height: 5,
                        decoration: BoxDecoration(
                          color: i <= _index
                              ? Nest.partnerA(context)
                              : colors.muted,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 22),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _eyebrow(colors, pack.name),
                      const SizedBox(height: 8),
                      Text(
                        _q.prompt,
                        style: Nest.display(
                          28,
                          34,
                          FontWeight.w700,
                          color: colors.foreground,
                        ),
                      ),
                      const SizedBox(height: 24),
                      switch (_q.kind) {
                        _Kind.choice => _choice(colors),
                        _Kind.rank => _rank(colors),
                        _Kind.slider => _slider(colors),
                      },
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Icon(
                            Icons.lock_outline,
                            size: 17,
                            color: Nest.partnerBText(context),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              pack.partnerDone
                                  ? '${Demo.partnerName} finished already. '
                                        'Those answers stay hidden until you finish.'
                                  : '${Demo.partnerName} is ${pack.partnerProgress}. '
                                        'Your answers stay sealed until you both finish.',
                              style: Nest.ui(
                                14,
                                19,
                                FontWeight.w500,
                                color: colors.mutedForeground,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _primaryButton(
                colors,
                _last
                    ? (_q.kind == _Kind.rank ? 'Lock it in' : 'Seal my answers')
                    : 'Next',
                _answered ? _next : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _choice(FColors colors) {
    final picked = _answers[_index] as int?;
    return Column(
      children: [
        for (var i = 0; i < _q.options.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          Semantics(
            button: true,
            selected: picked == i,
            label: _q.options[i],
            child: GestureDetector(
              onTap: () => setState(() => _answers[_index] = i),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 15,
                ),
                decoration: BoxDecoration(
                  color: picked == i
                      ? Nest.partnerA(context).withValues(alpha: 0.12)
                      : colors.background,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: picked == i ? Nest.partnerA(context) : colors.border,
                    width: picked == i ? 1.5 : 1,
                  ),
                ),
                child: Row(
                  children: [
                    if (picked == i) ...[
                      _avatar(Demo.selfName[0], Nest.partnerA(context), 34),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Text(
                        _q.options[i],
                        style: Nest.ui(
                          16,
                          21,
                          FontWeight.w600,
                          color: colors.foreground,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _rank(FColors colors) {
    final order = _answers[_index] as List<String>;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: order.length,
          onReorderItem: (oldIndex, newIndex) => setState(() {
            order.insert(newIndex, order.removeAt(oldIndex));
          }),
          itemBuilder: (context, i) => Container(
            key: ValueKey(order[i]),
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
            decoration: BoxDecoration(
              color: colors.background,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: colors.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: i == 0
                        ? Nest.partnerA(context)
                        : Nest.partnerA(context).withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '${i + 1}',
                    style: Nest.ui(
                      14,
                      18,
                      FontWeight.w700,
                      color: i == 0 ? Nest.n0 : Nest.partnerAText(context),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    order[i],
                    style: Nest.ui(
                      16,
                      21,
                      FontWeight.w600,
                      color: colors.foreground,
                    ),
                  ),
                ),
                ReorderableDragStartListener(
                  index: i,
                  child: Icon(Icons.drag_handle, color: colors.mutedForeground),
                ),
              ],
            ),
          ),
        ),
        Text(
          'Drag to reorder. ${Demo.partnerName} ranks the same list, '
          'sealed until you both lock in.',
          style: Nest.ui(
            14,
            19,
            FontWeight.w500,
            color: colors.mutedForeground,
          ),
        ),
      ],
    );
  }

  Widget _slider(FColors colors) {
    final value = _answers[_index] as double?;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 18),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(28),
      ),
      child: Column(
        children: [
          _avatar(Demo.selfName[0], Nest.partnerA(context), 40),
          const SizedBox(height: 8),
          Text(
            value == null
                ? 'Slide to where you stand'
                : '${Demo.selfName} · ${(value * 100).round()}% '
                      '${_q.right.toLowerCase()}',
            style: Nest.ui(
              14,
              19,
              FontWeight.w600,
              color: colors.mutedForeground,
            ),
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: Nest.partnerA(context),
              inactiveTrackColor: colors.border,
              thumbColor: Nest.partnerA(context),
              overlayColor: Nest.partnerA(context).withValues(alpha: 0.14),
              trackHeight: 6,
            ),
            child: Slider(
              value: value ?? 0.5,
              onChanged: (v) => setState(() => _answers[_index] = v),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _q.left,
                style: Nest.ui(
                  14,
                  19,
                  FontWeight.w600,
                  color: colors.foreground,
                ),
              ),
              Text(
                _q.right,
                style: Nest.ui(
                  14,
                  19,
                  FontWeight.w600,
                  color: colors.foreground,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- waiting

/// Sealed state: names who it waits for and what happens next. No dead
/// end, no guilt, one opt-in nudge a day at most.
class _WaitingPage extends StatefulWidget {
  final _Pack pack;
  final List<Object?> answers;
  const _WaitingPage(this.pack, this.answers);

  @override
  State<_WaitingPage> createState() => _WaitingPageState();
}

class _WaitingPageState extends State<_WaitingPage> {
  bool _nudged = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final pack = widget.pack;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          children: [
            _header(context, colors, backLabel: 'Quizzes', how: pack.how),
            const SizedBox(height: 28),
            Center(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  _avatar(Demo.partnerName[0], Nest.partnerB(context), 76),
                  Positioned(
                    right: -6,
                    bottom: -6,
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: colors.foreground,
                        shape: BoxShape.circle,
                        border: Border.all(color: colors.background, width: 3),
                      ),
                      child: Icon(
                        Icons.lock,
                        size: 16,
                        color: colors.background,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            _eyebrow(colors, pack.name),
            const SizedBox(height: 8),
            Text(
              'Waiting for ${Demo.partnerName}',
              style: Nest.display(
                32,
                36,
                FontWeight.w800,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Your ${pack.questions.length} answers are sealed. '
              '${Demo.partnerName} is ${pack.partnerProgress} and cannot '
              'see them. The moment ${Demo.partnerName} finishes, both '
              'lists open together and you get your in-sync score.',
              style: Nest.ui(
                16,
                23,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: colors.muted,
                borderRadius: BorderRadius.circular(28),
              ),
              child: Column(
                children: [
                  _sealedRow(
                    colors,
                    Demo.selfName,
                    Nest.partnerA(context),
                    'Answered · sealed',
                    Icons.lock_outline,
                  ),
                  const SizedBox(height: 16),
                  _sealedRow(
                    colors,
                    Demo.partnerName,
                    Nest.partnerB(context),
                    'Still answering · ${pack.partnerProgress}',
                    Icons.hourglass_empty,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            _primaryButton(
              colors,
              _nudged ? 'Nudge sent' : 'Nudge ${Demo.partnerName}',
              _nudged ? null : () => setState(() => _nudged = true),
            ),
            const SizedBox(height: 10),
            Text(
              'One gentle nudge a day at most, and only because '
              '${Demo.partnerName} opted in.',
              textAlign: TextAlign.center,
              style: Nest.ui(
                13,
                18,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 18),
            Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  'Back to Quizzes',
                  style: Nest.ui(
                    15,
                    20,
                    FontWeight.w600,
                    color: colors.mutedForeground,
                  ),
                ),
              ),
            ),
            // shortcut: local demo only, so the results flow is reachable
            // before the backend can tell us the partner finished.
            Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).pushReplacement(
                  MaterialPageRoute(
                    builder: (_) => _ResultsPage(
                      _resultsFor(pack, widget.answers),
                      how: pack.how,
                    ),
                  ),
                ),
                child: Text(
                  'Demo: ${Demo.partnerName} finishes now',
                  style: Nest.ui(
                    13,
                    18,
                    FontWeight.w500,
                    color: colors.mutedForeground,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sealedRow(
    FColors colors,
    String name,
    Color color,
    String detail,
    IconData icon,
  ) => Row(
    children: [
      _avatar(name[0], color, 44),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              name,
              style: Nest.ui(16, 21, FontWeight.w700, color: colors.foreground),
            ),
            Text(
              detail,
              style: Nest.ui(
                14,
                19,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
          ],
        ),
      ),
      Icon(icon, size: 20, color: colors.mutedForeground),
    ],
  );
}

// ---------------------------------------------------------------- results

class _ResultsPage extends StatelessWidget {
  final _Results results;
  final String how;
  const _ResultsPage(this.results, {this.how = ''});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final percent = results.percent;
    final different = results.entries.length - results.close;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          children: [
            _header(
              context,
              colors,
              backLabel: 'Quizzes',
              how: how.isEmpty
                  ? 'Both of you answered apart. '
                        'The gauge is how close your answers landed.'
                  : how,
            ),
            const SizedBox(height: 14),
            Text(
              results.name,
              style: Nest.display(
                32,
                36,
                FontWeight.w800,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 20),
            _Gauge(percent: percent),
            const SizedBox(height: 8),
            Center(
              child: Text(
                '${results.close} close · $different different',
                style: Nest.ui(
                  15,
                  20,
                  FontWeight.w600,
                  color: colors.mutedForeground,
                ),
              ),
            ),
            const SizedBox(height: 26),
            _eyebrow(colors, 'Question breakdown'),
            const SizedBox(height: 6),
            for (final entry in results.entries) ...[
              _breakdownRow(context, colors, entry),
              Divider(height: 1, color: colors.border),
            ],
          ],
        ),
      ),
    );
  }

  Widget _breakdownRow(BuildContext context, FColors colors, _Entry e) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            e.prompt,
            style: Nest.ui(16, 22, FontWeight.w600, color: colors.foreground),
          ),
          const SizedBox(height: 12),
          if (e.selfPos != null) ...[
            _dotTrack(context, colors, e),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  e.left,
                  style: Nest.ui(
                    13,
                    18,
                    FontWeight.w500,
                    color: colors.mutedForeground,
                  ),
                ),
                if (e.selfLabel.isNotEmpty)
                  Text(
                    '${e.selfLabel} · ${e.partnerLabel}',
                    style: Nest.ui(
                      13,
                      18,
                      FontWeight.w600,
                      color: colors.mutedForeground,
                    ),
                  ),
                Text(
                  e.right,
                  style: Nest.ui(
                    13,
                    18,
                    FontWeight.w500,
                    color: colors.mutedForeground,
                  ),
                ),
              ],
            ),
          ] else ...[
            _answerLine(
              colors,
              Demo.selfName,
              Nest.partnerA(context),
              e.selfLabel,
            ),
            const SizedBox(height: 8),
            _answerLine(
              colors,
              Demo.partnerName,
              Nest.partnerB(context),
              e.partnerLabel,
            ),
            if (e.closeness == 1) ...[
              const SizedBox(height: 8),
              Text(
                'Same answer',
                style: Nest.ui(
                  13,
                  18,
                  FontWeight.w700,
                  color: Nest.partnerAText(context),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _answerLine(FColors colors, String name, Color color, String text) =>
      Row(
        children: [
          _avatar(name[0], color, 28),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: Nest.ui(15, 20, FontWeight.w500, color: colors.foreground),
            ),
          ),
        ],
      );

  /// Both partners on one track, each dot in their own colour.
  Widget _dotTrack(BuildContext context, FColors colors, _Entry e) {
    return SizedBox(
      height: 34,
      child: LayoutBuilder(
        builder: (context, constraints) {
          const dot = 30.0;
          double x(double pos) =>
              (constraints.maxWidth - dot) * pos.clamp(0.0, 1.0);
          return Stack(
            children: [
              Positioned(
                left: dot / 2,
                right: dot / 2,
                top: 15,
                child: Container(height: 4, color: colors.muted),
              ),
              Positioned(
                left: x(e.partnerPos!),
                top: 2,
                child: _avatar(
                  Demo.partnerName[0],
                  Nest.partnerB(context),
                  dot,
                ),
              ),
              Positioned(
                left: x(e.selfPos!),
                top: 2,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.background, width: 2),
                  ),
                  child: _avatar(
                    Demo.selfName[0],
                    Nest.partnerA(context),
                    dot - 4,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// In-sync gauge: one arc. Cobalt climbs the left half, tangerine the
/// right, meeting at the top with a hard join at 100%. Whatever the two
/// of you have not covered yet stays grey at the top. No gradient.
class _Gauge extends StatelessWidget {
  final int percent;
  const _Gauge({required this.percent});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Semantics(
      label: '$percent percent in sync',
      child: SizedBox(
        height: 190,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _GaugePainter(
                  fraction: percent / 100,
                  left: Nest.partnerA(context),
                  right: Nest.partnerB(context),
                  remainder: colors.muted,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 56),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$percent%',
                    style: Nest.display(
                      56,
                      60,
                      FontWeight.w800,
                      color: colors.foreground,
                    ),
                  ),
                  Text(
                    'In sync',
                    style: Nest.ui(
                      16,
                      21,
                      FontWeight.w600,
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  final double fraction; // 0..1 of the whole arc covered by both partners
  final Color left;
  final Color right;
  final Color remainder;
  const _GaugePainter({
    required this.fraction,
    required this.left,
    required this.right,
    required this.remainder,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 24.0;
    final radius = math.min(size.width / 2, size.height) - stroke / 2;
    final rect = Rect.fromCircle(
      center: Offset(size.width / 2, size.height - stroke / 2),
      radius: radius,
    );
    Paint arc(Color color) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.butt; // hard join where the halves meet

    // Grey remainder first: the full semicircle, left end to right end.
    canvas.drawArc(rect, math.pi, math.pi, false, arc(remainder));
    // Each partner covers half the score, climbing from their own end
    // toward the top. At 100% they meet at the top, colour to colour.
    final sweep = fraction.clamp(0.0, 1.0) * math.pi / 2;
    if (sweep > 0) {
      canvas.drawArc(rect, math.pi, sweep, false, arc(left));
      canvas.drawArc(rect, 2 * math.pi - sweep, sweep, false, arc(right));
    }
  }

  @override
  bool shouldRepaint(_GaugePainter old) =>
      fraction != old.fraction ||
      left != old.left ||
      right != old.right ||
      remainder != old.remainder;
}
