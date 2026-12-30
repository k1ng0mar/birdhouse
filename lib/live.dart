import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'api_client.dart';
import 'session.dart';

/// One write the partner made, as the server announced it: a topic
/// ("notes", "quiz", "games", ...) and the path id when there is one.
/// Topic "*" means the socket reconnected and anything may have moved.
class LiveChange {
  final String topic;
  final String? id;
  const LiveChange(this.topic, [this.id]);

  bool any(Set<String> topics) => topic == '*' || topics.contains(topic);
}

/// App-wide live updates. While the app is in the foreground and paired,
/// it holds the socket and turns the server's `changed` events into
/// [changes], so every screen reloads the moment the partner does
/// something. Push still covers a closed app.
///
/// Nothing here writes to the server: a write would come back to the
/// partner as another change and the two phones would ping-pong.
abstract final class Live {
  static StreamSubscription<Map<String, dynamic>>? _sub;
  static final _changes = StreamController<LiveChange>.broadcast();
  static Timer? _sessionDebounce;
  static Timer? _widgetDebounce;

  static Stream<LiveChange> get changes => _changes.stream;

  /// Partner presence from the same socket, for screens that show it.
  static final ValueNotifier<bool> partnerOnline = ValueNotifier(false);

  /// Calls [onChange] for changes in [topics] (and for reconnects).
  static StreamSubscription<LiveChange> watch(
    Set<String> topics,
    void Function(LiveChange change) onChange,
  ) => changes.where((c) => c.any(topics)).listen(onChange);

  static bool get running => _sub != null;

  /// Returns true when it opened a new socket; a fresh socket asks for a
  /// quiet refresh on 'connected'.
  static bool start() {
    if (_sub != null || !api.configured || !Couple.paired) return false;
    _sub = api.wsEvents().listen(_onEvent);
    return true;
  }

  static void stop() {
    final sub = _sub;
    if (sub == null) return;
    _sub = null;
    unawaited(sub.cancel());
    api.releaseWs();
    _sessionDebounce?.cancel();
    _widgetDebounce?.cancel();
    partnerOnline.value = false;
  }

  /// Feeds one change in by hand, for a write made on this phone that
  /// other screens on this phone should see straight away.
  static void local(String topic, [String? id]) =>
      _changes.add(LiveChange(topic, id));

  static void _onEvent(Map<String, dynamic> msg) {
    switch (msg['type']) {
      case 'presence':
        partnerOnline.value = msg['partner_online'] == true;
      case 'connected':
        _emit(const LiveChange('*'));
      case 'changed':
        final topic = msg['topic'];
        if (topic is! String) return;
        _emit(LiveChange(topic, msg['id'] as String?));
    }
  }

  static void _emit(LiveChange change) {
    _changes.add(change);
    // Names, days, streak and coins live on Session and economy; a burst
    // of changes costs one quiet refresh.
    _sessionDebounce?.cancel();
    _sessionDebounce = Timer(
      const Duration(milliseconds: 250),
      () => unawaited(Session.refreshQuiet()),
    );
    // Home-screen widgets follow, less urgently.
    _widgetDebounce?.cancel();
    _widgetDebounce = Timer(
      const Duration(seconds: 4),
      () => unawaited(Session.publishWidgets()),
    );
  }
}
