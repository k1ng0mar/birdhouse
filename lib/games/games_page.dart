import 'dart:async';

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../quiz_pages.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'battleship.dart';
import 'block_bloom.dart';
import 'charades.dart';
import 'chess.dart';
import 'crushwords.dart';
import 'darts_301.dart';
import 'dots_and_boxes.dart';
import 'find_the_match.dart';
import 'four_in_a_row.dart';
import 'game_2048.dart';
import 'game_link.dart';
import 'guess_who.dart';
import 'hangman.dart';
import 'maze_chase.dart';
import 'number_connect.dart';
import 'pairfall.dart';
import 'shikaku.dart';
import 'sling_puck.dart';
import 'table_tennis.dart';
import 'tower_together.dart';
import 'word_connect.dart';

/// Games: the arcade tile grid with Quizzes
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

/// One game: its server kind (GAME_KINDS in server/src/house.rs), the tile,
/// and the board it opens. Every board is shared with the partner.
class _Game {
  final String kind;
  final String name;
  final String mode; // 'Co-op' or 'Versus'
  final _Tone tone;
  final IconData? icon;
  final String? glyph;
  final Widget Function() page;
  final Widget Function(GameLink link)? linked;
  const _Game(
    this.kind,
    this.name,
    this.mode,
    this.tone, {
    required this.page,
    this.icon,
    this.glyph,
    this.linked,
  });

  bool get twoPhones => linked != null;
}

final _games = [
  _Game(
    'pairfall',
    'Pairfall',
    'Co-op',
    _Tone.cobalt,
    icon: Icons.grid_on,
    page: PairfallPage.new,
    linked: _pairfallPageLinked,
  ),
  _Game(
    '2048',
    '2048',
    'Co-op',
    _Tone.muted,
    glyph: '2048',
    page: Game2048Page.new,
    linked: _game2048PageLinked,
  ),
  _Game(
    'block_bloom',
    'Block Bloom',
    'Co-op',
    _Tone.tangerine,
    icon: Icons.local_florist,
    page: BlockBloomPage.new,
    linked: _blockBloomPageLinked,
  ),
  _Game(
    'charades',
    'Charades',
    'Co-op',
    _Tone.muted,
    icon: Icons.gesture,
    page: CharadesPage.new,
    linked: _charadesPageLinked,
  ),
  _Game(
    'tower_together',
    'Tower Together',
    'Co-op',
    _Tone.cobalt,
    icon: Icons.layers_outlined,
    page: TowerTogetherPage.new,
    linked: _towerTogetherPageLinked,
  ),
  _Game(
    'word_connect',
    'Word Connect',
    'Co-op',
    _Tone.muted,
    glyph: 'Aa',
    page: WordConnectPage.new,
    linked: _wordConnectPageLinked,
  ),
  _Game(
    'shikaku',
    'Shikaku',
    'Co-op',
    _Tone.cobalt,
    icon: Icons.dashboard_outlined,
    page: ShikakuPage.new,
    linked: _shikakuPageLinked,
  ),
  _Game(
    'crushwords',
    'Crushwords',
    'Versus',
    _Tone.tangerine,
    glyph: 'W',
    page: CrushwordsPage.new,
    linked: _crushwordsPageLinked,
  ),
  _Game(
    'sling_puck',
    'Sling Puck',
    'Versus',
    _Tone.muted,
    icon: Icons.adjust,
    page: SlingPuckPage.new,
    linked: _slingPuckPageLinked,
  ),
  _Game(
    'find_the_match',
    'Find the Match',
    'Versus',
    _Tone.cobalt,
    icon: Icons.search,
    page: FindMatchPage.new,
    linked: _findMatchPageLinked,
  ),
  _Game(
    'four_in_a_row',
    'Four in a Row',
    'Versus',
    _Tone.muted,
    glyph: '●●●●',
    page: FourInRowPage.new,
    linked: _fourInRowPageLinked,
  ),
  _Game(
    'chess',
    'Chess',
    'Versus',
    _Tone.black,
    glyph: '♞',
    page: ChessPage.new,
    linked: _chessPageLinked,
  ),
  _Game(
    'number_connect',
    'Number Connect',
    'Versus',
    _Tone.tangerine,
    glyph: '8',
    page: NumberConnectPage.new,
    linked: _numberConnectPageLinked,
  ),
  _Game(
    'hangman',
    'Hangman',
    'Versus',
    _Tone.muted,
    glyph: '_ _ _',
    page: HangmanPage.new,
    linked: _hangmanPageLinked,
  ),
  _Game(
    'table_tennis',
    'Table Tennis',
    'Versus',
    _Tone.cobalt,
    icon: Icons.sports_tennis,
    page: TableTennisPage.new,
    linked: _tableTennisPageLinked,
  ),
  _Game(
    'darts_301',
    'Darts 301',
    'Versus',
    _Tone.muted,
    glyph: '301',
    page: Darts301Page.new,
    linked: _darts301PageLinked,
  ),
  _Game(
    'dots_and_boxes',
    'Dots and Boxes',
    'Versus',
    _Tone.tangerine,
    icon: Icons.grid_on,
    page: DotsBoxesPage.new,
    linked: _dotsBoxesPageLinked,
  ),
  _Game(
    'battleship',
    'Battleship',
    'Versus',
    _Tone.cobalt,
    icon: Icons.directions_boat,
    page: BattleshipPage.new,
    linked: _battleshipPageLinked,
  ),
  _Game(
    'guess_who',
    'Guess Who?',
    'Versus',
    _Tone.muted,
    icon: Icons.face,
    page: GuessWhoPage.new,
    linked: _guessWhoPageLinked,
  ),
  _Game(
    'maze_chase',
    'Maze Chase',
    'Versus',
    _Tone.black,
    icon: Icons.blur_circular,
    page: MazeChasePage.new,
    linked: _mazeChasePageLinked,
  ),
];

