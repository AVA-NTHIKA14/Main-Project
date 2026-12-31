import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Snapshot of the native Android background sensor & GPS foreground service.
@immutable
class BackgroundTrackingStatus {
  const BackgroundTrackingStatus({
    this.running = false,
    this.enabled = true,
    this.traveling = false,
    this.tripId = '',
    this.sampleCount = 0,
    this.queuedCount = 0,
    this.lastLat,
    this.lastLng,
    this.lastSpeedMps,
    this.lastAccuracy,
    this.lastTimestamp,
    this.hasLocationPermission = false,
    this.hasBackgroundLocationPermission = false,
    this.hasNotificationPermission = true,
  });

  final bool running;
  final bool enabled;
  final bool traveling;
  final String tripId;
  final int sampleCount;
  final int queuedCount;
  final double? lastLat;
  final double? lastLng;
  final double? lastSpeedMps;
  final double? lastAccuracy;
  final DateTime? lastTimestamp;
  final bool hasLocationPermission;
  final bool hasBackgroundLocationPermission;
  final bool hasNotificationPermission;

  double? get lastSpeedKmh =>
      lastSpeedMps == null ? null : lastSpeedMps! * 3.6;

  factory BackgroundTrackingStatus.fromMap(Map<Object?, Object?> map) {
    final tsMs = (map['lastTimestampMs'] as num?)?.toInt();
    return BackgroundTrackingStatus(
      running: map['running'] as bool? ?? false,
      enabled: map['enabled'] as bool? ?? true,
      traveling: map['traveling'] as bool? ?? false,
      tripId: map['tripId'] as String? ?? '',
      sampleCount: (map['sampleCount'] as num?)?.toInt() ?? 0,
      queuedCount: (map['queuedCount'] as num?)?.toInt() ?? 0,
      lastLat: (map['lastLat'] as num?)?.toDouble(),
      lastLng: (map['lastLng'] as num?)?.toDouble(),
      lastSpeedMps: (map['lastSpeedMps'] as num?)?.toDouble(),
      lastAccuracy: (map['lastAccuracy'] as num?)?.toDouble(),
      lastTimestamp: tsMs != null && tsMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(tsMs, isUtc: true)
          : null,
      hasLocationPermission: map['hasLocationPermission'] as bool? ?? false,
      hasBackgroundLocationPermission:
          map['hasBackgroundLocationPermission'] as bool? ?? false,
      hasNotificationPermission:
          map['hasNotificationPermission'] as bool? ?? true,
    );
  }
}

/// Manages real background accelerometer, gyroscope, and GPS collection via
/// the native Android foreground service (`RoadSenseTrackingService`).
///
/// Safe no-op on non-Android platforms and in widget/unit test environments.
class BackgroundTrackingService extends ChangeNotifier {
  BackgroundTrackingService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(_channelName);

  static const _channelName = 'com.avanthika.roadsense/tracking';
  static const _prefEnabledKey = 'roadsense.passiveSensing.enabled';

  final MethodChannel _channel;
  BackgroundTrackingStatus _status = const BackgroundTrackingStatus();
  bool _busy = false;
  String? _lastError;
  Timer? _pollTimer;

  BackgroundTrackingStatus get status => _status;
  bool get busy => _busy;
  String? get lastError => _lastError;

  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> loadEnabledPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_prefEnabledKey) ?? true;
    } catch (_) {
      return _status.enabled;
    }
  }

  /// Checks permissions, requests foreground location & notification access if
  /// needed, and automatically starts the native background service when
  /// passive sensing is enabled.
  Future<void> ensureAutoStarted({String? userId}) async {
    if (!isSupported) return;
    final enabled = await loadEnabledPreference();
    await refreshStatus();
    if (!enabled) return;

    await _ensurePermissions(requestIfNeeded: true);
    if (_status.hasLocationPermission) {
      await start(userId: userId);
    }
  }

  Future<void> start({String? userId}) async {
    if (!isSupported) return;
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefEnabledKey, true);
    } catch (_) {}

    try {
      await _ensurePermissions(requestIfNeeded: true);
      final started =
          await _channel.invokeMethod<bool>('startService', {
            if (userId != null && userId.isNotEmpty) 'userId': userId,
          }) ??
          false;
      if (!started) {
        _lastError = 'Location permission is required for background sensing.';
      }
      await refreshStatus();
      _ensurePolling();
    } on MissingPluginException {
      _lastError = null;
    } catch (error) {
      _lastError = 'Could not start background sensing: $error';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> stop() async {
    if (!isSupported) return;
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefEnabledKey, false);
    } catch (_) {}

    try {
      await _channel.invokeMethod<bool>('stopService');
      await refreshStatus();
    } on MissingPluginException {
      _lastError = null;
    } catch (error) {
      _lastError = 'Could not stop background sensing: $error';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> setEnabled(bool enabled, {String? userId}) =>
      enabled ? start(userId: userId) : stop();

  Future<void> refreshStatus() async {
    if (!isSupported) return;
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>('getStatus');
      if (raw != null) {
        _status = BackgroundTrackingStatus.fromMap(raw);
        notifyListeners();
      }
    } on MissingPluginException {
      // Ignore in widget tests / non-native hosts.
    } catch (_) {
      // Keep last known status.
    }
  }

  Future<bool> requestBackgroundLocationPermission() async {
    if (!isSupported) return false;
    try {
      final granted =
          await _channel.invokeMethod<bool>(
            'requestBackgroundLocationPermission',
          ) ??
          false;
      await refreshStatus();
      return granted;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestNotificationPermission() async {
    if (!isSupported) return false;
    try {
      final granted =
          await _channel.invokeMethod<bool>('requestNotificationPermission') ??
          false;
      await refreshStatus();
      return granted;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openAppSettings() async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('openAppSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<List<Map<String, Object?>>> readQueuedSamples({
    int limit = 200,
  }) async {
    if (!isSupported) return const [];
    try {
      final raw = await _channel.invokeListMethod<Object?>(
        'readQueuedSamples',
        {'limit': limit},
      );
      if (raw == null) return const [];
      return raw
          .whereType<Map<Object?, Object?>>()
          .map((item) => item.cast<String, Object?>())
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> clearQueue() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<bool>('clearQueue');
      await refreshStatus();
    } catch (_) {}
  }

  Future<void> _ensurePermissions({required bool requestIfNeeded}) async {
    try {
      var locationPerm = await Geolocator.checkPermission();
      if (requestIfNeeded && locationPerm == LocationPermission.denied) {
        locationPerm = await Geolocator.requestPermission();
      }
      if (requestIfNeeded &&
          (locationPerm == LocationPermission.whileInUse ||
              locationPerm == LocationPermission.always)) {
        await requestNotificationPermission();
      }
    } catch (_) {
      // Permission plugin unavailable in tests.
    }
    await refreshStatus();
  }

  void _ensurePolling() {
    _pollTimer?.cancel();
    if (!isSupported) return;
    _pollTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => refreshStatus(),
    );
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }
}
