/// The chrome every board shares: back link, menu, title, score cards, turn
/// banner, the How to play / Recent turns sheet, and the small building
/// blocks (buttons, panels, number tiles, player names and colours).
/// No nav bar inside a game (a pushed route). Every board is played
/// together through a [GameLink]; a fresh board invites as it opens.
library;

import 'dart:async';

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../feel.dart';
import '../ui_kit.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'game_link.dart';

/// Player 0's name or "You", player 1's name or "Partner". Both fields are
/// display only, and a house can be empty on the second seat (pairing can
/// be skipped), so an empty string would render as a gap in a sentence.
String gamePlayerName(int player) {
  final name = player == 0 ? Couple.selfName : Couple.partnerName;
  if (name.isNotEmpty) return name;
  return player == 0 ? 'You' : 'Partner';
}

Color gamePlayerColor(BuildContext context, int player) =>
    player == 0 ? Nest.partnerA(context) : Nest.partnerB(context);

/// Shared chrome: back link, redesigned menu button (40px white rounded
/// square, hairline border, three dots), title, score cards, turn banner.
/// Content starts at the 60px top rule, adapted: SafeArea plus 16.
class GameShell extends StatefulWidget {
  final String title;
  final String subtitle;
  final String howToPlay;
  final List<String> recentTurns;
  final List<(String, String)> scores; // (label, value), Dots-and-Boxes style
  final int bannerPlayer;
  final String bannerText;
  final bool gameOver;
  final VoidCallback onPlayAgain;
  final String Function() onPassTurn;
  final String Function() onResign;
  final Widget board;

  /// The shared game; null only for the moment before the invite is made,
  /// or with no server or partner.
  final GameLink? link;

  /// True when the board keeps player 0 as the host on both phones, so the
  /// banner has to swap the seat before it can name and colour it. Boards
  /// that flip their state so 0 is always this phone leave it false.
  final bool absoluteSeats;

  /// Hosts a fresh board with the partner; the shell calls it on open.
  final Future<void> Function()? onLink;

  const GameShell({
    super.key,
    required this.title,
    required this.subtitle,
    required this.howToPlay,
    required this.recentTurns,
    required this.scores,
    required this.bannerPlayer,
    required this.bannerText,
    required this.gameOver,
    required this.onPlayAgain,
    required this.onPassTurn,
    required this.onResign,
    required this.board,
    this.link,
    this.onLink,
    this.absoluteSeats = false,
  });

  @override
  State<GameShell> createState() => _GameShellState();
}

class _GameShellState extends State<GameShell> {
  /// The banner's player index as this phone should see it.
  int get _bannerSeat {
    final link = widget.link;
    return widget.absoluteSeats && link != null && !link.isHost
        ? 1 - widget.bannerPlayer
        : widget.bannerPlayer;
  }

  void _say(String message) => showToast(context, message);

  bool? _wasMyTurn;
  bool _wasOver = false;

  /// The shell's own sounds, the same on every board: a chime when the
  /// partner hands the turn over, and the result when the game ends.
  void _cueLink() {
    final link = widget.link;
    if (link == null) return;
    final mine = link.myTurn;
    if (_wasMyTurn == false && mine) Feel.play(Sfx.turn, buzzAs: Buzz.click);
    _wasMyTurn = mine;
    final over = link.over || widget.gameOver;
    if (over && !_wasOver && link.status == 'finished') {
      // A co-op board ends as a draw: finished together, neither side
      // lost, so it gets the gentler chime rather than a fanfare.
      Feel.play(
        link.isDraw
            ? Sfx.chime
            : link.iWon
            ? Sfx.win
            : Sfx.lose,
      );
    }
    _wasOver = over;
  }

  @override
  void didUpdateWidget(GameShell old) {
    super.didUpdateWidget(old);
    if (old.link != widget.link) {
      old.link?.removeListener(_cueLink);
      widget.link?.addListener(_cueLink);
      _wasMyTurn = widget.link?.myTurn;
    }
  }

