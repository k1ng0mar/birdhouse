import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'drawings_page.dart';
import 'session.dart';
import 'theme.dart';
import 'ui_kit.dart';
import 'widgets.dart';

/// Draw: one shared canvas, both partners. Tools, colours and pen sizes;
/// fullscreen hides the shell nav (an activity, like a game). Notes are
/// their own screen (notes_page.dart), opened from Home.
/// With a server configured, strokes and text relay live over the canvas
/// WebSocket and the partner's arrive the same way; presence is real.
/// Sending a drawing renders the canvas to a PNG, uploads it and saves it as
/// a drawing on the server; the partner's Canvas widget shows it.
/// Without a server the canvas is local only; nothing is uploaded or sent.
class DrawPage extends StatefulWidget {
  /// True while fullscreen, so the shell can drop its nav bar.
  final ValueChanged<bool>? onFullscreenChanged;
  const DrawPage({super.key, this.onFullscreenChanged});

  @override
  State<DrawPage> createState() => _DrawPageState();
}

enum _Tool { marker, watercolor, chalk, crayon, eraser, text }

class _Stroke {
  final List<Offset> points; // normalised 0..1 so fullscreen rescales
  final Color color;
  final double width;
  final _Tool tool;
  final String id; // stable item id for op-based undo (spec R-25)
  final bool mine;
  const _Stroke(this.points, this.color, this.width, this.tool,
      {required this.id, this.mine = true});
}

class _TextItem {
  Offset at; // normalised, top-left
  final String text;
  final Color color;
  final String id;
  final bool mine;
  _TextItem(this.at, this.text, this.color, {required this.id, this.mine = true});
}

class _DrawPageState extends State<DrawPage> {
  final List<Object> _items = []; // _Stroke or _TextItem, paint order
  final List<Object> _undone = [];
  StreamSubscription<Map<String, dynamic>>? _canvasSub;
  bool _partnerOnline = false;

  @override
  void initState() {
    super.initState();
    if (api.configured) {
      _canvasSub = api.canvasEvents().listen(_onCanvasEvent);
    }
  }

  @override
  void dispose() {
    _canvasSub?.cancel();
    if (api.configured) api.closeCanvas();
    super.dispose();
  }

  void _onCanvasEvent(Map<String, dynamic> msg) {
    if (!mounted) return;
    switch (msg['type']) {
      case 'presence':
        setState(() => _partnerOnline = msg['partner_online'] == true);
      case 'canvas_snapshot':
        setState(() {
          _items.clear();
          _undone.clear();
          for (final e in (msg['events'] as List? ?? [])) {
            final m = e as Map<String, dynamic>;
            // Snapshot events carry a per-recipient "mine" flag (R-25).
            _applyRemote(m, mine: m['mine'] == true);
          }
        });
      case 'stroke' || 'text' || 'clear' || 'undo':
        // Live relays never echo the sender (ws.rs), so these are the
        // partner's events; 'undo' removes by item id inside _applyRemote.
        setState(() => _applyRemote(msg, mine: false));
    }
  }

  void _applyRemote(Map<String, dynamic> msg, {bool mine = false}) {
    final payload = msg['payload'] as Map<String, dynamic>? ?? {};
    switch (msg['type']) {
      case 'clear':
        _items.clear();
        _undone.clear();
      case 'undo':
        // Op-based undo relayed from the partner (spec R-25).
        final id = payload['item_id'] as String? ?? '';
        _items.removeWhere((e) => _itemId(e) == id);
        _undone.removeWhere((e) => _itemId(e) == id);
      case 'stroke':
        final points = [
          for (final pt in (payload['points'] as List? ?? []))
            Offset((pt[0] as num).toDouble(), (pt[1] as num).toDouble()),
        ];
        if (points.isEmpty) return;
        _items.add(
          _Stroke(
            points,
            Color(payload['color'] as int? ?? Nest.cobalt.toARGB32()),
            (payload['width'] as num?)?.toDouble() ?? 6,
            _Tool.values.firstWhere(
              (t) => t.name == payload['tool'],
              orElse: () => _Tool.marker,
            ),
            id: payload['item_id'] as String? ?? '',
            mine: mine,
          ),
        );
      case 'text':
        final at = payload['at'] as List? ?? [0.1, 0.1];
        _items.add(
          _TextItem(
            Offset((at[0] as num).toDouble(), (at[1] as num).toDouble()),
            payload['text'] as String? ?? '',
            Color(payload['color'] as int? ?? Nest.cobalt.toARGB32()),
            id: payload['item_id'] as String? ?? '',
            mine: mine,
          ),
        );
    }
  }

