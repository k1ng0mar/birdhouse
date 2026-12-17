import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

// Game boards from batches 1 to 6. Most play locally; Four in a Row,
// Battleship, Guess Who and Maze Chase also play across two phones.
import 'game_boards.dart';
import 'game_boards2.dart';
import 'game_boards3.dart';
import 'game_boards4.dart';
import 'game_boards5.dart';
import 'game_boards6.dart';
import 'maze_chase.dart';
import 'quiz_pages.dart';
import 'theme.dart';
import 'api_client.dart';
import 'game_sync.dart';
import 'session.dart';
import 'widgets.dart';

/// Games, approved design 2026-12-15: the arcade tile grid with Quizzes
/// first opening its own section. The All / Your turn / Answered tabs live
/// in Quizzes only, never here.
/// Tiles open local boards or server-backed games. Invites and active games
/// with a two-phone board show as a card above the grid. Nothing on this page
/// claims a score that has not happened.
class GamesPage extends StatefulWidget {
  const GamesPage({super.key});

  @override
  State<GamesPage> createState() => _GamesPageState();
}

enum _Tone { black, cobalt, tangerine, muted }

class _Game {
  final String name;
  final String mode; // 'Co-op' or 'Versus'
  final _Tone tone;
  final IconData? icon;
  final String? glyph;
  final bool twoPhones;
  const _Game(
    this.name,
    this.mode,
    this.tone, {
    this.icon,
    this.glyph,
    this.twoPhones = false,
  });
}

const _games = [
  _Game('Pairfall', 'Co-op', _Tone.cobalt, icon: Icons.grid_on),
  _Game('2048', 'Co-op', _Tone.muted, glyph: '2048'),
  _Game(
    'Block Bloom',
    'Co-op',
    _Tone.tangerine,
    icon: Icons.local_florist,
  ),
  _Game('Charades', 'Co-op', _Tone.muted, icon: Icons.gesture),
  _Game(
    'Tower Together',
    'Co-op',
    _Tone.cobalt,
    icon: Icons.layers_outlined,
  ),
  _Game('Word Connect', 'Co-op', _Tone.muted, glyph: 'Aa'),
  _Game(
    'Shikaku',
    'Co-op',
    _Tone.cobalt,
    icon: Icons.dashboard_outlined,
  ),
  _Game('Crushwords', 'Versus', _Tone.tangerine, glyph: 'W'),
  _Game('Sling Puck', 'Versus', _Tone.muted, icon: Icons.adjust),
  _Game('Find the Match', 'Versus', _Tone.cobalt, icon: Icons.search),
  _Game(
    'Four in a Row',
    'Versus',
    _Tone.muted,
    glyph: '●●●●',
    twoPhones: true,
  ),
  _Game('Chess', 'Versus', _Tone.black, glyph: '♞'),
  _Game('Number Connect', 'Versus', _Tone.tangerine, glyph: '8'),
  _Game('Hangman', 'Versus', _Tone.muted, glyph: '_ _ _'),
  _Game(
    'Table Tennis',
    'Versus',
    _Tone.cobalt,
    icon: Icons.sports_tennis,
  ),
  _Game('Darts 301', 'Versus', _Tone.muted, glyph: '301'),
  _Game(
    'Dots and Boxes',
    'Versus',
    _Tone.tangerine,
    icon: Icons.grid_on,
  ),
  _Game(
    'Battleship',
    'Versus',
    _Tone.cobalt,
    icon: Icons.directions_boat,
    twoPhones: true,
  ),
  _Game(
    'Guess Who?',
    'Versus',
    _Tone.muted,
    icon: Icons.face,
    twoPhones: true,
  ),
  _Game(
    'Maze Chase',
    'Versus',
    _Tone.black,
    icon: Icons.blur_circular,
    twoPhones: true,
  ),
];

