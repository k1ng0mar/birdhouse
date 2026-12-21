import 'dart:math' as math;

/// Shikaku logic, pure Dart so it can be checked outside the app.
/// A puzzle is a rectangle partition of a board. Each rectangle carries one
/// numbered clue equal to its area. The player redraws rectangles around the
/// clues so the board is covered exactly.
/// Boards are width by height, not necessarily square (5x6, 7x8, 8x9).

class ShikakuRect {
  final int x;
  final int y;
  final int w;
  final int h;
  const ShikakuRect(this.x, this.y, this.w, this.h);

  int get area => w * h;
  bool containsCell(int cx, int cy) =>
      cx >= x && cx < x + w && cy >= y && cy < y + h;
  bool overlaps(ShikakuRect other) =>
      x < other.x + other.w &&
      other.x < x + w &&
      y < other.y + other.h &&
      other.y < y + h;

  @override
  bool operator ==(Object other) =>
      other is ShikakuRect &&
      x == other.x &&
      y == other.y &&
      w == other.w &&
      h == other.h;

  @override
  int get hashCode => Object.hash(x, y, w, h);

  @override
  String toString() => 'Rect($x,$y ${w}x$h)';
}

class ShikakuClue {
  final int x;
  final int y;
  final int area;
  const ShikakuClue(this.x, this.y, this.area);
}

class ShikakuPuzzle {
  final int width;
  final int height;
  final List<ShikakuClue> clues;
  final List<ShikakuRect> solution;
  const ShikakuPuzzle(this.width, this.height, this.clues, this.solution);
}

/// Generate by partition first: recursively guillotine-split the board
/// into rectangles, then drop one clue per rectangle with its area.
/// Solvable by construction, the partition itself is a solution.
/// shortcut: solution may not be unique, any exact cover where each
/// rectangle holds one clue of matching area wins, which is the rule
/// players expect anyway.
ShikakuPuzzle generateShikaku(
  int width,
  int height,
  int maxArea,
  int averageArea,
  math.Random random,
) {
  final rects = <ShikakuRect>[ShikakuRect(0, 0, width, height)];
  final target = math.max(4, (width * height) ~/ averageArea);

  bool splittable(ShikakuRect r) =>
      (r.w >= 2 && r.h >= 2) || r.w >= 4 || r.h >= 4;

  while (rects.length < target || rects.any((r) => r.area > maxArea)) {
    final candidates = [
      for (final r in rects)
        if (splittable(r) && (r.area > maxArea || rects.length < target)) r,
    ];
    if (candidates.isEmpty) break;
    // Prefer splitting the biggest rectangles so none dominates.
    candidates.sort((a, b) => b.area.compareTo(a.area));
    final pick = candidates[random.nextInt(math.min(3, candidates.length))];
    final split = _split(pick, random);
    if (split == null) break;
    rects
      ..remove(pick)
      ..addAll(split);
  }

  final clues = [
    for (final r in rects)
      ShikakuClue(r.x + random.nextInt(r.w), r.y + random.nextInt(r.h), r.area),
  ];
  return ShikakuPuzzle(width, height, clues, rects);
}

List<ShikakuRect>? _split(ShikakuRect r, math.Random random) {
  // Every cut that leaves both sides at least 2 cells.
  final cuts = <(bool, int)>[]; // (vertical, offset)
  for (var i = 1; i < r.w; i++) {
    if (i * r.h >= 2 && (r.w - i) * r.h >= 2) cuts.add((true, i));
  }
  for (var i = 1; i < r.h; i++) {
    if (r.w * i >= 2 && r.w * (r.h - i) >= 2) cuts.add((false, i));
  }
  if (cuts.isEmpty) return null;
  // Bias toward cutting the longer side, keeps rectangles squarish.
  final preferred = cuts.where((c) => c.$1 == (r.w >= r.h)).toList();
  final pool = preferred.isNotEmpty && random.nextDouble() < 0.75
      ? preferred
      : cuts;
  final (vertical, at) = pool[random.nextInt(pool.length)];
  return vertical
      ? [
          ShikakuRect(r.x, r.y, at, r.h),
          ShikakuRect(r.x + at, r.y, r.w - at, r.h),
        ]
      : [
          ShikakuRect(r.x, r.y, r.w, at),
          ShikakuRect(r.x, r.y + at, r.w, r.h - at),
        ];
}

/// Clues inside a candidate rectangle.
List<ShikakuClue> cluesIn(ShikakuRect rect, List<ShikakuClue> clues) =>
    clues.where((c) => rect.containsCell(c.x, c.y)).toList();

/// A placement is legal when it holds exactly one clue and its area
/// matches that clue. Overlap with placed rectangles is checked by
/// the caller against its own list.
bool isLegalPlacement(ShikakuRect rect, List<ShikakuClue> clues) {
  final inside = cluesIn(rect, clues);
  return inside.length == 1 && inside.single.area == rect.area;
}

/// Win: placed rectangles cover the board exactly, each legal.
bool isShikakuSolved(
  List<ShikakuRect> placed,
  List<ShikakuClue> clues,
  int width,
  int height,
) {
  if (placed.length != clues.length) return false;
  final cover = List.filled(width * height, 0);
  for (final r in placed) {
    if (!isLegalPlacement(r, clues)) return false;
    for (var y = r.y; y < r.y + r.h; y++) {
      for (var x = r.x; x < r.x + r.w; x++) {
        if (x < 0 || y < 0 || x >= width || y >= height) return false;
        cover[y * width + x]++;
      }
    }
  }
  return cover.every((c) => c == 1);
}

/// One solution rectangle the player has not placed yet, for hints.
/// One that fits around what is already placed comes first: the players
/// may have drawn a different but legal rectangle for a clue, and an
/// outline on top of it would only be a hint they cannot follow. When
/// every unplaced one is blocked, the first is returned anyway, so the
/// overlap points at the rectangle to lift.
ShikakuRect? shikakuHint(ShikakuPuzzle puzzle, List<ShikakuRect> placed) {
  ShikakuRect? blocked;
  for (final r in puzzle.solution) {
    if (placed.contains(r)) continue;
    if (!placed.any(r.overlaps)) return r;
    blocked ??= r;
  }
  return blocked;
}
