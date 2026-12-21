/// Guess Who's questions and the public log of them. The askable set is
/// read from the character data the server sends, so a question the board
/// offers always fits at least one face, and each one is a trait and value
/// pair the server's `ask` move accepts (`valid_question` in
/// server/src/sealed_games.rs).
library;

import '../../api_client.dart';

/// One yes or no question: "does their person have this trait value?".
class GwQuestion {
  const GwQuestion(this.trait, this.value);

  /// A key of the character row, such as `hair_colour`.
  final String trait;

  /// A string for the multi-value traits, `true` for the yes/no ones.
  final Object value;

  Map<String, dynamic> toJson() => {'trait': trait, 'value': value};

  @override
  bool operator ==(Object other) =>
      other is GwQuestion && other.trait == trait && other.value == value;

  @override
  int get hashCode => Object.hash(trait, value);
}

/// The values the server accepts for each multi-value trait, in the order
/// the sheet lists them. Anything outside this would come back as
/// `invalid_question`, so the board never offers it.
const Map<String, List<String>> _allowed = {
  'gender': ['female', 'male'],
  'hair': ['long', 'short', 'curly', 'bun', 'bald'],
  'hair_colour': ['black', 'brown', 'blond', 'grey', 'red'],
  'eyes': ['blue', 'green', 'brown', 'black'],
  'skin': ['light', 'medium', 'dark', 'deep'],
  'facial_hair': ['moustache', 'beard', 'none'],
};

/// The yes/no traits. Only the "yes" side is offered: asking "no glasses?"
/// tells you exactly what "glasses?" does, and the server would count them
/// as two different questions.
const List<String> _flags = ['glasses', 'headwear', 'earrings'];

/// Reads a question out of untrusted data (state or a live payload): null
/// unless the pair is one the server could have accepted.
GwQuestion? gwQuestionFrom(Object? trait, Object? value) {
  if (trait is! String) return null;
  if (_flags.contains(trait)) {
    return value is bool ? GwQuestion(trait, value) : null;
  }
  final allowed = _allowed[trait];
  if (allowed == null || value is! String || !allowed.contains(value)) {
    return null;
  }
  return GwQuestion(trait, value);
}

Object _traitOf(GuessWhoCharacter c, String trait) => switch (trait) {
  'gender' => c.gender,
  'skin' => c.skin,
  'hair' => c.hair,
  'hair_colour' => c.hairColour,
  'eyes' => c.eyes,
  'facial_hair' => c.facialHair,
  'glasses' => c.glasses,
  'headwear' => c.headwear,
  'earrings' => c.earrings,
  _ => '',
};

/// Whether [c] answers yes to [q], by the server's rule: a bald character
/// keeps a hair colour for drawing brows and beards, but never matches a
/// hair-colour question (`guess_answer` in server/src/sealed_games.rs).
bool gwMatches(GuessWhoCharacter c, GwQuestion q) {
  if (q.trait == 'hair_colour' && c.hair == 'bald') return false;
  return _traitOf(c, q.trait) == q.value;
}

/// The question sheet's groups, heading first, holding only the values at
/// least one character has.
List<(String, List<GwQuestion>)> gwSections(List<GuessWhoCharacter> all) {
  bool any(GwQuestion q) => all.any((c) => gwMatches(c, q));
  List<GwQuestion> values(String trait) => [
    for (final v in _allowed[trait]!)
      if (any(GwQuestion(trait, v))) GwQuestion(trait, v),
  ];
  final sections = <(String, List<GwQuestion>)>[
    ('Who', values('gender')),
    ('Hair', values('hair')),
    ('Hair colour', values('hair_colour')),
    ('Eyes', values('eyes')),
    ('Skin', values('skin')),
    ('Beard and moustache', values('facial_hair')),
    (
      'Wearing',
      [
        for (final f in _flags)
          if (any(GwQuestion(f, true))) GwQuestion(f, true),
      ],
    ),
  ];
  return [
    for (final s in sections)
      if (s.$2.isNotEmpty) s,
  ];
}

/// The short label on a question chip.
String gwChip(GwQuestion q) {
  final v = q.value;
  return switch (q.trait) {
    'gender' => v == 'female' ? 'Woman' : 'Man',
    'hair' when v == 'bun' => 'In a bun',
    'facial_hair' => switch (v) {
      'moustache' => 'Moustache',
      'beard' => 'Beard',
      _ => 'Neither',
    },
    'glasses' => 'Glasses',
    'headwear' => 'A hat',
    'earrings' => 'Earrings',
    _ => v is String && v.isNotEmpty ? v[0].toUpperCase() + v.substring(1) : '',
  };
}

/// The full question as a sentence, about [subject] ("their person" on
/// the asker's phone, "your person" on the answerer's).
String gwAsk(GwQuestion q, String subject) {
  final v = q.value;
  return switch (q.trait) {
    'gender' => 'Is $subject a ${v == 'female' ? 'woman' : 'man'}?',
    'hair' when v == 'bald' => 'Is $subject bald?',
    'hair' when v == 'bun' => 'Does $subject wear their hair in a bun?',
    'hair' || 'hair_colour' => 'Does $subject have $v hair?',
    'eyes' => 'Does $subject have $v eyes?',
    'skin' => 'Does $subject have $v skin?',
    'facial_hair' => switch (v) {
      'moustache' => 'Does $subject have a moustache?',
      'beard' => 'Does $subject have a beard?',
      _ => 'Is $subject free of any beard or moustache?',
    },
    'glasses' =>
      v == true
          ? 'Does $subject wear glasses?'
          : 'Does $subject go without glasses?',
    'headwear' =>
      v == true
          ? 'Does $subject wear a hat?'
          : 'Does $subject go without a hat?',
    'earrings' =>
      v == true
          ? 'Does $subject wear earrings?'
          : 'Does $subject go without earrings?',
    _ => 'Is it $v?',
  };
}

/// One entry of the public `actions` list the server keeps in the state:
/// a question with its answer, or the final guess.
class GwAction {
  const GwAction.ask(this.player, GwQuestion this.question, bool this.answer)
    : characterId = null,
      correct = null;
  const GwAction.guess(this.player, String this.characterId, bool this.correct)
    : question = null,
      answer = null;

  /// 0 for the host, 1 for the partner who accepted.
  final int player;
  final GwQuestion? question;
  final bool? answer;
  final String? characterId;
  final bool? correct;

  bool get isAsk => question != null;
}

/// Reads the state's `actions` list, skipping anything malformed.
List<GwAction> gwActions(Map<String, dynamic> state) {
  final raw = state['actions'];
  if (raw is! List) return const [];
  final out = <GwAction>[];
  for (final a in raw) {
    if (a is! Map) continue;
    final player = a['player'];
    if (player is! num || (player != 0 && player != 1)) continue;
    final slot = player.toInt();
    if (a['type'] == 'ask') {
      final q = gwQuestionFrom(a['trait'], a['value']);
      final answer = a['answer'];
      if (q != null && answer is bool) out.add(GwAction.ask(slot, q, answer));
    } else if (a['type'] == 'guess') {
      final id = a['character_id'];
      final correct = a['correct'];
      if (id is String && correct is bool) {
        out.add(GwAction.guess(slot, id, correct));
      }
    }
  }
  return out;
}
