import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/io.dart';

import 'app_config.dart';

/// The one client for the Rust server (server/README.md is the API map).
///
/// No server configured: when [AppConfig.serverUrl] is empty the app never
/// calls this and the screens show empty states instead of stand-in data.
/// A configured-but-down server surfaces an error rather than silently
/// falling back to anything.
final api = BirdhouseApi();

/// yyyy-mm-dd for NaiveDate fields, in the device's local date.
String isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

class ApiException implements Exception {
  final String code; // server {"error": code}, or 'offline' / 'session_expired'
  final int? status;
  const ApiException(this.code, [this.status]);

  String get message => switch (code) {
    'offline' =>
      'Could not reach your server. Check your connection and try again.',
    'username_taken' => 'That username is taken. Try another.',
    'invalid_username' =>
      'Use 3 to 32 letters, numbers, dots, dashes or underscores.',
    'weak_password' => 'Use a password of 10 characters or more.',
    'account_locked' =>
      'Too many tries. This account is locked for a bit; try again later.',
    'invalid_code' => 'That code did not work. Check it and try again.',
    'not_paired' => 'Pair up first, then this unlocks.',
    'already_has_house' =>
      'You already have a house. Use New code to get a fresh invite code.',
    'already_paired' => 'You are already paired.',
    'unlink_first' =>
      'Unlink your partner first. Deleting the account would erase the house.',
    'unauthorized' => 'That username and password do not match.',
    'invalid_date' => 'Pick a date that is today or earlier.',
    'invalid_timezone' => 'That timezone was not recognised.',
    'invite_expired' => 'This invite has expired. Ask for a new one.',
    'repair_not_ready' =>
      'To repair the streak: both Sparks answered and one shared thing today.',
    'invalid_media' => 'That file did not upload. Try again.',
    'media_disabled' => 'Photo storage is not set up on your server.',
    'media_unreachable' => 'Could not reach photo storage. Try again.',
    'invalid_location' => 'That location is not valid.',
    'invalid_drawing' => 'That drawing could not be saved.',
    'insufficient_funds' => 'Not enough Coins for that yet.',
    'already_owned' => 'You both already have that one.',
    'invalid_state' => 'That is not possible right now.',
    'invalid_item' => 'That item is not in the shop.',
    'own_reward' => 'Your partner has to be the one who buys your reward.',
    'not_allowed' => 'Only your partner can do that.',
    'not_owned' => 'You do not own that yet.',
    'invalid_price' => 'Pick a price between 10 and 1000 coins.',
    'invalid_amount' => 'That amount is not valid.',
    'invalid_action' => 'That action is not valid.',
    'version_conflict' => 'That board moved on already. Catching up.',
    'not_your_turn' => 'Your partner is still taking their turn.',
    'no_partner' => 'Pair up with your partner first.',
    'state_too_large' => 'That board is too big to sync.',
    'move_too_large' => 'That move is too big to send.',
    'invalid_fleet' => 'Each ship needs a straight, non-overlapping placement.',
    'invalid_character' => 'Pick a character from the board.',
    'invalid_bird' => 'Pick one of the characters.',
    'invalid_house_name' => 'Use a house name of 40 characters or less.',
    'invalid_surprise' => 'Keep the surprise under 500 characters.',
    'invalid_question' => 'Choose a trait question from the board.',
    'invalid_guess' => 'Pick a character from the board.',
    'already_fired' => 'You already fired at that square.',
    'already_asked' => 'You already asked that one. Pick a different question.',
    'already_asked_turn' => 'One question a turn. Pass or make a guess.',
    'setup_incomplete' => 'Both players must lock in before play starts.',
    'missing_secret' => 'Finish setup before inviting your partner.',
    'secret_too_large' => 'That private setup is too large.',
    'server_managed_game' => 'The server decides when this game ends.',
    'invalid_move' => 'That move is not valid for this game.',
    'invalid_secret' => 'That private setup is not valid.',
    'match_in_progress' =>
      'A Maze Chase match is already open. Open the tile to rejoin it.',
    'no_match' => 'This Maze Chase match is no longer running.',
    'invalid_map' => 'Pick a map from the three Maze Chase maps.',
    'invalid_role' => 'Pick Chase or Run for round one.',
    'too_many_inputs' => 'Too many moves were sent at once.',
    'door_shut' => 'That door has not opened yet.',
    'ai_disabled' => 'New ideas need an AI address on your server.',
    'ai_unavailable' => 'Could not write new ideas just now.',
    'not_accepted' => 'Waiting for your partner to join.',

    'session_expired' ||
    'invalid_token' => 'Your session ended. Sign in again.',
    _ => 'Something went wrong ($code). Try again.',
  };

  @override
  String toString() => 'ApiException($code, $status)';
}

class Me {
  final String username;
  final bool paired;
  final bool disconnected;
  final String? partnerUsername;
  final bool partnerOnline;
  final DateTime? partnerLastSeen;

  /// First-run character pick ("robin", "sparrow", "owl", "swan"), if any.
  final String? character;
  final String? partnerCharacter;

  /// Shared house name, once named in first-run.
  final String? houseName;

  /// The day one the couple sees (settable anniversary, or the day the
  /// house was made while none is set), as the server's yyyy-mm-dd.
  final String? togetherSince;

  /// The settable anniversary itself, null when not set.
  final String? anniversary;

  /// Days together, inclusive, in the couple day. Null while unpaired.
  final int? daysTogether;

  /// Current streak count, 0 when nothing is banked yet.
  final int streak;

  /// Streak freezes in the bank, 0 to 2.
  final int freezes;

  /// My IANA timezone, if set.
  final String? timezone;

  const Me(
    this.username,
    this.paired,
    this.disconnected,
    this.partnerUsername, {
    this.partnerOnline = false,
    this.partnerLastSeen,
    this.character,
    this.partnerCharacter,
    this.houseName,
    this.togetherSince,
    this.anniversary,
    this.daysTogether,
    this.streak = 0,
    this.freezes = 0,
    this.timezone,
  });
}

/// A love note (server/README.md: body max 2000, list newest first).
class LoveNote {
  final String id;
  final String body;
  final bool mine;
  final DateTime? createdAt;
  final DateTime? readAt;

  const LoveNote(this.id, this.body, this.mine, this.createdAt, this.readAt);

  LoveNote copyWith({DateTime? readAt}) =>
      LoveNote(id, body, mine, createdAt, readAt ?? this.readAt);

  factory LoveNote.fromJson(Map<String, dynamic> j) => LoveNote(
    j['id'] as String,
    j['body'] as String? ?? '',
    j['mine'] as bool? ?? false,
    DateTime.tryParse(j['created_at'] as String? ?? '')?.toLocal(),
    DateTime.tryParse(j['read_at'] as String? ?? '')?.toLocal(),
  );
}

/// One shared plan. [status] is planned, done or cancelled.
class Plan {
  final String id;
  final String title;
  final String? notes;
  final String? location;
  final DateTime? startsAt;
  final String status;
  final bool mine;

  const Plan(
    this.id,
    this.title,
    this.location,
    this.startsAt,
    this.status,
    this.mine, {
    this.notes,
  });

  factory Plan.fromJson(Map<String, dynamic> j) => Plan(
    j['id'] as String,
    j['title'] as String? ?? '',
    j['location'] as String?,
    DateTime.tryParse(j['starts_at'] as String? ?? '')?.toLocal(),
    j['status'] as String? ?? 'planned',
    j['mine'] as bool? ?? false,
    notes: j['notes'] as String?,
  );
}

/// One bucket-list item.
class BucketItem {
  final String id;
  final String title;
  final String? notes;
  final String? targetDate;
  final bool done;
  final bool mine;

  const BucketItem(
    this.id,
    this.title,
    this.notes,
    this.targetDate,
    this.done,
    this.mine,
  );

  factory BucketItem.fromJson(Map<String, dynamic> j) => BucketItem(
    j['id'] as String,
    j['title'] as String? ?? '',
    j['notes'] as String?,
    j['target_date'] as String?,
    j['done'] as bool? ?? false,
    j['mine'] as bool? ?? false,
  );
}

/// One date idea from the server's deck: the hand-written ones every
/// house shares, and the ones written for this house on request.
class DateIdea {
  final String id;
  final String title;
  final String? duration;
  final bool fromAi;
  final bool me; // I liked it
  final bool partner; // they liked it
  final bool iVoted;
  final bool partnerVoted;

  const DateIdea({
    required this.id,
    required this.title,
    this.duration,
    this.fromAi = false,
    this.me = false,
    this.partner = false,
    this.iVoted = false,
    this.partnerVoted = false,
  });

