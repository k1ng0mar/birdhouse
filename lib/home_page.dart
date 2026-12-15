import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'app_config.dart';
import 'demo_data.dart';
import 'theme.dart';

/// Home, approved design 2026-12-15: wordmark and avatars, days and streak
/// card, Daily Spark, partner note and doodle, next plan, game strip.
/// Colour always means a person: cobalt is you, tangerine is your partner,
/// citron belongs to the streak alone.
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
      children: [
        Row(
          children: [
            const Wordmark(size: 26),
            const Spacer(),
            _Avatar(initial: 'M', color: Nest.partnerA(context)),
            Transform.translate(
              offset: const Offset(-10, 0),
              child: _Avatar(initial: 'L', color: Nest.partnerB(context)),
            ),
          ],
        ),
        const SizedBox(height: 24),
        _DaysCard(colors: colors),
        const SizedBox(height: 14),
        _SparkCard(colors: colors),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _NoteCard(colors: colors)),
            const SizedBox(width: 12),
            Expanded(child: _DoodleCard(colors: colors)),
          ],
        ),
        const SizedBox(height: 14),
        _PlanRow(colors: colors),
        const SizedBox(height: 12),
        _GameStrip(colors: colors),
      ],
    );
  }
}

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
      child: Text(initial,
          style: Nest.ui(16, 18, FontWeight.w700, color: Nest.n0)),
    );
  }
}

class _Card extends StatelessWidget {
  final Widget child;
  final Color? color;
  const _Card({required this.child, this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: color ?? context.theme.colors.muted,
        borderRadius: BorderRadius.circular(24),
      ),
      child: child,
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
                Text('${Demo.daysTogether}',
                    style: Nest.display(52, 54, FontWeight.w800,
                        color: colors.foreground)),
                Text('days together · since ${Demo.togetherSince}',
                    style: Nest.ui(14, 19, FontWeight.w500,
                        color: colors.mutedForeground)),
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
                Text('${Demo.streak} day streak',
                    style: Nest.ui(14, 18, FontWeight.w700,
                        color: Nest.citronDeep)),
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
class _SparkCard extends StatefulWidget {
  final FColors colors;
  const _SparkCard({required this.colors});

  @override
  State<_SparkCard> createState() => _SparkCardState();
}

class _SparkCardState extends State<_SparkCard> {
  Spark? _spark; // null until fetched, and always null in demo mode
  String? _error;
  String? _demoAnswer;

  @override
  void initState() {
    super.initState();
    if (api.configured) _load();
  }

  Future<void> _load() async {
    try {
      final spark = await api.sparkToday();
      if (mounted) setState(() => _spark = spark);
    } catch (e) {
      if (mounted) {
        setState(() => _error =
            e is ApiException ? e.message : 'Could not load today\'s Spark.');
      }
    }
  }

  Future<void> _answer() async {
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
    if (answer == null || answer.isEmpty || !mounted) return;
    if (!api.configured) {
      setState(() => _demoAnswer = answer);
      return;
    }
    try {
      final spark = await api.sparkAnswer(answer);
      if (mounted) setState(() { _spark = spark; _error = null; });
    } catch (e) {
      if (mounted) {
        setState(() => _error =
            e is ApiException ? e.message : 'Could not send your answer.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final spark = _spark;
    final prompt = spark?.prompt ?? Demo.sparkQuestion;
    final myAnswer = spark?.myAnswer ?? _demoAnswer;
    final partnerAnswer = spark?.partnerAnswer;
    final partnerAnswered = spark?.partnerAnswered ?? true; // demo copy
    final status = _error ??
        (partnerAnswer != null
            ? '${Demo.partnerName}: "$partnerAnswer"'
            : myAnswer != null
            ? 'Sealed. It opens when ${Demo.partnerName} answers.'
            : partnerAnswered
            ? '${Demo.partnerName} answered. Yours opens both.'
            : 'Answer first, or wait for ${Demo.partnerName}. Either way it stays sealed.');
    return _Card(
      color: Nest.partnerA(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('DAILY SPARK',
              style: Nest.ui(12, 16, FontWeight.w700, color: Nest.n0)
                  .copyWith(letterSpacing: 1.2)),
          const SizedBox(height: 10),
          Text(prompt,
              style: Nest.display(24, 30, FontWeight.w700, color: Nest.n0)),
          if (myAnswer != null) ...[
            const SizedBox(height: 10),
            Text('You: "$myAnswer"',
                style: Nest.ui(15, 20, FontWeight.w600, color: Nest.n0)),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              if (myAnswer == null)
                FilledButton(
                  onPressed: _answer,
                  style: FilledButton.styleFrom(
                    backgroundColor: Nest.n0,
                    foregroundColor: Nest.n900,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 22, vertical: 12),
                  ),
                  child: Text('Answer',
                      style: Nest.ui(15, 19, FontWeight.w600)),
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

class _NoteCard extends StatelessWidget {
  final FColors colors;
  const _NoteCard({required this.colors});

  @override
  Widget build(BuildContext context) {
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _Avatar(initial: 'L', color: Nest.partnerB(context)),
              const SizedBox(width: 8),
              Text(Demo.partnerName,
                  style: Nest.ui(14, 18, FontWeight.w600,
                      color: colors.foreground)),
            ],
          ),
          const SizedBox(height: 14),
          Text('“${Demo.partnerNote}”',
              style: Nest.display(20, 26, FontWeight.w700,
                  color: colors.foreground)),
          const SizedBox(height: 8),
          Text('on your widget since 7:04',
              style: Nest.ui(12, 16, FontWeight.w500,
                  color: colors.mutedForeground)),
        ],
      ),
    );
  }
}

class _DoodleCard extends StatelessWidget {
  final FColors colors;
  const _DoodleCard({required this.colors});

  @override
  Widget build(BuildContext context) {
    return _Card(
      color: Nest.n0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 92,
            child: CustomPaint(
              size: const Size(double.infinity, 92),
              painter: _DoodlePainter(
                house: Nest.partnerB(context),
                sun: Nest.partnerA(context),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text('our place, one day',
              style: Nest.ui(13, 17, FontWeight.w600, color: Nest.n900)),
          Text('${Demo.partnerName} drew this',
              style: Nest.ui(12, 16, FontWeight.w500, color: Nest.n500)),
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

class _PlanRow extends StatelessWidget {
  final FColors colors;
  const _PlanRow({required this.colors});

  @override
  Widget build(BuildContext context) {
    return _Card(
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: colors.foreground,
              borderRadius: BorderRadius.circular(15),
            ),
            child: Icon(Icons.calendar_today_outlined,
                size: 21, color: colors.background),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(Demo.nextPlanTitle,
                    style: Nest.ui(16, 21, FontWeight.w600,
                        color: colors.foreground)),
                Text(Demo.nextPlanWhen,
                    style: Nest.ui(13, 18, FontWeight.w500,
                        color: colors.mutedForeground)),
              ],
            ),
          ),
          Icon(Icons.chevron_right, color: colors.mutedForeground),
        ],
      ),
    );
  }
}

class _GameStrip extends StatelessWidget {
  final FColors colors;
  const _GameStrip({required this.colors});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: BoxDecoration(
        color: colors.foreground,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Icon(Icons.sports_esports_outlined,
              size: 21, color: colors.background),
          const SizedBox(width: 12),
          Expanded(
            child: Text('Four in a Row · ${Demo.gameStrip}',
                style: Nest.ui(15, 20, FontWeight.w600,
                    color: colors.background)),
          ),
          Icon(Icons.chevron_right, color: colors.background),
        ],
      ),
    );
  }
}
