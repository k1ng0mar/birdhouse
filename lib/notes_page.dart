import 'dart:async';

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import 'api_client.dart';
import 'feel.dart';
import 'format.dart';
import 'live.dart';
import 'session.dart';
import 'theme.dart';
import 'ui_kit.dart';
import 'widgets.dart';

/// Notes: short text left for the partner, read like a thread with the
/// newest at the bottom and the box to write the next one under it. The
/// latest from the partner is also what their home-screen widget shows.
///
/// Opened from Home's note card. New notes arrive live; opening the page
/// marks the partner's notes read, which their side sees as "Read".
class NotesPage extends StatefulWidget {
  /// True inside the Create tab: the shell's navigation is already there,
  /// so the page drops its own back link.
  final bool embedded;

  const NotesPage({super.key, this.embedded = false});

  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  List<LoveNote>? _notes; // oldest first
  String? _error;
  bool _sending = false;
  // Offline honesty: a composed note that has not reached the server is
  // labelled "Not sent" until it does.
  bool _notSent = false;
  StreamSubscription<LiveChange>? _live;

  @override
  void initState() {
    super.initState();
    _load();
    _live = Live.watch({'notes'}, (_) => _load(fromPartner: true));
    api.online.addListener(_onOnline);
  }

  @override
  void dispose() {
    api.online.removeListener(_onOnline);
    _live?.cancel();
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool fromPartner = false}) async {
    if (!api.configured) {
      setState(() => _notes = const []);
      return;
    }
    try {
      final newestFirst = await api.notes();
      if (!mounted) return;
      final before = _notes?.length ?? 0;
      setState(() {
        _notes = newestFirst.reversed.toList();
        _error = null;
      });
      if (fromPartner && newestFirst.length > before) {
        final latest = newestFirst.first;
        if (!latest.mine) Feel.play(Sfx.chime);
      }
      // Being on this page is reading the partner's notes.
      for (final note in newestFirst.where(
        (n) => !n.mine && n.readAt == null,
      )) {
        unawaited(api.markNoteRead(note.id).then((_) {}, onError: (_) {}));
      }
    } catch (e) {
      if (mounted) {
        setState(
          () =>
              _error = e is ApiException ? e.message : 'Could not load notes.',
        );
      }
    }
  }

  Future<void> _send() async {
    final body = _controller.text.trim();
    if (body.isEmpty || _sending || !api.configured) return;
    setState(() => _sending = true);
    try {
      final note = await api.createNote(body);
      Feel.play(Sfx.send);
      _controller.clear();
      if (mounted) {
        setState(() {
          _notes = [...?_notes, note];
          _error = null;
          _notSent = false;
        });
      }
      unawaited(Session.publishWidgets());
    } catch (e) {
      Feel.play(Sfx.error);
      if (mounted) {
        setState(() {
          _error = e is ApiException
              ? e.message
              : 'Could not send the note.';
          _notSent = true;
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _delete(LoveNote note) async {
    Feel.buzz(Buzz.click);
    final ok = await confirmSheet(
      context,
      title: 'Delete this note?',
      body: 'It goes for both of you, and from the widget. This cannot be undone.',
      confirm: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await api.deleteNote(note.id);
      if (mounted) {
        setState(() => _notes = _notes?.where((n) => n.id != note.id).toList());
      }
      unawaited(Session.publishWidgets());
    } catch (e) {
      if (mounted) {
        showToast(
          context,
          e is ApiException ? e.message : 'Could not delete the note.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final notes = _notes;
    final partner = Couple.partnerName.isEmpty
        ? 'your partner'
        : Couple.partnerName;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 24, 8),
              child: Row(
                children: [
                  if (!widget.embedded) ...[
                    Semantics(
                      button: true,
                      label: 'Back',
                      child: GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        behavior: HitTestBehavior.opaque,
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Icon(
                            Icons.chevron_left,
                            size: 26,
                            color: colors.foreground,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  InitialAvatar(
                    initial: initialOf(Couple.partnerName),
                    color: Nest.partnerB(context),
                    size: 36,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Notes with $partner',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Nest.display(
                        20,
                        24,
                        FontWeight.w800,
                        color: colors.foreground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: colors.border),
            Expanded(child: _thread(colors, notes, partner)),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
                child: Text(
                  _error!,
                  style: Nest.ui(
                    14,
                    19,
                    FontWeight.w500,
                    color: colors.destructive,
                  ),
                ),
              ),
            _composer(colors, partner),
          ],
        ),
      ),
    );
  }

  Widget _thread(FColors colors, List<LoveNote>? notes, String partner) {
    if (notes == null) {
      return Center(
        child: Text(
          'Loading…',
          style: Nest.ui(
            15,
            20,
            FontWeight.w500,
            color: colors.mutedForeground,
          ),
        ),
      );
    }
    if (notes.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40),
          child: Text(
            api.configured
                ? 'Nothing here yet. Write $partner the first note below, '
                      'and it shows on their home screen.'
                : 'Notes need your server.',
            textAlign: TextAlign.center,
            style: Nest.ui(
              15,
              21,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
        ),
      );
    }
    // Newest at the bottom; reverse keeps the view pinned there as notes
    // arrive, the way any message thread behaves.
    final items = notes.reversed.toList();
    final lastMine = notes.lastWhere((n) => n.mine, orElse: () => notes.first);
    return ListView.builder(
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final note = items[i];
        final older = i + 1 < items.length ? items[i + 1] : null;
        final newDay =
            older == null || !_sameDay(older.createdAt, note.createdAt);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (newDay && note.createdAt != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  _dayLabel(note.createdAt!),
                  textAlign: TextAlign.center,
                  style: Nest.ui(
                    13,
                    17,
                    FontWeight.w600,
                    color: colors.mutedForeground,
                  ),
                ),
              ),
            _Bubble(
              note: note,
              receipt: note.mine && note.id == lastMine.id && lastMine.mine
                  ? (note.readAt == null ? 'Sent' : 'Read')
                  : null,
              onLongPress: note.mine ? () => _delete(note) : null,
            ),
          ],
        );
      },
    );
  }

  void _onOnline() {
    if (mounted) setState(() {});
  }

  bool get _showNotSent {
    if (_controller.text.trim().isEmpty) return false;
    if (_notSent) return true;
    return api.configured && !api.online.value;
  }

  String get _notSentText =>
      api.configured && !api.online.value
          ? 'Not sent — offline. Nothing is sent until you reconnect.'
          : 'Not sent. Tap send to try again.';

  Widget _composer(FColors colors, String partner) {
    final canSend =
        api.configured && !_sending && _controller.text.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppTextField(
                  controller: _controller,
                  hint: 'A note for $partner',
                  maxLength: 2000,
                  maxLines: 5,
                  minLines: 1,
                  keyboard: TextInputType.multiline,
                  onChanged: (_) => setState(() {}),
                ),
                if (_showNotSent)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, left: 4),
                    child: Text(
                      _notSentText,
                      style: Nest.ui(
                        13,
                        18,
                        FontWeight.w600,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Semantics(
            button: true,
            label: 'Send note',
            child: GestureDetector(
              onTap: canSend ? _send : null,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: canSend ? Nest.partnerA(context) : colors.muted,
                  shape: BoxShape.circle,
                ),
                child: _sending
                    ? const Padding(
                        padding: EdgeInsets.all(16),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Nest.n0,
                        ),
                      )
                    : Icon(
                        Icons.send_rounded,
                        size: 22,
                        color: canSend ? Nest.n0 : colors.mutedForeground,
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static bool _sameDay(DateTime? a, DateTime? b) {
    if (a == null || b == null) return a == b;
    final x = a.toLocal();
    final y = b.toLocal();
    return x.year == y.year && x.month == y.month && x.day == y.day;
  }

  static String _dayLabel(DateTime at) {
    final local = at.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(local.year, local.month, local.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return formatDate(local);
  }
}

/// One note. Yours sit on the right in your colour; your partner's on the
/// left on grey. Long-press one of yours to delete it.
class _Bubble extends StatelessWidget {
  final LoveNote note;
  final String? receipt;
  final VoidCallback? onLongPress;
  const _Bubble({required this.note, this.receipt, this.onLongPress});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final mine = note.mine;
    final time = note.createdAt == null
        ? ''
        : formatTime(note.createdAt!.toLocal());
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.78,
        ),
        child: GestureDetector(
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Column(
              crossAxisAlignment: mine
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 11, 16, 12),
                  decoration: BoxDecoration(
                    color: mine ? Nest.partnerA(context) : colors.muted,
                    borderRadius: BorderRadius.only(
                      topLeft: const Radius.circular(22),
                      topRight: const Radius.circular(22),
                      bottomLeft: Radius.circular(mine ? 22 : 6),
                      bottomRight: Radius.circular(mine ? 6 : 22),
                    ),
                  ),
                  child: Text(
                    note.body,
                    style: Nest.ui(
                      16,
                      22,
                      FontWeight.w500,
                      color: mine ? Nest.n0 : colors.foreground,
                    ),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  receipt == null ? time : '$time  $receipt',
                  style: Nest.ui(
                    12,
                    16,
                    FontWeight.w500,
                    color: colors.mutedForeground,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
