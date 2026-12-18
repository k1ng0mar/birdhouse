/// Battleship, versus across two phones (game 18). Fleets stay sealed on the
/// server until the match ends; rules: docs/games-18-19-mechanics.md.
library;

import 'dart:async';

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';

const _ships = [
  (id: 'carrier', name: 'Carrier', length: 5),
  (id: 'battleship', name: 'Battleship', length: 4),
  (id: 'cruiser', name: 'Cruiser', length: 3),
  (id: 'submarine', name: 'Submarine', length: 3),
  (id: 'patrol_boat', name: 'Patrol boat', length: 2),
];

class BattleshipPage extends StatefulWidget {
  const BattleshipPage({super.key, this.link});
  final GameLink? link;

  @override
  State<BattleshipPage> createState() => _BattleshipState();
}

enum _FleetView { target, fleet }

class _BattleshipState extends State<BattleshipPage> {
  GameLink? _link;
  final Map<String, List<int>> _fleet = {};
  bool _vertical = false;
  bool _busy = false;
  // shortcut: no sound assets yet, the toggle is state only until sounds land.
  bool _muted = false;
  _FleetView _view = _FleetView.target;

  @override
  void initState() {
    super.initState();
    _attach(widget.link, closeOld: false);
  }

  @override
  void dispose() {
    _link?.removeListener(_changed);
    _link?.close();
    super.dispose();
  }

  void _attach(GameLink? link, {bool closeOld = true}) {
    if (_link == link) return;
    final old = _link;
    old?.removeListener(_changed);
    if (closeOld) old?.close();
    _link = link;
    link?.addListener(_changed);
    _syncSecret();
  }

  void _changed() {
    if (!mounted) return;
    setState(_syncSecret);
  }

  void _syncSecret() {
    final link = _link;
    final secret = link?.privateSecret;
    if (secret != null) {
      _readFleet(secret['ships']);
      return;
    }
    final state = link?.state ?? const <String, dynamic>{};
    if (state['phase'] == 'reveal') {
      final players = state['players'] as List? ?? const [];
      final slot = link!.isHost ? 0 : 1;
      if (players.length > slot) {
        final revealed = state['revealed'] as Map? ?? const {};
        _readFleet(revealed[players[slot].toString()]);
      }
    }
  }

  void _readFleet(Object? raw) {
    final next = <String, List<int>>{};
    for (final item in (raw as List? ?? const [])) {
      if (item is! Map) continue;
      final id = item['id'];
      final cells = item['cells'];
      if (id is String && cells is List) {
        next[id] = [
          for (final cell in cells)
            if (cell is num) cell.toInt(),
        ];
      }
    }
    if (next.isNotEmpty) {
      _fleet
        ..clear()
        ..addAll(next);
    }
  }

  bool get _pairedReady => api.configured && Couple.paired;
  String? get _nextShipId =>
      _ships.where((ship) => !_fleet.containsKey(ship.id)).firstOrNull?.id;
  Set<int> get _fleetCells => _fleet.values.expand((cells) => cells).toSet();

  Map<String, dynamic> _secret() => {
    'ships': [
      for (final ship in _ships)
        if (_fleet.containsKey(ship.id))
          {'id': ship.id, 'cells': _fleet[ship.id]},
    ],
  };

  bool _place(int start) {
    final nextId = _nextShipId;
    if (nextId == null) {
      final placed = _ships.where((ship) => _fleetCells.contains(start));
      if (placed.isNotEmpty) {
        setState(() => _fleet.remove(placed.first.id));
        return true;
      }
      return false;
    }
    final ship = _ships.firstWhere((item) => item.id == nextId);
    final row = start ~/ 10;
    final col = start % 10;
    final cells = <int>[];
    for (var step = 0; step < ship.length; step++) {
      final r = row + (_vertical ? step : 0);
      final c = col + (_vertical ? 0 : step);
      if (r >= 10 || c >= 10) return false;
      cells.add(r * 10 + c);
    }
    if (cells.any(_fleetCells.contains)) return false;
    setState(() => _fleet[ship.id] = cells);
    return true;
  }

