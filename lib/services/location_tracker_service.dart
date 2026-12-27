import 'package:flutter/services.dart';

/// 原生定位权限状态
enum LocationPermissionStatus {
  granted,
  denied,
  notDetermined,
  restricted,
  unavailable,
}

/// 单次真实定位采样点
class DevicePosition {
  final double latitude;
  final double longitude;
  final double? accuracyMeters;
  final DateTime timestamp;

  const DevicePosition({
    required this.latitude,
    required this.longitude,
    this.accuracyMeters,
    required this.timestamp,
  });
}

/// 定位采集抽象（方便单测注入假位置）
abstract class LocationTrackerSource {
  Future<LocationPermissionStatus> checkPermission();
  Future<LocationPermissionStatus> requestPermission();
  Future<DevicePosition?> getCurrentPosition();
}

/// 基于 MethodChannel('com.example.trip/location') 的原生 CoreLocation / Android LocationManager 桥接
class NativeLocationTrackerSource implements LocationTrackerSource {
  static const MethodChannel _channel = MethodChannel('com.example.trip/location');

  const NativeLocationTrackerSource();

  static LocationPermissionStatus _parseStatus(String? raw) => switch (raw) {
        'granted' => LocationPermissionStatus.granted,
        'denied' => LocationPermissionStatus.denied,
        'notDetermined' => LocationPermissionStatus.notDetermined,
        'restricted' => LocationPermissionStatus.restricted,
        _ => LocationPermissionStatus.unavailable,
      };

  @override
  Future<LocationPermissionStatus> checkPermission() async {
    try {
      final res = await _channel.invokeMethod<String>('checkPermission');
      return _parseStatus(res);
    } on MissingPluginException {
      return LocationPermissionStatus.unavailable;
    } on PlatformException {
      return LocationPermissionStatus.unavailable;
    }
  }

  @override
  Future<LocationPermissionStatus> requestPermission() async {
    try {
      final res = await _channel.invokeMethod<String>('requestPermission');
      return _parseStatus(res);
    } on MissingPluginException {
      return LocationPermissionStatus.unavailable;
    } on PlatformException {
      return LocationPermissionStatus.unavailable;
    }
  }

  @override
  Future<DevicePosition?> getCurrentPosition() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getCurrentPosition');
      if (res == null) return null;
      final lat = (res['latitude'] as num?)?.toDouble();
      final lng = (res['longitude'] as num?)?.toDouble();
      if (lat == null || lng == null) return null;
      final acc = (res['accuracy'] as num?)?.toDouble();
      final tsMs = (res['timestampMs'] as num?)?.round();
      return DevicePosition(
        latitude: lat,
        longitude: lng,
        accuracyMeters: acc,
        timestamp: tsMs != null ? DateTime.fromMillisecondsSinceEpoch(tsMs) : DateTime.now(),
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

/// 单测用假定位源
class MockLocationTrackerSource implements LocationTrackerSource {
  LocationPermissionStatus status;
  DevicePosition? position;

  MockLocationTrackerSource({
    this.status = LocationPermissionStatus.granted,
    this.position,
  });

  @override
  Future<LocationPermissionStatus> checkPermission() async => status;

  @override
  Future<LocationPermissionStatus> requestPermission() async => status;

  @override
  Future<DevicePosition?> getCurrentPosition() async => position;
}
