import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'format.dart';
import 'session.dart';
import 'theme.dart';

/// Plans, approved design shots/plans-v4: next date, countdown, bucket list,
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
  Map<String, IdeaVote>? _ideaVotes;
  String? _error;
  bool _busy = false;

  // Keeps the deck's place when a line above it appears after load.
  final _deckKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    Session.revision.addListener(_reload);
    if (api.configured) _load();
  }

  @override
  void dispose() {
    Session.revision.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) setState(() {});
    if (api.configured) _load();
  }

  Future<void> _load() async {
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
    try {
      final bucket = await api.bucket();
      if (mounted) setState(() => _bucket = bucket);
    } catch (_) {
      // Leave the section empty rather than faking entries.
    }
    try {
      final memories = await api.memories();
      if (mounted) setState(() => _memories = memories);
    } catch (_) {
      // Same.
    }
    try {
      final votes = await api.ideasState();
      if (mounted) setState(() => _ideaVotes = votes);
    } catch (_) {
      // Leave the deck unlabelled rather than guessing at a partner's vote.
    }
  }

  Future<bool> _guard(Future<void> Function() action) async {
    if (_busy) return false;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      await _load();
      return true;
    } catch (e) {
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
    final draft = await showDialog<Object>(
      context: context,
      builder: (_) => const _PlanDialog(),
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
    });
  }

  Future<void> _editPlan(Plan plan) async {
    final result = await showDialog<Object>(
      context: context,
      builder: (_) => _PlanDialog(plan: plan),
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
    });
  }

  Future<void> _addBucketItem() async {
    final draft = await showDialog<_BucketDraft>(
      context: context,
      builder: (_) => const _BucketDialog(),
    );
    if (draft == null || !mounted) return;
    await _guard(() async {
      await api.createBucketItem(
        title: draft.title,
        targetDate: draft.targetDate,
      );
    });
  }

  Future<void> _toggleBucket(BucketItem item) async {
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
    final draft = await showDialog<_MemoryDraft>(
      context: context,
      builder: (_) => const _MemoryDialog(),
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
    });
  }

  Future<void> _editMemory(MemoryItem memory) async {
    final draft = await showDialog<_MemoryDraft>(
      context: context,
      builder: (_) => _MemoryDialog(memory: memory),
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
    });
  }

  Future<void> _deleteMemory(MemoryItem memory) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this memory?'),
        content: const Text('The entry goes for both of you.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _guard(() async {
      await api.deleteMemory(memory.id);
      await Session.publishWidgets();
    });
  }

  /// Posts one swipe. No server or no house yet: the card still moves on,
  /// but nothing claims the vote went anywhere.
  Future<void> _vote(String idea, bool liked) async {
    if (!api.configured || !Couple.paired) return;
    await _guard(() async {
      await api.ideasVote(idea, liked);
    });
  }

  Future<void> _addIdeaToBucket(String title) => _guard(() async {
    await api.createBucketItem(title: title);
  });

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
    final canVote = configured && Couple.paired;
    final matched = [
      for (final idea in _ideas)
        if (canVote && (_ideaVotes?[idea.$1]?.matched ?? false)) idea,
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
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                _error!,
                style: Nest.ui(
                  15,
                  20,
                  FontWeight.w500,
                  color: colors.destructive,
                ),
              ),
            ),
          const SizedBox(height: 20),
          if (!configured)
            Text(
              'Demo mode: plans, the bucket list and memories need a server '
              'address built in with --dart-define=BIRDHOUSE_SERVER.',
              style: Nest.ui(
                14,
                20,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            )
          else ...[
            _NextPlanCard(
              plan: next,
              colors: colors,
              onTap: next == null ? _addPlan : () => _editPlan(next),
            ),
            const SizedBox(height: 14),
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
          _SectionHeader(
            title: 'Bucket list',
            colors: colors,
            actionLabel: configured ? 'Add' : null,
            onAction: configured && !_busy ? _addBucketItem : null,
          ),
          const SizedBox(height: 6),
          if (!configured)
            Text(
              'Not available in demo mode.',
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
          if (!configured)
            Text(
              'Not available in demo mode.',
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
                ? 'Swipe right to like, left to pass. Ideas you both like '
                      'land in Matches below.'
                : configured
                ? 'Hand-written ideas for two people in different places. '
                      'Pair up to like ideas with your partner.'
                : 'Hand-written ideas for two people in different places. '
                      'Browse them here; likes need a server.',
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
            votes: _ideaVotes ?? const {},
            canVote: canVote,
            onDecide: _vote,
          ),
          if (canVote) ...[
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
                  onList: bucket.any((b) => b.title == idea.$3),
                  onAdd: _busy ? null : () => _addIdeaToBucket(idea.$3),
                ),
                const SizedBox(height: 10),
              ],
          ],
        ],
      ),
    );
  }
}

