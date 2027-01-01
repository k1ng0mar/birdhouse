import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'api_client.dart';
import 'games/game_link.dart';
import 'session.dart';

/// FCM wake-ups (audit M2: type + opaque id only, never content). The
/// notification text is composed here from the type; the app fetches the
/// real content from our own server after waking.
///
/// Needs a Firebase project: android/app/google-services.json at build
/// time and FCM_SERVICE_ACCOUNT_FILE on the server. Without it [enable]
/// returns false and the Profile toggle stays off.

// Runs in a background isolate with no app state: no Couple names, no
// Session. So compose the line from the type alone, without a refresh.
String _bgCopy(String type) => switch (type) {
  'note' => 'A note from your partner.',
  'spark' => 'Your partner answered the Daily Spark.',
  'quiz' => 'Your partner answered a quiz. Your turn.',
  'drawing' => 'A drawing is waiting.',
  'plan' => 'A new plan was added.',
  'bucket' => 'A new idea landed in the bucket list.',
  'bucket_match' => 'You both liked an idea.',
  'memory' => 'A new memory was added.',
  'gift' => 'You have something waiting.',
  'promise' => 'A promise moved forward.',
  'pairing' => 'Your partner is here.',
  'unlink' => 'The house was unlinked.',
  'game_invite' => 'You were invited to a game.',
  'game_accepted' => 'Your partner accepted the game.',
  'game_turn' => 'Your move in a game.',
  'game_finished' => 'A game finished.',
  _ => 'New from your partner.',
};

NotificationDetails _bgDetails() => const NotificationDetails(
  android: AndroidNotificationDetails(
    'birdhouse',
    'Birdhouse',
    channelDescription: 'Notes, Spark answers, plans, drawings and games.',
    importance: Importance.high,
    priority: Priority.high,
  ),
);

@pragma('vm:entry-point')
Future<void> _onBackgroundMessage(RemoteMessage message) async {
  // Data-only wake-up while backgrounded or killed: show the local
  // notification here (the foreground path composes the richer one).
  // Without this the OS wakes the app and shows nothing.
  final type = message.data['type'] as String? ?? '';
  try {
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
    await plugin.show(
      type.isEmpty ? 0 : type.hashCode,
      'Birdhouse',
      _bgCopy(type),
      _bgDetails(),
      payload: type,
    );
  } catch (_) {
    // No Play Services or no permission: the app still opens on tap.
  }
}

abstract final class PushService {
  static bool _ready = false;
  static final _local = FlutterLocalNotificationsPlugin();

  /// Set by main.dart: opens the tab that suits a push [type].
  static void Function(String type)? onOpen;

  static Future<bool>? _initFuture;

  /// One init at a time: main.dart calls init and registerToken together.
  static Future<bool> init() =>
      _ready ? Future.value(true) : (_initFuture ??= _init());

  static Future<bool> _init() async {
    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(_onBackgroundMessage);
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      await _local.initialize(
        const InitializationSettings(android: android),
        onDidReceiveNotificationResponse: (response) {
          final type = response.payload;
          if (type != null) onOpen?.call(type);
        },
      );
      // A data-only push killed the app and showed a local notification:
      // its tap is here, not in getInitialMessage.
      final launch = await _local.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) {
        final payload = launch?.notificationResponse?.payload;
        if (payload != null && payload.isNotEmpty) onOpen?.call(payload);
      }
      const channel = AndroidNotificationChannel(
        'birdhouse',
        'Birdhouse',
        description: 'Notes, Spark answers, plans, drawings and games.',
        importance: Importance.high,
      );
      await _local
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.createNotificationChannel(channel);
      FirebaseMessaging.onMessage.listen(_onForeground);
      FirebaseMessaging.onMessageOpenedApp.listen((m) {
        onOpen?.call(m.data['type'] as String? ?? '');
      });
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) onOpen?.call(initial.data['type'] as String? ?? '');
      _watchTokenRefresh();
      _ready = true;
      return true;
    } catch (_) {
      // No google-services.json in this build, or no Play services.
      _initFuture = null;
      return false;
    }
  }

  /// Sends a rotated FCM token to the server, once: [_init] succeeds once.
  static void _watchTokenRefresh() {
    FirebaseMessaging.instance.onTokenRefresh.listen((token) async {
      if (!api.configured) return;
      try {
        await api.registerPush(token);
      } catch (_) {
        // Next open registers it again.
      }
    });
  }

  /// Asks for notification permission and registers this device's token.
  /// Returns false when push is unavailable or refused.
  static Future<bool> enable() async {
    if (!await init()) return false;
    try {
      final settings = await FirebaseMessaging.instance.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        return false;
      }
      await registerToken();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Sends the current FCM token to the server (no-op when unavailable).
  static Future<void> registerToken() async {
    if (!api.configured) return;
    try {
      await init();
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null) return;
      await api.registerPush(token);
    } catch (_) {
      // Push stays unregistered; the app still works.
    }
  }

  /// Sign out: forget the token on the server and on this phone.
  static Future<void> disable() async {
    try {
      await api.unregisterPush();
    } catch (_) {
      // Offline sign out still clears locally.
    }
    try {
      await FirebaseMessaging.instance.deleteToken();
    } catch (_) {
      // Firebase not in this build.
    }
  }

  static Future<void> _onForeground(RemoteMessage message) async {
    final type = message.data['type'] as String? ?? '';
    final id = message.data['id'] as String?;
    // Compose before the refresh: an unlink clears the partner name.
    final copy = _copy(type);
    // Read only: the live socket is already reloading the screens, and a
    // write here would bounce back to the partner as another change.
    unawaited(Session.refreshQuiet());
    // The board for this game is open: its own chime said it already.
    if (type.startsWith('game_') && id != null && GameLink.isOpen(id)) return;
    try {
      await _local.show(
        DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'Birdhouse',
        copy,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'birdhouse',
            'Birdhouse',
            channelDescription:
                'Notes, Spark answers, plans, drawings and games.',
            importance: Importance.high,
            priority: Priority.high,
          ),
        ),
        payload: type,
      );
    } catch (_) {
      // A notification that cannot show is not worth failing over.
    }
  }

  /// Never content: the text is composed from the type alone.
  static String _copy(String type) => switch (type) {
    'note' => '${Couple.partnerName} left you a note.',
    'spark' => '${Couple.partnerName} answered the Daily Spark.',
    'quiz' => '${Couple.partnerName} answered a quiz and is waiting on you.',
    'drawing' => '${Couple.partnerName} sent a drawing.',
    'plan' => '${Couple.partnerName} added a plan.',
    'bucket' => '${Couple.partnerName} added a bucket list idea.',
    'bucket_match' => 'You both liked an idea. It is on your bucket list.',
    'memory' => '${Couple.partnerName} added a memory.',
    'gift' => '${Couple.partnerName} sent you something.',
    'promise' => 'A promise moved forward.',
    'pairing' => '${Couple.partnerName} is here.',
    'unlink' => '${Couple.partnerName} unlinked the house.',
    'game_invite' => '${Couple.partnerName} invited you to a game.',
    'game_accepted' => '${Couple.partnerName} accepted the game.',
    'game_turn' => 'Your move. ${Couple.partnerName} just played.',
    'game_finished' => 'A game finished.',
    _ => 'New from ${Couple.partnerName}.',
  };
}