  @override
  void dispose() {
    widget.link?.removeListener(_cueLink);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    widget.link?.addListener(_cueLink);
    _wasMyTurn = widget.link?.myTurn;
    // Every board is played together: a fresh board invites the partner
    // as it opens, the way any multiplayer game seats its second player.
    if (widget.link == null && widget.onLink != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.link == null) unawaited(widget.onLink!());
      });
    }
  }

  Future<void> _menu() async {
    final link = widget.link;
    final action = await showGameMenu(
      context,
      passTurn: false,
      resign: link != null && link.active,
      link: false,
      cancel: link != null && link.invited,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'how':
        await showGameSheet(context, 'How to play', [
          Text(
            widget.howToPlay,
            style: Nest.ui(15, 21, FontWeight.w500, color: Nest.n300),
          ),
        ]);
      case 'sound':
        await Feel.setSound(!Feel.sound.value);
        _say(Feel.sound.value ? 'Sound on.' : 'Sound off.');
      case 'recent':
        await showRecentTurns(
          context,
          widget.recentTurns,
          empty: 'No turns yet. The first one is yours.',
        );
      case 'pass':
        _say(widget.onPassTurn());
      case 'resign':
        await _resign();
      case 'link':
        await widget.onLink?.call();
      case 'cancel':
        await widget.link?.cancel();
        if (mounted) _say('Invite cancelled.');
    }
  }

  /// Resign asks first (spec phase 1): the shared menu resigned cold for
  /// every board using it. Keep playing is the default — back or dismissing
  /// the sheet keeps the match. Boards with their own menu (Guess Who,
  /// Battleship) already confirm and are untouched.
  Future<void> _resign() async {
    final link = widget.link;
    final linked = link != null && link.active;
    final ok = await confirmGameAction(
      context,
      linked ? 'Resign this match?' : 'End this game?',
      linked
          ? 'This ends the match for both of you and records the outcome.'
          : 'This ends the game and records the outcome.',
    );
    if (ok && mounted) _say(widget.onResign());
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final link = widget.link;
    // An invite waiting, declined or taken back is the banner's news; a
    // live board keeps its own line (whose drop it is, who won).
    final linkText = link == null
        ? null
        : switch (link.status) {
            'invited' => 'Waiting for ${gamePlayerName(1)} to accept…',
            'declined' => '${gamePlayerName(1)} declined the invite.',
            'cancelled' => 'Invite cancelled.',
            _ => null,
          };
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Semantics(
                    button: true,
                    label: 'Back to Games',
                    child: GestureDetector(
                      onTap: () => Navigator.of(context).pop(),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.chevron_left,
                            size: 20,
                            color: colors.mutedForeground,
                          ),
                          Text(
                            'Games',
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
                  ),
                  const Spacer(),
                  Semantics(
                    button: true,
                    label: 'Game menu',
                    child: GestureDetector(
                      onTap: _menu,
                      child: Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: colors.background,
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(color: colors.border),
                        ),
                        child: Icon(
                          Icons.more_horiz,
                          size: 22,
                          color: colors.foreground,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                widget.title,
                style: Nest.display(
                  32,
                  36,
                  FontWeight.w800,
                  color: colors.foreground,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                widget.subtitle,
                style: Nest.ui(
                  15,
                  20,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  for (final (i, score) in widget.scores.indexed) ...[
                    if (i > 0) const SizedBox(width: 12),
                    Expanded(child: _ScoreCard(score.$1, score.$2)),
                  ],
                ],
              ),
              const SizedBox(height: 16),
              Expanded(child: widget.board),
              const SizedBox(height: 16),
              _TurnBanner(
                player: _bannerSeat,
                text: linkText ?? widget.bannerText,
                gameOver: widget.gameOver || (link?.over ?? false),
                onPlayAgain: widget.onPlayAgain,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The standard game menu every board opens from its dots button:
/// How to play, Sound on or off (the app-wide switch), Recent turns, Pass turn, Resign match in
/// red. "Invite your partner" and "Cancel invite" join for a board that
/// can link. Returns the chosen action, or null when it is dismissed.
Future<String?> showGameMenu(
  BuildContext context, {
  bool passTurn = false,
  bool resign = true,
  bool rematch = false,
  bool link = false,
  bool cancel = false,
}) => showDialog<String>(
  context: context,
  builder: (context) => Dialog(
    alignment: Alignment.topRight,
    insetPadding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
    backgroundColor: Nest.n900,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    child: SizedBox(
      width: 260,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _menuRow(context, Icons.help_outline, 'How to play', 'how'),
            _menuRow(
              context,
              Feel.sound.value
                  ? Icons.volume_up_outlined
                  : Icons.volume_off_outlined,
              Feel.sound.value ? 'Sound on' : 'Sound off',
              'sound',
            ),
            _menuRow(context, Icons.history, 'Recent turns', 'recent'),
            if (passTurn)
              _menuRow(context, Icons.swap_horiz, 'Pass turn', 'pass'),
            if (resign)
              _menuRow(
                context,
                Icons.flag_outlined,
                'Resign match',
                'resign',
                color: Nest.redDark,
              ),
            if (rematch)
              _menuRow(context, Icons.refresh, 'Set up rematch', 'rematch'),
            if (link)
              _menuRow(
                context,
                Icons.person_add_alt_1_outlined,
                'Invite your partner',
                'link',
              ),
            if (cancel)
              _menuRow(
                context,
                Icons.close,
                'Cancel invite',
                'cancel',
                color: Nest.redDark,
              ),
          ],
        ),
      ),
    ),
  ),
);

/// The panel the menu's How to play and Recent turns open: shared by
/// every board so they all look the same.
Future<void> showGameSheet(
  BuildContext context,
  String heading,
  List<Widget> children,
) => showDialog<void>(
  context: context,
  builder: (context) => Dialog(
    alignment: Alignment.topRight,
    insetPadding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
    backgroundColor: Nest.n900,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    child: SizedBox(
      width: 280,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              heading,
              style: Nest.display(19, 23, FontWeight.w700, color: Nest.n0),
            ),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    ),
  ),
);

Widget _menuRow(
  BuildContext context,
  IconData icon,
  String label,
  String action, {
  Color color = Nest.n0,
  Widget? trailing,
}) {
  return GestureDetector(
    onTap: () => Navigator.of(context).pop(action),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              label,
              style: Nest.ui(16, 20, FontWeight.w600, color: color),
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );
}

class _ScoreCard extends StatelessWidget {
  final String label;
  final String value;
  const _ScoreCard(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 13, 16, 14),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // A long username shares this row with two other cards, so the
          // label shrinks to fit rather than cutting the name off.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              label,
              maxLines: 1,
              style: Nest.ui(
                14,
                18,
                FontWeight.w600,
                color: colors.mutedForeground,
              ),
            ),
          ),
          const SizedBox(height: 2),
          // Four-figure scores shrink instead of wrapping in a 3-card row.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: Nest.display(
                28,
                32,
                FontWeight.w800,
                color: colors.foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TurnBanner extends StatelessWidget {
  final int player;
  final String text;
  final bool gameOver;
  final VoidCallback onPlayAgain;
  const _TurnBanner({
    required this.player,
    required this.text,
    required this.gameOver,
    required this.onPlayAgain,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: colors.foreground,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: gamePlayerColor(context, player),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Text(
              initialOf(gamePlayerName(player)),
              style: Nest.ui(
                16,
                20,
                FontWeight.w700,
                color: player == 0 ? Nest.n0 : Nest.n900,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: Nest.ui(16, 21, FontWeight.w600, color: colors.background),
            ),
          ),
          if (gameOver)
            GestureDetector(
              onTap: onPlayAgain,
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: colors.background,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'Play again',
                  style: Nest.ui(
                    14,
                    18,
                    FontWeight.w700,
                    color: colors.foreground,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Board panel shared by the three grid boards.
Widget gamePanel(BuildContext context, Widget child, {bool bordered = false}) {
  final colors = context.theme.colors;
  return Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: bordered ? colors.background : colors.muted,
      borderRadius: BorderRadius.circular(28),
      border: bordered ? Border.all(color: colors.border) : null,
    ),
    child: child,
  );
}

/// Tile colours: cobalt and tangerine tints
/// low, solid partner colours mid, black high. Citron stays with the
/// streak, so the 128 tile is grey here, not citron as drawn.
(Color, Color) _tileColors(BuildContext context, int value) {
  final colors = context.theme.colors;
  return switch (value) {
    2 => (colors.background, colors.foreground),
    4 => (
      Nest.partnerA(context).withValues(alpha: 0.14),
      Nest.partnerAText(context),
    ),
    8 => (
      Nest.partnerB(context).withValues(alpha: 0.18),
      Nest.partnerBText(context),
    ),
    16 => (Nest.partnerB(context), Nest.n900),
    32 => (Nest.partnerA(context), Nest.n0),
    64 => (colors.foreground, colors.background),
    128 => (Nest.n300, Nest.n900),
    256 => (colors.foreground, colors.background),
    512 => (Nest.cobaltDeep, Nest.n0),
    1024 => (Nest.tangerineDeep, Nest.n0),
    _ => (Nest.partnerA(context), Nest.n0),
  };
}

Widget gameNumberTile(
  BuildContext context,
  int value,
  double size, {
  bool selected = false,
}) {
  final colors = context.theme.colors;
  final (bg, fg) = _tileColors(context, value);
  return Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(size * 0.18),
      border: selected
          ? Border.all(color: colors.foreground, width: 3)
          : value == 2
          ? Border.all(color: colors.border)
          : null,
    ),
    alignment: Alignment.center,
    child: Text(
      '$value',
      style: Nest.display(
        value >= 1000 ? size * 0.3 : size * 0.36,
        size * 0.42,
        FontWeight.w800,
        color: fg,
      ),
    ),
  );
}

/// Text colour that reads on a partner colour fill.
Color gameOnPlayerColor(int player) => player == 0 ? Nest.n0 : Nest.n900;

/// Small black chip naming who owns which end of a live board.
Widget gameEndLabel(String text) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: Nest.n900,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(text, style: Nest.ui(12, 15, FontWeight.w700, color: Nest.n0)),
  );
}

