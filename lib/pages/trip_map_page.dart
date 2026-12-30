import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design_craft/craft_sfx.dart';
import '../design_craft/craft_tokens.dart';
import '../models/trip_models.dart';
import '../providers/trip_provider.dart';
import '../services/api_client.dart';
import '../theme/octopus_theme.dart';
import '../utils/booking_manifest.dart';
import '../utils/map_track_builder.dart';
import '../utils/ota_affiliate_center.dart';
import '../utils/ota_deeplink.dart';
import '../widgets/map/trip_share_poster_sheet.dart';
import '../widgets/ota/ota_compare_sheet.dart';
import 'zone_play_plan_page.dart';

enum _MapTheme { obsidian, standard, satellite }

/// 真实行程 GCJ-02 地图（高德同源坐标 + 5 种物理线型 + 语义缩放 + 12s 巡航回放 + 分享出片 + OTA 比价）
class TripMapPage extends StatefulWidget {
  final Trip trip;
  final int? initialDayIndex;
  final bool enableMapTiles;

  const TripMapPage({
    super.key,
    required this.trip,
    this.initialDayIndex,
    this.enableMapTiles = true,
  });

  @override
  State<TripMapPage> createState() => _TripMapPageState();
}

class _TripMapPageState extends State<TripMapPage> with TickerProviderStateMixin {
  final MapController _mapCtrl = MapController();
  late final PageController _carouselCtrl;
  late final AnimationController _replayCtrl;

  _MapTheme _theme = _MapTheme.obsidian;
  int _selectedDayIndex = -1; // -1 = 全程
  int _activeCardIndex = 0;
  bool _zoomExpanded = false;
  bool _isReplaying = false;
  bool _loadingServerTracks = false;
  bool _serverTracksLoaded = false;

  late List<MapStopNode> _nodes;
  late List<MapLegTrack> _tracks;

  // 暗夜主题高德底图色彩矩阵：反相后压向深海夜蓝 #0E1526
  static const List<double> _obsidianCoolMatrix = <double>[
    -0.18, -0.58, -0.05, 0, 224,
    -0.17, -0.56, -0.05, 0, 228,
    -0.14, -0.45, -0.04, 0, 236,
    0, 0, 0, 1, 0,
  ];

