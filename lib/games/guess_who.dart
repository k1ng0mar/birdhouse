/// Guess Who?, versus (game 19). Each of you picks a secret person; on your
/// turn you ask one yes or no question, flip down the faces that no longer
/// fit, then end your turn or guess. The server keeps both picks sealed and
/// answers every question from the partner's pick (server/src/sealed_games.rs),
/// so an answer can never be wrong or slow; the partner's phone shows the
/// question and the answer their person gave.
library;

import 'dart:async';

import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';

import '../api_client.dart';
import '../feel.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'game_link.dart';
import 'game_shell.dart';
import 'guess_who/ask_sheet.dart';
import 'guess_who/board.dart';
import 'guess_who/questions.dart';

class GuessWhoPage extends StatefulWidget {
  const GuessWhoPage({super.key, this.link});
  final GameLink? link;

  @override
  State<GuessWhoPage> createState() => _GuessWhoState();
}

/// Where the match stands on this phone, which decides the banner, the
/// board's taps and the buttons under it.
enum _Mode {
  offline,
  loading,
  failed,
  pick, // choosing a person before the invite goes out
  invited, // invite sent, partner has not accepted
  join, // accepted, choosing my person
  waitLock, // my person is locked, the partner is still choosing
  mine,
  theirs,
  over,
}

class _GuessWhoState extends State<GuessWhoPage> {
  GameLink? _link;
  List<GuessWhoCharacter> _characters = const [];
  Map<String, GuessWhoCharacter> _byId = const {};
  bool _loading = true;
  String? _loadError;
  bool _busy = false;

  /// The face chosen during setup, before the server holds it.
  String? _pickId;

  /// My flipped-down faces. While a change is waiting to be sent or in
  /// flight this copy is the truth; otherwise it follows the server's.
  Set<String> _down = {};
  Timer? _flipTimer;
  Timer? _cascade;
  int _flipsInFlight = 0;
  bool get _flipPending =>
      _flipTimer?.isActive == true ||
      _cascade?.isActive == true ||
      _flipsInFlight > 0;

  /// True once I have asked this turn: one question a turn, as on the real
  /// board. The server would take more, so the limit lives here.
  bool _asked = false;
  bool _guessing = false;
  String? _guessId;

  /// What the partner is doing on their turn, from their live payloads.
  bool _theirSheetOpen = false;
  GwQuestion? _theirDraft;
  bool _theirGuessing = false;
  String? _theirAim;
  Set<String>? _theirLiveDown;

  /// Change detection for the sounds, seeded on attach so opening a board
  /// mid-game is silent.
  bool? _wasMyTurn;
  bool _wasOver = false;
  String? _wasPhase;
  String? _wasStatus;
  int _seenActions = 0;

  /// Turns go out one at a time, so a flip in flight never makes a
  /// question that follows it name a stale version.
  Future<void> _chain = Future.value();

