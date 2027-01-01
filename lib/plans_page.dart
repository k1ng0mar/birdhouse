import 'dart:async';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'feel.dart';
import 'format.dart';
import 'match_sheet.dart';
import 'promises_page.dart';
import 'session.dart';
import 'theme.dart';
import 'ui_kit.dart';
import 'widgets.dart';

/// Plans: next date, countdown, bucket list,
/// memories, and hand-written long-distance date ideas with per-partner
/// votes (spec 9). Everything except the idea text comes from the server:
/// /v1/plans, /v1/bucket, /v1/memories and /v1/ideas.
/// Colour means a person: cobalt is you, tangerine is your partner.

class PlansPage extends StatefulWidget {
  const PlansPage({super.key});

  @override
  State<PlansPage> createState() => _PlansPageState();
}

class _PlansPageState extends State<PlansPage> {
  List<Plan>? _plans;
  List<BucketItem>? _bucket;
  List<MemoryItem>? _memories;
  IdeaDeck? _deck;

  /// Ideas decided on this phone that the server has not confirmed yet,
  /// or browsed without a server; they leave the deck at once.
  final Set<String> _decided = {};
  Future<void> _voteQueue = Future.value();
  bool _generating = false;
  String? _focusIdea;
  String? _error;
  bool _busy = false;