  bool get matched => me && partner;

  factory DateIdea.fromJson(Map<String, dynamic> j) => DateIdea(
    id: j['id'] as String,
    title: j['title'] as String? ?? '',
    duration: j['duration'] as String?,
    fromAi: j['source'] == 'ai',
    me: j['me'] as bool? ?? false,
    partner: j['partner'] as bool? ?? false,
    iVoted: j['i_voted'] as bool? ?? false,
    partnerVoted: j['partner_voted'] as bool? ?? false,
  );
}

/// The house's advent calendar: which doors are open, and which the two
/// of you did.
class AdventState {
  final int year;
  final Map<int, ({bool openedByMe, bool done, bool doneByMe})> doors;
  const AdventState(this.year, this.doors);

  factory AdventState.fromJson(Map<String, dynamic> j) =>
      AdventState((j['year'] as num?)?.toInt() ?? DateTime.now().year, {
        for (final d in (j['doors'] as List? ?? const []))
          if (d is Map<String, dynamic>)
            (d['day'] as num).toInt(): (
              openedByMe: d['opened_by_me'] as bool? ?? false,
              done: d['done'] as bool? ?? false,
              doneByMe: d['done_by_me'] as bool? ?? false,
            ),
      });
}

/// The deck as the server sees it, plus what the last call changed.
class IdeaDeck {
  final List<DateIdea> ideas;
  final bool canGenerate;
  final bool matched;
  final bool bucketAdded;
  final int added;
  final String? weeklyId;

  const IdeaDeck(
    this.ideas, {
    this.canGenerate = false,
    this.matched = false,
    this.bucketAdded = false,
    this.added = 0,
    this.weeklyId,
  });

  factory IdeaDeck.fromJson(Map<String, dynamic> j) => IdeaDeck(
    [
      for (final i in (j['ideas'] as List? ?? const []))
        DateIdea.fromJson(i as Map<String, dynamic>),
    ],
    canGenerate: j['can_generate'] as bool? ?? false,
    matched: j['matched'] as bool? ?? false,
    bucketAdded: j['bucket_added'] as bool? ?? false,
    added: (j['added'] as num?)?.toInt() ?? 0,
    weeklyId: j['weekly_id'] as String?,
  );
}

/// A charades prompt, from the server's shared deck or one written for
/// this house.
class CharadesWord {
  final String id;
  final String prompt;
  final String hint;
  const CharadesWord(this.id, this.prompt, this.hint);

  factory CharadesWord.fromJson(Map<String, dynamic> j) => CharadesWord(
    j['id'] as String? ?? '',
    j['prompt'] as String? ?? '',
    j['hint'] as String? ?? '',
  );
}

class CharadesWords {
  final List<CharadesWord> words;
  final bool canGenerate;
  final int added;
  const CharadesWords(this.words, {this.canGenerate = false, this.added = 0});

  factory CharadesWords.fromJson(Map<String, dynamic> j) => CharadesWords(
    [
      for (final w in (j['words'] as List? ?? const []))
        if (w is Map<String, dynamic>)
          CharadesWord.fromJson(w),
    ],
    canGenerate: j['can_generate'] as bool? ?? false,
    added: (j['added'] as num?)?.toInt() ?? 0,
  );
}

/// One uploaded photo or video in the private bucket.
class MediaItem {
  final String id;
  final String status;
  final String contentType;
  final String? downloadUrl;
  final bool mine;

  const MediaItem(
    this.id,
    this.status,
    this.contentType,
    this.downloadUrl,
    this.mine,
  );

  factory MediaItem.fromJson(Map<String, dynamic> j) => MediaItem(
    j['id'] as String? ?? '',
    j['status'] as String? ?? '',
    j['content_type'] as String? ?? '',
    j['download_url'] as String?,
    j['mine'] as bool? ?? false,
  );
}

/// A saved drawing: a PNG on the server plus a caption.
class Drawing {
  final String id;
  final bool mine;
  final String? caption;
  final DateTime? createdAt;
  final MediaItem? media;

  const Drawing(this.id, this.mine, this.caption, this.createdAt, this.media);

  factory Drawing.fromJson(Map<String, dynamic> j) => Drawing(
    j['id'] as String,
    j['mine'] as bool? ?? false,
    j['caption'] as String?,
    DateTime.tryParse(j['created_at'] as String? ?? '')?.toLocal(),
    j['media'] is Map<String, dynamic>
        ? MediaItem.fromJson(j['media'] as Map<String, dynamic>)
        : null,
  );
}

/// A shared memory: title, date, notes, photos.
class MemoryItem {
  final String id;
  final String title;
  final String? body;
  final String happenedOn;
  final bool mine;
  final List<MediaItem> media;

  const MemoryItem(
    this.id,
    this.title,
    this.body,
    this.happenedOn,
    this.mine,
    this.media,
  );

  factory MemoryItem.fromJson(Map<String, dynamic> j) => MemoryItem(
    j['id'] as String,
    j['title'] as String? ?? '',
    j['body'] as String?,
    j['happened_on'] as String? ?? '',
    j['mine'] as bool? ?? false,
    [
      for (final m in (j['media'] as List? ?? const []))
        MediaItem.fromJson(m as Map<String, dynamic>),
    ],
  );
}

/// Daily Spark. [partnerAnswer] is null until both answers are in; the
/// server does not send it before that (sealed answers), so the client
/// cannot leak it early even by accident.
class Spark {
  final String prompt;
  final String? myAnswer;
  final bool partnerAnswered;
  final String? partnerAnswer;
  const Spark(
    this.prompt,
    this.myAnswer,
    this.partnerAnswered,
    this.partnerAnswer,
  );

  factory Spark.fromJson(Map<String, dynamic> j) => Spark(
    j['prompt'] as String,
    j['my_answer'] as String?,
    j['partner_answered'] as bool? ?? false,
    j['partner_answer'] as String?,
  );
}

/// A quiz pack row in the list (server/README.md: single-choice answers).
class QuizPackSummary {
  final String id;
  final String title;
  final int questionCount;
  final bool myDone;
  final bool partnerDone;
  final int? inSyncPercent;

  const QuizPackSummary(
    this.id,
    this.title,
    this.questionCount,
    this.myDone,
    this.partnerDone,
    this.inSyncPercent,
  );

  factory QuizPackSummary.fromJson(Map<String, dynamic> j) => QuizPackSummary(
    j['id'] as String,
    j['title'] as String? ?? '',
    (j['question_count'] as num?)?.toInt() ?? 0,
    j['my_done'] as bool? ?? false,
    j['partner_done'] as bool? ?? false,
    (j['in_sync_percent'] as num?)?.toInt(),
  );
}

/// One question of a quiz pack: prompt and the options to pick from.
class QuizQuestion {
  final String prompt;
  final List<String> options;
  const QuizQuestion(this.prompt, this.options);

  factory QuizQuestion.fromJson(Map<String, dynamic> j) => QuizQuestion(
    j['prompt'] as String? ?? '',
    [for (final o in (j['options'] as List? ?? const [])) o.toString()],
  );
}

/// A quiz pack opened: questions, my sealed answers, and the partner's
/// once both are in.
class Quiz {
  final String id;
  final String title;
  final List<QuizQuestion> questions;
  final List<int>? myAnswers;
  final bool myDone;
  final bool partnerDone;
  final List<int>? partnerAnswers;
  final int? inSyncPercent;

  const Quiz(
    this.id,
    this.title,
    this.questions,
    this.myAnswers,
    this.myDone,
    this.partnerDone,
    this.partnerAnswers,
    this.inSyncPercent,
  );

  factory Quiz.fromJson(Map<String, dynamic> j) {
    final mine = (j['my_answers'] as List?)
        ?.cast<num>()
        .map((n) => n.toInt())
        .toList();
    final theirs = (j['partner_answers'] as List?)
        ?.cast<num>()
        .map((n) => n.toInt())
        .toList();
    return Quiz(
      j['id'] as String? ?? '',
      j['title'] as String? ?? '',
      [
        for (final q in (j['questions'] as List? ?? const []))
          QuizQuestion.fromJson(q as Map<String, dynamic>),
      ],
      mine,
      mine != null,
      j['partner_done'] as bool? ?? false,
      theirs,
      (j['in_sync_percent'] as num?)?.toInt(),
    );
  }
}

/// Streak state from /v1/streak.
class StreakInfo {
  final int count;
  final int freezes;
  final bool repairAvailableToday;

  const StreakInfo(this.count, this.freezes, this.repairAvailableToday);

