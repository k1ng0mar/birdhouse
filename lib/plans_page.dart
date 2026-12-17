import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'session.dart';
import 'theme.dart';

/// Plans, approved design shots/plans-v4: next date, countdown, bucket list,
/// memories, and hand-written long-distance date ideas. Everything except
/// the ideas comes from the server: /v1/plans, /v1/bucket and /v1/memories.
/// Colour means a person: cobalt is you, tangerine is your partner.

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _fmtWhen(DateTime d) {
  final hh = d.hour.toString().padLeft(2, '0');
  final mm = d.minute.toString().padLeft(2, '0');
  return '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]} · $hh:$mm';
}

String _fmtDate(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

String _countdown(DateTime d) {
  final today = DateTime.now();
  final days = DateTime(
    d.year,
    d.month,
    d.day,
  ).difference(DateTime(today.year, today.month, today.day)).inDays;
  if (days >= 1) return days == 1 ? 'tomorrow' : 'in $days days';
  if (days == 0) return 'today';
  return 'passed';
}

class PlansPage extends StatefulWidget {
  const PlansPage({super.key});

  @override
  State<PlansPage> createState() => _PlansPageState();
}

class _PlansPageState extends State<PlansPage> {
  List<Plan>? _plans;
  List<BucketItem>? _bucket;
  List<MemoryItem>? _memories;
  String? _error;
  bool _busy = false;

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
        setState(() => _error =
            e is ApiException ? e.message : 'Could not load plans.');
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
          () => _error = e is ApiException ? e.message : 'Something went wrong.',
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
      await api.createMemory(
        title: draft.title,
        body: draft.body,
        happenedOn: isoDate(draft.date),
        mediaIds: mediaIds,
      );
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
      await api.replaceMemory(
        memory.id,
        title: draft.title,
        body: draft.body,
        happenedOn: isoDate(draft.date),
        mediaIds: mediaId == null ? null : [mediaId, ...existing],
      );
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

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final configured = api.configured;
    final plans = _plans ?? const <Plan>[];
    final upcoming = plans.where((p) => p.status == 'planned').toList()
      ..sort(
        (a, b) => (a.startsAt ?? DateTime(0)).compareTo(b.startsAt ?? DateTime(0)),
      );
    final past = plans.where((p) => p.status != 'planned').toList()
      ..sort(
        (a, b) =>
            (b.startsAt ?? DateTime(0)).compareTo(a.startsAt ?? DateTime(0)),
      );
    final next = upcoming.isEmpty ? null : upcoming.first;
    final bucket = _bucket ?? const <BucketItem>[];
    final memories = _memories ?? const <MemoryItem>[];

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
            'Hand-written ideas for two people in different places. Nothing '
            'here is shared or swiped.',
            style: Nest.ui(
              14,
              20,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 10),
          for (final idea in _ideas) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: colors.muted,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    idea.$1.toUpperCase(),
                    style: Nest.ui(
                      12,
                      16,
                      FontWeight.w700,
                      color: colors.mutedForeground,
                    ).copyWith(letterSpacing: 1.1),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    idea.$2,
                    style: Nest.ui(
                      16,
                      22,
                      FontWeight.w600,
                      color: colors.foreground,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Hand-written long-distance ideas (spec §9 allows a list rather than an
/// AI service for the first version).
const _ideas = <(String, String)>[
  (
    'From anywhere · 2 hours',
    'Cook the same recipe, cameras on, the loser washes up on call.',
  ),
  (
    'From anywhere · one evening',
    'Same film, press play on three. Stay on call, no pausing without asking.',
  ),
  (
    'From anywhere · 1 hour',
    'One of you walks, the other picks every turn. End where the road decides.',
  ),
  (
    'From anywhere · 20 minutes',
    'Show each other one street, one market or one view on video, narrated '
        'like a tour only you get.',
  ),
  (
    'From anywhere · a week',
    'Send each other a song a week and listen together on call once.',
  ),
];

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
                        : '${_fmtWhen(p.startsAt!)} · ${_countdown(p.startsAt!)}',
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
                    style: Nest.ui(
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
                      if (plan.startsAt != null) _fmtWhen(plan.startsAt!),
                      if (plan.location != null && plan.location!.isNotEmpty)
                        plan.location!,
                      if (done)
                        'done'
                      else if (cancelled)
                        'cancelled',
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
              label: Text(_fmtWhen(_when)),
            ),
            if (editing && status == 'planned')
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () =>
                        Navigator.pop(context, _draftWith('done')),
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
            label: Text(_date == null ? 'Optional date' : _fmtDate(_date!)),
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
              label: Text(_fmtDate(_date)),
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
                style: Nest.ui(
                  13,
                  18,
                  FontWeight.w500,
                  color: Nest.red,
                ),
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