  // Keeps the deck's place when a line above it appears after load.
  final _deckKey = GlobalKey();
  // The bucket section, so a MatchSheet "View bucket" scrolls to it.
  final _bucketKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    Session.revision.addListener(_reload);
    // Offline honesty: the deck goes read-only the moment connectivity
    // drops, and voting re-enables on reconnect.
    api.online.addListener(_onOnline);
    if (api.configured) _load();
  }

  @override
  void dispose() {
    Session.revision.removeListener(_reload);
    api.online.removeListener(_onOnline);
    super.dispose();
  }

  void _onOnline() {
    if (mounted) setState(() {});
  }

  void _reload() {
    if (mounted) setState(() {});
    if (api.configured) _load();
  }

  bool _loading = false;
  bool _loadAgain = false;

  Future<void> _load() async {
    if (_loading) {
      _loadAgain = true;
      return;
    }
    _loading = true;
    try {
      await Future.wait([
        _loadPlans(),
        _loadBucket(),
        _loadMemories(),
        _loadDeck(),
      ]);
    } finally {
      _loading = false;
    }
    if (_loadAgain) {
      _loadAgain = false;
      if (mounted) unawaited(_load());
    }
  }

  Future<void> _loadPlans() async {
    try {
      final plans = await api.plans();
      if (mounted) {
        setState(() {
          _plans = plans;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () =>
              _error = e is ApiException ? e.message : 'Could not load plans.',
        );
      }
    }
  }

  Future<void> _loadBucket() async {
    try {
      final bucket = await api.bucket();
      if (mounted) setState(() => _bucket = bucket);
    } catch (_) {
      // Leave the section empty rather than faking entries.
    }
  }

  Future<void> _loadMemories() async {
    try {
      final memories = await api.memories();
      if (mounted) setState(() => _memories = memories);
    } catch (_) {
      // Same.
    }
  }

  Future<void> _loadDeck() async {
    try {
      final deck = await api.ideas();
      if (mounted) setState(() => _deck = deck);
    } catch (e) {
      // Keep the last deck rather than guessing at a partner's vote; but
      // a first load that fails must surface, not leave a silent deck.
      if (_deck == null && mounted) {
        setState(
          () => _error = e is ApiException
              ? e.message
              : 'Could not load date ideas.',
        );
      }
    }
  }

  Future<bool> _guard(Future<void> Function() action, {Sfx? success}) async {
    if (_busy) return false;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (success != null) Feel.play(success);
      await _load();
      return true;
    } catch (e) {
      Feel.play(Sfx.error);
      if (mounted) {
        setState(
          () =>
              _error = e is ApiException ? e.message : 'Something went wrong.',
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addPlan() async {
    final draft = await showAppSheet<Object>(
      context,
      builder: (_) => const _PlanSheet(),
    );
    if (draft is! _PlanDraft || !mounted) return;
    await _guard(() async {
      await api.createPlan(
        title: draft.title,
        notes: draft.notes,
        location: draft.location,
        startsAt: draft.startsAt,
      );
      await Session.publishWidgets();
    }, success: Sfx.confirm);
  }

  /// Turns a matched idea into a plan: the idea is the title, tomorrow
  /// evening the starting point, and both phones get it through the
  /// usual plan push.
  Future<void> _planIdea(DateIdea idea) async {
    final title = idea.title.length <= 200
        ? idea.title
        : '${idea.title.substring(0, 197)}...';
    final notes = [
      'From a date idea you both liked.',
      if (idea.duration != null) idea.duration!,
    ].join(' ');
    final draft = await showAppSheet<Object>(
      context,
      builder: (_) => _PlanSheet(initialTitle: title, initialNotes: notes),
    );
    if (draft is! _PlanDraft || !mounted) return;
    await _guard(() async {
      await api.createPlan(
        title: draft.title,
        notes: draft.notes,
        location: draft.location,
        startsAt: draft.startsAt,
      );
      await Session.publishWidgets();
    }, success: Sfx.confirm);
  }

  Future<void> _editPlan(Plan plan) async {
    final result = await showAppSheet<Object>(
      context,
      builder: (_) => _PlanSheet(plan: plan),
    );
    if (result == null || !mounted) return;
    if (result == 'delete') {
      await _guard(() async {
        await api.deletePlan(plan.id);
        await Session.publishWidgets();
      });
      return;
    }
    if (result is! _PlanDraft) return;
    await _guard(() async {
      await api.replacePlan(
        plan.id,
        title: result.title,
        notes: result.notes,
        location: result.location,
        startsAt: result.startsAt,
        status: result.status,
      );
      await Session.publishWidgets();
    }, success: Sfx.confirm);
  }

  Future<void> _addBucketItem() async {
    final draft = await showAppSheet<_BucketDraft>(
      context,
      builder: (_) => const _BucketSheet(),
    );
    if (draft == null || !mounted) return;
    await _guard(() async {
      await api.createBucketItem(
        title: draft.title,
        targetDate: draft.targetDate,
      );
    }, success: Sfx.confirm);
  }

  Future<void> _toggleBucket(BucketItem item) async {
    Feel.play(Sfx.toggle);
    await _guard(() async {
      await api.replaceBucketItem(
        item.id,
        title: item.title,
        notes: item.notes,
        targetDate: item.targetDate,
        done: !item.done,
      );
    });
  }

  Future<void> _deleteBucket(BucketItem item) async {
    await _guard(() => api.deleteBucketItem(item.id));
  }

  Future<void> _addMemory() async {
    final draft = await showAppSheet<_MemoryDraft>(
      context,
      builder: (_) => const _MemorySheet(),
    );
    if (draft == null || !mounted) return;
    await _guard(() async {
      final mediaIds = <String>[];
      final photo = draft.photo;
      if (photo != null) {
        final media = await api.uploadMedia(photo.bytes, photo.type);
        mediaIds.add(media.id);
      }
      try {
        await api.createMemory(
          title: draft.title,
          body: draft.body,
          happenedOn: isoDate(draft.date),
          mediaIds: mediaIds,
        );
      } catch (_) {
        for (final id in mediaIds) {
          await api.discardMedia(id);
        }
        rethrow;
      }
      await Session.publishWidgets();
    }, success: Sfx.confirm);
  }

  Future<void> _editMemory(MemoryItem memory) async {
    final draft = await showAppSheet<_MemoryDraft>(
      context,
      builder: (_) => _MemorySheet(memory: memory),
    );
    if (draft == null || !mounted) return;
    await _guard(() async {
      String? mediaId;
      final photo = draft.photo;
      if (photo != null) {
        final media = await api.uploadMedia(photo.bytes, photo.type);
        mediaId = media.id;
      }
      // No new photo: omit media_ids so the server keeps the current ones.
      // A new photo goes first so the memory card shows it; older photos
      // stay attached behind it.
      final existing = [
        for (final m in memory.media)
          if (m.id.isNotEmpty) m.id,
      ];
      try {
        await api.replaceMemory(
          memory.id,
          title: draft.title,
          body: draft.body,
          happenedOn: isoDate(draft.date),
          mediaIds: mediaId == null ? null : [mediaId, ...existing],
        );
      } catch (_) {
        if (mediaId != null) await api.discardMedia(mediaId);
        rethrow;
      }
      await Session.publishWidgets();
    }, success: Sfx.confirm);
  }

  Future<void> _deleteMemory(MemoryItem memory) async {
    final ok = await confirmSheet(
      context,
      title: 'Delete this memory?',
      body: 'The entry goes for both of you. This cannot be undone.',
      confirm: 'Delete',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    await _guard(() async {
      await api.deleteMemory(memory.id);
      await Session.publishWidgets();
    });
  }

  /// One swipe. The card leaves the deck straight away; the votes go to
  /// the server one after another, so a quick second swipe is never lost
  /// behind the first. No server or no house: the card still moves on,
  /// but nothing claims the vote went anywhere.
  void _vote(String idea, bool liked) {
    setState(() => _decided.add(idea));
    Feel.play(liked ? Sfx.pop : Sfx.whoosh, buzzAs: Buzz.tick);
    if (!api.configured || !Couple.paired || !api.online.value) return;
    _voteQueue = _voteQueue.then((_) async {
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          final deck = await api.ideaVote(idea, liked);
          if (!mounted) return;
          setState(() => _deck = deck);
          if (deck.bucketAdded) {
            Feel.play(Sfx.win);
            unawaited(_load());
            // R-2: the sheet appears only now — the server confirmed both
            // the match and the bucket commit, never a local guess.
            final action = await showMatchSheet(context, _ideaTitle(idea));
            if (action == MatchAction.viewBucket && mounted) {
              _scrollToBucket();
            }
          }
          return;
        } on ApiException catch (e) {
          if (e.code != 'offline' || attempt == 2) {
            if (mounted) {
              setState(() => _decided.remove(idea));
              Feel.play(Sfx.error);
              showToast(context, 'That vote did not go through. ${e.message}');
            }
            return;
          }
          await Future<void>.delayed(Duration(seconds: 1 + attempt * 2));
        }
      }
    });
  }

  /// The display title for an idea id, from the server deck or the
  /// hand-written five; never invented.
  String _ideaTitle(String id) {
    for (final idea in [...?(_deck?.ideas), ..._localIdeas]) {
      if (idea.id == id) return idea.title;
    }
    return 'this idea';
  }

  /// MatchSheet "View bucket": scroll the bucket section into view.
  void _scrollToBucket() {
    final ctx = _bucketKey.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      duration: MediaQuery.disableAnimationsOf(ctx)
          ? Duration.zero
          : const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  /// A match made before the server added matches itself.
  Future<void> _addIdeaToBucket(String title) => _guard(() async {
    await api.createBucketItem(title: title);
  }, success: Sfx.confirm);

  /// One idea for this week, leaning on what the house liked.
  Future<void> _weeklyIdea() async {
    if (_generating) return;
    setState(() => _generating = true);
    Feel.play(Sfx.tap);
    try {
      final deck = await api.ideasWeekly();
      if (!mounted) return;
      setState(() {
        _deck = deck;
        _focusIdea = deck.weeklyId;
      });
      Feel.play(Sfx.chime);
    } on ApiException catch (e) {
      if (mounted) {
        Feel.play(Sfx.error);
        showToast(
          context,
          e.code == 'too_many'
              ? 'This week\'s idea is already in the deck.'
              : 'Could not write an idea just now. Try again in a minute.',
        );
      }
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  /// New ideas written for this house by the server's AI.
  Future<void> _moreIdeas() async {
    if (_generating) return;
    setState(() => _generating = true);
    Feel.play(Sfx.tap);
    try {
      final deck = await api.ideasMore();
      if (!mounted) return;
      setState(() => _deck = deck);
      Feel.play(Sfx.chime);
    } on ApiException catch (e) {
      if (mounted) {
        Feel.play(Sfx.error);
        showToast(
          context,
          e.code == 'too_many'
              ? 'That is plenty for today. Ask again tomorrow.'
              : 'Could not write new ideas just now. Try again in a minute.',
        );
      }
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final configured = api.configured;
    final plans = _plans ?? const <Plan>[];
    final upcoming = plans.where((p) => p.status == 'planned').toList()
      ..sort(
        (a, b) =>
            (a.startsAt ?? DateTime(0)).compareTo(b.startsAt ?? DateTime(0)),
      );
    final past = plans.where((p) => p.status != 'planned').toList()
      ..sort(
        (a, b) =>
            (b.startsAt ?? DateTime(0)).compareTo(a.startsAt ?? DateTime(0)),
      );
    final next = upcoming.isEmpty ? null : upcoming.first;
    final bucket = _bucket ?? const <BucketItem>[];
    final memories = _memories ?? const <MemoryItem>[];
    // Linked controls the data source and the matches list; canVote also
    // requires a live connection — offline the deck is read-only (R-3).
    final linked = configured && Couple.paired;
    final canVote = linked && api.online.value;
    final ideas = linked && _deck != null ? _deck!.ideas : _localIdeas;
    final pending = [
      for (final idea in ideas)
        if (!idea.iVoted && !_decided.contains(idea.id)) idea,
    ];
    final focus = _focusIdea;
    if (focus != null) {
      final at = pending.indexWhere((i) => i.id == focus);
      if (at > 0) pending.insert(0, pending.removeAt(at));
    }
    final matched = [
      for (final idea in ideas)
        if (linked && idea.matched) idea,
    ];

    return RefreshIndicator(
      onRefresh: Session.refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
        children: [
          Row(
            children: [
              Text(
                'Plans',
                style: Nest.display(
                  40,
                  44,
                  FontWeight.w800,
                  color: colors.foreground,
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: configured && !_busy ? _addPlan : null,
                child: Semantics(
                  button: true,
                  label: 'Add a plan',
                  child: Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: colors.border, width: 1.5),
                    ),
                    child: Icon(
                      Icons.add,
                      size: 24,
                      color: configured
                          ? colors.foreground
                          : colors.mutedForeground,
                    ),
                  ),
                ),
              ),
            ],
          ),
          // Offline honesty: the same driven signal as Home; the deck
          // below also goes read-only with its own reason line.
          if (linked && !api.online.value)
            NestSyncBar(
              offline: true,
              margin: const EdgeInsets.only(top: 10),
            ),
          if (_error != null && api.online.value)
            NestErrorRow(
              message: _error!,
              onRetry: () => unawaited(_load()),
              margin: const EdgeInsets.only(top: 10),
            ),
          const SizedBox(height: 20),
          if (!configured)
            Text(
              'Plans, the bucket list and memories need a house server. '
              'Ask the person who set up Birdhouse for help.',
              style: Nest.ui(
                14,
                20,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            )
          else ...[
            if (_plans == null && _error == null) ...[
              // First load in flight: a placeholder, not "No plan yet".
              const NestSkeleton(
                width: double.infinity,
                height: 96,
                radius: 28,
              ),
              const SizedBox(height: 14),
            ] else ...[
              _NextPlanCard(
                plan: next,
                colors: colors,
                onTap: next == null ? _addPlan : () => _editPlan(next),
              ),
              const SizedBox(height: 14),
            ],
            if (plans.isEmpty && _plans != null)
              Text(
                'No plans yet. Tap + to add a date, call or trip.',
                style: Nest.ui(
                  15,
                  21,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              ),
            for (final plan in [...upcoming.skip(1), ...past]) ...[
              _PlanRow(
                plan: plan,
                colors: colors,
                onTap: () => _editPlan(plan),
              ),
              const SizedBox(height: 10),
            ],
          ],
          const SizedBox(height: 22),
          KeyedSubtree(
            key: _bucketKey,
            child: _SectionHeader(
              title: 'Bucket list',
              colors: colors,
              actionLabel: configured ? 'Add' : null,
              onAction: configured && !_busy ? _addBucketItem : null,
            ),
          ),
          const SizedBox(height: 6),
          if (configured && _bucket == null && _error == null)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: NestSkeleton(
                width: double.infinity,
                height: 52,
                radius: 16,
              ),
            ),
          if (!configured)
            Text(
              'Not available without a server.',
              style: Nest.ui(
                15,
                21,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            )
          else if (bucket.isEmpty && _bucket != null)
            Text(
              'Nothing on the list yet. Add something to try together.',
              style: Nest.ui(
                15,
                21,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            )
          else
            for (final item in bucket) ...[
              _BucketRow(
                item: item,
                colors: colors,
                onToggle: _busy ? null : () => _toggleBucket(item),
                onDelete: _busy ? null : () => _deleteBucket(item),
              ),
              Divider(height: 1, color: colors.border),
            ],
          const SizedBox(height: 26),
          _SectionHeader(
            title: 'Memories',
            colors: colors,
            actionLabel: configured ? 'Add' : null,
            onAction: configured && !_busy ? _addMemory : null,
          ),
          const SizedBox(height: 12),
          if (configured && _memories == null && _error == null)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: NestSkeleton(
                width: double.infinity,
                height: 52,
                radius: 16,
              ),
            ),
          if (!configured)
            Text(
              'Not available without a server.',
              style: Nest.ui(
                15,
                21,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            )
          else if (memories.isEmpty && _memories != null)
            Text(
              'No memories yet. Add a moment you want to keep.',
              style: Nest.ui(
                15,
                21,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            )
          else
            for (final memory in memories) ...[
              _MemoryRow(
                memory: memory,
                colors: colors,
                onTap: _busy ? null : () => _editMemory(memory),
                onDelete: _busy ? null : () => _deleteMemory(memory),
              ),
              const SizedBox(height: 14),
            ],
          const SizedBox(height: 26),
          _SectionHeader(title: 'Date ideas', colors: colors),
          const SizedBox(height: 10),
          Text(
            canVote
                ? 'Swipe right to like, left to pass. An idea you both like '
                      'goes on your bucket list by itself.'
                : linked && !api.online.value
                ? 'Offline. Nothing is sent until you reconnect.'
                : configured
                ? 'Ideas for two people in different places. Pair up to '
                      'like them with your partner.'
                : 'Ideas for two people in different places. Browse them '
                      'here; likes need a server.',
            style: Nest.ui(
              14,
              20,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 14),
          _IdeaDeck(
            key: _deckKey,
            ideas: pending,
            canVote: canVote,
            canGenerate: canVote && (_deck?.canGenerate ?? false),
            generating: _generating,
            onDecide: _vote,
            onMore: _moreIdeas,
            onWeekly: _weeklyIdea,
            onStartOver: linked ? null : () => setState(_decided.clear),
          ),
          if (linked) ...[
            const SizedBox(height: 26),
            _SectionHeader(title: 'Matches', colors: colors),
            const SizedBox(height: 8),
            if (matched.isEmpty)
              Text(
                'No matches yet. Both of you have to like the same idea.',
                style: Nest.ui(
                  15,
                  21,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              )
            else
              for (final idea in matched) ...[
                _MatchRow(
                  idea: idea,
                  colors: colors,
                  onList: bucket.any((b) => b.title == idea.title || (idea.title.length > 200 && b.title == idea.title.substring(0, 200))),
                  onAdd: _busy ? null : () => _addIdeaToBucket(idea.title),
                  onPlan: _busy ? null : () => _planIdea(idea),
                ),
                const SizedBox(height: 10),
              ],
          ],
          if (configured) ...[
            const SizedBox(height: 26),
            _SectionHeader(title: 'Promises', colors: colors),
            const SizedBox(height: 8),
            Semantics(
              button: true,
              label: 'Promises',
              child: GestureDetector(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const PromisesPage()),
                ),
                behavior: HitTestBehavior.opaque,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 16,
                  ),
                  decoration: BoxDecoration(
                    color: colors.muted,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.favorite_outline,
                        size: 21,
                        color: colors.foreground,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Promises',
                          style: Nest.ui(
                            15,
                            20,
                            FontWeight.w600,
                            color: colors.foreground,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right,
                        color: colors.mutedForeground,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The hand-written five, for a phone with no server (the server holds
/// the same five plus anything written for the house since). Ids match
/// the server's, so a vote cast later lands on the same idea.
const _localIdeas = <DateIdea>[
  DateIdea(
    id: 'cook-along',
    title: 'Cook the same recipe, cameras on, the loser washes up on call.',
    duration: 'About 2 hours',
  ),
  DateIdea(
    id: 'same-film',
    title: 'Same film, press play on three. Stay on call, no pausing without asking.',
    duration: 'One evening',
  ),
  DateIdea(
    id: 'guided-walk',
    title: 'One of you walks, the other picks every turn. End where the road decides.',
    duration: 'About an hour',
  ),
  DateIdea(
    id: 'video-tour',
    title:
        'Show each other one street, one market or one view on video, narrated '
        'like a tour only you get.',
    duration: '20 minutes',
  ),
  DateIdea(
    id: 'song-week',
    title: 'Send each other a song a week and listen together on call once.',
    duration: 'A week',
  ),
];

/// The swipe deck (spec 9): the top card follows the finger and flies off
/// past a threshold, with Pass/Like buttons underneath for anyone who cannot
/// swipe. Hand-rolled on one AnimationController, no swipe package. The
/// parent owns which ideas are left; the deck always shows the first.
class _IdeaDeck extends StatefulWidget {
  final List<DateIdea> ideas;
  final bool canVote;
  final bool canGenerate;
  final bool generating;
  final void Function(String idea, bool liked) onDecide;
  final VoidCallback onMore;
  final VoidCallback onWeekly;

  /// Browsing without a server: puts every card back.
  final VoidCallback? onStartOver;

  const _IdeaDeck({
    super.key,
    required this.ideas,
    required this.canVote,
    required this.canGenerate,
    required this.generating,
    required this.onDecide,
    required this.onMore,
    required this.onWeekly,
    this.onStartOver,
  });

  @override
  State<_IdeaDeck> createState() => _IdeaDeckState();
}

class _IdeaDeckState extends State<_IdeaDeck>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flight = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  Animatable<double>? _arc; // set while a throw or a spring-back runs
  double _drag = 0;
  bool _pastThreshold = false;

  @override
  void initState() {
    super.initState();
    _flight.addListener(_redraw);
  }

  @override
  void dispose() {
    _flight.dispose();
    super.dispose();
  }

  void _redraw() => setState(() {});

  double get _offset => _arc == null ? _drag : _arc!.transform(_flight.value);

  void _throwOff(double to, String id, bool liked) {
    _arc = Tween<double>(begin: _offset, end: to);
    _flight.forward(from: 0).whenComplete(() {
      if (!mounted) return;
      setState(() {
        _drag = 0;
        _arc = null;
        _pastThreshold = false;
      });
      _flight.value = 0;
      widget.onDecide(id, liked);
    });
  }

  void _springBack() {
    _arc = Tween<double>(begin: _offset, end: 0);
    _flight.forward(from: 0).whenComplete(() {
      if (!mounted) return;
      setState(() {
        _drag = 0;
        _arc = null;
        _pastThreshold = false;
      });
      _flight.value = 0;
    });
  }

  void _dragTo(DragUpdateDetails d) {
    if (_flight.isAnimating) return;
    final width = MediaQuery.sizeOf(context).width;
    setState(() => _drag += d.delta.dx);
    final past = _drag.abs() > width * 0.28;
    if (past != _pastThreshold) {
      _pastThreshold = past;
      if (past) Feel.buzz(Buzz.tick);
    }
  }

  void _dragEnd(DragEndDetails d) {
    if (_flight.isAnimating || widget.ideas.isEmpty) return;
    final width = MediaQuery.sizeOf(context).width;
    final velocity = d.primaryVelocity ?? 0;
    if (_drag.abs() > width * 0.28 || velocity.abs() > 700) {
      final liked = velocity.abs() > 600 ? velocity > 0 : _drag > 0;
      _throwOff(
        liked ? width * 1.2 : -width * 1.2,
        widget.ideas.first.id,
        liked,
      );
    } else {
      _springBack();
    }
  }

  void _tap(bool liked) {
    if (_flight.isAnimating || widget.ideas.isEmpty) return;
    final width = MediaQuery.sizeOf(context).width;
    _throwOff(liked ? width * 1.2 : -width * 1.2, widget.ideas.first.id, liked);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    if (widget.ideas.isEmpty) return _empty(colors);
    final idea = widget.ideas.first;
    final behind = widget.ideas.length > 1 ? widget.ideas[1] : null;
    final offset = _offset;
    final width = MediaQuery.sizeOf(context).width;
    // The like or pass the card would get if let go now, shown faintly
    // while it is held.
    final lean = (offset / (width * 0.28)).clamp(-1.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 242,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              if (behind != null)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 12,
                  child: _card(behind, colors, top: false),
                ),
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: Transform.translate(
                  offset: Offset(offset, 0),
                  child: Transform.rotate(
                    angle: offset / 900,
                    child: GestureDetector(
                      onHorizontalDragUpdate: _dragTo,
                      onHorizontalDragEnd: _dragEnd,
                      child: _card(idea, colors, top: true, lean: lean),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            _roundButton(
              icon: Icons.close,
              label: 'Pass',
              enabled: widget.canVote,
              colors: colors,
              onTap: () => _tap(false),
            ),
            const SizedBox(width: 14),
            _roundButton(
              icon: Icons.favorite,
              label: 'Like',
              enabled: widget.canVote,
              colors: colors,
              onTap: () => _tap(true),
            ),
            const Spacer(),
            Text(
              '${widget.ideas.length} left',
              style: Nest.ui(
                13,
                17,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
          ],
        ),
        if (widget.canGenerate) ...[
          const SizedBox(height: 12),
          Center(
            child: GestureDetector(
              onTap: widget.generating ? null : widget.onWeekly,
              child: Text(
                'An idea for this week, from our likes',
                style: Nest.ui(
                  14,
                  18,
                  FontWeight.w600,
                  color: colors.mutedForeground,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _empty(FColors colors) {
    return Container(
      height: 230,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            widget.canVote
                ? 'You have been through every idea.'
                : 'That is all the ideas.',
            textAlign: TextAlign.center,
            style: Nest.ui(16, 22, FontWeight.w600, color: colors.foreground),
          ),
          const SizedBox(height: 14),
          if (widget.canGenerate)
            SizedBox(
              width: 220,
              child: AppButton(
                widget.generating ? 'Writing ideas' : 'Get new ideas',
                busy: widget.generating,
                onTap: widget.onMore,
              ),
            )
          else if (widget.onStartOver != null)
            SizedBox(
              width: 180,
              child: AppButton(
                'Start over',
                primary: false,
                onTap: widget.onStartOver,
              ),
            ),
        ],
      ),
    );
  }

  Widget _card(
    DateIdea idea,
    FColors colors, {
    required bool top,
    double lean = 0,
  }) {
    final likeColor = Nest.partnerA(context);
    return Container(
      height: 230,
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
      decoration: top
          ? BoxDecoration(
              color: Color.lerp(
                colors.muted,
                lean > 0 ? likeColor : colors.border,
                lean.abs() * 0.18,
              ),
              borderRadius: BorderRadius.circular(22),
            )
          : BoxDecoration(
              color: colors.background,
              border: Border.all(color: colors.border),
              borderRadius: BorderRadius.circular(22),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              idea.title,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: Nest.display(
                19,
                25,
                FontWeight.w700,
                color: colors.foreground,
              ),
            ),
          ),
          if (idea.duration != null)
            Row(
              children: [
                Icon(Icons.schedule, size: 16, color: colors.mutedForeground),
                const SizedBox(width: 6),
                Text(
                  idea.duration!,
                  style: Nest.ui(
                    14,
                    18,
                    FontWeight.w500,
                    color: colors.mutedForeground,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _roundButton({
    required IconData icon,
    required String label,
    required bool enabled,
    required FColors colors,
    required VoidCallback onTap,
  }) => GestureDetector(
    onTap: enabled ? onTap : null,
    child: Semantics(
      button: true,
      label: label,
      child: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: colors.border, width: 1.5),
        ),
        child: Icon(
          icon,
          size: 24,
          color: enabled
              ? colors.foreground
              : colors.mutedForeground.withValues(alpha: 0.45),
        ),
      ),
    ),
  );
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final FColors colors;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _SectionHeader({
    required this.title,
    required this.colors,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          title,
          style: Nest.display(
            28,
            32,
            FontWeight.w800,
            color: colors.foreground,
          ),
        ),
        const Spacer(),
        if (actionLabel != null)
          GestureDetector(
            onTap: onAction,
            behavior: HitTestBehavior.opaque,
            child: SizedBox(
              height: 48,
              child: Center(
                child: Text(
                  '$actionLabel',
                  style: Nest.ui(
                    14,
                    18,
                    FontWeight.w600,
                    color: onAction == null
                        ? colors.mutedForeground.withValues(alpha: 0.45)
                        : colors.mutedForeground,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _NextPlanCard extends StatelessWidget {
  final Plan? plan;
  final FColors colors;
  final VoidCallback? onTap;

  const _NextPlanCard({required this.plan, required this.colors, this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = plan;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: colors.background,
          border: Border.all(color: colors.border),
          borderRadius: BorderRadius.circular(28),
        ),
        child: Row(
          children: [
            Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                color: colors.foreground,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Icon(
                Icons.calendar_today_outlined,
                size: 22,
                color: colors.background,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p?.title ?? 'No plan yet',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Nest.display(
                      22,
                      27,
                      FontWeight.w800,
                      color: colors.foreground,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    p == null
                        ? 'Tap to add one'
                        : 'Your next date is '
                              '${formatWeekdayTime(p.startsAt!)}.',
                    style: Nest.ui(
                      14,
                      19,
                      FontWeight.w600,
                      color: colors.mutedForeground,
                    ),
                  ),
                  if (p != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      formatCountdown(p.startsAt!),
                      style: Nest.ui(
                        14,
                        19,
                        FontWeight.w600,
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
      ),
    );
  }
}

class _PlanRow extends StatelessWidget {
  final Plan plan;
  final FColors colors;
  final VoidCallback onTap;

  const _PlanRow({
    required this.plan,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final done = plan.status == 'done';
    final cancelled = plan.status == 'cancelled';
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colors.muted,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    plan.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style:
                        Nest.ui(
                          16,
                          22,
                          FontWeight.w600,
                          color: cancelled
                              ? colors.mutedForeground
                              : colors.foreground,
                        ).copyWith(
                          decoration: cancelled || done
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (plan.startsAt != null)
                        formatWeekdayTime(plan.startsAt!),
                      if (plan.location != null && plan.location!.isNotEmpty)
                        plan.location!,
                      if (done) 'done' else if (cancelled) 'cancelled',
                    ].join('\n'),
                    style: Nest.ui(
                      13,
                      18,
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

class _BucketRow extends StatelessWidget {
  final BucketItem item;
  final FColors colors;
  final VoidCallback? onToggle;
  final VoidCallback? onDelete;

  const _BucketRow({
    required this.item,
    required this.colors,
    this.onToggle,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: true,
            label: item.done ? 'Mark not done' : 'Mark done',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onToggle,
              child: SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: item.done ? colors.foreground : null,
                      border: Border.all(
                        color: item.done ? colors.foreground : colors.border,
                        width: 2,
                      ),
                    ),
                    child: item.done
                        ? Icon(Icons.check, size: 18, color: colors.background)
                        : null,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  style:
                      Nest.ui(
                        16,
                        21,
                        FontWeight.w500,
                        color: item.done
                            ? colors.mutedForeground
                            : colors.foreground,
                      ).copyWith(
                        decoration: item.done
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                ),
                if (item.targetDate != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    item.targetDate!,
                    style: Nest.ui(
                      13,
                      17,
                      FontWeight.w500,
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (onDelete != null)
            GestureDetector(
              onTap: onDelete,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  Icons.delete_outline,
                  size: 20,
                  color: colors.mutedForeground,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MatchRow extends StatelessWidget {
  final DateIdea idea;
  final FColors colors;
  final bool onList;
  final VoidCallback? onAdd;
  final VoidCallback? onPlan;

  const _MatchRow({
    required this.idea,
    required this.colors,
    required this.onList,
    this.onAdd,
    this.onPlan,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            idea.title,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: Nest.ui(16, 22, FontWeight.w600, color: colors.foreground),
          ),
          const SizedBox(height: 10),
          if (onList)
            Row(
              children: [
                Icon(Icons.check, size: 16, color: colors.mutedForeground),
                const SizedBox(width: 6),
                Text(
                  'On your bucket list',
                  style: Nest.ui(
                    13,
                    17,
                    FontWeight.w500,
                    color: colors.mutedForeground,
                  ),
                ),
              ],
            )
          else
            AppButton('Add to bucket list', primary: false, onTap: onAdd),
          const SizedBox(height: 10),
          AppButton('Plan this date', primary: false, onTap: onPlan),
        ],
      ),
    );
  }
}

class _MemoryRow extends StatelessWidget {
  final MemoryItem memory;
  final FColors colors;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  const _MemoryRow({
    required this.memory,
    required this.colors,
    this.onTap,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final url = memory.media.isEmpty ? null : memory.media.first.downloadUrl;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: SizedBox(
              width: 88,
              height: 88,
              child: url == null
                  ? Container(
                      color: colors.muted,
                      child: Icon(
                        Icons.photo_outlined,
                        color: colors.mutedForeground,
                      ),
                    )
                  : Image.network(url, fit: BoxFit.cover),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  memory.title,
                  style: Nest.display(
                    19,
                    23,
                    FontWeight.w700,
                    color: colors.foreground,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  memory.happenedOn,
                  style: Nest.ui(
                    14,
                    19,
                    FontWeight.w500,
                    color: colors.mutedForeground,
                  ),
                ),
                if (memory.body != null && memory.body!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    memory.body!,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Nest.ui(
                      14,
                      20,
                      FontWeight.w500,
                      color: colors.foreground,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (onDelete != null)
            GestureDetector(
              onTap: onDelete,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  Icons.delete_outline,
                  size: 20,
                  color: colors.mutedForeground,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// --- dialogs ---------------------------------------------------------------

class _PlanDraft {
  final String title;
  final String? notes;
  final String? location;
  final DateTime startsAt;
  final String? status;

  const _PlanDraft({
    required this.title,
    required this.notes,
    required this.location,
    required this.startsAt,
    this.status,
  });
}

class _PlanSheet extends StatefulWidget {
  final Plan? plan;
  final String? initialTitle;
  final String? initialNotes;
  const _PlanSheet({this.plan, this.initialTitle, this.initialNotes});

  @override
  State<_PlanSheet> createState() => _PlanSheetState();
}

class _PlanSheetState extends State<_PlanSheet> {
  late final TextEditingController _title = TextEditingController(
    text: widget.plan?.title ?? widget.initialTitle ?? '',
  );
  late final TextEditingController _notes = TextEditingController(
    text: widget.plan?.notes ?? widget.initialNotes ?? '',
  );
  late final TextEditingController _location = TextEditingController(
    text: widget.plan?.location ?? '',
  );
  late DateTime _when =
      widget.plan?.startsAt ?? DateTime.now().add(const Duration(days: 1));

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    _location.dispose();
    super.dispose();
  }

  Future<void> _pickWhen() async {
    final date = await pickDateSheet(
      context,
      title: 'When is the plan?',
      initial: _when,
      first: DateTime.now().subtract(const Duration(days: 365 * 5)),
      last: DateTime.now().add(const Duration(days: 365 * 5)),
    );
    if (date == null || !mounted) return;
    final time = await pickTimeSheet(
      context,
      title: 'What time?',
      initial: TimeOfDay.fromDateTime(_when),
    );
    if (time == null || !mounted) return;
    setState(() {
      _when = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    });
  }

  _PlanDraft _draftWith(String? status) => _PlanDraft(
    title: _title.text.trim(),
    notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
    location: _location.text.trim().isEmpty ? null : _location.text.trim(),
    startsAt: _when,
    status: status,
  );

  @override
  Widget build(BuildContext context) {
    final editing = widget.plan != null;
    final status = widget.plan?.status ?? 'planned';
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(editing ? 'Plan' : 'New plan'),
            const SizedBox(height: 16),
            AppTextField(
              controller: _title,
              hint: 'What is it? A call, a trip, a film',
              autofocus: true,
              maxLength: 200,
            ),
            const SizedBox(height: 10),
            AppTextField(
              controller: _location,
              hint: 'Where (optional)',
              maxLength: 200,
            ),
            const SizedBox(height: 10),
            AppTextField(
              controller: _notes,
              hint: 'Notes (optional)',
              maxLength: 2000,
              maxLines: 2,
            ),
            const SizedBox(height: 12),
            AppButton(
              formatWeekdayTime(_when),
              primary: false,
              onTap: _pickWhen,
            ),
            if (editing && status == 'planned') ...[
              const SizedBox(height: 12),
              AppButton(
                'Mark done',
                primary: false,
                onTap: () => Navigator.of(context).pop(_draftWith('done')),
              ),
              const SizedBox(height: 10),
              AppButton(
                'Cancel plan',
                primary: false,
                onTap: () => Navigator.of(context).pop(_draftWith('cancelled')),
              ),
            ],
            const SizedBox(height: 22),
            if (editing) ...[
              AppButton(
                'Delete',
                primary: false,
                destructive: true,
                onTap: () => Navigator.of(context).pop('delete'),
              ),
              const SizedBox(height: 10),
            ],
            AppButton(
              'Close',
              primary: false,
              onTap: () => Navigator.of(context).pop(),
            ),
            const SizedBox(height: 10),
            AppButton(
              'Save',
              onTap: () {
                if (_title.text.trim().isEmpty) return;
                Navigator.of(context).pop(_draftWith(null));
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _BucketDraft {
  final String title;
  final String? targetDate;
  const _BucketDraft(this.title, this.targetDate);
}

class _BucketSheet extends StatefulWidget {
  const _BucketSheet();

  @override
  State<_BucketSheet> createState() => _BucketSheetState();
}

class _BucketSheetState extends State<_BucketSheet> {
  final _title = TextEditingController();
  DateTime? _date;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final date = await pickDateSheet(
      context,
      title: 'A date for it?',
      initial: _date ?? now,
      first: now.subtract(const Duration(days: 365)),
      last: now.add(const Duration(days: 365 * 10)),
    );
    if (date != null && mounted) setState(() => _date = date);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHeader('Bucket list'),
            const SizedBox(height: 16),
            AppTextField(
              controller: _title,
              hint: 'Something to try together',
              autofocus: true,
              maxLength: 200,
            ),
            const SizedBox(height: 12),
            AppButton(
              _date == null ? 'Optional date' : formatDate(_date!),
              primary: false,
              onTap: _pickDate,
            ),
            const SizedBox(height: 22),
            AppButton(
              'Cancel',
              primary: false,
              onTap: () => Navigator.of(context).pop(),
            ),
            const SizedBox(height: 10),
            AppButton(
              'Add',
              onTap: () {
                final title = _title.text.trim();
                if (title.isEmpty) return;
                Navigator.of(context).pop(
                  _BucketDraft(title, _date == null ? null : isoDate(_date!)),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _PickedPhoto {
  final Uint8List bytes;
  final String type;
  const _PickedPhoto(this.bytes, this.type);
}

class _MemoryDraft {
  final String title;
  final String? body;
  final DateTime date;
  final _PickedPhoto? photo;

  const _MemoryDraft(this.title, this.body, this.date, this.photo);
}

class _MemorySheet extends StatefulWidget {
  /// Non-null when editing an existing memory; null creates a new one.
  final MemoryItem? memory;
  const _MemorySheet({this.memory});

  @override
  State<_MemorySheet> createState() => _MemorySheetState();
}

class _MemorySheetState extends State<_MemorySheet> {
  late final _title = TextEditingController(text: widget.memory?.title ?? '');
  late final _body = TextEditingController(text: widget.memory?.body ?? '');
  late DateTime _date = () {
    final now = DateTime.now();
    final saved = widget.memory == null
        ? null
        : DateTime.tryParse(widget.memory!.happenedOn);
    if (saved == null) return now;
    return saved.isAfter(now) ? now : saved;
  }();
  _PickedPhoto? _photo;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2000,
        imageQuality: 85,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final type = _typeOf(file.name);
      if (mounted) setState(() => _photo = _PickedPhoto(bytes, type));
    } catch (_) {
      if (mounted) {
        Feel.play(Sfx.error);
        setState(() => _error = 'Could not open the photo.');
      }
    }
  }

  String _typeOf(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.heic')) return 'image/heic';
    if (lower.endsWith('.heif')) return 'image/heif';
    return 'image/jpeg';
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final date = await pickDateSheet(
      context,
      title: 'When was it?',
      initial: _date,
      first: now.subtract(const Duration(days: 365 * 20)),
      last: now.add(const Duration(days: 1)),
    );
    if (date != null && mounted) setState(() => _date = date);
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.memory != null;
    final hasPhoto = widget.memory?.media.isNotEmpty ?? false;
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(editing ? 'Edit memory' : 'New memory'),
            const SizedBox(height: 16),
            AppTextField(
              controller: _title,
              hint: 'What happened?',
              autofocus: true,
              maxLength: 200,
            ),
            const SizedBox(height: 10),
            AppTextField(
              controller: _body,
              hint: 'Notes (optional)',
              maxLength: 5000,
              maxLines: 3,
            ),
            const SizedBox(height: 12),
            AppButton(formatDate(_date), primary: false, onTap: _pickDate),
            const SizedBox(height: 10),
            AppButton(
              _photo == null
                  ? (hasPhoto ? 'Add another photo' : 'Add a photo')
                  : 'Photo picked',
              primary: false,
              onTap: _pickPhoto,
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: Nest.ui(13, 18, FontWeight.w500, color: Nest.red),
              ),
            ],
            const SizedBox(height: 22),
            AppButton(
              'Cancel',
              primary: false,
              onTap: () => Navigator.of(context).pop(),
            ),
            const SizedBox(height: 10),
            AppButton(
              'Save',
              onTap: () {
                final title = _title.text.trim();
                if (title.isEmpty) return;
                Navigator.of(context).pop(
                  _MemoryDraft(
                    title,
                    _body.text.trim().isEmpty ? null : _body.text.trim(),
                    _date,
                    _photo,
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