  Map<String, dynamic> _strokePayload(_Stroke stroke) {
    // Server caps messages at 16KB: thin long strokes before sending.
    var points = stroke.points;
    while (points.length > 300) {
      points = [for (var i = 0; i < points.length; i += 2) points[i]];
    }
    double r(double v) => (v * 1000).round() / 1000;
    return {
      'points': [
        for (final pt in points) [r(pt.dx), r(pt.dy)],
      ],
      'color': stroke.color.toARGB32(),
      'width': stroke.width,
      'tool': stroke.tool.name,
      'item_id': stroke.id,
    };
  }

  Map<String, dynamic> _textPayload(_TextItem item) => {
    'at': [item.at.dx, item.at.dy],
    'text': item.text,
    'color': item.color.toARGB32(),
    'item_id': item.id,
  };

  void _sendItem(Object item) {
    if (!api.configured) return;
    // shortcut: a stroke relays when the pen lifts, not segment by
    // segment. Upgrade: throttled live segments if it feels laggy.
    if (item is _Stroke) api.sendCanvas('stroke', _strokePayload(item));
    if (item is _TextItem) api.sendCanvas('text', _textPayload(item));
  }

  static int _itemSeq = 0;

  String _newItemId() =>
      '${DateTime.now().microsecondsSinceEpoch}-${_itemSeq++}';

  String _itemId(Object item) =>
      item is _Stroke ? item.id : (item as _TextItem).id;

  bool _isMine(Object item) =>
      item is _Stroke ? item.mine : (item as _TextItem).mine;

  /// Legacy fallback for pre-id items only (builds before op-based undo,
  /// spec R-25): clear and replay what remains. Undo/redo of id'd items use
  /// the undo op / re-send instead, so authorship is never re-stamped.
  void _resyncAll() {
    if (!api.configured) return;
    api.sendCanvas('clear', {});
    for (final item in _items) {
      _sendItem(item);
    }
  }

  _TextItem? _dragging;
  _Tool _tool = _Tool.marker;
  Color _color = Nest.cobalt;
  double _width = 6;
  bool _fullscreen = false;
  bool _sending = false;

  static const _palette = [
    Nest.cobalt,
    Nest.tangerineBase,
    Color(0xFFF2DC1D),
    Color(0xFF14995A),
    Color(0xFF8B5CF6),
    Nest.n900,
  ];
  static const _sizes = [2.0, 4.0, 6.0, 10.0];

  void _setFullscreen(bool value) {
    setState(() => _fullscreen = value);
    widget.onFullscreenChanged?.call(value);
  }

  void _startStroke(Offset local, Size size) {
    final p = Offset(local.dx / size.width, local.dy / size.height);
    setState(() {
      _undone.clear();
      _items.add(_Stroke([p], _color, _width, _tool, id: _newItemId()));
    });
  }

  void _extendStroke(Offset local, Size size) {
    final p = Offset(local.dx / size.width, local.dy / size.height);
    if (_dragging != null) {
      setState(() => _dragging!.at = p);
      return;
    }
    if (_items.isEmpty || _items.last is! _Stroke) return;
    setState(() => (_items.last as _Stroke).points.add(p));
  }

  Future<void> _placeText(Offset local, Size size) async {
    final at = Offset(
      (local.dx / size.width).clamp(0.02, 0.7),
      (local.dy / size.height).clamp(0.02, 0.9),
    );
    // Drag an existing text instead of placing a new one.
    for (final item in _items.reversed) {
      if (item is _TextItem && (item.at - at).distance < 0.12) {
        _dragging = item;
        return;
      }
    }
    final text = await promptSheet(
      context,
      title: 'Add text',
      hint: 'Say it on the canvas',
      action: 'Place',
      maxLength: 60,
    );
    if (text == null || text.trim().isEmpty || !mounted) return;
    final item = _TextItem(at, text.trim(), _color, id: _newItemId());
    setState(() {
      _undone.clear();
      _items.add(item);
    });
    _sendItem(item);
  }

