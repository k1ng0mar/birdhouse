import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'demo_data.dart';
import 'drawings_page.dart';
import 'session.dart';
import 'theme.dart';

/// Draw: one shared canvas, both partners. Tools, colours and pen sizes per
/// the approved design; fullscreen hides the shell nav (an activity, like a
/// game). Love notes compose from here and land on the partner's widget.
/// With a server configured, strokes and text relay live over the canvas
/// WebSocket and the partner's arrive the same way; presence is real.
/// Sending a drawing renders the canvas to a PNG, uploads it and saves it as
/// a drawing on the server; the partner's Canvas widget shows it.
/// shortcut: no server configured means demo mode, local-only canvas with
/// the seeded doodle; nothing is uploaded or sent.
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
  const _Stroke(this.points, this.color, this.width, this.tool);
}

class _TextItem {
  Offset at; // normalised, top-left
  final String text;
  final Color color;
  _TextItem(this.at, this.text, this.color);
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
          for (final e in (msg['events'] as List? ?? [])) {
            _applyRemote(e as Map<String, dynamic>);
          }
        });
      case 'stroke' || 'text' || 'clear':
        setState(() => _applyRemote(msg));
    }
  }

  void _applyRemote(Map<String, dynamic> msg) {
    final payload = msg['payload'] as Map<String, dynamic>? ?? {};
    switch (msg['type']) {
      case 'clear':
        _items.clear();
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
          ),
        );
      case 'text':
        final at = payload['at'] as List? ?? [0.1, 0.1];
        _items.add(
          _TextItem(
            Offset((at[0] as num).toDouble(), (at[1] as num).toDouble()),
            payload['text'] as String? ?? '',
            Color(payload['color'] as int? ?? Nest.cobalt.toARGB32()),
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
    };
  }

  Map<String, dynamic> _textPayload(_TextItem item) => {
    'at': [item.at.dx, item.at.dy],
    'text': item.text,
    'color': item.color.toARGB32(),
  };

  void _sendItem(Object item) {
    if (!api.configured) return;
    // shortcut: a stroke relays when the pen lifts, not segment by
    // segment. Upgrade: throttled live segments if it feels laggy.
    if (item is _Stroke) api.sendCanvas('stroke', _strokePayload(item));
    if (item is _TextItem) api.sendCanvas('text', _textPayload(item));
  }

  /// Undo/redo have no server op: clear and replay what remains, so the
  /// partner and the stored snapshot match this canvas.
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
      _items.add(_Stroke([p], _color, _width, _tool));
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
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add text'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 60,
          decoration: const InputDecoration(hintText: 'Say it on the canvas'),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Place'),
          ),
        ],
      ),
    );
    if (text == null || text.trim().isEmpty || !mounted) return;
    final item = _TextItem(at, text.trim(), _color);
    setState(() {
      _undone.clear();
      _items.add(item);
    });
    _sendItem(item);
  }

  void _undo() {
    if (_items.isEmpty) return;
    setState(() => _undone.add(_items.removeLast()));
    _resyncAll();
  }

  void _redo() {
    if (_undone.isEmpty) return;
    setState(() => _items.add(_undone.removeLast()));
    _resyncAll();
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  /// Clears the canvas for both partners (the server relays a clear).
  void _clear() {
    if (_items.isEmpty) return;
    setState(() {
      _items.clear();
      _undone.clear();
    });
    if (api.configured) api.sendCanvas('clear', {});
  }

  Future<void> _composeNote() async {
    final sent = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => const LoveNotePage()));
    if (sent == true && mounted) {
      _toast('Love note sent to ${Couple.partnerName}\'s widget.');
    }
  }

  void _openDrawings() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const DrawingsPage()),
    );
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
      caption: '',
      captionColor: Nest.n900,
      showSeed: false,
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
      await api.createDrawing(media.id);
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
              _Avatar(
                initial: Couple.partnerName[0],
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
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              GestureDetector(
                onTap: _openDrawings,
                child: Text(
                  'Saved drawings',
                  style: Nest.ui(
                    14,
                    18,
                    FontWeight.w700,
                    color: colors.foreground,
                  ),
                ),
              ),
              Text(
                '  ·  ',
                style: Nest.ui(
                  14,
                  18,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              ),
              GestureDetector(
                onTap: _composeNote,
                child: Text(
                  'Love notes',
                  style: Nest.ui(
                    14,
                    18,
                    FontWeight.w700,
                    color: colors.foreground,
                  ),
                ),
              ),
            ],
          ),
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
        _Avatar(
          initial: Couple.partnerName[0],
          color: Nest.partnerB(context),
          size: 34,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            !api.configured
                ? '${Couple.partnerName} is drawing now'
                : _partnerOnline
                ? '${Couple.partnerName} is here now'
                : '${Couple.partnerName} is not here right now',
            style: Nest.ui(16, 20, FontWeight.w700, color: colors.foreground),
          ),
        ),
        GestureDetector(
          onTap: _items.isEmpty ? null : _clear,
          child: Text(
            'Clear',
            style: Nest.ui(
              15,
              20,
              FontWeight.w600,
              color: _items.isEmpty
                  ? colors.mutedForeground.withValues(alpha: 0.45)
                  : colors.mutedForeground,
            ),
          ),
        ),
        Text(
          '  ·  ',
          style: Nest.ui(
            15,
            20,
            FontWeight.w600,
            color: colors.mutedForeground,
          ),
        ),
        GestureDetector(
          onTap: _items.isEmpty ? null : _undo,
          child: Text(
            'Undo',
            style: Nest.ui(
              15,
              20,
              FontWeight.w600,
              color: _items.isEmpty
                  ? colors.mutedForeground.withValues(alpha: 0.45)
                  : colors.mutedForeground,
            ),
          ),
        ),
        Text(
          '  ·  ',
          style: Nest.ui(
            15,
            20,
            FontWeight.w600,
            color: colors.mutedForeground,
          ),
        ),
        GestureDetector(
          onTap: _undone.isEmpty ? null : _redo,
          child: Text(
            'Redo',
            style: Nest.ui(
              15,
              20,
              FontWeight.w600,
              color: _undone.isEmpty
                  ? colors.mutedForeground.withValues(alpha: 0.45)
                  : colors.mutedForeground,
            ),
          ),
        ),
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
                        caption: Demo.doodleCaption,
                        captionColor: colors.foreground,
                        showSeed: !api.configured,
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
                  width: 44,
                  height: 44,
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
              onTap: () => setState(() {
                _color = c;
                if (_tool == _Tool.eraser) _tool = _Tool.marker;
              }),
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
    return FilledButton(
      onPressed: _sending ? null : _sendDrawing,
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(56),
        backgroundColor: colors.foreground,
        foregroundColor: colors.background,
        disabledBackgroundColor: colors.muted,
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.send, size: 18),
          const SizedBox(width: 10),
          Text(
            _sending
                ? 'Sending…'
                : 'Send to ${Couple.partnerName}\'s widget',
            style: Nest.ui(16, 20, FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  final String initial;
  final Color color;
  final double size;
  const _Avatar({
    required this.initial,
    required this.color,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: Nest.ui(
          size * 0.42,
          size * 0.5,
          FontWeight.w700,
          color: Nest.n0,
        ),
      ),
    );
  }
}

