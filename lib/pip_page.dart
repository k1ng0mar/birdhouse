import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'economy.dart';
import 'pip_bird.dart';
import 'session.dart';
import 'shop_page.dart';
import 'theme.dart';
import 'ui_kit.dart';

const _freezesMax = 2;

/// Pip: a place to play with the bird, and the facts behind him. He is
/// fed for real by the two of you showing up, which sets his level, his
/// streak and his mood; the seed and play buttons here are only for fun
/// and change nothing on the server. His name is shared: both partners
/// agree before it changes.
/// Pushed route, so no nav bar inside.
class PipPage extends StatefulWidget {
  const PipPage({super.key});

  @override
  State<PipPage> createState() => _PipPageState();
}

class _PipPageState extends State<PipPage> {

  /// Every trick he knows, in the order the page lists them.
  static const _tricks = [
    ('Wave', PipAction.wave),
    ('Hop', PipAction.hop),
    ('Fly a loop', PipAction.fly),
    ('Spin', PipAction.spin),
    ('Dance', PipAction.dance),
    ('Catch a coin', PipAction.coin),
    ('Level up', PipAction.levelUp),
    ('Look around', PipAction.lookAround),
    ('Bounce', PipAction.happyBounce),
    ('Blush', PipAction.blush),
    ('Nap', PipAction.doze),
    ('Get a fright', PipAction.surprised),
    ('Huff', PipAction.angry),
    ('Sulk', PipAction.sadDroop),
    ('Ask for food', PipAction.hungry),
    ('Pat his belly', PipAction.full),
    ('Shiver', PipAction.shiver),
  ];

  /// What Play cycles through, shuffled, so it rarely repeats.
  static const _games = [
    PipAction.fly,
    PipAction.spin,
    PipAction.dance,
    PipAction.coin,
    PipAction.wave,
    PipAction.happyBounce,
  ];

  final _pip = PipController();
  final List<PipAction> _bag = [];

  /// The agreed name; reads from the couple's shared state so both
  /// phones always show the same bird.
  String get _name => eco.petName;
  bool _fedSpark = false;
  bool _fedNote = false;
  bool _fedDrawing = false;
  StreakInfo? _streak;
  bool _busy = false;
  String? _error;

  /// A passing line after he does something, then back to his mood.
  String? _reaction;
  Timer? _reactionTimer;

  /// Last seen level and coin total, so a rise while the page is open
  /// gets its own celebration instead of passing unnoticed.
  int? _seenLevel;
  int? _seenCoins;

  /// Next freeze lands at this streak length.
  int get _nextFreezeAt => ((Couple.streak ~/ 7) + 1) * 7;

  /// The house level from Coins (both partners' combined XP); falls
  /// back to the streak-derived level when there is no server data yet.
  int get _level => eco.summary?.pip.level ?? (1 + (Couple.streak ~/ 7));

  PipMood get _mood {
    if (_fedSpark && _fedNote && _fedDrawing) return PipMood.full;
    if (_streak?.repairAvailableToday == true) return PipMood.hungry;
    return PipMood.happy;
  }

  /// Worn accessory from the house wardrobe (bought in the shop).
  PipAccessory get _accessory => switch (eco.summary?.pipAccessory) {
    'acc:scarf' => PipAccessory.scarf,
    'acc:hat' => PipAccessory.hat,
    'acc:glasses' => PipAccessory.glasses,
    'acc:backpack' => PipAccessory.backpack,
    'acc:crown' => PipAccessory.crown,
    _ => PipAccessory.none,
  };

  String? get _habitat => eco.summary?.pipHabitat;

  bool get _night => _habitat == 'hab:night';