  factory StreakInfo.fromJson(Map<String, dynamic> j) => StreakInfo(
    (j['count'] as num?)?.toInt() ?? 0,
    (j['freezes'] as num?)?.toInt() ?? 0,
    j['repair_available_today'] as bool? ?? false,
  );
}

/// The partner's latest shared location point.
class PartnerLocation {
  final double lat;
  final double lng;
  final DateTime? updatedAt;

  const PartnerLocation(this.lat, this.lng, this.updatedAt);

  factory PartnerLocation.fromJson(Map<String, dynamic> j) => PartnerLocation(
    (j['lat'] as num).toDouble(),
    (j['lng'] as num).toDouble(),
    DateTime.tryParse(j['updated_at'] as String? ?? '')?.toLocal(),
  );
}

/// One level on an affection track (yours, your partner's or Pip's).
class EcoLevel {
  final int level;
  final int totalXp;
  final int intoLevel;
  final int xpForNext;
  final String title;

  const EcoLevel(
    this.level,
    this.totalXp,
    this.intoLevel,
    this.xpForNext,
    this.title,
  );

  factory EcoLevel.fromJson(Map<String, dynamic> j) => EcoLevel(
    (j['level'] as num?)?.toInt() ?? 1,
    (j['total_xp'] as num?)?.toInt() ?? 0,
    (j['into_level'] as num?)?.toInt() ?? 0,
    (j['xp_for_next'] as num?)?.toInt() ?? 100,
    j['title'] as String? ?? 'New Nest',
  );

  double get progress =>
      xpForNext <= 0 ? 0 : (intoLevel / xpForNext).clamp(0, 1).toDouble();
}

/// GET /v1/economy: balances, the three levels, the bird, weekly goal, config.
class EconomySummary {
  final int coinsYou;
  final int coinsPartner;
  final int coinsHouse;
  final EcoLevel you;
  final EcoLevel partner;
  final EcoLevel pip;
  final String? pipAccessory;
  final String? pipHabitat;

  /// Shared bird name; null until the couple agrees on one (client shows
  /// the default "Pip" until then).
  final String? petName;

  /// Pending proposal, and whether it is this account's own.
  final String? petNameProposal;
  final bool petNameProposalMine;
  final int weeklyProgress;
  final int weeklyTarget;
  final int promisesPending;
  final bool hasPartner;
  final Map<String, int> earn;

  const EconomySummary(
    this.coinsYou,
    this.coinsPartner,
    this.coinsHouse,
    this.you,
    this.partner,
    this.pip,
    this.pipAccessory,
    this.pipHabitat,
    this.petName,
    this.petNameProposal,
    this.petNameProposalMine,
    this.weeklyProgress,
    this.weeklyTarget,
    this.promisesPending,
    this.hasPartner,
    this.earn,
  );

  factory EconomySummary.fromJson(Map<String, dynamic> j) {
    final coins = j['coins'] as Map<String, dynamic>? ?? const {};
    final levels = j['levels'] as Map<String, dynamic>? ?? const {};
    final pip = j['pip'] as Map<String, dynamic>? ?? const {};
    final pet = j['pet'] as Map<String, dynamic>? ?? const {};
    final weekly = j['weekly'] as Map<String, dynamic>? ?? const {};
    final earn = <String, int>{};
    final earnRaw = j['earn'] as Map<String, dynamic>? ?? const {};
    for (final e in earnRaw.entries) {
      if (e.value is num) earn[e.key] = (e.value as num).toInt();
    }
    EcoLevel lvl(String key) =>
        EcoLevel.fromJson((levels[key] as Map<String, dynamic>?) ?? const {});
    return EconomySummary(
      (coins['you'] as num?)?.toInt() ?? 0,
      (coins['partner'] as num?)?.toInt() ?? 0,
      (coins['house'] as num?)?.toInt() ?? 0,
      lvl('you'),
      lvl('partner'),
      lvl('pip'),
      pip['accessory'] as String?,
      pip['habitat'] as String?,
      pet['name'] as String?,
      pet['proposal'] as String?,
      pet['proposal_mine'] as bool? ?? false,
      (weekly['progress'] as num?)?.toInt() ?? 0,
      (weekly['target'] as num?)?.toInt() ?? 3,
      (j['promises_pending'] as num?)?.toInt() ?? 0,
      j['has_partner'] as bool? ?? false,
      earn,
    );
  }
}

/// One row of the coin ledger.
class LedgerEntry {
  final String id;
  final String wallet;
  final bool mine;
  final bool house;
  final int delta;
  final String kind;
  final String reason;
  final String day;
  final DateTime? createdAt;

  const LedgerEntry(
    this.id,
    this.wallet,
    this.mine,
    this.house,
    this.delta,
    this.kind,
    this.reason,
    this.day,
    this.createdAt,
  );

  factory LedgerEntry.fromJson(Map<String, dynamic> j) => LedgerEntry(
    j['id'] as String? ?? '',
    j['wallet'] as String? ?? 'personal',
    j['mine'] as bool? ?? false,
    j['house'] as bool? ?? false,
    (j['delta'] as num?)?.toInt() ?? 0,
    j['kind'] as String? ?? '',
    j['reason'] as String? ?? '',
    j['day'] as String? ?? '',
    DateTime.tryParse(j['created_at'] as String? ?? '')?.toLocal(),
  );
}

/// One shop item with the caller's ownership state.
class ShopItem {
  final String key;
  final String category; // pip | look | promise
  final String title;
  final String description;
  final int price;
  final String grant;
  final bool owned;
  final bool equipped;

  const ShopItem(
    this.key,
    this.category,
    this.title,
    this.description,
    this.price,
    this.grant,
    this.owned,
    this.equipped,
  );

  factory ShopItem.fromJson(Map<String, dynamic> j) => ShopItem(
    j['key'] as String? ?? '',
    j['category'] as String? ?? '',
    j['title'] as String? ?? '',
    j['description'] as String? ?? '',
    (j['price'] as num?)?.toInt() ?? 0,
    j['grant'] as String? ?? '',
    j['owned'] as bool? ?? false,
    j['equipped'] as bool? ?? false,
  );
}

/// A reward one partner composed for the other.
class CustomReward {
  final String id;
  final String title;
  final String? description;
  final int price;
  final bool mine;

  const CustomReward(
    this.id,
    this.title,
    this.description,
    this.price,
    this.mine,
  );

  factory CustomReward.fromJson(Map<String, dynamic> j) => CustomReward(
    j['id'] as String? ?? '',
    j['title'] as String? ?? '',
    j['description'] as String?,
    (j['price'] as num?)?.toInt() ?? 0,
    j['mine'] as bool? ?? false,
  );
}

/// A promise: bought, accepted, scheduled onto a plan, completed.
class PromiseItem {
  final String id;
  final String role; // buyer | recipient
  final String title;
  final String? description;
  final int pricePaid;
  final String state;
  final String? planId;
  final DateTime? planStartsAt;
  final DateTime? createdAt;
  final DateTime? completedAt;

  const PromiseItem(
    this.id,
    this.role,
    this.title,
    this.description,
    this.pricePaid,
    this.state,
    this.planId,
    this.planStartsAt,
    this.createdAt,
    this.completedAt,
  );

  bool get isRecipient => role == 'recipient';

  factory PromiseItem.fromJson(Map<String, dynamic> j) => PromiseItem(
    j['id'] as String? ?? '',
    j['role'] as String? ?? 'buyer',
    j['title'] as String? ?? '',
    j['description'] as String?,
    (j['price_paid'] as num?)?.toInt() ?? 0,
    j['state'] as String? ?? 'purchased',
    j['plan_id'] as String?,
    DateTime.tryParse(j['plan_starts_at'] as String? ?? '')?.toLocal(),
    DateTime.tryParse(j['created_at'] as String? ?? '')?.toLocal(),
    DateTime.tryParse(j['completed_at'] as String? ?? '')?.toLocal(),
  );
}

/// A character whose traits drive both Guess Who questions and its portrait.
class GuessWhoCharacter {
  final String id;
  final String name;
  final String gender;
  final String skin;
  final String hair;
  final String hairColour;
  final String eyes;
  final bool glasses;
  final bool headwear;
  final bool earrings;
  final String facialHair;

  const GuessWhoCharacter({
    required this.id,
    required this.name,
    required this.gender,
    required this.skin,
    required this.hair,
    required this.hairColour,
    required this.eyes,
    required this.glasses,
    required this.headwear,
    required this.earrings,
    required this.facialHair,
  });