class _GamesPageState extends State<GamesPage> with WidgetsBindingObserver {
  List<GameInfo> _invites = const [];
  List<GameInfo> _opens = const [];
  List<GameTally> _tallies = const [];
  StreamSubscription<Map<String, dynamic>>? _ws;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!api.configured || !Couple.paired) return;
    _ws = api.wsEvents().listen((msg) {
      if (msg['type'] == 'game') unawaited(_refresh());
    });
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_ws != null) {
      _ws!.cancel();
      api.releaseWs();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _ws != null) {
      unawaited(_refresh());
    }
  }

  void _say(String message) {
    if (mounted) showToast(context, message);
  }

  /// Invites and open games of the kinds this build can play from two
  /// phones. A card for a pass-and-play board would open nothing, so it
  /// stays off until that board's batch lands.
  Future<void> _refresh() async {
    try {
      final invited = await api.gamesList(status: 'invited');
      final active = await api.gamesList(status: 'active');
      if (!mounted) return;
      setState(() {
        _invites = [
          for (final g in invited)
            if (_linkable(g.kind)) g,
        ];
        _opens = [
          for (final g in active)
            if (_linkable(g.kind)) g,
        ];
      });
    } on ApiException {
      // The tiles still work offline; the card simply is not shown.
    }
    try {
      final summary = await api.gamesSummary();
      if (!mounted) return;
      setState(
        () => _tallies = [
          for (final t in summary)
            if (t.played > 0) t,
        ],
      );
    } on ApiException {
      // Scores stay hidden; they are never invented.
    }
  }

  Future<void> _accept(GameInfo g) async {
    if (_busy) return;
    _busy = true;
    try {
      await _play(g.kind, await GameLink.join(g.id));
    } on ApiException catch (e) {
      _say(e.message);
    } finally {
      _busy = false;
    }
  }

  Future<void> _openGame(GameInfo g) async {
    if (_busy) return;
    _busy = true;
    try {
      await _play(g.kind, await GameLink.open(g.id));
    } on ApiException catch (e) {
      _say(e.message);
    } finally {
      _busy = false;
    }
  }

  Future<void> _play(String kind, GameLink link) async {
    final page = _linkedPage(kind, link);
    if (page == null || !mounted) {
      link.close();
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (mounted) unawaited(_refresh());
  }

  Future<void> _decline(GameInfo g) async {
    try {
      await api.gameDecline(g.id);
    } on ApiException catch (e) {
      _say(e.message);
    }
    if (mounted) unawaited(_refresh());
  }

  Future<void> _cancel(GameInfo g) async {
    try {
      await api.gameCancel(g.id);
    } on ApiException catch (e) {
      _say(e.message);
    }
    if (mounted) unawaited(_refresh());
  }

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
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
                'Twenty games plus quizzes for two. Live, or take turns.',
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
        if (_invites.isNotEmpty || _opens.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
            child: Column(
              children: [
                for (final g in _invites) ...[
                  _card(context, g, invited: true),
                  const SizedBox(height: 12),
                ],
                for (final g in _opens) ...[
                  _card(context, g, invited: false),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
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
                sublabel: api.configured
                    ? 'Packs from your server'
                    : 'Needs a server',
                tone: _Tone.black,
                glyph: '?',
                onTap: () => _open(const QuizzesPage()),
              ),
              for (final game in _games)
                _Tile(
                  name: game.name,
                  sublabel: game.twoPhones
                      ? '${game.mode} · two phones'
                      : '${game.mode} · pass and play',
                  tone: game.tone,
                  icon: game.icon,
                  glyph: game.glyph,
                  onTap: () {
                    final page = _pageFor(game.name);
                    if (page != null) _open(page);
                  },
                ),
            ],
          ),
        ),
        if (_tallies.isNotEmpty) ...[
          const SizedBox(height: 22),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Running scores',
                  style: Nest.display(
                    24,
                    28,
                    FontWeight.w800,
                    color: colors.foreground,
                  ),
                ),
                const SizedBox(height: 6),
                for (final t in _tallies) ...[
                  _scoreRow(colors, t),
                  Divider(height: 1, color: colors.border),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: 18),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            'Four in a Row, Battleship and Guess Who sync turns across two '
            'phones. Maze Chase is live on both at once. The other sixteen '
            'are pass-and-play on one phone.',
            textAlign: TextAlign.center,
            style: Nest.ui(
              13,
              18,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
        ),
      ],
    );
  }

  /// One game's finished games, from the server's /v1/games/summary.
  Widget _scoreRow(FColors colors, GameTally t) {
    final line = [
      '${t.played} played',
      'You ${t.myWins}',
      '${Couple.partnerName} ${t.partnerWins}',
      if (t.draws > 0) '${t.draws} drawn',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _titleOf(t.kind),
            style: Nest.ui(15, 20, FontWeight.w700, color: colors.foreground),
          ),
          const SizedBox(height: 2),
          Text(
            line,
            style: Nest.ui(
              13,
              18,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
        ],
      ),
    );
  }

  /// An invite to answer or an open game to continue, above the tiles.
  Widget _card(BuildContext context, GameInfo g, {required bool invited}) {
    final colors = context.theme.colors;
    final waiting = invited && g.mine;
    // Maze Chase is played live on both phones at once, so "your move" and
    // "setup in progress" never apply to it.
    final live = g.kind == 'maze_chase';
    final line = invited
        ? (waiting
              ? 'Waiting for ${Couple.partnerName} to accept '
                    '${_titleOf(g.kind)}.'
              : '${Couple.partnerName} invited you to ${_titleOf(g.kind)}.')
        : live
        ? '${_titleOf(g.kind)} is live. Both phones in at once.'
        : (g.state['phase'] == 'setup'
              ? 'Setup in progress for ${_titleOf(g.kind)}.'
              : g.myTurn
              ? 'Your move in ${_titleOf(g.kind)}.'
              : '${Couple.partnerName} is taking their turn in '
                    '${_titleOf(g.kind)}.');
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(26),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            invited ? 'Game invite' : 'Game in play',
            style: Nest.ui(
              13,
              17,
              FontWeight.w700,
              color: colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            line,
            style: Nest.ui(16, 21, FontWeight.w600, color: colors.foreground),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: invited
                ? (waiting
                      ? [
                          _pill(
                            context,
                            'Cancel invite',
                            () => _cancel(g),
                            tone: Nest.redDark,
                          ),
                        ]
                      : [
                          _pill(context, 'Decline', () => _decline(g)),
                          const SizedBox(width: 8),
                          _pill(
                            context,
                            'Accept',
                            () => _accept(g),
                            filled: true,
                          ),
                        ])
                : [
                    _pill(
                      context,
                      g.myTurn || live ? 'Play' : 'Open',
                      () => _openGame(g),
                      filled: true,
                    ),
                  ],
          ),
        ],
      ),
    );
  }

  Widget _pill(
    BuildContext context,
    String label,
    VoidCallback onTap, {
    bool filled = false,
    Color? tone,
  }) {
    final colors = context.theme.colors;
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          // §17: touch targets are at least 48 high.
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          decoration: BoxDecoration(
            color: filled ? colors.foreground : colors.background,
            borderRadius: BorderRadius.circular(999),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: Nest.ui(
              15,
              19,
              FontWeight.w700,
              color: filled ? colors.background : (tone ?? colors.foreground),
            ),
          ),
        ),
      ),
    );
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