/// Hand-written long-distance ideas (spec 9 allows a list rather than an
/// AI service for the first version). The first field is the slug the two
/// phones send as the vote id; it must stay stable, so it is never the
/// list index, which shifts when the list changes.
const _ideas = <(String, String, String)>[
  (
    'cook-along',
    'From anywhere · 2 hours',
    'Cook the same recipe, cameras on, the loser washes up on call.',
  ),
  (
    'same-film',
    'From anywhere · one evening',
    'Same film, press play on three. Stay on call, no pausing without asking.',
  ),
  (
    'guided-walk',
    'From anywhere · 1 hour',
    'One of you walks, the other picks every turn. End where the road decides.',
  ),
  (
    'video-tour',
    'From anywhere · 20 minutes',
    'Show each other one street, one market or one view on video, narrated '
        'like a tour only you get.',
  ),
  (
    'song-week',
    'From anywhere · a week',
    'Send each other a song a week and listen together on call once.',
  ),
];

/// The swipe deck (spec 9): the top card follows the finger and flies off
/// past a threshold, with Pass/Like buttons underneath for anyone who cannot
/// swipe. Hand-rolled on one AnimationController, no swipe package.
class _IdeaDeck extends StatefulWidget {
  final Map<String, IdeaVote> votes;
  final bool canVote;
  final Future<void> Function(String idea, bool liked) onDecide;

