import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'game_sync.dart';
import 'session.dart';
import 'theme.dart';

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
        next[id] = [for (final cell in cells) if (cell is num) cell.toInt()];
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
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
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
      (_link!.status == 'active' && _phase == 'setup' && _link!.privateSecret == null);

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
        return link.iWon ? 'You won. Both fleets are revealed.' : 'Match over. Both fleets are revealed.';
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
    if (_phase == 'reveal') return link.iWon ? 'You won. Both fleets are revealed.' : 'Match over. Both fleets are revealed.';
    return link.myTurn ? 'Your shot.' : '${Couple.partnerName} is taking a shot.';
  }

  Future<void> _menu() async {
    final link = _link;
    final action = await _showGameMenu(context, link);
    if (!mounted || action == null) return;
    if (action == 'how') {
      await _showInfo(context, 'How to play',
          'Place five ships on the 10×10 grid. Your partner locks their fleet too, then the second player to lock fires first. Take turns firing at squares. First to hit every square of the other fleet wins.');
    } else if (action == 'recent') {
      await _showRecent(context, link);
    } else if (action == 'resign' && link != null) {
      if (await _confirm(context, 'Resign match?', 'Your partner will win this game.')) {
        await link.resign();
      }
    } else if (action == 'cancel' && link != null) {
      await link.cancel();
    } else if (action == 'rematch' && link != null) {
      _rematch();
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
    final canShoot = link?.active == true && phase == 'battle' && link!.myTurn && !_busy;

    return Scaffold(
      backgroundColor: context.theme.colors.background,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _GameHeader(
                title: 'Battleship',
                subtitle: 'Versus. Hide your fleet. Find theirs.',
                onMenu: _menu,
              ),
              const SizedBox(height: 18),
              _StatusCard(text: _statusText, error: link?.error),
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
                _ActionButton(
                  label: _link == null ? 'Invite partner' : 'Lock fleet',
                  onTap: !_pairedReady || _fleet.length != _ships.length || _busy
                      ? null
                      : _link == null ? _host : _lockFleet,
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
                          if (ownShots.any((shot) => shot['cell'] == cell)) return;
                          _fire(cell);
                        }
                      : null,
                  shipCells: _view == _FleetView.fleet ? ownCells : _revealedEnemyCells,
                  cellBuilder: (cell) {
                    final shots = _view == _FleetView.target ? ownShots : incomingShots;
                    final shot = shots.where((s) => s['cell'] == cell).firstOrNull;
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
                    if (_view == _FleetView.target && _revealedEnemyCells.contains(cell)) {
                      return const Icon(Icons.directions_boat, size: 12);
                    }
                    return const SizedBox.shrink();
                  },
                  highlightCells: _view == _FleetView.fleet ? ownCells : _revealedEnemyCells,
                ),
                const SizedBox(height: 12),
                Text(
                  _view == _FleetView.target
                      ? '${ownShots.length} shots fired'
                      : '${_ships.length - _ships.where((s) => incomingShots.where((shot) => shot['hit'] == true && _fleet[s.id]?.contains(shot['cell']) == true).length == s.length).length} ships afloat',
                  textAlign: TextAlign.center,
                  style: Nest.ui(14, 18, FontWeight.w600, color: context.theme.colors.mutedForeground),
                ),
                if (isOver) ...[
                  const SizedBox(height: 14),
                  _ActionButton(
                    label: 'Set up rematch',
                    onTap: _busy ? null : _rematch,
                    busy: _busy,
                  ),
                ] else if (link?.active == true && phase == 'battle' && link!.myTurn) ...[
                  const SizedBox(height: 12),
                  // A wasted shot (build spec): the turn moves on, nothing fires.
                  _ActionButton(label: 'Pass turn', onTap: _busy ? null : _pass, busy: _busy),
                ],
              ] else if (link != null && link.status == 'invited') ...[
                const SizedBox(height: 20),
                _FleetPreview(cells: ownCells),
                const SizedBox(height: 16),
                _ActionButton(label: 'Back to Games', onTap: () => Navigator.of(context).maybePop()),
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

class GuessWhoPage extends StatefulWidget {
  const GuessWhoPage({super.key, this.link});
  final GameLink? link;

  @override
  State<GuessWhoPage> createState() => _GuessWhoState();
}

class _GuessWhoState extends State<GuessWhoPage> {
  GameLink? _link;
  List<GuessWhoCharacter> _characters = const [];
  String? _myCharacterId;
  String? _guessId;
  /// True while the grid is picking a guess rather than crossing faces out.
  bool _guessing = false;
  /// Optimistic local copy of my elimination list while a change is in
  /// flight; null when the server's copy is what to show.
  Set<String>? _localEliminated;
  bool _busy = false;
  bool _loading = true;
  String? _loadError;

  static const _questions = <String, List<Object>>{
    'gender': ['female', 'male'],
    'skin': ['light', 'medium', 'dark', 'deep'],
    'hair': ['long', 'short', 'curly', 'bun', 'bald'],
    'hair_colour': ['black', 'brown', 'blond', 'grey', 'red'],
    'eyes': ['blue', 'green', 'brown', 'black'],
    'glasses': [true, false],
    'headwear': [true, false],
    // None is not askable: the two positive values cover it (build spec).
    'facial_hair': ['moustache', 'beard'],
    'earrings': [true, false],
  };

  @override
  void initState() {
    super.initState();
    _attach(widget.link, closeOld: false);
    unawaited(_loadCharacters());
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

  Future<void> _loadCharacters() async {
    if (!api.configured || !Couple.paired) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final characters = await api.guessWhoCharacters();
      if (mounted) setState(() {
        _characters = characters;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() {
        _loadError = e.message;
        _loading = false;
      });
    }
  }

  void _changed() {
    if (!mounted) return;
    // A fresh server state supersedes any optimistic elimination list.
    setState(() {
      _localEliminated = null;
      _syncSecret();
    });
  }

  void _syncSecret() {
    final secret = _link?.privateSecret;
    if (secret != null && secret['character_id'] is String) {
      _myCharacterId = secret['character_id'] as String;
      return;
    }
    final link = _link;
    if (link == null || link.state['phase'] != 'reveal') return;
    final players = link.state['players'] as List? ?? const [];
    final slot = link.isHost ? 0 : 1;
    if (players.length <= slot) return;
    final revealed = link.state['revealed'] as Map? ?? const {};
    final id = revealed[players[slot].toString()];
    if (id is String) _myCharacterId = id;
  }

  bool get _pairedReady => api.configured && Couple.paired;
  int get _mySlot => _link?.isHost == true ? 0 : 1;
  /// Faces still standing before eliminations, for the candidate counts.
  int get _confirmed => _characters.length;
  String get _phase => _link?.state['phase'] as String? ?? 'setup';
  GuessWhoCharacter? get _myCharacter => _find(_myCharacterId);
  GuessWhoCharacter? _find(String? id) {
    for (final character in _characters) {
      if (character.id == id) return character;
    }
    return null;
  }

  bool get _needsPick =>
      _link == null ||
      (_link!.status == 'active' && _phase == 'setup' && _link!.privateSecret == null);

  /// Personal bookkeeping, kept on the server and shown for both sides:
  /// "the partner's board narrows" is half the tension (build spec, Board).
  /// Tap a card to cross it out, tap again to restore; it never ends a turn.
  Set<String> get _eliminated {
    if (_localEliminated != null) return _localEliminated!;
    final lists = _link?.state['eliminated'] as Map? ?? const {};
    final mine = lists['$_mySlot'] as List? ?? const [];
    return {for (final id in mine) if (id is String) id};
  }

  Set<String> get _partnerEliminated {
    final lists = _link?.state['eliminated'] as Map? ?? const {};
    final theirs = lists['${1 - _mySlot}'] as List? ?? const [];
    return {for (final id in theirs) if (id is String) id};
  }

  /// Toggles one card and sends the whole list; the server keeps last write
  /// per player, so a toggle made offline still lands on the next open.
  Future<void> _toggleEliminated(String id) async {
    final link = _link;
    if (link == null || link.status != 'active') return;
    final next = {..._eliminated};
    if (!next.remove(id)) next.add(id);
    setState(() => _localEliminated = next);
    await link.move(
      'Updated the board.',
      link.state,
      action: {'type': 'eliminate', 'eliminated': next.toList()},
      bookkeeping: true,
    );
  }

  String get _statusText {
    final link = _link;
    if (link == null) {
      return _pairedReady
          ? 'Pick a character, then invite your partner.'
          : 'Pair up and connect a server to play from two phones.';
    }
    if (link.status == 'invited') {
      return 'Your pick is sealed. Waiting for ${Couple.partnerName} to accept.';
    }
    if (link.status == 'finished') {
      if (_phase == 'reveal') {
        return link.iWon ? 'You won. Both characters are revealed.' : 'Match over. Both characters are revealed.';
      }
      return link.iWon
          ? 'You won. The match ended before both picks were revealed.'
          : 'Match over. The match ended before both picks were revealed.';
    }
    if (link.status != 'active') return 'This invite is no longer active.';
    if (_phase == 'setup') {
      return link.privateSecret == null
          ? 'Pick one character. The second pick starts the first turn.'
          : 'Your pick is sealed. Waiting for ${Couple.partnerName}.';
    }
    return link.myTurn
        ? 'Your turn. Ask about a trait, cross out faces, then Pass or guess. '
              '${Couple.partnerName} has ${_confirmed - _partnerEliminated.length} left.'
        : '${Couple.partnerName} is asking or guessing. '
              '${_confirmed - _partnerEliminated.length} still possible for them.';
  }

  Future<void> _host() async {
    if (_busy || !_pairedReady || _myCharacterId == null) return;
    setState(() => _busy = true);
    try {
      _attach(await GameLink.host(
        'guess_who',
        const {},
        secret: {'character_id': _myCharacterId},
      ));
    } on ApiException catch (e) {
      _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _lockPick() async {
    final link = _link;
    if (_busy || link == null || _myCharacterId == null) return;
    setState(() => _busy = true);
    final locked = await link.lockSecret({'character_id': _myCharacterId});
    if (mounted) {
      setState(() => _busy = false);
      if (!locked && link.error != null) _say(link.error!);
    }
  }

  Future<void> _ask() async {
    final link = _link;
    if (link == null || _busy || !link.myTurn) return;
    final question = await _questionDialog(context);
    if (!mounted || question == null) return;
    final trait = question['trait'] as String;
    final value = question['value'];
    final shown = _questionLabel(value);
    setState(() => _busy = true);
    await link.move(
      'Asked about $trait: $shown.',
      link.state,
      action: {'type': 'ask', 'trait': trait, 'value': value},
    );
    if (mounted) {
      setState(() {
        _busy = false;
        _guessId = null;
      });
    }
  }

  /// Guess Who's ask and eliminate steps stay inside the asker's turn; the
  /// turn ends on Pass or a guess.
  Future<void> _pass() async {
    final link = _link;
    if (link == null || _busy || !link.myTurn) return;
    setState(() => _busy = true);
    await link.move('Passed the turn.', link.state, action: {'type': 'pass'});
    if (mounted) {
      setState(() {
        _busy = false;
        _guessId = null;
      });
    }
  }

  Future<void> _guess() async {
    final link = _link;
    final character = _find(_guessId);
    if (link == null || character == null || _busy || !link.myTurn) return;
    if (!await _confirm(context, 'Guess ${character.name}?', 'A wrong guess ends the match.', confirmLabel: 'Guess')) return;
    if (!mounted) return;
    setState(() => _busy = true);
    await link.move(
      'Guessed ${character.name}.',
      link.state,
      action: {'type': 'guess', 'character_id': character.id},
    );
    if (mounted) setState(() => _busy = false);
  }

  void _rematch() {
    setState(() {
      _attach(null);
      _myCharacterId = null;
      _guessId = null;
    });
  }

  Future<void> _menu() async {
    final link = _link;
    final action = await _showGameMenu(context, link);
    if (!mounted || action == null) return;
    if (action == 'how') {
      await _showInfo(context, 'How to play',
          'Each of you secretly picks one character. Take turns asking whether your partner’s character has a trait, or guess the character. A correct guess wins; a wrong guess loses. The board crosses out people who do not fit your answers.');
    } else if (action == 'recent') {
      await _showRecent(context, link);
    } else if (action == 'resign' && link != null) {
      if (await _confirm(context, 'Resign match?', 'Your partner will win this game.')) {
        await link.resign();
      }
    } else if (action == 'cancel' && link != null) {
      await link.cancel();
    } else if (action == 'rematch' && link != null) {
      _rematch();
    }
  }

  @override
  Widget build(BuildContext context) {
    final link = _link;
    final canAct = link?.active == true && _phase == 'play' && link!.myTurn && !_busy;
    final isOver = link?.over ?? false;
    final eliminated = _eliminated;
    final revealed = link?.state['revealed'] as Map? ?? const {};
    final players = link?.state['players'] as List? ?? const [];
    final enemyCharacter = link != null && _phase == 'reveal' && players.length > 1
        ? _find(revealed[players[1 - _mySlot].toString()] as String?)
        : null;

    return Scaffold(
      backgroundColor: context.theme.colors.background,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _GameHeader(
                title: 'Guess Who?',
                subtitle: 'Versus. Ask well. Guess once.',
                onMenu: _menu,
              ),
              const SizedBox(height: 18),
              _StatusCard(text: _statusText, error: link?.error ?? _loadError),
              if (_loading) ...[
                const SizedBox(height: 36),
                const Center(child: CircularProgressIndicator()),
              ] else if (_characters.isEmpty) ...[
                const SizedBox(height: 24),
                Text(
                  _loadError ?? 'Connect a server and pair up to load the character board.',
                  textAlign: TextAlign.center,
                  style: Nest.ui(15, 21, FontWeight.w500, color: context.theme.colors.mutedForeground),
                ),
              ] else ...[
                if (_needsPick) ...[
                  const SizedBox(height: 16),
                  Text(
                    _link == null ? 'Choose your person' : 'Pick one person and lock it in',
                    style: Nest.display(22, 26, FontWeight.w700, color: context.theme.colors.foreground),
                  ),
                ] else if (_phase == 'play' || isOver) ...[
                  const SizedBox(height: 16),
                  if (_myCharacter != null)
                    Row(
                      children: [
                        _Portrait(character: _myCharacter!, size: 52),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Your secret person',
                            style: Nest.ui(15, 20, FontWeight.w600, color: context.theme.colors.mutedForeground),
                          ),
                        ),
                        if (_guessId != null)
                          Text(
                            _find(_guessId)?.name ?? '',
                            style: Nest.ui(14, 18, FontWeight.w700, color: context.theme.colors.foreground),
                          ),
                      ],
                    ),
                  if (isOver && enemyCharacter != null) ...[
                    const SizedBox(height: 14),
                    _RevealPair(mine: _myCharacter, theirs: enemyCharacter),
                  ],
                  const SizedBox(height: 14),
                  if (canAct)
                    Row(
                      children: [
                        Expanded(child: _ActionButton(label: 'Ask a trait', onTap: _ask, busy: _busy)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _ActionButton(
                            label: _guessing ? 'Cancel guess' : 'Guess',
                            onTap: () => setState(() {
                              _guessing = !_guessing;
                              _guessId = null;
                            }),
                            busy: _busy,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: _ActionButton(label: 'Pass', onTap: _pass, busy: _busy)),
                      ],
                    ),
                  if (canAct && _guessing) ...[
                    const SizedBox(height: 8),
                    _ActionButton(
                      label: _guessId == null
                          ? 'Tap a face to guess'
                          : 'Guess ${_find(_guessId)?.name ?? ''}',
                      onTap: _guessId == null ? null : _guess,
                      busy: _busy,
                    ),
                  ],
                  if (canAct) const SizedBox(height: 10),
                ],
                _CharacterGrid(
                  characters: _characters,
                  eliminated: _phase == 'play' ? eliminated : const {},
                  selectedId: _phase == 'setup' ? _myCharacterId : _guessId,
                  showPick: _phase == 'setup',
                  enabled: _needsPick || canAct,
                  onTap: (character) {
                    if (_needsPick) {
                      setState(() => _myCharacterId = character.id);
                    } else if (_guessing) {
                      setState(() => _guessId = character.id);
                    } else {
                      // Not guessing: a tap is bookkeeping and comes back on
                      // the next tap, never a turn.
                      unawaited(_toggleEliminated(character.id));
                    }
                  },
                ),
                if (_needsPick) ...[
                  const SizedBox(height: 16),
                  _ActionButton(
                    label: _link == null ? 'Invite partner' : 'Lock character',
                    onTap: !_pairedReady || _myCharacterId == null || _busy
                        ? null
                        : _link == null ? _host : _lockPick,
                    busy: _busy,
                  ),
                ],
                if (isOver) ...[
                  const SizedBox(height: 16),
                  _ActionButton(label: 'Set up rematch', onTap: _busy ? null : _rematch, busy: _busy),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _GameHeader extends StatelessWidget {
  const _GameHeader({required this.title, required this.subtitle, required this.onMenu});
  final String title;
  final String subtitle;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Semantics(
              button: true,
              label: 'Back to Games',
              child: GestureDetector(
                onTap: () => Navigator.of(context).maybePop(),
                child: Row(
                  children: [
                    Icon(Icons.chevron_left, size: 20, color: colors.mutedForeground),
                    Text('Games', style: Nest.ui(16, 20, FontWeight.w700, color: colors.mutedForeground)),
                  ],
                ),
              ),
            ),
            const Spacer(),
            Semantics(
              button: true,
              label: 'Game menu',
              child: GestureDetector(
                onTap: onMenu,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: colors.background,
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: colors.border),
                  ),
                  child: Icon(Icons.more_horiz, size: 22, color: colors.foreground),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(title, style: Nest.display(32, 36, FontWeight.w800, color: colors.foreground)),
        const SizedBox(height: 2),
        Text(subtitle, style: Nest.ui(15, 20, FontWeight.w500, color: colors.mutedForeground)),
      ],
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.text, this.error});
  final String text;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      decoration: BoxDecoration(color: colors.muted, borderRadius: BorderRadius.circular(22)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: Nest.ui(15, 20, FontWeight.w600, color: colors.foreground)),
          if (error != null) ...[
            const SizedBox(height: 4),
            Text(error!, style: Nest.ui(13, 17, FontWeight.w600, color: Nest.red)),
          ],
        ],
      ),
    );
  }
}

class _FleetControls extends StatelessWidget {
  const _FleetControls({required this.nextShip, required this.vertical, required this.onRotate});
  final String nextShip;
  final bool vertical;
  final VoidCallback onRotate;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Row(
      children: [
        Expanded(child: Text(nextShip, style: Nest.ui(15, 19, FontWeight.w700, color: colors.foreground))),
        _ModeButton(label: vertical ? 'Vertical' : 'Horizontal', selected: false, onTap: onRotate),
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
            color: placed.contains(ship.id) ? Nest.partnerA(context).withValues(alpha: 0.12) : context.theme.colors.muted,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            '${ship.name} ${ship.length}',
            style: Nest.ui(12, 15, FontWeight.w600, color: placed.contains(ship.id) ? Nest.partnerAText(context) : context.theme.colors.mutedForeground),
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
    cellBuilder: (cell) => cells.contains(cell) ? const Icon(Icons.directions_boat, size: 12) : const SizedBox.shrink(),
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
        decoration: BoxDecoration(color: colors.muted, borderRadius: BorderRadius.circular(24)),
        child: GridView.builder(
          physics: const NeverScrollableScrollPhysics(),
          itemCount: 121,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 11),
          itemBuilder: (context, index) {
            final row = index ~/ 11;
            final col = index % 11;
            if (row == 0 && col == 0) return const SizedBox.shrink();
            if (row == 0) {
              return Center(child: Text(String.fromCharCode(64 + col), style: Nest.ui(10, 12, FontWeight.w700, color: colors.mutedForeground)));
            }
            if (col == 0) {
              return Center(child: Text('$row', style: Nest.ui(10, 12, FontWeight.w700, color: colors.mutedForeground)));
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
                child: FittedBox(fit: BoxFit.scaleDown, child: cellBuilder(cell)),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ModeButton extends StatelessWidget {
  const _ModeButton({required this.label, required this.selected, required this.onTap});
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
          child: Text(label, style: Nest.ui(14, 18, FontWeight.w700, color: selected ? colors.background : colors.foreground)),
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.label, required this.onTap, this.busy = false});
  final String label;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 50),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          decoration: BoxDecoration(
            color: onTap == null ? colors.muted : colors.foreground,
            borderRadius: BorderRadius.circular(999),
          ),
          alignment: Alignment.center,
          child: busy
              ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: colors.background))
              : Text(label, style: Nest.ui(15, 19, FontWeight.w700, color: onTap == null ? colors.mutedForeground : colors.background)),
        ),
      ),
    );
  }
}

