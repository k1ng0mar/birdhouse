/// Battleship's rules on this phone: the five ship classes, where a ship may
/// sit, a random fleet, and reading fleets and shots from the server. The
/// server referees every shot (server/src/sealed_games.rs); this file only
/// decides what the board can show and what a placement may send.
library;

import 'dart:math' as math;

/// The ship classes, which decide how a hull is drawn.
enum ShipClass { carrier, battleship, cruiser, submarine, patrolBoat }

class ShipSpec {
  const ShipSpec(this.id, this.name, this.length, this.cls);

  /// The id the server's fleet check names (normalise_fleet).
  final String id;
  final String name;
  final int length;
  final ShipClass cls;
}

/// Longest first, the order the server lists them and the dock shows them.
const fleetSpecs = [
  ShipSpec('carrier', 'Carrier', 5, ShipClass.carrier),
  ShipSpec('battleship', 'Battleship', 4, ShipClass.battleship),
  ShipSpec('cruiser', 'Cruiser', 3, ShipClass.cruiser),
  ShipSpec('submarine', 'Submarine', 3, ShipClass.submarine),
  ShipSpec('patrol_boat', 'Patrol boat', 2, ShipClass.patrolBoat),
];

ShipSpec? specById(String id) {
  for (final spec in fleetSpecs) {
    if (spec.id == id) return spec;
  }
  return null;
}

/// The server names a sunk ship by its display name in the turn log.
ShipSpec? specByName(String name) {
  for (final spec in fleetSpecs) {
    if (spec.name == name) return spec;
  }
  return null;
}

const gridSize = 10;

/// "C7": the column letter, then the row number, as the server writes it.
String coordinate(int cell) =>
    '${String.fromCharCode(65 + cell % gridSize)}${cell ~/ gridSize + 1}';

/// Where one ship sits: its top-left cell and which way it runs.
class Placement {
  const Placement(this.origin, this.vertical);
  final int origin;
  final bool vertical;

  /// The cells it covers, or null when it would run off the grid.
  List<int>? cells(int length) {
    if (origin < 0 || origin >= gridSize * gridSize) return null;
    final row = origin ~/ gridSize;
    final col = origin % gridSize;
    if (vertical ? row + length > gridSize : col + length > gridSize) {
      return null;
    }
    return [
      for (var i = 0; i < length; i++)
        vertical ? origin + i * gridSize : origin + i,
    ];
  }

  @override
  bool operator ==(Object other) =>
      other is Placement &&
      other.origin == origin &&
      other.vertical == vertical;

  @override
  int get hashCode => Object.hash(origin, vertical);
}

typedef Fleet = Map<String, Placement>;

Set<int> fleetCells(Fleet fleet, {String? except}) => {
  for (final entry in fleet.entries)
    if (entry.key != except)
      ...?entry.value.cells(specById(entry.key)?.length ?? 0),
};

/// Whether [spec] can sit at [at] with the rest of [fleet] where it is.
/// Ships may touch, as the server allows, but never share a square.
bool fits(Fleet fleet, ShipSpec spec, Placement at) {
  final cells = at.cells(spec.length);
  if (cells == null) return false;
  final taken = fleetCells(fleet, except: spec.id);
  return !cells.any(taken.contains);
}

/// A turned ship pivots on its first square; when that runs it off the grid
/// or into another ship, the nearest spot along the new line is used, so a
/// tap near the edge still turns it.
Placement? rotated(Fleet fleet, ShipSpec spec) {
  final now = fleet[spec.id];
  if (now == null) return null;
  final vertical = !now.vertical;
  final row = now.origin ~/ gridSize;
  final col = now.origin % gridSize;
  for (var back = 0; back < spec.length; back++) {
    final r = vertical ? row - back : row;
    final c = vertical ? col : col - back;
    if (r < 0 || c < 0) break;
    final at = Placement(r * gridSize + c, vertical);
    if (fits(fleet, spec, at)) return at;
  }
  return null;
}

/// A random legal fleet. It first tries to keep a square of water between
/// ships, the way most people lay a fleet out, and lets them touch only if
/// that keeps failing.
Fleet randomFleet(math.Random rng) {
  for (var attempt = 0; attempt < 200; attempt++) {
    final spaced = attempt < 150;
    final fleet = <String, Placement>{};
    var ok = true;
    for (final spec in fleetSpecs) {
      Placement? found;
      for (var tries = 0; tries < 100 && found == null; tries++) {
        final at = Placement(rng.nextInt(100), rng.nextBool());
        final cells = at.cells(spec.length);
        if (cells == null) continue;
        final taken = fleetCells(fleet);
        final blocked = spaced ? _withHalo(taken) : taken;
        if (!cells.any(blocked.contains)) found = at;
      }
      if (found == null) {
        ok = false;
        break;
      }
      fleet[spec.id] = found;
    }
    if (ok) return fleet;
  }
  // Unreachable in practice: a 10 by 10 grid always holds five ships.
  return {
    for (var i = 0; i < fleetSpecs.length; i++)
      fleetSpecs[i].id: Placement(i * 2 * gridSize, false),
  };
}

