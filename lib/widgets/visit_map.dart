import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../theme/app_theme.dart';
import '../utils/activity_report.dart';

const _repColors = [
  Color(0xFFDC2626),
  Color(0xFF2563EB),
  Color(0xFF059669),
  Color(0xFFD97706),
  Color(0xFF7C3AED),
  Color(0xFF0891B2),
  Color(0xFFDB2777),
  Color(0xFF4D7C0F),
  Color(0xFF9A3412),
  Color(0xFF475569),
];

/// The same colour for a rep on the map and in the lists.
Color repColor(ActivityData data, Object? rep) {
  final i = data.reps.indexWhere((r) => r['name'] == rep);
  return _repColors[(i < 0 ? 0 : i) % _repColors.length];
}

LatLng? pointOf(Map<String, dynamic> visit) {
  final point = visit['point'];
  return point is List && point.length == 2
      ? LatLng((point[0] as num).toDouble(), (point[1] as num).toDouble())
      : null;
}

/// Visits as pins, one colour per rep. For a single day they are numbered
/// and joined in the order they were made, like the map in ERPNext.
class VisitMap extends StatelessWidget {
  const VisitMap({
    super.key,
    required this.data,
    this.interactive = true,
    this.onVisit,
    this.showTiles = true,
  });

  final ActivityData data;
  final bool interactive;
  final void Function(Map<String, dynamic> visit)? onVisit;
  final bool showTiles;

  @override
  Widget build(BuildContext context) {
    final routes = <Object?, List<LatLng>>{};
    final markers = <Marker>[];
    final samePlace = <String, int>{};
    final size = data.oneDay ? 28.0 : 18.0;
    for (final visit in data.visits) {
      final point = pointOf(visit);
      if (point == null) continue;
      final rep = visit['sales_person'];
      (routes[rep] ??= []).add(point);
      // Visits to one place sit side by side instead of hiding each other.
      final place =
          '${point.latitude.toStringAsFixed(4)},${point.longitude.toStringAsFixed(4)}';
      final shift = samePlace.update(place, (n) => n + 1, ifAbsent: () => 0);
      markers.add(
        Marker(
          point: point,
          width: size,
          height: size,
          alignment: Alignment(shift * 1.7, 0),
          child: GestureDetector(
            onTap: onVisit == null ? null : () => onVisit!(visit),
            child: Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: repColor(data, rep),
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.white, width: 2),
                boxShadow: const [
                  BoxShadow(color: Colors.black38, blurRadius: 3),
                ],
              ),
              child: data.oneDay
                  ? Text(
                      '${data.order[visit['name']]}',
                      style: const TextStyle(
                        color: AppColors.white,
                        fontSize: 11,
                        height: 1,
                        fontWeight: FontWeight.w800,
                      ),
                    )
                  : null,
            ),
          ),
        ),
      );
    }
    final points = routes.values.expand((p) => p).toList();
    // Maps are drawn left to right whatever the language around them.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: FlutterMap(
        options: MapOptions(
          initialCenter: const LatLng(26.8, 30.8),
          initialZoom: 6,
          initialCameraFit: points.isEmpty
              ? null
              : CameraFit.coordinates(
                  coordinates: points,
                  padding: const EdgeInsets.all(36),
                  maxZoom: 15,
                ),
          interactionOptions: InteractionOptions(
            flags: interactive
                ? InteractiveFlag.all & ~InteractiveFlag.rotate
                : InteractiveFlag.none,
          ),
        ),
        children: [
          if (showTiles)
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.redtech.redline',
            ),
          if (data.oneDay)
            PolylineLayer(
              polylines: [
                for (final route in routes.entries)
                  if (route.value.length > 1)
                    Polyline(
                      points: route.value,
                      color: repColor(data, route.key).withValues(alpha: 0.75),
                      strokeWidth: 2.5,
                      pattern: StrokePattern.dashed(segments: const [8, 6]),
                    ),
              ],
            ),
          MarkerLayer(markers: markers),
          SimpleAttributionLayer(
            builder: (_) => const Text(
              '© OpenStreetMap',
              style: TextStyle(fontSize: 10),
            ),
          ),
        ],
      ),
    );
  }
}

class VisitMapScreen extends StatelessWidget {
  const VisitMapScreen({
    super.key,
    required this.data,
    required this.title,
    required this.onVisit,
  });

  final ActivityData data;
  final String title;
  final void Function(BuildContext context, Map<String, dynamic> visit) onVisit;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SafeArea(
      child: VisitMap(data: data, onVisit: (visit) => onVisit(context, visit)),
    ),
  );
}
