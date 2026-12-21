import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Every sound the app can make, by what it means rather than what file
/// it is. The files are Kenney's CC0 packs, see assets/licenses.
enum Sfx {
  tap,
  select,
  toggle,
  confirm,
  send,
  error,
  back,
  open,
  close,
  drop,
  place,
  slide,
  tick,
  clear,
  win,
  lose,
  turn,
  hit,
  miss,
  coin,
  flip,
  whoosh,
  pop,
  paddle,
  chime,
  chirp,
  sink,
  thud,
  question,
  swap,
}

/// How a touch should feel. Mapped to Android's predefined vibration
/// effects in MainActivity.kt, which are crisp on any phone with a decent
/// motor and fall back to a short pulse on older ones.
enum Buzz {
  /// The lightest: a selection moving, a tile under the finger.
  tick,

  /// A normal press.
  click,

  /// Something landed: a piece locked, a ship hit.
  heavy,

  /// Two quick pulses: a match, a win, a note arrived.
  double,

  /// Something went wrong.
  error,
}

/// Sound and haptics in one place, each with its own switch in Profile.
/// Off switches are honoured here, so callers just call [play] or [buzz].
abstract final class Feel {
  static const _storage = FlutterSecureStorage();
  static const _soundKey = 'feel_sound';
  static const _hapticsKey = 'feel_haptics';
  static const _channel = MethodChannel('birdhouse/haptics');

  static final ValueNotifier<bool> sound = ValueNotifier(true);
  static final ValueNotifier<bool> haptics = ValueNotifier(true);

  static final Map<Sfx, AudioPool> _pools = {};
  static bool _audioReady = false;

  /// Per-sound loudness, so a click never drowns a win.
  static double _volume(Sfx s) => switch (s) {
    Sfx.tap || Sfx.tick || Sfx.select || Sfx.slide => 0.45,
    Sfx.toggle || Sfx.swap || Sfx.back => 0.55,
    Sfx.win || Sfx.lose || Sfx.sink => 0.8,
    _ => 0.7,
  };

  /// The buzz a sound carries when the caller does not name one.
  static Buzz? _buzzFor(Sfx s) => switch (s) {
    Sfx.tap || Sfx.select || Sfx.toggle || Sfx.back || Sfx.swap => Buzz.tick,
    Sfx.tick || Sfx.slide => Buzz.tick,
    Sfx.drop || Sfx.place || Sfx.hit || Sfx.thud || Sfx.sink => Buzz.heavy,
    Sfx.win || Sfx.clear || Sfx.chime || Sfx.confirm => Buzz.double,
    Sfx.error || Sfx.lose => Buzz.error,
    Sfx.send || Sfx.paddle || Sfx.pop || Sfx.coin => Buzz.click,
    _ => null,
  };

  static Future<void> load() async {
    try {
      sound.value = await _storage.read(key: _soundKey) != 'false';
      haptics.value = await _storage.read(key: _hapticsKey) != 'false';
    } catch (_) {
      // No keystore: both stay on for this session.
    }
  }

  static Future<void> setSound(bool on) async {
    sound.value = on;
    if (on) buzz(Buzz.tick);
    try {
      await _storage.write(key: _soundKey, value: '$on');
    } catch (_) {}
    if (on) play(Sfx.toggle, haptic: false);
  }

  static Future<void> setHaptics(bool on) async {
    haptics.value = on;
    try {
      await _storage.write(key: _hapticsKey, value: '$on');
    } catch (_) {}
    if (on) buzz(Buzz.click);
  }

  /// Plays [s] with the buzz that belongs to it ([haptic] false for none,
  /// or name a different one with [buzzAs]). Never throws and never
  /// waits: a missing speaker must not stall a game tick.
  static void play(Sfx s, {bool haptic = true, Buzz? buzzAs}) {
    if (haptic) {
      final b = buzzAs ?? _buzzFor(s);
      if (b != null) buzz(b);
    }
    if (!sound.value) return;
    unawaited(_play(s));
  }

  static void buzz(Buzz b) {
    if (!haptics.value) return;
    unawaited(
      _channel.invokeMethod<void>(b.name).catchError((Object _) {
        // No vibrator, or an old engine: the framework's own as a fallback.
        return switch (b) {
          Buzz.tick => HapticFeedback.selectionClick(),
          Buzz.click => HapticFeedback.lightImpact(),
          Buzz.heavy || Buzz.error => HapticFeedback.heavyImpact(),
          Buzz.double => HapticFeedback.mediumImpact(),
        };
      }),
    );
  }

  static Future<void> _play(Sfx s) async {
    try {
      if (!_audioReady) {
        _audioReady = true;
        // Game sounds mix under the user's music instead of pausing it,
        // and stay quiet when the phone is on silent.
        await AudioPlayer.global.setAudioContext(
          AudioContext(
            android: const AudioContextAndroid(
              contentType: AndroidContentType.sonification,
              usageType: AndroidUsageType.game,
              audioFocus: AndroidAudioFocus.none,
            ),
          ),
        );
      }
      final pool = _pools[s] ??= await AudioPool.createFromAsset(
        path: 'sounds/${s.name}.ogg',
        maxPlayers: 3,
        playerMode: PlayerMode.lowLatency,
      );
      await pool.start(volume: _volume(s));
    } catch (_) {
      // A sound that cannot play is skipped; the game goes on.
    }
  }
}
