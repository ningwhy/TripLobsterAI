import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../design_craft/craft_motion_primitives.dart';
import '../design_craft/craft_sfx.dart';
import '../design_craft/craft_tokens.dart';
import '../models/trip_models.dart';
import '../providers/trip_provider.dart';
import '../theme/octopus_theme.dart';
import '../utils/map_track_builder.dart';
import 'ai_plan_page.dart';
import 'location_search_page.dart';
import 'trip_map_page.dart';
import 'trip_preview_page.dart';

/// 真实城市足迹聚合记录（零假数据）
class FootprintCitySummary {
  final String city;
  final String province;
  final LatLng coord;
  final int visitCount;
  final int stayDays;
  final int stopCount;
  final int photoCount;
  final DateTime latestDate;
  final List<Trip> trips;
  final bool isManualOnly;

  const FootprintCitySummary({
    required this.city,
    required this.province,
    required this.coord,
    required this.visitCount,
    required this.stayDays,
    required this.stopCount,
    required this.photoCount,
    required this.latestDate,
    required this.trips,
    required this.isManualOnly,
  });
}

class FootprintAggregateResult {
  final List<FootprintCitySummary> cities;
  final List<(LatLng from, LatLng to)> arcs;
  final int totalKm;
  final int totalDays;
  final int totalStops;
  final int totalPhotos;

  const FootprintAggregateResult({
    required this.cities,
    required this.arcs,
    required this.totalKm,
    required this.totalDays,
    required this.totalStops,
    required this.totalPhotos,
  });
}

/// 纯函数：从真实 [Trip] 列表与用户手动点亮的 [Footprint] 记录聚合终身足迹
class FootprintAggregator {
  FootprintAggregator._();

  static String _normCity(String? raw) {
    if (raw == null) return '';
    return raw.trim().replaceAll(RegExp(r'(市|地区|自治州|特别行政区)$'), '');
  }

  static bool _validLatLng(double? lat, double? lng) {
    if (lat == null || lng == null || lat.isNaN || lng.isNaN) return false;
    if (lat.abs() < 0.001 && lng.abs() < 0.001) return false;
    return lat >= -90 && lat <= 90 && lng >= -180 && lng <= 180;
  }

