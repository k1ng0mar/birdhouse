/// Guess Who's board pieces: the flip-down tile, the grid that sizes itself
/// to fit the screen, the small tray that shows how the partner's board
/// stands, and the bottom sheet the question list and confirmations use.
library;

import 'dart:math' as math;

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../../api_client.dart';
import '../../theme.dart';
import 'face.dart';

/// Height over width of a tile: a portrait card with a name plate.
const double gwTileAspect = 1.3;

/// One character tile. [down] folds it over with a flip (the real board's
/// flap) and shows the back, which still names the face so a tap can lift
/// it again. [ring] marks a chosen face in the colour of whoever chose it.
class GwTile extends StatelessWidget {
  const GwTile({
    super.key,
    required this.character,
    this.down = false,
    this.ring,
    this.faded = false,
    this.onTap,
    this.nameSize = 11,
  });

  final GuessWhoCharacter character;
  final bool down;
  final Color? ring;

  /// Greyed while the board is waiting and taps do nothing.
  final bool faded;
  final VoidCallback? onTap;
  final double nameSize;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      selected: ring != null,
      label: '${character.name}${down ? ', flipped down' : ''}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: down ? 1 : 0),
          duration: const Duration(milliseconds: 420),
          curve: Curves.easeInOutCubic,
          builder: (context, t, _) {
            final angle = t * math.pi;
            final back = angle > math.pi / 2;
            return Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..setEntry(3, 2, 0.0022)
                ..rotateX(-angle),
              child: back
                  ? Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.rotationX(math.pi),
                      child: _Back(name: character.name, nameSize: nameSize),
                    )
                  : _Front(
                      character: character,
                      ring: ring,
                      faded: faded,
                      nameSize: nameSize,
                    ),
            );
          },
        ),
      ),
    );
  }
}

class _Front extends StatelessWidget {
  const _Front({
    required this.character,
    required this.ring,
    required this.faded,
    required this.nameSize,
  });
  final GuessWhoCharacter character;
  final Color? ring;
  final bool faded;
  final double nameSize;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final radius = BorderRadius.circular(nameSize * 0.9);
    final width = ring != null ? 2.5 : 1.0;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: faded ? 0.55 : 1,
      child: Container(
        decoration: BoxDecoration(
          color: colors.background,
          borderRadius: radius,
          border: Border.all(color: ring ?? colors.border, width: width),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(
            math.max(0, nameSize * 0.9 - width),
          ),
          child: Column(
            children: [
              Expanded(
                child: ColoredBox(
                  color: gwFaceBackdrop,
                  child: GwFace(character: character),
                ),
              ),
              Padding(
                padding: EdgeInsets.symmetric(
                  vertical: nameSize * 0.28,
                  horizontal: 2,
                ),
                child: Text(
                  character.name,
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  softWrap: false,
                  textAlign: TextAlign.center,
                  style: Nest.ui(
                    nameSize,
                    nameSize * 1.25,
                    FontWeight.w700,
                    color: colors.foreground,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The back of a flipped tile: dark, like the plastic flap, with the name
/// small and quiet so the face can be found and lifted again.
class _Back extends StatelessWidget {
  const _Back({required this.name, required this.nameSize});
  final String name;
  final double nameSize;

  @override
  Widget build(BuildContext context) {
    final dark = context.theme.colors.brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: dark ? Nest.n700 : Nest.n800,
        borderRadius: BorderRadius.circular(nameSize * 0.9),
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: nameSize * 2.2,
            height: nameSize * 0.35,
            decoration: BoxDecoration(
              color: dark ? Nest.n600 : Nest.n700,
              borderRadius: BorderRadius.circular(nameSize),
            ),
          ),
          SizedBox(height: nameSize * 0.6),
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.fade,
            softWrap: false,
            style: Nest.ui(
              nameSize * 0.95,
              nameSize * 1.2,
              FontWeight.w600,
              color: dark ? Nest.n400 : Nest.n500,
            ),
          ),
        ],
      ),
    );
  }
}

/// The whole board: five faces across, sized so all of them fit the space
/// given (six rows for the thirty characters), scrolling only on a screen
/// too short to show them at a readable size.
class GwBoard extends StatelessWidget {
  const GwBoard({
    super.key,
    required this.characters,
    required this.down,
    this.ringId,
    this.ringColor,
    this.faded = false,
    this.onTap,
  });

  final List<GuessWhoCharacter> characters;
  final Set<String> down;
  final String? ringId;
  final Color? ringColor;
  final bool faded;
  final ValueChanged<GuessWhoCharacter>? onTap;

  static const _cols = 5;
  static const _gap = 6.0;
  static const _minTileWidth = 50.0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final rows = (characters.length / _cols).ceil();
        var w = (box.maxWidth - _gap * (_cols - 1)) / _cols;
        if (box.maxHeight.isFinite && rows > 0) {
          final fitH = (box.maxHeight - _gap * (rows - 1)) / rows;
          w = math.min(w, fitH / gwTileAspect);
        }
        w = math.max(w, _minTileWidth);
        final h = w * gwTileAspect;
        final nameSize = (w * 0.16).clamp(9.0, 13.0);
        final grid = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var r = 0; r < rows; r++) ...[
              if (r > 0) const SizedBox(height: _gap),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var c = 0; c < _cols; c++) ...[
                    if (c > 0) const SizedBox(width: _gap),
                    SizedBox(
                      width: w,
                      height: h,
                      child: r * _cols + c < characters.length
                          ? _tile(characters[r * _cols + c], nameSize)
                          : null,
                    ),
                  ],
                ],
              ),
            ],
          ],
        );
        return SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: Center(child: grid),
          ),
        );
      },
    );
  }

  Widget _tile(GuessWhoCharacter c, double nameSize) => GwTile(
    key: ValueKey(c.id),
    character: c,
    down: down.contains(c.id),
    ring: c.id == ringId ? ringColor : null,
    faded: faded,
    nameSize: nameSize,
    onTap: onTap == null ? null : () => onTap!(c),
  );
}