class _CharacterGrid extends StatelessWidget {
  const _CharacterGrid({
    required this.characters,
    required this.eliminated,
    required this.selectedId,
    required this.showPick,
    required this.enabled,
    required this.onTap,
  });
  final List<GuessWhoCharacter> characters;
  final Set<String> eliminated;
  final String? selectedId;
  final bool showPick;
  final bool enabled;
  final ValueChanged<GuessWhoCharacter> onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: characters.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 9,
        crossAxisSpacing: 9,
        childAspectRatio: 0.82,
      ),
      itemBuilder: (context, index) {
        final character = characters[index];
        final crossed = eliminated.contains(character.id);
        final selected = selectedId == character.id;
        return Semantics(
          button: enabled && (!crossed || showPick),
          label: '${character.name}${crossed ? ', eliminated' : ''}',
          child: GestureDetector(
            onTap: enabled && (!crossed || showPick) ? () => onTap(character) : null,
            child: Opacity(
              opacity: crossed ? 0.38 : 1,
              child: Container(
                padding: const EdgeInsets.fromLTRB(6, 8, 6, 6),
                decoration: BoxDecoration(
                  color: colors.muted,
                  borderRadius: BorderRadius.circular(18),
                  border: selected ? Border.all(color: Nest.partnerA(context), width: 2) : null,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Expanded(child: FittedBox(fit: BoxFit.contain, child: _Portrait(character: character, size: 68))),
                    const SizedBox(height: 4),
                    Text(character.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Nest.ui(12, 15, FontWeight.w700, color: colors.foreground)),
                    if (crossed) const Icon(Icons.close, size: 13, color: Nest.red),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RevealPair extends StatelessWidget {
  const _RevealPair({required this.mine, required this.theirs});
  final GuessWhoCharacter? mine;
  final GuessWhoCharacter theirs;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Row(
      children: [
        if (mine != null)
          Expanded(child: _RevealCard(label: 'Your person', character: mine!)),
        if (mine != null) const SizedBox(width: 8),
        Expanded(child: _RevealCard(label: 'Their person', character: theirs)),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: colors.muted, borderRadius: BorderRadius.circular(18)),
            child: Text('Both picks are now public.', textAlign: TextAlign.center, style: Nest.ui(12, 16, FontWeight.w600, color: colors.mutedForeground)),
          ),
        ),
      ],
    );
  }
}

class _RevealCard extends StatelessWidget {
  const _RevealCard({required this.label, required this.character});
  final String label;
  final GuessWhoCharacter character;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(color: colors.muted, borderRadius: BorderRadius.circular(18)),
      child: Column(
        children: [
          Text(label, style: Nest.ui(11, 14, FontWeight.w700, color: colors.mutedForeground)),
          const SizedBox(height: 4),
          _Portrait(character: character, size: 54),
          Text(character.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Nest.ui(12, 15, FontWeight.w700, color: colors.foreground)),
        ],
      ),
    );
  }
}