/// Partner's seeded doodle plus the user's strokes, all normalised.
class _CanvasPainter extends CustomPainter {
  final List<Object> items;
  final Color background;
  final Color partnerColor;
  final Color selfColor;
  final String caption;
  final Color captionColor;

  /// The partner's seeded doodle, demo mode only; a live canvas starts
  /// from the server snapshot, not from placeholder art.
  final bool showSeed;

  const _CanvasPainter({
    required this.items,
    required this.background,
    required this.partnerColor,
    required this.selfColor,
    required this.caption,
    required this.captionColor,
    this.showSeed = true,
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

  void _seedDoodle(Canvas canvas, Size size) {
    // Partner's doodle: house, sun, heart, caption, ground line.
    final house = _paint(partnerColor, 5);
    _line(canvas, size, const [
      Offset(0.22, 0.74),
      Offset(0.5, 0.5),
      Offset(0.78, 0.74),
    ], house);
    _line(canvas, size, const [Offset(0.3, 0.64), Offset(0.3, 0.74)], house);
    _line(canvas, size, const [Offset(0.7, 0.64), Offset(0.7, 0.74)], house);
    _line(canvas, size, const [
      Offset(0.44, 0.74),
      Offset(0.44, 0.62),
      Offset(0.56, 0.62),
      Offset(0.56, 0.74),
    ], house);
    final sun = _paint(selfColor, 5);
    canvas.drawCircle(
      _p(const Offset(0.76, 0.2), size),
      size.width * 0.075,
      sun,
    );
    for (var i = 0; i < 8; i++) {
      final a = i * 3.14159 / 4;
      final c = _p(const Offset(0.76, 0.2), size);
      final r1 = size.width * 0.1, r2 = size.width * 0.135;
      canvas.drawLine(
        c + Offset(r1 * math.cos(a), r1 * math.sin(a)),
        c + Offset(r2 * math.cos(a), r2 * math.sin(a)),
        sun,
      );
    }
    final heart = Path();
    final hc = _p(const Offset(0.42, 0.34), size);
    final hw = size.width * 0.09;
    heart.moveTo(hc.dx, hc.dy + hw * 0.85);
    heart.cubicTo(
      hc.dx - hw * 1.3,
      hc.dy,
      hc.dx - hw * 0.7,
      hc.dy - hw,
      hc.dx,
      hc.dy - hw * 0.35,
    );
    heart.cubicTo(
      hc.dx + hw * 0.7,
      hc.dy - hw,
      hc.dx + hw * 1.3,
      hc.dy,
      hc.dx,
      hc.dy + hw * 0.85,
    );
    canvas.drawPath(heart, _paint(partnerColor, 4.5));

    final tp = TextPainter(
      text: TextSpan(
        text: caption,
        style: Nest.ui(17, 21, FontWeight.w600, color: captionColor),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(size.width * 0.5 - tp.width / 2, size.height * 0.42),
    );

    final ground = Path();
    for (var i = 0; i <= 40; i++) {
      final x = 0.18 + 0.64 * i / 40;
      final y = 0.82 + 0.012 * math.sin(i / 40 * 6.283 * 1.6);
      final o = _p(Offset(x, y), size);
      i == 0 ? ground.moveTo(o.dx, o.dy) : ground.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(ground, _paint(captionColor, 4));
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (showSeed) _seedDoodle(canvas, size);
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

/// Love note compose: short text that lands on the partner's widget, with a
/// live preview of that widget. Pushed route, so no nav bar inside.
class LoveNotePage extends StatefulWidget {
  const LoveNotePage({super.key});

  @override
  State<LoveNotePage> createState() => _LoveNotePageState();
}

class _LoveNotePageState extends State<LoveNotePage> {
  final _controller = TextEditingController();
  bool _sending = false;
  String? _error;
  String? _latestNote;

  static const _prompts = [
    'thinking of you',
    'proud of you today',
    'counting down to Saturday',
  ];

  @override
  void initState() {
    super.initState();
    if (api.configured) _loadLatest();
  }

  Future<void> _loadLatest() async {
    try {
      final notes = await api.notes();
      final theirs = notes.where((n) => !n.mine).toList();
      if (mounted) {
        setState(() => _latestNote = theirs.isEmpty ? null : theirs.first.body);
      }
    } catch (_) {
      // Leave the last-note line as it is; the send still works.
    }
  }

  Future<void> _send() async {
    final body = _controller.text.trim();
    if (body.isEmpty || _sending) return;
    if (!api.configured) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await api.createNote(body);
      await Session.publishWidgets();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = e is ApiException ? e.message : 'Could not send the note.';
        });
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final text = _controller.text.trim();
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(false),
                    child: Icon(
                      Icons.arrow_back,
                      size: 24,
                      color: colors.foreground,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Text(
                    'Love note',
                    style: Nest.display(
                      28,
                      32,
                      FontWeight.w800,
                      color: colors.foreground,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Short and sweet. It lands on ${Couple.partnerName}\'s widget.',
                style: Nest.ui(
                  15,
                  20,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              ),
              const SizedBox(height: 22),
              // Widget preview
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: colors.muted,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _Avatar(
                          initial: Couple.selfName[0],
                          color: Nest.partnerA(context),
                          size: 30,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'from ${Couple.selfName}',
                          style: Nest.ui(
                            13,
                            16,
                            FontWeight.w600,
                            color: colors.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      text.isEmpty ? 'your note will sit here' : text,
                      style: Nest.display(
                        24,
                        30,
                        FontWeight.w700,
                        color: text.isEmpty
                            ? colors.mutedForeground.withValues(alpha: 0.55)
                            : colors.foreground,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _controller,
                maxLength: 120,
                maxLines: 3,
                autofocus: false,
                onChanged: (_) => setState(() {}),
                style: Nest.ui(
                  17,
                  23,
                  FontWeight.w500,
                  color: colors.foreground,
                ),
                decoration: InputDecoration(
                  hintText: 'Write something small and true',
                  counterText: '',
                  filled: true,
                  fillColor: colors.muted,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(20),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final p in _prompts)
                    GestureDetector(
                      onTap: () => setState(() => _controller.text = p),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          border: Border.all(color: colors.border),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          p,
                          style: Nest.ui(
                            14,
                            18,
                            FontWeight.w600,
                            color: colors.foreground,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  border: Border.all(color: colors.border),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  children: [
                    _Avatar(
                      initial: Couple.partnerName[0],
                      color: Nest.partnerB(context),
                      size: 34,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _latestNote ??
                                'No note from ${Couple.partnerName} yet.',
                            style: Nest.ui(
                              16,
                              20,
                              FontWeight.w600,
                              color: colors.foreground,
                            ),
                          ),
                          Text(
                            'last note from ${Couple.partnerName}',
                            style: Nest.ui(
                              13,
                              17,
                              FontWeight.w500,
                              color: colors.mutedForeground,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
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
              FilledButton(
                onPressed: text.isEmpty || _sending ? null : _send,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                  backgroundColor: colors.foreground,
                  foregroundColor: colors.background,
                  disabledBackgroundColor: colors.muted,
                  shape: const StadiumBorder(),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.send, size: 18),
                    const SizedBox(width: 10),
                    Text(
                      _sending
                          ? 'Sending…'
                          : 'Send to ${Couple.partnerName}\'s widget',
                      style: Nest.ui(16, 20, FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
