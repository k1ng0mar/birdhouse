import 'package:material_ui/material_ui.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:forui/forui.dart';

import 'theme.dart';

/// Home (Nest) — the pinned first viewport. All values below are synthetic
/// demonstration data, replaced by real state once pairing and sync exist.
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  static const daysTogether = 347;
  static const streak = 47;
  static const sparkQuestion = 'What small thing made you think of me today?';
  static const partnerName = 'Yo';
  static const selfName = 'Bird';

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return RefreshIndicator(
      color: colors.foreground,
      backgroundColor: colors.background,
      onRefresh: () async {},
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 24),
        children: [
          const SizedBox(height: 12),
          Row(
            children: [
              Text('Together', style: Nest.ui(13, 18, .w500, color: colors.mutedForeground)),
              const Spacer(),
              _StreakPill(days: streak),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '$daysTogether days',
            style: Nest.display(56, 60, .w800, color: colors.foreground),
          ).animate().fadeIn(duration: 420.ms, curve: Curves.easeOutExpo).slideY(
              begin: 0.06, end: 0, duration: 420.ms, curve: Curves.easeOutExpo),
          const SizedBox(height: 24),
          _SparkCard(question: sparkQuestion, partnerName: partnerName),
          const SizedBox(height: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: _NoteChip(
                  text: 'Miss you already',
                  sender: partnerName,
                  color: Nest.partnerA(context),
                  darkText: false,
                  tail: Alignment.bottomLeft,
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: _NoteChip(
                  text: 'Lunch at 1?',
                  sender: selfName,
                  color: Nest.partnerB(context),
                  darkText: true,
                  tail: Alignment.bottomRight,
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          _PresenceRow(partnerName: partnerName),
          const SizedBox(height: 12),
          _InfoCard(
            label: 'NEXT PLAN',
            title: 'Next visit · Jan 3',
            body: 'in 19 days',
          ),
          const SizedBox(height: 12),
          _InfoCard(
            label: 'ARCADE',
            title: 'Sling Puck, 2048, Crushwords…',
            body: 'All games ›',
          ),
          const SizedBox(height: 12),
          _InfoCard(
            label: 'SEASONAL',
            title: 'Advent — 24 little surprises',
            body: 'Door 14 of 24',
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _StreakPill extends StatelessWidget {
  final int days;
  const _StreakPill({required this.days});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Nest.streakColor(context),
        borderRadius: BorderRadius.circular(100),
      ),
      child: Text(
        '$days day streak',
        style: Nest.ui(13, 18, .w600, color: Nest.n900),
      ),
    );
  }
}

class _SparkCard extends StatelessWidget {
  final String question;
  final String partnerName;
  const _SparkCard({required this.question, required this.partnerName});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.secondary,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Daily question',
              style: Nest.ui(13, 18, .w500, color: colors.mutedForeground)),
          const SizedBox(height: 8),
          Text(question, style: Nest.display(22, 28, .w700, color: colors.foreground)),
          const SizedBox(height: 12),
          Text('$partnerName answered · your turn',
              style: Nest.ui(13, 18, .w500, color: Nest.partnerAText(context))),
          const SizedBox(height: 16),
          FButton(
            style: (s) => s.copyWith(
              decoration: s.decoration.replaceAllWhere(
                WidgetState.values.toSet(),
                (d) => d.copyWith(borderRadius: BorderRadius.circular(100)),
              ),
            ),
            onPress: () {},
            child: const Text('Answer'),
          ),
        ],
      ),
    );
  }
}

class _NoteChip extends StatelessWidget {
  final String text;
  final String sender;
  final Color color;
  final bool darkText;
  final Alignment tail;
  const _NoteChip(
      {required this.text,
      required this.sender,
      required this.color,
      required this.darkText,
      required this.tail});

  @override
  Widget build(BuildContext context) {
    final fg = darkText ? Nest.n900 : Nest.n0;
    const r = Radius.circular(20);
    const t = Radius.circular(4);
    final radius = tail == Alignment.bottomLeft
        ? const BorderRadius.only(topLeft: r, topRight: r, bottomRight: r, bottomLeft: t)
        : const BorderRadius.only(topLeft: r, topRight: r, bottomLeft: r, bottomRight: t);
    return Container(
      constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.7),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(color: color, borderRadius: radius),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, style: Nest.ui(16, 20, .w600, color: fg)),
          Text(sender, style: Nest.ui(13, 18, .w500, color: fg)),
        ],
      ),
    );
  }
}

class _PresenceRow extends StatelessWidget {
  final String partnerName;
  const _PresenceRow({required this.partnerName});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: Nest.online(context), shape: .circle),
        ),
        const SizedBox(width: 8),
        Text('$partnerName online · Berlin',
            style: Nest.ui(13, 18, .w500, color: colors.mutedForeground)),
      ],
    );
  }
}

class _InfoCard extends StatelessWidget {
  final String label;
  final String title;
  final String body;
  const _InfoCard({required this.label, required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.secondary,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Nest.ui(13, 18, .w500, color: colors.mutedForeground)),
          const SizedBox(height: 4),
          Text(title, style: Nest.ui(16, 24, .w600, color: colors.foreground)),
          Text(body, style: Nest.ui(13, 18, .w500, color: colors.mutedForeground)),
        ],
      ),
    );
  }
}
