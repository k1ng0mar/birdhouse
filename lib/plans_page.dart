import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'demo_data.dart';
import 'theme.dart';

/// Plans, approved design shots/plans-v4 (05-plans, 09-date-ideas,
/// 10-memories): next date, countdown, bucket list, memories row, with
/// Date ideas and Memories as pushed pages in this file. Colour means a
/// person: cobalt is you, tangerine is your partner, citron is the streak
/// (the countdown sparkle is the one design exception).

// Local demo values: not in demo_data.dart yet, move there when it grows
// structured plan/memory data. Demo.nextPlanWhen carries the same facts
// as one string for Home.
const _nextDateWhen = 'Sat 20 Dec · 19:00';
const _countdown = 'in 3 days';
const _selfCity = 'Lagos';

enum _By { self, partner, both }

enum _Art { sunset, house, cook, milestone }

final _bucket = [
  (title: "Cook each other's favourite meal", trailing: 'Sat', by: _By.both),
  (
    title: '${Demo.partnerCity}, in person, no screens',
    trailing: 'Mar',
    by: _By.partner,
  ),
  (
    title: 'Finish the 1,000-piece puzzle over calls',
    trailing: '412 / 1,000',
    by: _By.self,
  ),
  // Revealed by See all.
  (title: 'Watch the same sunrise on call', trailing: 'Sun', by: _By.partner),
  (title: 'Send each other a song a week', trailing: 'Weekly', by: _By.self),
];

final _memories = [
  (
    kind: _Art.cook,
    title: 'First jollof cook-off',
    meta: '16 November · ${Demo.selfName} won, ${Demo.partnerName} disputes it',
    tag: '6 photos',
    tagBy: _By.self,
    pill: '16 Nov',
  ),
  (
    kind: _Art.house,
    title: 'The house doodle',
    meta: '2 November · drawn together, saved here',
    tag: 'Drawing',
    tagBy: _By.partner,
    pill: '2 Nov',
  ),
  (
    kind: _Art.milestone,
    title: 'Day 100',
    meta: '22 August · voice notes all day',
    tag: 'Milestone',
    tagBy: _By.both,
    pill: '22 Aug',
  ),
];

class PlansPage extends StatefulWidget {
  const PlansPage({super.key});

  @override
  State<PlansPage> createState() => _PlansPageState();
}

