import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'draw_page.dart';
import 'drawings_page.dart';
import 'leave_something.dart';
import 'notes_page.dart';
import 'theme.dart';
import 'ui_kit.dart';

/// Create (tab 2, label confirmed R-20): the capture home. One Leave
/// Something entry (R-19) and the canvas sit above a segmented pair —
/// Notes | Saved drawings — so notes have a real navigation home and the
/// selected tab label never misnames the visible screen. The canvas is
/// pushed, not a segment: it is a capture surface, not an artifact home.
class CreatePage extends StatefulWidget {
  const CreatePage({super.key});

  @override
  State<CreatePage> createState() => _CreatePageState();
}

class _CreatePageState extends State<CreatePage> {
  int _segment = 0;

  Future<void> _openCanvas() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const DrawPage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Create',
                  style: Nest.display(
                    32,
                    36,
                    FontWeight.w800,
                    color: colors.foreground,
                  ),
                ),
              ),
              Semantics(
                button: true,
                label: 'Leave something',
                child: GestureDetector(
                  onTap: () => showLeaveSomethingSheet(context),
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: colors.foreground,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'Leave something',
                      style: Nest.ui(
                        14,
                        18,
                        FontWeight.w700,
                        color: colors.background,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Semantics(
            button: true,
            label: 'Open the canvas',
            child: GestureDetector(
              onTap: _openCanvas,
              behavior: HitTestBehavior.opaque,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: colors.muted,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  children: [
                    Icon(Icons.gesture, size: 22, color: colors.foreground),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Open the canvas',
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
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: NestSegmented(
            labels: const ['Notes', 'Saved drawings'],
            index: _segment,
            onChange: (i) => setState(() => _segment = i),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: IndexedStack(
            index: _segment,
            children: const [
              NotesPage(embedded: true),
              DrawingsPage(embedded: true),
            ],
          ),
        ),
      ],
    );
  }
}
