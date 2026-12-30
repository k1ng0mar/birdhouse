import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'api_client.dart';
import 'economy.dart';
import 'format.dart';
import 'games/game_link.dart';
import 'live.dart';
import 'location.dart';
import 'push.dart';
import 'widget_bridge.dart';

/// Leaves the shell for the sign-in screens; [everywhere] revokes every
/// session of the account, not just this phone's.
typedef SignOut = void Function({bool everywhere});

/// What the server owns, mirrored into one place the screens read.
///
/// Static like [api], which is what this app already does: the
/// shell is a single instance for one couple, and threading names through
/// sixty call sites (and the top-level `gamePlayerName`) buys nothing here.
/// Values stay empty until a server answers, so a build with no
/// BIRDHOUSE_SERVER shows an empty house rather than stand-in data.
abstract final class Couple {
  static bool paired = false;
  // No fallback data: before /v1/me answers (or with no server) the couple
  // is empty, and a configured shell is only reachable after a successful
  // read, so real pairs never see stand-in values.
  static String selfName = '';
  static String partnerName = '';

  /// First-run character picks ("robin", "sparrow", "owl", "swan"), or
  /// null for an account set up before the guided flow.
  static String? selfCharacter;
  static String? partnerCharacter;

  /// Shared house name from first-run, if one was chosen.
  static String? houseName;
  static int daysTogether = 0;
  static String togetherSince = '';

  /// The same day one as a date, for the widgets' day count. Null until
  /// the server answers.
  static DateTime? sinceDate;

  /// The settable anniversary (yyyy-mm-dd), null when none is set.
  static String? anniversary;

  static int streak = 0;

  /// Streak freezes in the bank (0 to 2).
  static int freezes = 0;

  /// Partner presence from /v1/me: online means seen within 2 minutes.
  static bool partnerOnline = false;
  static DateTime? partnerLastSeen;

  /// My IANA timezone as the server has it.
  static String? timezone;

  /// First letter up: usernames are handles ("bird"), the UI says "Bird".
  static String display(String handle) => handle.isEmpty
      ? handle
      : handle[0].toUpperCase() + handle.substring(1).toLowerCase();

  static void apply(Me me) {
    paired = me.paired;
    selfName = display(me.username);
    // No partner yet is a label, not a blank: every sentence built from
    // this name would otherwise gain a gap ("wait for .").
    partnerName = me.partnerUsername == null
        ? 'Partner'
        : display(me.partnerUsername!);
    selfCharacter = me.character;
    partnerCharacter = me.partnerCharacter;
    houseName = me.houseName;
    streak = me.streak;
    freezes = me.freezes;
    partnerOnline = me.partnerOnline;
    partnerLastSeen = me.partnerLastSeen;
    timezone = me.timezone;
    anniversary = me.anniversary;
    final days = me.daysTogether;
    if (days != null && days > 0) daysTogether = days;
    final since = me.togetherSince == null
        ? null
        : DateTime.tryParse(me.togetherSince!);
    if (since != null) {
      sinceDate = since;
      togetherSince = formatDate(since);
    }
  }

  /// Back to an empty couple: used on sign out and when there is no server.
  static void reset() {
    paired = false;
    selfName = '';
    partnerName = '';
    selfCharacter = null;
    partnerCharacter = null;
    houseName = null;
    daysTogether = 0;
    togetherSince = '';
    sinceDate = null;
    anniversary = null;
    streak = 0;
    freezes = 0;
    partnerOnline = false;
    partnerLastSeen = null;
  }
}

/// Loading, publishing and signing out, so the gate and the screens stay
/// thin. Every call degrades instead of throwing: a partner who cannot be
/// reached should leave the last known values alone, not blank the app.
abstract final class Session {
  static const _storage = FlutterSecureStorage();
  static const _hideTextKey = 'hide_widget_text';

  /// Bumped after every refresh so screens showing server data reload.
  static final ValueNotifier<int> revision = ValueNotifier(0);

  /// Security audit M3: the widget shows the note by default; the setting
  /// lives on the phone only, like the tokens.
  static bool hideText = false;

  static Future<void> loadSettings() async {
    try {
      hideText = await _storage.read(key: _hideTextKey) == 'true';
    } catch (_) {
      // No keystore on this platform: keep the default rather than fail.
      hideText = false;
    }
    await LocationService.loadSetting();
  }

  static Future<void> setHideText(bool value) async {
    hideText = value;
    try {
      await _storage.write(key: _hideTextKey, value: '$value');
    } catch (_) {
      // The widget still gets this session's value below.
    }
    await publishWidgets();
  }