class GameHeader extends StatelessWidget {
  const GameHeader({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onMenu,
  });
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
                    Icon(
                      Icons.chevron_left,
                      size: 20,
                      color: colors.mutedForeground,
                    ),
                    Text(
                      'Games',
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
            ),
            const Spacer(),
            Semantics(
              button: true,
              label: 'Game menu',
              child: GestureDetector(
                onTap: onMenu,
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: colors.background,
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: colors.border),
                  ),
                  child: Icon(
                    Icons.more_horiz,
                    size: 22,
                    color: colors.foreground,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          title,
          style: Nest.display(
            32,
            36,
            FontWeight.w800,
            color: colors.foreground,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: Nest.ui(
            15,
            20,
            FontWeight.w500,
            color: colors.mutedForeground,
          ),
        ),
      ],
    );
  }
}

class GameStatusCard extends StatelessWidget {
  const GameStatusCard({super.key, required this.text, this.error});
  final String text;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            style: Nest.ui(15, 20, FontWeight.w600, color: colors.foreground),
          ),
          if (error != null) ...[
            const SizedBox(height: 4),
            Text(
              error!,
              style: Nest.ui(13, 17, FontWeight.w600, color: Nest.red),
            ),
          ],
        ],
      ),
    );
  }
}

Future<bool> confirmGameAction(
  BuildContext context,
  String title,
  String body, {
  String confirmLabel = 'Resign',
}) => confirmSheet(
  context,
  title: title,
  body: body,
  confirm: confirmLabel,
  cancel: 'Keep playing',
  destructive: true,
);