  static FootprintAggregateResult summarize(
    List<Trip> trips,
    List<Footprint> manualFootprints,
  ) {
    final map = <String, _MutableCity>{};
    final arcs = <(LatLng, LatLng)>[];
    final seenArcKeys = <String>{};
    var totalKm = 0.0;
    var totalDays = 0;
    var totalStops = 0;
    var totalPhotos = 0;

    for (final trip in trips) {
      totalDays += trip.totalDays;
      String? prevCityKey;
      LatLng? prevCityCoord;
      final citiesInTrip = <String>{};
      final cityDayKeys = <String, Set<int>>{};

      for (final day in trip.days) {
        for (final loc in day.locations) {
          totalPhotos += loc.photoIds.length;
          if (loc.isBoundaryMirror) continue;
          if (loc.type == LocationType.home) {
            if (_validLatLng(loc.latitude, loc.longitude)) {
              prevCityKey = _normCity(loc.city ?? loc.cityName);
              prevCityCoord = LatLng(loc.latitude!, loc.longitude!);
            }
            continue;
          }

          final city = _normCity(loc.city ?? loc.cityName);
          if (city.isEmpty || !_validLatLng(loc.latitude, loc.longitude)) continue;

          final coord = LatLng(loc.latitude!, loc.longitude!);
          final entry = map.putIfAbsent(
            city,
            () => _MutableCity(
              city: city,
              province: city,
              coord: coord,
              latestDate: day.date,
            ),
          );

          entry.coordSumLat += coord.latitude;
          entry.coordSumLng += coord.longitude;
          entry.coordCount++;
          if (day.date.isAfter(entry.latestDate)) entry.latestDate = day.date;
          if (loc.type != LocationType.transport) {
            entry.stopCount++;
            totalStops++;
          }
          entry.photoCount += loc.photoIds.length;
          citiesInTrip.add(city);
          cityDayKeys.putIfAbsent(city, () => <int>{}).add(day.dayNumber);

          if (prevCityCoord != null && prevCityKey != null && prevCityKey != city) {
            final d = MapTrackBuilder.haversineKm(prevCityCoord, coord);
            if (d > 25) {
              totalKm += d;
              final key = '$prevCityKey->$city';
              final revKey = '$city->$prevCityKey';
              if (!seenArcKeys.contains(key) && !seenArcKeys.contains(revKey)) {
                seenArcKeys.add(key);
                arcs.add((prevCityCoord, coord));
              }
            }
          }
          prevCityKey = city;
          prevCityCoord = coord;
        }
      }

      for (final c in citiesInTrip) {
        final entry = map[c]!;
        entry.tripSet.add(trip);
        entry.stayDays += cityDayKeys[c]?.length ?? 1;
      }
    }

    // 合并用户手动点亮的足迹城市
    for (final fp in manualFootprints) {
      final city = _normCity(fp.city);
      if (city.isEmpty || !_validLatLng(fp.latitude, fp.longitude)) continue;
      final existing = map[city];
      if (existing != null) {
        if (fp.province.isNotEmpty) existing.province = fp.province;
        if (fp.visitedAt.isAfter(existing.latestDate)) existing.latestDate = fp.visitedAt;
        existing.manualVisits += math.max(1, fp.visitCount);
      } else {
        map[city] = _MutableCity(
          city: city,
          province: fp.province.isNotEmpty ? fp.province : city,
          coord: LatLng(fp.latitude, fp.longitude),
          latestDate: fp.visitedAt,
          manualVisits: math.max(1, fp.visitCount),
          isManualOnly: true,
        );
      }
    }

    final list = map.values.map((m) {
      final avgCoord = m.coordCount > 0
          ? LatLng(m.coordSumLat / m.coordCount, m.coordSumLng / m.coordCount)
          : m.coord;
      return FootprintCitySummary(
        city: m.city,
        province: m.province,
        coord: avgCoord,
        visitCount: m.tripSet.length + m.manualVisits,
        stayDays: m.stayDays > 0 ? m.stayDays : m.manualVisits,
        stopCount: m.stopCount,
        photoCount: m.photoCount,
        latestDate: m.latestDate,
        trips: m.tripSet.toList(),
        isManualOnly: m.isManualOnly && m.tripSet.isEmpty,
      );
    }).toList()
      ..sort((a, b) {
        final byCount = b.visitCount.compareTo(a.visitCount);
        if (byCount != 0) return byCount;
        return b.latestDate.compareTo(a.latestDate);
      });

    return FootprintAggregateResult(
      cities: list,
      arcs: arcs,
      totalKm: totalKm.round(),
      totalDays: totalDays,
      totalStops: totalStops,
      totalPhotos: totalPhotos,
    );
  }
}

class _MutableCity {
  final String city;
  String province;
  LatLng coord;
  double coordSumLat = 0;
  double coordSumLng = 0;
  int coordCount = 0;
  int stayDays = 0;
  int stopCount = 0;
  int photoCount = 0;
  int manualVisits;
  DateTime latestDate;
  bool isManualOnly;
  final Set<Trip> tripSet = {};

  _MutableCity({
    required this.city,
    required this.province,
    required this.coord,
    required this.latestDate,
    this.manualVisits = 0,
    this.isManualOnly = false,
  });
}

enum _FootprintMode { starMap, stamps }

/// 终身旅行足迹护照（真实 GCJ-02 暗夜星图 + 护照城市印章墙，零假城市）
class FootprintPage extends StatefulWidget {
  final bool enableMapTiles;

  const FootprintPage({
    super.key,
    this.enableMapTiles = true,
  });

  @override
  State<FootprintPage> createState() => _FootprintPageState();
}

class _FootprintPageState extends State<FootprintPage> {
  final MapController _mapCtrl = MapController();
  _FootprintMode _mode = _FootprintMode.starMap;