Set<int> _withHalo(Set<int> cells) => {
  for (final cell in cells)
    for (var dr = -1; dr <= 1; dr++)
      for (var dc = -1; dc <= 1; dc++)
        if (cell ~/ gridSize + dr >= 0 &&
            cell ~/ gridSize + dr < gridSize &&
            cell % gridSize + dc >= 0 &&
            cell % gridSize + dc < gridSize)
          cell + dr * gridSize + dc,
};

/// The secret the server checks: every ship with its cells.
Map<String, dynamic> fleetSecret(Fleet fleet) => {
  'ships': [
    for (final spec in fleetSpecs)
      if (fleet[spec.id] case final at?)
        {'id': spec.id, 'cells': at.cells(spec.length)},
  ],
};

/// Reads a ships list (my secret, or a revealed fleet) as placements. It
/// comes off the network, so a ship that is not a straight line of the
/// right length inside the grid is dropped rather than trusted.
Fleet parseFleet(Object? raw) {
  final fleet = <String, Placement>{};
  if (raw is! List) return fleet;
  for (final item in raw) {
    if (item is! Map) continue;
    final id = item['id'];
    final rawCells = item['cells'];
    if (id is! String || rawCells is! List) continue;
    final spec = specById(id);
    if (spec == null || rawCells.length != spec.length) continue;
    final cells = [
      for (final c in rawCells)
        if (c is int && c >= 0 && c < gridSize * gridSize) c,
    ]..sort();
    if (cells.length != spec.length) continue;
    final vertical = spec.length > 1 && cells[1] - cells[0] == gridSize;
    final at = Placement(cells.first, vertical);
    final expected = at.cells(spec.length);
    if (expected == null) continue;
    var same = true;
    for (var i = 0; i < cells.length; i++) {
      if (cells[i] != expected[i]) same = false;
    }
    if (same) fleet[id] = at;
  }
  return fleet;
}

class Shot {
  const Shot(this.by, this.cell, this.hit);

  /// The seat that fired: 0 is the host.
  final int by;
  final int cell;
  final bool hit;

  String get key => '$by:$cell';
}

/// The public shot list, bounds-checked.
List<Shot> parseShots(Object? raw) => [
  if (raw is List)
    for (final item in raw)
      if (item is Map &&
          item['by'] is int &&
          item['cell'] is int &&
          (item['cell'] as int) >= 0 &&
          (item['cell'] as int) < gridSize * gridSize)
        Shot(item['by'] as int, item['cell'] as int, item['hit'] == true),
];

/// The ships in [fleet] whose every square is in [hits].
Set<String> sunkShips(Fleet fleet, Set<int> hits) => {
  for (final entry in fleet.entries)
    if (entry.value.cells(specById(entry.key)?.length ?? 0) case final cells?)
      if (cells.every(hits.contains)) entry.key,
};

/// Where the enemy's sunk ships must lie, from what the shooter knows: the
/// ship each sinking shot named, where that shot landed, and every hit.
/// A ship is placed only when every consistent layout agrees on it;
/// otherwise the board shows its hits without guessing a hull.
Fleet inferSunk(Map<String, int> sunkAt, Set<int> hits) {
  final ids = [
    for (final spec in fleetSpecs)
      if (sunkAt.containsKey(spec.id)) spec.id,
  ];
  final options = <String, List<Placement>>{};
  for (final id in ids) {
    final spec = specById(id)!;
    final at = sunkAt[id]!;
    options[id] = [
      for (final vertical in const [false, true])
        for (var back = 0; back < spec.length; back++)
          if (_line(at, back, vertical) case final origin?)
            if (Placement(origin, vertical).cells(spec.length)
                case final cells?)
              if (cells.contains(at) && cells.every(hits.contains))
                Placement(origin, vertical),
    ];
  }
  final seen = <String, Set<Placement>>{for (final id in ids) id: {}};
  var budget = 5000;
  void search(int index, Set<int> used, Map<String, Placement> chosen) {
    if (budget-- <= 0) return;
    if (index == ids.length) {
      for (final entry in chosen.entries) {
        seen[entry.key]!.add(entry.value);
      }
      return;
    }
    final id = ids[index];
    final length = specById(id)!.length;
    for (final option in options[id]!) {
      final cells = option.cells(length)!;
      if (cells.any(used.contains)) continue;
      chosen[id] = option;
      search(index + 1, {...used, ...cells}, chosen);
      chosen.remove(id);
    }
  }

  search(0, {}, {});
  if (budget <= 0) return {};
  return {
    for (final entry in seen.entries)
      if (entry.value.length == 1) entry.key: entry.value.first,
  };
}

/// The origin [back] squares before [cell] along a row or column, or null
/// when that steps off the grid.
int? _line(int cell, int back, bool vertical) {
  final row = cell ~/ gridSize - (vertical ? back : 0);
  final col = cell % gridSize - (vertical ? 0 : back);
  if (row < 0 || col < 0) return null;
  return row * gridSize + col;
}
