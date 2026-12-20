/// Tower Together.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

class _Block {
  double x; // centre
  double z;
  double w; // footprint along x
  double d; // footprint along z
  final int player; // who dropped it, -1 for the base
  _Block(this.x, this.z, this.w, this.d, this.player);
}

class _Falling {
  final _Block block;
  final int level;
  double drop = 0; // how far it has fallen, in levels
  _Falling(this.block, this.level);
}

class TowerTogetherPage extends StatefulWidget {
  const TowerTogetherPage({super.key, this.link});

  /// Non-null when the board is played from two phones.
  final GameLink? link;

  @override
  State<TowerTogetherPage> createState() => _TowerState();
}

class _TowerState extends State<TowerTogetherPage>
    with SingleTickerProviderStateMixin {
  static const _full = 3.0; // starting footprint
  static const _range = 3.0; // slide travel each way
  static const _perfectWindow = 0.14;
  // Shared best, seeded from the board design. Persists for the session.
  // In memory only: the server keeps no per-board best scores.
  static int _best = 23;
  static const _kind = 'tower_together';

  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  List<_Block> _layers = [];
  final List<_Falling> _falling = [];
  int _turn = 0;
  double _pos = -_range; // moving block centre along its axis
  int _dir = 1;
  int _combo = 0;
  int _perfects = 0;
  double _ring = 1; // perfect ring flash progress, 1 = done
  double _camera = 0; // smoothed tower height the camera follows
  bool _over = false;
  bool _resigned = false;
  final List<String> _recent = [];
  GameLink? _link;

  int get _height => _layers.length - 1;
  bool get _slideX => _layers.length.isOdd; // axis alternates each layer
  double get _speed => math.min(1.15 + _height * 0.09, 3.4);

  @override
  void initState() {
    super.initState();
    _resetTower();
    _link = widget.link;
    _bind();
    _ticker = createTicker(_tick)..start();
  }

  @override
  void didUpdateWidget(TowerTogetherPage old) {
    super.didUpdateWidget(old);
    if (old.link != widget.link) {
      _link?.removeListener(_onLink);
      _link = widget.link;
      _bind();
    }
  }

  @override
  void dispose() {
    _link?.removeListener(_onLink);
    _link?.close();
    _ticker.dispose();
    super.dispose();
  }

  void _bind() {
    final link = _link;
    if (link == null) return;
    _load();
    link.addListener(_onLink);
  }

  void _onLink() {
    if (!mounted) return;
    setState(_load);
  }

  // --- linked game: the server's state, the host's 0 ---

  Map<String, dynamic> _wire() {
    final flip = _link != null && !_link!.isHost;
    int f(int p) => flip ? 1 - p : p;
    return {
      'layers': [
        for (final b in _layers)
          {
            'x': b.x,
            'z': b.z,
            'w': b.w,
            'd': b.d,
            'player': b.player < 0 ? -1 : f(b.player),
          },
      ],
      'turn': f(_turn),
      'combo': _combo,
      'perfects': _perfects,
      'over': _over,
      'resigned': _resigned,
    };
  }

  /// Redraws from the server's state, in this phone's colours.
  void _load() {
    final link = _link;
    if (link == null) return;
    final flip = !link.isHost;
    int f(int p) => flip ? 1 - p : p;
    final s = link.state;
    final raw = (s['layers'] as List?) ?? const [];
    final layers = <_Block>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final player = (entry['player'] as num?)?.toInt() ?? -1;
      layers.add(
        _Block(
          (entry['x'] as num?)?.toDouble() ?? 0,
          (entry['z'] as num?)?.toDouble() ?? 0,
          (entry['w'] as num?)?.toDouble() ?? _full,
          (entry['d'] as num?)?.toDouble() ?? _full,
          player < 0 ? -1 : f(player),
        ),
      );
    }
    _layers = layers.isEmpty ? [_Block(0, 0, _full, _full, -1)] : layers;
    _turn = f((s['turn'] as num?)?.toInt() ?? 0);
    _combo = (s['combo'] as num?)?.toInt() ?? 0;
    _perfects = (s['perfects'] as num?)?.toInt() ?? 0;
    _over = s['over'] as bool? ?? false;
    _resigned = s['resigned'] as bool? ?? false;
    // The block restarts its slide for whoever drops next.
    _pos = _dir > 0 ? -_range : _range;
    // A resignation ends the game; a fallen tower arrives with over set.
    if (link.status == 'finished' && !_over) {
      _over = true;
      _resigned = !link.isDraw;
    }
  }

  void _resetTower() {
    _layers = [_Block(0, 0, _full, _full, -1)];
    _falling.clear();
    _turn = 0;
    _pos = -_range;
    _dir = 1;
    _combo = 0;
    _perfects = 0;
    _ring = 1;
    _camera = 0;
    _over = false;
    _resigned = false;
  }

  void _reset() {
    final link = _link;
    if (link == null) {
      setState(() {
        _resetTower();
        _recent.add('New tower. ${gamePlayerName(0)} drops first.');
      });
      return;
    }
    if (link.active || link.invited) return;
    unawaited(_rematch());
  }

  /// A rematch is a fresh invite from two phones, so the partner accepts it
  /// from Games; this board leaves rather than sit on a dead board.
  Future<void> _rematch() async {
    final link = _link;
    if (link == null) return;
    _resetTower();
    try {
      await link.rematch(_wire());
      if (mounted) Navigator.of(context).maybePop();
    } on ApiException catch (e) {
      _say(e.message);
    }
  }

  /// Hosts a fresh board with the partner (the menu's Play from two phones).
  Future<void> _startLinked() async {
    if (_link != null) return;
    _resetTower();
    try {
      final created = await GameLink.host(_kind, _wire());
      if (!mounted) {
        created.close();
        return;
      }
      setState(() {
        _link = created;
        _bind();
      });
    } on ApiException catch (e) {
      _say(e.message);
    }
  }

  void _say(String message) {
    if (mounted) showToast(context, message);
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (dt <= 0 || dt > 0.1) return;
    // Hold still while the menu or a sheet is over the board.
    if (ModalRoute.of(context)?.isCurrent != true) return;
    setState(() {
      if (!_over) {
        _pos += _dir * _speed * dt;
        if (_pos > _range) {
          _pos = _range;
          _dir = -1;
        } else if (_pos < -_range) {
          _pos = -_range;
          _dir = 1;
        }
      }
      if (_ring < 1) _ring = math.min(1, _ring + dt * 1.8);
      _falling.removeWhere((f) => (f.drop += dt * 2.6) > 3);
      _camera += (_height - _camera) * math.min(1, dt * 4);
    });
  }

  _Block get _moving {
    final top = _layers.last;
    return _slideX
        ? _Block(_pos, top.z, top.w, top.d, _turn)
        : _Block(top.x, _pos, top.w, top.d, _turn);
  }

  void _drop() {
    final link = _link;
    if (_over) return;
    if (link != null && !link.myTurn) return;
    final top = _layers.last;
    final block = _moving;
    final delta = _slideX ? block.x - top.x : block.z - top.z;
    final size = _slideX ? top.w : top.d;
    final overlap = size - delta.abs();
    var text = '';
    setState(() {
      if (overlap <= 0) {
        // Complete miss: the whole block falls, the tower ends.
        _falling.add(_Falling(block, _layers.length));
        _finish(resigned: false);
        text = '${gamePlayerName(_turn)} missed. Tower ends at $_height.';
        _recent.add(text);
        return;
      }
      if (delta.abs() <= _perfectWindow) {
        _combo++;
        _perfects++;
        _ring = 0;
        // Combo regrows the footprint along the slide axis, capped full.
        final grown = math.min(_full, size + 0.1 * _combo);
        if (_slideX) {
          block
            ..x = top.x
            ..w = grown;
        } else {
          block
            ..z = top.z
            ..d = grown;
        }
        text =
            '${gamePlayerName(_turn)} dropped it perfect. Combo x$_combo.';
        _recent.add(text);
      } else {
        _combo = 0;
        // Slice the overhang: keep the overlap, drop the rest.
        final keptCentre = (_slideX ? top.x : top.z) + delta / 2;
        final overhang = size - overlap;
        final sliceCentre =
            keptCentre + (delta > 0 ? 1 : -1) * (overlap + overhang) / 2;
        final slice = _slideX
            ? _Block(sliceCentre, top.z, overhang, top.d, _turn)
            : _Block(top.x, sliceCentre, top.w, overhang, _turn);
        _falling.add(_Falling(slice, _layers.length));
        if (_slideX) {
          block
            ..x = keptCentre
            ..w = overlap;
        } else {
          block
            ..z = keptCentre
            ..d = overlap;
        }
        text = '${gamePlayerName(_turn)} placed layer ${_height + 1}.';
        _recent.add(text);
      }
      _layers.add(block);
      if (_height > _best) _best = _height;
      _turn = 1 - _turn;
      _pos = _dir > 0 ? -_range : _range;
    });
    if (link == null) return;
    final wire = _wire();
    if (_over) {
      // Co-op: a fallen tower ends the game with no winner.
      unawaited(link.finish('draw', wire));
    } else {
      unawaited(link.move(text, wire));
    }
  }

  void _finish({required bool resigned}) {
    _over = true;
    _resigned = resigned;
    if (_height > _best) _best = _height;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return GameShell(
      title: 'Tower Together',
      subtitle: 'Co-op. Take turns dropping blocks. How high can you two go?',
      howToPlay:
          'The block slides back and forth, switching direction each '
          'layer. Tap the board to drop it. Whatever hangs over the edge '
          'slices off and falls. Land it dead on for a perfect ring, and '
          'a combo grows the block back. Miss completely and the tower ends.',
      recentTurns: _link?.recent ?? _recent,
      scores: [
        ('Height', '$_height'),
        ('Best', '$_best'),
        ('Perfect', '$_perfects'),
      ],
      bannerPlayer: _turn,
      bannerText: _over
          ? _resigned
                ? 'Tower left at $_height. Best together is $_best.'
                : 'It fell at $_height. Best together is $_best.'
          : _combo > 1
          ? 'Combo x$_combo. ${gamePlayerName(_turn)} drops next.'
          : '${gamePlayerName(_turn)} drops next. Tap the board when it lines up.',
      gameOver: _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: _reset,
      onPassTurn: () {
        if (_link != null) {
          return 'Turns follow the two phones. Play to hand it over.';
        }
        if (_over) return 'The tower is finished. Play again to rebuild.';
        setState(() {
          _recent.add('${gamePlayerName(_turn)} passed the drop.');
          _turn = 1 - _turn;
        });
        return 'Drop passed to ${gamePlayerName(_turn)}.';
      },
      onResign: () {
        final link = _link;
        if (link != null) {
          if (!link.active) return 'Nothing to resign.';
          unawaited(link.resign());
          return 'Tower left standing at $_height.';
        }
        if (_over) return 'The tower is already finished.';
        setState(() {
          _finish(resigned: true);
          _recent.add('${gamePlayerName(_turn)} left the tower at $_height.');
        });
        return 'Tower left standing at $_height.';
      },
      board: GestureDetector(
        onTap: _drop,
        child: Container(
          decoration: BoxDecoration(
            color: Nest.partnerA(context).withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: colors.border),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(28),
            child: CustomPaint(
              size: Size.infinite,
              painter: _TowerPainter(
                layers: _layers,
                moving: _over ? null : _moving,
                falling: _falling,
                camera: _camera,
                ring: _ring,
                partnerA: Nest.partnerA(context),
                partnerB: Nest.partnerB(context),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TowerPainter extends CustomPainter {
  final List<_Block> layers;
  final _Block? moving;
  final List<_Falling> falling;
  final double camera;
  final double ring;
  final Color partnerA;
  final Color partnerB;

  const _TowerPainter({
    required this.layers,
    required this.moving,
    required this.falling,
    required this.camera,
    required this.ring,
    required this.partnerA,
    required this.partnerB,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Widest projection: slide centre 3 + half footprint 1.5 against
    // the opposite edge at -1.5 gives (x - z) = 6, times 0.866 either
    // side of centre. 11.6 keeps that inside with margin at both
    // slide extremes; 9.8 clipped the block at the panel edge.
    final scale = size.width / 11.6;
    final layerH = scale * 0.42;
    // Camera rises with the tower: the top stays in the upper half.
    final origin = Offset(size.width / 2, size.height * 0.64 + camera * layerH);

    Offset project(double x, double z, double level) => Offset(
      origin.dx + (x - z) * 0.866 * scale,
      origin.dy + (x + z) * 0.5 * scale - level * layerH,
    );

    void block(_Block b, double level, {double alpha = 1}) {
      final base = b.player == 0
          ? partnerA
          : b.player == 1
          ? partnerB
          : partnerB; // base layer tangerine, drops alternate from cobalt
      // Shade shifts a little with height, within the partner colour.
      final shade = (level.round() % 4) / 4;
      final top = Color.lerp(base, Nest.n0, 0.18 + shade * 0.14)!;
      final left = Color.lerp(base, Nest.n950, 0.34)!;
      final right = Color.lerp(base, Nest.n950, 0.12)!;
      final x0 = b.x - b.w / 2;
      final x1 = b.x + b.w / 2;
      final z0 = b.z - b.d / 2;
      final z1 = b.z + b.d / 2;
      final drop = Offset(0, layerH);
      final corners = [
        project(x0, z0, level),
        project(x1, z0, level),
        project(x1, z1, level),
        project(x0, z1, level),
      ];
      void face(List<Offset> points, Color color) {
        canvas.drawPath(
          Path()..addPolygon(points, true),
          Paint()..color = color.withValues(alpha: alpha),
        );
      }

      face([
        corners[3],
        corners[2],
        corners[2] + drop,
        corners[3] + drop,
      ], left);
      face([
        corners[1],
        corners[2],
        corners[2] + drop,
        corners[1] + drop,
      ], right);
      face(corners, top);
    }

    // Only the visible stretch of tower, bottom up.
    final first = math.max(0, layers.length - 14);
    for (var i = first; i < layers.length; i++) {
      block(layers[i], i.toDouble());
    }
    for (final f in falling) {
      block(f.block, f.level - f.drop, alpha: (1 - f.drop / 3).clamp(0, 1));
    }
    if (moving != null) block(moving!, layers.length.toDouble());

    // Perfect ring flash expanding off the top face.
    if (ring < 1 && layers.length > 1) {
      final top = layers.last;
      final grow = ring * 0.9;
      final corners = [
        project(
          top.x - top.w / 2 - grow,
          top.z - top.d / 2 - grow,
          layers.length - 1,
        ),
        project(
          top.x + top.w / 2 + grow,
          top.z - top.d / 2 - grow,
          layers.length - 1,
        ),
        project(
          top.x + top.w / 2 + grow,
          top.z + top.d / 2 + grow,
          layers.length - 1,
        ),
        project(
          top.x - top.w / 2 - grow,
          top.z + top.d / 2 + grow,
          layers.length - 1,
        ),
      ];
      canvas.drawPath(
        Path()..addPolygon(corners, true),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = Nest.n0.withValues(alpha: (1 - ring) * 0.9),
      );
    }
  }

  @override
  bool shouldRepaint(_TowerPainter old) => true;
}
