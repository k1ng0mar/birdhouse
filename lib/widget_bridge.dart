import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

/// The ten home-screen widgets. [receiver] is the Android Glance receiver
/// class home_widget broadcasts updates to; [target] is the deep-link slug
/// a tap opens the app with (`birdhouse://widget/<target>`).
enum BirdhouseWidgetKind {
  daysTogether('DaysTogetherReceiver', 'days-together', 'Days Together'),
  usStreak('UsStreakReceiver', 'us-streak', 'Us Streak'),
  loveNote('LoveNoteReceiver', 'love-note', 'Love Note'),
  canvas('CanvasReceiver', 'canvas', 'Canvas'),
  dailySpark('DailySparkReceiver', 'daily-spark', 'Daily Spark'),
  mega('MegaReceiver', 'mega', 'Mega'),
  plansCountdown(
    'PlansCountdownReceiver',
    'plans-countdown',
    'Plans Countdown',
  ),
  liveDistance('LiveDistanceReceiver', 'live-distance', 'Distance'),
  memories('MemoriesReceiver', 'memories', 'Memories'),
  daysCompact('DaysCompactReceiver', 'days-compact', 'Days Compact');

  const BirdhouseWidgetKind(this.receiver, this.target, this.label);

  final String receiver;
  final String target;
  final String label;

  String get qualifiedReceiver => 'com.thatonebird.birdhouse.widgets.$receiver';
}

/// Card colours Widget Studio offers. 0 keeps the widget's own card colour;
/// the rest are the brand cards the Kotlin side maps to Nest tokens.
const widgetBackgrounds = <String, int>{
  'Default': 0,
  'Paper': 1,
  'Ink': 2,
  'Citron': 3,
  'Cobalt': 4,
  'Tangerine': 5,
};

/// Paid Widget Studio looks (server grants `look:<name>`); the style ids
/// match the Kotlin WidgetData mapping.
const paidWidgetLooks = <String, int>{
  'Midnight': 6,
  'Tide': 7,
  'Ember': 8,
  'Grove': 9,
};

const paidLookGrants = <int, String>{
  6: 'look:midnight',
  7: 'look:tide',
  8: 'look:ember',
  9: 'look:grove',
};

/// Everything the widgets render, in one snapshot. The app owns the truth;
/// widgets only ever read the last published snapshot.
class WidgetSnapshot {
  const WidgetSnapshot({
    required this.selfName,
    required this.partnerName,
    required this.togetherSince,
    required this.streakDays,
    required this.streakSelfDone,
    required this.streakPartnerDone,
    required this.hideText,
    this.noteText,
    this.noteFrom,
    this.noteAt,
    this.sparkQuestion,
    this.sparkStatus,
    this.sparkState,
    this.canvasImagePath,
    this.canvasCaption,
    this.canvasFrom,
    this.canvasAt,
    this.nextPlanTitle,
    this.nextPlanAt,
    this.distanceKm,
    this.partnerSeenAt,
    this.memoryTitle,
    this.memoryAt,
    this.memoryImagePath,
  });

  final String selfName;
  final String partnerName;

  /// Anniversary date. The widget counts days from this itself (inclusive:
  /// the day you got together is day 1), so the count rolls over at
  /// midnight without the app running.
  final DateTime togetherSince;

  final int streakDays;

  /// Who has shown up today, for the streak widget's waiting state
  /// ("Your partner showed up. Your turn." / "Waiting on your partner.").
  final bool streakSelfDone;
  final bool streakPartnerDone;

  /// Hide-text setting (security audit 2026-12-15, M3). When true, note
  /// text, the Spark question and the doodle caption are not written to
  /// widget storage at all, and the widgets independently refuse to render
  /// them if stale values are present. Widgets then show only that a note
  /// or Spark exists.
  final bool hideText;

  final String? noteText;

  /// Who wrote the note; defaults to [partnerName] on the widget.
  final String? noteFrom;
  final DateTime? noteAt;

  final String? sparkQuestion;

  /// Preformatted status line, e.g. "Your partner answered · your turn".
  final String? sparkStatus;

  /// Who has answered today: "fresh" (neither yet), "yours" (partner
  /// answered, you have not), "waiting" (you answered, partner has not) or
  /// "both". The widgets use it to highlight the card that needs you.
  final String? sparkState;