  const _IdeaDeck({
    super.key,
    required this.votes,
    required this.canVote,
    required this.onDecide,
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
  int _index = 0;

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

  void _throwOff(double to, String slug, bool liked) {
    _arc = Tween<double>(begin: _offset, end: to);
    _flight.forward(from: 0).whenComplete(() {
      if (!mounted) return;
      setState(() {
        _index++;
        _drag = 0;
        _arc = null;
      });
      _flight.value = 0;
      widget.onDecide(slug, liked);
    });
  }

  void _springBack() {
    _arc = Tween<double>(begin: _offset, end: 0);
    _flight.forward(from: 0).whenComplete(() {
      if (!mounted) return;
      setState(() {
        _drag = 0;
        _arc = null;
      });
      _flight.value = 0;
    });
  }

  void _dragTo(DragUpdateDetails d) {
    if (_flight.isAnimating) return;
    setState(() => _drag += d.delta.dx);
  }

  void _dragEnd(DragEndDetails d) {
    if (_flight.isAnimating || _index >= _ideas.length) return;
    final width = MediaQuery.sizeOf(context).width;
    final velocity = d.primaryVelocity ?? 0;
    if (_drag.abs() > width * 0.28 || velocity.abs() > 700) {
      final liked = velocity.abs() > 600 ? velocity > 0 : _drag > 0;
      _throwOff(liked ? width * 1.2 : -width * 1.2, _ideas[_index].$1, liked);
    } else {
      _springBack();
    }
  }

  void _tap(bool liked) {
    if (_flight.isAnimating || _index >= _ideas.length) return;
    final width = MediaQuery.sizeOf(context).width;
    _throwOff(liked ? width * 1.2 : -width * 1.2, _ideas[_index].$1, liked);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    if (_index >= _ideas.length) {
      return Container(
        height: 230,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: colors.muted,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              'That is all the ideas.',
              style: Nest.ui(
                16,
                22,
                FontWeight.w600,
                color: colors.foreground,
              ),
            ),
            TextButton(
              onPressed: () => setState(() => _index = 0),
              child: const Text('Start over'),
            ),
          ],
        ),
      );
    }
    final idea = _ideas[_index];
    final behind = _index + 1 < _ideas.length ? _ideas[_index + 1] : null;
    final offset = _offset;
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
                child: Transform.rotate(
                  angle: offset / 600,
                  child: GestureDetector(
                    onHorizontalDragUpdate: _dragTo,
                    onHorizontalDragEnd: _dragEnd,
                    child: _card(idea, colors, top: true),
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
              '${_ideas.length - _index} left',
              style: Nest.ui(
                13,
                17,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _card(
    (String, String, String) idea,
    FColors colors, {
    required bool top,
  }) {
    final vote = widget.votes[idea.$1];
    return Container(
      height: 230,
      padding: const EdgeInsets.all(18),
      decoration: top
          ? BoxDecoration(
              color: colors.muted,
              borderRadius: BorderRadius.circular(20),
            )
          : BoxDecoration(
              color: colors.background,
              border: Border.all(color: colors.border),
              borderRadius: BorderRadius.circular(20),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            idea.$2.toUpperCase(),
            style: Nest.ui(
              12,
              16,
              FontWeight.w700,
              color: colors.mutedForeground,
            ).copyWith(letterSpacing: 1.1),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Text(
              idea.$3,
              maxLines: 5,
              overflow: TextOverflow.ellipsis,
              style: Nest.ui(16, 22, FontWeight.w600, color: colors.foreground),
            ),
          ),
          if (vote != null) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                _voteChip(
                  'You',
                  vote.me,
                  Nest.partnerA(context),
                  Nest.partnerAText(context),
                ),
                const SizedBox(width: 8),
                _voteChip(
                  'Partner',
                  vote.partner,
                  Nest.partnerB(context),
                  Nest.partnerBText(context),
                ),
                if (vote.matched) ...[
                  const SizedBox(width: 8),
                  Text(
                    'Match',
                    style: Nest.ui(
                      12,
                      16,
                      FontWeight.w700,
                      color: Nest.online(context),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _voteChip(
    String label,
    bool liked,
    Color color,
    Color textColor,
  ) {
    final colors = context.theme.colors;
    final fg = liked ? textColor : colors.mutedForeground;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: liked ? color.withValues(alpha: 0.14) : null,
        border: Border.all(color: liked ? color : colors.border),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(liked ? Icons.check : Icons.close, size: 12, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: Nest.ui(12, 16, FontWeight.w600, color: fg),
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
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                '$actionLabel →',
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
                    'OUR NEXT DATE',
                    style: Nest.ui(
                      12,
                      16,
                      FontWeight.w700,
                      color: colors.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 4),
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
                        : '${formatWeekdayTime(p.startsAt!)} · ${formatCountdown(p.startsAt!)}',
                    style: Nest.ui(
                      14,
                      19,
                      FontWeight.w600,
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
                    ].join(' · '),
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
          GestureDetector(
            onTap: onToggle,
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
  final (String, String, String) idea;
  final FColors colors;
  final bool onList;
  final VoidCallback? onAdd;

  const _MatchRow({
    required this.idea,
    required this.colors,
    required this.onList,
    this.onAdd,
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
            idea.$3,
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
            FilledButton(
              onPressed: onAdd,
              child: const Text('Add to bucket list'),
            ),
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

class _PlanDialog extends StatefulWidget {
  final Plan? plan;
  const _PlanDialog({this.plan});

  @override
  State<_PlanDialog> createState() => _PlanDialogState();
}

class _PlanDialogState extends State<_PlanDialog> {
  late final TextEditingController _title = TextEditingController(
    text: widget.plan?.title ?? '',
  );
  late final TextEditingController _notes = TextEditingController(
    text: widget.plan?.notes ?? '',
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
    final date = await showDatePicker(
      context: context,
      initialDate: _when,
      firstDate: DateTime.now().subtract(const Duration(days: 365 * 5)),
      lastDate: DateTime.now().add(const Duration(days: 365 * 5)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_when),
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
    return AlertDialog(
      title: Text(editing ? 'Plan' : 'New plan'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _title,
              autofocus: true,
              maxLength: 200,
              decoration: const InputDecoration(
                hintText: 'What is it? A call, a trip, a film',
                counterText: '',
              ),
            ),
            TextField(
              controller: _location,
              maxLength: 200,
              decoration: const InputDecoration(
                hintText: 'Where (optional)',
                counterText: '',
              ),
            ),
            TextField(
              controller: _notes,
              maxLength: 2000,
              maxLines: 2,
              decoration: const InputDecoration(
                hintText: 'Notes (optional)',
                counterText: '',
              ),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _pickWhen,
              icon: const Icon(Icons.calendar_today_outlined, size: 18),
              label: Text(formatWeekdayTime(_when)),
            ),
            if (editing && status == 'planned')
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, _draftWith('done')),
                    child: const Text('Mark done'),
                  ),
                  TextButton(
                    onPressed: () =>
                        Navigator.pop(context, _draftWith('cancelled')),
                    child: const Text('Cancel plan'),
                  ),
                ],
              ),
          ],
        ),
      ),
      actions: [
        if (editing)
          TextButton(
            onPressed: () => Navigator.pop(context, 'delete'),
            child: const Text('Delete'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        FilledButton(
          onPressed: () {
            if (_title.text.trim().isEmpty) return;
            Navigator.pop(context, _draftWith(null));
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _BucketDraft {
  final String title;
  final String? targetDate;
  const _BucketDraft(this.title, this.targetDate);
}

class _BucketDialog extends StatefulWidget {
  const _BucketDialog();

  @override
  State<_BucketDialog> createState() => _BucketDialogState();
}

class _BucketDialogState extends State<_BucketDialog> {
  final _title = TextEditingController();
  DateTime? _date;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _date ?? now,
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: now.add(const Duration(days: 365 * 10)),
    );
    if (date != null && mounted) setState(() => _date = date);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Bucket list'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _title,
            autofocus: true,
            maxLength: 200,
            decoration: const InputDecoration(
              hintText: 'Something to try together',
              counterText: '',
            ),
          ),
          TextButton.icon(
            onPressed: _pickDate,
            icon: const Icon(Icons.calendar_today_outlined, size: 18),
            label: Text(_date == null ? 'Optional date' : formatDate(_date!)),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final title = _title.text.trim();
            if (title.isEmpty) return;
            Navigator.pop(
              context,
              _BucketDraft(title, _date == null ? null : isoDate(_date!)),
            );
          },
          child: const Text('Add'),
        ),
      ],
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

class _MemoryDialog extends StatefulWidget {
  /// Non-null when editing an existing memory; null creates a new one.
  final MemoryItem? memory;
  const _MemoryDialog({this.memory});

  @override
  State<_MemoryDialog> createState() => _MemoryDialogState();
}

class _MemoryDialogState extends State<_MemoryDialog> {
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
      if (mounted) setState(() => _error = 'Could not open the photo.');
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
    final date = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: now.subtract(const Duration(days: 365 * 20)),
      lastDate: now.add(const Duration(days: 1)),
    );
    if (date != null && mounted) setState(() => _date = date);
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.memory != null;
    final hasPhoto = widget.memory?.media.isNotEmpty ?? false;
    return AlertDialog(
      title: Text(editing ? 'Edit memory' : 'New memory'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _title,
              autofocus: true,
              maxLength: 200,
              decoration: const InputDecoration(
                hintText: 'What happened?',
                counterText: '',
              ),
            ),
            TextField(
              controller: _body,
              maxLength: 5000,
              maxLines: 3,
              decoration: const InputDecoration(
                hintText: 'Notes (optional)',
                counterText: '',
              ),
            ),
            TextButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.calendar_today_outlined, size: 18),
              label: Text(formatDate(_date)),
            ),
            TextButton.icon(
              onPressed: _pickPhoto,
              icon: const Icon(Icons.photo_outlined, size: 18),
              label: Text(
                _photo == null
                    ? (hasPhoto ? 'Add another photo' : 'Add a photo')
                    : 'Photo picked',
              ),
            ),
            if (_error != null)
              Text(
                _error!,
                style: Nest.ui(13, 18, FontWeight.w500, color: Nest.red),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final title = _title.text.trim();
            if (title.isEmpty) return;
            Navigator.pop(
              context,
              _MemoryDraft(
                title,
                _body.text.trim().isEmpty ? null : _body.text.trim(),
                _date,
                _photo,
              ),
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
