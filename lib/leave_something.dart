import 'package:material_ui/material_ui.dart';

import 'draw_page.dart';
import 'notes_page.dart';
import 'ui_kit.dart';

/// One capture entry (ruling R-19): a single Leave Something sheet, from
/// Home and from the Create tab, feeding two distinct artifact homes — a
/// note stays in the Notes thread, a drawing in the Drawings gallery.
/// Canvas text output is unambiguously a Drawing, so the canvas lives
/// under the drawing choice, not a third one.
enum _LeaveKind { note, draw }

/// Opens the sheet and routes the choice. Both destinations are pushed
/// routes, so the shell's nav bar stays where it is.
Future<void> showLeaveSomethingSheet(BuildContext context) async {
  final choice = await showAppSheet<_LeaveKind>(
    context,
    builder: (sheetContext) => _LeaveSheetBody(
      onPick: (kind) => Navigator.of(sheetContext).pop(kind),
    ),
  );
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case _LeaveKind.note:
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const NotesPage()),
      );
    case _LeaveKind.draw:
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const DrawPage()),
      );
  }
}

class _LeaveSheetBody extends StatelessWidget {
  final ValueChanged<_LeaveKind> onPick;

  const _LeaveSheetBody({required this.onPick});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHeader(
            'Leave something',
            body:
                'One capture, two homes: a note stays in your thread, a '
                'drawing in your gallery.',
          ),
          const SizedBox(height: 20),
          AppButton(
            'Write a note',
            primary: false,
            onTap: () => onPick(_LeaveKind.note),
          ),
          const SizedBox(height: 10),
          AppButton(
            'Draw something',
            primary: false,
            onTap: () => onPick(_LeaveKind.draw),
          ),
        ],
      ),
    );
  }
}
