import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'app_config.dart';
import 'coins_page.dart';
import 'economy.dart';
import 'feel.dart';
import 'format.dart';
import 'games/games_page.dart';
import 'leave_something.dart';
import 'live.dart';
import 'notes_page.dart';
import 'quiz_pages.dart';
import 'seasonal.dart';
import 'session.dart';
import 'status.dart';
import 'theme.dart';
import 'ui_kit.dart';
import 'widgets.dart';

/// Home: wordmark and avatars, days and streak
/// card, Daily Spark, partner note and doodle, next plan, game strip.
/// Colour always means a person: cobalt is you, tangerine is your partner,
/// citron belongs to the streak alone.
///
/// With a server configured every value here is the couple's own: days and
/// streak from /v1/me, the note from /v1/notes, the drawing from /v1/drawings
/// and the plan from /v1/plans. Without a server the cards stay empty.
class HomePage extends StatefulWidget {
  /// Switches the shell's tab (0 Home, 1 Create, 2 Games, 3 Plans).
  final ValueChanged<int>? onNavigate;

  const HomePage({super.key, this.onNavigate});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Spark? _spark;
  String? _sparkError;
  // Spec 1c: guarded card loads never fail silently.
  String? _loadError;
  // Freshness caption for NestSyncBar; set at the end of each load round.
  DateTime? _lastUpdated;
  List<LoveNote>? _notes;
  List<Drawing>? _drawings;
  Plan? _plan;
  List<QuizPackSummary> _quizzesWaiting = const [];
  List<GameInfo> _gamesWaiting = const [];
  bool _loaded = false;
  // Presence & status loop (spec phase 3): the partner's writes arrive as
  // live topics and reload Home, so every waiting label clears the moment
  // the underlying state changes instead of lingering until a manual
  // refresh. Bursts cost one debounced round trip.
  StreamSubscription<LiveChange>? _liveSub;
  Timer? _liveDebounce;

  @override
  void initState() {
    super.initState();
    Session.revision.addListener(_reload);
    // Offline honesty: connectivity changes relabel stale data and refresh
    // on reconnect (spec "offline honesty, end-to-end").
    api.online.addListener(_reload);
    _liveSub = Live.watch({
      'spark',
      'notes',
      'drawings',
      'plans',
      'quiz',
      'games',
    }, (_) => _onLive());
    if (api.configured) _load();
  }

  @override
  void dispose() {
    Session.revision.removeListener(_reload);
    api.online.removeListener(_reload);
    _liveSub?.cancel();
    _liveDebounce?.cancel();
    super.dispose();
  }

  void _onLive() {
    if (!api.configured) return;
    _liveDebounce?.cancel();
    _liveDebounce = Timer(
      const Duration(milliseconds: 400),
      () => unawaited(_load()),
    );
  }

  void _reload() {
    if (mounted) setState(() {});
    if (api.configured) unawaited(_load());
  }

  Future<void>? _inflight;

  /// Everything on Home side by side, one load at a time: a pull and a
  /// live change arriving together share the same round trip.
  Future<void> _load() =>
      _inflight ??= _loadAll().whenComplete(() => _inflight = null);

  Future<void> _loadAll() async {
    if (mounted) setState(() => _loadError = null);
    await Future.wait([
      _loadSpark(),
      _guard(() async {
        final notes = await api.notes();
        if (mounted) setState(() => _notes = notes);
      }),
      _guard(() async {
        final drawings = await api.drawings();
        if (mounted) setState(() => _drawings = drawings);
      }),
      _guard(() async {
        final plans = await api.plans(status: 'planned');
        final now = DateTime.now();
        final dated = plans.where((p) => p.startsAt != null).toList();
        final upcoming = dated.where((p) => p.startsAt!.isAfter(now)).toList();
        final pool = upcoming.isNotEmpty ? upcoming : dated;
        pool.sort((a, b) => a.startsAt!.compareTo(b.startsAt!));
        if (mounted) setState(() => _plan = pool.isEmpty ? null : pool.first);
      }),
      _guard(_loadYourTurn),
      if (Seasonal.inSeason()) Advent.load(),
    ]);
    if (mounted) {
      setState(() {
        _loaded = true;
        _lastUpdated = DateTime.now();
      });
    }
  }