  /// The dot beside his mood: cool when he is content, warm when he wants
  /// something, red when he huffs. Readable on both the day and night nests.
  Color _moodTone(PipMood mood, {required bool night}) => switch (mood) {
    PipMood.full => night ? Nest.citron : Nest.citronDeep,
    PipMood.hungry || PipMood.excited || PipMood.levelUp =>
      night ? Nest.tangerineDark : Nest.tangerineBase,
    PipMood.angry => night ? Nest.redDark : Nest.red,
    PipMood.sad || PipMood.sick || PipMood.sleepy => Nest.n400,
    _ => night ? Nest.cobaltDark : Nest.cobalt,
  };

  /// One line, always in step with his face.
  String get _statusLine => switch (_mood) {
    PipMood.full => 'Full belly, and very pleased about it.',
    PipMood.hungry => 'He is hoping for a seed today.',
    _ => 'He is happy to see you.',
  };

  @override
  void initState() {
    super.initState();
    _noteEco();
    if (api.configured) {
      _load();
      eco.addListener(_onEco);
      if (Couple.paired && !eco.ready) eco.refresh();
    }
  }

  @override
  void dispose() {
    _reactionTimer?.cancel();
    eco.removeListener(_onEco);
    super.dispose();
  }

  void _onEco() {
    if (!mounted) return;
    final level = _seenLevel;
    final coins = _seenCoins;
    _noteEco();
    if (level != null && (_seenLevel ?? level) > level) {
      _pip.play(PipAction.levelUp);
      _react('$_name reached level $_seenLevel.');
    } else if (coins != null && (_seenCoins ?? coins) > coins) {
      _pip.play(PipAction.coin);
      _react('Coins came in, and he caught one.');
    }
    setState(() {});
  }

  void _noteEco() {
    final s = eco.summary;
    if (s == null) return;
    _seenLevel = s.pip.level;
    _seenCoins = s.coinsYou + s.coinsPartner + s.coinsHouse;
  }

  void _react(String line) {
    _reactionTimer?.cancel();
    setState(() => _reaction = line);
    _reactionTimer = Timer(const Duration(milliseconds: 3200), () {
      if (mounted) setState(() => _reaction = null);
    });
  }

  /// Touch on the bird itself: one line per kind of reaction.
  void _onTouch(PipAction action) => _react(switch (action) {
    PipAction.petted => 'He loves a good scratch.',
    PipAction.hop => 'Up he goes, and back down again.',
    PipAction.drop => 'Back on his own two feet.',
    _ => 'He felt that one.',
  });

  void _feed() {
    _pip.play(PipAction.eat);
    _react('Three seeds, gone in three pecks.');
  }

  void _playWithHim() {
    if (_bag.isEmpty) _bag.addAll(List.of(_games)..shuffle());
    final next = _bag.removeLast();
    _pip.play(next);
    _react(switch (next) {
      PipAction.fly => 'He flew a little loop for you.',
      PipAction.spin => 'A full spin, and he landed it.',
      PipAction.dance => 'He has his own moves.',
      PipAction.coin => 'He caught the coin on the way down.',
      PipAction.wave => 'He is waving hello.',
      _ => 'He could do this all day.',
    });
  }