class _Portrait extends StatelessWidget {
  const _Portrait({required this.character, required this.size});
  final GuessWhoCharacter character;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _PortraitPainter(character),
  );
}

class _PortraitPainter extends CustomPainter {
  const _PortraitPainter(this.character);
  final GuessWhoCharacter character;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    final scale = size.shortestSide / 100;
    canvas.scale(scale);
    final ink = Paint()..style = PaintingStyle.fill;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    final skin = _skin(character.skin);
    final hair = _hair(character.hairColour);
    canvas.drawRRect(RRect.fromLTRBR(0, 0, 100, 100, const Radius.circular(22)), ink..color = const Color(0xFFEDEDEF));
    ink.color = skin;
    canvas.drawRRect(RRect.fromLTRBXY(43, 73, 57, 94, 5, 5), ink);
    if (character.hair != 'bald') {
      ink.color = hair;
      if (character.hair == 'long') {
        canvas.drawRRect(RRect.fromLTRBXY(14, 24, 86, 92, 26, 26), ink);
      } else if (character.hair == 'bun') {
        canvas.drawCircle(const Offset(50, 18), 13, ink);
        canvas.drawRRect(RRect.fromLTRBXY(18, 25, 82, 72, 25, 25), ink);
      } else if (character.hair == 'curly') {
        for (final x in [25.0, 38, 50, 62, 75]) {
          canvas.drawCircle(Offset(x, 28 + (x == 50 ? -4 : 0)), 11, ink);
        }
      } else {
        canvas.drawRRect(RRect.fromLTRBXY(19, 22, 81, 54, 25, 25), ink);
      }
    }
    ink.color = skin;
    canvas.drawOval(const Rect.fromLTRB(23, 28, 77, 86), ink);
    if (character.hair == 'long') {
      ink.color = hair;
      canvas.drawRRect(RRect.fromLTRBXY(17, 40, 28, 86, 7, 7), ink);
      canvas.drawRRect(RRect.fromLTRBXY(72, 40, 83, 86, 7, 7), ink);
    }
    ink.color = _eye(character.eyes);
    canvas.drawCircle(const Offset(39, 56), 3, ink);
    canvas.drawCircle(const Offset(61, 56), 3, ink);
    stroke.color = hair.withValues(alpha: 0.8);
    canvas.drawLine(const Offset(34, 49), const Offset(43, 48), stroke);
    canvas.drawLine(const Offset(57, 48), const Offset(66, 49), stroke);
    stroke.color = const Color(0xFF513B35);
    canvas.drawLine(const Offset(49, 59), const Offset(47, 66), stroke);
    canvas.drawLine(const Offset(44, 73), const Offset(56, 73), stroke);
    if (character.facialHair == 'moustache') {
      ink.color = hair;
      canvas.drawOval(const Rect.fromLTRB(39, 67, 50, 72), ink);
      canvas.drawOval(const Rect.fromLTRB(50, 67, 61, 72), ink);
    } else if (character.facialHair == 'beard') {
      ink.color = hair;
      final beard = Path()
        ..moveTo(27, 62)
        ..quadraticBezierTo(29, 88, 50, 91)
        ..quadraticBezierTo(71, 88, 73, 62)
        ..quadraticBezierTo(67, 79, 50, 78)
        ..quadraticBezierTo(33, 79, 27, 62)
        ..close();
      canvas.drawPath(beard, ink);
    }
    if (character.glasses) {
      stroke.color = const Color(0xFF25252A);
      canvas.drawRRect(RRect.fromLTRBXY(29, 50, 46, 63, 4, 4), stroke);
      canvas.drawRRect(RRect.fromLTRBXY(54, 50, 71, 63, 4, 4), stroke);
      canvas.drawLine(const Offset(46, 56), const Offset(54, 56), stroke);
    }
    if (character.earrings) {
      ink.color = const Color(0xFFD2A946);
      canvas.drawCircle(const Offset(24, 69), 2.5, ink);
      canvas.drawCircle(const Offset(76, 69), 2.5, ink);
    }
    if (character.headwear) {
      ink.color = const Color(0xFF2F55F5);
      canvas.drawRRect(RRect.fromLTRBXY(27, 16, 73, 31, 8, 8), ink);
      canvas.drawRRect(RRect.fromLTRBXY(20, 28, 80, 33, 3, 3), ink);
    }
    canvas.restore();
  }

  Color _skin(String value) => switch (value) {
    'light' => const Color(0xFFF2D0B4),
    'medium' => const Color(0xFFD9A27D),
    'dark' => const Color(0xFF9C6248),
    _ => const Color(0xFF633D33),
  };

  Color _hair(String value) => switch (value) {
    'brown' => const Color(0xFF75482F),
    'blond' => const Color(0xFFD9B75F),
    'grey' => const Color(0xFF8D8D91),
    'red' => const Color(0xFF9D4F35),
    _ => const Color(0xFF232327),
  };

  Color _eye(String value) => switch (value) {
    'blue' => const Color(0xFF4A81A5),
    'green' => const Color(0xFF507C54),
    'brown' => const Color(0xFF6A4633),
    _ => const Color(0xFF242428),
  };

  @override
  bool shouldRepaint(covariant _PortraitPainter oldDelegate) =>
      oldDelegate.character.id != character.id;
}

