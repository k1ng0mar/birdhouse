import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'demo_data.dart';
// game-boards batch 1 wiring (coordinator: keep this import + tile switch)
import 'game_boards.dart';
// game-boards batch 2 wiring (coordinator: keep this import + tile switch)
import 'game_boards2.dart';
import 'game_boards3.dart';
import 'game_boards4.dart';
import 'game_boards5.dart';
// quiz-pages wiring (coordinator: keep this import + the pack onTap below)
import 'quiz_pages.dart';
import 'theme.dart';

/// Games, approved design 2026-12-15: waiting cards carousel on top, then
/// the arcade tile grid with Quizzes first opening its own section. The
/// All / Your turn / Answered tabs live in Quizzes only, never here.
/// shortcut: waiting state, scores and boards are local placeholders, wire
/// to the Rust realtime backend when it lands; each board arrives in its
/// own slice behind the stub page below.
class GamesPage extends StatefulWidget {
  const GamesPage({super.key});

  @override
  State<GamesPage> createState() => _GamesPageState();
}

enum _Tone { black, cobalt, tangerine, muted }

class _Game {
  final String name;
  final String mode; // 'Co-op' or 'Versus'
  final String detail;
  final _Tone tone;
  final IconData? icon;
  final String? glyph;
  const _Game(
    this.name,
    this.mode,
    this.detail,
    this.tone, {
    this.icon,
    this.glyph,
  });
}

const _games = [
  _Game('Pairfall', 'Co-op', 'best 12,480', _Tone.cobalt, icon: Icons.grid_on),
  _Game('2048', 'Co-op', 'shared board', _Tone.muted, glyph: '2048'),
  _Game(
    'Block Bloom',
    'Co-op',
    'level 9',
    _Tone.tangerine,
    icon: Icons.local_florist,
  ),
  _Game('Charades', 'Co-op', 'act it out', _Tone.muted, icon: Icons.gesture),
  _Game(
    'Tower Together',
    'Co-op',
    'best 23 high',
    _Tone.cobalt,
    icon: Icons.layers_outlined,
  ),
  _Game('Word Connect', 'Co-op', 'one letter wheel', _Tone.muted, glyph: 'Aa'),
  _Game(
    'Shikaku',
    'Co-op',
    'rectangles together',
    _Tone.cobalt,
    icon: Icons.dashboard_outlined,
  ),
  _Game('Crushwords', 'Versus', 'you lead 3–2', _Tone.tangerine, glyph: 'W'),
  _Game(
    'Sling Puck',
    'Versus',
    '${Demo.partnerName} leads 2–1',
    _Tone.muted,
    icon: Icons.adjust,
  ),
  _Game(
    'Find the Match',
    'Versus',
    'memory race',
    _Tone.cobalt,
    icon: Icons.search,
  ),
  _Game('Four in a Row', 'Versus', 'your move', _Tone.muted, glyph: '●●●●'),
  _Game('Chess', 'Versus', 'no clock', _Tone.black, glyph: '♞'),
  _Game('Number Connect', 'Versus', 'merge race', _Tone.tangerine, glyph: '8'),
  _Game(
    'Hangman',
    'Versus',
    '${Demo.partnerName} sets the word',
    _Tone.muted,
    glyph: '_ _ _',
  ),
  _Game(
    'Table Tennis',
    'Versus',
    'live rally',
    _Tone.cobalt,
    icon: Icons.sports_tennis,
  ),
  _Game('Darts 301', 'Versus', 'first to zero', _Tone.muted, glyph: '301'),
  _Game(
    'Dots and Boxes',
    'Versus',
    '6 × 6 board',
    _Tone.tangerine,
    icon: Icons.grid_on,
  ),
];

class _GamesPageState extends State<GamesPage> {
  final _carousel = PageController(viewportFraction: 0.88);
  int _page = 0;
  int _wyrPick = 0;
  bool _inviteDismissed = false;