  factory GuessWhoCharacter.fromJson(Map<String, dynamic> j) =>
      GuessWhoCharacter(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        gender: j['gender'] as String? ?? '',
        skin: j['skin'] as String? ?? '',
        hair: j['hair'] as String? ?? '',
        hairColour: j['hair_colour'] as String? ?? '',
        eyes: j['eyes'] as String? ?? '',
        glasses: j['glasses'] as bool? ?? false,
        headwear: j['headwear'] as bool? ?? false,
        earrings: j['earrings'] as bool? ?? false,
        facialHair: j['facial_hair'] as String? ?? 'none',
      );
}

/// One game on the server: the board's state, whose turn it is and the
/// version a turn must name (server/README.md: games state/turns).
class GameInfo {
  final String id;
  final String kind;
  final String status; // invited | active | finished | declined | cancelled
  final bool mine; // I made it
  final bool myTurn;
  final Map<String, dynamic> state;
  final int version;
  final bool isDraw;
  final bool iWon;
  final DateTime? finishedAt;
  final Map<String, dynamic>? privateSecret;

  const GameInfo(
    this.id,
    this.kind,
    this.status,
    this.mine,
    this.myTurn,
    this.state,
    this.version,
    this.isDraw,
    this.iWon,
    this.finishedAt, {
    this.privateSecret,
  });

  factory GameInfo.fromJson(Map<String, dynamic> j) => GameInfo(
    j['id'] as String? ?? '',
    j['kind'] as String? ?? '',
    j['status'] as String? ?? 'invited',
    j['mine'] as bool? ?? false,
    j['my_turn'] as bool? ?? false,
    (j['state'] as Map?)?.cast<String, dynamic>() ?? const {},
    (j['version'] as num?)?.toInt() ?? 1,
    j['is_draw'] as bool? ?? false,
    j['i_won'] as bool? ?? false,
    DateTime.tryParse(j['finished_at'] as String? ?? '')?.toLocal(),
    privateSecret: (j['my_secret'] as Map?)?.cast<String, dynamic>(),
  );
}

/// One turn of the log: seq is the order, move carries the line for the
/// Recent turns sheet.
class GameTurn {
  final int seq;
  final bool mine;
  final Map<String, dynamic> move;
  const GameTurn(this.seq, this.mine, this.move);

  factory GameTurn.fromJson(Map<String, dynamic> j) => GameTurn(
    (j['seq'] as num?)?.toInt() ?? 0,
    j['mine'] as bool? ?? false,
    (j['move'] as Map?)?.cast<String, dynamic>() ?? const {},
  );
}

/// Running score for one game kind, finished games only.
class GameTally {
  final String kind;
  final int played;
  final int myWins;
  final int partnerWins;
  final int draws;
  final int open;

  const GameTally(
    this.kind,
    this.played,
    this.myWins,
    this.partnerWins,
    this.draws,
    this.open,
  );

  factory GameTally.fromJson(Map<String, dynamic> j) => GameTally(
    j['kind'] as String? ?? '',
    (j['played'] as num?)?.toInt() ?? 0,
    (j['my_wins'] as num?)?.toInt() ?? 0,
    (j['partner_wins'] as num?)?.toInt() ?? 0,
    (j['draws'] as num?)?.toInt() ?? 0,
    (j['open'] as num?)?.toInt() ?? 0,
  );
}

/// The Maze Chase board: a grid of walls and floor as the server authored it,
/// 27 by 11, plus where the fixed cells are. Both players see all of it.
class MazeMap {
  final String id;
  final String name;
  final int cols;
  final int rows;
  final List<String> grid;

  const MazeMap(this.id, this.name, this.cols, this.rows, this.grid);

  factory MazeMap.fromJson(Map<String, dynamic> j) => MazeMap(
    j['id'] as String? ?? 'classic',
    j['name'] as String? ?? 'Classic',
    (j['cols'] as num?)?.toInt() ?? 27,
    (j['rows'] as num?)?.toInt() ?? 11,
    [
      for (final row in (j['grid'] as List? ?? const []))
        row is String ? row : '',
    ],
  );

  bool wall(int col, int row) {
    if (row < 0 || row >= grid.length) return true;
    final line = grid[row];
    if (col < 0 || col >= line.length) return true;
    return line[col] == '#';
  }
}

/// One character in a snapshot: cell plus fraction toward `dir`, its own
/// speed and its own state. There is no combined two-character state.
class MazeChar {
  final String id; // runner | ghost1 | ghost2
  final int cell;
  final double frac;
  final String? dir;
  final String state; // normal | dashing | boosted | vulnerable | stunned
  final double speed;

  const MazeChar(
    this.id,
    this.cell,
    this.frac,
    this.dir,
    this.state,
    this.speed,
  );

  factory MazeChar.fromJson(Map<String, dynamic> j) => MazeChar(
    j['id'] as String? ?? '',
    (j['cell'] as num?)?.toInt() ?? 0,
    (j['frac'] as num?)?.toDouble() ?? 0,
    j['dir'] as String?,
    j['state'] as String? ?? 'normal',
    (j['speed'] as num?)?.toDouble() ?? 0,
  );
}

/// A server snapshot: everything both screens draw from, at one tick.
class MazeSnapshot {
  final String phase; // lobby | countdown | playing | round_result | finished
  final int round;
  final int clockMs;
  final int countdownMs;
  final int resultMs;
  final List<MazeChar> chars;
  final Set<int> orbsLeft;
  final int orbsBanked;
  final int orbsToOpen;
  final bool exitOpen;
  final String cherry; // waiting | spawned | eaten
  final int powerMs;
  final int dashCharges;
  final int dashToward;
  final int? surgeGhost;
  final int surgeMs;
  final int surgeReadyMs;
  final List<int> stun;

  /// Who runs this round, as a slot: 0 is the creator, 1 the partner. Slots
  /// rather than ids, so one broadcast serves both screens.
  final int runnerSlot;
  final List<int> wins;
  final int nowMs;
  final String? banner;
  final bool reconnecting;

  /// The last finished round's facts, as the server recorded them.
  final Map<String, dynamic>? result;

  const MazeSnapshot({
    required this.phase,
    required this.round,
    required this.clockMs,
    required this.countdownMs,
    required this.resultMs,
    required this.chars,
    required this.orbsLeft,
    required this.orbsBanked,
    required this.orbsToOpen,
    required this.exitOpen,
    required this.cherry,
    required this.powerMs,
    required this.dashCharges,
    required this.dashToward,
    required this.surgeGhost,
    required this.surgeMs,
    required this.surgeReadyMs,
    required this.stun,
    required this.runnerSlot,
    required this.wins,
    required this.nowMs,
    required this.banner,
    required this.reconnecting,
    required this.result,
  });

  factory MazeSnapshot.fromJson(Map<String, dynamic> j) => MazeSnapshot(
    phase: j['phase'] as String? ?? 'lobby',
    round: (j['round'] as num?)?.toInt() ?? 1,
    clockMs: (j['clock_ms'] as num?)?.toInt() ?? 0,
    countdownMs: (j['countdown_ms'] as num?)?.toInt() ?? 0,
    resultMs: (j['result_ms'] as num?)?.toInt() ?? 0,
    chars: [
      for (final c in (j['chars'] as List? ?? const []))
        if (c is Map) MazeChar.fromJson(c.cast<String, dynamic>()),
    ],
    orbsLeft: {
      for (final o in (j['orbs_left'] as List? ?? const []))
        if (o is num) o.toInt(),
    },
    orbsBanked: (j['orbs_banked'] as num?)?.toInt() ?? 0,
    orbsToOpen: (j['orbs_to_open'] as num?)?.toInt() ?? 14,
    exitOpen: j['exit_open'] as bool? ?? false,
    cherry: (j['cherry'] as Map?)?['state'] as String? ?? 'waiting',
    powerMs: (j['power_ms'] as num?)?.toInt() ?? 0,
    dashCharges: ((j['dash'] as Map?)?['charges'] as num?)?.toInt() ?? 0,
    dashToward: ((j['dash'] as Map?)?['toward'] as num?)?.toInt() ?? 0,
    surgeGhost: ((j['surge'] as Map?)?['ghost'] as num?)?.toInt(),
    surgeMs: ((j['surge'] as Map?)?['ms'] as num?)?.toInt() ?? 0,
    surgeReadyMs: ((j['surge'] as Map?)?['ready_ms'] as num?)?.toInt() ?? 0,
    stun: [
      for (final s in (j['stun'] as List? ?? const [0, 0]))
        if (s is num) s.toInt(),
    ],
    runnerSlot: (j['runner_slot'] as num?)?.toInt() ?? 0,
    wins: [
      for (final w in (j['wins'] as List? ?? const [0, 0]))
        if (w is num) w.toInt(),
    ],
    nowMs: (j['now_ms'] as num?)?.toInt() ?? 0,
    banner: j['banner'] as String?,
    reconnecting: j['reconnecting'] as bool? ?? false,
    result: (j['result'] as Map?)?.cast<String, dynamic>(),
  );

