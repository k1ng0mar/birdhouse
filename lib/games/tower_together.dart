/// Tower Together.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../feel.dart';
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

  /// Non-null once the partner is invited.
  final GameLink? link;

  @override
  State<TowerTogetherPage> createState() => _TowerState();
}

class _TowerState extends State<TowerTogetherPage>
    with SingleTickerProviderStateMixin {
  static const _full = 3.0; // starting footprint
  static const _range = 3.0; // slide travel each way
  static const _perfectWindow = 0.14;
  // Best height this session, in memory only: the server keeps no
  // per-board best scores.
  static int _best = 0;
  static const _kind = 'tower_together';
  // Tallest tower a partner's state may describe before it is ignored.
  static const _maxLayers = 400;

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
  // When the dropper last streamed the slide to the watching phone.
  Duration _lastStream = Duration.zero;
  // The last drop, for the watching phone to replay: what fell off and
  // whether it landed perfect.
  _Block? _lastFall;
  bool _lastPerfect = false;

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
    link.onLive = _onPartnerSlide;
  }

  /// The dropper's sliding block. The watching phone keeps sliding it on
  /// its own clock between frames, so ten a second look smooth; each
  /// frame corrects where it is and which way it is heading.
  // The last frame from the dropper. The watcher's own ticker carries
  // the block from here, so ten frames a second read as one slide.
  double? _remotePos;
  int _remoteDir = 1;
  DateTime _remoteAt = DateTime.fromMillisecondsSinceEpoch(0);

  void _onPartnerSlide(Map<String, dynamic> live) {
    final link = _link;
    if (!mounted || link == null || link.myTurn || _over) return;
    final rawPos = live['pos'];
    final pos = rawPos is num ? rawPos.toDouble() : null;
    final dir = live['dir'];
    final n = live['n'];
    // Read as data: a frame for another layer, or off the slide, is old
    // or wrong and is ignored.
    if (pos == null || !pos.isFinite || pos.abs() > _range) return;
    if (dir is! int || (dir != 1 && dir != -1) || n != _layers.length) return;
    _remotePos = pos;
    _remoteDir = dir;
    _remoteAt = DateTime.now();
  }

  void _streamSlide(Duration elapsed) {
    final link = _link;
    if (link == null || !link.myTurn || _over) return;
    if (elapsed - _lastStream < const Duration(milliseconds: 100)) return;
    _lastStream = elapsed;
    link.sendLive({'pos': _pos, 'dir': _dir, 'n': _layers.length});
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
      'fall': _lastFall == null
          ? null
          : {
              'x': _lastFall!.x,
              'z': _lastFall!.z,
              'w': _lastFall!.w,
              'd': _lastFall!.d,
              'player': _lastFall!.player < 0 ? -1 : f(_lastFall!.player),
            },
      'perfect': _lastPerfect,
    };
  }

  /// One block as sent, or null when it would not draw sensibly: a
  /// partner's state is read as data.
  _Block? _readBlock(Object? entry, int Function(int) f) {
    if (entry is! Map) return null;
    final x = (entry['x'] as num?)?.toDouble() ?? 0;
    final z = (entry['z'] as num?)?.toDouble() ?? 0;
    final w = (entry['w'] as num?)?.toDouble() ?? _full;
    final d = (entry['d'] as num?)?.toDouble() ?? _full;
    const reach = _range + _full;
    final sane =
        [x, z, w, d].every((v) => v.isFinite) &&
        x.abs() <= reach &&
        z.abs() <= reach &&
        w > 0 &&
        w <= _full &&
        d > 0 &&
        d <= _full;
    if (!sane) return null;
    final player = (entry['player'] as num?)?.toInt() ?? -1;
    return _Block(x, z, w, d, player == 0 || player == 1 ? f(player) : -1);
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
    for (final entry in raw.take(_maxLayers)) {
      final block = _readBlock(entry, f);
      if (block != null) layers.add(block);
    }
    final before = _layers.length;
    final wasOver = _over;
    _layers = layers.isEmpty ? [_Block(0, 0, _full, _full, -1)] : layers;
    _turn = f((s['turn'] as num?)?.toInt() == 1 ? 1 : 0);
    _combo = math.max(0, (s['combo'] as num?)?.toInt() ?? 0);
    _perfects = math.max(0, (s['perfects'] as num?)?.toInt() ?? 0);
    _over = s['over'] as bool? ?? false;
    _resigned = s['resigned'] as bool? ?? false;
    _lastFall = _readBlock(s['fall'], f);
    _lastPerfect = s['perfect'] as bool? ?? false;
    if (_height > _best) _best = _height;
    // The partner's drop, replayed here: one more layer (or a miss that
    // ended it), so the slice falls and a perfect rings on this phone too.
    final dropped = _layers.length == before + 1 || (!wasOver && _over);
    if (dropped && before > 0) {
      final fall = _lastFall;
      if (fall != null) {
        _falling.add(_Falling(fall, _over ? _layers.length : before));
      }
      if (_lastPerfect && !_over) _ring = 0;
    }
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
    _lastFall = null;
    _lastPerfect = false;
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

  /// A rematch is a fresh invite, so the partner accepts it from Games;
  /// this board leaves rather than sit on a dead board.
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

  /// Hosts a fresh board and invites the partner as the board opens.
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
        final link = _link;
        if (link != null && !link.myTurn && _remotePos != null) {
          // Predict where the dropper's block should be now, then ease
          // towards it. Easing instead of assigning hides the gaps
          // between the ten frames a second the socket carries.
          final since =
              DateTime.now().difference(_remoteAt).inMicroseconds / 1e6;
          final travel = _speed * since.clamp(0, 0.5);
          final span = _range * 2;
          var folded = (_remotePos! + _remoteDir * travel + _range) % span;
          if (folded < 0) folded += span;
          final target = -_range + (folded <= _range ? folded : span - folded);
          final blend = (dt * 12).clamp(0.0, 1.0);
          _pos += (target - _pos) * blend;
        } else {
          _pos += _dir * _speed * dt;
          if (_pos > _range) {
            _pos = _range;
            _dir = -1;
          } else if (_pos < -_range) {
            _pos = -_range;
            _dir = 1;
          }
        }
      }
      if (_ring < 1) _ring = math.min(1, _ring + dt * 1.8);
      _falling.removeWhere((f) => (f.drop += dt * 2.6) > 3);
      _camera += (_height - _camera) * math.min(1, dt * 4);
    });
    _streamSlide(elapsed);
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
    if (link != null && !link.myTurn) {
      Feel.buzz(Buzz.error);
      return;
    }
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
        _lastFall = block;
        _lastPerfect = false;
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
        text = '${gamePlayerName(_turn)} dropped it perfect. Combo x$_combo.';
        _recent.add(text);
        _lastFall = null;
        _lastPerfect = true;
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
        _lastFall = slice;
        _lastPerfect = false;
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
    if (_over) {
      Feel.play(Sfx.thud);
    } else {
      Feel.play(_lastPerfect ? Sfx.chime : Sfx.place);
    }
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
          : '${_combo > 1 ? 'Combo x$_combo. ' : ''}'
                '${_turn == 0 ? 'Your drop. Tap the board when it lines up.' : '${gamePlayerName(1)} is dropping.'}',
      gameOver: _over,
      link: _link,
      onLink: api.configured && Couple.paired ? _startLinked : null,
      onPlayAgain: _reset,
      // The menu no longer offers a pass: turns hand over with each drop.
      onPassTurn: () => '',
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
            color: colors.muted,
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
      // Colour is a person: the base belongs to nobody, so it is grey.
      final base = b.player == 0
          ? partnerA
          : b.player == 1
          ? partnerB
          : Nest.n300;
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
