import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/io.dart';

import 'app_config.dart';

/// The one client for the Rust server (server/README.md is the API map).
///
/// Demo fallback: when [AppConfig.serverUrl] is empty the app never calls
/// this and every screen runs on demo_data, exactly as before wiring.
/// shortcut: fallback is "no server configured", not "server unreachable";
/// a configured-but-down server surfaces an error instead of silently
/// dropping a real couple into demo data. Upgrade path if that ever
/// matters: an explicit "continue offline" choice on the error, never
/// automatic.
final api = BirdhouseApi();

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
    'unauthorized' => 'That username and password do not match.',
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
  const Me(this.username, this.paired, this.disconnected, this.partnerUsername);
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
    if (res.statusCode >= 200 && res.statusCode < 300) return json;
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
  Future<String> register(String username, String password) async {
    final json = await _call(
      'POST',
      '/v1/auth/register',
      body: {'username': username, 'password': password},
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
    return Me(
      j['username'] as String,
      j['paired'] as bool? ?? false,
      j['disconnected'] as bool? ?? false,
      partner?['username'] as String?,
    );
  }

  // --- pairing ---

  /// Fresh house + invite code. 409 already_has_house if one exists.
  Future<String> pairingCreate() async =>
      (await _call('POST', '/v1/pairing/create'))['code'] as String;

  Future<void> pairingJoin(String code) =>
      _call('POST', '/v1/pairing/join', body: {'code': code});

  /// Old code inert, both sides disconnected, house data kept.
  Future<String> pairingRegenerate() async =>
      (await _call('POST', '/v1/pairing/regenerate'))['code'] as String;

  // --- Daily Spark (sealed) ---

  Future<Spark> sparkToday() async =>
      Spark.fromJson(await _call('GET', '/v1/spark/today'));

  Future<Spark> sparkAnswer(String answer) async => Spark.fromJson(
    await _call('POST', '/v1/spark/today', body: {'answer': answer}),
  );

  // --- canvas WebSocket ---

  IOWebSocketChannel? _canvas;
  StreamController<Map<String, dynamic>>? _canvasEvents;
  Timer? _ping;
  bool _canvasClosed = true;

  /// Partner canvas events: presence, canvas_snapshot, stroke, text,
  /// clear. Reconnects with a pause until [closeCanvas]; a 401 on
  /// upgrade triggers one refresh before retrying.
  /// shortcut: no outbox, strokes drawn while disconnected are dropped
  /// (they stay on the local canvas). Upgrade: queue and replay on
  /// reconnect if offline drawing ever matters.
  Stream<Map<String, dynamic>> canvasEvents() {
    _canvasClosed = false;
    final controller = _canvasEvents ??=
        StreamController<Map<String, dynamic>>.broadcast();
    unawaited(_canvasLoop(controller));
    return controller.stream;
  }

  Future<void> _canvasLoop(
    StreamController<Map<String, dynamic>> controller,
  ) async {
    var refreshed = false;
    while (!_canvasClosed) {
      try {
        _access ??= await _storage.read(key: 'access_token');
        final wsUri = _uri('/v1/ws')
            .replace(scheme: _uri('/v1/ws').scheme == 'https' ? 'wss' : 'ws');
        final channel = IOWebSocketChannel.connect(
          wsUri,
          headers: {'authorization': 'Bearer $_access'},
        );
        await channel.ready;
        _canvas = channel;
        refreshed = false;
        _ping?.cancel();
        _ping = Timer.periodic(const Duration(seconds: 60), (_) {
          _canvas?.sink.add(jsonEncode({'type': 'ping'}));
        });
        await for (final raw in channel.stream) {
          if (_canvasClosed) break;
          final msg = jsonDecode(raw as String) as Map<String, dynamic>;
          if (msg['type'] != 'pong') controller.add(msg);
        }
      } catch (_) {
        if (!_canvasClosed && !refreshed) {
          refreshed = true;
          try {
            await _refresh();
            continue;
          } catch (_) {
            // fall through to the pause; page shows partner away
          }
        }
      }
      _ping?.cancel();
      _canvas = null;
      if (!_canvasClosed) {
        controller.add({'type': 'presence', 'partner_online': false});
        await Future<void>.delayed(const Duration(seconds: 3));
      }
    }
  }

  /// Relay one canvas event: stroke / text / clear with a JSON payload.
  /// Returns false when disconnected (event dropped, see shortcut above).
  bool sendCanvas(String type, Map<String, dynamic> payload) {
    final channel = _canvas;
    if (channel == null) return false;
    channel.sink.add(jsonEncode({'type': type, 'payload': payload}));
    return true;
  }

  void closeCanvas() {
    _canvasClosed = true;
    _ping?.cancel();
    _canvas?.sink.close();
    _canvas = null;
  }
}