  /// Tells the server this partner's IANA timezone when it differs (the
  /// couple day, Spark and streak key off it). Best effort.
  static Future<void> syncTimezone() async {
    if (!api.configured) return;
    try {
      final dynamic tz = await FlutterTimezone.getLocalTimezone();
      final name = tz is String ? tz : tz.identifier as String;
      if (name.isEmpty || name == Couple.timezone) return;
      await api.setTimezone(name);
      Couple.timezone = name;
    } catch (_) {
      // Leave the server's fallback in place; try again on next resume.
    }
  }

  /// Reads /v1/me into [Couple]. Throws only what the caller must act on:
  /// an expired session, or a server that cannot be reached.
  static Future<Me> restore() async {
    final me = await api.me();
    Couple.apply(me);
    if (me.paired) {
      await syncTimezone();
      unawaited(eco.refresh());
    } else {
      _lastWidgets = null;
      eco.clear();
      try {
        await WidgetBridge.clear();
      } catch (_) {
        // Still continue to pairing; the next sign-out clears again.
      }
    }
    return me;
  }

  /// Pull-to-refresh and resume: the day count, names and coins come back
  /// first and the screens reload; the slow parts (a GPS fix, the
  /// timezone write, widget images) carry on in the background so the
  /// spinner never waits on them. Failures are ignored on purpose.
  static Future<void> refresh() async {
    if (!api.configured) {
      revision.value++;
      return;
    }
    final paired = await _readMe();
    revision.value++;
    if (paired == true) {
      unawaited(() async {
        await syncTimezone();
        await LocationService.pushNow();
        await publishWidgets();
      }());
    } else if (paired == false) {
      // The partner unlinked the house: clear the home-screen widgets
      // and cached coins so none of the shared data stays on this phone.
      eco.clear();
      Live.stop();
      unawaited(WidgetBridge.clear());
    }
  }

  /// The live-update path: reads only, never writes, so a partner's
  /// change cannot bounce back as another change.
  static Future<void> refreshQuiet() async {
    if (!api.configured) return;
    final paired = await _readMe();
    if (paired == false) {
      eco.clear();
      Live.stop();
    }
    revision.value++;
  }

  /// /v1/me and the coins side by side. Null when the server could not be
  /// read: keep what we have, the shell is already showing real values.
  static Future<bool?> _readMe() async {
    try {
      final results = await Future.wait<Object?>([
        api.me(),
        if (Couple.paired) eco.refresh(),
      ]);
      final me = results.first as Me;
      final wasPaired = Couple.paired;
      Couple.apply(me);
      if (!me.paired) _lastWidgets = null;
      if (me.paired && !wasPaired) await eco.refresh();
      return me.paired;
    } catch (_) {
      return null;
    }
  }

