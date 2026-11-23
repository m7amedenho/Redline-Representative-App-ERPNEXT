import 'package:geolocator/geolocator.dart';

class LocationCaptureResult {
  const LocationCaptureResult({
    this.position,
    this.usedCachedPosition = false,
    this.error,
  });

  final Position? position;
  final bool usedCachedPosition;
  final String? error;

  bool get succeeded => position != null;
}

class LocationCaptureService {
  const LocationCaptureService._();

  static const freshTimeout = Duration(seconds: 8);
  static const maxCachedAge = Duration(minutes: 5);
  static const maxCachedAccuracyMeters = 150.0;

  static bool isUsableCachedPosition(Position position, {DateTime? now}) {
    final timestamp = position.timestamp;
    final age = (now ?? DateTime.now()).difference(timestamp);
    return !age.isNegative &&
        age <= maxCachedAge &&
        position.accuracy <= maxCachedAccuracyMeters;
  }

  static Future<LocationCaptureResult> capture() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      return const LocationCaptureResult(error: 'خدمة الموقع (GPS) مقفولة');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return const LocationCaptureResult(error: 'صلاحية الموقع غير متاحة');
    }

    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: freshTimeout,
        ),
      );
      return LocationCaptureResult(position: position);
    } catch (_) {
      final cached = await Geolocator.getLastKnownPosition();
      if (cached != null && isUsableCachedPosition(cached)) {
        return LocationCaptureResult(
          position: cached,
          usedCachedPosition: true,
        );
      }
      return const LocationCaptureResult(
        error: 'تعذر تحديد الموقع خلال المهلة المحددة',
      );
    }
  }
}
