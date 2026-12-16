import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'coins_page.dart';
import 'demo_data.dart';
import 'economy.dart';
import 'notes_page.dart';
import 'session.dart';
import 'theme.dart';

/// Home, approved design 2026-12-15: wordmark and avatars, days and streak
/// card, Daily Spark, partner note and doodle, next plan, game strip.
/// Colour always means a person: cobalt is you, tangerine is your partner,
/// citron belongs to the streak alone.
///
/// With a server configured every value here is the couple's own: days and
/// streak from /v1/me, the note from /v1/notes, the drawing from /v1/drawings
/// and the plan from /v1/plans. Without one the demo couple stands in.
class HomePage extends StatefulWidget {
  /// Switches the shell's tab (0 Home, 1 Draw, 2 Games, 3 Plans).
  final ValueChanged<int>? onNavigate;

  const HomePage({super.key, this.onNavigate});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Spark? _spark;
  String? _sparkError;
  String? _demoAnswer;
  List<LoveNote>? _notes;
  List<Drawing>? _drawings;
  Plan? _plan;
  bool _loaded = false;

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
    if (api.configured) unawaited(_load());
  }

  Future<void> _load() async {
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
        setState(() => _sparkError = e is ApiException
            ? e.message
            : 'Could not load today\'s Spark.');
      }
    }
    try {
      final notes = await api.notes();
      if (mounted) setState(() => _notes = notes);
    } catch (_) {
      // A failed load shows "No note yet." rather than inventing one.
    }
    try {
      final drawings = await api.drawings();
      if (mounted) setState(() => _drawings = drawings);
    } catch (_) {
      // Same for drawings.
    }
    try {
      final plans = await api.plans(status: 'planned');
      final now = DateTime.now();
      final dated = plans.where((p) => p.startsAt != null).toList();
      final upcoming = dated.where((p) => p.startsAt!.isAfter(now)).toList();
      final pool = upcoming.isNotEmpty ? upcoming : dated;
      pool.sort((a, b) => a.startsAt!.compareTo(b.startsAt!));
      if (mounted) setState(() => _plan = pool.isEmpty ? null : pool.first);
    } catch (_) {
      // No plan line rather than a made-up one.
    }
    if (mounted) setState(() => _loaded = true);
  }

  Future<void> _answer(String answer) async {
    if (!api.configured) {
      setState(() => _demoAnswer = answer);
      return;
    }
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
        setState(() => _sparkError = e is ApiException
            ? e.message
            : 'Could not send your answer.');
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
        : Demo.partnerNote;
    final partnerDrawings = (_drawings ?? const <Drawing>[])
        .where((d) => !d.mine && d.media?.downloadUrl != null)
        .toList();
    final partnerDrawing = configured
        ? (partnerDrawings.isEmpty ? null : partnerDrawings.first)
        : null;

    return RefreshIndicator(
      onRefresh: Session.refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
        children: [
          Row(
            children: [
              const Wordmark(size: 26),
              const Spacer(),
              const _CoinPill(),
              const SizedBox(width: 10),
              _Avatar(
                initial: _initial(Couple.selfName),
                color: Nest.partnerA(context),
              ),
              Transform.translate(
                offset: const Offset(-10, 0),
                child: _Avatar(
                  initial: _initial(Couple.partnerName),
                  color: Nest.partnerB(context),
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
                : () => widget.onNavigate!(0),
          ),
          const SizedBox(height: 12),
          _DaysCard(colors: colors),
          const SizedBox(height: 14),
          _SparkCard(
            colors: colors,
            spark: _spark,
            error: _sparkError,
            demoAnswer: _demoAnswer,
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
          _ShortcutRow(
            colors: colors,
            icon: Icons.sports_esports_outlined,
            label: 'Games',
            sublabel: 'Nineteen boards and quizzes for two',
            onTap: widget.onNavigate == null
                ? null
                : () => widget.onNavigate!(2),
          ),
        ],
      ),
    );
  }
}

String _initial(String name) => name.isEmpty ? '?' : name[0].toUpperCase();

class _Avatar extends StatelessWidget {
  final String initial;
  final Color color;
  const _Avatar({required this.initial, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: context.theme.colors.background, width: 2.5),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: Nest.ui(16, 18, FontWeight.w700, color: Nest.n0),
      ),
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
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: body,
    );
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
    final Color dot;
    if (!configured) {
      text = '${Couple.partnerName} is drawing now';
      dot = Nest.online(context);
    } else if (Couple.partnerOnline) {
      text = '${Couple.partnerName} is online';
      dot = Nest.online(context);
    } else if (Couple.partnerLastSeen != null) {
      text = '${Couple.partnerName} was last seen '
          '${_ago(Couple.partnerLastSeen!)}';
      dot = colors.mutedForeground;
    } else {
      text = '${Couple.partnerName} has not opened the app yet';
      dot = colors.mutedForeground;
    }
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Row(
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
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
                  'days together · since ${Couple.togetherSince}',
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
              color: Nest.citron,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.bolt, size: 17, color: Nest.citronDeep),
                const SizedBox(width: 4),
                Text(
                  '${Couple.streak} day streak',
                  style: Nest.ui(
                    14,
                    18,
                    FontWeight.w700,
                    color: Nest.citronDeep,
                  ),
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
/// shortcut: no server configured means the demo question with a local
/// answer dialog; a configured server that cannot be reached (or an
/// unpaired account) says so instead of showing demo data as real.
class _SparkCard extends StatelessWidget {
  final FColors colors;
  final Spark? spark;
  final String? error;
  final String? demoAnswer;
  final Future<void> Function(String answer) onAnswer;

  const _SparkCard({
    required this.colors,
    required this.spark,
    required this.error,
    required this.demoAnswer,
    required this.onAnswer,
  });

  Future<void> _ask(BuildContext context) async {
    final controller = TextEditingController();
    final answer = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Daily Spark'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 500,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'Your answer, sealed until you both answer',
            counterText: '',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Seal it'),
          ),
        ],
      ),
    );
    if (answer == null || answer.isEmpty) return;
    await onAnswer(answer);
  }

  @override
  Widget build(BuildContext context) {
    final prompt = spark?.prompt ?? Demo.sparkQuestion;
    final myAnswer = spark?.myAnswer ?? demoAnswer;
    final partnerAnswer = spark?.partnerAnswer;
    final partnerAnswered = spark?.partnerAnswered ?? true; // demo copy
    final status =
        error ??
        (partnerAnswer != null
            ? '${Couple.partnerName}: "$partnerAnswer"'
            : myAnswer != null
            ? 'Sealed. It opens when ${Couple.partnerName} answers.'
            : partnerAnswered
            ? '${Couple.partnerName} answered. Yours opens both.'
            : 'Answer first, or wait for ${Couple.partnerName}. Either way it stays sealed.');
    return _Card(
      color: Nest.partnerA(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'DAILY SPARK',
            style: Nest.ui(12, 16, FontWeight.w700, color: Nest.n0).copyWith(
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            prompt,
            style: Nest.display(24, 30, FontWeight.w700, color: Nest.n0),
          ),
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
                FilledButton(
                  onPressed: () => _ask(context),
                  style: FilledButton.styleFrom(
                    backgroundColor: Nest.n0,
                    foregroundColor: Nest.n900,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 12,
                    ),
                  ),
                  child: Text(
                    'Answer',
                    style: Nest.ui(15, 19, FontWeight.w600),
                  ),
                ),
              if (myAnswer == null) const SizedBox(width: 12),
              Expanded(
                child: Text(
                  status,
                  style: Nest.ui(13, 18, FontWeight.w500, color: Nest.n0),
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
  final VoidCallback? onTap;

  const _NoteCard({
    required this.colors,
    required this.body,
    required this.note,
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
              _Avatar(
                initial: _initial(Couple.partnerName),
                color: Nest.partnerB(context),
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
          if (body == null || body!.isEmpty)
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
          const SizedBox(height: 8),
          Text(
            note?.createdAt == null
                ? (api.configured ? 'on your widget' : 'on your widget since 7:04')
                : 'on your widget ${_ago(note!.createdAt!)}',
            style: Nest.ui(
              12,
              16,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
        ],
      ),
    );
  }
}

/// "just now", "20 min ago", "3 h ago", "yesterday", "4 days ago".
String _ago(DateTime then) {
  final diff = DateTime.now().difference(then);
  if (diff.inMinutes < 1) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} h ago';
  if (diff.inDays == 1) return 'yesterday';
  return '${diff.inDays} days ago';
}

/// The partner's latest drawing, from /v1/drawings.
class _DoodleCard extends StatelessWidget {
  final FColors colors;
  final bool configured;
  final Drawing? drawing;
  final VoidCallback? onTap;

  const _DoodleCard({
    required this.colors,
    required this.configured,
    required this.drawing,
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
            child: configured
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
            configured
                ? (drawing == null ? 'No drawing yet' : 'latest drawing')
                : 'our place, one day',
            style: Nest.ui(13, 17, FontWeight.w600, color: Nest.n900),
          ),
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
    canvas.drawCircle(
      Offset(size.width - 24, 22),
      13,
      stroke..color = sun,
    );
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

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = [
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

  String _when(DateTime d) {
    final hh = d.hour.toString().padLeft(2, '0');
    final mm = d.minute.toString().padLeft(2, '0');
    return '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]} · $hh:$mm';
  }

  String _countdown(DateTime d) {
    final today = DateTime.now();
    final days = DateTime(
      d.year,
      d.month,
      d.day,
    ).difference(DateTime(today.year, today.month, today.day)).inDays;
    if (days >= 1) return days == 1 ? 'tomorrow' : 'in $days days';
    if (days == 0) return 'today';
    return 'just passed';
  }

  @override
  Widget build(BuildContext context) {
    final configured = api.configured;
    final p = plan;
    final title = configured
        ? p?.title ?? (loaded ? 'No plan yet' : 'Loading…')
        : Demo.nextPlanTitle;
    final when = configured
        ? (p?.startsAt == null
              ? 'Add one from Plans'
              : '${_when(p!.startsAt!)} · ${_countdown(p.startsAt!)}')
        : Demo.nextPlanWhen;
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


/// Love Coins balance, sitting in the header. Tap for the coins page.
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
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const CoinsPage()),
          ),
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
