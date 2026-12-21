import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';

import 'api_client.dart';
import 'feel.dart';
import 'live.dart';
import 'session.dart';
import 'theme.dart';
import 'ui_kit.dart';
import 'widgets.dart';

/// Quizzes: answer apart, sealed until both finish, then in sync. Packs,
/// questions and answers all come from the server (/v1/quizzes,
/// /v1/quizzes/{id}); single-choice answers only, like the seed content.
/// Pushed routes, so no nav bar inside any of these pages.

class QuizzesPage extends StatefulWidget {
  const QuizzesPage({super.key});

  @override
  State<QuizzesPage> createState() => _QuizzesPageState();
}

enum _Filter { all, yourTurn, answered }

class _QuizzesPageState extends State<QuizzesPage> {
  _Filter _filter = _Filter.all;
  List<QuizPackSummary>? _packs;
  bool _canGenerate = false;
  bool _generating = false;
  String? _error;
  StreamSubscription<LiveChange>? _live;

  @override
  void initState() {
    super.initState();
    _load();
    // The partner finishing a pack flips its row the moment it happens.
    _live = Live.watch({'quiz'}, (_) => _load());
  }

  @override
  void dispose() {
    _live?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!api.configured) return;
    try {
      final result = await api.quizPacks();
      if (mounted) {
        setState(() {
          _packs = result.packs;
          _canGenerate = result.canGenerate;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is ApiException
              ? e.message
              : 'Could not load quizzes.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final all = _packs ?? const <QuizPackSummary>[];
    final packs = switch (_filter) {
      _Filter.all => all,
      _Filter.yourTurn => all.where((p) => !p.myDone).toList(),
      _Filter.answered => all.where((p) => p.myDone).toList(),
    };
    final yourTurnCount = all.where((p) => !p.myDone).length;
    final tabs = [
      (_Filter.all, 'All'),
      (
        _Filter.yourTurn,
        yourTurnCount == 0 ? 'Your turn' : 'Your turn ($yourTurnCount)',
      ),
      (_Filter.answered, 'Answered'),
    ];
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
            children: [
              GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                behavior: HitTestBehavior.opaque,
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
              const SizedBox(height: 14),
              Text(
                'Quizzes',
                style: Nest.display(
                  32,
                  36,
                  FontWeight.w800,
                  color: colors.foreground,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Answer apart. See each other after.',
                style: Nest.ui(
                  15,
                  20,
                  FontWeight.w500,
                  color: colors.mutedForeground,
                ),
              ),
              const SizedBox(height: 20),
              if (!api.configured)
                Text(
                  'Quiz packs come from your server.',
                  style: Nest.ui(
                    15,
                    20,
                    FontWeight.w500,
                    color: colors.mutedForeground,
                  ),
                )
              else ...[
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: colors.muted,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    children: [
                      for (final (filter, label) in tabs)
                        Expanded(
                          child: GestureDetector(
                            onTap: () => setState(() => _filter = filter),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              decoration: BoxDecoration(
                                color: _filter == filter
                                    ? colors.foreground
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Nest.ui(
                                  14,
                                  18,
                                  FontWeight.w600,
                                  color: _filter == filter
                                      ? colors.background
                                      : colors.mutedForeground,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(
                      _error!,
                      style: Nest.ui(
                        15,
                        20,
                        FontWeight.w500,
                        color: colors.destructive,
                      ),
                    ),
                  )
                else if (_packs == null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'Loading…',
                      style: Nest.ui(
                        15,
                        20,
                        FontWeight.w500,
                        color: colors.mutedForeground,
                      ),
                    ),
                  )
                else if (packs.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      _filter == _Filter.yourTurn
                          ? 'Nothing waiting on you.'
                          : 'No packs here yet.',
                      style: Nest.ui(
                        15,
                        20,
                        FontWeight.w500,
                        color: colors.mutedForeground,
                      ),
                    ),
                  )
                else
                  for (final pack in packs) ...[
                    _packRow(colors, pack),
                    Divider(height: 1, color: colors.border),
                  ],
                if (_canGenerate) ...[
                  const SizedBox(height: 20),
                  AppButton(
                    _generating ? 'Writing a pack' : 'Write a new pack',
                    primary: false,
                    busy: _generating,
                    onTap: _writePack,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'A fresh set of five questions, kept on your server.',
                    textAlign: TextAlign.center,
                    style: Nest.ui(
                      13,
                      18,
                      FontWeight.w500,
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _writePack() async {
    if (_generating) return;
    setState(() => _generating = true);
    Feel.play(Sfx.tap);
    try {
      await api.quizGenerate();
      Feel.play(Sfx.chime);
      await _load();
      if (mounted) showToast(context, 'A new pack is in the list.');
    } on ApiException catch (e) {
      Feel.play(Sfx.error);
      if (mounted) {
        showToast(
          context,
          e.code == 'too_many'
              ? 'That is plenty of new packs for today.'
              : 'Could not write a pack just now. Try again in a minute.',
        );
      }
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Widget _packRow(FColors colors, QuizPackSummary pack) {
    final detail = pack.myDone
        ? (pack.partnerDone
              ? 'You were ${pack.inSyncPercent ?? 0}% in sync.'
              : 'Waiting on ${Couple.partnerName}.')
        : (pack.partnerDone
              ? '${Couple.partnerName} answered. Your turn.'
              : '${pack.questionCount} questions');
    return GestureDetector(
      onTap: () async {
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => QuizPlayPage(packId: pack.id)),
        );
        if (mounted) _load();
      },
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(
          children: [
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: colors.muted,
                borderRadius: BorderRadius.circular(18),
              ),
              alignment: Alignment.center,
              child: Text(
                '${pack.questionCount}',
                style: Nest.display(
                  20,
                  24,
                  FontWeight.w800,
                  color: colors.foreground,
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    pack.title,
                    style: Nest.display(
                      19,
                      24,
                      FontWeight.w700,
                      color: colors.foreground,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    detail,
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
            Icon(Icons.chevron_right, color: colors.mutedForeground),
          ],
        ),
      ),
    );
  }
}

/// One pack: answer it, wait sealed, or read the results once both are in.
class QuizPlayPage extends StatefulWidget {
  final String packId;
  const QuizPlayPage({super.key, required this.packId});

  @override
  State<QuizPlayPage> createState() => _QuizPlayPageState();
}

class _QuizPlayPageState extends State<QuizPlayPage> {
  Quiz? _quiz;
  String? _error;
  int _index = 0;
  final Map<int, int> _picked = {};
  bool _busy = false;
  StreamSubscription<LiveChange>? _live;

  @override
  void initState() {
    super.initState();
    _load();
    // Waiting on the partner clears itself when their answers land.
    _live = Live.watch({'quiz'}, (c) {
      if (c.id == null || c.id == widget.packId) _load();
    });
  }

  @override
  void dispose() {
    _live?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final quiz = await api.quiz(widget.packId);
      if (mounted) {
        setState(() {
          _quiz = quiz;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is ApiException
              ? e.message
              : 'Could not load the quiz.',
        );
      }
    }
  }

  Future<void> _submit() async {
    final quiz = _quiz;
    if (quiz == null || _busy) return;
    if (_picked.length < quiz.questions.length) return;
    setState(() => _busy = true);
    try {
      final answers = [
        for (var i = 0; i < quiz.questions.length; i++) _picked[i]!,
      ];
      final updated = await api.answerQuiz(widget.packId, answers);
      if (mounted) {
        setState(() {
          _quiz = updated;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is ApiException
              ? e.message
              : 'Could not send answers.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final quiz = _quiz;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                behavior: HitTestBehavior.opaque,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.chevron_left,
                      size: 20,
                      color: colors.mutedForeground,
                    ),
                    Text(
                      'Quizzes',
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
              const SizedBox(height: 14),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    _error!,
                    style: Nest.ui(
                      15,
                      20,
                      FontWeight.w500,
                      color: colors.destructive,
                    ),
                  ),
                ),
              if (quiz == null)
                Text(
                  _error == null ? 'Loading…' : '',
                  style: Nest.ui(
                    15,
                    20,
                    FontWeight.w500,
                    color: colors.mutedForeground,
                  ),
                )
              else ...[
                Text(
                  quiz.title,
                  style: Nest.display(
                    32,
                    36,
                    FontWeight.w800,
                    color: colors.foreground,
                  ),
                ),
                const SizedBox(height: 16),
                if (!quiz.myDone && quiz.questions.isEmpty)
                  Text(
                    'This pack has no questions yet.',
                    style: Nest.ui(
                      15,
                      20,
                      FontWeight.w500,
                      color: colors.mutedForeground,
                    ),
                  )
                else if (!quiz.myDone)
                  ..._answerView(context, colors, quiz)
                else if (!quiz.partnerDone)
                  _waitingView(colors, quiz)
                else
                  ..._resultsView(context, colors, quiz),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _answerView(BuildContext context, FColors colors, Quiz quiz) {
    final q = quiz.questions[_index];
    final picked = _picked[_index];
    final last = _index == quiz.questions.length - 1;
    return [
      Text(
        'Question ${_index + 1} of ${quiz.questions.length}',
        style: Nest.ui(14, 19, FontWeight.w600, color: colors.mutedForeground),
      ),
      const SizedBox(height: 10),
      Text(
        q.prompt,
        style: Nest.display(24, 30, FontWeight.w700, color: colors.foreground),
      ),
      const SizedBox(height: 16),
      for (var i = 0; i < q.options.length; i++) ...[
        GestureDetector(
          onTap: () => setState(() => _picked[_index] = i),
          child: Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            decoration: BoxDecoration(
              color: picked == i
                  ? Nest.partnerA(context).withValues(alpha: 0.12)
                  : colors.muted,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: picked == i ? Nest.partnerA(context) : colors.border,
                width: picked == i ? 1.5 : 1,
              ),
            ),
            child: Text(
              q.options[i],
              style: Nest.ui(16, 21, FontWeight.w600, color: colors.foreground),
            ),
          ),
        ),
      ],
      const SizedBox(height: 8),
      Row(
        children: [
          if (_index > 0)
            Expanded(
              child: AppButton(
                'Back',
                primary: false,
                onTap: () => setState(() => _index -= 1),
              ),
            ),
          if (_index > 0) const SizedBox(width: 10),
          Expanded(
            child: AppButton(
              _busy ? 'Sealing…' : (last ? 'Seal my answers' : 'Next'),
              onTap: picked == null
                  ? null
                  : () {
                      if (last) {
                        _submit();
                      } else {
                        setState(() => _index += 1);
                      }
                    },
            ),
          ),
        ],
      ),
    ];
  }

  Widget _waitingView(FColors colors, Quiz quiz) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(28),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Sealed',
            style: Nest.display(
              22,
              27,
              FontWeight.w700,
              color: colors.foreground,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Your ${quiz.questions.length} answers stay hidden until '
            '${Couple.partnerName} finishes theirs. Then you both see the '
            'results together.',
            style: Nest.ui(
              15,
              21,
              FontWeight.w500,
              color: colors.mutedForeground,
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _resultsView(BuildContext context, FColors colors, Quiz quiz) {
    final mine = quiz.myAnswers ?? const <int>[];
    final theirs = quiz.partnerAnswers ?? const <int>[];
    final percent = quiz.inSyncPercent ?? 0;
    return [
      Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: colors.foreground,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          children: [
            Text(
              '$percent%',
              style: Nest.display(
                44,
                48,
                FontWeight.w800,
                color: colors.background,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                'in sync, out of ${quiz.questions.length} questions',
                style: Nest.ui(
                  15,
                  21,
                  FontWeight.w600,
                  color: colors.background,
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      for (var i = 0; i < quiz.questions.length; i++) ...[
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colors.muted,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                quiz.questions[i].prompt,
                style: Nest.ui(
                  15,
                  21,
                  FontWeight.w600,
                  color: colors.foreground,
                ),
              ),
              const SizedBox(height: 8),
              _answerLine(
                context,
                Couple.selfName,
                quiz.questions[i],
                i < mine.length ? mine[i] : null,
                Nest.partnerA(context),
              ),
              const SizedBox(height: 4),
              _answerLine(
                context,
                Couple.partnerName,
                quiz.questions[i],
                i < theirs.length ? theirs[i] : null,
                Nest.partnerB(context),
              ),
            ],
          ),
        ),
      ],
    ];
  }

  Widget _answerLine(
    BuildContext context,
    String who,
    QuizQuestion q,
    int? pick,
    Color dot,
  ) {
    final colors = context.theme.colors;
    final text = (pick != null && pick < q.options.length)
        ? q.options[pick]
        : '—';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 9,
          height: 9,
          margin: const EdgeInsets.only(top: 5, right: 8),
          decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
        ),
        Expanded(
          child: Text(
            '$who: $text',
            style: Nest.ui(14, 20, FontWeight.w500, color: colors.foreground),
          ),
        ),
      ],
    );
  }
}