  /// Absolute path to a PNG of the partner's latest drawing in app-private
  /// storage. The file must outlive the publish call.
  final String? canvasImagePath;
  final String? canvasCaption;
  final String? canvasFrom;
  final DateTime? canvasAt;

  /// The next planned entry from /v1/plans, if any.
  final String? nextPlanTitle;
  final DateTime? nextPlanAt;

  /// Distance between the two partners in km, when both share a location.
  final double? distanceKm;

  /// When the partner was last seen (online within 2 minutes).
  final DateTime? partnerSeenAt;

  /// Latest memory (title, date, absolute path to its first photo).
  final String? memoryTitle;
  final DateTime? memoryAt;
  final String? memoryImagePath;
}

/// Writes widget data to home_widget shared prefs and refreshes every
/// widget. Android only; calls are no-ops elsewhere.
///
/// Key contract (read by WidgetCommon.kt, keep in sync):
///   bh_paired bool, bh_self_name String, bh_partner_name String,
///   bh_together_since_ms int (epoch ms), bh_streak_days int,
///   bh_streak_self_done bool, bh_streak_partner_done bool,
///   bh_note_text String, bh_note_from String, bh_note_at_ms int,
///   bh_spark_question String, bh_spark_status String, bh_spark_state String,
///   bh_canvas_image_path String, bh_canvas_caption String,
///   bh_canvas_from String, bh_canvas_at_ms int,
///   bh_next_plan_title String, bh_next_plan_at_ms int,
///   bh_distance_km double, bh_partner_seen_at_ms int,
///   bh_memory_title String, bh_memory_path String, bh_memory_at_ms int,
///   `bh_hide_text` bool, `bh_style_<kind>_bg` int, `bh_style_<kind>_photo` String.
///
/// Widget prefs are plaintext app-private storage, readable by anyone
/// holding the phone via the widgets themselves (audit M3). Never publish
/// tokens, answers or anything beyond what a widget shows; the distance in
/// km is only published while the partner shares a location.
///
/// Taps open the app with `birdhouse://widget/<target>`: the intent-filter in
/// AndroidManifest.xml plus lib/main.dart's `tabForWidget` route them to the
/// tab the widget is about. Publishing is driven by lib/session.dart.
abstract final class WidgetBridge {
  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> publish(WidgetSnapshot snapshot) async {
    if (!_isAndroid) return;
    final hide = snapshot.hideText;
    await Future.wait([
      HomeWidget.saveWidgetData<bool>('bh_paired', true),
      HomeWidget.saveWidgetData<String>('bh_self_name', snapshot.selfName),
      HomeWidget.saveWidgetData<String>(
        'bh_partner_name',
        snapshot.partnerName,
      ),
      HomeWidget.saveWidgetData<int>(
        'bh_together_since_ms',
        snapshot.togetherSince.millisecondsSinceEpoch,
      ),
      HomeWidget.saveWidgetData<int>('bh_streak_days', snapshot.streakDays),
      HomeWidget.saveWidgetData<bool>(
        'bh_streak_self_done',
        snapshot.streakSelfDone,
      ),
      HomeWidget.saveWidgetData<bool>(
        'bh_streak_partner_done',
        snapshot.streakPartnerDone,
      ),
      HomeWidget.saveWidgetData<String>(
        'bh_note_text',
        hide ? '' : (snapshot.noteText ?? ''),
      ),
      HomeWidget.saveWidgetData<String>(
        'bh_note_from',
        snapshot.noteFrom ?? '',
      ),
      HomeWidget.saveWidgetData<int>(
        'bh_note_at_ms',
        snapshot.noteAt?.millisecondsSinceEpoch ?? 0,
      ),
      HomeWidget.saveWidgetData<String>(
        'bh_spark_question',
        hide ? '' : (snapshot.sparkQuestion ?? ''),
      ),
      HomeWidget.saveWidgetData<String>(
        'bh_spark_status',
        snapshot.sparkStatus ?? '',
      ),
      HomeWidget.saveWidgetData<String>(
        'bh_spark_state',
        snapshot.sparkState ?? '',
      ),
      HomeWidget.saveWidgetData<String>(
        'bh_canvas_image_path',
        snapshot.canvasImagePath ?? '',
      ),
      HomeWidget.saveWidgetData<String>(
        'bh_canvas_caption',
        hide ? '' : (snapshot.canvasCaption ?? ''),
      ),
      HomeWidget.saveWidgetData<String>(
        'bh_canvas_from',
        snapshot.canvasFrom ?? '',
      ),
      HomeWidget.saveWidgetData<int>(
        'bh_canvas_at_ms',
        snapshot.canvasAt?.millisecondsSinceEpoch ?? 0,
      ),
      HomeWidget.saveWidgetData<String>(
        'bh_next_plan_title',
        snapshot.nextPlanTitle ?? '',
      ),
      HomeWidget.saveWidgetData<int>(
        'bh_next_plan_at_ms',
        snapshot.nextPlanAt?.millisecondsSinceEpoch ?? 0,
      ),
      HomeWidget.saveWidgetData<double>(
        'bh_distance_km',
        snapshot.distanceKm ?? -1,
      ),
      HomeWidget.saveWidgetData<int>(
        'bh_partner_seen_at_ms',
        snapshot.partnerSeenAt?.millisecondsSinceEpoch ?? 0,
      ),
      HomeWidget.saveWidgetData<String>(
        'bh_memory_title',
        hide ? '' : (snapshot.memoryTitle ?? ''),
      ),
      HomeWidget.saveWidgetData<String>(
        'bh_memory_path',
        snapshot.memoryImagePath ?? '',
      ),
      HomeWidget.saveWidgetData<int>(
        'bh_memory_at_ms',
        snapshot.memoryAt?.millisecondsSinceEpoch ?? 0,
      ),
      HomeWidget.saveWidgetData<bool>('bh_hide_text', hide),
    ]);
    await _refreshAll();
  }