/// The partner's board seen from across the table: one small slot per
/// face in the same order as yours, lit in their colour while it stands
/// and dark once they flip it.
class GwTray extends StatelessWidget {
  const GwTray({
    super.key,
    required this.ids,
    required this.down,
    required this.color,
  });
  final List<String> ids;
  final Set<String> down;
  final Color color;

  static const _cols = 10;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final rows = (ids.length / _cols).ceil();
    return Semantics(
      label: '${ids.length - down.length} faces still up',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var r = 0; r < rows; r++)
            Padding(
              padding: EdgeInsets.only(top: r == 0 ? 0 : 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var c = 0; c < _cols; c++)
                    Padding(
                      padding: EdgeInsets.only(left: c == 0 ? 0 : 2),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 260),
                        width: 7,
                        height: 9,
                        decoration: BoxDecoration(
                          color: r * _cols + c >= ids.length
                              ? const Color(0x00000000)
                              : down.contains(ids[r * _cols + c])
                              ? colors.border
                              : color,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// A sheet that rises from the bottom of the screen, drawn by the app
/// rather than the platform. Tapping outside closes it with null.
Future<T?> showGwSheet<T>(BuildContext context, WidgetBuilder builder) =>
    showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: const Color(0x66000000),
      transitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (context, _, _) => Align(
        alignment: Alignment.bottomCenter,
        child: Material(
          type: MaterialType.transparency,
          child: _SheetBody(child: Builder(builder: builder)),
        ),
      ),
      transitionBuilder: (context, animation, _, child) {
        final curve = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return SlideTransition(
          position: Tween(
            begin: const Offset(0, 1),
            end: Offset.zero,
          ).animate(curve),
          child: child,
        );
      },
    );

class _SheetBody extends StatelessWidget {
  const _SheetBody({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final media = MediaQuery.of(context);
    return Container(
      width: double.infinity,
      constraints: BoxConstraints(maxHeight: media.size.height * 0.86),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(22, 10, 22, 16 + media.padding.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: colors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Flexible(child: child),
        ],
      ),
    );
  }
}

/// A two-choice confirmation in the bottom sheet: true when [confirm] is
/// tapped. [danger] draws the confirming button in red.
Future<bool> gwConfirm(
  BuildContext context, {
  required String title,
  required String body,
  required String confirm,
  String keep = 'Keep playing',
  bool danger = false,
}) async {
  final result = await showGwSheet<bool>(context, (context) {
    final colors = context.theme.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: Nest.display(
            24,
            28,
            FontWeight.w800,
            color: colors.foreground,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          body,
          style: Nest.ui(
            15,
            21,
            FontWeight.w500,
            color: colors.mutedForeground,
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: GwPill(
                label: keep,
                primary: false,
                onTap: () => Navigator.of(context).pop(false),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: GwPill(
                label: confirm,
                fill: danger ? colors.destructive : null,
                onTap: () => Navigator.of(context).pop(true),
              ),
            ),
          ],
        ),
      ],
    );
  });
  return result ?? false;
}

/// The board's button: the house's black pill, or muted when not
/// [primary], or any [fill] (a person's colour, red for a loss).
class GwPill extends StatelessWidget {
  const GwPill({
    super.key,
    required this.label,
    required this.onTap,
    this.primary = true,
    this.fill,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final Color? fill;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final enabled = onTap != null && !busy;
    final bg = !enabled
        ? colors.muted
        : fill ?? (primary ? colors.foreground : colors.muted);
    final fg = !enabled
        ? colors.mutedForeground
        : fill != null
        ? (fill!.computeLuminance() > 0.45 ? Nest.n900 : Nest.n0)
        : primary
        ? colors.background
        : colors.foreground;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          constraints: const BoxConstraints(minHeight: 50),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
          ),
          alignment: Alignment.center,
          child: busy
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                )
              : Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Nest.ui(15, 19, FontWeight.w700, color: fg),
                ),
        ),
      ),
    );
  }
}
