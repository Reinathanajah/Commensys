import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../models/incident.dart';
import '../../../widgets/map/osm_avatar_pin.dart';
import '../../../widgets/map/osm_map.dart';
import 'map_location_filter_controller.dart';
import 'map_location_filter_fields.dart';
import 'map_location_filter_state.dart';

class MapLocationFilterOverlay extends StatefulWidget {
  final MapLocationFilterController controller;
  final List<Incident> sourceIncidents;
  final LatLng fallbackCenter;
  final MapAvatarInfo? selfAvatar;
  final Map<String, MapAvatarInfo> directoryAvatars;
  final VoidCallback onClose;
  final VoidCallback onCleared;

  const MapLocationFilterOverlay({
    super.key,
    required this.controller,
    required this.sourceIncidents,
    required this.fallbackCenter,
    this.selfAvatar,
    this.directoryAvatars = const {},
    required this.onClose,
    required this.onCleared,
  });

  @override
  State<MapLocationFilterOverlay> createState() => _MapLocationFilterOverlayState();
}

class _MapLocationFilterOverlayState extends State<MapLocationFilterOverlay> {
  final MapController _previewController = MapController();
  double? _lastLat, _lastLng, _lastZoom;

  @override
  void initState() {
    super.initState();
    widget.controller.ensureInitialized();
    widget.controller.addListener(_onFilterUpdated);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onFilterUpdated);
    _previewController.dispose();
    super.dispose();
  }

  void _onFilterUpdated() {
    if (!mounted) return;
    final s = widget.controller.state;
    if (s.centerLat != null && s.centerLng != null) {
      final z = s.zoom ?? 12.5;
      if (s.centerLat != _lastLat || s.centerLng != _lastLng || z != _lastZoom) {
        _lastLat = s.centerLat;
        _lastLng = s.centerLng;
        _lastZoom = z;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          try {
            if (s.boundaryBbox != null && s.boundaryBbox!.length == 4) {
              final b = s.boundaryBbox!;
              _previewController.fitCamera(
                CameraFit.bounds(
                  bounds: LatLngBounds(LatLng(b[0], b[1]), LatLng(b[2], b[3])),
                  padding: const EdgeInsets.all(24),
                ),
              );
            } else {
              _previewController.move(LatLng(s.centerLat!, s.centerLng!), z);
            }
          } on StateError {
            // Map widget not yet laid out; initialCenter already holds target.
          }
        });
      }
    }
    setState(() {});
  }

  List<(String, String)> _toPairs(List<WilayahOption> list) => [for (final o in list) (o.id, o.name)];

  Widget _buildPreviewMap(MapLocationFilterState s, List<Incident> filtered, double width, double height) {
    final center = (s.centerLat != null && s.centerLng != null)
        ? LatLng(s.centerLat!, s.centerLng!)
        : widget.fallbackCenter;
    return Container(
      key: const Key('map_filter_preview_container'),
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: const Color(0xFF0E1B33),
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [BoxShadow(color: Color(0x66020814), blurRadius: 20, offset: Offset(0, 8))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: OsmMap(
          center: center,
          controller: _previewController,
          incidentPins: filtered,
          selfAvatar: widget.selfAvatar,
          directoryAvatars: widget.directoryAvatars,
          filterRadiusCircle: s.overlayCircle,
          filterPolygonRings: s.boundaryRings,
          onTileError: () {},
        ),
      ),
    );
  }

  Widget _buildFilterColumns(MapLocationFilterState s) {
    final c = widget.controller;
    final leftHas = s.hasWilayah;
    final autoOn = !leftHas && s.autoLocateEnabled;
    final needsOuter = !autoOn && s.hasSubCity;
    final effRad = autoOn ? (s.radiusM.isEmpty ? '5000' : s.radiusM) : '';
    final kotaPh = s.provinceId.isNotEmpty && !autoOn ? 'Semua Kota' : '-';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 13,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              BorderlessWhiteDropdown(
                fieldKey: const Key('map_filter_kelurahan'),
                label: 'Kelurahan',
                value: autoOn ? '' : s.villageId,
                placeholder: 'Semua Kelurahan',
                options: autoOn ? const [] : _toPairs(s.villages),
                disabled: autoOn,
                onClear: () => c.selectVillage(''),
                onChanged: c.selectVillage,
              ),
              const SizedBox(height: 10),
              BorderlessWhiteDropdown(
                fieldKey: const Key('map_filter_kecamatan'),
                label: 'Kecamatan',
                value: autoOn ? '' : s.districtId,
                placeholder: 'Semua Kecamatan',
                options: autoOn ? const [] : _toPairs(s.districts),
                disabled: autoOn,
                onClear: () => c.selectDistrict(''),
                onChanged: c.selectDistrict,
              ),
              const SizedBox(height: 10),
              BorderlessWhiteDropdown(
                fieldKey: const Key('map_filter_kota'),
                label: 'Kota',
                value: autoOn ? '' : s.regencyId,
                placeholder: kotaPh,
                options: autoOn ? const [] : _toPairs(s.regencies),
                disabled: autoOn,
                onClear: () => c.selectRegency(''),
                onChanged: c.selectRegency,
              ),
              const SizedBox(height: 10),
              BorderlessWhiteDropdown(
                fieldKey: const Key('map_filter_provinsi'),
                label: 'Provinsi',
                value: autoOn ? '' : s.provinceId,
                placeholder: '-',
                options: autoOn ? const [] : _toPairs(s.provinces),
                disabled: autoOn,
                onClear: () => c.selectProvince(''),
                onChanged: c.selectProvince,
              ),
              const SizedBox(height: 10),
              const Text('Negara', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              const Text('Indonesia', style: TextStyle(color: Colors.white, fontSize: 13)),
            ],
          ),
        ),
        const SizedBox(width: 18),
        Expanded(
          flex: 9,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              BorderlessWhiteAutoLocate(
                checked: autoOn,
                disabled: leftHas,
                locating: autoOn && s.isAutoLocating,
                onTap: c.toggleAutoLocate,
              ),
              const SizedBox(height: 10),
              BorderlessWhiteDropdown(
                fieldKey: const Key('map_filter_radius'),
                label: 'Radius',
                value: effRad,
                placeholder: 'Pilih Radius',
                options: kMapRadiusOptions,
                disabled: leftHas || !autoOn,
                onChanged: c.selectRadius,
              ),
              if (needsOuter) ...[
                const SizedBox(height: 10),
                BorderlessWhiteDropdown(
                  fieldKey: const Key('map_filter_jarak_terluar'),
                  label: 'Jarak Terluar',
                  value: s.outerDistanceM,
                  placeholder: 'Pilih Jarak',
                  options: kMapOuterDistanceOptions,
                  requiredField: true,
                  onChanged: c.selectOuterDistance,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.controller.state;
    final filtered = filterIncidentsByLocationState(widget.sourceIncidents, s);
    return Material(
      key: const Key('map_location_filter_overlay'),
      color: Colors.transparent,
      child: Stack(
        children: [
          Positioned.fill(
            child: ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                child: const ColoredBox(color: Color(0xBC040C1D)),
              ),
            ),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (_, c) {
                final mapW = math.min(c.maxWidth - 40, 380.0).clamp(220.0, 380.0);
                final mapH = math.min(c.maxHeight * 0.34, 240.0).clamp(150.0, 240.0);
                return Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: Alignment.topRight,
                        child: IconButton(
                          key: const Key('map_filter_close_btn'),
                          tooltip: 'Tutup Filter Lokasi',
                          onPressed: widget.onClose,
                          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                          style: IconButton.styleFrom(backgroundColor: Colors.transparent, shadowColor: Colors.transparent),
                          icon: const Icon(Icons.close_rounded, color: Colors.white, size: 26),
                        ),
                      ),
                      Center(child: _buildPreviewMap(s, filtered, mapW, mapH)),
                      const SizedBox(height: 16),
                      Expanded(
                        child: SingleChildScrollView(
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 440),
                              child: _buildFilterColumns(s),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.bottomLeft,
                        child: TextButton(
                          key: const Key('map_filter_clear_btn'),
                          onPressed: () async {
                            await widget.controller.clearAll();
                            widget.onCleared();
                          },
                          style: TextButton.styleFrom(
                            backgroundColor: Colors.transparent,
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                            minimumSize: const Size(44, 44),
                          ),
                          child: const Text(
                            'Clear Filter',
                            style: TextStyle(color: Color(0xFFFF4D4F), fontSize: 13.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

