import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'live.dart';
import 'session.dart';
import 'theme.dart';
import 'ui_kit.dart';

/// Saved drawings: both partners' drawing sends, newest first, from
/// /v1/drawings. Tap one for full size; your own can be deleted.
/// Pushed route, so no nav bar inside.
class DrawingsPage extends StatefulWidget {
  /// True inside the Create tab: the shell's navigation and the segment
  /// label are already there, so the page drops its back link and title.
  final bool embedded;

  const DrawingsPage({super.key, this.embedded = false});

  @override
  State<DrawingsPage> createState() => _DrawingsPageState();
}

class _DrawingsPageState extends State<DrawingsPage> {
  List<Drawing>? _drawings;
  String? _error;
  bool _busy = false;
  StreamSubscription<LiveChange>? _live;

  @override
  void initState() {
    super.initState();
    _load();
    _live = Live.watch({'drawings'}, (_) => _load());
  }

  @override
  void dispose() {
    _live?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!api.configured) {
      setState(() => _drawings = const []);
      return;
    }
    try {
      final list = await api.drawings();
      if (mounted) {
        setState(() {
          _drawings = list;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is ApiException
              ? e.message
              : 'Could not load drawings.',
        );
      }
    }
  }

  Future<void> _delete(Drawing d) async {
    if (_busy) return;
    final ok = await confirmSheet(
      context,
      title: 'Delete this drawing?',
      body: 'It goes for both of you. This cannot be undone.',
      confirm: 'Delete',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await api.deleteDrawing(d.id);
      await _load();
      await Session.publishWidgets();
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is ApiException ? e.message : 'Could not delete.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _view(Drawing d) {
    final url = d.media?.downloadUrl;
    if (url == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: Nest.n950,
          body: SafeArea(
            child: Stack(
              children: [
                Positioned.fill(
                  child: InteractiveViewer(
                    child: Center(child: Image.network(url)),
                  ),
                ),
                Positioned(
                  top: 8,
                  left: 8,
                  child: IconButton(
                    icon: const Icon(Icons.close, color: Nest.n0),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final drawings = _drawings;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          children: [
            if (!widget.embedded) ...[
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
                'Saved drawings',
                style: Nest.display(
                  32,
                  36,
                  FontWeight.w800,
                  color: colors.foreground,
                ),
              ),
              const SizedBox(height: 18),
            ],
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
            if (drawings == null && _error == null)
              Text(
                'Loading…',
                style: Nest.ui(
                  15,
                  20,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              )
            else if (drawings != null && drawings.isEmpty)
              Text(
                api.configured
                    ? 'Nothing sent yet. Draw something and tap Send.'
                    : 'Nothing sent yet.',
                style: Nest.ui(
                  15,
                  20,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              )
            else
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                children: [
                  for (final d in drawings ?? const <Drawing>[])
                    _DrawingTile(
                      drawing: d,
                      onView: () => _view(d),
                      onDelete: d.mine && !_busy ? () => _delete(d) : null,
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _DrawingTile extends StatelessWidget {
  final Drawing drawing;
  final VoidCallback onView;
  final VoidCallback? onDelete;

  const _DrawingTile({
    required this.drawing,
    required this.onView,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final url = drawing.media?.downloadUrl;
    return GestureDetector(
      onTap: url == null ? null : onView,
      child: Container(
        decoration: BoxDecoration(
          color: Nest.n0,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: colors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            Expanded(
              child: url == null
                  ? Center(
                      child: Icon(
                        Icons.image_outlined,
                        color: colors.mutedForeground,
                      ),
                    )
                  : Image.network(
                      url,
                      fit: BoxFit.contain,
                      width: double.infinity,
                    ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: drawing.mine
                          ? Nest.partnerA(context)
                          : Nest.partnerB(context),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      drawing.mine ? Couple.selfName : Couple.partnerName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Nest.ui(
                        13,
                        17,
                        FontWeight.w600,
                        color: colors.foreground,
                      ),
                    ),
                  ),
                  if (onDelete != null)
                    Semantics(
                      button: true,
                      label: 'Delete drawing',
                      child: GestureDetector(
                        onTap: onDelete,
                        behavior: HitTestBehavior.opaque,
                        child: SizedBox(
                          width: 48,
                          height: 48,
                          child: Center(
                            child: Icon(
                              Icons.delete_outline,
                              size: 18,
                              color: colors.destructive,
                            ),
                          ),
                        ),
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