  /// Wardrobe sheet: equip anything the house owns, or go to the shop.
  Future<void> _openWardrobe() async {
    final owned = eco.ownedPipItems;
    final picked = await showAppSheet<Object>(
      context,
      builder: (context) {
        final colors = context.theme.colors;
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(
                'His wardrobe',
                body: owned.isEmpty
                    ? 'There is nothing in his wardrobe yet. Buy an '
                          'accessory or a habitat in the shop, or ask your '
                          'partner to gift you one.'
                    : 'Tap something to put it on him.',
              ),
              const SizedBox(height: 8),
              if (owned.isNotEmpty)
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final item in owned)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: item.equipped
                              ? null
                              : () => Navigator.of(context).pop(item),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.title,
                                        style: Nest.ui(
                                          17,
                                          22,
                                          item.equipped
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color: colors.foreground,
                                        ),
                                      ),
                                      Text(
                                        item.equipped
                                            ? 'He is wearing this now.'
                                            : item.description,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: Nest.ui(
                                          14,
                                          19,
                                          FontWeight.w500,
                                          color: colors.mutedForeground,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (item.equipped)
                                  Icon(Icons.check, color: colors.foreground),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 14),
              AppButton(
                'Visit the shop',
                primary: owned.isEmpty,
                onTap: () => Navigator.of(context).pop('shop'),
              ),
            ],
          ),
        );
      },
    );
    if (!mounted) return;
    if (picked == 'shop') {
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const ShopPage()));
      return;
    }
    if (picked is! ShopItem) return;
    final isAcc = picked.grant.startsWith('acc:');
    final s = eco.summary;
    try {
      await eco.equipPip(
        accessory: isAcc ? picked.grant : s?.pipAccessory,
        habitat: isAcc ? s?.pipHabitat : picked.grant,
      );
    } catch (e) {
      if (mounted) {
        showAppToast(
          context,
          e is ApiException ? e.message : 'That did not change. Try again.',
        );
      }
    }
  }

  bool _isToday(DateTime? at) {
    if (at == null) return false;
    final now = DateTime.now();
    return at.year == now.year && at.month == now.month && at.day == now.day;
  }

  Future<void> _load() async {
    // Read everything first, then commit once: four separate setStates made
    // his mood hop through intermediate states while the page loaded.
    StreakInfo? streak;
    var fedSpark = false;
    var fedNote = false;
    var fedDrawing = false;
    try {
      streak = await api.streak();
    } catch (_) {
      // Streak display falls back to the last known /v1/me values.
    }
    try {
      final spark = await api.sparkToday();
      fedSpark = spark.myAnswer != null && spark.partnerAnswered;
    } catch (_) {
      // Not fed by the Spark yet.
    }
    try {
      final notes = await api.notes();
      fedNote = notes.any((n) => _isToday(n.createdAt));
    } catch (_) {
      // Same.
    }
    try {
      final drawings = await api.drawings();
      fedDrawing = drawings.any((d) => _isToday(d.createdAt));
    } catch (_) {
      // Same.
    }
    if (!mounted) return;
    setState(() {
      if (streak != null) _streak = streak;
      _fedSpark = fedSpark;
      _fedNote = fedNote;
      _fedDrawing = fedDrawing;
    });
  }

  Future<void> _repair() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final streak = await api.streakRepair();
      if (mounted) setState(() => _streak = streak);
      await Session.refresh();
      _pip.play(PipAction.happyBounce);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is ApiException
              ? e.message
              : 'The repair did not go through. Try again in a moment.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Propose a name, or accept the partner's pending one. Nothing changes
  /// until the other partner agrees, so both phones always agree.
  Future<void> _rename() async {
    final proposal = eco.petProposal;
    final mine = eco.petProposalMine;
    final partner = Couple.partnerName;
    final String body;
    if (proposal == null) {
      body = 'The name changes only when your partner accepts.';
    } else if (mine) {
      body = 'You suggested "$proposal". Waiting for $partner to accept. '
          'Saving again replaces it.';
    } else {
      body = 'Your partner wants to call him "$proposal". Save to accept, '
          'or type a different name to suggest back.';
    }
    final next = await promptSheet(
      context,
      title: 'His name',
      body: body,
      hint: _name,
      initial: proposal ?? _name,
      action: 'Save',
      maxLength: 20,
    );
    if (next == null || !mounted) return;
    final trimmed = next.trim();
    if (trimmed.isEmpty) return;
    try {
      if (proposal != null && !mine && trimmed == proposal.trim()) {
        await api.acceptPetName();
      } else {
        await api.proposePetName(trimmed);
      }
      await eco.refresh();
      _pip.play(PipAction.wave);
    } catch (e) {
      if (mounted) {
        showAppToast(
          context,
          e is ApiException ? e.message : 'That did not go through. Try again.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final habitat = _habitat;
    final night = _night;
    final fixedScene = habitat == 'hab:garden' || habitat == 'hab:sea';
    final stageText = night
        ? Nest.n0
        : fixedScene
        ? Nest.n900
        : colors.foreground;
    final stageMuted = night
        ? Nest.n300
        : fixedScene
        ? Nest.n600
        : colors.mutedForeground;
    final mood = _mood;
    final pipLevel = eco.summary?.pip;
    final chipBg = stageText.withValues(alpha: night ? 0.12 : 0.06);
    final sceneDark =
        night ||
        (!fixedScene && Theme.of(context).brightness == Brightness.dark);
    final fedBy = [
      (
        'Daily Spark answered',
        '${Couple.selfName} + ${Couple.partnerName}',
        _fedSpark,
      ),
      ('A love note sent today', 'Either of you', _fedNote),
      ('A drawing sent today', 'Either of you', _fedDrawing),
    ];
    final fedCount = fedBy.where((f) => f.$3).length;
    final days = Couple.streak == 1 ? '1 day' : '${Couple.streak} days';
    final line = _reaction ?? _statusLine;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          children: [
            _backLink(context, colors),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: Text(
                    _name,
                    style: Nest.display(
                      40,
                      44,
                      FontWeight.w800,
                      color: colors.foreground,
                    ),
                  ),
                ),
                _textLink(
                  eco.petProposal != null && !eco.petProposalMine
                      ? 'Accept'
                      : 'Rename',
                  colors,
                  _rename,
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              'Your bird, fed by the two of you showing up each day.',
              style: Nest.ui(
                15,
                20,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 20),
            Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(28)),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _HabitatBackdrop(habitat: habitat, dark: sceneDark),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            _stageChip(
                              icon: _habitatIcon(habitat),
                              label: _habitatLabel(habitat),
                              background: chipBg,
                              foreground: stageText,
                            ),
                            const Spacer(),
                            _stageChip(
                              dot: _moodTone(mood, night: night),
                              label: mood.label,
                              background: chipBg,
                              foreground: stageText,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        PipBird(
                          size: 214,
                          mood: mood,
                          accessory: _accessory,
                          controller: _pip,
                          onReact: _onTouch,
                        ),
                        const SizedBox(height: 8),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 240),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, animation) =>
                              FadeTransition(
                                opacity: animation,
                                child: SlideTransition(
                                  position: Tween<Offset>(
                                    begin: const Offset(0, 0.3),
                                    end: Offset.zero,
                                  ).animate(animation),
                                  child: child,
                                ),
                              ),
                          child: Container(
                            key: ValueKey(line),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: stageText.withValues(
                                alpha: night ? 0.12 : 0.07,
                              ),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: stageText.withValues(alpha: 0.10),
                              ),
                            ),
                            child: Text(
                              line,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: Nest.ui(
                                15,
                                20,
                                FontWeight.w700,
                                color: stageText,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Level $_level · $days streak',
                          textAlign: TextAlign.center,
                          style: Nest.ui(
                            14,
                            18,
                            FontWeight.w700,
                            color: stageText,
                          ),
                        ),
                        if (pipLevel != null) ...[
                          const SizedBox(height: 8),
                          TweenAnimationBuilder<double>(
                            tween: Tween<double>(
                              begin: 0.0,
                              end: pipLevel.progress,
                            ),
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 520),
                            curve: Curves.easeOutCubic,
                            builder: (context, value, _) => _xpBar(
                              value,
                              stageText,
                              stageText.withValues(alpha: 0.14),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            '${pipLevel.title} · ${pipLevel.intoLevel}'
                            '/${pipLevel.xpForNext} XP',
                            textAlign: TextAlign.center,
                            style: Nest.ui(
                              12,
                              16,
                              FontWeight.w600,
                              color: stageMuted,
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Text(
                              'Fed today',
                              style: Nest.ui(
                                12,
                                16,
                                FontWeight.w700,
                                color: stageMuted,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              '$fedCount of 3',
                              style: Nest.ui(
                                12,
                                16,
                                FontWeight.w700,
                                color: stageText,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        // Belly in three segments, one per way he gets fed.
                        // They fill in step with his face rather than jumping.
                        Row(
                          children: [
                            for (var i = 0; i < 3; i++) ...[
                              if (i > 0) const SizedBox(width: 6),
                              Expanded(
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 340),
                                  curve: Curves.easeOutCubic,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: i < fedCount
                                        ? stageText
                                        : stageText.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(child: AppButton('Give him a seed', onTap: _feed)),
                const SizedBox(width: 10),
                Expanded(
                  child: AppButton(
                    'Play with him',
                    primary: false,
                    onTap: _playWithHim,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Tap him, hold him to pet him, double tap to make him hop, '
              'or drag him around and let go.',
              style: Nest.ui(
                14,
                19,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'Things he can do',
              style: Nest.display(
                22,
                27,
                FontWeight.w700,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (label, action) in _tricks)
                  _trick(label, colors, () => _pip.play(action)),
              ],
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 24,
              children: [
                _textLink('Open his wardrobe', colors, _openWardrobe),
                _textLink(
                  'Visit the shop',
                  colors,
                  () => Navigator.of(
                    context,
                  ).push(MaterialPageRoute(builder: (_) => const ShopPage())),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Text(
              'Fed today by showing up',
              style: Nest.display(
                22,
                27,
                FontWeight.w700,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 8),
            for (final (label, who, fed) in fedBy) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeOutCubic,
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: fed ? colors.foreground : colors.muted,
                        shape: BoxShape.circle,
                      ),
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        child: Icon(
                          fed ? Icons.check : Icons.remove,
                          key: ValueKey(fed),
                          size: 17,
                          color: fed
                              ? colors.background
                              : colors.mutedForeground,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        label,
                        style: Nest.ui(
                          17,
                          22,
                          FontWeight.w500,
                          color: colors.foreground,
                        ),
                      ),
                    ),
                    Text(
                      who,
                      style: Nest.ui(
                        15,
                        20,
                        FontWeight.w500,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: colors.border),
            ],
            const SizedBox(height: 28),
            Text(
              'Streak safety',
              style: Nest.display(
                22,
                27,
                FontWeight.w700,
                color: colors.foreground,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                for (var i = 0; i < _freezesMax; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 320),
                    curve: Curves.easeOutCubic,
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: i < Couple.freezes
                          ? Nest.streakColor(context)
                          : colors.background,
                      shape: BoxShape.circle,
                      border: Border.all(color: colors.border),
                    ),
                    child: TweenAnimationBuilder<Color?>(
                      tween: ColorTween(
                        end: i < Couple.freezes
                            ? Nest.citronDeep
                            : colors.mutedForeground,
                      ),
                      duration: const Duration(milliseconds: 320),
                      curve: Curves.easeOutCubic,
                      builder: (context, color, child) => Icon(
                        Icons.ac_unit,
                        size: 20,
                        color: color ?? colors.mutedForeground,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    '${Couple.freezes} of $_freezesMax freezes banked',
                    style: Nest.ui(
                      17,
                      22,
                      FontWeight.w700,
                      color: colors.foreground,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _rule(
              colors,
              'A freeze banks every 7 days together, up to $_freezesMax. '
              'The next one lands at a $_nextFreezeAt day streak.',
            ),
            _rule(
              colors,
              'Miss a day and $_name auto-uses a freeze. He goes sleepy '
              'by the door and the streak holds.',
            ),
            _rule(
              colors,
              'No freeze left? Repair it the next day: answer the Daily '
              'Spark and do one shared thing together.',
              last: _streak?.repairAvailableToday != true && _error == null,
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  _error!,
                  style: Nest.ui(
                    14,
                    19,
                    FontWeight.w500,
                    color: colors.destructive,
                  ),
                ),
              ),
            if (_streak?.repairAvailableToday == true) ...[
              const SizedBox(height: 12),
              AppButton('Repair the streak', busy: _busy, onTap: _repair),
            ],
            const SizedBox(height: 28),
            Text(
              '$_name lives on your widget. Miss a day and he waits by the '
              'door for you. He never starves, and nobody gets blamed. He '
              'is just glad when you show up.',
              style: Nest.ui(
                15,
                21,
                FontWeight.w500,
                color: colors.mutedForeground,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stageChip({
    IconData? icon,
    Color? dot,
    required String label,
    required Color background,
    required Color foreground,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: foreground.withValues(alpha: 0.12)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) Icon(icon, size: 13, color: foreground),
          if (dot != null)
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
            ),
          if (icon != null || dot != null) const SizedBox(width: 5),
          Text(
            label,
            style: Nest.ui(11, 14, FontWeight.w700, color: foreground),
          ),
        ],
      ),
    );
  }

  Widget _xpBar(double progress, Color fill, Color track) {
    final f = progress.clamp(0.0, 1.0).toDouble();
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: 6,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: track),
            if (f > 0)
              Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: f,
                  heightFactor: 1,
                  child: ColoredBox(color: fill),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _trick(String label, FColors colors, VoidCallback onTap) {
    return Semantics(
      button: true,
      label: label,
      child: Pressable(
        onTap: onTap,
        dip: 0.94,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: colors.muted,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: Nest.ui(15, 19, FontWeight.w600, color: colors.foreground),
          ),
        ),
      ),
    );
  }

  Widget _textLink(String label, FColors colors, VoidCallback onTap) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(
            label,
            style: Nest.ui(15, 20, FontWeight.w700, color: colors.foreground),
          ),
        ),
      ),
    );
  }

  Widget _rule(FColors colors, String text, {bool last = false}) {
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 10),
      child: Text(
        text,
        style: Nest.ui(15, 21, FontWeight.w500, color: colors.mutedForeground),
      ),
    );
  }
}

Widget _backLink(BuildContext context, FColors colors) {
  return Semantics(
    button: true,
    label: 'Back to Profile',
    child: GestureDetector(
      onTap: () => Navigator.of(context).pop(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.chevron_left, size: 20, color: colors.mutedForeground),
          Text(
            'Profile',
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
  );
}

String _habitatLabel(String? habitat) => switch (habitat) {
  'hab:night' => 'Night nest',
  'hab:garden' => 'Garden',
  'hab:sea' => 'Sea',
  _ => 'Nest',
};

IconData _habitatIcon(String? habitat) => switch (habitat) {
  'hab:night' => Icons.nightlight_round,
  'hab:garden' => Icons.eco,
  'hab:sea' => Icons.waves,
  _ => Icons.home,
};

/// A slowly moving scene behind Pip, matched to his habitat. Painted here so
/// the bird stays the sharp subject while the room around him feels alive.
class _HabitatBackdrop extends StatefulWidget {
  final String? habitat;
  final bool dark;
  const _HabitatBackdrop({required this.habitat, required this.dark});

  @override
  State<_HabitatBackdrop> createState() => _HabitatBackdropState();
}

class _HabitatBackdropState extends State<_HabitatBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _scene = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 18),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _scene.stop();
      _scene.value = 0.35;
    } else if (!_scene.isAnimating) {
      _scene.repeat();
    }
  }

  @override
  void dispose() {
    _scene.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _HabitatPainter(
      habitat: widget.habitat,
      dark: widget.dark,
      animation: _scene,
    ),
  );
}

class _HabitatPainter extends CustomPainter {
  final String? habitat;
  final bool dark;
  final Animation<double> animation;

  _HabitatPainter({
    required this.habitat,
    required this.dark,
    required this.animation,
  }) : super(repaint: animation);

  static const _tau = math.pi * 2;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final t = animation.value;
    Color top;
    Color bottom;
    if (habitat == 'hab:night') {
      top = const Color(0xFF0C0C18);
      bottom = const Color(0xFF22244F);
    } else if (habitat == 'hab:garden') {
      top = const Color(0xFFEEFAF0);
      bottom = const Color(0xFFC5E8D1);
    } else if (habitat == 'hab:sea') {
      top = const Color(0xFFEEF3FF);
      bottom = const Color(0xFFC2D5FF);
    } else if (dark) {
      top = Nest.n800;
      bottom = Nest.n900;
    } else {
      top = const Color(0xFFFCF6E8);
      bottom = const Color(0xFFF1E3C5);
    }
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, bottom],
        ).createShader(rect),
    );
    if (habitat == 'hab:night') {
      _night(canvas, size, t);
    } else if (habitat == 'hab:garden') {
      _garden(canvas, size, t);
    } else if (habitat == 'hab:sea') {
      _sea(canvas, size, t);
    } else {
      _nest(canvas, size, t);
    }
  }

  void _glow(
    Canvas canvas,
    Offset center,
    double radius,
    Color color,
    double alpha,
  ) {
    if (alpha <= 0.001) return;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: alpha),
            color.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
  }

  void _nest(Canvas canvas, Size size, double t) {
    final w = size.width;
    final h = size.height;
    _glow(
      canvas,
      Offset(w * 0.16, h * 0.14),
      w * 0.45,
      Nest.citron,
      dark ? 0.10 : 0.28,
    );
    canvas.drawOval(
      Rect.fromLTRB(-w * 0.15, h * 0.86, w * 1.15, h * 1.45),
      Paint()
        ..color = (dark ? Nest.n950 : const Color(0xFFE6D3AE))
            .withValues(alpha: 0.55),
    );
    for (var i = 0; i < 7; i++) {
      final k = (t + i / 7) % 1;
      final x = w * (0.06 + (i * 0.29) % 0.88) + math.sin(k * _tau + i) * 12;
      final y = h * (1.06 - k * 0.95);
      final a =
          math.sin(k * math.pi).clamp(0.0, 1.0).toDouble() *
          (dark ? 0.26 : 0.20);
      final color = i.isEven ? Nest.tangerineBase : Nest.cobalt;
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(k * 2.4 + i * 0.8);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: 5, height: 10),
        Paint()..color = color.withValues(alpha: a),
      );
      canvas.restore();
    }
  }

  void _garden(Canvas canvas, Size size, double t) {
    final w = size.width;
    final h = size.height;
    _glow(canvas, Offset(w * 0.84, h * 0.16), 46, Nest.citron, 0.35);
    canvas.drawCircle(
      Offset(w * 0.84, h * 0.16),
      17,
      Paint()..color = Nest.citron.withValues(alpha: 0.9),
    );
    for (var i = 0; i < 3; i++) {
      final x = (((i * 0.42 + t * 0.08) % 1.3) - 0.15) * w;
      final y = h * (0.13 + (i % 2) * 0.10);
      final paint = Paint()..color = Nest.n0.withValues(alpha: 0.55);
      canvas.drawCircle(Offset(x, y), 13, paint);
      canvas.drawCircle(Offset(x + 15, y + 4), 10, paint);
      canvas.drawCircle(Offset(x - 14, y + 4), 9, paint);
    }
    for (var i = 0; i < 7; i++) {
      final k = (t * 1.1 + i / 7) % 1;
      final x = w * (0.04 + ((i * 0.17) % 0.92)) + math.sin(k * _tau + i) * 14;
      final y = h * (0.10 + k * 0.78);
      final a = math.sin(k * math.pi).clamp(0.0, 1.0).toDouble() * 0.35;
      final color = i.isEven ? Nest.green : Nest.tangerineBase;
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(k * 3 + i);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: 5, height: 11),
        Paint()..color = color.withValues(alpha: a),
      );
      canvas.restore();
    }
    final grass = Paint()
      ..color = Nest.green.withValues(alpha: 0.30)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    for (double x = 6; x < w; x += 16) {
      final sway = math.sin(t * _tau + x * 0.05) * 4;
      canvas.drawPath(
        Path()
          ..moveTo(x, h)
          ..quadraticBezierTo(x + sway * 0.3, h - 9, x + sway, h - 16),
        grass,
      );
    }
  }

  void _sea(Canvas canvas, Size size, double t) {
    final w = size.width;
    final h = size.height;
    for (var i = 0; i < 12; i++) {
      final k = (t * 1.3 + i / 12) % 1;
      final x = w * ((i * 0.137 + 0.07) % 1) + math.sin(k * _tau * 2 + i) * 9;
      final y = h * (1.05 - k);
      final r = 2.0 + (i % 4) * 1.2;
      final a = (1 - k * 0.4) * 0.55;
      canvas.drawCircle(
        Offset(x, y),
        r,
        Paint()..color = Nest.n0.withValues(alpha: a * 0.35),
      );
      canvas.drawCircle(
        Offset(x, y),
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = Nest.n0.withValues(alpha: a),
      );
    }
    _wave(canvas, size, 0.86, 5, t * 1.6, Nest.n0.withValues(alpha: 0.45));
    _wave(
      canvas,
      size,
      0.93,
      6,
      1.8 + t * 1.6,
      const Color(0xFF9DB9F5).withValues(alpha: 0.5),
    );
  }

  void _wave(
    Canvas canvas,
    Size size,
    double base,
    double amp,
    double phase,
    Color color,
  ) {
    final h = size.height;
    final w = size.width;
    final y = h * base;
    final path = Path()
      ..moveTo(0, h)
      ..lineTo(0, y);
    for (double x = 0; x <= w; x += 4) {
      path.lineTo(x, y + math.sin((x / w) * _tau * 1.4 + phase) * amp);
    }
    path
      ..lineTo(w, h)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _night(Canvas canvas, Size size, double t) {
    final w = size.width;
    final h = size.height;
    for (var i = 0; i < 26; i++) {
      final x = w * ((i * 0.37 + 0.07) % 1);
      final y = h * ((i * 0.23 + 0.04) % 0.7);
      final tw = 0.5 + 0.5 * math.sin(t * _tau * 2 + i * 1.9);
      final r = 0.8 + (i % 3) * 0.5;
      canvas.drawCircle(
        Offset(x, y),
        r,
        Paint()..color = Nest.n0.withValues(alpha: 0.25 + 0.5 * tw),
      );
    }
    final c = Offset(w * 0.83, h * 0.16);
    _glow(canvas, c, 42, Nest.citron, 0.18);
    final moon = Path.combine(
      PathOperation.difference,
      Path()..addOval(Rect.fromCircle(center: c, radius: 17)),
      Path()..addOval(Rect.fromCircle(center: c + const Offset(7, -5), radius: 15)),
    );
    canvas.drawPath(
      moon,
      Paint()..color = Nest.citron.withValues(alpha: 0.92),
    );
    final hill = Path()
      ..moveTo(0, h)
      ..lineTo(0, h * 0.88)
      ..quadraticBezierTo(w * 0.25, h * 0.80, w * 0.52, h * 0.88)
      ..quadraticBezierTo(w * 0.78, h * 0.95, w, h * 0.84)
      ..lineTo(w, h)
      ..close();
    canvas.drawPath(
      hill,
      Paint()..color = const Color(0xFF2E3160).withValues(alpha: 0.75),
    );
  }

  @override
  bool shouldRepaint(_HabitatPainter old) =>
      old.habitat != habitat || old.dark != dark;
}