  Future<void> _host() async {
    if (_busy || !_pairedReady || _fleet.length != _ships.length) return;
    setState(() => _busy = true);
    try {
      _attach(await GameLink.host('battleship', const {}, secret: _secret()));
    } on ApiException catch (e) {
      _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _lockFleet() async {
    final link = _link;
    if (_busy || link == null || _fleet.length != _ships.length) return;
    setState(() => _busy = true);
    final locked = await link.lockSecret(_secret());
    if (mounted) {
      setState(() => _busy = false);
      if (!locked && link.error != null) _say(link.error!);
    }
  }

  /// A wasted shot (build spec): the turn moves on without firing.
  Future<void> _pass() async {
    final link = _link;
    if (_busy || link == null || !link.myTurn) return;
    setState(() => _busy = true);
    await link.move('Passed the turn.', link.state, action: {'type': 'pass'});
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _fire(int cell) async {
    final link = _link;
    if (_busy || link == null || !link.myTurn) return;
    setState(() => _busy = true);
    await link.move(
      'Fired at ${String.fromCharCode(65 + cell % 10)}${cell ~/ 10 + 1}.',
      link.state,
      action: {'type': 'fire', 'cell': cell},
    );
    if (mounted) setState(() => _busy = false);
  }

  void _say(String text) {
    if (mounted) showToast(context, text);
  }

  List<Map<String, dynamic>> get _shots => [
    for (final item in (_link?.state['shots'] as List? ?? const []))
      if (item is Map) item.cast<String, dynamic>(),
  ];

  int get _mySlot => _link?.isHost == true ? 0 : 1;

  Set<int> get _revealedEnemyCells {
    final link = _link;
    if (link == null || link.state['phase'] != 'reveal') return const {};
    final players = link.state['players'] as List? ?? const [];
    final enemySlot = 1 - _mySlot;
    if (players.length <= enemySlot) return const {};
    final revealed = link.state['revealed'] as Map? ?? const {};
    return _cellsFromShips(revealed[players[enemySlot].toString()]);
  }

  Set<int> _cellsFromShips(Object? raw) {
    final result = <int>{};
    for (final ship in (raw as List? ?? const [])) {
      if (ship is Map && ship['cells'] is List) {
        for (final cell in ship['cells'] as List) {
          if (cell is num && cell.toInt() >= 0 && cell.toInt() < 100) {
            result.add(cell.toInt());
          }
        }
      }
    }
    return result;
  }

  String get _phase => _link?.state['phase'] as String? ?? 'setup';
  bool get _needsFleet =>
      _link == null ||
      (_link!.status == 'active' &&
          _phase == 'setup' &&
          _link!.privateSecret == null);

  String get _statusText {
    final link = _link;
    if (link == null) {
      return _pairedReady
          ? 'Place your fleet, then invite your partner.'
          : 'Pair up and connect a server to play from two phones.';
    }
    if (link.status == 'invited') {
      return 'Your fleet is locked. Waiting for ${Couple.partnerName} to accept.';
    }
    if (link.status == 'finished') {
      if (_phase == 'reveal') {
        return link.iWon
            ? 'You won. Both fleets are revealed.'
            : 'Match over. Both fleets are revealed.';
      }
      return link.iWon
          ? 'You won. The match ended before both fleets were revealed.'
          : 'Match over. The match ended before both fleets were revealed.';
    }
    if (link.status != 'active') return 'This invite is no longer active.';
    if (_phase == 'setup') {
      return link.privateSecret == null
          ? 'Deploy your fleet. The second fleet locked starts.'
          : 'Your fleet is locked. Waiting for ${Couple.partnerName} to deploy.';
    }
    if (_phase == 'reveal') {
      return link.iWon
          ? 'You won. Both fleets are revealed.'
          : 'Match over. Both fleets are revealed.';
    }
    return link.myTurn
        ? 'Your shot.'
        : '${Couple.partnerName} is taking a shot.';
  }

  Future<void> _menu() async {
    final link = _link;
    final action = await showGameMenu(
      context,
      muted: _muted,
      passTurn: link?.active == true && link!.myTurn && _phase == 'battle',
      resign: link?.active == true,
      rematch: link?.over == true,
      cancel: link?.invited == true,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'how':
        await showGameSheet(context, 'How to play', [
          Text(
            'Place five ships on the 10×10 grid. Your partner locks '
            'their fleet too, then the second player to lock fires first. '
            'Take turns firing at squares. First to hit every square of '
            'the other fleet wins.',
            style: Nest.ui(15, 21, FontWeight.w500, color: Nest.n300),
          ),
        ]);
      case 'mute':
        setState(() => _muted = !_muted);
        _say(_muted ? 'Sounds muted.' : 'Sounds on.');
      case 'recent':
        await showRecentTurns(context, link?.recent ?? const []);
      case 'pass':
        await _pass();
      case 'resign':
        if (link != null &&
            await confirmGameAction(
              context,
              'Resign match?',
              'Your partner will win this game.',
            )) {
          await link.resign();
        }
      case 'rematch':
        _rematch();
      case 'cancel':
        await link?.cancel();
    }
  }

  void _rematch() {
    setState(() {
      _attach(null);
      _fleet.clear();
      _vertical = false;
      _view = _FleetView.target;
    });
  }

  @override
  Widget build(BuildContext context) {
    final link = _link;
    final ownShots = _shots.where((s) => s['by'] == _mySlot).toList();
    final incomingShots = _shots.where((s) => s['by'] != _mySlot).toList();
    final ownCells = _link?.privateSecret?['ships'] != null
        ? _cellsFromShips(_link!.privateSecret!['ships'])
        : _fleetCells;
    final phase = _phase;
    final isOver = link?.over ?? false;
    final canShoot =
        link?.active == true && phase == 'battle' && link!.myTurn && !_busy;

    return Scaffold(
      backgroundColor: context.theme.colors.background,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GameHeader(
                title: 'Battleship',
                subtitle: 'Versus. Hide your fleet. Find theirs.',
                onMenu: _menu,
              ),
              const SizedBox(height: 18),
              GameStatusCard(text: _statusText, error: link?.error),
              if (_needsFleet) ...[
                const SizedBox(height: 16),
                _FleetControls(
                  nextShip: _nextShipId == null
                      ? 'All ships placed'
                      : '${_ships.firstWhere((s) => s.id == _nextShipId).name} · ${_ships.firstWhere((s) => s.id == _nextShipId).length} cells',
                  vertical: _vertical,
                  onRotate: () => setState(() => _vertical = !_vertical),
                ),
                const SizedBox(height: 12),
                _BoardGrid(
                  onCellTap: (cell) {
                    if (!_place(cell)) _say('That ship will not fit there.');
                  },
                  cellBuilder: (cell) => _fleetCells.contains(cell)
                      ? const Icon(Icons.directions_boat, size: 13)
                      : const SizedBox.shrink(),
                  shipCells: _fleetCells,
                ),
                const SizedBox(height: 12),
                _FleetList(ships: _ships, placed: _fleet.keys.toSet()),
                const SizedBox(height: 16),
                GameButton(
                  label: _link == null ? 'Invite partner' : 'Lock fleet',
                  onTap:
                      !_pairedReady || _fleet.length != _ships.length || _busy
                      ? null
                      : _link == null
                      ? _host
                      : _lockFleet,
                  busy: _busy,
                ),
              ] else if ((link != null && phase == 'battle') || isOver) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _ModeButton(
                        label: 'Target grid',
                        selected: _view == _FleetView.target,
                        onTap: () => setState(() => _view = _FleetView.target),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ModeButton(
                        label: 'Your fleet',
                        selected: _view == _FleetView.fleet,
                        onTap: () => setState(() => _view = _FleetView.fleet),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _BoardGrid(
                  onCellTap: _view == _FleetView.target && canShoot
                      ? (cell) {
                          if (ownShots.any((shot) => shot['cell'] == cell)) {
                            return;
                          }
                          _fire(cell);
                        }
                      : null,
                  shipCells: _view == _FleetView.fleet
                      ? ownCells
                      : _revealedEnemyCells,
                  cellBuilder: (cell) {
                    final shots = _view == _FleetView.target
                        ? ownShots
                        : incomingShots;
                    final shot = shots
                        .where((s) => s['cell'] == cell)
                        .firstOrNull;
                    if (shot != null) {
                      return Icon(
                        shot['hit'] == true ? Icons.close : Icons.circle,
                        size: shot['hit'] == true ? 20 : 7,
                        color: shot['hit'] == true ? Nest.red : Nest.n500,
                      );
                    }
                    if (_view == _FleetView.fleet && ownCells.contains(cell)) {
                      return const Icon(Icons.directions_boat, size: 12);
                    }
                    if (_view == _FleetView.target &&
                        _revealedEnemyCells.contains(cell)) {
                      return const Icon(Icons.directions_boat, size: 12);
                    }
                    return const SizedBox.shrink();
                  },
                  highlightCells: _view == _FleetView.fleet
                      ? ownCells
                      : _revealedEnemyCells,
                ),
                const SizedBox(height: 12),
                Text(
                  _view == _FleetView.target
                      ? '${ownShots.length} shots fired'
                      : '${_ships.length - _ships.where((s) => incomingShots.where((shot) => shot['hit'] == true && _fleet[s.id]?.contains(shot['cell']) == true).length == s.length).length} ships afloat',
                  textAlign: TextAlign.center,
                  style: Nest.ui(
                    14,
                    18,
                    FontWeight.w600,
                    color: context.theme.colors.mutedForeground,
                  ),
                ),
                if (isOver) ...[
                  const SizedBox(height: 14),
                  GameButton(
                    label: 'Set up rematch',
                    onTap: _busy ? null : _rematch,
                    busy: _busy,
                  ),
                ] else if (link?.active == true &&
                    phase == 'battle' &&
                    link!.myTurn) ...[
                  const SizedBox(height: 12),
                  // A wasted shot (build spec): the turn moves on, nothing fires.
                  GameButton(
                    label: 'Pass turn',
                    onTap: _busy ? null : _pass,
                    busy: _busy,
                  ),
                ],
              ] else if (link != null && link.status == 'invited') ...[
                const SizedBox(height: 20),
                _FleetPreview(cells: ownCells),
                const SizedBox(height: 16),
                GameButton(
                  label: 'Back to Games',
                  onTap: () => Navigator.of(context).maybePop(),
                ),
              ] else if (link?.status == 'active' && phase == 'setup') ...[
                const SizedBox(height: 20),
                _FleetPreview(cells: ownCells),
              ],
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}

class _FleetControls extends StatelessWidget {
  const _FleetControls({
    required this.nextShip,
    required this.vertical,
    required this.onRotate,
  });
  final String nextShip;
  final bool vertical;
  final VoidCallback onRotate;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Row(
      children: [
        Expanded(
          child: Text(
            nextShip,
            style: Nest.ui(15, 19, FontWeight.w700, color: colors.foreground),
          ),
        ),
        _ModeButton(
          label: vertical ? 'Vertical' : 'Horizontal',
          selected: false,
          onTap: onRotate,
        ),
      ],
    );
  }
}

class _FleetList extends StatelessWidget {
  const _FleetList({required this.ships, required this.placed});
  final List<({String id, String name, int length})> ships;
  final Set<String> placed;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 7,
    runSpacing: 7,
    children: [
      for (final ship in ships)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: placed.contains(ship.id)
                ? Nest.partnerA(context).withValues(alpha: 0.12)
                : context.theme.colors.muted,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            '${ship.name} ${ship.length}',
            style: Nest.ui(
              12,
              15,
              FontWeight.w600,
              color: placed.contains(ship.id)
                  ? Nest.partnerAText(context)
                  : context.theme.colors.mutedForeground,
            ),
          ),
        ),
    ],
  );
}

class _FleetPreview extends StatelessWidget {
  const _FleetPreview({required this.cells});
  final Set<int> cells;

  @override
  Widget build(BuildContext context) => _BoardGrid(
    shipCells: cells,
    cellBuilder: (cell) => cells.contains(cell)
        ? const Icon(Icons.directions_boat, size: 12)
        : const SizedBox.shrink(),
  );
}

class _BoardGrid extends StatelessWidget {
  const _BoardGrid({
    required this.cellBuilder,
    required this.shipCells,
    this.onCellTap,
    this.highlightCells = const {},
  });
  final Widget Function(int cell) cellBuilder;
  final Set<int> shipCells;
  final Set<int> highlightCells;
  final ValueChanged<int>? onCellTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return AspectRatio(
      aspectRatio: 1,
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: colors.muted,
          borderRadius: BorderRadius.circular(24),
        ),
        child: GridView.builder(
          physics: const NeverScrollableScrollPhysics(),
          itemCount: 121,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 11,
          ),
          itemBuilder: (context, index) {
            final row = index ~/ 11;
            final col = index % 11;
            if (row == 0 && col == 0) return const SizedBox.shrink();
            if (row == 0) {
              return Center(
                child: Text(
                  String.fromCharCode(64 + col),
                  style: Nest.ui(
                    10,
                    12,
                    FontWeight.w700,
                    color: colors.mutedForeground,
                  ),
                ),
              );
            }
            if (col == 0) {
              return Center(
                child: Text(
                  '$row',
                  style: Nest.ui(
                    10,
                    12,
                    FontWeight.w700,
                    color: colors.mutedForeground,
                  ),
                ),
              );
            }
            final cell = (row - 1) * 10 + col - 1;
            final isShip = shipCells.contains(cell);
            return GestureDetector(
              onTap: onCellTap == null ? null : () => onCellTap!(cell),
              child: Container(
                margin: const EdgeInsets.all(1),
                decoration: BoxDecoration(
                  color: isShip || highlightCells.contains(cell)
                      ? Nest.partnerA(context).withValues(alpha: 0.16)
                      : colors.background,
                  border: Border.all(color: colors.border),
                  borderRadius: BorderRadius.circular(5),
                ),
                alignment: Alignment.center,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: cellBuilder(cell),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ModeButton extends StatelessWidget {
  const _ModeButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? colors.foreground : colors.muted,
            borderRadius: BorderRadius.circular(999),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: Nest.ui(
              14,
              18,
              FontWeight.w700,
              color: selected ? colors.background : colors.foreground,
            ),
          ),
        ),
      ),
    );
  }
}
