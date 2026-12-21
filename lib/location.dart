import 'dart:math' as math;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';

import 'api_client.dart';

/// Distance (location sharing) on this phone (audit M4: latest point only, overwritten
/// on the server, deleted when switched off). Off by default, and the
/// permission is asked in context when the toggle is turned on, never on
/// launch.
abstract final class LocationService {
  static const _storage = FlutterSecureStorage();
  static const _key = 'location_sharing';

  static bool enabled = false;

  static Future<void> loadSetting() async {
    try {
      enabled = await _storage.read(key: _key) == 'true';
    } catch (_) {
      enabled = false;
    }
  }

  static Future<void> _persist() async {
    try {
      await _storage.write(key: _key, value: '$enabled');
    } catch (_) {
      // Nothing to do: the setting still applies for this session.
    }
  }

  /// Turn sharing on (asks for permission first) or off (deletes the
  /// stored point on the server). Returns whether sharing ended up on.
  static Future<bool> setEnabled(bool value) async {
    if (value) {
      if (!await ensurePermission()) {
        enabled = false;
        await _persist();
        return false;
      }
      enabled = true;
      await _persist();
      await pushNow();
      return true;
    }
    enabled = false;
    await _persist();
    if (api.configured) {
      try {
        await api.clearLocation();
      } catch (_) {
        // Offline: the row goes on the next successful clear or unlink.
      }
    }
    return false;
  }

  /// True with foreground permission granted; asks once, in context.
  static Future<bool> ensurePermission() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return false;
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      return permission == LocationPermission.whileInUse ||
          permission == LocationPermission.always;
    } catch (_) {
      return false;
    }
  }

  static Future<Position?> _position() async {
    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 15),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  /// Sends my latest point when sharing is on. Never throws.
  static Future<void> pushNow() async {
    if (!api.configured || !enabled) return;
    final pos = await _position();
    if (pos == null) return;
    try {
      await api.putLocation(pos.latitude, pos.longitude);
    } catch (_) {
      // Offline: the next push or resume updates it.
    }
  }

  /// Distance to the partner's latest shared point, in km; null when
  /// either side is not sharing.
  static Future<double?> distanceKm() async {
    if (!api.configured || !enabled) return null;
    try {
      final partner = await api.partnerLocation();
      if (partner == null) return null;
      final pos = await _position();
      if (pos == null) return null;
      return haversineKm(pos.latitude, pos.longitude, partner.lat, partner.lng);
    } catch (_) {
      return null;
    }
  }

  static double haversineKm(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    const earth = 6371.0;
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(lat2 - lat1);
    final dLng = rad(lng2 - lng1);
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(rad(lat1)) *
            math.cos(rad(lat2)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * earth * math.asin(math.min(1, math.sqrt(a)));
  }
}