  @override
  void dispose() {
    _carousel.dispose();
    super.dispose();
  }

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final waiting = <Widget>[
      _wouldYouRather(colors),
      if (!_inviteDismissed) _invite(colors),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 32),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Games',
                style: Nest.display(
                  32,
                  36,
                  FontWeight.w800,
                  color: colors.foreground,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Seventeen games plus quizzes for two. Live, or take turns.',
                style: Nest.ui(
                  15,
                  20,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        if (waiting.length == 1)
          // One waiting: full width, no dots.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: SizedBox(height: 316, child: waiting.single),
          )
        else ...[
          SizedBox(
            height: 316,
            child: PageView.builder(
              controller: _carousel,
              padEnds: false,
              itemCount: waiting.length,
              onPageChanged: (i) => setState(() => _page = i),
              itemBuilder: (_, i) => Padding(
                padding: EdgeInsets.fromLTRB(24, 0, 6, 0),
                child: waiting[i],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < waiting.length; i++)
                Container(
                  width: 8,
                  height: 8,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i == _page ? colors.foreground : Nest.n300,
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 1.12,
            children: [
              _Tile(
                name: 'Quizzes',
                sublabel: '2 waiting on you',
                tone: _Tone.black,
                glyph: '?',
                onTap: () => _open(const _QuizzesPage()),
              ),
              for (final game in _games)
                _Tile(
                  name: game.name,
                  sublabel: '${game.mode} · ${game.detail}',
                  tone: game.tone,
                  icon: game.icon,
                  glyph: game.glyph,
                  // game-boards batches 1 to 5: real boards for all
                  // seventeen, all boards playable locally.
                  onTap: () => _open(switch (game.name) {
                    'Four in a Row' => const FourInRowPage(),
                    'Find the Match' => const FindMatchPage(),
                    'Dots and Boxes' => const DotsBoxesPage(),
                    'Tower Together' => const TowerTogetherPage(),
                    '2048' => const Game2048Page(),
                    'Block Bloom' => const BlockBloomPage(),
                    'Hangman' => const HangmanPage(),
                    'Number Connect' => const NumberConnectPage(),
                    'Pairfall' => const PairfallPage(),
                    'Charades' => const CharadesPage(),
                    'Word Connect' => const WordConnectPage(),
                    'Darts 301' => const Darts301Page(),
                    'Crushwords' => const CrushwordsPage(),
                    'Sling Puck' => const SlingPuckPage(),
                    'Table Tennis' => const TableTennisPage(),
                    'Chess' => const ChessPage(),
                    'Shikaku' => const ShikakuPage(),
                    _ => _StubPage(
                      title: game.name,
                      eyebrow: game.mode,
                      backLabel: 'Games',
                      glyph: game.glyph,
                      icon: game.icon,
                      note:
                          'The board lands in its own slice. '
                          'You and ${Demo.partnerName} will play it here.',
                      showMenu: true,
                    ),
                  }),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _waitingCard(FColors colors, List<Widget> children) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: colors.foreground, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  Widget _eyebrow(FColors colors, String text) => Text(
    text,
    style: Nest.ui(
      12,
      16,
      FontWeight.w700,
      color: colors.mutedForeground,
    ).copyWith(letterSpacing: 1.1),
  );

  Widget _wouldYouRather(FColors colors) {
    const options = ['Treehouse. Obviously.', 'Boat, and I get to name it'];
    return _waitingCard(colors, [
      _eyebrow(
        colors,
        'WOULD YOU RATHER · ${Demo.partnerName.toUpperCase()} IS WAITING',
      ),
      const SizedBox(height: 12),
      Text(
        'Live in a treehouse for a year, or on a boat for a year?',
        style: Nest.display(24, 30, FontWeight.w700, color: colors.foreground),
      ),
      const Spacer(),
      for (var i = 0; i < options.length; i++) ...[
        if (i > 0) const SizedBox(height: 10),
        GestureDetector(
          onTap: () => setState(() => _wyrPick = i),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: _wyrPick == i
                  ? Nest.partnerA(context).withValues(alpha: 0.12)
                  : colors.background,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: _wyrPick == i ? Nest.partnerA(context) : colors.border,
                width: _wyrPick == i ? 1.5 : 1,
              ),
            ),
            child: Row(
              children: [
                if (_wyrPick == i) ...[
                  _Avatar(
                    initial: Demo.selfName[0],
                    color: Nest.partnerA(context),
                    size: 34,
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Text(
                    options[i],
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
      ],
    ]);
  }

  Widget _invite(FColors colors) {
    return _waitingCard(colors, [
      _eyebrow(colors, 'CHESS · ${Demo.partnerName.toUpperCase()} INVITED YOU'),
      const SizedBox(height: 12),
      Text(
        'A rematch, no clock.',
        style: Nest.display(24, 30, FontWeight.w700, color: colors.foreground),
      ),
      const SizedBox(height: 8),
      Text(
        '${Demo.partnerName} set up the board and is waiting on your first move.',
        style: Nest.ui(15, 21, FontWeight.w500, color: colors.mutedForeground),
      ),
      const Spacer(),
      Row(
        children: [
          FilledButton(
            onPressed: () => _open(
              const _StubPage(
                title: 'Chess',
                eyebrow: 'Versus',
                backLabel: 'Games',
                glyph: '♞',
                note: 'The board lands in its own slice.',
                showMenu: true,
              ),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: colors.foreground,
              foregroundColor: colors.background,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 13),
            ),
            child: Text('Accept', style: Nest.ui(15, 19, FontWeight.w600)),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () => setState(() => _inviteDismissed = true),
            child: Text(
              'Later',
              style: Nest.ui(
                15,
                19,
                FontWeight.w600,
                color: colors.mutedForeground,
              ),
            ),
          ),
        ],
      ),
    ]);
  }
}

class _Tile extends StatelessWidget {
  final String name;
  final String sublabel;
  final _Tone tone;
  final IconData? icon;
  final String? glyph;
  final VoidCallback onTap;
  const _Tile({
    required this.name,
    required this.sublabel,
    required this.tone,
    this.icon,
    this.glyph,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final (background, foreground) = switch (tone) {
      _Tone.black => (colors.foreground, colors.background),
      _Tone.cobalt => (Nest.partnerA(context), Nest.n0),
      _Tone.tangerine => (Nest.partnerB(context), Nest.n900),
      _Tone.muted => (colors.muted, colors.foreground),
    };
    return Semantics(
      button: true,
      label: '$name, $sublabel',
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(26),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (icon != null)
                Icon(icon, size: 30, color: foreground)
              else
                Text(
                  glyph ?? '',
                  maxLines: 1,
                  style: Nest.display(
                    glyph == '2048' || glyph == '301' ? 34 : 30,
                    36,
                    FontWeight.w800,
                    color: foreground,
                  ),
                ),
              const Spacer(),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Nest.display(19, 23, FontWeight.w700, color: foreground),
              ),
              const SizedBox(height: 2),
              Text(
                sublabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Nest.ui(
                  13,
                  17,
                  FontWeight.w500,
                  color: foreground.withValues(alpha: 0.72),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  final String initial;
  final Color color;
  final double size;
  const _Avatar({
    required this.initial,
    required this.color,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: Nest.ui(
          size * 0.42,
          size * 0.5,
          FontWeight.w700,
          color: Nest.n0,
        ),
      ),
    );
  }
}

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

/// Quizzes section: pushed route, so no nav bar inside. The tabs live here
/// and only here. Pack content is universal by ruling: culture can be the
/// subject of a question, never a prerequisite for answering it.
class _QuizzesPage extends StatefulWidget {
  const _QuizzesPage();

  @override
  State<_QuizzesPage> createState() => _QuizzesPageState();
}

enum _QuizFilter { all, yourTurn, answered }

class _Pack {
  final String name;
  final String detail;
  final String glyph;
  final _QuizFilter status; // yourTurn, answered, or all for untouched
  final _Tone tone;
  const _Pack(this.name, this.detail, this.glyph, this.status, this.tone);
}

const _packs = [
  _Pack(
    'Guess My Answer',
    '${Demo.partnerName} answered 4 of 5 · your turn',
    '?',
    _QuizFilter.yourTurn,
    _Tone.tangerine,
  ),
  _Pack(
    'Rank It',
    'Weekend plans, drag into order',
    '1–4',
    _QuizFilter.yourTurn,
    _Tone.cobalt,
  ),
  _Pack(
    'How Much Would It Take?',
    'Put a price on the challenge',
    '?!',
    _QuizFilter.all,
    _Tone.muted,
  ),
  _Pack(
    'Relationship Rules',
    'Answered · 82% in sync',
    '82%',
    _QuizFilter.answered,
    _Tone.muted,
  ),
  _Pack(
    'Never Have I Ever',
    '14 questions · 6 min',
    'Aa',
    _QuizFilter.all,
    _Tone.muted,
  ),
  _Pack(
    'Agree or Disagree',
    '18 questions · 9 min',
    '✓ ✕',
    _QuizFilter.all,
    _Tone.muted,
  ),
];

class _QuizzesPageState extends State<_QuizzesPage> {
  _QuizFilter _filter = _QuizFilter.all;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final packs = _filter == _QuizFilter.all
        ? _packs
        : _packs.where((p) => p.status == _filter).toList();
    const tabs = [
      (_QuizFilter.all, 'All'),
      (_QuizFilter.yourTurn, 'Your turn · 2'),
      (_QuizFilter.answered, 'Answered'),
    ];
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          children: [
            _backLink(context, colors, 'Games'),
            const SizedBox(height: 14),
            Text(
              'Quizzes',
              style: Nest.display(
                32,
                36,
                FontWeight.w800,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Answer apart. See each other after.',
              style: Nest.ui(
                15,
                20,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: colors.muted,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                children: [
                  for (final (filter, label) in tabs)
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() => _filter = filter),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          decoration: BoxDecoration(
                            color: _filter == filter
                                ? colors.foreground
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            label,
                            maxLines: 1,
                            style: Nest.ui(
                              14,
                              18,
                              FontWeight.w600,
                              color: _filter == filter
                                  ? colors.background
                                  : colors.mutedForeground,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            for (final pack in packs) ...[
              _packRow(colors, pack),
              Divider(height: 1, color: colors.border),
            ],
          ],
        ),
      ),
    );
  }

  Widget _packRow(FColors colors, _Pack pack) {
    final (background, foreground) = switch (pack.tone) {
      _Tone.cobalt => (
        Nest.partnerA(context).withValues(alpha: 0.14),
        Nest.partnerAText(context),
      ),
      _Tone.tangerine => (
        Nest.partnerB(context).withValues(alpha: 0.16),
        Nest.partnerBText(context),
      ),
      _ => (colors.muted, colors.foreground),
    };
    return GestureDetector(
      // quiz-pages wiring: packs open their play/results pages.
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => quizPageForPack(pack.name))),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(
          children: [
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(18),
              ),
              alignment: Alignment.center,
              child: Text(
                pack.glyph,
                style: Nest.display(20, 24, FontWeight.w800, color: foreground),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    pack.name,
                    style: Nest.display(
                      19,
                      24,
                      FontWeight.w700,
                      color: colors.foreground,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    pack.detail,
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
            Icon(Icons.chevron_right, color: colors.mutedForeground),
          ],
        ),
      ),
    );
  }
}

/// Minimal stand-in until a board or pack gets its own slice. Pushed route,
/// so no nav bar inside. Games carry the standard menu, top right.
class _StubPage extends StatefulWidget {
  final String title;
  final String eyebrow;
  final String backLabel;
  final String note;
  final String? glyph;
  final IconData? icon;
  final bool showMenu;
  const _StubPage({
    required this.title,
    required this.eyebrow,
    required this.backLabel,
    required this.note,
    this.glyph,
    this.icon,
    this.showMenu = false,
  });

  @override
  State<_StubPage> createState() => _StubPageState();
}

class _StubPageState extends State<_StubPage> {
  bool _muted = false;

  void _say(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _menu() async {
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
                _menuRow(context, Icons.help_outline, 'How to play', 'how'),
                _menuRow(
                  context,
                  Icons.volume_off_outlined,
                  'Mute sounds',
                  'mute',
                  trailing: _muted
                      ? const Icon(Icons.check, size: 19, color: Nest.n0)
                      : null,
                ),
                _menuRow(context, Icons.history, 'Recent turns', 'recent'),
                _menuRow(context, Icons.swap_horiz, 'Pass turn', 'pass'),
                _menuRow(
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
        _say('How to play lands with the board.');
      case 'mute':
        setState(() => _muted = !_muted);
        _say(_muted ? 'Sounds muted.' : 'Sounds on.');
      case 'recent':
        _say('No turns yet. The first one is yours.');
      case 'pass':
        _say('Turn passed to ${Demo.partnerName}.');
      case 'resign':
        _say('Match resigned. ${Demo.partnerName} takes this one.');
    }
  }

  Widget _menuRow(
    BuildContext context,
    IconData icon,
    String label,
    String action, {
    Color color = Nest.n0,
    Widget? trailing,
  }) {
    return GestureDetector(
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
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _backLink(context, colors, widget.backLabel),
                  const Spacer(),
                  if (widget.showMenu)
                    Semantics(
                      button: true,
                      label: 'Game menu',
                      child: GestureDetector(
                        onTap: _menu,
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: colors.muted,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.more_horiz,
                            size: 24,
                            color: colors.foreground,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              Text(
                widget.eyebrow.toUpperCase(),
                style: Nest.ui(
                  12,
                  16,
                  FontWeight.w700,
                  color: colors.mutedForeground,
                ).copyWith(letterSpacing: 1.1),
              ),
              const SizedBox(height: 6),
              Text(
                widget.title,
                style: Nest.display(
                  32,
                  36,
                  FontWeight.w800,
                  color: colors.foreground,
                ),
              ),
              const SizedBox(height: 20),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: colors.muted,
                    borderRadius: BorderRadius.circular(28),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (widget.icon != null)
                        Icon(
                          widget.icon,
                          size: 56,
                          color: colors.mutedForeground,
                        )
                      else
                        Text(
                          widget.glyph ?? '',
                          style: Nest.display(
                            52,
                            56,
                            FontWeight.w800,
                            color: colors.mutedForeground,
                          ),
                        ),
                      const SizedBox(height: 16),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Text(
                          widget.note,
                          textAlign: TextAlign.center,
                          style: Nest.ui(
                            15,
                            21,
                            FontWeight.w500,
                            color: colors.mutedForeground,
                          ),
                        ),
                      ),
                    ],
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