  /// A failed load leaves that card empty rather than inventing content —
  /// but it is never silent (spec 1c): the feed shows a calm status line
  /// with a retry instead of hiding the failure.
  Future<void> _guard(Future<void> Function() load) async {
    try {
      await load();
    } catch (e) {
      if (mounted) {
        setState(
          () => _loadError =
              e is ApiException ? e.message : 'Could not load. Try again.',
        );
      }
    }
  }

  Future<void> _loadSpark() async {
    try {
      final spark = await api.sparkToday();
      if (mounted) {
        setState(() {
          _spark = spark;
          _sparkError = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _sparkError = e is ApiException
              ? e.message
              : 'Could not load today\'s Spark.',
        );
      }
    }
  }

  /// What the partner is waiting on: quizzes they finished first, game
  /// invites, and games where the move is ours.
  Future<void> _loadYourTurn() async {
    if (!Couple.paired) return;
    final (packs, invited, active) = await (
      api.quizzes(),
      api.gamesList(status: 'invited'),
      api.gamesList(status: 'active'),
    ).wait;
    if (!mounted) return;
    setState(() {
      _quizzesWaiting = [
        for (final p in packs)
          if (p.partnerDone && !p.myDone) p,
      ];
      _gamesWaiting = [
        for (final g in invited)
          if (!g.mine) g,
        for (final g in active)
          if (g.myTurn) g,
      ];
    });
  }

  Future<void> _answer(String answer) async {
    // The Spark answer button is disabled without a server, so there is
    // nowhere local to send one.
    if (!api.configured) return;
    try {
      final spark = await api.sparkAnswer(answer);
      if (mounted) {
        setState(() {
          _spark = spark;
          _sparkError = null;
        });
      }
      // The streak widget's "your turn / waiting" line follows this.
      unawaited(Session.publishWidgets());
    } catch (e) {
      if (mounted) {
        setState(
          () => _sparkError = e is ApiException
              ? e.message
              : 'Could not send your answer.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final configured = api.configured;
    final partnerNotes = (_notes ?? const <LoveNote>[])
        .where((n) => !n.mine)
        .toList();
    final partnerNote = configured
        ? (partnerNotes.isEmpty ? null : partnerNotes.first.body)
        : null;
    final partnerDrawings = (_drawings ?? const <Drawing>[])
        .where((d) => !d.mine && d.media?.downloadUrl != null)
        .toList();
    final partnerDrawing = configured
        ? (partnerDrawings.isEmpty ? null : partnerDrawings.first)
        : null;

    return RefreshIndicator(
      onRefresh: () => Future.wait([Session.refresh(), _load()]),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Wordmark(size: 26),
                    if (Couple.houseName != null &&
                        Couple.houseName!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        Couple.houseName!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Nest.ui(
                          13,
                          17,
                          FontWeight.w600,
                          color: colors.mutedForeground,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const _CoinPill(),
              const SizedBox(width: 10),
              CharacterAvatar(
                character: Couple.selfCharacter,
                initial: initialOf(Couple.selfName),
                color: Nest.partnerA(context),
                ring: true,
              ),
              Transform.translate(
                offset: const Offset(-10, 0),
                child: CharacterAvatar(
                  character: Couple.partnerCharacter,
                  initial: initialOf(Couple.partnerName),
                  color: Nest.partnerB(context),
                  ring: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _PresenceLine(
            configured: configured,
            colors: colors,
            onTap: widget.onNavigate == null
                ? null
                : () => widget.onNavigate!(4),
          ),
          if (_quizzesWaiting.isNotEmpty || _gamesWaiting.isNotEmpty) ...[
            const SizedBox(height: 16),
            _YourTurn(
              colors: colors,
              quizzes: _quizzesWaiting,
              games: _gamesWaiting,
              onQuiz: (p) async {
                await Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => QuizPlayPage(packId: p.id)),
                );
                if (mounted) unawaited(_load());
              },
              onGame: (g) async {
                await playGame(
                  context,
                  g,
                  onError: (m) => showToast(context, m),
                );
                if (mounted) unawaited(_load());
              },
            ),
          ],
          const SizedBox(height: 12),
          // Offline honesty: driven by the real connectivity signal
          // (api.online), only where server contact is expected.
          NestSyncBar(
            offline: api.configured && Couple.paired && !api.online.value,
            lastUpdated: _lastUpdated,
            margin: const EdgeInsets.only(bottom: 12),
          ),
          // While offline the sync bar explains the outage; the error row is
          // for real errors while connected (no duplicate messaging).
          if (_loadError != null && api.online.value) ...[
            NestErrorRow(
              message: 'Some things could not load. $_loadError',
              onRetry: () => unawaited(_load()),
              margin: const EdgeInsets.only(bottom: 12),
            ),
          ],
          _DaysCard(colors: colors),
          const SizedBox(height: 14),
          _SparkCard(
            colors: colors,
            spark: _spark,
            error: _sparkError,
            onAnswer: _answer,
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _NoteCard(
                  colors: colors,
                  body: partnerNote,
                  note: configured
                      ? (partnerNotes.isEmpty ? null : partnerNotes.first)
                      : null,
                  loading: configured && _notes == null,
                  onTap: () {
                    if (configured) {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const NotesPage()),
                      );
                    } else if (widget.onNavigate != null) {
                      widget.onNavigate!(1);
                    }
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _DoodleCard(
                  colors: colors,
                  configured: configured,
                  drawing: partnerDrawing,
                  loading: configured && _drawings == null,
                  onTap: widget.onNavigate == null
                      ? null
                      : () => widget.onNavigate!(1),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _PlanRow(
            colors: colors,
            plan: _plan,
            loaded: _loaded,
            onTap: widget.onNavigate == null
                ? null
                : () => widget.onNavigate!(3),
          ),
          const SizedBox(height: 12),
          // One capture entry (R-19): the same Leave Something sheet as
          // the Create tab, feeding the Notes thread and the gallery.
          _ShortcutRow(
            colors: colors,
            icon: Icons.edit_outlined,
            label: 'Leave something',
            sublabel: 'A note for the thread, a drawing for the gallery',
            onTap: () => showLeaveSomethingSheet(context),
          ),
          const SizedBox(height: 12),
          _ShortcutRow(
            colors: colors,
            icon: Icons.sports_esports_outlined,
            label: 'Games',
            sublabel: 'Twenty boards and quizzes for two',
            onTap: widget.onNavigate == null
                ? null
                : () => widget.onNavigate!(2),
          ),
          // Absent out of season, so it never shifts the layout above it.
          if (Seasonal.inSeason()) ...[
            const SizedBox(height: 14),
            const SeasonalCard(),
          ],
        ],
      ),
    );
  }
}

/// The partner is waiting on you: one plain row per thing, newest first,
/// each opening straight into the quiz or the board.
class _YourTurn extends StatelessWidget {
  final FColors colors;
  final List<QuizPackSummary> quizzes;
  final List<GameInfo> games;
  final ValueChanged<QuizPackSummary> onQuiz;
  final ValueChanged<GameInfo> onGame;

  const _YourTurn({
    required this.colors,
    required this.quizzes,
    required this.games,
    required this.onQuiz,
    required this.onGame,
  });

  @override
  Widget build(BuildContext context) {
    final partner = Couple.partnerName.isEmpty
        ? 'Your partner'
        : Couple.partnerName;
    final rows = <(String, String, VoidCallback)>[
      for (final g in games)
        g.status == 'invited'
            ? (
                '$partner invited you to ${gameTitle(g.kind)}.',
                'Join',
                () => onGame(g),
              )
            : ('Your move in ${gameTitle(g.kind)}.', 'Play', () => onGame(g)),
      for (final q in quizzes)
        (
          '$partner answered ${q.title} and is waiting on you.',
          'Answer',
          () => onQuiz(q),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Canonical vocabulary (R-6/R-21c): the section and every waiting
        // label on Home read from the same status components.
        const StatusPill(label: 'Your turn', tone: StatusTone.attention),
        const SizedBox(height: 4),
        for (final (i, (line, action, onTap)) in rows.indexed) ...[
          if (i > 0) Divider(height: 1, color: colors.border),
          GestureDetector(
            onTap: () {
              Feel.play(Sfx.tap);
              onTap();
            },
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  InitialAvatar(
                    initial: initialOf(Couple.partnerName),
                    color: Nest.partnerB(context),
                    size: 32,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      line,
                      style: Nest.ui(
                        15,
                        20,
                        FontWeight.w600,
                        color: colors.foreground,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: colors.foreground,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      action,
                      style: Nest.ui(
                        14,
                        18,
                        FontWeight.w700,
                        color: colors.background,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _Card extends StatelessWidget {
  final Widget child;
  final Color? color;
  final VoidCallback? onTap;
  const _Card({required this.child, this.color, this.onTap});

  @override
  Widget build(BuildContext context) {
    final body = Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: color ?? context.theme.colors.muted,
        borderRadius: BorderRadius.circular(24),
      ),
      child: child,
    );
    if (onTap == null) return body;
    return Pressable(onTap: onTap, child: body);
  }
}

/// Partner presence: online now, or when they were last seen.
class _PresenceLine extends StatelessWidget {
  final bool configured;
  final FColors colors;
  final VoidCallback? onTap;

  const _PresenceLine({
    required this.configured,
    required this.colors,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final String text;
    final PresenceState presence;
    if (!configured) {
      text = 'Connect your server for presence';
      presence = PresenceState.unknown;
    } else if (Couple.partnerOnline) {
      text = '${Couple.partnerName} is online';
      presence = PresenceState.online;
    } else if (Couple.partnerLastSeen != null) {
      text =
          '${Couple.partnerName} was last seen '
          '${formatAgo(Couple.partnerLastSeen!)}';
      presence = PresenceState.offline;
    } else {
      text = '${Couple.partnerName} has not opened the app yet';
      presence = PresenceState.offline;
    }
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Row(
        children: [
          PresenceDot(state: presence),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: Nest.ui(
                14,
                19,
                FontWeight.w600,
                color: colors.mutedForeground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DaysCard extends StatelessWidget {
  final FColors colors;
  const _DaysCard({required this.colors});

  @override
  Widget build(BuildContext context) {
    // The streak flame burns ice-blue through December (spec 13).
    final fill = Seasonal.flameFill();
    final ink = Seasonal.flameText();
    return _Card(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${Couple.daysTogether}',
                  style: Nest.display(
                    52,
                    54,
                    FontWeight.w800,
                    color: colors.foreground,
                  ),
                ),
                Text(
                  'days together, since ${Couple.togetherSince}',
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
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.bolt, size: 17, color: ink),
                const SizedBox(width: 4),
                Text(
                  '${Couple.streak} day streak',
                  style: Nest.ui(14, 18, FontWeight.w700, color: ink),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Daily Spark, sealed: your answer and your partner's open together,
/// and only then. The server never sends the partner answer early.
/// Without a server the card just says so, and shows no data.
class _SparkCard extends StatelessWidget {
  final FColors colors;
  final Spark? spark;
  final String? error;
  final Future<void> Function(String answer) onAnswer;

  const _SparkCard({
    required this.colors,
    required this.spark,
    required this.error,
    required this.onAnswer,
  });

  Future<void> _ask(BuildContext context) async {
    final answer = await promptSheet(
      context,
      title: 'Daily Spark',
      body: 'Your answer stays sealed until you have both answered.',
      hint: 'Write your answer',
      action: 'Seal it',
      maxLength: 500,
      maxLines: 3,
    );
    if (answer == null || answer.isEmpty) return;
    await onAnswer(answer);
  }

  @override
  Widget build(BuildContext context) {
    final configured = api.configured;
    final loading = configured && spark == null && error == null;
    final prompt =
        spark?.prompt ??
        (configured
            ? (error == null ? 'Loading…' : 'No spark today')
            : 'Daily Spark needs your server.');
    final myAnswer = spark?.myAnswer;
    final partnerAnswer = spark?.partnerAnswer;
    // Canonical status (status.dart): derived from the server's state, so
    // the label clears the moment that state changes. The partner's answer
    // is shown only when the server has revealed it (R-16).
    final sparkState = spark == null ? null : sparkStatus(spark!);
    final status =
        error ??
        (configured
            ? (spark == null
                  ? 'Loading…'
                  : sparkStatusText(sparkState!, Couple.partnerName))
            : "Connect your server to see today's Spark.");
    return _Card(
      color: Nest.partnerA(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Daily Spark',
            style: Nest.display(19, 24, FontWeight.w800, color: Nest.n0),
          ),
          const SizedBox(height: 10),
          Text(
            prompt,
            style: Nest.display(24, 30, FontWeight.w700, color: Nest.n0),
          ),
          if (loading) ...[
            const SizedBox(height: 10),
            const NestSpinner(color: Nest.n0),
          ],
          if (myAnswer != null) ...[
            const SizedBox(height: 10),
            Text(
              'You: "$myAnswer"',
              style: Nest.ui(15, 20, FontWeight.w600, color: Nest.n0),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              if (myAnswer == null)
                GestureDetector(
                  onTap: configured ? () => _ask(context) : null,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 12,
                    ),
                    decoration: const BoxDecoration(
                      color: Nest.n0,
                      borderRadius: BorderRadius.all(Radius.circular(999)),
                    ),
                    child: Text(
                      'Answer',
                      style: Nest.ui(15, 19, FontWeight.w600, color: Nest.n900),
                    ),
                  ),
                ),
              if (myAnswer == null) const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (sparkState != null && error == null)
                      StatusPill(
                        label: sparkStatusText(
                          sparkState,
                          Couple.partnerName,
                        ),
                        tone: sparkStatusTone(sparkState),
                        // The card itself is cobalt; a white pill keeps the
                        // label legible on it.
                        fill: Nest.n0,
                        ink: Nest.n900,
                      )
                    else
                      Text(
                        status,
                        style: Nest.ui(
                          13,
                          18,
                          FontWeight.w500,
                          color: Nest.n0,
                        ),
                      ),
                    if (partnerAnswer != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        '${Couple.partnerName}: "$partnerAnswer"',
                        style: Nest.ui(
                          15,
                          20,
                          FontWeight.w600,
                          color: Nest.n0,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The partner's latest love note (/v1/notes, newest first, mine == false).
class _NoteCard extends StatelessWidget {
  final FColors colors;
  final String? body;
  final LoveNote? note;
  // True while the first notes load is still in flight: the card shows a
  // quiet placeholder instead of claiming "No note yet" (spec state matrix).
  final bool loading;
  final VoidCallback? onTap;

  const _NoteCard({
    required this.colors,
    required this.body,
    required this.note,
    required this.loading,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return _Card(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              InitialAvatar(
                initial: initialOf(Couple.partnerName),
                color: Nest.partnerB(context),
                ring: true,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  Couple.partnerName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Nest.ui(
                    14,
                    18,
                    FontWeight.w600,
                    color: colors.foreground,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (loading) ...[
            const NestSkeleton(width: double.infinity, height: 20),
            const SizedBox(height: 8),
            const NestSkeleton(width: 120, height: 20),
          ] else if (body == null || body!.isEmpty)
            Text(
              api.configured ? 'No note yet.' : 'no note',
              style: Nest.ui(
                15,
                21,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            )
          else
            Text(
              '“$body”',
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: Nest.display(
                20,
                26,
                FontWeight.w700,
                color: colors.foreground,
              ),
            ),
          if (!loading) ...[
            const SizedBox(height: 8),
            Text(
              note?.createdAt == null
                  ? 'on your widget'
                  : 'on your widget ${formatAgo(note!.createdAt!)}',
              style: Nest.ui(
                12,
                16,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The partner's latest drawing, from /v1/drawings.
class _DoodleCard extends StatelessWidget {
  final FColors colors;
  final bool configured;
  final Drawing? drawing;
  // True while the first drawings load is still in flight.
  final bool loading;
  final VoidCallback? onTap;

  const _DoodleCard({
    required this.colors,
    required this.configured,
    required this.drawing,
    required this.loading,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final url = drawing?.media?.downloadUrl;
    return _Card(
      color: Nest.n0,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 92,
            width: double.infinity,
            child: loading
                ? const NestSkeleton(
                    width: double.infinity,
                    height: 92,
                    radius: 12,
                  )
                : configured
                ? (url == null
                      ? Center(
                          child: Text(
                            'Nothing drawn yet',
                            textAlign: TextAlign.center,
                            style: Nest.ui(
                              13,
                              17,
                              FontWeight.w600,
                              color: Nest.n500,
                            ),
                          ),
                        )
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.network(url, fit: BoxFit.contain),
                        ))
                : CustomPaint(
                    size: const Size(double.infinity, 92),
                    painter: _DoodlePainter(
                      house: Nest.partnerB(context),
                      sun: Nest.partnerA(context),
                    ),
                  ),
          ),
          const SizedBox(height: 8),
          Text(
            loading
                ? 'Loading…'
                : configured
                ? (drawing == null ? 'No drawing yet' : 'latest drawing')
                : 'No drawing yet',
            style: Nest.ui(13, 17, FontWeight.w600, color: Nest.n900),
          ),
          if (!loading)
            Text(
              configured && drawing == null
                  ? 'Sent from Draw'
                  : '${Couple.partnerName} drew this',
              style: Nest.ui(12, 16, FontWeight.w500, color: Nest.n500),
            ),
        ],
      ),
    );
  }
}

class _DoodlePainter extends CustomPainter {
  final Color house;
  final Color sun;
  const _DoodlePainter({required this.house, required this.sun});

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawCircle(Offset(size.width - 24, 22), 13, stroke..color = sun);
    final path = Path()
      ..moveTo(14, 84)
      ..lineTo(14, 44)
      ..lineTo(52, 16)
      ..lineTo(90, 44)
      ..lineTo(90, 84)
      ..close();
    canvas.drawPath(path, stroke..color = house);
    canvas.drawCircle(const Offset(52, 60), 11, stroke..color = Nest.n900);
  }

  @override
  bool shouldRepaint(_DoodlePainter old) =>
      house != old.house || sun != old.sun;
}

/// The next plan: earliest planned entry from /v1/plans that has not
/// started yet, or the earliest planned one if they are all in the past.
class _PlanRow extends StatelessWidget {
  final FColors colors;
  final Plan? plan;
  final bool loaded;
  final VoidCallback? onTap;

  const _PlanRow({
    required this.colors,
    required this.plan,
    required this.loaded,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final configured = api.configured;
    final p = plan;
    final title = configured
        ? p?.title ?? (loaded ? 'No plan yet' : 'Loading…')
        : 'No plan yet';
    final when = configured
        ? (p?.startsAt == null
              ? 'Add one from Plans'
              : '${formatWeekdayTime(p!.startsAt!)}. '
                    '${formatCountdown(p.startsAt!)}')
        : 'Add one from Plans';
    return _Card(
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: colors.foreground,
              borderRadius: BorderRadius.circular(15),
            ),
            child: Icon(
              Icons.calendar_today_outlined,
              size: 21,
              color: colors.background,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (configured && !loaded) ...[
                  const NestSkeleton(width: 140, height: 18),
                  const SizedBox(height: 6),
                  const NestSkeleton(width: 90, height: 13),
                ] else ...[
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Nest.ui(
                      16,
                      21,
                      FontWeight.w600,
                      color: colors.foreground,
                    ),
                  ),
                  Text(
                    when,
                    style: Nest.ui(
                      13,
                      18,
                      FontWeight.w500,
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Icon(Icons.chevron_right, color: colors.mutedForeground),
        ],
      ),
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  final FColors colors;
  final IconData icon;
  final String label;
  final String sublabel;
  final VoidCallback? onTap;

  const _ShortcutRow({
    required this.colors,
    required this.icon,
    required this.label,
    required this.sublabel,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        decoration: BoxDecoration(
          color: colors.foreground,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          children: [
            Icon(icon, size: 21, color: colors.background),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: Nest.ui(
                      15,
                      20,
                      FontWeight.w600,
                      color: colors.background,
                    ),
                  ),
                  Text(
                    sublabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Nest.ui(
                      12,
                      16,
                      FontWeight.w500,
                      color: colors.background.withValues(alpha: 0.72),
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: colors.background),
          ],
        ),
      ),
    );
  }
}

/// Coins balance, sitting in the header. Tap for the coins page.
class _CoinPill extends StatelessWidget {
  const _CoinPill();

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return AnimatedBuilder(
      animation: eco,
      builder: (context, _) {
        final coins = eco.summary?.coinsYou;
        return GestureDetector(
          onTap: () =>
              Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const CoinsPage())),
          behavior: HitTestBehavior.opaque,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: colors.muted,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.savings_outlined,
                  size: 16,
                  color: Nest.citronDeep,
                ),
                const SizedBox(width: 6),
                Text(
                  api.configured ? '${coins ?? '–'}' : '–',
                  style: Nest.ui(
                    14,
                    18,
                    FontWeight.w700,
                    color: colors.foreground,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
