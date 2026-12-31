import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import 'background_tracking_service.dart';

enum PermissionType { location, motion, notifications }

enum PermissionState {
  notRequested,
  granted,
  denied,
  permanentlyDenied,
  restricted,
  unavailable,
}

abstract interface class PermissionService {
  Future<PermissionState> status(PermissionType permission);
  Future<PermissionState> request(PermissionType permission);
  Future<bool> openSettings();
}

class MockPermissionService implements PermissionService {
  MockPermissionService({Map<PermissionType, PermissionState>? initialStates})
    : _states = {
        for (final permission in PermissionType.values)
          permission:
              initialStates?[permission] ?? PermissionState.notRequested,
      };

  final Map<PermissionType, PermissionState> _states;

  @override
  Future<PermissionState> status(PermissionType permission) async =>
      _states[permission] ?? PermissionState.notRequested;

  @override
  Future<PermissionState> request(PermissionType permission) async {
    final current = await status(permission);
    if (current == PermissionState.notRequested ||
        current == PermissionState.denied) {
      _states[permission] = PermissionState.granted;
    }
    return status(permission);
  }

  @override
  Future<bool> openSettings() async => true;
}

/// Real device permission service backed by `geolocator` and the native
/// Android background tracking bridge.
class DevicePermissionService implements PermissionService {
  DevicePermissionService({BackgroundTrackingService? trackingService})
    : _trackingService = trackingService ?? BackgroundTrackingService();

  final BackgroundTrackingService _trackingService;

  @override
  Future<PermissionState> status(PermissionType permission) async {
    if (kIsWeb) return PermissionState.unavailable;
    try {
      switch (permission) {
        case PermissionType.motion:
          // Android accelerometer & gyroscope require no runtime permission.
          return PermissionState.granted;
        case PermissionType.location:
          final perm = await Geolocator.checkPermission();
          return _mapGeolocatorPermission(perm);
        case PermissionType.notifications:
          await _trackingService.refreshStatus();
          return _trackingService.status.hasNotificationPermission
              ? PermissionState.granted
              : PermissionState.denied;
      }
    } catch (_) {
      return PermissionState.notRequested;
    }
  }

  @override
  Future<PermissionState> request(PermissionType permission) async {
    if (kIsWeb) return PermissionState.unavailable;
    try {
      switch (permission) {
        case PermissionType.motion:
          return PermissionState.granted;
        case PermissionType.location:
          var perm = await Geolocator.checkPermission();
          if (perm == LocationPermission.denied) {
            perm = await Geolocator.requestPermission();
          }
          return _mapGeolocatorPermission(perm);
        case PermissionType.notifications:
          final granted = await _trackingService.requestNotificationPermission();
          return granted ? PermissionState.granted : PermissionState.denied;
      }
    } catch (_) {
      return PermissionState.notRequested;
    }
  }

  @override
  Future<bool> openSettings() async {
    if (await _trackingService.openAppSettings()) return true;
    try {
      return await Geolocator.openAppSettings();
    } catch (_) {
      return false;
    }
  }

  static PermissionState _mapGeolocatorPermission(LocationPermission perm) =>
      switch (perm) {
        LocationPermission.always ||
        LocationPermission.whileInUse => PermissionState.granted,
        LocationPermission.denied => PermissionState.denied,
        LocationPermission.deniedForever => PermissionState.permanentlyDenied,
        LocationPermission.unableToDetermine => PermissionState.notRequested,
      };
}

class PermissionController extends ChangeNotifier {
  PermissionController({required this._service});

  final PermissionService _service;
  final Map<PermissionType, PermissionState> _states = {};

  PermissionState stateFor(PermissionType permission) =>
      _states[permission] ?? PermissionState.notRequested;

  Future<PermissionState> request(PermissionType permission) async {
    final state = await _service.request(permission);
    _states[permission] = state;
    notifyListeners();
    return state;
  }

  Future<void> load(PermissionType permission) async {
    _states[permission] = await _service.status(permission);
    notifyListeners();
  }

  Future<bool> openSettings() => _service.openSettings();
}

String permissionStateLabel(PermissionState state) => switch (state) {
  PermissionState.notRequested => 'Not requested',
  PermissionState.granted => 'Allowed',
  PermissionState.denied => 'Not allowed',
  PermissionState.permanentlyDenied => 'Blocked in settings',
  PermissionState.restricted => 'Restricted',
  PermissionState.unavailable => 'Unavailable on this device',
};
