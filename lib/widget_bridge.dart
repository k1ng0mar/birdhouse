import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

/// The six home-screen widgets. [receiver] is the Android Glance receiver
/// class home_widget broadcasts updates to; [target] is the deep-link slug
/// a tap opens the app with (`birdhouse://widget/<target>`).
enum BirdhouseWidgetKind {
  daysTogether('DaysTogetherReceiver', 'days-together'),
  usStreak('UsStreakReceiver', 'us-streak'),
  loveNote('LoveNoteReceiver', 'love-note'),
  canvas('CanvasReceiver', 'canvas'),
  dailySpark('DailySparkReceiver', 'daily-spark'),
  mega('MegaReceiver', 'mega');

  const BirdhouseWidgetKind(this.receiver, this.target);

  final String receiver;
  final String target;

  String get qualifiedReceiver => 'app.birdhouse.birdhouse.widgets.$receiver';
}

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
    this.canvasImagePath,
    this.canvasCaption,
    this.canvasFrom,
  });

  final String selfName;
  final String partnerName;

  /// Anniversary date. The widget counts days from this itself (inclusive:
  /// the day you got together is day 1), so the count rolls over at
  /// midnight without the app running.
  final DateTime togetherSince;

  final int streakDays;

  /// Who has shown up today, for the streak widget's waiting state
  /// ("Leo showed up. Your turn." / "Waiting on Leo.").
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

  /// Preformatted status line, e.g. "Leo answered · your turn".
  final String? sparkStatus;

  /// Absolute path to a PNG of the latest doodle in app-private storage.
  /// Keep it at most ~1024px on the long edge; the widget downsamples
  /// anything bigger. The file must outlive the publish call.
  final String? canvasImagePath;
  final String? canvasCaption;

  /// Who drew it; defaults to [partnerName] on the widget.
  final String? canvasFrom;
}

/// Writes widget data to home_widget shared prefs and refreshes every
/// widget. Android only; calls are no-ops elsewhere.
///
/// Key contract (read by WidgetCommon.kt, keep in sync):
///   bh_paired bool, bh_self_name String, bh_partner_name String,
///   bh_together_since_ms int (epoch ms), bh_streak_days int,
///   bh_streak_self_done bool, bh_streak_partner_done bool,
///   bh_note_text String, bh_note_from String, bh_note_at_ms int,
///   bh_spark_question String, bh_spark_status String,
///   bh_canvas_image_path String, bh_canvas_caption String,
///   bh_canvas_from String, bh_hide_text bool.
///
/// Widget prefs are plaintext app-private storage, readable by anyone
/// holding the phone via the widgets themselves (audit M3). Never publish
/// tokens, location, or anything beyond what a widget shows.
///
/// Publish whenever any of this changes: pairing, a note/doodle/Spark
/// update, either partner showing up, the hide-text toggle, and on push
/// wake-up after fetching fresh state. Day rollover for days-together and
/// note age is recomputed by the widgets on their 30-minute refresh; the
/// streak waiting state is only as fresh as the last publish.
///
/// Taps open the app with `birdhouse://widget/<target>`; routing those URIs
/// (HomeWidget.widgetClicked / initiallyLaunchedFromHomeWidget) is not
/// wired into the shell yet.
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
      HomeWidget.saveWidgetData<bool>('bh_hide_text', hide),
    ]);
    await _refreshAll();
  }

  /// Unpair/delete: widgets fall back to the setup placeholder and every
  /// piece of couple content is removed from widget storage.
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
        'bh_canvas_image_path',
        'bh_canvas_caption',
        'bh_canvas_from',
      ])
        HomeWidget.saveWidgetData<String>(key, null),
      for (final key in const [
        'bh_together_since_ms',
        'bh_streak_days',
        'bh_note_at_ms',
      ])
        HomeWidget.saveWidgetData<int>(key, null),
      for (final key in const [
        'bh_streak_self_done',
        'bh_streak_partner_done',
        'bh_hide_text',
      ])
        HomeWidget.saveWidgetData<bool>(key, null),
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