Future<String?> _showGameMenu(BuildContext context, GameLink? link) =>
    showDialog<String>(
      context: context,
      builder: (context) => Dialog(
        alignment: Alignment.topRight,
        insetPadding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
        backgroundColor: Nest.n900,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: SizedBox(
          width: 260,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _menuItem(context, Icons.help_outline, 'How to play', 'how'),
              _menuItem(context, Icons.history, 'Recent turns', 'recent'),
              if (link?.invited == true)
                _menuItem(context, Icons.close, 'Cancel invite', 'cancel', color: Nest.redDark),
              if (link?.active == true)
                _menuItem(context, Icons.flag_outlined, 'Resign match', 'resign', color: Nest.redDark),
              if (link?.over == true)
                _menuItem(context, Icons.refresh, 'Set up rematch', 'rematch'),
            ],
          ),
        ),
      ),
    );

Widget _menuItem(BuildContext context, IconData icon, String label, String action, {Color color = Nest.n0}) =>
    GestureDetector(
      onTap: () => Navigator.of(context).pop(action),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Row(
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: 14),
            Text(label, style: Nest.ui(15, 20, FontWeight.w600, color: color)),
          ],
        ),
      ),
    );

Future<void> _showInfo(BuildContext context, String title, String body) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title, style: Nest.display(22, 26, FontWeight.w700)),
        content: Text(body, style: Nest.ui(15, 21, FontWeight.w500)),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))],
      ),
    );