  /// Per-author undo (spec R-15/R-25): remove my own last item and send the
  /// undo op — the server deletes only my own event (author-scoped DELETE),
  /// so my partner's strokes can never be erased by me. Items from builds
  /// before item ids fall back to the legacy clear+replay path.
  void _undo() {
    final i = _items.lastIndexWhere(_isMine);
    if (i < 0) return;
    final item = _items[i];
    setState(() => _undone.add(_items.removeAt(i)));
    final id = _itemId(item);
    if (id.isEmpty) {
      _resyncAll();
      return;
    }
    api.sendCanvas('undo', {'item_id': id});
  }

  /// Redo re-sends the item with its original id — no clear+replay, so
  /// authorship is preserved for both partners.
  void _redo() {
    if (_undone.isEmpty) return;
    final item = _undone.removeLast();
    setState(() => _items.add(item));
    if (_itemId(item).isEmpty) {
      _resyncAll();
      return;
    }
    _sendItem(item);
  }

  void _toast(String message) => showToast(context, message);

  /// Clears the canvas for both partners (the server relays a clear).
  /// Asks first: one tap must never wipe the shared canvas (design spec
  /// phase 1 — the studio run's blocker). Keep is the default: back or
  /// dismissing the sheet keeps the drawing.
  Future<void> _clear() async {
    if (_items.isEmpty) return;
    final ok = await confirmSheet(
      context,
      title: 'Clear the canvas?',
      body:
          'This clears the canvas for both of you — ${Couple.partnerName}\'' 's strokes go too. It cannot be undone.',
      confirm: 'Clear for both',
      cancel: 'Keep drawing',
      destructive: true,
    );
    if (!ok || !mounted || _items.isEmpty) return;
    setState(() {
      _items.clear();
      _undone.clear();
    });
    if (api.configured) api.sendCanvas('clear', {});
  }

