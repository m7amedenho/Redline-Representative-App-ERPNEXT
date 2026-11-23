import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:red_erp/services/location_capture_service.dart';

Position position({required DateTime timestamp, double accuracy = 10}) =>
    Position(
      longitude: 31,
      latitude: 30,
      timestamp: timestamp,
      accuracy: accuracy,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

void main() {
  test('accepts a recent accurate cached position', () {
    final now = DateTime(2026, 11, 23, 12);
    expect(
      LocationCaptureService.isUsableCachedPosition(
        position(timestamp: now.subtract(const Duration(minutes: 2))),
        now: now,
      ),
      isTrue,
    );
  });

  test('rejects stale or inaccurate cached positions', () {
    final now = DateTime(2026, 11, 23, 12);
    expect(
      LocationCaptureService.isUsableCachedPosition(
        position(timestamp: now.subtract(const Duration(minutes: 6))),
        now: now,
      ),
      isFalse,
    );
    expect(
      LocationCaptureService.isUsableCachedPosition(
        position(timestamp: now, accuracy: 151),
        now: now,
      ),
      isFalse,
    );
  });
}
