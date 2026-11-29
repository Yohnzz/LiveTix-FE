import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

/// Peta lokasi konser berbasis OpenStreetMap (tanpa API key).
/// Menampilkan marker venue konser.
class ConcertLocationMap extends StatelessWidget {
  final LatLng? destination;
  final String venueLabel;

  const ConcertLocationMap({
    super.key,
    this.destination,
    required this.venueLabel,
  });

  @override
  Widget build(BuildContext context) {
    final center = destination ?? const LatLng(-7.9786, 112.6225);

    return FlutterMap(
      options: MapOptions(
        initialCenter: center,
        initialZoom: destination != null ? 15 : 12,
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.pinchZoom | InteractiveFlag.drag,
        ),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'com.example.livetix',
        ),
        if (destination != null)
          MarkerLayer(
            markers: [
              Marker(
                point: destination!,
                width: 40,
                height: 40,
                child: const Icon(
                  Icons.place_rounded,
                  color: Color(0xFFC2185B),
                  size: 40,
                  shadows: [
                    Shadow(color: Color(0x55000000), blurRadius: 4),
                  ],
                ),
              ),
            ],
          ),
      ],
    );
  }
}
