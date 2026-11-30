import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import 'ui.dart';

class LiveMap extends StatefulWidget {
  const LiveMap({
    super.key,
    this.latitude,
    this.longitude,
    this.points = const [],
    this.locations = const [],
    this.height = 220,
    this.showControls = false,
    this.followLocation = false,
    this.numberedMarkers = false,
    this.onLocationTap,
  });
  final double? latitude, longitude;
  final List<LatLng> points;
  final List<Map<String, dynamic>> locations;
  final double height;
  final bool showControls, numberedMarkers, followLocation;
  final ValueChanged<Map<String, dynamic>>? onLocationTap;
  @override
  State<LiveMap> createState() => _LiveMapState();
}

class _LiveMapState extends State<LiveMap> {
  final controller = MapController();
  double? get latitude => widget.latitude;
  double? get longitude => widget.longitude;
  List<LatLng> get points => widget.points;
  List<Map<String, dynamic>> get locations => widget.locations;
  double get height => widget.height;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(LiveMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextLatitude = latitude, nextLongitude = longitude;
    if (nextLatitude == null ||
        nextLongitude == null ||
        !nextLatitude.isFinite ||
        !nextLongitude.isFinite ||
        nextLatitude.abs() > 90 ||
        nextLongitude.abs() > 180) {
      return;
    }
    final changed =
        oldWidget.latitude != nextLatitude ||
        oldWidget.longitude != nextLongitude;
    if (changed &&
        (widget.followLocation ||
            oldWidget.latitude == null ||
            oldWidget.longitude == null)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            latitude != nextLatitude ||
            longitude != nextLongitude) {
          return;
        }
        controller.move(
          LatLng(nextLatitude, nextLongitude),
          controller.camera.zoom,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final point = latitude != null && longitude != null
        ? LatLng(latitude!, longitude!)
        : locations.isNotEmpty
        ? LatLng(
            (locations.first['latitude'] as num).toDouble(),
            (locations.first['longitude'] as num).toDouble(),
          )
        : points.isNotEmpty
        ? points.last
        : null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: SizedBox(
        height: height,
        child: FlutterMap(
          mapController: controller,
          options: MapOptions(
            initialCenter: point ?? const LatLng(21.54, 39.20),
            initialZoom: 15,
            minZoom: 3,
            maxZoom: 19,
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.mersad.mersadApp',
              maxNativeZoom: 19,
            ),
            if (points.length > 1)
              PolylineLayer(
                polylines: [
                  Polyline(points: points, color: C.purple, strokeWidth: 5),
                ],
              ),
            MarkerLayer(
              markers: [
                for (final location in locations)
                  Marker(
                    point: LatLng(
                      (location['latitude'] as num).toDouble(),
                      (location['longitude'] as num).toDouble(),
                    ),
                    width: 44,
                    height: 44,
                    child: Semantics(
                      button: widget.onLocationTap != null,
                      label:
                          location['rider'] ??
                          location['name'] ??
                          'Location ${locations.indexOf(location) + 1}',
                      child: GestureDetector(
                        onTap: widget.onLocationTap == null
                            ? null
                            : () => widget.onLocationTap!(location),
                        child: Container(
                          decoration: BoxDecoration(
                            color: location['fresh'] == true
                                ? C.green
                                : C.orange,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 3),
                          ),
                          alignment: Alignment.center,
                          child: widget.numberedMarkers
                              ? Text(
                                  '${locations.indexOf(location) + 1}',
                                  style: const TextStyle(
                                    fontFamily: 'Plus Jakarta Sans',
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                )
                              : const Icon(
                                  Icons.two_wheeler,
                                  color: Colors.white,
                                  size: 23,
                                ),
                        ),
                      ),
                    ),
                  ),
                if (locations.isEmpty && point != null)
                  Marker(
                    point: point,
                    width: 44,
                    height: 44,
                    child: Container(
                      decoration: BoxDecoration(
                        color: C.purple,
                        border: Border.all(color: Colors.white, width: 4),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.navigation,
                        color: Colors.white,
                        size: 23,
                      ),
                    ),
                  ),
              ],
            ),
            if (widget.showControls)
              Positioned(
                right: 8,
                top: 12,
                child: Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  elevation: 1,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final item in [
                        (Icons.add, 'Zoom in', 1.0),
                        (Icons.remove, 'Zoom out', -1.0),
                        (Icons.my_location, 'Reset map', 0.0),
                      ])
                        Semantics(
                          button: true,
                          label: item.$2,
                          child: InkWell(
                            onTap: () {
                              if (item.$3 == 0) {
                                controller.move(
                                  point ?? const LatLng(21.54, 39.20),
                                  15,
                                );
                              } else {
                                controller.move(
                                  controller.camera.center,
                                  (controller.camera.zoom + item.$3).clamp(
                                    3.0,
                                    19.0,
                                  ),
                                );
                              }
                            },
                            child: SizedBox(
                              width: 32,
                              height: 32,
                              child: Icon(
                                item.$1,
                                size: 18,
                                color: const Color(0xFF6B6485),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            Align(
              alignment: Alignment.bottomRight,
              child: ColoredBox(
                color: Colors.white.withValues(alpha: .85),
                child: Semantics(
                  link: true,
                  label: 'OpenStreetMap copyright',
                  child: GestureDetector(
                    onTap: () => launchUrl(
                      Uri.parse('https://www.openstreetmap.org/copyright'),
                    ),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: Text(
                        '© OpenStreetMap contributors',
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 8,
                          color: Color(0xFF6B6485),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