  /// Widget Studio: per-widget card colour and optional photo background.
  static Future<void> saveStyle(
    BirdhouseWidgetKind kind, {
    required int background,
    String? photoPath,
  }) async {
    if (!_isAndroid) return;
    await HomeWidget.saveWidgetData<int>(
      'bh_style_${kind.target}_bg',
      background,
    );
    await HomeWidget.saveWidgetData<String>(
      'bh_style_${kind.target}_photo',
      photoPath ?? '',
    );
    await HomeWidget.updateWidget(qualifiedAndroidName: kind.qualifiedReceiver);
  }

  /// Unpair/delete: widgets fall back to the setup placeholder and every
  /// piece of couple content is removed from widget storage. Styles stay:
  /// they are the user's own setting, not couple content.
  static Future<void> clear() async {
    if (!_isAndroid) return;
    await Future.wait([
      HomeWidget.saveWidgetData<bool>('bh_paired', false),
      for (final key in const [
        'bh_self_name',
        'bh_partner_name',
        'bh_note_text',
        'bh_note_from',
        'bh_spark_question',
        'bh_spark_status',
        'bh_spark_state',
        'bh_canvas_image_path',
        'bh_canvas_caption',
        'bh_canvas_from',
        'bh_next_plan_title',
        'bh_memory_title',
        'bh_memory_path',
      ])
        HomeWidget.saveWidgetData<String>(key, null),
      for (final key in const [
        'bh_together_since_ms',
        'bh_streak_days',
        'bh_note_at_ms',
        'bh_canvas_at_ms',
        'bh_next_plan_at_ms',
        'bh_partner_seen_at_ms',
        'bh_memory_at_ms',
      ])
        HomeWidget.saveWidgetData<int>(key, null),
      for (final key in const [
        'bh_streak_self_done',
        'bh_streak_partner_done',
        'bh_hide_text',
      ])
        HomeWidget.saveWidgetData<bool>(key, null),
      HomeWidget.saveWidgetData<double>('bh_distance_km', -1),
    ]);
    await _refreshAll();
  }

  /// Ask the launcher to pin [kind] to the home screen (Widget Studio).
  /// Returns false where the launcher does not support pinning.
  static Future<bool> requestPin(BirdhouseWidgetKind kind) async {
    if (!_isAndroid) return false;
    final supported = await HomeWidget.isRequestPinWidgetSupported();
    if (supported != true) return false;
    await HomeWidget.requestPinWidget(
      qualifiedAndroidName: kind.qualifiedReceiver,
    );
    return true;
  }

  static Future<void> _refreshAll() => Future.wait([
    for (final kind in BirdhouseWidgetKind.values)
      HomeWidget.updateWidget(qualifiedAndroidName: kind.qualifiedReceiver),
  ]);
}
