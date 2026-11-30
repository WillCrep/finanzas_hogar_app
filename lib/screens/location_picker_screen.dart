import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

class SelectedLocation {
  final String name;
  final String address;
  final double latitude;
  final double longitude;

  const SelectedLocation({
    required this.name,
    required this.address,
    required this.latitude,
    required this.longitude,
  });
}

class LocationPickerScreen extends StatefulWidget {
  final SelectedLocation? initialLocation;

  const LocationPickerScreen({super.key, this.initialLocation});

  @override
  State<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<LocationPickerScreen> {
  static const _fallback = LatLng(-12.0464, -77.0428); // Lima
  final _searchController = TextEditingController();
  final _mapController = MapController();
  LatLng _center = _fallback;
  String _name = '';
  String _address = '';
  bool _isSearching = false;
  bool _isLocating = false;
  String? _error;
  List<Map<String, dynamic>> _results = [];

  @override
  void initState() {
    super.initState();
    final initial = widget.initialLocation;
    if (initial != null) {
      _center = LatLng(initial.latitude, initial.longitude);
      _name = initial.name;
      _address = initial.address;
      _searchController.text = initial.name;
    } else {
      _useCurrentLocation(silent: true);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _useCurrentLocation({bool silent = false}) async {
    if (_isLocating) return;
    setState(() {
      _isLocating = true;
      _error = null;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw StateError('Activa la ubicación del teléfono para usar esta opción.');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw StateError('No se concedió permiso para acceder a la ubicación.');
      }
      final position = await Geolocator.getCurrentPosition();
      final point = LatLng(position.latitude, position.longitude);
      _moveTo(point);
      await _reverseGeocode(point);
    } catch (error) {
      if (!silent && mounted) setState(() => _error = error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  void _moveTo(LatLng point) {
    _center = point;
    _mapController.move(point, 16);
    if (mounted) setState(() {});
  }

  Future<void> _search() async {
    final query = _searchController.text.trim();
    if (query.isEmpty || _isSearching) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _isSearching = true;
      _error = null;
      _results = [];
    });
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
        'q': query,
        'format': 'jsonv2',
        'addressdetails': '1',
        'limit': '8',
        'accept-language': 'es',
      });
      final response = await http.get(uri, headers: const {
        'User-Agent': 'FinanzasHogar/1.0 (selector de ubicaciones)',
      });
      if (response.statusCode != 200) throw StateError('No se pudo buscar el lugar.');
      final decoded = jsonDecode(response.body) as List<dynamic>;
      if (mounted) setState(() => _results = decoded.cast<Map<String, dynamic>>());
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _isSearching = false);
    }
  }

  Future<void> _reverseGeocode(LatLng point) async {
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'lat': '${point.latitude}',
        'lon': '${point.longitude}',
        'format': 'jsonv2',
        'zoom': '18',
        'addressdetails': '1',
        'accept-language': 'es',
      });
      final response = await http.get(uri, headers: const {
        'User-Agent': 'FinanzasHogar/1.0 (selector de ubicaciones)',
      });
      if (response.statusCode != 200) return;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _name = (data['name'] as String?)?.trim() ?? '';
        _address = (data['display_name'] as String?)?.trim() ?? '';
      });
    } catch (_) {
      // El punto sigue siendo válido aunque no se pueda resolver la dirección.
    }
  }

  void _selectResult(Map<String, dynamic> result) {
    final lat = double.tryParse('${result['lat']}');
    final lon = double.tryParse('${result['lon']}');
    if (lat == null || lon == null) return;
    final point = LatLng(lat, lon);
    _name = (result['name'] as String?)?.trim() ?? '';
    _address = (result['display_name'] as String?)?.trim() ?? '';
    _results = [];
    _moveTo(point);
    setState(() {});
  }

  void _confirm() {
    if (_address.trim().isEmpty && _name.trim().isEmpty) {
      setState(() => _error = 'Busca un lugar o mueve el mapa hasta el punto deseado.');
      return;
    }
    Navigator.pop(
      context,
      SelectedLocation(
        name: _name.trim().isEmpty ? 'Ubicación seleccionada' : _name.trim(),
        address: _address.trim().isEmpty ? 'Punto seleccionado en el mapa' : _address.trim(),
        latitude: _center.latitude,
        longitude: _center.longitude,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Seleccionar lugar')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(children: [
                Expanded(child: TextField(
                  controller: _searchController,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _search(),
                  decoration: const InputDecoration(
                    labelText: 'Buscar local o dirección',
                    prefixIcon: Icon(Icons.search),
                  ),
                )),
                const SizedBox(width: 8),
                IconButton.filled(
                  tooltip: 'Buscar',
                  onPressed: _isSearching ? null : _search,
                  icon: _isSearching ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.arrow_forward),
                ),
              ]),
            ),
            if (_error != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
            Expanded(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: _center,
                      initialZoom: 14,
                      onPositionChanged: (position, _) {
                        _center = position.center;
                      },
                    ),
                    children: [
                      TileLayer(
                        urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'com.mifinanza.finanzas_hogar_app',
                      ),
                      RichAttributionWidget(attributions: [
                        TextSourceAttribution('OpenStreetMap contributors'),
                      ]),
                    ],
                  ),
                  const IgnorePointer(child: Icon(Icons.location_pin, size: 48, color: Colors.red)),
                  Positioned(
                    right: 16,
                    bottom: 16,
                    child: FloatingActionButton.small(
                      heroTag: 'location-picker-current',
                      onPressed: _isLocating ? null : () => _useCurrentLocation(),
                      child: _isLocating ? const CircularProgressIndicator() : const Icon(Icons.my_location),
                    ),
                  ),
                  if (_results.isNotEmpty)
                    Positioned(
                      top: 12,
                      left: 16,
                      right: 16,
                      child: Card(
                        margin: EdgeInsets.zero,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 220),
                          child: ListView.builder(
                            shrinkWrap: true,
                            itemCount: _results.length,
                            itemBuilder: (_, index) {
                              final result = _results[index];
                              return ListTile(
                                dense: true,
                                leading: const Icon(Icons.place_outlined),
                                title: Text((result['name'] as String?)?.trim().isNotEmpty == true ? result['name'] as String : 'Lugar encontrado'),
                                subtitle: Text(result['display_name'] as String? ?? ''),
                                onTap: () => _selectResult(result),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_name.isNotEmpty) Text(_name, style: const TextStyle(fontWeight: FontWeight.bold)),
                if (_address.isNotEmpty) Text(_address, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.grey)),
                const SizedBox(height: 8),
                FilledButton.icon(onPressed: _confirm, icon: const Icon(Icons.check), label: const Text('Usar este lugar')),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}