  /// A finished match, rebuilt from the saved state: the result screen reads
  /// the same fields a live snapshot carries.
  factory MazeSnapshot.finished(Map<String, dynamic> saved, {int? mySlot}) {
    final wins = [
      for (final w in (saved['wins'] as List? ?? const [0, 0]))
        if (w is num) w.toInt(),
    ];
    return MazeSnapshot(
      phase: 'finished',
      round: (saved['round'] as num?)?.toInt() ?? 2,
      clockMs: 0,
      countdownMs: 0,
      resultMs: 0,
      chars: const [],
      orbsLeft: const <int>{},
      orbsBanked: 0,
      orbsToOpen: 14,
      exitOpen: false,
      cherry: 'waiting',
      powerMs: 0,
      dashCharges: 0,
      dashToward: 0,
      surgeGhost: null,
      surgeMs: 0,
      surgeReadyMs: 0,
      stun: const [0, 0],
      runnerSlot: (saved['runner_slot'] as num?)?.toInt() ?? (mySlot ?? 0),
      wins: wins,
      nowMs: 0,
      banner: null,
      reconnecting: false,
      result: null,
    );
  }

  MazeChar? charOf(String id) {
    for (final c in chars) {
      if (c.id == id) return c;
    }
    return null;
  }
}

/// The board a phone draws: the map and the snapshot that came with it, plus
/// this phone's slot (0 creator, 1 partner) so it knows which side it plays.
class MazeSession {
  final MazeMap map;
  final MazeSnapshot? snapshot;
  final Map<String, dynamic>? saved;
  final int? slot;

  const MazeSession({required this.map, this.snapshot, this.saved, this.slot});

  factory MazeSession.fromJson(Map<String, dynamic> j) => MazeSession(
    map: MazeMap.fromJson(
      (j['map'] as Map?)?.cast<String, dynamic>() ?? const {},
    ),
    snapshot: j['snapshot'] is Map
        ? MazeSnapshot.fromJson((j['snapshot'] as Map).cast<String, dynamic>())
        : null,
    saved: (j['saved'] as Map?)?.cast<String, dynamic>(),
    slot: (j['slot'] as num?)?.toInt(),
  );
}

class BirdhouseApi {
  bool get configured => AppConfig.serverUrl.isNotEmpty;

  // Tokens live in Android Keystore-backed storage (flutter_secure_storage
  // v10 default cipher), never in plain preferences.
  final _storage = const FlutterSecureStorage();
  String? _access;
  Future<void>? _refreshing; // single-flight: rotation kills reused tokens

  Uri _uri(String path) => Uri.parse('${AppConfig.serverUrl}$path');

  Future<void> _storeTokens(Map<String, dynamic> tokens) async {
    _access = tokens['access_token'] as String;
    await _storage.write(key: 'access_token', value: _access);
    await _storage.write(
      key: 'refresh_token',
      value: tokens['refresh_token'] as String,
    );
  }

  Future<void> _clearTokens() async {
    _access = null;
    await _storage.delete(key: 'access_token');
    await _storage.delete(key: 'refresh_token');
  }

  Future<http.Response> _send(
    String method,
    String path,
    Map<String, dynamic>? body,
    bool auth,
  ) async {
    if (auth) _access ??= await _storage.read(key: 'access_token');
    try {
      final request = http.Request(method, _uri(path))
        ..headers['content-type'] = 'application/json';
      if (auth && _access != null) {
        request.headers['authorization'] = 'Bearer $_access';
      }
      if (body != null) request.body = jsonEncode(body);
      final streamed = await request.send().timeout(
        const Duration(seconds: 15),
      );
      return await http.Response.fromStream(streamed);
    } on ApiException {
      rethrow;
    } catch (_) {
      throw const ApiException('offline');
    }
  }