  /// Live payloads, newest per kind, sent at most ten times a second.
  final Map<String, Map<String, dynamic>> _livePending = {};
  Timer? _liveTimer;
  DateTime _liveAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _attach(widget.link, closeOld: false);
    unawaited(_loadCharacters());
  }

  @override
  void dispose() {
    final unsent = _flipTimer?.isActive == true || _cascade?.isActive == true;
    _cascade?.cancel();
    _flipTimer?.cancel();
    _liveTimer?.cancel();
    final link = _link;
    // A flip still waiting on its debounce is sent on the way out, so
    // leaving the screen straight after a tap does not lose it.
    if (unsent && link != null && link.active && _phase == 'play') {
      unawaited(
        link.move(
          'Updated the board.',
          link.state,
          action: {'type': 'eliminate', 'eliminated': _down.toList()},
          bookkeeping: true,
        ),
      );
    }
    link?.removeListener(_changed);
    link?.onLive = null;
    link?.close();
    super.dispose();
  }

  void _attach(GameLink? link, {bool closeOld = true}) {
    if (_link == link) return;
    final old = _link;
    old?.removeListener(_changed);
    old?.onLive = null;
    if (closeOld) old?.close();
    _link = link;
    _flipTimer?.cancel();
    _cascade?.cancel();
    _asked = false;
    _guessing = false;
    _guessId = null;
    _clearTheirLive();
    if (link == null) {
      _down = {};
      _wasMyTurn = null;
      _wasOver = false;
      _wasPhase = null;
      _wasStatus = null;
      _seenActions = 0;
      return;
    }
    link.addListener(_changed);
    link.onLive = _onLive;
    _down = _serverDown(_mySlot);
    _wasMyTurn = _isMyPlayTurn;
    _wasOver = link.over;
    _wasPhase = _phase;
    _wasStatus = link.status;
    _seenActions = _actions.length;
    unawaited(_checkAsked());
  }

  Future<void> _loadCharacters() async {
    if (!_pairedReady) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final characters = await api.guessWhoCharacters();
      if (!mounted) return;
      setState(() {
        _characters = characters;
        _byId = {for (final c in characters) c.id: c};
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e.message;
        _loading = false;
      });
    }
  }

  /// A board reopened mid-turn has to know whether its question is spent.
  /// The move log settles it: eliminations are not logged, so if the last
  /// logged turn is my question, I asked it this turn.
  Future<void> _checkAsked() async {
    final link = _link;
    if (link == null || !_isMyPlayTurn) return;
    try {
      final turns = await api.gameTurns(link.id);
      if (!mounted || _link != link || !_isMyPlayTurn || turns.isEmpty) {
        return;
      }
      final last = turns.last;
      final asked = last.mine && last.move['type'] == 'ask';
      if (asked != _asked) setState(() => _asked = asked);
    } on ApiException {
      // Without the log the question stays open; the server still judges.
    }
  }

  // --- reading the server's state ---

  bool get _pairedReady => api.configured && Couple.paired;
  int get _mySlot => _link?.isHost == false ? 1 : 0;
  String get _partner => gamePlayerName(1);

  String get _phase {
    final p = _link?.state['phase'];
    return p is String ? p : 'setup';
  }

  bool get _isMyPlayTurn {
    final link = _link;
    return link != null && link.active && _phase == 'play' && link.myTurn;
  }

  List<GwAction> get _actions =>
      _link == null ? const [] : gwActions(_link!.state);

  Set<String> _serverDown(int slot) {
    final lists = _link?.state['eliminated'];
    final raw = lists is Map ? lists['$slot'] : null;
    if (raw is! List) return {};
    return {
      for (final id in raw)
        if (id is String) id,
    };
  }

  /// A revealed pick by seat, once the match is over.
  String? _revealed(int slot) {
    final state = _link?.state ?? const {};
    final players = state['players'];
    final revealed = state['revealed'];
    if (players is! List || revealed is! Map || players.length <= slot) {
      return null;
    }
    final id = revealed[players[slot].toString()];
    return id is String && _byId.containsKey(id) ? id : null;
  }

  String? get _mySecretId {
    final secret = _link?.privateSecret?['character_id'];
    if (secret is String && _byId.containsKey(secret)) return secret;
    return _revealed(_mySlot) ?? _pickId;
  }

  GuessWhoCharacter? get _mySecret => _byId[_mySecretId];

  /// My questions so far, with the answers I got.
  Map<GwQuestion, bool> get _myAnswers => {
    for (final a in _actions)
      if (a.isAsk && a.player == _mySlot) a.question!: a.answer!,
  };

  GwAction? _lastAsk(int slot) {
    for (final a in _actions.reversed) {
      if (a.isAsk && a.player == slot) return a;
    }
    return null;
  }

  _Mode get _mode {
    final link = _link;
    if (link == null && !_pairedReady) return _Mode.offline;
    if (_loading) return _Mode.loading;
    if (_characters.isEmpty) return _Mode.failed;
    if (link == null) return _Mode.pick;
    if (link.over) return _Mode.over;
    if (link.invited) return _Mode.invited;
    if (_phase == 'setup') {
      return link.privateSecret == null ? _Mode.join : _Mode.waitLock;
    }
    if (_phase == 'play') return link.myTurn ? _Mode.mine : _Mode.theirs;
    return _Mode.over;
  }

  // --- reacting to the partner ---

  void _changed() {
    final link = _link;
    if (!mounted || link == null) return;
    final phase = _phase;
    final mine = _isMyPlayTurn;
    final actions = _actions;
    final justStarted = _wasPhase == 'setup' && phase == 'play';

    for (final a in actions.skip(_seenActions)) {
      if (a.isAsk && a.player != _mySlot) {
        // Their question landed and my person answered it.
        Feel.play(Sfx.question, buzzAs: Buzz.click);
        _theirSheetOpen = false;
        _theirDraft = null;
      }
    }
    _seenActions = actions.length;

    if (_wasStatus == 'invited' && link.status == 'active') {
      Feel.play(Sfx.chirp, buzzAs: Buzz.click);
    }
    if (justStarted && !mine) Feel.play(Sfx.chime);
    if (_wasMyTurn == false && mine) {
      // The lock already sounded for the second picker's own first turn.
      if (!justStarted) Feel.play(Sfx.turn, buzzAs: Buzz.click);
      _asked = false;
      _clearTheirLive();
    }
    if (_wasMyTurn == true && !mine) {
      _asked = false;
      _guessing = false;
      _guessId = null;
    }
    if (!_wasOver && link.over && link.status == 'finished') {
      Feel.play(link.iWon ? Sfx.win : Sfx.lose);
    }
    _wasMyTurn = mine;
    _wasOver = link.over;
    _wasPhase = phase;
    _wasStatus = link.status;

    setState(() {
      if (!_flipPending) _down = _serverDown(_mySlot);
      // The server's list is newer than any live preview of it.
      _theirLiveDown = null;
    });
  }

  void _clearTheirLive() {
    _theirSheetOpen = false;
    _theirDraft = null;
    _theirGuessing = false;
    _theirAim = null;
    _theirLiveDown = null;
  }

  /// The partner's turn as it happens. Everything here is untrusted: a
  /// payload that names an unknown face or a question the server would
  /// refuse is dropped.
  void _onLive(Map<String, dynamic> live) {
    final link = _link;
    if (!mounted || link == null || link.myTurn || _phase != 'play') return;
    switch (live['t']) {
      case 'compose':
        final open = live['open'] == true;
        final draft = gwQuestionFrom(live['trait'], live['value']);
        setState(() {
          _theirSheetOpen = open;
          _theirDraft = open ? draft : null;
          if (open) _theirGuessing = false;
        });
      case 'flip':
        final raw = live['down'];
        if (raw is! List || raw.length > _characters.length) return;
        setState(() {
          _theirLiveDown = {
            for (final id in raw)
              if (id is String && _byId.containsKey(id)) id,
          };
        });
      case 'aim':
        final id = live['id'];
        setState(() {
          _theirGuessing = live['guessing'] == true;
          _theirAim = _theirGuessing && id is String && _byId.containsKey(id)
              ? id
              : null;
          if (_theirGuessing) _theirSheetOpen = false;
        });
    }
  }

  /// Queues one live payload; a newer one of the same kind replaces it.
  void _live(String kind, Map<String, dynamic> body) {
    if (!_isMyPlayTurn) return;
    _livePending[kind] = {'t': kind, ...body};
    if (_liveTimer != null) return;
    final wait =
        const Duration(milliseconds: 100) - DateTime.now().difference(_liveAt);
    _liveTimer = Timer(wait.isNegative ? Duration.zero : wait, _flushLive);
  }

  void _flushLive() {
    _liveTimer = null;
    final link = _link;
    final batch = [..._livePending.values];
    _livePending.clear();
    if (link == null || !_isMyPlayTurn) return;
    for (final payload in batch) {
      link.sendLive(payload);
    }
    _liveAt = DateTime.now();
  }

  // --- sending turns ---

  /// Sends one move after any still in flight. A version conflict (the
  /// partner flipped a face a moment ago) is synced and retried, so a
  /// question is not silently dropped.
  Future<bool> _send(
    String text,
    Map<String, dynamic> action, {
    bool bookkeeping = false,
  }) {
    final run = _chain.then((_) => _sendNow(text, action, bookkeeping));
    _chain = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  Future<bool> _sendNow(
    String text,
    Map<String, dynamic> action,
    bool bookkeeping,
  ) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final link = _link;
      if (link == null || !link.active || _phase != 'play') return false;
      if (!bookkeeping && !link.myTurn) return false;
      link.error = null;
      final ok = await link.move(
        text,
        link.state,
        action: action,
        bookkeeping: bookkeeping,
      );
      if (ok) return true;
      if (link.error != null || _link != link) return false;
      await Future<void>.delayed(Duration(milliseconds: 150 * (attempt + 1)));
      await link.sync();
    }
    return false;
  }

  void _toast(String text) {
    if (mounted) showToast(context, text);
  }

  void _failed() {
    final error = _link?.error;
    Feel.play(Sfx.error);
    _toast(error ?? 'That did not go through. Try once more.');
  }

  // --- setup ---

  void _choose(GuessWhoCharacter c) {
    if (_pickId == c.id) return;
    Feel.play(Sfx.select);
    setState(() => _pickId = c.id);
  }

  Future<void> _invite() async {
    final pick = _pickId;
    if (_busy || !_pairedReady || pick == null) return;
    setState(() => _busy = true);
    try {
      final link = await GameLink.host(
        'guess_who',
        const {},
        secret: {'character_id': pick},
      );
      if (!mounted) {
        link.close();
        return;
      }
      Feel.play(Sfx.send);
      setState(() => _attach(link));
    } on ApiException catch (e) {
      Feel.play(Sfx.error);
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _lockIn() async {
    final link = _link;
    final pick = _pickId;
    if (_busy || link == null || pick == null) return;
    setState(() => _busy = true);
    // The lock starts play and hands this phone the first turn; _changed
    // sees the phase move and leaves the sound to the confirm below.
    final locked = await link.lockSecret({'character_id': pick});
    if (!mounted) return;
    setState(() => _busy = false);
    if (locked) {
      Feel.play(Sfx.confirm);
    } else {
      _failed();
    }
  }

  // --- my turn ---

  void _flip(GuessWhoCharacter c) {
    if (_link?.active != true || _phase != 'play') return;
    final down = !_down.contains(c.id);
    Feel.play(Sfx.flip, buzzAs: down ? Buzz.click : Buzz.tick);
    setState(() {
      _down = {..._down};
      down ? _down.add(c.id) : _down.remove(c.id);
    });
    _queueFlips();
  }

  /// Batches quick taps into one bookkeeping move. The partner sees each
  /// flip at once over the socket; the server's copy follows the pause.
  void _queueFlips() {
    _live('flip', {'down': _down.toList()});
    _flipTimer?.cancel();
    _flipTimer = Timer(const Duration(milliseconds: 350), () async {
      _flipsInFlight++;
      final ok = await _send('Updated the board.', {
        'type': 'eliminate',
        'eliminated': _down.toList(),
      }, bookkeeping: true);
      _flipsInFlight--;
      if (!mounted) return;
      if (!_flipPending) {
        setState(() => _down = _serverDown(_mySlot));
        if (!ok && _link?.error != null) _failed();
      }
    });
  }

  /// After an answer: flips every standing face that does not fit it, one
  /// after another so the board visibly sorts itself.
  void _flipMisfits(GwQuestion q, bool answer) {
    final misfits = [
      for (final c in _characters)
        if (!_down.contains(c.id) && gwMatches(c, q) != answer) c.id,
    ];
    if (misfits.isEmpty) return;
    Feel.play(Sfx.whoosh, buzzAs: Buzz.click);
    var i = 0;
    _cascade?.cancel();
    _cascade = Timer.periodic(const Duration(milliseconds: 55), (t) {
      if (!mounted || i >= misfits.length) {
        t.cancel();
        if (mounted) _queueFlips();
        return;
      }
      setState(() => _down = {..._down, misfits[i++]});
      _live('flip', {'down': _down.toList()});
      if (i % 3 == 0) Feel.buzz(Buzz.tick);
    });
  }

  Future<void> _ask() async {
    if (_busy || !_isMyPlayTurn || _asked) return;
    Feel.play(Sfx.open, haptic: false);
    _live('compose', {'open': true});
    final q = await showAskSheet(
      context,
      characters: _characters,
      down: _down,
      asked: _myAnswers,
      partner: _partner,
      onCompose: (q) => _live('compose', {'open': true, ...?q?.toJson()}),
    );
    if (!mounted) return;
    if (q == null) {
      _live('compose', {'open': false});
      Feel.play(Sfx.close, haptic: false);
      return;
    }
    setState(() => _busy = true);
    Feel.play(Sfx.send);
    final ok = await _send('Asked: ${gwAsk(q, 'their person')}', {
      'type': 'ask',
      ...q.toJson(),
    });
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _asked = true;
    });
    if (!ok) {
      _failed();
      return;
    }
    final answer = _myAnswers[q];
    if (answer != null) {
      Feel.play(answer ? Sfx.pop : Sfx.miss, buzzAs: Buzz.double);
    }
  }

  Future<void> _endTurn() async {
    if (_busy || !_isMyPlayTurn) return;
    setState(() => _busy = true);
    final ok = await _send('Passed the turn.', {'type': 'pass'});
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      Feel.play(Sfx.swap);
    } else {
      _failed();
    }
  }

  void _startGuess() {
    if (!_isMyPlayTurn) return;
    Feel.play(Sfx.tap);
    setState(() {
      _guessing = true;
      _guessId = null;
    });
    _live('aim', {'guessing': true});
  }

  void _cancelGuess() {
    Feel.play(Sfx.back);
    setState(() {
      _guessing = false;
      _guessId = null;
    });
    _live('aim', {'guessing': false});
  }

  void _aim(GuessWhoCharacter c) {
    if (_down.contains(c.id)) {
      // A flipped face is already ruled out; lift it first to guess it.
      Feel.buzz(Buzz.error);
      _toast('${c.name} is flipped down. Tap Cancel and lift the face first.');
      return;
    }
    Feel.play(Sfx.select);
    setState(() => _guessId = c.id);
    _live('aim', {'guessing': true, 'id': c.id});
  }

  Future<void> _guess() async {
    final c = _byId[_guessId];
    if (_busy || c == null || !_isMyPlayTurn) return;
    setState(() => _busy = true);
    Feel.play(Sfx.send);
    final ok = await _send('Guessed ${c.name}.', {
      'type': 'guess',
      'character_id': c.id,
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) _failed();
  }

  // --- menu ---

  void _rematch() {
    Feel.play(Sfx.tap);
    setState(() {
      _attach(null);
      _pickId = null;
    });
  }

  List<String> _recentLines() => [
    for (final a in _actions)
      if (a.isAsk)
        a.player == _mySlot
            ? 'You asked, “${gwAsk(a.question!, 'their person')}” '
                  'The answer was ${a.answer! ? 'yes' : 'no'}.'
            : '$_partner asked, “${gwAsk(a.question!, 'your person')}” '
                  'The answer was ${a.answer! ? 'yes' : 'no'}.'
      else
        '${a.player == _mySlot ? 'You' : _partner} guessed '
            '${_byId[a.characterId]?.name ?? 'a face'}, '
            '${a.correct! ? 'and that was right.' : 'and that was wrong.'}',
  ];

  Future<void> _menu() async {
    final link = _link;
    final action = await showGameMenu(
      context,
      passTurn: _isMyPlayTurn && !_guessing,
      resign: link?.active == true,
      rematch: link?.over == true,
      cancel: link?.invited == true,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'how':
        await showGameSheet(context, 'How to play', [
          Text(
            'You each choose a secret person from the same thirty faces. '
            'On your turn, ask one yes or no question about their person. '
            'The answer comes straight from the person they chose. Flip down '
            'every face it rules out, then end your turn. When you are sure, '
            'tap Guess and pick the face. A right guess wins the match, and '
            'a wrong one hands it to your partner.',
            style: Nest.ui(15, 21, FontWeight.w500, color: Nest.n300),
          ),
        ]);
      case 'sound':
        await Feel.setSound(!Feel.sound.value);
        _toast(Feel.sound.value ? 'Sound on.' : 'Sound off.');
      case 'recent':
        await showRecentTurns(
          context,
          _recentLines(),
          empty: 'No questions yet.',
        );
      case 'pass':
        await _endTurn();
      case 'resign':
        if (link != null &&
            await gwConfirm(
              context,
              title: 'Resign this match?',
              body:
                  '$_partner wins this one, and both secret people are shown.',
              confirm: 'Resign',
              danger: true,
            )) {
          await link.resign();
        }
      case 'rematch':
        _rematch();
      case 'cancel':
        await link?.cancel();
        _toast('Invite cancelled.');
    }
  }

  // --- building the screen ---

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final mode = _mode;
    final showStrip = mode.index >= _Mode.pick.index && mode != _Mode.over;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TopBar(onMenu: _menu),
              const SizedBox(height: 10),
              if (showStrip) ...[
                _playersStrip(context, mode),
                const SizedBox(height: 10),
                _banner(context, mode),
                const SizedBox(height: 10),
              ],
              Expanded(child: _boardArea(context, mode)),
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.bottomCenter,
                child: _dock(context, mode),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _playersStrip(BuildContext context, _Mode mode) {
    final colors = context.theme.colors;
    final me = _mySecret;
    final partnerReady =
        mode == _Mode.mine || mode == _Mode.theirs || mode == _Mode.join;
    final theirDown = _theirLiveDown ?? _serverDown(1 - _mySlot);
    final up = _characters.length - theirDown.length;
    final nameStyle = Nest.ui(15, 19, FontWeight.w700);
    final subStyle = Nest.ui(
      13,
      17,
      FontWeight.w500,
      color: colors.mutedForeground,
    );
    return Row(
      children: [
        SizedBox(
          width: 38,
          height: 38 * gwTileAspect,
          child: me != null
              ? GwTile(character: me, nameSize: 7)
              : const GwTile(character: _blank, down: true, nameSize: 7),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                gamePlayerName(0),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: nameStyle.copyWith(color: Nest.partnerAText(context)),
              ),
              Text(
                me == null ? 'Choose your person' : 'You are ${me.name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: subStyle,
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                _partner,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: nameStyle.copyWith(color: Nest.partnerBText(context)),
              ),
              Text(
                switch (mode) {
                  _Mode.mine || _Mode.theirs => '$up faces still up',
                  _Mode.join => 'Has chosen',
                  _Mode.waitLock => 'Choosing',
                  _Mode.invited => 'Invited',
                  _ => 'Not invited yet',
                },
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: subStyle,
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: partnerReady ? 1 : 0.35,
          child: GwTray(
            ids: [for (final c in _characters) c.id],
            down: partnerReady && mode != _Mode.join ? theirDown : const {},
            color: Nest.partnerB(context),
          ),
        ),
      ],
    );
  }

  /// The one line that says whose turn it is and what is happening, filled
  /// with that person's colour.
  Widget _banner(BuildContext context, _Mode mode) {
    final colors = context.theme.colors;
    final (text, seat) = _bannerText(mode);
    final bg = switch (seat) {
      0 => Nest.partnerA(context),
      1 => Nest.partnerB(context),
      _ => colors.muted,
    };
    final fg = switch (seat) {
      0 => Nest.n0,
      1 => Nest.n900,
      _ => colors.foreground,
    };
    return Semantics(
      liveRegion: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(18),
        ),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 160),
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.centerLeft,
            children: [...previous, ?current],
          ),
          child: Text(
            text,
            key: ValueKey(text),
            style: Nest.ui(15, 20, FontWeight.w600, color: fg),
          ),
        ),
      ),
    );
  }

  (String, int?) _bannerText(_Mode mode) {
    final p = _partner;
    switch (mode) {
      case _Mode.pick:
        final pick = _byId[_pickId];
        return (
          pick == null
              ? 'Choose the person $p will try to guess.'
              : 'You are ${pick.name}. Invite $p when you are happy with it.',
          null,
        );
      case _Mode.invited:
        return (
          'Waiting for $p to accept. Your person stays hidden until the end.',
          null,
        );
      case _Mode.join:
        final pick = _byId[_pickId];
        return (
          pick == null
              ? '$p has chosen a person. Choose yours, and the first question is yours.'
              : 'You are ${pick.name}. Lock it in to start.',
          null,
        );
      case _Mode.waitLock:
        return ('$p is choosing their person.', 1);
      case _Mode.mine:
        if (_guessing) {
          final aim = _byId[_guessId];
          return (
            aim == null
                ? 'Tap the face you think $p chose.'
                : 'Guess ${aim.name}? A wrong guess loses the match.',
            0,
          );
        }
        if (_asked) {
          return (
            'Flip down the faces that do not fit, then end your turn.',
            0,
          );
        }
        return ('Your turn. Ask $p one question, or guess if you are sure.', 0);
      case _Mode.theirs:
        if (_theirGuessing) {
          final aim = _byId[_theirAim];
          return (
            aim == null
                ? '$p is choosing a face to guess.'
                : '$p is thinking about guessing ${aim.name}.',
            1,
          );
        }
        if (_theirSheetOpen) {
          final draft = _theirDraft;
          return (
            draft == null
                ? '$p is choosing a question.'
                : '$p is about to ask, “${gwAsk(draft, 'your person')}”',
            1,
          );
        }
        return ('$p is taking their turn.', 1);
      default:
        return ('', null);
    }
  }

  Widget _boardArea(BuildContext context, _Mode mode) {
    final colors = context.theme.colors;
    final muted = Nest.ui(
      15,
      21,
      FontWeight.w500,
      color: colors.mutedForeground,
    );
    switch (mode) {
      case _Mode.offline:
        return Center(
          child: Text(
            'Pair with your partner and connect to the server to play Guess Who.',
            textAlign: TextAlign.center,
            style: muted,
          ),
        );
      case _Mode.loading:
        return const Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        );
      case _Mode.failed:
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _loadError ?? 'The faces did not load.',
                textAlign: TextAlign.center,
                style: muted,
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: 180,
                child: GwPill(label: 'Try again', onTap: _loadCharacters),
              ),
            ],
          ),
        );
      case _Mode.over:
        return _reveal(context);
      case _Mode.pick || _Mode.join:
        return GwBoard(
          characters: _characters,
          down: const {},
          ringId: _pickId,
          ringColor: Nest.partnerA(context),
          onTap: _busy ? null : _choose,
        );
      case _Mode.invited || _Mode.waitLock:
        return GwBoard(
          characters: _characters,
          down: const {},
          ringId: _mySecretId,
          ringColor: Nest.partnerA(context),
          faded: true,
        );
      case _Mode.mine || _Mode.theirs:
        final guessing = mode == _Mode.mine && _guessing;
        return GwBoard(
          characters: _characters,
          down: _down,
          ringId: guessing ? _guessId : null,
          ringColor: Nest.partnerA(context),
          onTap: guessing ? _aim : _flip,
        );
    }
  }

  Widget _dock(BuildContext context, _Mode mode) {
    final p = _partner;
    Widget pad(Widget child) =>
        Padding(padding: const EdgeInsets.only(top: 12), child: child);
    switch (mode) {
      case _Mode.pick:
        return pad(
          GwPill(
            label: _pickId == null ? 'Choose a face first' : 'Invite $p',
            busy: _busy,
            onTap: _pickId == null ? null : _invite,
          ),
        );
      case _Mode.join:
        final pick = _byId[_pickId];
        return pad(
          GwPill(
            label: pick == null
                ? 'Choose a face first'
                : 'Lock in ${pick.name}',
            busy: _busy,
            onTap: pick == null ? null : _lockIn,
          ),
        );
      case _Mode.invited:
        return pad(
          GwPill(
            label: 'Cancel invite',
            primary: false,
            onTap: () async {
              await _link?.cancel();
              _toast('Invite cancelled.');
            },
          ),
        );
      case _Mode.mine:
        return pad(_myTurnDock(context));
      case _Mode.theirs:
        return pad(_theirTurnDock(context));
      case _Mode.over:
        return pad(
          GwPill(
            label: _link?.status == 'finished'
                ? 'Play again'
                : 'Start a new game',
            onTap: _rematch,
          ),
        );
      default:
        return const SizedBox(width: double.infinity);
    }
  }

  Widget _myTurnDock(BuildContext context) {
    if (_guessing) {
      final aim = _byId[_guessId];
      return Row(
        children: [
          Expanded(
            child: GwPill(label: 'Cancel', primary: false, onTap: _cancelGuess),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: GwPill(
              label: aim == null ? 'Pick a face' : 'Guess ${aim.name}',
              busy: _busy,
              fill: aim == null ? null : Nest.partnerA(context),
              onTap: aim == null ? null : _guess,
            ),
          ),
        ],
      );
    }
    final last = _asked ? _lastAsk(_mySlot) : null;
    final misfits = last == null
        ? 0
        : _characters
              .where(
                (c) =>
                    !_down.contains(c.id) &&
                    gwMatches(c, last.question!) != last.answer,
              )
              .length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (last != null) ...[
          _AnswerLine(
            question: gwAsk(last.question!, 'their person'),
            answer: last.answer!,
          ),
          if (misfits > 0) ...[
            const SizedBox(height: 8),
            GwPill(
              label: misfits == 1
                  ? 'Flip down the 1 face that does not fit'
                  : 'Flip down the $misfits faces that do not fit',
              primary: false,
              onTap: () => _flipMisfits(last.question!, last.answer!),
            ),
          ],
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            Expanded(
              child: GwPill(
                label: 'Guess',
                primary: false,
                onTap: _busy ? null : _startGuess,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: _asked
                  ? GwPill(label: 'End turn', busy: _busy, onTap: _endTurn)
                  : GwPill(label: 'Ask a question', busy: _busy, onTap: _ask),
            ),
          ],
        ),
      ],
    );
  }

  Widget _theirTurnDock(BuildContext context) {
    final colors = context.theme.colors;
    final last = _lastAsk(1 - _mySlot);
    final me = _mySecret;
    if (last == null || me == null) {
      return Text(
        'Tap any face to flip it down or lift it back up.',
        textAlign: TextAlign.center,
        style: Nest.ui(14, 19, FontWeight.w500, color: colors.mutedForeground),
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 14, 10),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            height: 34 * gwTileAspect,
            child: GwTile(character: me, nameSize: 7),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '$_partner asked, “${gwAsk(last.question!, 'your person')}” '
              '${me.name} said ${last.answer! ? 'yes' : 'no'}.',
              style: Nest.ui(14, 19, FontWeight.w600, color: colors.foreground),
            ),
          ),
        ],
      ),
    );
  }

  Widget _reveal(BuildContext context) {
    final colors = context.theme.colors;
    final link = _link;
    final p = _partner;
    final mine = _byId[_revealed(_mySlot) ?? _mySecretId];
    final theirs = _byId[_revealed(1 - _mySlot)];
    final actions = _actions;
    final guess = actions.isNotEmpty && !actions.last.isAsk
        ? actions.last
        : null;
    final guessed = _byId[guess?.characterId];
    final byMe = guess?.player == _mySlot;

    String headline;
    String detail;
    if (link?.status == 'declined') {
      headline = '$p turned down the invite.';
      detail = 'Choose a person and send a new one whenever you like.';
    } else if (link?.status == 'cancelled') {
      headline = 'The invite was cancelled.';
      detail = 'Choose a person and send a new one whenever you like.';
    } else if (guess != null && byMe && guess.correct!) {
      headline =
          'You found ${theirs?.name ?? guessed?.name ?? 'their person'}.';
      detail = 'That was $p’s person, so this match is yours.';
    } else if (guess != null && byMe) {
      headline = theirs == null
          ? '${guessed?.name ?? 'That face'} was the wrong guess.'
          : 'It was ${theirs.name}, not ${guessed?.name ?? 'that face'}.';
      detail = 'A wrong guess ends the match, so $p takes this one.';
    } else if (guess != null && guess.correct!) {
      headline = '$p found ${mine?.name ?? 'your person'}.';
      detail = 'They guessed your person, so this match is theirs.';
    } else if (guess != null) {
      headline = '$p guessed ${guessed?.name ?? 'a face'} and missed.';
      detail = 'A wrong guess ends the match, so this one is yours.';
    } else if (theirs == null) {
      headline = 'The match ended early.';
      detail = 'It finished before you had both chosen a person.';
    } else {
      headline = link?.iWon == true
          ? '$p resigned the match.'
          : 'You resigned the match.';
      detail = 'Here are the two people you were looking for.';
    }
    final asks = actions.where((a) => a.isAsk);
    final myAsks = asks.where((a) => a.player == _mySlot).length;
    final theirAsks = asks.length - myAsks;

    return LayoutBuilder(
      builder: (context, box) {
        final tileW = ((box.maxWidth - 20) / 2).clamp(80.0, 150.0);
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  headline,
                  textAlign: TextAlign.center,
                  style: Nest.display(
                    28,
                    32,
                    FontWeight.w800,
                    color: colors.foreground,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  detail,
                  textAlign: TextAlign.center,
                  style: Nest.ui(
                    15,
                    21,
                    FontWeight.w500,
                    color: colors.mutedForeground,
                  ),
                ),
                if (mine != null || theirs != null) ...[
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (mine != null)
                        _RevealTile(
                          character: mine,
                          caption: 'You were ${mine.name}',
                          color: Nest.partnerA(context),
                          textColor: Nest.partnerAText(context),
                          width: tileW,
                          delay: const Duration(milliseconds: 250),
                        ),
                      if (mine != null && theirs != null)
                        const SizedBox(width: 20),
                      if (theirs != null)
                        _RevealTile(
                          character: theirs,
                          caption: '$p was ${theirs.name}',
                          color: Nest.partnerB(context),
                          textColor: Nest.partnerBText(context),
                          width: tileW,
                          delay: const Duration(milliseconds: 650),
                        ),
                    ],
                  ),
                ],
                if (asks.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text(
                    'You asked ${_count(myAsks)} and $p asked ${_count(theirAsks)}.',
                    textAlign: TextAlign.center,
                    style: Nest.ui(
                      14,
                      19,
                      FontWeight.w500,
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  static String _count(int n) => n == 1 ? '1 question' : '$n questions';
}

/// A stand-in for the back of a tile before a person is chosen.
const _blank = GuessWhoCharacter(
  id: '',
  name: '',
  gender: 'female',
  skin: 'light',
  hair: 'short',
  hairColour: 'black',
  eyes: 'brown',
  glasses: false,
  headwear: false,
  earrings: false,
  facialHair: 'none',
);

class _TopBar extends StatelessWidget {
  const _TopBar({required this.onMenu});
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return SizedBox(
      height: 40,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Text(
            'Guess Who?',
            style: Nest.display(
              21,
              26,
              FontWeight.w800,
              color: colors.foreground,
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Semantics(
              button: true,
              label: 'Back to Games',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  Feel.play(Sfx.back);
                  Navigator.of(context).maybePop();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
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
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Semantics(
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
                  child: Icon(
                    Icons.more_horiz,
                    size: 22,
                    color: colors.foreground,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The answer to my question this turn, large enough to read at a glance.
class _AnswerLine extends StatelessWidget {
  const _AnswerLine({required this.question, required this.answer});
  final String question;
  final bool answer;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutBack,
      builder: (context, t, child) => Transform.scale(
        scale: 0.92 + 0.08 * t,
        child: Opacity(opacity: t.clamp(0, 1), child: child),
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: BoxDecoration(
          color: colors.muted,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                question,
                style: Nest.ui(
                  15,
                  20,
                  FontWeight.w600,
                  color: colors.foreground,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              answer ? 'Yes' : 'No',
              style: Nest.display(
                30,
                34,
                FontWeight.w800,
                color: colors.foreground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One of the two secret people at the end, turning face up after [delay].
class _RevealTile extends StatefulWidget {
  const _RevealTile({
    required this.character,
    required this.caption,
    required this.color,
    required this.textColor,
    required this.width,
    required this.delay,
  });
  final GuessWhoCharacter character;
  final String caption;
  final Color color;
  final Color textColor;
  final double width;
  final Duration delay;

  @override
  State<_RevealTile> createState() => _RevealTileState();
}

class _RevealTileState extends State<_RevealTile> {
  bool _down = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.delay, () {
      if (!mounted) return;
      Feel.play(Sfx.flip, haptic: false);
      setState(() => _down = false);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.width,
      child: Column(
        children: [
          SizedBox(
            width: widget.width,
            height: widget.width * gwTileAspect,
            child: GwTile(
              character: widget.character,
              down: _down,
              ring: widget.color,
              nameSize: (widget.width * 0.11).clamp(11.0, 16.0),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            widget.caption,
            textAlign: TextAlign.center,
            style: Nest.ui(15, 19, FontWeight.w700, color: widget.textColor),
          ),
        ],
      ),
    );
  }
}
