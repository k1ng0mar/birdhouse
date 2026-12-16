import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'session.dart';
import 'theme.dart';

/// Love note history: every note, newest first, from /v1/notes. Mine can be
/// deleted; the partner's are marked read when opened. Pushed route, so no
/// nav bar inside.
class NotesPage extends StatefulWidget {
  const NotesPage({super.key});

  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  List<LoveNote>? _notes;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!api.configured) {
      setState(() => _notes = const []);
      return;
    }
    try {
      final notes = await api.notes();
      if (mounted) setState(() => _notes = notes);
      // Opening the page is reading the partner's notes.
      for (final note in notes.where((n) => !n.mine && n.readAt == null)) {
        unawaited(api.markNoteRead(note.id).then((_) {}, onError: (_) {}));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is ApiException ? e.message : 'Could not load notes.');
      }
    }
  }

  Future<void> _delete(LoveNote note) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this note?'),
        content: const Text('It goes for both of you, and from the widget.'),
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
    try {
      await api.deleteNote(note.id);
      if (mounted) {
        setState(() => _notes = _notes?.where((n) => n.id != note.id).toList());
      }
      await Session.publishWidgets();
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is ApiException ? e.message : 'Could not delete.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final notes = _notes;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          children: [
            GestureDetector(
              onTap: () => Navigator.of(context).pop(),
              behavior: HitTestBehavior.opaque,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.chevron_left,
                    size: 20,
                    color: colors.mutedForeground,
                  ),
                  Text(
                    'Draw',
                    style: Nest.ui(
                      16,
                      20,
                      FontWeight.w700,
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Love notes',
              style: Nest.display(
                32,
                36,
                FontWeight.w800,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 18),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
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
            if (notes == null && _error == null)
              Text(
                'Loading…',
                style: Nest.ui(
                  15,
                  20,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              )
            else if (notes != null && notes.isEmpty)
              Text(
                api.configured
                    ? 'No notes yet. Write the first one from Draw.'
                    : 'No notes in demo mode.',
                style: Nest.ui(
                  15,
                  20,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              )
            else
              for (final note in notes ?? const <LoveNote>[]) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: colors.muted,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: note.mine
                                  ? Nest.partnerA(context)
                                  : Nest.partnerB(context),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              note.mine
                                  ? Couple.selfName
                                  : Couple.partnerName,
                              style: Nest.ui(
                                14,
                                18,
                                FontWeight.w700,
                                color: colors.foreground,
                              ),
                            ),
                          ),
                          if (note.createdAt != null)
                            Text(
                              _when(note.createdAt!),
                              style: Nest.ui(
                                13,
                                17,
                                FontWeight.w500,
                                color: colors.mutedForeground,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        note.body,
                        style: Nest.display(
                          19,
                          25,
                          FontWeight.w700,
                          color: colors.foreground,
                        ),
                      ),
                      if (note.mine) ...[
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () => _delete(note),
                            child: Text(
                              'Delete',
                              style: Nest.ui(
                                14,
                                18,
                                FontWeight.w600,
                                color: colors.destructive,
                              ),
                            ),
                          ),
                        ),
                      ] else ...[
                        const SizedBox(height: 8),
                        Text(
                          note.readAt == null ? 'Unread' : 'Read',
                          style: Nest.ui(
                            13,
                            17,
                            FontWeight.w600,
                            color: colors.mutedForeground,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
          ],
        ),
      ),
    );
  }
}

String _when(DateTime d) {
  const months = [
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
  final hh = d.hour.toString().padLeft(2, '0');
  final mm = d.minute.toString().padLeft(2, '0');
  return '${d.day} ${months[d.month - 1]} · $hh:$mm';
}