  /// Downloads a presigned image into app-private storage for the widgets.
  static Future<String?> _saveImage(String url, String name) async {
    try {
      final res = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 30));
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/$name');
      await file.writeAsBytes(res.bodyBytes, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// The last snapshot written to the home screen, so one failed fetch
  /// keeps its old value instead of blanking a widget.
  static WidgetSnapshot? _lastWidgets;

  /// Writes the widget snapshot. Needs a paired account; the five reads run
  /// side by side, and anything the server cannot answer for keeps its last
  /// published value rather than inventing or erasing one.
  static Future<void> publishWidgets() async {
    if (!api.configured || !Couple.paired) return;
    var noteOk = false;
    var sparkOk = false;
    var drawOk = false;
    var planOk = false;
    var memOk = false;
    String? noteText;
    String? noteFrom;
    DateTime? noteAt;
    String? sparkQuestion;
    String? sparkStatus;
    var sparkState = 'none';
    var selfDone = false;
    var partnerDone = false;
    String? canvasPath;
    String? canvasCaption;
    DateTime? canvasAt;
    String? planTitle;
    DateTime? planAt;
    String? memoryTitle;
    DateTime? memoryAt;
    String? memoryPath;

    await Future.wait([
      () async {
        try {
          final notes = await api.notes();
          final theirs = notes.where((n) => !n.mine).toList();
          if (theirs.isNotEmpty) {
            noteText = theirs.first.body;
            noteFrom = Couple.partnerName;
            noteAt = theirs.first.createdAt;
          }
          noteOk = true;
        } catch (_) {
          // Keep the last published note.
        }
      }(),
      () async {
        try {
          final spark = await api.sparkToday();
          sparkQuestion = spark.prompt;
          selfDone = spark.myAnswer != null;
          partnerDone = spark.partnerAnswered;
          sparkStatus = spark.partnerAnswer != null
              ? 'Both answered.'
              : selfDone
              ? 'Waiting on ${Couple.partnerName}.'
              : partnerDone
              ? '${Couple.partnerName} answered.'
              : 'Not answered yet.';
          sparkState = spark.partnerAnswer != null
              ? 'both'
              : selfDone
              ? 'waiting'
              : partnerDone
              ? 'yours'
              : 'fresh';
          sparkOk = true;
        } catch (_) {
          // Keep the last Spark line.
        }
      }(),
      () async {
        try {
          final drawings = await api.drawings();
          final theirs = drawings.where((d) => !d.mine).toList();
          if (theirs.isNotEmpty) {
            final d = theirs.first;
            final url = d.media?.downloadUrl;
            if (url != null) {
              canvasPath = await _saveImage(url, 'canvas_latest.png');
            }
            canvasCaption = d.caption;
            canvasAt = d.createdAt;
          }
          drawOk = true;
        } catch (_) {
          // Keep the last drawing line.
        }
      }(),
      () async {
        try {
          final plans = await api.plans(status: 'planned');
          final now = DateTime.now();
          final upcoming =
              plans
                  .where((p) => p.startsAt != null && p.startsAt!.isAfter(now))
                  .toList()
                ..sort((a, b) => a.startsAt!.compareTo(b.startsAt!));
          if (upcoming.isNotEmpty) {
            planTitle = upcoming.first.title;
            planAt = upcoming.first.startsAt;
          }
          planOk = true;
        } catch (_) {
          // Keep the last plan line.
        }
      }(),
      () async {
        try {
          final memories = await api.memories();
          if (memories.isNotEmpty) {
            final m = memories.first;
            memoryTitle = m.title;
            memoryAt = DateTime.tryParse(m.happenedOn);
            final url = m.media.isEmpty ? null : m.media.first.downloadUrl;
            if (url != null) {
              memoryPath = await _saveImage(url, 'memory_latest.jpg');
            }
          }
          memOk = true;
        } catch (_) {
          // Keep the last memory line.
        }
      }(),
    ]);

    final distance = await LocationService.distanceKm();

    final since =
        Couple.sinceDate ??
        (Couple.daysTogether > 0
            ? DateTime.now().subtract(Duration(days: Couple.daysTogether - 1))
            : DateTime.now());
    final prev = _lastWidgets;
    final snapshot = WidgetSnapshot(
      selfName: Couple.selfName,
      partnerName: Couple.partnerName,
      togetherSince: since,
      streakDays: Couple.streak,
      streakSelfDone: sparkOk ? selfDone : (prev?.streakSelfDone ?? false),
      streakPartnerDone: sparkOk
          ? partnerDone
          : (prev?.streakPartnerDone ?? false),
      hideText: hideText,
      noteText: noteOk ? noteText : prev?.noteText,
      noteFrom: noteOk ? noteFrom : prev?.noteFrom,
      noteAt: noteOk ? noteAt : prev?.noteAt,
      sparkQuestion: sparkOk ? sparkQuestion : prev?.sparkQuestion,
      sparkStatus: sparkOk ? sparkStatus : prev?.sparkStatus,
      sparkState: sparkOk ? sparkState : prev?.sparkState,
      canvasImagePath: drawOk ? canvasPath : prev?.canvasImagePath,
      canvasCaption: drawOk ? canvasCaption : prev?.canvasCaption,
      canvasFrom: drawOk ? Couple.partnerName : prev?.canvasFrom,
      canvasAt: drawOk ? canvasAt : prev?.canvasAt,
      nextPlanTitle: planOk ? planTitle : prev?.nextPlanTitle,
      nextPlanAt: planOk ? planAt : prev?.nextPlanAt,
      distanceKm: distance,
      partnerSeenAt: Couple.partnerLastSeen,
      memoryTitle: memOk ? memoryTitle : prev?.memoryTitle,
      memoryAt: memOk ? memoryAt : prev?.memoryAt,
      memoryImagePath: memOk ? memoryPath : prev?.memoryImagePath,
    );
    _lastWidgets = snapshot;
    await WidgetBridge.publish(snapshot);
  }

  /// Sign out of this session and leave nothing of the couple on the home
  /// screen or on disk that the next person could read. [everywhere]
  /// revokes every session of this account on the server (audit H2), so a
  /// lost phone is signed out too.
  static Future<void> signOut({bool everywhere = false}) async {
    if (api.configured) {
      try {
        await PushService.disable();
      } catch (_) {
        // Firebase not in this build.
      }
      try {
        await (everywhere ? api.logoutAll() : api.logout());
      } on ApiException {
        // Offline or already revoked: forgetting locally is still correct.
      }
    }
    await api.forgetSession();
    try {
      await WidgetBridge.clear();
    } catch (_) {
      // The next publish or launch clears the widget data again.
    }
    Couple.reset();
    _lastWidgets = null;
    eco.clear();
    Live.stop();
    GameLink.closeAll();
    revision.value++;
  }

  /// Ends the house for both and deletes everything shared in it. The
  /// caller then signs out (the gate's onSignOut does the local cleanup);
  /// doing it here too would sign out twice.
  static Future<void> unlink() async {
    await api.pairingUnlink();
  }
}