  // 暗夜星图高德底图矩阵
  static const List<double> _obsidianMatrix = <double>[
    -0.18, -0.56, -0.05, 0, 224,
    -0.17, -0.54, -0.05, 0, 228,
    -0.14, -0.44, -0.04, 0, 238,
    0, 0, 0, 1, 0,
  ];

  void _setMode(_FootprintMode mode) {
    if (_mode == mode) return;
    CraftSfx.play(CraftSoundCue.toggle);
    setState(() => _mode = mode);
  }

  Future<void> _addManualCity(BuildContext context) async {
    CraftSfx.play(CraftSoundCue.tap);
    final provider = context.read<TripProvider>();
    final loc = await Navigator.push<Location>(
      context,
      MaterialPageRoute(builder: (_) => const LocationSearchPage()),
    );
    if (loc == null || loc.latitude == null || loc.longitude == null) return;
    final cityName = (loc.city ?? loc.cityName).trim().isNotEmpty
        ? (loc.city ?? loc.cityName).trim().replaceAll(RegExp(r'市$'), '')
        : loc.name;
    await provider.addFootprint(
      Footprint(
        city: cityName,
        province: (loc.district ?? '').isNotEmpty ? loc.district! : cityName,
        latitude: loc.latitude!,
        longitude: loc.longitude!,
        visitedAt: DateTime.now(),
        visitCount: 1,
      ),
    );
    CraftSfx.play(CraftSoundCue.success);
    if (!mounted) return;
    ScaffoldMessenger.of(this.context).showSnackBar(
      SnackBar(content: Text('已点亮足迹城市「$cityName」')),
    );
  }