Future<void> _showRecent(BuildContext context, GameLink? link) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Recent turns', style: Nest.display(22, 26, FontWeight.w700)),
        content: link == null || link.recent.isEmpty
            ? Text('No turns yet.', style: Nest.ui(15, 21, FontWeight.w500))
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [for (final line in link.recent.reversed.take(8)) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text(line, style: Nest.ui(14, 19, FontWeight.w500)))],
              ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))],
      ),
    );

Future<bool> _confirm(
  BuildContext context,
  String title,
  String body, {
  String confirmLabel = 'Resign',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title, style: Nest.display(22, 26, FontWeight.w700)),
        content: Text(body, style: Nest.ui(15, 21, FontWeight.w500)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep playing')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(confirmLabel)),
        ],
      ),
    ) ?? false;

Future<Map<String, dynamic>?> _questionDialog(BuildContext context) async {
  var trait = _GuessWhoState._questions.keys.first;
  Object value = _GuessWhoState._questions[trait]!.first;
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final options = _GuessWhoState._questions[trait]!;
        if (!options.contains(value)) value = options.first;
        return AlertDialog(
          title: Text('Ask about a trait', style: Nest.display(22, 26, FontWeight.w700)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButton<String>(
                isExpanded: true,
                value: trait,
                items: [for (final key in _GuessWhoState._questions.keys) DropdownMenuItem(value: key, child: Text(_traitLabel(key)))],
                onChanged: (next) => update(() {
                  trait = next!;
                  value = _GuessWhoState._questions[trait]!.first;
                }),
              ),
              DropdownButton<Object>(
                isExpanded: true,
                value: value,
                items: [for (final option in options) DropdownMenuItem(value: option, child: Text(_questionLabel(option)))],
                onChanged: (next) => update(() => value = next!),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(context, {'trait': trait, 'value': value}), child: const Text('Ask')),
          ],
        );
      },
    ),
  );
}

String _traitLabel(String trait) => switch (trait) {
  'hair_colour' => 'Hair colour',
  'facial_hair' => 'Facial hair',
  'glasses' => 'Glasses',
  'headwear' => 'Headwear',
  'earrings' => 'Earrings',
  _ => trait[0].toUpperCase() + trait.substring(1),
};

String _questionLabel(Object value) => value is bool ? (value ? 'Yes' : 'No') : value.toString();