Widget _fourInRowPageLinked(GameLink link) => FourInRowPage(link: link);
Widget _charadesPageLinked(GameLink link) => CharadesPage(link: link);
Widget _slingPuckPageLinked(GameLink link) => SlingPuckPage(link: link);
Widget _tableTennisPageLinked(GameLink link) => TableTennisPage(link: link);
Widget _battleshipPageLinked(GameLink link) => BattleshipPage(link: link);
Widget _guessWhoPageLinked(GameLink link) => GuessWhoPage(link: link);
Widget _mazeChasePageLinked(GameLink link) => MazeChasePage(link: link);
Widget _pairfallPageLinked(GameLink link) => PairfallPage(link: link);
Widget _game2048PageLinked(GameLink link) => Game2048Page(link: link);
Widget _blockBloomPageLinked(GameLink link) => BlockBloomPage(link: link);
Widget _towerTogetherPageLinked(GameLink link) => TowerTogetherPage(link: link);
Widget _wordConnectPageLinked(GameLink link) => WordConnectPage(link: link);
Widget _shikakuPageLinked(GameLink link) => ShikakuPage(link: link);
Widget _crushwordsPageLinked(GameLink link) => CrushwordsPage(link: link);
Widget _findMatchPageLinked(GameLink link) => FindMatchPage(link: link);
Widget _chessPageLinked(GameLink link) => ChessPage(link: link);
Widget _numberConnectPageLinked(GameLink link) => NumberConnectPage(link: link);
Widget _hangmanPageLinked(GameLink link) => HangmanPage(link: link);
Widget _darts301PageLinked(GameLink link) => Darts301Page(link: link);
Widget _dotsBoxesPageLinked(GameLink link) => DotsBoxesPage(link: link);

final _gameByKind = {for (final g in _games) g.kind: g};

/// Opens a fresh board of [kind] from outside Games (an advent door):
/// like a tile tap, it invites the partner as it opens.
Future<void> startGameKind(BuildContext context, String kind) async {
  final game = _gameByKind[kind];
  if (game == null) return;
  await Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => game.page()));
}

/// The tile name for a server game kind, for lines outside Games.
String gameTitle(String kind) => _gameByKind[kind]?.name ?? 'A game';

/// Opens [g] from anywhere (Home's "your turn" rows): accepts a partner's
/// invite, or reopens a game already under way. Returns false when the
/// game could not be opened, with the reason in [onError].
Future<bool> playGame(
  BuildContext context,
  GameInfo g, {
  void Function(String message)? onError,
}) async {
  final game = _gameByKind[g.kind];
  if (game?.linked == null) return false;
  final GameLink link;
  try {
    link = g.status == 'invited' && !g.mine
        ? await GameLink.join(g.id)
        : await GameLink.open(g.id);
  } on ApiException catch (e) {
    onError?.call(e.message);
    return false;
  }
  if (!context.mounted) {
    link.close();
    return false;
  }
  await Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => game!.linked!(link)));
  return true;
}