class _PlansPageState extends State<PlansPage> {
  int _chip = 0;
  bool _bucketExpanded = false;
  final _done = <int>{};

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final bucket = _bucketExpanded ? _bucket : _bucket.take(3).toList();
    return ListView(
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
            // shortcut: add-plan flow lands with sync; button is a stub.
            GestureDetector(
              onTap: () {},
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
                  child: Icon(Icons.add, size: 24, color: colors.foreground),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        _NextDateCard(colors: colors),
        const SizedBox(height: 14),
        _CountdownStrip(colors: colors),
        const SizedBox(height: 18),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _Chip(
                label: 'Date ideas',
                selected: _chip == 0,
                onTap: () {
                  setState(() => _chip = 0);
                  _push(const _DateIdeasPage());
                },
              ),
              const SizedBox(width: 10),
              // shortcut: no calendar page yet; chip only selects.
              _Chip(
                label: 'Calendar',
                selected: _chip == 1,
                onTap: () => setState(() => _chip = 1),
              ),
              const SizedBox(width: 10),
              _Chip(
                label: 'Long distance',
                selected: _chip == 2,
                onTap: () {
                  setState(() => _chip = 2);
                  _push(const _DateIdeasPage());
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 30),
        _SectionHeader(
          title: 'Bucket list',
          colors: colors,
          onSeeAll: () => setState(() => _bucketExpanded = !_bucketExpanded),
          seeAllLabel: _bucketExpanded ? 'Show less' : 'See all',
        ),
        for (var i = 0; i < bucket.length; i++) ...[
          if (i > 0) Divider(height: 1, color: colors.border),
          _BucketRow(
            item: bucket[i],
            done: _done.contains(i),
            colors: colors,
            onToggle: () => setState(
              () => _done.contains(i) ? _done.remove(i) : _done.add(i),
            ),
          ),
        ],
        const SizedBox(height: 26),
        _SectionHeader(
          title: 'Memories',
          colors: colors,
          onSeeAll: () => _push(const _MemoriesPage()),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _MemoryThumb(
                kind: _Art.sunset,
                pill: '30 Nov',
                onTap: () => _push(const _MemoriesPage()),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _MemoryThumb(
                kind: _Art.house,
                pill: '2 Nov',
                pillLight: true,
                onTap: () => _push(const _MemoriesPage()),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _MemoryThumb(
                kind: _Art.milestone,
                pill: '22 Aug',
                onTap: () => _push(const _MemoriesPage()),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _NextDateCard extends StatelessWidget {
  final FColors colors;
  const _NextDateCard({required this.colors});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.background,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(32),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: const CustomPaint(
              size: Size(124, 124),
              painter: _SkylinePainter(),
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _Dot(color: Nest.partnerA(context)),
                    const SizedBox(width: 5),
                    _Dot(color: Nest.partnerB(context)),
                    const SizedBox(width: 8),
                    Text(
                      'Our next date',
                      style: Nest.ui(
                        14,
                        18,
                        FontWeight.w600,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  Demo.nextPlanTitle,
                  style: Nest.display(
                    25,
                    30,
                    FontWeight.w800,
                    color: colors.foreground,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Icon(
                      Icons.calendar_today_outlined,
                      size: 16,
                      color: colors.mutedForeground,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _nextDateWhen,
                      style: Nest.ui(
                        14,
                        18,
                        FontWeight.w600,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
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

/// Night skyline standing in for date artwork: navy sky, citron moon,
/// lit windows, tangerine wave along the bottom.
class _SkylinePainter extends CustomPainter {
  const _SkylinePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final sky = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Nest.cobaltDeep, Nest.n900],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, sky);
    canvas.drawCircle(
      Offset(size.width * 0.78, size.height * 0.2),
      size.width * 0.11,
      Paint()..color = Nest.citron,
    );
    final building = Paint()..color = Nest.n950;
    // (left, width, top) as fractions of the tile.
    const blocks = [
      (0.06, 0.16, 0.52),
      (0.24, 0.15, 0.38),
      (0.41, 0.16, 0.58),
      (0.59, 0.2, 0.26),
      (0.81, 0.15, 0.46),
    ];
    final window = Paint()..color = Nest.citron.withValues(alpha: 0.85);
    for (final (left, width, top) in blocks) {
      canvas.drawRect(
        Rect.fromLTRB(
          size.width * left,
          size.height * top,
          size.width * (left + width),
          size.height,
        ),
        building,
      );
      for (var i = 0; i < 3; i++) {
        final y = size.height * (top + 0.12 + i * 0.16);
        if (y > size.height * 0.88) break;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(size.width * (left + width / 2) - 4, y, 8, 3.5),
            const Radius.circular(2),
          ),
          window,
        );
      }
    }
    // Spire on the tallest block.
    final spire = Path()
      ..moveTo(size.width * 0.65, size.height * 0.26)
      ..lineTo(size.width * 0.69, size.height * 0.1)
      ..lineTo(size.width * 0.73, size.height * 0.26)
      ..close();
    canvas.drawPath(spire, building);
    final wave = Path()
      ..moveTo(0, size.height * 0.93)
      ..quadraticBezierTo(
        size.width * 0.25,
        size.height * 0.86,
        size.width * 0.5,
        size.height * 0.93,
      )
      ..quadraticBezierTo(
        size.width * 0.75,
        size.height,
        size.width,
        size.height * 0.93,
      );
    canvas.drawPath(
      wave,
      Paint()
        ..color = Nest.tangerineBase
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_SkylinePainter old) => false;
}

class _CountdownStrip extends StatelessWidget {
  final FColors colors;
  const _CountdownStrip({required this.colors});

  @override
  Widget build(BuildContext context) {
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        children: [
          Icon(
            Icons.auto_awesome,
            size: 20,
            color: dark ? Nest.citronDark : Nest.citronDeep,
          ),
          const SizedBox(width: 12),
          Text(
            'Countdown',
            style: Nest.ui(17, 22, FontWeight.w700, color: colors.foreground),
          ),
          const Spacer(),
          Text(
            _countdown,
            style: Nest.ui(17, 22, FontWeight.w700, color: colors.foreground),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _Chip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        decoration: BoxDecoration(
          color: selected ? colors.foreground : colors.muted,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: Nest.ui(
            15,
            19,
            FontWeight.w600,
            color: selected ? colors.background : colors.mutedForeground,
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final FColors colors;
  final VoidCallback onSeeAll;
  final String seeAllLabel;
  const _SectionHeader({
    required this.title,
    required this.colors,
    required this.onSeeAll,
    this.seeAllLabel = 'See all',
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
        GestureDetector(
          onTap: onSeeAll,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              '$seeAllLabel →',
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
    );
  }
}

class _Dot extends StatelessWidget {
  final Color color;
  const _Dot({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// Who added it, in their colour: the signature attribution.
class _Attribution extends StatelessWidget {
  final _By by;
  final FColors colors;
  const _Attribution({required this.by, required this.colors});

  @override
  Widget build(BuildContext context) {
    final (dots, label) = switch (by) {
      _By.self => ([Nest.partnerA(context)], Demo.selfName),
      _By.partner => ([Nest.partnerB(context)], Demo.partnerName),
      _By.both => (
        [Nest.partnerA(context), Nest.partnerB(context)],
        '${Demo.selfName} + ${Demo.partnerName}',
      ),
    };
    return Row(
      children: [
        for (final dot in dots) ...[
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: 4),
        ],
        Text(
          label,
          style: Nest.ui(
            12,
            16,
            FontWeight.w600,
            color: colors.mutedForeground,
          ),
        ),
      ],
    );
  }
}

class _BucketRow extends StatelessWidget {
  final ({String title, String trailing, _By by}) item;
  final bool done;
  final FColors colors;
  final VoidCallback onToggle;
  const _BucketRow({
    required this.item,
    required this.done,
    required this.colors,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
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
                color: done ? colors.foreground : null,
                border: Border.all(
                  color: done ? colors.foreground : colors.border,
                  width: 2,
                ),
              ),
              child: done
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
                        color: done
                            ? colors.mutedForeground
                            : colors.foreground,
                      ).copyWith(
                        decoration: done ? TextDecoration.lineThrough : null,
                      ),
                ),
                const SizedBox(height: 5),
                _Attribution(by: item.by, colors: colors),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            item.trailing,
            textAlign: TextAlign.right,
            style: Nest.ui(
              14,
              19,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
        ],
      ),
    );
  }
}

/// Illustrated thumbnail standing in for a memory photo.
class _MemoryThumb extends StatelessWidget {
  final _Art kind;
  final String? pill;
  final bool pillLight;
  final double height;
  final VoidCallback? onTap;
  const _MemoryThumb({
    required this.kind,
    this.pill,
    this.pillLight = false,
    this.height = 116,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: SizedBox(
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(painter: _ArtPainter(kind)),
              if (kind == _Art.milestone)
                Positioned(
                  left: 14,
                  top: 12,
                  child: Text(
                    '100',
                    style: Nest.display(
                      34,
                      38,
                      FontWeight.w800,
                      color: Nest.n900,
                    ),
                  ),
                ),
              if (pill != null)
                Positioned(
                  left: 10,
                  bottom: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: pillLight ? Nest.n0 : Nest.n900,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      pill!,
                      style: Nest.ui(
                        12,
                        15,
                        FontWeight.w700,
                        color: pillLight ? Nest.n900 : Nest.n0,
                      ),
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

class _ArtPainter extends CustomPainter {
  final _Art kind;
  const _ArtPainter(this.kind);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    switch (kind) {
      case _Art.sunset:
        canvas.drawRect(
          Offset.zero & size,
          Paint()..color = Nest.tangerineBase,
        );
        canvas.drawCircle(
          Offset(w * 0.72, h * 0.34),
          h * 0.24,
          Paint()..color = Nest.citron,
        );
        _wave(canvas, size, h * 0.66, Nest.n900, 4);
      case _Art.house:
        canvas.drawRect(Offset.zero & size, Paint()..color = Nest.n900);
        canvas.drawCircle(
          Offset(w * 0.76, h * 0.28),
          h * 0.17,
          Paint()
            ..color = Nest.cobalt
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5,
        );
        final roof = Path()
          ..moveTo(w * 0.18, h * 0.88)
          ..lineTo(w * 0.5, h * 0.42)
          ..lineTo(w * 0.82, h * 0.88)
          ..moveTo(w * 0.34, h * 0.88)
          ..lineTo(w * 0.34, h * 0.66)
          ..moveTo(w * 0.66, h * 0.88)
          ..lineTo(w * 0.66, h * 0.66);
        canvas.drawPath(
          roof,
          Paint()
            ..color = Nest.tangerineBase
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      case _Art.cook:
        canvas.drawRect(Offset.zero & size, Paint()..color = Nest.cobalt);
        canvas.drawCircle(
          Offset(w * 0.5, h * 0.42),
          h * 0.24,
          Paint()
            ..color = Nest.n0
            ..style = PaintingStyle.stroke
            ..strokeWidth = 6,
        );
        _wave(canvas, size, h * 0.82, Nest.n0, 5);
      case _Art.milestone:
        canvas.drawRect(Offset.zero & size, Paint()..color = Nest.citron);
    }
  }

  void _wave(Canvas canvas, Size size, double y, Color color, double width) {
    final path = Path()
      ..moveTo(size.width * 0.06, y)
      ..quadraticBezierTo(
        size.width * 0.3,
        y - size.height * 0.12,
        size.width * 0.52,
        y,
      )
      ..quadraticBezierTo(
        size.width * 0.74,
        y + size.height * 0.12,
        size.width * 0.94,
        y,
      );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_ArtPainter old) => kind != old.kind;
}

class _BackToPlans extends StatelessWidget {
  final FColors colors;
  const _BackToPlans({required this.colors});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.of(context).pop(),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.chevron_left, size: 20, color: colors.mutedForeground),
            Text(
              'Plans',
              style: Nest.ui(
                15,
                19,
                FontWeight.w600,
                color: colors.mutedForeground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Date ideas ---------------------------------------------------------------

final _ideas = [
  (
    filter: 0,
    eyebrow: 'FROM ANYWHERE · 2 HOURS',
    title: 'Cook the same recipe, cameras on, loser washes up on call',
    body:
        'Pick a dish neither of you has made. Same ingredients list, same '
        'start time. ${Demo.partnerName} already liked this one.',
    partnerLiked: true,
  ),
  (
    filter: 0,
    eyebrow: 'FROM ANYWHERE · ONE EVENING',
    title: 'Same film, press play on three',
    body:
        'Pick something neither of you has seen. Stay on call, snacks '
        'ready, no pausing without asking.',
    partnerLiked: false,
  ),
  (
    filter: 1,
    eyebrow: 'NEAR ${Demo.selfName.toUpperCase()} · 1 HOUR',
    title: "Walk ${Demo.selfName}'s neighbourhood on call",
    body:
        '${Demo.selfName} walks, ${Demo.partnerName} picks every turn. '
        'End wherever the road decides.',
    partnerLiked: true,
  ),
  (
    filter: 2,
    eyebrow:
        'NEAR ${Demo.partnerName.toUpperCase()} · ${Demo.partnerCity.toUpperCase()}',
    title: "${Demo.partnerName} shows you ${Demo.partnerCity} live",
    body:
        'One street, one market, one favourite corner, narrated like a '
        'tour only you get.',
    partnerLiked: false,
  ),
];

class _DateIdeasPage extends StatefulWidget {
  const _DateIdeasPage();

  @override
  State<_DateIdeasPage> createState() => _DateIdeasPageState();
}

class _DateIdeasPageState extends State<_DateIdeasPage> {
  int _filter = 0;
  int _index = 0;

  List<
    ({int filter, String eyebrow, String title, String body, bool partnerLiked})
  >
  get _shown => _ideas.where((idea) => idea.filter == _filter).toList();

  void _advance({required bool liked}) {
    final idea = _shown[_index];
    if (liked && idea.partnerLiked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Match. You can plan it together.')),
      );
    }
    setState(() => _index = (_index + 1) % _shown.length);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final shown = _shown;
    final idea = shown[_index];
    final onCard = colors.background;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: _BackToPlans(colors: colors),
            ),
            const SizedBox(height: 10),
            Text(
              'Date ideas',
              style: Nest.display(
                38,
                42,
                FontWeight.w800,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 18),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (i, label) in [
                    'Long distance',
                    'Near ${Demo.selfName}',
                    'Near ${Demo.partnerName}',
                  ].indexed) ...[
                    if (i > 0) const SizedBox(width: 10),
                    _Chip(
                      label: label,
                      selected: _filter == i,
                      onTap: () => setState(() {
                        _filter = i;
                        _index = 0;
                      }),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 18),
            GestureDetector(
              onHorizontalDragEnd: (details) {
                final velocity = details.primaryVelocity ?? 0;
                if (velocity > 250) _advance(liked: true);
                if (velocity < -250) _advance(liked: false);
              },
              child: Container(
                padding: const EdgeInsets.all(26),
                decoration: BoxDecoration(
                  color: colors.foreground,
                  borderRadius: BorderRadius.circular(32),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      idea.eyebrow,
                      style: Nest.ui(
                        12,
                        16,
                        FontWeight.w700,
                        color: onCard.withValues(alpha: 0.6),
                      ).copyWith(letterSpacing: 1.2),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      idea.title,
                      style: Nest.display(
                        34,
                        40,
                        FontWeight.w800,
                        color: onCard,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      idea.body,
                      style: Nest.ui(
                        16,
                        24,
                        FontWeight.w500,
                        color: onCard.withValues(alpha: 0.72),
                      ),
                    ),
                    const SizedBox(height: 28),
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: Nest.partnerB(context),
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            Demo.partnerName[0],
                            style: Nest.ui(
                              17,
                              20,
                              FontWeight.w700,
                              color: Nest.n900,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            idea.partnerLiked
                                ? '${Demo.partnerName} liked it'
                                : '${Demo.partnerName} has not seen it yet',
                            style: Nest.ui(
                              16,
                              20,
                              FontWeight.w700,
                              color: onCard,
                            ),
                          ),
                        ),
                        Text(
                          '${_index + 1} of ${shown.length}',
                          style: Nest.ui(
                            14,
                            18,
                            FontWeight.w600,
                            color: onCard.withValues(alpha: 0.6),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _PillButton(
                    label: '✕ Pass',
                    background: colors.muted,
                    foreground: colors.foreground,
                    onTap: () => _advance(liked: false),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _PillButton(
                    label: 'Like',
                    background: colors.foreground,
                    foreground: colors.background,
                    onTap: () => _advance(liked: true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              'You both like it, it becomes a match you can plan.',
              textAlign: TextAlign.center,
              style: Nest.ui(
                14,
                20,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PillButton extends StatelessWidget {
  final String label;
  final Color background;
  final Color foreground;
  final VoidCallback onTap;
  const _PillButton({
    required this.label,
    required this.background,
    required this.foreground,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 58,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: Nest.ui(16, 20, FontWeight.w700, color: foreground),
        ),
      ),
    );
  }
}

// Memories -----------------------------------------------------------------

class _MemoriesPage extends StatelessWidget {
  const _MemoriesPage();

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: _BackToPlans(colors: colors),
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Memories',
                        style: Nest.display(
                          38,
                          42,
                          FontWeight.w800,
                          color: colors.foreground,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${Demo.daysTogether} days, kept properly',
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
                // shortcut: add-memory flow lands with sync; stub for now.
                GestureDetector(
                  onTap: () {},
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 13,
                    ),
                    decoration: BoxDecoration(
                      color: colors.foreground,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '+ Add',
                      style: Nest.ui(
                        15,
                        19,
                        FontWeight.w700,
                        color: colors.background,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            const _LatestMemory(),
            const SizedBox(height: 24),
            for (var i = 0; i < _memories.length; i++) ...[
              if (i > 0) ...[
                const SizedBox(height: 20),
                Divider(height: 1, color: colors.border),
                const SizedBox(height: 20),
              ],
              _MemoryRow(memory: _memories[i], colors: colors),
            ],
          ],
        ),
      ),
    );
  }
}

class _LatestMemory extends StatelessWidget {
  const _LatestMemory();

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(32),
      child: SizedBox(
        height: 248,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const CustomPaint(painter: _ArtPainter(_Art.sunset)),
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Spacer(),
                  Text(
                    'LATEST · 30 NOVEMBER',
                    style: Nest.ui(
                      12,
                      16,
                      FontWeight.w700,
                      color: Nest.n900.withValues(alpha: 0.65),
                    ).copyWith(letterSpacing: 1.2),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Same sunset, two cities',
                    style: Nest.display(
                      30,
                      34,
                      FontWeight.w800,
                      color: Nest.n900,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$_selfCity 18:24 · ${Demo.partnerCity} 17:41. '
                    '${Demo.partnerName} counted down.',
                    style: Nest.ui(
                      15,
                      20,
                      FontWeight.w600,
                      color: Nest.n900.withValues(alpha: 0.75),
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

class _MemoryRow extends StatelessWidget {
  final ({
    _Art kind,
    String title,
    String meta,
    String tag,
    _By tagBy,
    String pill,
  })
  memory;
  final FColors colors;
  const _MemoryRow({required this.memory, required this.colors});

  @override
  Widget build(BuildContext context) {
    final tagColor = switch (memory.tagBy) {
      _By.self => Nest.partnerAText(context),
      _By.partner => Nest.partnerBText(context),
      _By.both => colors.foreground,
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 92, child: _MemoryThumb(kind: memory.kind, height: 92)),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                memory.title,
                style: Nest.display(
                  20,
                  24,
                  FontWeight.w700,
                  color: colors.foreground,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                memory.meta,
                style: Nest.ui(
                  14,
                  20,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              ),
              const SizedBox(height: 7),
              Text(
                memory.tag,
                style: Nest.ui(14, 18, FontWeight.w700, color: tagColor),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
