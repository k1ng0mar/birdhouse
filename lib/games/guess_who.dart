/// Guess Who?, versus across two phones (game 19). Character picks stay sealed
/// on the server until the match ends; rules: docs/games-18-19-mechanics.md.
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
  // shortcut: no sound assets yet, the toggle is state only until sounds land.
  bool _muted = false;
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
      if (mounted) {
        setState(() {
          _characters = characters;
          _loading = false;
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loadError = e.message;
          _loading = false;
        });
      }
    }
  }

  void _changed() {
    if (!mounted) return;
    // A fresh server state supersedes any optimistic elimination list.
    final link = _link;
    final myTurn = link?.active == true && link!.myTurn && _phase == 'play';
    setState(() {
      _localEliminated = null;
      if (!myTurn) {
        _guessing = false;
        _guessId = null;
      }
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
      (_link!.status == 'active' &&
          _phase == 'setup' &&
          _link!.privateSecret == null);

  /// Personal bookkeeping, kept on the server and shown for both sides:
  /// "the partner's board narrows" is half the tension (build spec, Board).
  /// Tap a card to cross it out, tap again to restore; it never ends a turn.
  Set<String> get _eliminated {
    if (_localEliminated != null) return _localEliminated!;
    final lists = _link?.state['eliminated'] as Map? ?? const {};
    final mine = lists['$_mySlot'] as List? ?? const [];
    return {
      for (final id in mine)
        if (id is String) id,
    };
  }

  Set<String> get _partnerEliminated {
    final lists = _link?.state['eliminated'] as Map? ?? const {};
    final theirs = lists['${1 - _mySlot}'] as List? ?? const [];
    return {
      for (final id in theirs)
        if (id is String) id,
    };
  }

  /// Toggles one card and sends the whole list. The server keeps the last
  /// write per player and checks the version, so a stale toggle resyncs.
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
        return link.iWon
            ? 'You won. Both characters are revealed.'
            : 'Match over. Both characters are revealed.';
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

  void _say(String text) {
    if (mounted) showToast(context, text);
  }

  Future<void> _host() async {
    if (_busy || !_pairedReady || _myCharacterId == null) return;
    setState(() => _busy = true);
    try {
      _attach(
        await GameLink.host(
          'guess_who',
          const {},
          secret: {'character_id': _myCharacterId},
        ),
      );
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
        _guessing = false;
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
        _guessing = false;
        _guessId = null;
      });
    }
  }

  Future<void> _guess() async {
    final link = _link;
    final character = _find(_guessId);
    if (link == null || character == null || _busy || !link.myTurn) return;
    if (!await confirmGameAction(
      context,
      'Guess ${character.name}?',
      'A wrong guess ends the match.',
      confirmLabel: 'Guess',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    await link.move(
      'Guessed ${character.name}.',
      link.state,
      action: {'type': 'guess', 'character_id': character.id},
    );
    if (mounted) {
      setState(() {
        _busy = false;
        _guessing = false;
        _guessId = null;
      });
    }
  }

  void _rematch() {
    setState(() {
      _attach(null);
      _myCharacterId = null;
      _guessing = false;
      _guessId = null;
      _localEliminated = null;
    });
  }

  Future<void> _menu() async {
    final link = _link;
    final action = await showGameMenu(
      context,
      muted: _muted,
      passTurn: link?.active == true && link!.myTurn && _phase == 'play',
      resign: link?.active == true,
      rematch: link?.over == true,
      cancel: link?.invited == true,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'how':
        await showGameSheet(context, 'How to play', [
          Text(
            'Each of you secretly picks one character. Take turns asking '
            'whether your partner’s character has a trait, cross out faces, '
            'then pass or guess. A correct guess wins; a wrong guess loses.',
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

  @override
  Widget build(BuildContext context) {
    final link = _link;
    final canAct =
        link?.active == true && _phase == 'play' && link!.myTurn && !_busy;
    final canEditBoard = link?.active == true && _phase == 'play' && !_busy;
    final isOver = link?.over ?? false;
    final eliminated = _eliminated;
    final revealed = link?.state['revealed'] as Map? ?? const {};
    final players = link?.state['players'] as List? ?? const [];
    final enemyCharacter =
        link != null && _phase == 'reveal' && players.length > 1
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
              GameHeader(
                title: 'Guess Who?',
                subtitle: 'Versus. Ask well. Guess once.',
                onMenu: _menu,
              ),
              const SizedBox(height: 18),
              GameStatusCard(
                text: _statusText,
                error: link?.error ?? _loadError,
              ),
              if (_loading) ...[
                const SizedBox(height: 36),
                const Center(child: CircularProgressIndicator()),
              ] else if (_characters.isEmpty) ...[
                const SizedBox(height: 24),
                Text(
                  _loadError ?? 'Connect a server and pair up to load the character board.',
                  textAlign: TextAlign.center,
                  style: Nest.ui(
                    15,
                    21,
                    FontWeight.w500,
                    color: context.theme.colors.mutedForeground,
                  ),
                ),
              ] else ...[
                if (_needsPick) ...[
                  const SizedBox(height: 16),
                  Text(
                    _link == null
                        ? 'Choose your person'
                        : 'Pick one person and lock it in',
                    style: Nest.display(
                      22,
                      26,
                      FontWeight.w700,
                      color: context.theme.colors.foreground,
                    ),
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
                            style: Nest.ui(
                              15,
                              20,
                              FontWeight.w600,
                              color: context.theme.colors.mutedForeground,
                            ),
                          ),
                        ),
                        if (_guessId != null)
                          Text(
                            _find(_guessId)?.name ?? '',
                            style: Nest.ui(
                              14,
                              18,
                              FontWeight.w700,
                              color: context.theme.colors.foreground,
                            ),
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
                        Expanded(
                          child: GameButton(
                            label: 'Ask a trait',
                            onTap: _ask,
                            busy: _busy,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: GameButton(
                            label: _guessing ? 'Cancel guess' : 'Guess',
                            onTap: () => setState(() {
                              _guessing = !_guessing;
                              _guessId = null;
                            }),
                            busy: _busy,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: GameButton(
                            label: 'Pass',
                            onTap: _pass,
                            busy: _busy,
                          ),
                        ),
                      ],
                    ),
                  if (canAct && _guessing) ...[
                    const SizedBox(height: 8),
                    GameButton(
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
                  enabled: _needsPick || canEditBoard,
                  onTap: (character) {
                    if (_needsPick) {
                      setState(() => _myCharacterId = character.id);
                    } else if (canAct && _guessing) {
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
                  GameButton(
                    label: _link == null ? 'Invite partner' : 'Lock character',
                    onTap: !_pairedReady || _myCharacterId == null || _busy
                        ? null
                        : _link == null
                        ? _host
                        : _lockPick,
                    busy: _busy,
                  ),
                ],
                if (isOver) ...[
                  const SizedBox(height: 16),
                  GameButton(
                    label: 'Set up rematch',
                    onTap: _busy ? null : _rematch,
                    busy: _busy,
                  ),
                ],
              ],
            ],
          ),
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
    required this.enabled,
    required this.onTap,
  });
  final List<GuessWhoCharacter> characters;
  final Set<String> eliminated;
  final String? selectedId;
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
          button: enabled,
          label: '${character.name}${crossed ? ', eliminated' : ''}',
          child: GestureDetector(
            onTap: enabled ? () => onTap(character) : null,
            child: Opacity(
              opacity: crossed ? 0.38 : 1,
              child: Container(
                padding: const EdgeInsets.fromLTRB(6, 8, 6, 6),
                decoration: BoxDecoration(
                  color: colors.muted,
                  borderRadius: BorderRadius.circular(18),
                  border: selected
                      ? Border.all(color: Nest.partnerA(context), width: 2)
                      : null,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.contain,
                        child: _Portrait(character: character, size: 68),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      character.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Nest.ui(
                        12,
                        15,
                        FontWeight.w700,
                        color: colors.foreground,
                      ),
                    ),
                    if (crossed)
                      const Icon(Icons.close, size: 13, color: Nest.red),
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
          Expanded(
            child: _RevealCard(label: 'Your person', character: mine!),
          ),
        if (mine != null) const SizedBox(width: 8),
        Expanded(
          child: _RevealCard(label: 'Their person', character: theirs),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.muted,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Text(
              'Both picks are now public.',
              textAlign: TextAlign.center,
              style: Nest.ui(
                12,
                16,
                FontWeight.w600,
                color: colors.mutedForeground,
              ),
            ),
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
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          Text(
            label,
            style: Nest.ui(
              11,
              14,
              FontWeight.w700,
              color: colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 4),
          _Portrait(character: character, size: 54),
          Text(
            character.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Nest.ui(12, 15, FontWeight.w700, color: colors.foreground),
          ),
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
    canvas.drawRRect(
      RRect.fromLTRBR(0, 0, 100, 100, const Radius.circular(22)),
      ink..color = const Color(0xFFEDEDEF),
    );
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
        for (final x in <double>[25, 38, 50, 62, 75]) {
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
      ink.color = Nest.citron;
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
    'light' => const Color(0xFFF2C9A4),
    'medium' => const Color(0xFFC98A5B),
    'dark' => const Color(0xFF8A5632),
    _ => const Color(0xFF5C3A21),
  };

  Color _hair(String value) => switch (value) {
    'brown' => const Color(0xFF6B4226),
    'blond' => const Color(0xFFE8C766),
    'grey' => const Color(0xFFC4C4CA),
    'red' => const Color(0xFFC4502B),
    _ => const Color(0xFF161619),
  };

  Color _eye(String value) => switch (value) {
    'blue' => const Color(0xFF2F55F5),
    'green' => const Color(0xFF14995A),
    'brown' => const Color(0xFF6B4226),
    _ => const Color(0xFF161619),
  };

  @override
  bool shouldRepaint(covariant _PortraitPainter oldDelegate) =>
      oldDelegate.character.id != character.id;
}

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
          title: Text(
            'Ask about a trait',
            style: Nest.display(22, 26, FontWeight.w700),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButton<String>(
                isExpanded: true,
                value: trait,
                items: [
                  for (final key in _GuessWhoState._questions.keys)
                    DropdownMenuItem(value: key, child: Text(_traitLabel(key))),
                ],
                onChanged: (next) => update(() {
                  trait = next!;
                  value = _GuessWhoState._questions[trait]!.first;
                }),
              ),
              DropdownButton<Object>(
                isExpanded: true,
                value: value,
                items: [
                  for (final option in options)
                    DropdownMenuItem(
                      value: option,
                      child: Text(_questionLabel(option)),
                    ),
                ],
                onChanged: (next) => update(() => value = next!),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, {'trait': trait, 'value': value}),
              child: const Text('Ask'),
            ),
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

String _questionLabel(Object value) =>
    value is bool ? (value ? 'Yes' : 'No') : value.toString();