  void _openCityDetail(FootprintCitySummary city) {
    CraftSfx.play(CraftSoundCue.tap);
    if (_mode == _FootprintMode.starMap) {
      try {
        _mapCtrl.move(city.coord, math.max(_mapCtrl.camera.zoom, 6.2));
      } catch (_) {}
    }

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF141B2E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFFE7C272), Color(0xFFD19A3E)],
                      ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Text('✈️', style: TextStyle(fontSize: 22)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          city.city,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${city.visitCount} 次记录 · ${city.stayDays} 天'
                          '${city.stopCount > 0 ? ' · ${city.stopCount} 站' : ''}'
                          ' · ${city.latestDate.year}.${city.latestDate.month.toString().padLeft(2, '0')}',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.65),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (city.trips.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  '关联行程',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Colors.white.withValues(alpha: 0.52),
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 8),
                for (final t in city.trips)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      padding: const EdgeInsets.all(13),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.07),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  t.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '${t.startDate.year}.${t.startDate.month}.${t.startDate.day} · ${t.totalDays}天',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.55),
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              Navigator.pop(ctx);
                              Navigator.push(
                                context,
                                MaterialPageRoute(builder: (_) => TripMapPage(trip: t)),
                              );
                            },
                            child: const Text('地图', style: TextStyle(color: Color(0xFFE7C272), fontWeight: FontWeight.w700)),
                          ),
                          ElevatedButton(
                            onPressed: () {
                              Navigator.pop(ctx);
                              context.read<TripProvider>().setCurrentTrip(t);
                              Navigator.push(
                                context,
                                MaterialPageRoute(builder: (_) => TripPreviewPage(trip: t)),
                              );
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: OctopusColors.primary,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              minimumSize: Size.zero,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            child: const Text('查看', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                          ),
                        ],
                      ),
                    ),
                  ),
              ] else ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    '这座城市由你手动点亮。规划一趟「${city.city}」行程即可生成完整路线与相册归档。',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.72), fontSize: 13, height: 1.45),
                  ),
                ),
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => AiPlanPage(initialCity: city.city)),
                    );
                  },
                  icon: const Icon(Icons.auto_awesome_rounded, size: 17),
                  label: Text('AI 规划再去「${city.city}」', style: const TextStyle(fontWeight: FontWeight.w700)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: OctopusColors.primary,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  LatLngBounds _boundsForCities(List<FootprintCitySummary> cities) {
    if (cities.isEmpty) {
      return LatLngBounds(const LatLng(20.0, 96.0), const LatLng(43.0, 126.0));
    }
    var minLat = cities.first.coord.latitude;
    var maxLat = cities.first.coord.latitude;
    var minLng = cities.first.coord.longitude;
    var maxLng = cities.first.coord.longitude;
    for (final c in cities) {
      minLat = math.min(minLat, c.coord.latitude);
      maxLat = math.max(maxLat, c.coord.latitude);
      minLng = math.min(minLng, c.coord.longitude);
      maxLng = math.max(maxLng, c.coord.longitude);
    }
    if ((maxLat - minLat).abs() < 1.2 && (maxLng - minLng).abs() < 1.2) {
      return LatLngBounds(
        LatLng(minLat - 3.2, minLng - 3.8),
        LatLng(maxLat + 3.2, maxLng + 3.8),
      );
    }
    return LatLngBounds(LatLng(minLat, minLng), LatLng(maxLat, maxLng));
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TripProvider>();
    final data = FootprintAggregator.summarize(provider.trips, provider.footprints);
    final topInset = MediaQuery.of(context).padding.top;

    return Scaffold(
      backgroundColor: const Color(0xFF0D1323),
      body: Stack(
        children: [
          if (_mode == _FootprintMode.starMap)
            _buildStarMapLayer(data)
          else
            _buildStampWallLayer(data, topInset),

          // 顶部悬浮毛玻璃旅行护照头
          Positioned(
            top: topInset + 10,
            left: 14,
            right: 14,
            child: _buildPassportHeader(data),
          ),

          // 空状态引导浮卡（星图模式下零城市时出现，绝不摆假数据）
          if (_mode == _FootprintMode.starMap && data.cities.isEmpty)
            Positioned(
              left: 16,
              right: 16,
              bottom: 112,
              child: _buildEmptyGlassCard(),
            ),
        ],
      ),
    );
  }

  Widget _buildStarMapLayer(FootprintAggregateResult data) {
    final bounds = _boundsForCities(data.cities);
    final polylines = <Polyline>[];
    for (final arc in data.arcs) {
      final pts = MapTrackBuilder.buildArcPoints(arc.$1, arc.$2, lift: 0.22, steps: 28);
      polylines.add(Polyline(
        points: pts,
        color: const Color(0xFFE7C272).withValues(alpha: 0.24),
        strokeWidth: 7.0,
      ));
      polylines.add(Polyline(
        points: pts,
        color: const Color(0xFFFFE199).withValues(alpha: 0.92),
        strokeWidth: 2.0,
      ));
    }

    final markers = data.cities.map((city) {
      final r = (14.0 + (city.visitCount - 1) * 3.0).clamp(14.0, 26.0);
      return Marker(
        point: city.coord,
        width: 96,
        height: 54,
        child: GestureDetector(
          onTap: () => _openCityDetail(city),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: r,
                height: r,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const RadialGradient(
                    colors: [Color(0xFFFFF2C6), Color(0xFFE7C272)],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFE7C272).withValues(alpha: 0.65),
                      blurRadius: 14,
                      spreadRadius: 2,
                    ),
                  ],
                  border: Border.all(color: Colors.white, width: 1.6),
                ),
              ),
              const SizedBox(height: 3),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xCC0E1426),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
                ),
                child: Text(
                  city.city,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }).toList();

    return FlutterMap(
      mapController: _mapCtrl,
      options: MapOptions(
        initialCameraFit: CameraFit.bounds(
          bounds: bounds,
          padding: const EdgeInsets.fromLTRB(36, 198, 36, 128),
          maxZoom: 8.5,
        ),
        initialCenter: const LatLng(34.2, 108.9),
        initialZoom: 4.1,
        minZoom: 2.5,
        maxZoom: 12,
        backgroundColor: const Color(0xFF0D1323),
      ),
      children: [
        if (widget.enableMapTiles)
          ColorFiltered(
            colorFilter: const ColorFilter.matrix(_obsidianMatrix),
            child: TileLayer(
              urlTemplate: 'https://webrd0{s}.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=1&style=8&x={x}&y={y}&z={z}',
              subdomains: const ['1', '2', '3', '4'],
              userAgentPackageName: 'com.example.trip',
            ),
          ),
        if (polylines.isNotEmpty) PolylineLayer(polylines: polylines),
        if (markers.isNotEmpty) MarkerLayer(markers: markers),
      ],
    );
  }

  Widget _buildPassportHeader(FootprintAggregateResult data) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
          decoration: BoxDecoration(
            color: const Color(0xBF12192E),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x55000000),
                blurRadius: 24,
                offset: Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '旅行足迹护照',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _modeTogglePill(),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () => _addManualCity(context),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFFE7C272), Color(0xFFCFA043)],
                        ),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        '+ 点亮',
                        style: TextStyle(
                          color: Color(0xFF1F1807),
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  _passportStat('${data.cities.length}', '城市'),
                  _passportDivider(),
                  _passportStat('${data.totalKm}', '里程 km'),
                  _passportDivider(),
                  _passportStat('${data.totalDays}', '天数'),
                  _passportDivider(),
                  _passportStat('${data.totalStops}', '站点'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _modeTogglePill() {
    Widget btn(String label, _FootprintMode mode) {
      final active = _mode == mode;
      return GestureDetector(
        onTap: () => _setMode(mode),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
          decoration: BoxDecoration(
            color: active ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: active ? const Color(0xFF12192E) : Colors.white.withValues(alpha: 0.72),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          btn('星图', _FootprintMode.starMap),
          btn('印章', _FootprintMode.stamps),
        ],
      ),
    );
  }

  Widget _passportStat(String value, String label) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: CraftTypography.tabular(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: const Color(0xFFF9F3E3),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              color: Colors.white.withValues(alpha: 0.58),
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _passportDivider() => Container(
        width: 1,
        height: 24,
        color: Colors.white.withValues(alpha: 0.12),
      );

  Widget _buildStampWallLayer(FootprintAggregateResult data, double topInset) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF11172A), Color(0xFF0B1020)],
        ),
      ),
      child: CustomScrollView(
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, topInset + 166, 16, 120),
            sliver: data.cities.isEmpty
                ? SliverToBoxAdapter(child: _buildEmptyGlassCard())
                : SliverGrid(
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 1.06,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, idx) => _buildStampCard(data.cities[idx], idx),
                      childCount: data.cities.length,
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildStampCard(FootprintCitySummary city, int index) {
    const accents = [
      Color(0xFFE7C272),
      Color(0xFF8B7BFF),
      Color(0xFF4CD9A4),
      Color(0xFFFF8697),
      Color(0xFF60B5FF),
    ];
    final accent = accents[index % accents.length];
    final dateStr = '${city.latestDate.year}.${city.latestDate.month.toString().padLeft(2, '0')}';

    return JellyTap(
      onTap: () => _openCityDetail(city),
      child: Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: const Color(0xFF161E35),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: accent.withValues(alpha: 0.28), width: 1.1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Stack(
          children: [
            Positioned(
              right: -12,
              top: -12,
              child: Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: accent.withValues(alpha: 0.25), width: 1.5),
                ),
                alignment: Alignment.center,
                child: Text(
                  '${city.visitCount}×',
                  style: TextStyle(
                    color: accent.withValues(alpha: 0.8),
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    dateStr,
                    style: TextStyle(
                      color: accent,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  city.city,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  city.isManualOnly
                      ? '已手动点亮'
                      : '${city.stayDays}天 · ${city.stopCount}站',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyGlassCard() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: const Color(0xCC141B31),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('🌍', style: TextStyle(fontSize: 34)),
              const SizedBox(height: 10),
              const Text(
                '还没有点亮足迹城市',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '创建真实行程或手动点亮去过的城市，星图航线与城市印章会自动汇聚于此。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.66),
                  fontSize: 13,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _addManualCity(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFE7C272),
                        side: const BorderSide(color: Color(0x88E7C272)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: const Text('点亮去过的城', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const AiPlanPage()),
                      ),
                      icon: const Icon(Icons.auto_awesome_rounded, size: 15),
                      label: const Text('AI 规划首趟', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: OctopusColors.primary,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