/// The move log in the shared sheet, newest first: the panel every board's
/// Recent turns menu item opens.
Future<void> showRecentTurns(
  BuildContext context,
  List<String> turns, {
  String empty = 'No turns yet.',
  int limit = 8,
}) => showGameSheet(context, 'Recent turns', [
  if (turns.isEmpty)
    Text(empty, style: Nest.ui(15, 21, FontWeight.w500, color: Nest.n300))
  else
    for (final turn in turns.reversed.take(limit))
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Text(
          turn,
          style: Nest.ui(15, 20, FontWeight.w500, color: Nest.n300),
        ),
      ),
]);

/// The board button in the house style: a black pill (or muted, when not
/// [primary]), muted with grey text while [onTap] is null, and a spinner
/// while [busy].
class GameButton extends StatelessWidget {
  const GameButton({
    super.key,
    required this.label,
    required this.onTap,
    this.primary = true,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final enabled = onTap != null;
    final filled = enabled && primary;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 50),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          decoration: BoxDecoration(
            color: filled ? colors.foreground : colors.muted,
            borderRadius: BorderRadius.circular(999),
          ),
          alignment: Alignment.center,
          child: busy
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: filled ? colors.background : colors.foreground,
                  ),
                )
              : Text(
                  label,
                  style: Nest.ui(
                    15,
                    19,
                    FontWeight.w700,
                    color: !enabled
                        ? colors.mutedForeground
                        : filled
                        ? colors.background
                        : colors.foreground,
                  ),
                ),
        ),
      ),
    );
  }
}