  @override
  void initState() {
    super.initState();
    _selectedDayIndex = widget.initialDayIndex ?? -1;
    _carouselCtrl = PageController(viewportFraction: 0.86);
    _replayCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    )
      ..addListener(_onReplayTick)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _isReplaying = false);
        }
      });

    _rebuildTracks(fetchServer: true);
  }

  @override
  void dispose() {
    _replayCtrl.dispose();
    _carouselCtrl.dispose();
    super.dispose();
  }

  void _rebuildTracks({bool fetchServer = false}) {
    final built = MapTrackBuilder.buildInstantTracks(
      widget.trip,
      zoomExpanded: _zoomExpanded,
    );
    _nodes = built.nodes;
    _tracks = built.tracks;
    if (_activeCardIndex >= _visibleNodes.length) _activeCardIndex = 0;
    if (fetchServer && widget.enableMapTiles && _tracks.isNotEmpty) {
      unawaited(_fetchServerPolylines());
    }
  }

  Future<void> _fetchServerPolylines() async {
    if (_loadingServerTracks) return;
    final segments = MapTrackBuilder.buildServerRequestSegments(_tracks);
    if (segments.isEmpty) return;
    if (mounted) setState(() => _loadingServerTracks = true);
    try {
      final resp = await ApiClient.fetchTripMapTracks(segments);
      final rawTracks = resp['tracks'];
      if (rawTracks is List && rawTracks.isNotEmpty && mounted) {
        setState(() {
          _tracks = MapTrackBuilder.applyServerPolylines(_tracks, rawTracks);
          _serverTracksLoaded = true;
        });
      }
    } catch (_) {
      // 网络失败时保留优雅弧线，绝不白屏或报错打扰用户
    } finally {
      if (mounted) setState(() => _loadingServerTracks = false);
    }
  }

  List<MapStopNode> get _visibleNodes {
    if (_selectedDayIndex < 0) {
      final nonMirrors = _nodes.where((n) => !n.isDayStartMirror).toList();
      return nonMirrors.isEmpty ? _nodes : nonMirrors;
    }
    final filtered = _nodes.where((n) => n.dayIndex == _selectedDayIndex).toList();
    return filtered.isEmpty ? _nodes : filtered;
  }

  List<MapLegTrack> get _activeScopeTracks {
    if (_selectedDayIndex < 0) return _tracks;
    final filtered = _tracks.where((t) => t.dayIndex == _selectedDayIndex).toList();
    return filtered.isEmpty ? _tracks : filtered;
  }

  LatLngBounds? _boundsFor(List<MapStopNode> nodes) {
    if (nodes.isEmpty) return null;
    var minLat = nodes.first.coord.latitude;
    var maxLat = nodes.first.coord.latitude;
    var minLng = nodes.first.coord.longitude;
    var maxLng = nodes.first.coord.longitude;
    for (final n in nodes) {
      minLat = math.min(minLat, n.coord.latitude);
      maxLat = math.max(maxLat, n.coord.latitude);
      minLng = math.min(minLng, n.coord.longitude);
      maxLng = math.max(maxLng, n.coord.longitude);
    }
    if ((maxLat - minLat).abs() < 0.002 && (maxLng - minLng).abs() < 0.002) {
      return LatLngBounds(
        LatLng(minLat - 0.012, minLng - 0.012),
        LatLng(maxLat + 0.012, maxLng + 0.012),
      );
    }
    return LatLngBounds(LatLng(minLat, minLng), LatLng(maxLat, maxLng));
  }

  void _fitScope({bool animate = false}) {
    final bounds = _boundsFor(_visibleNodes);
    if (bounds == null) return;
    try {
      _mapCtrl.fitCamera(
        CameraFit.bounds(
          bounds: bounds,
          padding: const EdgeInsets.fromLTRB(44, 128, 44, 195),
          maxZoom: 15.5,
        ),
      );
    } catch (_) {
      // 地图尚未 attach 时忽略
    }
  }

  void _selectDay(int dayIndex) {
    CraftSfx.play(CraftSoundCue.toggle);
    if (_isReplaying) {
      _replayCtrl.stop();
      _isReplaying = false;
    }
    setState(() {
      _selectedDayIndex = dayIndex;
      _activeCardIndex = 0;
    });
    if (_carouselCtrl.hasClients) {
      _carouselCtrl.jumpToPage(0);
    }
    _fitScope();
  }

  void _onReplayTick() {
    if (!mounted || !_isReplaying) return;
    setState(() {});
  }

  void _toggleReplay() {
    if (_activeScopeTracks.isEmpty) return;
    CraftSfx.play(CraftSoundCue.tap);
    if (_isReplaying) {
      _replayCtrl.stop();
      setState(() => _isReplaying = false);
      return;
    }
    if (_replayCtrl.value >= 0.999) _replayCtrl.reset();
    _fitScope();
    setState(() => _isReplaying = true);
    _replayCtrl.forward();
  }

  void _cycleTheme() {
    CraftSfx.play(CraftSoundCue.toggle);
    setState(() {
      _theme = switch (_theme) {
        _MapTheme.obsidian => _MapTheme.standard,
        _MapTheme.standard => _MapTheme.satellite,
        _MapTheme.satellite => _MapTheme.obsidian,
      };
    });
  }

  String get _themeLabel => switch (_theme) {
        _MapTheme.obsidian => '暗夜',
        _MapTheme.standard => '标准',
        _MapTheme.satellite => '卫星',
      };

  void _onMapPositionChanged(MapCamera camera, bool hasGesture) {
    final shouldExpand = camera.zoom >= 14.2;
    if (shouldExpand != _zoomExpanded) {
      setState(() {
        _zoomExpanded = shouldExpand;
        _rebuildTracks(fetchServer: shouldExpand && widget.enableMapTiles);
      });
    }
  }

  void _openCompareForStop(MapStopNode node) {
    final loc = node.location;
    final day = (node.dayIndex >= 0 && node.dayIndex < widget.trip.days.length)
        ? widget.trip.days[node.dayIndex]
        : null;
    Location? prevLoc;
    if (day != null) {
      final idx = day.locations.indexWhere((l) => l.id == loc.id);
      if (idx > 0) prevLoc = day.locations[idx - 1];
    }
    final offers = OtaAffiliateCenter.buildForLocation(
      location: loc,
      trip: widget.trip,
      day: day,
      previousLocation: prevLoc,
    );
    final city = loc.city ?? loc.cityName;
    final dateStr = day != null
        ? '${day.date.year}-${day.date.month.toString().padLeft(2, '0')}-${day.date.day.toString().padLeft(2, '0')}'
        : '';
    OtaCompareSheet.show(
      context,
      title: loc.name,
      contextLine: [if (dateStr.isNotEmpty) dateStr, if (city.isNotEmpty) city].join(' · '),
      offers: offers,
      tripId: widget.trip.id,
      locationId: loc.id,
      city: city,
      date: dateStr,
      source: 'trip_map_stop',
      initialCost: loc.manualCost,
      initialVoucher: loc.voucherCode,
      onBookedConfirmed: (cost, voucher, platform) {
        loc.bookingStatus = BookingItemStatus.booked;
        if (cost != null && cost >= 0) loc.manualCost = cost;
        if (voucher != null && voucher.isNotEmpty) loc.voucherCode = voucher;
        try {
          context.read<TripProvider>().updateTrip(widget.trip);
        } catch (_) {}
        if (mounted) {
          setState(() {});
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(platform != null ? '已标记在$platform订妥' : '已标记订妥')),
          );
        }
      },
    );
  }

  void _openCompareForLeg(MapLegTrack leg) {
    final day = (leg.dayIndex >= 0 && leg.dayIndex < widget.trip.days.length)
        ? widget.trip.days[leg.dayIndex]
        : null;
    final dateStr = day != null
        ? '${day.date.year}-${day.date.month.toString().padLeft(2, '0')}-${day.date.day.toString().padLeft(2, '0')}'
        : '';
    final depCity = leg.from.location.city ?? leg.from.location.cityName;
    final arrCity = leg.to.location.city ?? leg.to.location.cityName;
    final vehicleLabel = Transport(type: leg.vehicle, scope: leg.isIntercity ? TransportScope.intercity : TransportScope.intraCity).displayName;
    final offers = OtaAffiliateCenter.buildTransitOffers(
      vehicle: leg.vehicle,
      depCity: depCity,
      arrCity: arrCity,
      date: dateStr,
      flightNumber: leg.flightNumber,
    );
    final label = '${depCity.isEmpty ? leg.from.location.name : depCity} → ${arrCity.isEmpty ? leg.to.location.name : arrCity}'
        '${leg.flightNumber?.isNotEmpty == true ? ' · ${leg.flightNumber}' : ''}';
    OtaCompareSheet.show(
      context,
      title: label,
      contextLine: [if (dateStr.isNotEmpty) dateStr, vehicleLabel, '${widget.trip.adults}大${widget.trip.children > 0 ? '${widget.trip.children}小' : ''}'].join(' · '),
      offers: offers,
      tripId: widget.trip.id,
      locationId: leg.to.location.id,
      depCity: depCity,
      arrCity: arrCity,
      date: dateStr,
      source: 'trip_map_arc',
      initialCost: leg.to.location.manualCost,
      initialVoucher: leg.to.location.voucherCode,
      onBookedConfirmed: (cost, voucher, platform) {
        leg.to.location.bookingStatus = BookingItemStatus.booked;
        if (cost != null && cost >= 0) leg.to.location.manualCost = cost;
        if (voucher != null && voucher.isNotEmpty) leg.to.location.voucherCode = voucher;
        try {
          context.read<TripProvider>().updateTrip(widget.trip);
        } catch (_) {}
        if (mounted) {
          setState(() {});
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(platform != null ? '已标记在$platform订妥' : '已标记订妥')),
          );
        }
      },
    );
  }

  Future<void> _openAmapNav(Location loc) async {
    final url = OtaDeepLink.build(loc, OtaDeepLink.nav);
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  void _openZonePage(MapStopNode node) {
    final grp = node.zoneGroup;
    if (grp == null || node.dayIndex < 0 || node.dayIndex >= widget.trip.days.length) return;
    Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ZonePlayPlanPage(
          trip: widget.trip,
          dayIndex: node.dayIndex,
          zoneKey: grp.zoneKey,
          initialTitle: grp.title,
        ),
      ),
    ).then((mutated) {
      if (mutated == true && mounted) {
        setState(() => _rebuildTracks(fetchServer: true));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = _theme != _MapTheme.standard;

    if (_nodes.isEmpty) {
      return Scaffold(
        backgroundColor: CraftPalette.canvas,
        appBar: AppBar(title: const Text('行程真实地图')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.map_outlined, size: 52, color: CraftPalette.inkSub),
                SizedBox(height: 12),
                Text(
                  '当前行程还没有带坐标的地点',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: CraftPalette.ink),
                ),
                SizedBox(height: 6),
                Text(
                  '从搜索添加景点、酒店或机场后，这里会自动渲染高德同源 GCJ-02 真实路线与航迹。',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13.5, color: CraftPalette.inkSub, height: 1.45),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final replayFrame = _isReplaying
        ? MapTrackBuilder.samplePlaybackFrame(_activeScopeTracks, _replayCtrl.value)
        : null;
    final bounds = _boundsFor(_visibleNodes);
    final stats = MapTrackBuilder.statsOf(widget.trip, _tracks);

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0E1526) : const Color(0xFFEEF2F7),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapCtrl,
            options: MapOptions(
              initialCameraFit: bounds != null
                  ? CameraFit.bounds(
                      bounds: bounds,
                      padding: const EdgeInsets.fromLTRB(44, 128, 44, 195),
                      maxZoom: 15.5,
                    )
                  : null,
              initialCenter: _nodes.first.coord,
              initialZoom: 5.2,
              minZoom: 3,
              maxZoom: 18,
              onPositionChanged: _onMapPositionChanged,
            ),
            children: [
              if (widget.enableMapTiles) ..._buildBaseTileLayers(),
              PolylineLayer(polylines: _buildPolylines(replayFrame)),
              MarkerLayer(markers: _buildMidpointArcBadges()),
              MarkerLayer(markers: _buildStopMarkers(replayFrame)),
              if (replayFrame != null) MarkerLayer(markers: [_buildReplayHeadMarker(replayFrame)]),
            ],
          ),
          // 顶部悬浮控制栏
          _buildTopOverlay(isDark, stats),
          // 右侧浮动功能按钮（回放 + 视角复位 + 缩放语义提示）
          _buildRightFloatingRail(isDark),
          // 底部可横滑胶片卡片栏
          _buildBottomCarousel(isDark),
        ],
      ),
    );
  }

  List<Widget> _buildBaseTileLayers() {
    if (_theme == _MapTheme.satellite) {
      return [
        TileLayer(
          urlTemplate: 'https://webst0{s}.is.autonavi.com/appmaptile?style=6&x={x}&y={y}&z={z}',
          subdomains: const ['1', '2', '3', '4'],
          userAgentPackageName: 'com.example.trip',
        ),
        TileLayer(
          urlTemplate: 'https://webst0{s}.is.autonavi.com/appmaptile?style=8&x={x}&y={y}&z={z}',
          subdomains: const ['1', '2', '3', '4'],
          userAgentPackageName: 'com.example.trip',
        ),
      ];
    }
    final layer = TileLayer(
      urlTemplate: 'https://webrd0{s}.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=1&style=8&x={x}&y={y}&z={z}',
      subdomains: const ['1', '2', '3', '4'],
      userAgentPackageName: 'com.example.trip',
    );
    if (_theme == _MapTheme.obsidian) {
      return [
        ColorFiltered(
          colorFilter: const ColorFilter.matrix(_obsidianCoolMatrix),
          child: layer,
        ),
      ];
    }
    return [layer];
  }

  List<Polyline> _buildPolylines(PlaybackFrame? replay) {
    final lines = <Polyline>[];
    final isDark = _theme != _MapTheme.standard;

    for (var i = 0; i < _tracks.length; i++) {
      final leg = _tracks[i];
      if (leg.points.length < 2) continue;
      final inSpotlight = _selectedDayIndex < 0 || leg.dayIndex == _selectedDayIndex;
      final color = MapTrackBuilder.colorForDay(leg.dayIndex);
      final alpha = replay != null
          ? 0.22
          : inSpotlight
              ? 0.95
              : 0.18;

      if (leg.vehicle == TransportType.flight && leg.shadowPoints.length >= 2) {
        lines.add(Polyline(
          points: leg.shadowPoints,
          color: (isDark ? Colors.white : Colors.black).withValues(alpha: inSpotlight ? 0.14 : 0.04),
          strokeWidth: 1.4,
          pattern: const StrokePattern.dotted(spacingFactor: 2.2),
        ));
        // 航线发光底座
        if (inSpotlight) {
          lines.add(Polyline(
            points: leg.points,
            color: const Color(0xFF7BB7FF).withValues(alpha: replay != null ? 0.12 : 0.28),
            strokeWidth: 7.5,
          ));
        }
        lines.add(Polyline(
          points: leg.points,
          color: const Color(0xFFEAF4FF).withValues(alpha: inSpotlight ? (replay != null ? 0.3 : 0.95) : 0.18),
          strokeWidth: 2.6,
        ));
        continue;
      }

      if (leg.vehicle == TransportType.highSpeedTrain || leg.vehicle == TransportType.train) {
        lines.add(Polyline(
          points: leg.points,
          color: const Color(0xFF56D4A7).withValues(alpha: alpha),
          strokeWidth: inSpotlight ? 3.2 : 1.6,
          pattern: StrokePattern.dashed(segments: const [9, 6]),
        ));
        continue;
      }

      if (leg.vehicle == TransportType.walk) {
        lines.add(Polyline(
          points: leg.points,
          color: color.withValues(alpha: alpha),
          strokeWidth: inSpotlight ? 3.0 : 1.5,
          pattern: const StrokePattern.dotted(spacingFactor: 1.8),
        ));
        continue;
      }

      // 驾车 / 打车 / 地铁 / 公交 / 轮船
      if (inSpotlight && replay == null) {
        lines.add(Polyline(
          points: leg.points,
          color: color.withValues(alpha: 0.24),
          strokeWidth: 8.0,
        ));
      }
      lines.add(Polyline(
        points: leg.points,
        color: color.withValues(alpha: alpha),
        strokeWidth: inSpotlight ? 3.6 : 1.6,
      ));
    }

    // 巡航回放：叠加已走完与当前高亮彗尾
    if (replay != null) {
      for (final done in replay.completedLegs) {
        if (done.points.length < 2) continue;
        final c = done.vehicle == TransportType.flight
            ? const Color(0xFFE7C272)
            : MapTrackBuilder.colorForDay(done.dayIndex);
        lines.add(Polyline(points: done.points, color: c.withValues(alpha: 0.32), strokeWidth: 8.5));
        lines.add(Polyline(points: done.points, color: c, strokeWidth: 3.4));
      }
      if (replay.activeTrail.length >= 2) {
        lines.add(Polyline(points: replay.activeTrail, color: const Color(0xFFFFD670).withValues(alpha: 0.38), strokeWidth: 10.5));
        lines.add(Polyline(points: replay.activeTrail, color: const Color(0xFFFFE59E), strokeWidth: 3.8));
      }
    }

    return lines;
  }

  List<Marker> _buildMidpointArcBadges() {
    final markers = <Marker>[];
    for (final leg in _tracks) {
      if (!leg.isIntercity && leg.distanceKm < 60) continue;
      final inSpotlight = _selectedDayIndex < 0 || leg.dayIndex == _selectedDayIndex;
      if (!inSpotlight) continue;
      final emoji = switch (leg.vehicle) {
        TransportType.flight => '✈️',
        TransportType.ship => '⛴️',
        _ => '🚄',
      };
      final label = leg.flightNumber?.isNotEmpty == true
          ? '$emoji ${leg.flightNumber}'
          : '$emoji ${leg.distanceKm.round()}km';
      final needsBooking = leg.to.location.bookingStatus != BookingItemStatus.booked;
      markers.add(Marker(
        point: leg.midpoint,
        width: 112,
        height: 30,
        child: GestureDetector(
          onTap: () => _openCompareForLeg(leg),
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
              decoration: BoxDecoration(
                color: const Color(0xE6141C30),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: needsBooking ? const Color(0xFFE7C272) : const Color(0xFF39D99A),
                  width: 1.1,
                ),
                boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 8, offset: Offset(0, 3))],
              ),
              child: Text(
                needsBooking ? '$label · 比价' : label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: needsBooking ? const Color(0xFFFFE5A3) : const Color(0xFF9DF2CE),
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
      ));
    }
    return markers;
  }

  List<Marker> _buildStopMarkers(PlaybackFrame? replay) {
    final visible = _visibleNodes;
    final selectedId = visible.isNotEmpty ? visible[_activeCardIndex.clamp(0, visible.length - 1)].id : '';

    return _nodes.where((node) {
      if (node.isDayStartMirror) {
        return _selectedDayIndex >= 0 && node.dayIndex == _selectedDayIndex;
      }
      return true;
    }).map((node) {
      final inSpotlight = _selectedDayIndex < 0 || node.dayIndex == _selectedDayIndex;
      final isSelected = node.id == selectedId;
      final dayColor = MapTrackBuilder.colorForDay(node.dayIndex);

      if (node.isZoneCluster && node.zoneGroup != null) {
        return Marker(
          point: node.coord,
          width: 150,
          height: 38,
          child: Opacity(
            opacity: inSpotlight ? 1.0 : 0.25,
            child: GestureDetector(
              onTap: () => _focusNode(node),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: isSelected ? OctopusColors.primary : const Color(0xEBFFFFFF),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: dayColor, width: isSelected ? 2.2 : 1.5),
                    boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 10, offset: Offset(0, 4))],
                  ),
                  child: Text(
                    '📍 ${node.zoneGroup!.title} · ${node.zoneGroup!.slots.length}站',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: isSelected ? Colors.white : CraftPalette.ink,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }

      if (node.isHotel) {
        return Marker(
          point: node.coord,
          width: 38,
          height: 38,
          child: Opacity(
            opacity: inSpotlight ? 1.0 : 0.24,
            child: GestureDetector(
              onTap: () => _focusNode(node),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFF1F2A44),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isSelected ? const Color(0xFFFFD670) : const Color(0xFFE7C272),
                    width: isSelected ? 2.6 : 1.8,
                  ),
                  boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 10)],
                ),
                child: const Text('🌙', style: TextStyle(fontSize: 15)),
              ),
            ),
          ),
        );
      }

      if (node.isHub || node.isBoundary) {
        return Marker(
          point: node.coord,
          width: 30,
          height: 30,
          child: Opacity(
            opacity: inSpotlight ? 0.96 : 0.22,
            child: GestureDetector(
              onTap: () => _focusNode(node),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: node.isBoundary ? const Color(0xFF1B8F5E) : const Color(0xFFE55D6A),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: isSelected ? 2.4 : 1.6),
                  boxShadow: const [BoxShadow(color: Color(0x44000000), blurRadius: 6)],
                ),
                child: Icon(
                  node.isBoundary ? Icons.home_rounded : Icons.flight_takeoff_rounded,
                  color: Colors.white,
                  size: 14,
                ),
              ),
            ),
          ),
        );
      }

      // 普通精选站点编号徽章（带照片数量微角标）
      return Marker(
        point: node.coord,
        width: isSelected ? 40 : 32,
        height: isSelected ? 40 : 32,
        child: Opacity(
          opacity: inSpotlight ? 1.0 : 0.22,
          child: GestureDetector(
            onTap: () => _focusNode(node),
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: isSelected ? 34 : 26,
                  height: isSelected ? 34 : 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: dayColor,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: isSelected ? 2.6 : 1.8),
                    boxShadow: [
                      BoxShadow(
                        color: dayColor.withValues(alpha: isSelected ? 0.65 : 0.35),
                        blurRadius: isSelected ? 12 : 6,
                      ),
                    ],
                  ),
                  child: Text(
                    '${node.orderInDay > 0 ? node.orderInDay : '•'}',
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w900),
                  ),
                ),
                if (node.photoCount > 0)
                  Positioned(
                    right: -2,
                    top: -2,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFD670),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: Colors.white, width: 1),
                      ),
                      child: Text(
                        '📷${node.photoCount}',
                        style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, color: Color(0xFF2B2200)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }).toList();
  }

  Marker _buildReplayHeadMarker(PlaybackFrame frame) {
    final icon = switch (frame.vehicle) {
      TransportType.flight => Icons.flight_rounded,
      TransportType.highSpeedTrain || TransportType.train => Icons.train_rounded,
      TransportType.ship => Icons.directions_boat_rounded,
      TransportType.walk => Icons.directions_walk_rounded,
      _ => Icons.directions_car_rounded,
    };
    return Marker(
      point: frame.headPosition,
      width: 44,
      height: 44,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFFFFD670),
          shape: BoxShape.circle,
          boxShadow: const [BoxShadow(color: Color(0xAAFFD670), blurRadius: 18, spreadRadius: 2)],
          border: Border.all(color: Colors.white, width: 2.2),
        ),
        child: Transform.rotate(
          angle: frame.vehicle == TransportType.flight ? frame.bearingRad : 0,
          child: Icon(icon, size: 22, color: const Color(0xFF141C30)),
        ),
      ),
    );
  }

  void _focusNode(MapStopNode node) {
    CraftSfx.play(CraftSoundCue.tap);
    final idx = _visibleNodes.indexWhere((n) => n.id == node.id);
    if (idx >= 0) {
      setState(() => _activeCardIndex = idx);
      if (_carouselCtrl.hasClients) {
        _carouselCtrl.animateToPage(idx, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
      }
    }
    try {
      _mapCtrl.move(node.coord, math.max(_mapCtrl.camera.zoom, node.isZoneCluster ? 14.5 : 13.5));
    } catch (_) {}
  }

  Widget _buildTopOverlay(
    bool isDark,
    ({
      int cityCount,
      double totalKm,
      int flightCount,
      int trainCount,
      int hotelNights,
      int stopCount,
      int photoCount,
      List<String> cities,
    }) stats,
  ) {
    final bg = isDark ? const Color(0xCC11182C) : const Color(0xE8FFFFFF);
    final fg = isDark ? Colors.white : CraftPalette.ink;
    final sub = isDark ? const Color(0xFFAEB9D4) : CraftPalette.inkSub;

    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _glassIconButton(
                    icon: Icons.arrow_back_ios_new_rounded,
                    bg: bg,
                    fg: fg,
                    onTap: () => Navigator.pop(context),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                      decoration: BoxDecoration(
                        color: bg,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: isDark ? const Color(0x26FFFFFF) : CraftPalette.hairline),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.trip.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: fg),
                          ),
                          Text(
                            '${stats.totalKm.round()}km · ${stats.cityCount == 0 ? 1 : stats.cityCount}城'
                            '${_loadingServerTracks ? ' · 校准真实路网…' : _serverTracksLoaded ? ' · 高德GCJ-02' : ''}',
                            style: TextStyle(fontSize: 11, color: sub, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _glassTextButton(label: _themeLabel, bg: bg, fg: fg, onTap: _cycleTheme),
                  const SizedBox(width: 6),
                  _glassTextButton(
                    label: '出片',
                    bg: OctopusColors.primary,
                    fg: Colors.white,
                    onTap: () => TripSharePosterSheet.show(context, trip: widget.trip, tracks: _tracks),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // 全程 / D1..DX 日期聚光灯条
              SizedBox(
                height: 34,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    _dayChip('全程', -1, bg, fg, isDark),
                    for (var i = 0; i < widget.trip.days.length; i++)
                      _dayChip('D${widget.trip.days[i].dayNumber}', i, bg, fg, isDark),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dayChip(String label, int index, Color bg, Color fg, bool isDark) {
    final active = _selectedDayIndex == index;
    final accent = index >= 0 ? MapTrackBuilder.colorForDay(index) : OctopusColors.primary;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: GestureDetector(
        onTap: () => _selectDay(index),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? accent : bg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: active ? Colors.white.withValues(alpha: 0.7) : (isDark ? const Color(0x28FFFFFF) : CraftPalette.hairline),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: active ? Colors.white : fg,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRightFloatingRail(bool isDark) {
    final bg = isDark ? const Color(0xCC11182C) : const Color(0xE8FFFFFF);
    final fg = isDark ? Colors.white : CraftPalette.ink;
    return Positioned(
      right: 12,
      bottom: 158,
      child: Column(
        children: [
          GestureDetector(
            onTap: _toggleReplay,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: _isReplaying ? const Color(0xFFFFD670) : bg,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: isDark ? const Color(0x2EFFFFFF) : CraftPalette.hairline),
                boxShadow: const [BoxShadow(color: Color(0x44000000), blurRadius: 10)],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _isReplaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    size: 17,
                    color: _isReplaying ? const Color(0xFF141C30) : fg,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    _isReplaying ? '回放中' : '巡航回放',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: _isReplaying ? const Color(0xFF141C30) : fg,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          _glassIconButton(
            icon: Icons.my_location_rounded,
            bg: bg,
            fg: fg,
            onTap: _fitScope,
          ),
        ],
      ),
    );
  }

  Widget _buildBottomCarousel(bool isDark) {
    final nodes = _visibleNodes;
    if (nodes.isEmpty) return const SizedBox.shrink();
    final bg = isDark ? const Color(0xE6141C30) : const Color(0xF5FFFFFF);
    final fg = isDark ? Colors.white : CraftPalette.ink;
    final sub = isDark ? const Color(0xFFAEB9D4) : CraftPalette.inkSub;

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 132,
          child: PageView.builder(
            controller: _carouselCtrl,
            itemCount: nodes.length,
            onPageChanged: (idx) {
              setState(() => _activeCardIndex = idx);
              try {
                _mapCtrl.move(nodes[idx].coord, math.max(_mapCtrl.camera.zoom, 12.5));
              } catch (_) {}
            },
            itemBuilder: (_, idx) {
              final node = nodes[idx];
              final loc = node.location;
              final dayColor = MapTrackBuilder.colorForDay(node.dayIndex);
              final isBookable = !node.isBoundary && !node.isHub && !node.isZoneCluster;
              final title = node.isZoneCluster ? '${node.zoneGroup!.title}（${node.zoneGroup!.slots.length}站）' : loc.name;
              final meta = [
                'D${node.dayNumber}',
                if (loc.arrivalTime != null) loc.arrivalTime!,
                if (loc.city != null && loc.city!.isNotEmpty) loc.city!,
              ].join(' · ');

              return Container(
                margin: const EdgeInsets.fromLTRB(6, 8, 6, 14),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: isDark ? const Color(0x2EFFFFFF) : CraftPalette.hairline),
                  boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 14, offset: Offset(0, 6))],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(color: dayColor, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 6),
                        Text(meta, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: sub)),
                        const Spacer(),
                        if (node.photoCount > 0)
                          Text('📷 ${node.photoCount}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: sub)),
                      ],
                    ),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: fg),
                    ),
                    Row(
                      children: [
                        if (node.isZoneCluster)
                          _cardActionChip('区域方案 ›', OctopusColors.primary, Colors.white, () => _openZonePage(node))
                        else ...[
                          if (isBookable) ...[
                            _cardActionChip(
                              loc.type == LocationType.hotel
                                  ? '4平台比价订房'
                                  : loc.type == LocationType.attraction
                                      ? '比价购票'
                                      : '查团购优惠',
                              OctopusColors.primary,
                              Colors.white,
                              () => _openCompareForStop(node),
                            ),
                            const SizedBox(width: 8),
                          ],
                          _cardActionChip(
                            '高德导航 ↗',
                            isDark ? const Color(0x26FFFFFF) : CraftPalette.canvas,
                            fg,
                            () => _openAmapNav(loc),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _cardActionChip(String label, Color bg, Color fg, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: fg)),
      ),
    );
  }

  Widget _glassIconButton({
    required IconData icon,
    required Color bg,
    required Color fg,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
        ),
        child: Icon(icon, size: 18, color: fg),
      ),
    );
  }

  Widget _glassTextButton({
    required String label,
    required Color bg,
    required Color fg,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
        ),
        child: Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: fg)),
      ),
    );
  }
}