  /// One text action in the presence row, with a 48dp minimum touch target
  /// (spec phase 1: the old bare-text targets were ~20dp, worst on Clear).
  Widget _barAction(String label, VoidCallback? onTap, bool enabled) {
    final colors = context.theme.colors;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Center(
            child: Text(
              label,
              style: Nest.ui(
                15,
                20,
                FontWeight.w600,
                color: enabled
                    ? colors.mutedForeground
                    : colors.mutedForeground.withValues(alpha: 0.45),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openDrawings() {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const DrawingsPage()));
  }

  /// Renders the canvas to a square PNG for the widget and the gallery.
  Future<Uint8List?> _renderPng() async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    const size = Size(1024, 1024);
    _CanvasPainter(
      items: _items,
      background: Nest.n0,
      partnerColor: Nest.tangerineBase,
      selfColor: Nest.cobalt,
    ).paint(canvas, size);
    final picture = recorder.endRecording();
    final image = await picture.toImage(1024, 1024);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data?.buffer.asUint8List();
  }

  /// Uploads the canvas as a PNG and saves it as a drawing for both.
  Future<void> _sendDrawing() async {
    if (_items.isEmpty) {
      _toast('Draw something first.');
      return;
    }
    if (!api.configured) {
      _toast('Add a server to send drawings to the widget.');
      return;
    }
    if (_sending) return;
    setState(() => _sending = true);
    try {
      final bytes = await _renderPng();
      if (bytes == null) throw const ApiException('invalid_drawing');
      final media = await api.uploadMedia(bytes, 'image/png');
      try {
        await api.createDrawing(media.id);
      } catch (_) {
        await api.discardMedia(media.id);
        rethrow;
      }
      await Session.publishWidgets();
      if (mounted) _toast('Sent to ${Couple.partnerName}\'s widget.');
    } catch (e) {
      if (mounted) {
        _toast(e is ApiException ? e.message : 'Could not send the drawing.');
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    if (_fullscreen) return _fullscreenLayout(colors);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Draw',
                      style: Nest.display(
                        32,
                        36,
                        FontWeight.w800,
                        color: colors.foreground,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'One canvas, both of you',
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
              Semantics(
                button: true,
                label: 'Saved drawings',
                child: GestureDetector(
                  onTap: _openDrawings,
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: colors.muted,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.photo_library_outlined,
                      size: 21,
                      color: colors.foreground,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              InitialAvatar(
                initial: initialOf(Couple.partnerName),
                color: Nest.partnerB(context),
                size: 44,
              ),
            ],
          ),
          const SizedBox(height: 14),
          _presenceRow(colors),
          const SizedBox(height: 10),
          Expanded(child: _canvas(colors)),
          const SizedBox(height: 12),
          _toolsCard(colors),
          const SizedBox(height: 10),
          _colourRow(colors),
          const SizedBox(height: 8),
          _sizeRow(colors),
          const SizedBox(height: 10),
          _sendButton(colors),
        ],
      ),
    );
  }

  Widget _fullscreenLayout(FColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _presenceRow(colors),
          const SizedBox(height: 10),
          Expanded(child: _canvas(colors)),
          const SizedBox(height: 12),
          _toolsCard(colors),
          const SizedBox(height: 10),
          _colourRow(colors),
          const SizedBox(height: 10),
          _sendButton(colors),
        ],
      ),
    );
  }

  Widget _presenceRow(FColors colors) {
    return Row(
      children: [
        InitialAvatar(
          initial: initialOf(Couple.partnerName),
          color: Nest.partnerB(context),
          size: 34,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            !api.configured
                ? 'Connect your server for a live canvas'
                : _partnerOnline
                ? '${Couple.partnerName} is here now'
                : '${Couple.partnerName} is not here right now',
            style: Nest.ui(16, 20, FontWeight.w700, color: colors.foreground),
          ),
        ),
        _barAction('Clear', () => unawaited(_clear()), _items.isNotEmpty),
        const SizedBox(width: 18),
        _barAction('Undo', _undo, _items.any(_isMine)),
        const SizedBox(width: 18),
        _barAction('Redo', _redo, _undone.isNotEmpty),
      ],
    );
  }

  Widget _canvas(FColors colors) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onPanStart: (d) => _tool == _Tool.text
                    ? _placeText(d.localPosition, size)
                    : _startStroke(d.localPosition, size),
                onPanUpdate: (d) => _extendStroke(d.localPosition, size),
                onPanEnd: (_) {
                  if (_dragging != null) {
                    _resyncAll(); // moved text: replay at new spot
                    _dragging = null;
                  } else if (_items.isNotEmpty && _items.last is _Stroke) {
                    _sendItem(_items.last);
                  }
                },
                child: Container(
                  decoration: BoxDecoration(
                    color: colors.background,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: colors.border),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: CustomPaint(
                      painter: _CanvasPainter(
                        items: _items,
                        background: colors.background,
                        partnerColor: Nest.partnerB(context),
                        selfColor: Nest.partnerA(context),
                      ),
                      size: size,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 14,
              right: 14,
              child: GestureDetector(
                onTap: () => _setFullscreen(!_fullscreen),
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: colors.foreground,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    _fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                    color: colors.background,
                    size: 22,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _toolsCard(FColors colors) {
    const tools = [
      (_Tool.marker, Icons.brush_outlined, 'Marker'),
      (_Tool.watercolor, Icons.water_drop_outlined, 'Watercolor'),
      (_Tool.chalk, Icons.gesture, 'Chalk'),
      (_Tool.crayon, Icons.edit_outlined, 'Crayon'),
      (_Tool.eraser, Icons.auto_fix_off_outlined, 'Eraser'),
      (_Tool.text, Icons.text_fields, 'Text'),
    ];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        children: [
          for (final (tool, icon, label) in tools)
            Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _tool = tool),
                child: Column(
                  children: [
                    Icon(
                      icon,
                      size: 24,
                      color: _tool == tool
                          ? Nest.partnerA(context)
                          : colors.mutedForeground,
                    ),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        maxLines: 1,
                        style: Nest.ui(
                          13,
                          16,
                          FontWeight.w600,
                          color: _tool == tool
                              ? Nest.partnerAText(context)
                              : colors.mutedForeground,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      height: 3,
                      width: 44,
                      decoration: BoxDecoration(
                        color: _tool == tool
                            ? Nest.partnerA(context)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _colourRow(FColors colors) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final c in _palette)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() {
                _color = c;
                if (_tool == _Tool.eraser) _tool = _Tool.marker;
              }),
              child: SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: c,
                      shape: BoxShape.circle,
                      border: _color == c
                          ? Border.all(color: colors.background, width: 3)
                          : null,
                      boxShadow: _color == c
                          ? [BoxShadow(color: c, blurRadius: 0, spreadRadius: 2.5)]
                          : null,
                    ),
                  ),
                ),
              ),
            ),
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colors.background,
              shape: BoxShape.circle,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sizeRow(FColors colors) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        for (final s in _sizes)
          GestureDetector(
            onTap: () => setState(() => _width = s),
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: _width == s ? colors.foreground : colors.border,
                  width: _width == s ? 1.6 : 1,
                ),
              ),
              alignment: Alignment.center,
              child: Container(
                width: s * 2.4,
                height: s * 2.4,
                decoration: BoxDecoration(
                  color: colors.foreground,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _sendButton(FColors colors) {
    return GestureDetector(
      onTap: _sending ? null : _sendDrawing,
      child: Container(
        height: 56,
        decoration: BoxDecoration(
          color: _sending ? colors.muted : colors.foreground,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.send, size: 18, color: colors.background),
            const SizedBox(width: 10),
            Text(
              _sending ? 'Sending…' : 'Send to ${Couple.partnerName}\'s widget',
              style: Nest.ui(16, 20, FontWeight.w600, color: colors.background),
            ),
          ],
        ),
      ),
    );
  }
}