/// The board behind a game tile. Every game in `_games` has one; a name with
/// no board opens nothing instead of a stand-in screen.
Widget? _pageFor(String name) => switch (name) {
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
  'Battleship' => const BattleshipPage(),
  'Guess Who?' => const GuessWhoPage(),
  'Maze Chase' => const MazeChasePage(),
  _ => null,
};

/// Kinds with a linked two-phone board; other game invites stay hidden until
/// their board can be opened here.
bool _linkable(String kind) =>
    kind == 'four_in_a_row' ||
    kind == 'battleship' ||
    kind == 'guess_who' ||
    kind == 'maze_chase';

/// The board for a server-linked kind, or null when it is not available.
Widget? _linkedPage(String kind, GameLink link) => switch (kind) {
  'four_in_a_row' => FourInRowPage(link: link),
  'battleship' => BattleshipPage(link: link),
  'guess_who' => GuessWhoPage(link: link),
  'maze_chase' => MazeChasePage(link: link),
  _ => null,
};

/// Server kinds (GAME_KINDS in server/src/house.rs) by display name.
const _kindTitles = {
  'pairfall': 'Pairfall',
  '2048': '2048',
  'block_bloom': 'Block Bloom',
  'charades': 'Charades',
  'tower_together': 'Tower Together',
  'four_in_a_row': 'Four in a Row',
  'sling_puck': 'Sling Puck',
  'crushwords': 'Crushwords',
  'find_the_match': 'Find the Match',
  'chess': 'Chess',
  'dots_and_boxes': 'Dots and Boxes',
  'number_connect': 'Number Connect',
  'hangman': 'Hangman',
  'table_tennis': 'Table Tennis',
  'darts_301': 'Darts 301',
  'word_connect': 'Word Connect',
  'shikaku': 'Shikaku',
  'battleship': 'Battleship',
  'guess_who': 'Guess Who?',
  'maze_chase': 'Maze Chase',
};

String _titleOf(String kind) => _kindTitles[kind] ?? kind;