/// Kinds whose boards run on both phones without taking turns: Maze Chase
/// is refereed by the server, the rest relay live over the socket.
const _liveKinds = {'maze_chase', 'charades', 'sling_puck', 'table_tennis'};

class _GamesPageState extends State<GamesPage> with WidgetsBindingObserver {
  List<GameInfo> _invites = const [];
  List<GameInfo> _opens = const [];
  List<GameTally> _tallies = const [];
  // Spec 1c: invite/open loads must never fail silently.
  String? _listError;
  StreamSubscription<Map<String, dynamic>>? _ws;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!api.configured || !Couple.paired) return;
    _ws = api.wsEvents().listen((msg) {
      if (msg['type'] != 'game') return;
      // Live-board frames arrive per tick; only lifecycle messages change
      // the invite and open lists.
      final payload = msg['payload'] as Map<String, dynamic>? ?? const {};
      if (payload.containsKey('live')) return;
      unawaited(_refresh());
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
  /// phones.
  Future<void> _refresh() async {
    try {
      final invited = await api.gamesList(status: 'invited');
      final active = await api.gamesList(status: 'active');
      if (!mounted) return;
      setState(() {
        _listError = null;
        _invites = [
          for (final g in invited)
            if (_gameByKind[g.kind]?.twoPhones ?? false) g,
        ];
        _opens = [
          for (final g in active)
            if (_gameByKind[g.kind]?.twoPhones ?? false) g,
        ];
      });
    } on ApiException catch (e) {
      // Spec 1c: the card area says the load failed and offers a retry;
      // the tiles below still work offline.
      if (mounted) setState(() => _listError = e.message);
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
    final page = _gameByKind[kind]?.linked?.call(link);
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

  /// A tile goes back into the game of that kind already under way, or
  /// opens a fresh board that invites the partner as it opens. Boards are
  /// only ever played together, so there is no solo table.
  Future<void> _start(_Game game) async {
    if (!api.configured) {
      showToast(context, 'Games need your server and your partner.');
      return;
    }
    if (!Couple.paired) {
      showToast(context, 'Pair up with your partner to play ${game.name}.');
      return;
    }
    final open = [
      ..._opens,
      ..._invites,
    ].where((g) => g.kind == game.kind).firstOrNull;
    if (open == null) {
      await Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => game.page()));
      if (mounted) unawaited(_refresh());
    } else if (open.status == 'invited' && !open.mine) {
      await _accept(open);
    } else {
      await _openGame(open);
    }
  }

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
                '20 boards and 42 quiz packs. Play at the same time, or take turns.',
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
        if (_invites.isNotEmpty || _opens.isNotEmpty || _listError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
            child: Column(
              children: [
                if (_listError != null) ...[
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                    decoration: BoxDecoration(
                      color: colors.muted,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Invites could not load. $_listError',
                            style: Nest.ui(
                              14,
                              19,
                              FontWeight.w600,
                              color: colors.foreground,
                            ),
                          ),
                        ),
                        Semantics(
                          button: true,
                          label: 'Retry loading invites',
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => unawaited(_refresh()),
                            child: SizedBox(
                              width: 48,
                              height: 48,
                              child: Center(
                                child: Text(
                                  'Retry',
                                  style: Nest.ui(
                                    15,
                                    20,
                                    FontWeight.w700,
                                    color: colors.foreground,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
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
                  sublabel: game.mode,
                  tone: game.tone,
                  icon: game.icon,
                  glyph: game.glyph,
                  onTap: () => _start(game),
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
    ].join('. ');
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
    // Boards with no turns of their own: "your move" and "setup in
    // progress" would be a lie on them, so they read as live instead.
    final live = _liveKinds.contains(g.kind);
    final line = invited
        ? (waiting
              ? 'Waiting for ${Couple.partnerName} to accept '
                    '${_titleOf(g.kind)}.'
              : '${Couple.partnerName} invited you to ${_titleOf(g.kind)}.')
        : live
        ? '${_titleOf(g.kind)} is in play. Open to keep playing.'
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

String _titleOf(String kind) => _gameByKind[kind]?.name ?? kind;
