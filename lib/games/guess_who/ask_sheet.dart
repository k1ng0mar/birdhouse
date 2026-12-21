/// The question sheet: every question the character data allows, grouped
/// by trait. Each chip shows how many of your standing faces would answer
/// yes, so a good split is easy to spot; questions you already asked show
/// the answer you got and cannot be asked again (the server refuses a
/// repeat with `already_asked`).
library;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../api_client.dart';
import '../../feel.dart';
import '../../theme.dart';
import 'board.dart';
import 'questions.dart';

/// Opens the sheet and returns the question to ask, or null. [onCompose]
/// hears every change of choice (null when nothing is chosen) so the board
/// can show it live on the partner's phone.
Future<GwQuestion?> showAskSheet(
  BuildContext context, {
  required List<GuessWhoCharacter> characters,
  required Set<String> down,
  required Map<GwQuestion, bool> asked,
  required String partner,
  required ValueChanged<GwQuestion?> onCompose,
}) => showGwSheet<GwQuestion>(
  context,
  (context) => _AskSheet(
    characters: characters,
    down: down,
    asked: asked,
    partner: partner,
    onCompose: onCompose,
  ),
);

class _AskSheet extends StatefulWidget {
  const _AskSheet({
    required this.characters,
    required this.down,
    required this.asked,
    required this.partner,
    required this.onCompose,
  });
  final List<GuessWhoCharacter> characters;
  final Set<String> down;
  final Map<GwQuestion, bool> asked;
  final String partner;
  final ValueChanged<GwQuestion?> onCompose;

  @override
  State<_AskSheet> createState() => _AskSheetState();
}

class _AskSheetState extends State<_AskSheet> {
  GwQuestion? _picked;

  late final _sections = gwSections(widget.characters);
  late final _up = [
    for (final c in widget.characters)
      if (!widget.down.contains(c.id)) c,
  ];

  int _fits(GwQuestion q) => _up.where((c) => gwMatches(c, q)).length;

  void _pick(GwQuestion q) {
    final next = _picked == q ? null : q;
    Feel.play(Sfx.select);
    setState(() => _picked = next);
    widget.onCompose(next);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final picked = _picked;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Ask one question',
          style: Nest.display(
            24,
            28,
            FontWeight.w800,
            color: colors.foreground,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'The number on each choice is how many of your ${_up.length} '
          'standing faces would answer yes.',
          style: Nest.ui(
            14,
            19,
            FontWeight.w500,
            color: colors.mutedForeground,
          ),
        ),
        const SizedBox(height: 12),
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (heading, questions) in _sections) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 10, bottom: 8),
                    child: Text(
                      heading,
                      style: Nest.ui(
                        15,
                        19,
                        FontWeight.w700,
                        color: colors.foreground,
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final q in questions)
                        _Chip(
                          question: q,
                          fits: _fits(q),
                          answered: widget.asked[q],
                          picked: q == picked,
                          onTap: widget.asked.containsKey(q)
                              ? null
                              : () => _pick(q),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 160),
          child: Text(
            picked == null
                ? 'Pick a question, and ${widget.partner}’s person answers it.'
                : gwAsk(picked, 'their person'),
            key: ValueKey(picked),
            style: picked == null
                ? Nest.ui(
                    15,
                    20,
                    FontWeight.w500,
                    color: colors.mutedForeground,
                  )
                : Nest.display(
                    20,
                    24,
                    FontWeight.w700,
                    color: colors.foreground,
                  ),
          ),
        ),
        const SizedBox(height: 12),
        GwPill(
          label: picked == null ? 'Ask' : 'Ask ${widget.partner}',
          onTap: picked == null
              ? null
              : () => Navigator.of(context).pop(picked),
        ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.question,
    required this.fits,
    required this.answered,
    required this.picked,
    required this.onTap,
  });
  final GwQuestion question;
  final int fits;
  final bool? answered;
  final bool picked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final me = Nest.partnerA(context);
    final label = gwChip(question);
    final done = answered != null;
    final fg = picked
        ? Nest.n0
        : done
        ? colors.mutedForeground
        : colors.foreground;
    return Semantics(
      button: !done,
      selected: picked,
      label: done
          ? '$label, already asked, ${answered! ? 'yes' : 'no'}'
          : '$label, $fits would say yes',
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.fromLTRB(14, 9, 10, 9),
          decoration: BoxDecoration(
            color: picked ? me : colors.muted,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: picked ? me : colors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: Nest.ui(14, 18, FontWeight.w700, color: fg).copyWith(
                  decoration: done ? TextDecoration.lineThrough : null,
                  decorationColor: fg,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                done ? (answered! ? 'yes' : 'no') : '$fits',
                style: Nest.ui(
                  13,
                  17,
                  FontWeight.w600,
                  color: picked
                      ? Nest.n0.withValues(alpha: 0.8)
                      : colors.mutedForeground,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