  /// One JSON call. On 401 with auth, refreshes once (rotation: the new
  /// refresh token replaces the old in storage before retrying) and
  /// retries the original call once. A failed refresh clears the session.
  Future<Map<String, dynamic>> _call(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool auth = true,
    bool retried = false,
  }) async {
    final res = await _send(method, path, body, auth);
    final json = res.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 200 && res.statusCode < 300) {
      online.value = true; // a 2xx is proof the server is reachable
      return json;
    }
    if (auth && res.statusCode == 401 && !retried) {
      await _refresh();
      return _call(method, path, body: body, auth: auth, retried: true);
    }
    throw ApiException(
      json['error'] as String? ?? 'http_${res.statusCode}',
      res.statusCode,
    );
  }

  Future<void> _refresh() => _refreshing ??= () async {
    try {
      final refresh = await _storage.read(key: 'refresh_token');
      if (refresh == null) throw const ApiException('session_expired');
      final json = await _call(
        'POST',
        '/v1/auth/refresh',
        body: {'refresh_token': refresh},
        auth: false,
      );
      await _storeTokens(json['tokens'] as Map<String, dynamic>);
    } on ApiException catch (e) {
      if (e.code != 'offline') await _clearTokens();
      throw e.code == 'offline' ? e : const ApiException('session_expired');
    } finally {
      _refreshing = null;
    }
  }();

  // --- auth ---

  /// Returns the one-time recovery code to show at setup.
  Future<String> register(
    String username,
    String password, {
    String? timezone,
  }) async {
    final json = await _call(
      'POST',
      '/v1/auth/register',
      body: {'username': username, 'password': password, 'timezone': ?timezone},
      auth: false,
    );
    await _storeTokens(json['tokens'] as Map<String, dynamic>);
    return json['recovery_code'] as String;
  }

  Future<void> login(String username, String password) async {
    final json = await _call(
      'POST',
      '/v1/auth/login',
      body: {'username': username, 'password': password},
      auth: false,
    );
    await _storeTokens(json['tokens'] as Map<String, dynamic>);
  }

  Future<Me> me() async {
    final j = await _call('GET', '/v1/me');
    final partner = j['partner'] as Map<String, dynamic>?;
    final streak = j['streak'] as Map<String, dynamic>?;
    return Me(
      j['username'] as String,
      j['paired'] as bool? ?? false,
      j['disconnected'] as bool? ?? false,
      partner?['username'] as String?,
      character: j['character'] as String?,
      partnerCharacter: partner?['character'] as String?,
      houseName: j['house_name'] as String?,
      partnerOnline: partner?['online'] as bool? ?? false,
      partnerLastSeen: DateTime.tryParse(
        partner?['last_seen_at'] as String? ?? '',
      )?.toLocal(),
      togetherSince: j['together_since'] as String?,
      anniversary: j['anniversary'] as String?,
      daysTogether: (j['days_together'] as num?)?.toInt(),
      streak: (streak?['count'] as num?)?.toInt() ?? 0,
      freezes: (streak?['freezes'] as num?)?.toInt() ?? 0,
      timezone: j['timezone'] as String?,
    );
  }

  /// Sets my IANA timezone (the couple day keys off it); null clears.
  Future<void> setTimezone(String? timezone) =>
      _call('PUT', '/v1/me/timezone', body: {'timezone': timezone});

  /// Sets or clears the couple's anniversary (yyyy-mm-dd, or null).
  Future<void> setAnniversary(String? date) =>
      _call('PUT', '/v1/me/anniversary', body: {'date': date});

  /// Changes the character shown for this account at any time.
  Future<void> setCharacter(String character) =>
      _call('PUT', '/v1/me/character', body: {'character': character});

  /// Saves the first-run choices: character, house name and first surprise.
  /// The surprise is delivered as a love note when the accounts pair.
  Future<void> setFirstRun({
    required String character,
    String? houseName,
    String? surprise,
  }) => _call(
    'PUT',
    '/v1/me/first-run',
    body: {
      'character': character,
      'house_name': houseName,
      'surprise': surprise,
    },
  );

  /// Forgot password: recovery code gives a new password and a new code.
  /// Returns the fresh recovery code; tokens are stored, so the caller is
  /// signed in afterwards.
  Future<String> recover(
    String username,
    String recoveryCode,
    String newPassword,
  ) async {
    final json = await _call(
      'POST',
      '/v1/auth/recover',
      body: {
        'username': username,
        'recovery_code': recoveryCode,
        'new_password': newPassword,
      },
      auth: false,
    );
    await _storeTokens(json['tokens'] as Map<String, dynamic>);
    return json['recovery_code'] as String;
  }

  /// Issues a fresh recovery code; the old one dies immediately.
  Future<String> regenerateRecovery(String password) async {
    final json = await _call(
      'POST',
      '/v1/auth/recovery/regenerate',
      body: {'password': password},
    );
    return json['recovery_code'] as String;
  }

  /// Changes the password; other sessions are revoked.
  Future<void> changePassword(String current, String next) => _call(
    'POST',
    '/v1/auth/password',
    body: {'current_password': current, 'new_password': next},
  );

  /// Log out everywhere this session's token family reached. The server
  /// revokes it; [forgetSession] clears the copy on the phone.
  Future<void> logout() async {
    await _call('POST', '/v1/auth/logout');
  }

  Future<void> logoutAll() => _call('POST', '/v1/auth/logout-all');

  /// Drop the tokens on this phone without calling the server (offline
  /// sign out, or a session the server already rejected).
  Future<void> forgetSession() => _clearTokens();

  /// True when a refresh token is already on the phone, so the app can try
  /// to restore a session before showing the sign-in screens.
  Future<bool> get hasSession async =>
      (await _storage.read(key: 'refresh_token')) != null;

  // --- house: notes ---

  /// Newest first; the server caps the list.
  Future<List<LoveNote>> notes() async {
    final j = await _call('GET', '/v1/notes');
    return [
      for (final n in (j['notes'] as List? ?? const []))
        LoveNote.fromJson(n as Map<String, dynamic>),
    ];
  }

  Future<LoveNote> createNote(String body) async =>
      LoveNote.fromJson(await _call('POST', '/v1/notes', body: {'body': body}));

  Future<void> deleteNote(String id) => _call('DELETE', '/v1/notes/$id');

  Future<LoveNote> markNoteRead(String id) async =>
      LoveNote.fromJson(await _call('POST', '/v1/notes/$id/read'));

  // --- house: plans ---

  /// [status] is planned, done or cancelled; omitted means all of them.
  Future<List<Plan>> plans({String? status}) async {
    final j = await _call(
      'GET',
      status == null ? '/v1/plans' : '/v1/plans?status=$status',
    );
    return [
      for (final p in (j['plans'] as List? ?? const []))
        Plan.fromJson(p as Map<String, dynamic>),
    ];
  }

  Future<Plan> createPlan({
    required String title,
    String? notes,
    String? location,
    required DateTime startsAt,
    String? status,
  }) async => Plan.fromJson(
    await _call(
      'POST',
      '/v1/plans',
      body: {
        'title': title,
        'notes': notes,
        'location': location,
        'starts_at': startsAt.toUtc().toIso8601String(),
        'status': ?status,
      },
    ),
  );

  Future<Plan> replacePlan(
    String id, {
    required String title,
    String? notes,
    String? location,
    required DateTime startsAt,
    String? status,
  }) async => Plan.fromJson(
    await _call(
      'PUT',
      '/v1/plans/$id',
      body: {
        'title': title,
        'notes': notes,
        'location': location,
        'starts_at': startsAt.toUtc().toIso8601String(),
        'status': ?status,
      },
    ),
  );

  Future<void> deletePlan(String id) => _call('DELETE', '/v1/plans/$id');

  // --- house: bucket list ---

  Future<List<BucketItem>> bucket() async {
    final j = await _call('GET', '/v1/bucket');
    return [
      for (final b in (j['items'] as List? ?? const []))
        BucketItem.fromJson(b as Map<String, dynamic>),
    ];
  }

  Future<BucketItem> createBucketItem({
    required String title,
    String? notes,
    String? targetDate,
  }) async => BucketItem.fromJson(
    await _call(
      'POST',
      '/v1/bucket',
      body: {'title': title, 'notes': notes, 'target_date': targetDate},
    ),
  );

  Future<BucketItem> replaceBucketItem(
    String id, {
    required String title,
    String? notes,
    String? targetDate,
    bool? done,
  }) async => BucketItem.fromJson(
    await _call(
      'PUT',
      '/v1/bucket/$id',
      body: {
        'title': title,
        'notes': notes,
        'target_date': targetDate,
        'done': ?done,
      },
    ),
  );

  Future<void> deleteBucketItem(String id) => _call('DELETE', '/v1/bucket/$id');

  // --- date ideas (spec 9) ---

  /// Votes on every idea, keyed by the idea's slug: `me` and `partner`.
  /// Every idea this house can see, with both votes.
  Future<IdeaDeck> ideas() async =>
      IdeaDeck.fromJson(await _call('GET', '/v1/ideas'));

  /// One vote. A vote that makes a match puts the idea on the bucket list
  /// on the server, and the answer says so.
  Future<IdeaDeck> ideaVote(String idea, bool liked) async => IdeaDeck.fromJson(
    await _call('POST', '/v1/ideas/vote', body: {'idea': idea, 'liked': liked}),
  );

  /// This December's shared advent doors.
  Future<AdventState> advent() async =>
      AdventState.fromJson(await _call('GET', '/v1/advent'));

  Future<AdventState> adventOpen(int day) async =>
      AdventState.fromJson(await _call('POST', '/v1/advent/$day/open'));

  Future<AdventState> adventDone(int day, {bool done = true}) async =>
      AdventState.fromJson(
        await _call('POST', '/v1/advent/$day/done', body: {'done': done}),
      );

  /// Asks the server's AI for a few new ideas for this house.
  Future<IdeaDeck> ideasMore() async =>
      IdeaDeck.fromJson(await _call('POST', '/v1/ideas/more'));

  /// One idea for this week, leaning on what the house liked.
  Future<IdeaDeck> ideasWeekly() async =>
      IdeaDeck.fromJson(await _call('POST', '/v1/ideas/weekly'));

  /// A new five-question quiz pack written for this house.
  Future<void> quizGenerate() async {
    await _call('POST', '/v1/quizzes/more');
  }

  Future<CharadesWords> charadesWords() async =>
      CharadesWords.fromJson(await _call('GET', '/v1/charades/words'));

  Future<CharadesWords> charadesMore() async =>
      CharadesWords.fromJson(await _call('POST', '/v1/charades/more'));

  // --- house: memories and media ---

  Future<List<MemoryItem>> memories() async {
    final j = await _call('GET', '/v1/memories');
    return [
      for (final m in (j['memories'] as List? ?? const []))
        MemoryItem.fromJson(m as Map<String, dynamic>),
    ];
  }

  Future<MemoryItem> createMemory({
    required String title,
    String? body,
    required String happenedOn,
    List<String> mediaIds = const [],
  }) async => MemoryItem.fromJson(
    await _call(
      'POST',
      '/v1/memories',
      body: {
        'title': title,
        'body': body,
        'happened_on': happenedOn,
        'media_ids': mediaIds,
      },
    ),
  );

  Future<MemoryItem> replaceMemory(
    String id, {
    required String title,
    String? body,
    required String happenedOn,
    List<String>? mediaIds,
  }) async => MemoryItem.fromJson(
    await _call(
      'PUT',
      '/v1/memories/$id',
      body: {
        'title': title,
        'body': body,
        'happened_on': happenedOn,
        'media_ids': ?mediaIds,
      },
    ),
  );

  Future<void> deleteMemory(String id) => _call('DELETE', '/v1/memories/$id');

  /// Uploads bytes: presign, PUT to the bucket, then complete. Returns the
  /// ready media row.
  Future<MediaItem> uploadMedia(List<int> bytes, String contentType) async {
    final presign = await _call(
      'POST',
      '/v1/media/presign-upload',
      body: {'content_type': contentType, 'content_length': bytes.length},
    );
    final uploadUrl = presign['upload_url'] as String;
    final mediaId = presign['media_id'] as String;
    try {
      final res = await http
          .put(
            Uri.parse(uploadUrl),
            headers: {'content-type': contentType},
            body: bytes,
          )
          .timeout(const Duration(seconds: 60));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw const ApiException('media_unreachable');
      }
    } on ApiException {
      rethrow;
    } catch (_) {
      throw const ApiException('media_unreachable');
    }
    return MediaItem.fromJson(
      await _call('POST', '/v1/media/$mediaId/complete'),
    );
  }

  /// Deletes an upload whose owner (a drawing or memory) failed to save, so
  /// the failure leaves no orphan object in the bucket. Best effort: the
  /// caller is already reporting the original error.
  Future<void> discardMedia(String id) async {
    try {
      await _call('DELETE', '/v1/media/$id');
    } catch (_) {}
  }

  // --- house: drawings ---

  Future<List<Drawing>> drawings() async {
    final j = await _call('GET', '/v1/drawings');
    return [
      for (final d in (j['drawings'] as List? ?? const []))
        Drawing.fromJson(d as Map<String, dynamic>),
    ];
  }

  Future<Drawing> createDrawing(String mediaId, {String? caption}) async =>
      Drawing.fromJson(
        await _call(
          'POST',
          '/v1/drawings',
          body: {'media_id': mediaId, 'caption': caption},
        ),
      );

  Future<void> deleteDrawing(String id) => _call('DELETE', '/v1/drawings/$id');

  // --- house: location ---

  /// Shares my latest point (overwrites the previous one).
  Future<void> putLocation(double lat, double lng) =>
      _call('PUT', '/v1/location', body: {'lat': lat, 'lng': lng});

  /// Stops sharing: the stored point is deleted.
  Future<void> clearLocation() => _call('DELETE', '/v1/location');

  /// The partner's latest point, if they share one.
  Future<PartnerLocation?> partnerLocation() async {
    final j = await _call('GET', '/v1/location');
    final p = j['partner'] as Map<String, dynamic>?;
    return p == null ? null : PartnerLocation.fromJson(p);
  }

  // --- quizzes and streak ---

  Future<List<QuizPackSummary>> quizzes() async => (await quizPacks()).packs;

  /// Quiz packs plus whether this server can write more.
  Future<({List<QuizPackSummary> packs, bool canGenerate})> quizPacks() async {
    final j = await _call('GET', '/v1/quizzes');
    return (
      packs: [
        for (final p in (j['packs'] as List? ?? const []))
          QuizPackSummary.fromJson(p as Map<String, dynamic>),
      ],
      canGenerate: j['can_generate'] as bool? ?? false,
    );
  }

  Future<Quiz> quiz(String id) async =>
      Quiz.fromJson(await _call('GET', '/v1/quizzes/$id'));

  Future<Quiz> answerQuiz(String id, List<int> answers) async => Quiz.fromJson(
    await _call('POST', '/v1/quizzes/$id', body: {'answers': answers}),
  );

  Future<StreakInfo> streak() async =>
      StreakInfo.fromJson(await _call('GET', '/v1/streak'));

  Future<StreakInfo> streakRepair() async =>
      StreakInfo.fromJson(await _call('POST', '/v1/streak/repair'));

  // --- push ---

  Future<void> registerPush(String token) => _call(
    'POST',
    '/v1/push/register',
    body: {'token': token, 'platform': 'android'},
  );

  Future<void> unregisterPush() => _call('DELETE', '/v1/push/register');

  // --- pairing ---

  /// Fresh house + invite code. 409 already_has_house if one exists.
  Future<String> pairingCreate() async =>
      (await _call('POST', '/v1/pairing/create'))['code'] as String;

  Future<void> pairingJoin(String code) =>
      _call('POST', '/v1/pairing/join', body: {'code': code});

  /// Old code inert, both sides disconnected, house data kept.
  Future<String> pairingRegenerate() async =>
      (await _call('POST', '/v1/pairing/regenerate'))['code'] as String;

  /// Ends the house for both and deletes everything shared in it.
  Future<void> pairingUnlink() => _call('POST', '/v1/pairing/unlink');

  /// Deletes my account. Refused while paired (unlink first).
  Future<void> deleteAccount(String password) =>
      _call('DELETE', '/v1/me', body: {'password': password});

  // --- Daily Spark (sealed) ---

  Future<Spark> sparkToday() async =>
      Spark.fromJson(await _call('GET', '/v1/spark/today'));

  Future<Spark> sparkAnswer(String answer) async => Spark.fromJson(
    await _call('POST', '/v1/spark/today', body: {'answer': answer}),
  );

  // --- Coins economy ---

  Future<EconomySummary> economy() async =>
      EconomySummary.fromJson(await _call('GET', '/v1/economy'));

  Future<List<LedgerEntry>> ledger() async {
    final j = await _call('GET', '/v1/economy/ledger');
    return [
      for (final e in (j['entries'] as List? ?? const []))
        LedgerEntry.fromJson(e as Map<String, dynamic>),
    ];
  }

  /// Move coins from my personal wallet into the shared house jar.
  Future<void> jarMove(int amount, String idem) =>
      _call('POST', '/v1/economy/jar', body: {'amount': amount, 'idem': idem});

  Future<void> equipPip({String? accessory, String? habitat}) => _call(
    'PUT',
    '/v1/pip',
    body: {'accessory': accessory, 'habitat': habitat},
  );

  /// Suggest the bird's name. It changes only once the partner accepts.
  Future<void> proposePetName(String name) =>
      _call('POST', '/v1/pet/propose', body: {'name': name});

  /// Accept the partner's pending name suggestion.
  Future<void> acceptPetName() => _call('POST', '/v1/pet/accept');

  Future<({List<ShopItem> items, List<CustomReward> custom, int customMax})>
  shop() async {
    final j = await _call('GET', '/v1/shop');
    return (
      items: [
        for (final i in (j['items'] as List? ?? const []))
          ShopItem.fromJson(i as Map<String, dynamic>),
      ],
      custom: [
        for (final c in (j['custom'] as List? ?? const []))
          CustomReward.fromJson(c as Map<String, dynamic>),
      ],
      customMax: (j['custom_max'] as num?)?.toInt() ?? 1000,
    );
  }

  Future<Map<String, dynamic>> buyItem(
    String itemKey, {
    required String target,
    required String payFrom,
    required String idem,
  }) => _call(
    'POST',
    '/v1/shop/buy',
    body: {
      'item_key': itemKey,
      'target': target,
      'pay_from': payFrom,
      'idem': idem,
    },
  );

  Future<void> createCustomReward(
    String title,
    String? description,
    int price,
    String idem,
  ) => _call(
    'POST',
    '/v1/shop/custom',
    body: {
      'title': title,
      'description': description,
      'price': price,
      'idem': idem,
    },
  );

  Future<void> deleteCustomReward(String id) =>
      _call('DELETE', '/v1/shop/custom/$id');

  Future<void> buyCustomReward(String id, String idem) =>
      _call('POST', '/v1/shop/custom/$id/buy', body: {'idem': idem});

  Future<List<PromiseItem>> promises() async {
    final j = await _call('GET', '/v1/promises');
    return [
      for (final p in (j['promises'] as List? ?? const []))
        PromiseItem.fromJson(p as Map<String, dynamic>),
    ];
  }

  Future<PromiseItem> promiseAction(
    String id,
    String action, {
    DateTime? startsAt,
  }) async => PromiseItem.fromJson(
    await _call(
      'POST',
      '/v1/promises/$id',
      body: {
        'action': action,
        if (startsAt != null) 'starts_at': startsAt.toUtc().toIso8601String(),
      },
    ),
  );

  // --- games: turn sync between the two phones ---

  /// Games in the house, newest first, optionally by status or kind.
  Future<List<GameInfo>> gamesList({String? status, String? kind}) async {
    final query = [
      if (status != null) 'status=$status',
      if (kind != null) 'kind=$kind',
    ].join('&');
    final j = await _call('GET', '/v1/games${query.isEmpty ? '' : '?$query'}');
    return [
      for (final g in (j['games'] as List? ?? const []))
        GameInfo.fromJson(g as Map<String, dynamic>),
    ];
  }

  /// Invites the partner to [kind]. Special games keep setup data private.
  Future<GameInfo> gameCreate(
    String kind,
    Map<String, dynamic> state, {
    String firstTurn = 'me',
    Map<String, dynamic>? secret,
  }) async => GameInfo.fromJson(
    await _call(
      'POST',
      '/v1/games',
      body: {
        'kind': kind,
        'state': state,
        'first_turn': firstTurn,
        'secret': ?secret,
      },
    ),
  );

  Future<GameInfo> gameGet(String id) async =>
      GameInfo.fromJson(await _call('GET', '/v1/games/$id'));

  Future<GameInfo> gameLockSecret(
    String id,
    Map<String, dynamic> secret,
  ) async => GameInfo.fromJson(
    await _call('POST', '/v1/games/$id/lock', body: {'secret': secret}),
  );

  Future<List<GuessWhoCharacter>> guessWhoCharacters() async {
    final j = await _call('GET', '/v1/games/characters');
    return [
      for (final c in (j['characters'] as List? ?? const []))
        GuessWhoCharacter.fromJson(c as Map<String, dynamic>),
    ];
  }

  /// Turns after [afterSeq], oldest first: the move log as lines.
  Future<List<GameTurn>> gameTurns(String id, {int afterSeq = 0}) async {
    final j = await _call('GET', '/v1/games/$id/turns?after_seq=$afterSeq');
    return [
      for (final t in (j['turns'] as List? ?? const []))
        GameTurn.fromJson(t as Map<String, dynamic>),
    ];
  }

  Future<GameInfo> gameAccept(String id) async =>
      GameInfo.fromJson(await _call('POST', '/v1/games/$id/accept'));

  Future<GameInfo> gameDecline(String id) async =>
      GameInfo.fromJson(await _call('POST', '/v1/games/$id/decline'));

  Future<GameInfo> gameCancel(String id) async =>
      GameInfo.fromJson(await _call('POST', '/v1/games/$id/cancel'));

  /// Sends one turn: the move line for the log and the whole new state.
  /// [expectedVersion] is the version this phone saw, so two phones cannot
  /// both move; a mismatch answers version_conflict. The response carries
  /// the turn's seq.
  /// Saves in-progress board state without changing the turn (Charades
  /// rounds, Word Connect bonus words, Shikaku lift and undo).
  Future<GameInfo> gameState(
    String id,
    Map<String, dynamic> state,
    int expectedVersion,
  ) async => GameInfo.fromJson(
    await _call(
      'POST',
      '/v1/games/$id/state',
      body: {'state': state, 'expected_version': expectedVersion},
    ),
  );

  Future<({GameInfo game, int seq})> gameTurn(
    String id,
    Map<String, dynamic> move,
    Map<String, dynamic> state,
    int expectedVersion, {
    String nextTurn = 'partner',
  }) async {
    final j = await _call(
      'POST',
      '/v1/games/$id/turn',
      body: {
        'move': move,
        'state': state,
        'expected_version': expectedVersion,
        'next_turn': nextTurn,
      },
    );
    return (game: GameInfo.fromJson(j), seq: (j['seq'] as num?)?.toInt() ?? 0);
  }

  Future<GameInfo> gameResign(String id) async =>
      GameInfo.fromJson(await _call('POST', '/v1/games/$id/resign'));

  Future<GameInfo> gameFinish(
    String id,
    String winner, {
    Map<String, dynamic>? state,
  }) async => GameInfo.fromJson(
    await _call(
      'POST',
      '/v1/games/$id/finish',
      body: {'winner': winner, 'state': ?state},
    ),
  );

  /// Finished-game running score per kind, from my point of view.
  Future<List<GameTally>> gamesSummary() async {
    final j = await _call('GET', '/v1/games/summary');
    return [
      for (final k in (j['by_kind'] as List? ?? const []))
        GameTally.fromJson(k as Map<String, dynamic>),
    ];
  }

  // --- maze chase (game 20): a live match, server-owned ---

  /// The map plus the current snapshot. Rejoining a live match lands here.
  Future<MazeSession> mazeSession(String id) async =>
      MazeSession.fromJson(await _call('GET', '/v1/games/$id/maze'));

  /// Both phones arrive here; the second one starts the countdown.
  Future<MazeSession> mazeJoin(String id) async =>
      MazeSession.fromJson(await _call('POST', '/v1/games/$id/maze/join'));

  /// Wanted directions and ability triggers only: the server owns positions.
  Future<void> mazeInput(String id, List<Map<String, dynamic>> inputs) =>
      _call('POST', '/v1/games/$id/maze/input', body: {'inputs': inputs});

  /// Keeps this phone counted as present for the pause and cleanup rules.
  Future<void> mazeBeat(String id) => _call('POST', '/v1/games/$id/maze/beat');

  // --- WebSocket: canvas strokes, presence and game events ---

  /// Real connectivity signal (spec "offline honesty, end-to-end"): true
  /// when the app can currently reach the house server. Set by the socket
  /// loop (connect/drop) and by HTTP 2xx outcomes — never guessed, so
  /// screens can label stale data instead of implying liveness.
  final ValueNotifier<bool> online = ValueNotifier(false);

  IOWebSocketChannel? _socket;
  StreamController<Map<String, dynamic>>? _events;
  Timer? _ping;
  int _holds = 0; // open listeners: the canvas and a linked game share one
  bool _socketClosed = true;
  // Bumped on every open and release so an old loop can never touch the
  // socket of a newer one.
  int _wsGen = 0;

  /// Partner events on one socket: presence, canvas_snapshot, stroke, text,
  /// clear, and `game` for a linked game. Every caller holds the socket
  /// once and releases it when it leaves ([releaseWs]); the socket closes
  /// when the last hold is gone. Reconnects with a pause until released; a
  /// 401 on upgrade triggers one refresh before retrying.
  /// shortcut: no outbox, strokes drawn while disconnected are dropped
  /// (they stay on the local canvas). Upgrade: queue and replay on
  /// reconnect if offline drawing ever matters.
  Stream<Map<String, dynamic>> wsEvents() {
    final controller = _events ??=
        StreamController<Map<String, dynamic>>.broadcast();
    _holds++;
    if (_socketClosed) {
      _socketClosed = false;
      final gen = ++_wsGen;
      unawaited(_wsLoop(controller, gen));
    }
    return controller.stream;
  }

  /// Drops this caller's hold; the last one closes the socket.
  void releaseWs() {
    if (_holds == 0) return;
    _holds--;
    if (_holds > 0) return;
    _wsGen++;
    _socketClosed = true;
    _ping?.cancel();
    _socket?.sink.close();
    _socket = null;
    online.value = false;
  }

  /// Sends one message on the open socket. The server relays `game`
  /// payloads to the partner and never stores them, so this is the fast
  /// path a live board uses; it is a no-op while the socket is down.
  void wsSend(String type, Map<String, dynamic> payload) {
    if (_socket == null || _socketClosed) return;
    _socket!.sink.add(jsonEncode({'type': type, 'payload': payload}));
  }

  Future<void> _wsLoop(
    StreamController<Map<String, dynamic>> controller,
    int gen,
  ) async {
    var refreshed = false;
    while (!_socketClosed && gen == _wsGen) {
      IOWebSocketChannel? channel;
      try {
        _access ??= await _storage.read(key: 'access_token');
        if (gen != _wsGen) break;
        final wsUri = _uri('/v1/ws')
            .replace(scheme: _uri('/v1/ws').scheme == 'https' ? 'wss' : 'ws');
        channel = IOWebSocketChannel.connect(
          wsUri,
          headers: {'authorization': 'Bearer $_access'},
        );
        await channel.ready.timeout(const Duration(seconds: 10));
        if (gen != _wsGen) {
          await channel.sink.close();
          break;
        }
        _socket = channel;
        online.value = true;
        refreshed = false;
        // Listeners that keep state catch up on what they missed while
        // the socket was down.
        controller.add({'type': 'connected'});
        _ping?.cancel();
        _ping = Timer.periodic(const Duration(seconds: 60), (_) {
          if (gen == _wsGen) _socket?.sink.add(jsonEncode({'type': 'ping'}));
        });
        await for (final raw in channel.stream) {
          if (_socketClosed || gen != _wsGen) break;
          final msg = jsonDecode(raw as String) as Map<String, dynamic>;
          if (msg['type'] != 'pong') controller.add(msg);
        }
      } catch (_) {
        online.value = false;
        unawaited(channel?.sink.close());
        if (gen != _wsGen) break;
        if (!_socketClosed && !refreshed) {
          refreshed = true;
          try {
            await _refresh();
            continue;
          } catch (_) {
            // fall through to the pause; pages show the partner away
          }
        }
      }
      if (gen == _wsGen) {
        _ping?.cancel();
        _ping = null;
        _socket = null;
        online.value = false;
        controller.add({'type': 'presence', 'partner_online': false});
        await Future<void>.delayed(const Duration(seconds: 3));
      }
    }
  }

  /// Partner canvas events (the same socket as [wsEvents]).
  Stream<Map<String, dynamic>> canvasEvents() => wsEvents();

  /// Relay one canvas event: stroke / text / clear with a JSON payload.
  /// Returns false when disconnected (event dropped, see shortcut above).
  bool sendCanvas(String type, Map<String, dynamic> payload) {
    final channel = _socket;
    if (channel == null) return false;
    channel.sink.add(jsonEncode({'type': type, 'payload': payload}));
    return true;
  }

  /// Releases the canvas's hold on the socket ([releaseWs]).
  void closeCanvas() => releaseWs();
}