/// The user's strokes and text, all normalised.
class _CanvasPainter extends CustomPainter {
  final List<Object> items;
  final Color background;
  final Color partnerColor;
  final Color selfColor;

  const _CanvasPainter({
    required this.items,
    required this.background,
    required this.partnerColor,
    required this.selfColor,
  });

  Offset _p(Offset n, Size s) => Offset(n.dx * s.width, n.dy * s.height);

  void _line(Canvas canvas, Size size, List<Offset> pts, Paint paint) {
    if (pts.length < 2) {
      canvas.drawCircle(
        _p(pts.first, size),
        paint.strokeWidth / 2,
        Paint()..color = paint.color,
      );
      return;
    }
    final path = Path()..moveTo(_p(pts.first, size).dx, _p(pts.first, size).dy);
    for (final pt in pts.skip(1)) {
      final o = _p(pt, size);
      path.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(path, paint);
  }

  Paint _paint(Color color, double width) => Paint()
    ..color = color
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..style = PaintingStyle.stroke;

  @override
  void paint(Canvas canvas, Size size) {
    // User items in order; tool character applied at paint time.
    for (final item in items) {
      if (item is _TextItem) {
        final tp = TextPainter(
          text: TextSpan(
            text: item.text,
            style: Nest.display(26, 30, FontWeight.w700, color: item.color),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: size.width * 0.8);
        tp.paint(canvas, _p(item.at, size));
        continue;
      }
      final s = item as _Stroke;
      switch (s.tool) {
        case _Tool.marker:
          _line(canvas, size, s.points, _paint(s.color, s.width));
        case _Tool.watercolor:
          _line(
            canvas,
            size,
            s.points,
            _paint(s.color.withValues(alpha: 0.4), s.width * 2.2),
          );
        case _Tool.chalk:
          _line(
            canvas,
            size,
            s.points,
            _paint(s.color.withValues(alpha: 0.65), s.width * 1.4),
          );
        case _Tool.crayon:
          _line(
            canvas,
            size,
            s.points,
            _paint(s.color.withValues(alpha: 0.85), s.width * 1.25),
          );
          _line(
            canvas,
            size,
            s.points.map((p) => p + const Offset(0.004, 0.004)).toList(),
            _paint(s.color.withValues(alpha: 0.35), s.width),
          );
        case _Tool.eraser:
          _line(canvas, size, s.points, _paint(background, s.width * 2.4));
        case _Tool.text:
          break; // text items handled above, never strokes
      }
    }
  }

  @override
  bool shouldRepaint(_CanvasPainter old) => true; // small canvas, always repaint
}
