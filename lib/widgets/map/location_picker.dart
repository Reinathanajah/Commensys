import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../../services/api_client.dart';
import 'osm_map.dart';
import 'resolved_location_helper.dart';

Future<ResolvedGeoPlace?> pickVerifiedLocationOnMap(
  BuildContext context, {LatLng? initialCenter, ApiClient? api, String? authorizationHeader}
) => showModalBottomSheet<ResolvedGeoPlace>(
  context: context, backgroundColor: Colors.white, elevation: 0,
  shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20)), side: BorderSide.none),
  isScrollControlled: true, useSafeArea: true,
  builder: (_) => _LocationPicker(initialCenter: initialCenter, api: api, authorizationHeader: authorizationHeader),
);

class _LocationPicker extends StatefulWidget {
  final LatLng? initialCenter;
  final ApiClient? api;
  final String? authorizationHeader;

  const _LocationPicker({this.initialCenter, this.api, this.authorizationHeader});

  @override
  State<_LocationPicker> createState() => _LocationPickerState();
}

class _LocationPickerState extends State<_LocationPicker> {
  LatLng? _selected;
  ResolvedGeoPlace? _resolvedPlace;
  bool _tileFailed = false;
  int _lookupSeq = 0;

  void _onMapTapped(LatLng point) {
    final seq = ++_lookupSeq;
    setState(() { _selected = point; _resolvedPlace = resolveOfflineIndonesianPlace(point.latitude, point.longitude); });
    if (widget.api != null) {
      unawaited(
        resolveCoordinatesToPlace(widget.api, point, authorizationHeader: widget.authorizationHeader).then((place) {
          if (mounted && seq == _lookupSeq) setState(() => _resolvedPlace = place);
        }),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasPin = _selected != null && _resolvedPlace != null;
    final sheetTitle = Text('Pilih pin lokasi kejadian', style: Theme.of(context).textTheme.titleLarge?.copyWith(color: Colors.black));
    return FractionallySizedBox(
      heightFactor: 0.85,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      sheetTitle,
                      const SizedBox(height: 4),
                      const Text('Geser peta lalu ketuk titik kejadian. Peta awal bukan pin terpilih.', style: TextStyle(color: Colors.black, fontSize: 13)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  key: const Key('location_picker_cancel_btn'),
                  onPressed: () => Navigator.of(context).pop(),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.black, backgroundColor: Colors.transparent,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), minimumSize: const Size(44, 44),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: const Text('Cancel', style: TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 14, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: Stack(
                children: [
                  OsmMap(
                    center: widget.initialCenter ?? initialMapCenter, marker: _selected, onTap: _onMapTapped,
                    onTileError: () { if (mounted && !_tileFailed) setState(() => _tileFailed = true); },
                  ),
                  if (_tileFailed)
                    const Positioned(
                      top: 8, left: 8, right: 8,
                      child: Card(child: Padding(padding: EdgeInsets.all(10), child: Text('Sebagian peta gagal dimuat. Periksa koneksi internet.'))),
                    ),
                  const OsmAttribution(),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              hasPin ? _resolvedPlace!.formatted : 'Belum ada pin dipilih',
              key: const Key('location_picker_resolved_label'), maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontFamily: 'Arial', color: Colors.black, fontSize: 14, fontWeight: FontWeight.w400),
            ),
            const SizedBox(height: 10),
            FilledButton(
              key: const Key('location_picker_continue_btn'),
              onPressed: hasPin ? () => Navigator.of(context).pop(_resolvedPlace) : null,
              style: ButtonStyle(
                minimumSize: const WidgetStatePropertyAll<Size>(Size.fromHeight(48)),
                backgroundColor: WidgetStateProperty.resolveWith<Color>((s) => s.contains(WidgetState.disabled) ? const Color(0xFFE2E8F0) : const Color(0xFF10326E)),
                foregroundColor: WidgetStateProperty.resolveWith<Color>((s) => s.contains(WidgetState.disabled) ? const Color(0xFF475569) : Colors.white),
                side: const WidgetStatePropertyAll<BorderSide>(BorderSide.none),
                shape: WidgetStatePropertyAll<OutlinedBorder>(RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
              ),
              child: const Text('Lanjut', style: TextStyle(fontFamily: 'Arial', fontSize: 15, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }
}
