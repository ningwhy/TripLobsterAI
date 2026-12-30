import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../models/trip_models.dart';
import 'itinerary_checker.dart';
import 'scenic_zone_grouper.dart';

/// 行程真实地图节点（严格采用高德 GCJ-02 坐标）
class MapStopNode {
  final String id;
  final Location location;
  final int dayIndex; // 0-indexed
  final int dayNumber; // 1-indexed
  final int orderInDay; // 1-indexed non-mirror display order
  final LatLng coord;
  final bool isHotel;
  final bool isHub;
  final bool isBoundary;
  final bool isDayStartMirror;
  final bool isZoneCluster;
  final ScenicZoneGroup? zoneGroup;
  final int photoCount;

  const MapStopNode({
    required this.id,
    required this.location,
    required this.dayIndex,
    required this.dayNumber,
    required this.orderInDay,
    required this.coord,
    required this.isHotel,
    required this.isHub,
    required this.isBoundary,
    this.isDayStartMirror = false,
    this.isZoneCluster = false,
    this.zoneGroup,
    this.photoCount = 0,
  });
}

/// 行程真实地图连线（5 种物理线型：飞行弧 / 铁路弧 / 船线 / 驾车路网 / 地铁公交 / 步行虚线）
class MapLegTrack {
  final String segmentId;
  final int dayIndex;
  final int dayNumber;
  final MapStopNode from;
  final MapStopNode to;
  final TransportType vehicle;
  final bool isIntercity;
  final String? flightNumber;
  final int? durationMinutes;
  final double distanceKm;
  final List<LatLng> points;
  final List<LatLng> shadowPoints; // 飞行弧线的地面投影弦线
  final String source; // instant_arc | amap_drive | amap_transit | amap_walk | arc_flight | arc_rail

  const MapLegTrack({
    required this.segmentId,
    required this.dayIndex,
    required this.dayNumber,
    required this.from,
    required this.to,
    required this.vehicle,
    required this.isIntercity,
    this.flightNumber,
    this.durationMinutes,
    required this.distanceKm,
    required this.points,
    this.shadowPoints = const [],
    this.source = 'instant_arc',
  });

  LatLng get midpoint {
    if (points.isEmpty) return from.coord;
    return points[points.length ~/ 2];
  }

  MapLegTrack copyWith({
    List<LatLng>? points,
    List<LatLng>? shadowPoints,
    String? source,
    int? durationMinutes,
    double? distanceKm,
  }) {
    return MapLegTrack(
      segmentId: segmentId,
      dayIndex: dayIndex,
      dayNumber: dayNumber,
      from: from,
      to: to,
      vehicle: vehicle,
      isIntercity: isIntercity,
      flightNumber: flightNumber,
      durationMinutes: durationMinutes ?? this.durationMinutes,
      distanceKm: distanceKm ?? this.distanceKm,
      points: points ?? this.points,
      shadowPoints: shadowPoints ?? this.shadowPoints,
      source: source ?? this.source,
    );
  }
}

/// 巡航回放单帧状态
class PlaybackFrame {
  final int activeLegIndex;
  final int activeDayIndex;
  final LatLng headPosition;
  final double bearingRad;
  final TransportType vehicle;
  final List<LatLng> activeTrail;
  final List<MapLegTrack> completedLegs;

  const PlaybackFrame({
    required this.activeLegIndex,
    required this.activeDayIndex,
    required this.headPosition,
    required this.bearingRad,
    required this.vehicle,
    required this.activeTrail,
    required this.completedLegs,
  });
}

/// 行程真实地图构建器（纯函数，可直接单测）
class MapTrackBuilder {
  MapTrackBuilder._();

  /// 按天循环配色（高对比、低饱和高级色盘，兼容暗夜/浅色/卫星底图）
  static const List<Color> dayPalette = [
    Color(0xFF4F8BFF), // D1 冰蓝
    Color(0xFF28C79B), // D2 翡翠
    Color(0xFFF5A524), // D3 琥珀
    Color(0xFFF25F7C), // D4 珊瑚
    Color(0xFF9F7AEA), // D5 鸢尾
    Color(0xFF22B8CF), // D6 青空
    Color(0xFFFF7A45), // D7 落日
  ];

  static Color colorForDay(int dayIndex) => dayPalette[dayIndex.abs() % dayPalette.length];

  static bool hasValidCoord(Location? loc) {
    if (loc == null) return false;
    final lat = loc.latitude;
    final lng = loc.longitude;
    if (lat == null || lng == null) return false;
    if (lat.isNaN || lng.isNaN) return false;
    if (lat.abs() < 0.001 && lng.abs() < 0.001) return false;
    return lat >= -90 && lat <= 90 && lng >= -180 && lng <= 180;
  }

  static double haversineKm(LatLng a, LatLng b) {
    const rad = math.pi / 180.0;
    final dLat = (b.latitude - a.latitude) * rad;
    final dLng = (b.longitude - a.longitude) * rad;
    final s = math.pow(math.sin(dLat / 2), 2) +
        math.cos(a.latitude * rad) *
            math.cos(b.latitude * rad) *
            math.pow(math.sin(dLng / 2), 2);
    return 6371.0 * 2.0 * math.atan2(math.sqrt(s), math.sqrt(1.0 - s));
  }

  static List<LatLng> buildArcPoints(
    LatLng from,
    LatLng to, {
    double lift = 0.22,
    int steps = 32,
  }) {
    final dLat = to.latitude - from.latitude;
    final dLng = to.longitude - from.longitude;
    final dist = math.sqrt(dLat * dLat + dLng * dLng);
    if (dist < 1e-6) return [from];

    final nx = -dLat / dist;
    final ny = dLng / dist;
    final midLat = (from.latitude + to.latitude) / 2;
    final midLng = (from.longitude + to.longitude) / 2;
    final sign = dLng.abs() > 0.01 ? (dLng > 0 ? 1.0 : -1.0) : 1.0;
    final cLat = midLat + ny * dist * lift * sign;
    final cLng = midLng + nx * dist * lift * sign;

    final out = <LatLng>[];
    for (var i = 0; i <= steps; i++) {
      final u = i / steps;
      final inv = 1.0 - u;
      out.add(LatLng(
        inv * inv * from.latitude + 2 * inv * u * cLat + u * u * to.latitude,
        inv * inv * from.longitude + 2 * inv * u * cLng + u * u * to.longitude,
      ));
    }
    return out;
  }

  static List<LatLng> buildGroundChord(LatLng from, LatLng to, {int steps = 14}) {
    return List.generate(steps + 1, (i) {
      final u = i / steps;
      return LatLng(
        from.latitude + (to.latitude - from.latitude) * u,
        from.longitude + (to.longitude - from.longitude) * u,
      );
    });
  }

  /// 计算行程实时统计（覆盖城市数、总公里、航班/高铁数、酒店晚数、总照片数）
  static ({
    int cityCount,
    double totalKm,
    int flightCount,
    int trainCount,
    int hotelNights,
    int stopCount,
    int photoCount,
    List<String> cities,
  }) statsOf(Trip trip, List<MapLegTrack> tracks) {
    final cities = <String>[];
    var stopCount = 0;
    var hotelNights = 0;
    var photoCount = 0;

    for (final day in trip.days) {
      for (final loc in day.locations) {
        if (loc.isBoundaryMirror || loc.type == LocationType.home) {
          photoCount += loc.photoIds.length;
          continue;
        }
        final c = (loc.city ?? loc.cityName).trim().replaceAll(RegExp(r'市$'), '');
        if (c.isNotEmpty && !cities.contains(c)) cities.add(c);
        if (loc.type == LocationType.hotel) {
          hotelNights++;
        } else if (loc.type != LocationType.transport) {
          stopCount++;
        }
        photoCount += loc.photoIds.length;
      }
    }

    var totalKm = 0.0;
    var flights = 0;
    var trains = 0;
    for (final t in tracks) {
      totalKm += t.distanceKm;
      if (t.vehicle == TransportType.flight) flights++;
      if (t.vehicle == TransportType.highSpeedTrain || t.vehicle == TransportType.train) trains++;
    }

    return (
      cityCount: cities.length,
      totalKm: totalKm,
      flightCount: flights,
      trainCount: trains,
      hotelNights: hotelNights,
      stopCount: stopCount,
      photoCount: photoCount,
      cities: cities,
    );
  }

  /// 零等待瞬时构建地图节点与初始弧线（随后可由 [applyServerPolylines] 无感替换为高德真实街道折线）
  ///
  /// [zoomExpanded] = false 时，同景区连续子站折叠为 1 枚语义聚合徽章（如「迪士尼小镇 · 3站」）；
  /// [zoomExpanded] = true 时（地图放大至 >= 14.2），自动绽放全部子站及内部步行虚线。
  static ({List<MapStopNode> nodes, List<MapLegTrack> tracks}) buildInstantTracks(
    Trip trip, {
    bool zoomExpanded = false,
  }) {
    final nodes = <MapStopNode>[];

    for (var di = 0; di < trip.days.length; di++) {
      final day = trip.days[di];
      final validLocs = day.locations.where(hasValidCoord).toList();
      if (validLocs.isEmpty) continue;

      final filteredDay = TripDay(
        date: day.date,
        dayNumber: day.dayNumber,
        locations: validLocs,
      );
      final entries = groupDaySlotsByScenicZone(checkItineraryDay(filteredDay).slots);
      var order = 0;
      for (final entry in entries) {
        if (!zoomExpanded && entry is ScenicZoneGroup && entry.slots.length >= 2) {
          final zoneLocs = entry.slots.map((s) => s.location).where(hasValidCoord).toList();
          if (zoneLocs.isEmpty) continue;
          final avgLat = zoneLocs.fold<double>(0, (s, l) => s + l.latitude!) / zoneLocs.length;
          final avgLng = zoneLocs.fold<double>(0, (s, l) => s + l.longitude!) / zoneLocs.length;
          final photos = zoneLocs.fold<int>(0, (s, l) => s + l.photoIds.length);
          order++;
          nodes.add(MapStopNode(
            id: 'zone-${day.dayNumber}-${entry.zoneKey}-$order',
            location: zoneLocs.first,
            dayIndex: di,
            dayNumber: day.dayNumber,
            orderInDay: order,
            coord: LatLng(avgLat, avgLng),
            isHotel: false,
            isHub: false,
            isBoundary: false,
            isZoneCluster: true,
            zoneGroup: entry,
            photoCount: photos,
          ));
          continue;
        }

        final locsToEmit = entry is ScenicZoneGroup
            ? entry.slots.map((s) => s.location).where(hasValidCoord).toList()
            : [(entry as SingleSlotEntry).slot.location];

        for (final loc in locsToEmit) {
          final isDayStartMirror = loc.isDayStartAnchor;
          final isBoundary = (loc.type == LocationType.home || loc.isTripEndAnchor) && !isDayStartMirror;
          if (!isBoundary && !isDayStartMirror && loc.type != LocationType.transport) order++;
          nodes.add(MapStopNode(
            id: loc.id,
            location: loc,
            dayIndex: di,
            dayNumber: day.dayNumber,
            orderInDay: isBoundary || isDayStartMirror || loc.type == LocationType.transport ? 0 : order,
            coord: LatLng(loc.latitude!, loc.longitude!),
            isHotel: loc.type == LocationType.hotel,
            isHub: loc.type == LocationType.transport,
            isBoundary: isBoundary,
            isDayStartMirror: isDayStartMirror,
            photoCount: loc.photoIds.length,
          ));
        }
      }
    }

    final tracks = <MapLegTrack>[];
    for (var i = 1; i < nodes.length; i++) {
      final prev = nodes[i - 1];
      final cur = nodes[i];
      // 跳过极近的同酒店次晨镜像重复点
      final distKm = haversineKm(prev.coord, cur.coord);
      if (distKm < 0.02 && prev.location.name == cur.location.name) continue;

      final t = cur.location.transport;
      final vehicle = t?.type ?? (distKm > 300 ? TransportType.flight : distKm > 80 ? TransportType.highSpeedTrain : distKm < 1.8 ? TransportType.walk : TransportType.taxi);
      final isIntercity = t?.scope == TransportScope.intercity ||
          vehicle == TransportType.flight ||
          vehicle == TransportType.highSpeedTrain ||
          vehicle == TransportType.train ||
          distKm > 120;

      final lift = vehicle == TransportType.flight
          ? 0.24
          : (vehicle == TransportType.highSpeedTrain || vehicle == TransportType.train || vehicle == TransportType.ship)
              ? 0.12
              : distKm > 10
                  ? 0.07
                  : 0.0;
      final points = lift > 0
          ? buildArcPoints(prev.coord, cur.coord, lift: lift, steps: vehicle == TransportType.flight ? 38 : 24)
          : [prev.coord, cur.coord];
      final shadowPoints = vehicle == TransportType.flight
          ? buildGroundChord(prev.coord, cur.coord, steps: 16)
          : const <LatLng>[];

      tracks.add(MapLegTrack(
        segmentId: '${prev.location.id}->${cur.location.id}',
        dayIndex: cur.dayIndex,
        dayNumber: cur.dayNumber,
        from: prev,
        to: cur,
        vehicle: vehicle,
        isIntercity: isIntercity,
        flightNumber: t?.flightNumber,
        durationMinutes: t?.durationMinutes,
        distanceKm: distKm,
        points: points,
        shadowPoints: shadowPoints,
        source: vehicle == TransportType.flight
            ? 'arc_flight'
            : (vehicle == TransportType.highSpeedTrain || vehicle == TransportType.train)
                ? 'arc_rail'
                : 'instant_arc',
      ));
    }

    return (nodes: nodes, tracks: tracks);
  }

  /// 生成发送给 `/api/map/trip-tracks` 的请求段
  static List<Map<String, dynamic>> buildServerRequestSegments(List<MapLegTrack> tracks) {
    return tracks.take(60).map((t) {
      return {
        'segmentId': t.segmentId,
        'fromId': t.from.location.id,
        'fromLat': t.from.coord.latitude,
        'fromLng': t.from.coord.longitude,
        'fromCity': t.from.location.city ?? t.from.location.cityName,
        'toId': t.to.location.id,
        'toLat': t.to.coord.latitude,
        'toLng': t.to.coord.longitude,
        'toCity': t.to.location.city ?? t.to.location.cityName,
        'vehicle': t.vehicle.name,
        'scope': t.isIntercity ? 'intercity' : 'intracity',
        'durationMinutes': t.durationMinutes,
      };
    }).toList();
  }

  /// 用服务端高德 GCJ-02 真实折线无感升级现有轨迹
  static List<MapLegTrack> applyServerPolylines(
    List<MapLegTrack> baseTracks,
    List<dynamic> serverTracks,
  ) {
    final byId = <String, Map<String, dynamic>>{};
    for (final raw in serverTracks) {
      if (raw is Map) {
        final id = raw['segmentId']?.toString() ?? '';
        if (id.isNotEmpty) byId[id] = Map<String, dynamic>.from(raw);
      }
    }
    return baseTracks.map((leg) {
      final hit = byId[leg.segmentId];
      if (hit == null) return leg;
      final rawPts = hit['points'];
      if (rawPts is! List || rawPts.length < 2) return leg;
      final pts = <LatLng>[];
      for (final p in rawPts) {
        if (p is List && p.length >= 2) {
          final lat = (p[0] as num?)?.toDouble();
          final lng = (p[1] as num?)?.toDouble();
          if (lat != null && lng != null) pts.add(LatLng(lat, lng));
        }
      }
      if (pts.length < 2) return leg;
      final rawShadow = hit['shadowPoints'];
      final shadow = <LatLng>[];
      if (rawShadow is List) {
        for (final p in rawShadow) {
          if (p is List && p.length >= 2) {
            final lat = (p[0] as num?)?.toDouble();
            final lng = (p[1] as num?)?.toDouble();
            if (lat != null && lng != null) shadow.add(LatLng(lat, lng));
          }
        }
      }
      final dist = (hit['distanceKm'] as num?)?.toDouble();
      final dur = (hit['durationMinutes'] as num?)?.round();
      return leg.copyWith(
        points: pts,
        shadowPoints: shadow.isNotEmpty ? shadow : leg.shadowPoints,
        source: hit['source']?.toString() ?? leg.source,
        distanceKm: dist != null && dist > 0 ? dist : leg.distanceKm,
        durationMinutes: dur ?? leg.durationMinutes,
      );
    }).toList();
  }

  /// 计算巡航回放某一进度（0.0–1.0）的帧状态
  static PlaybackFrame? samplePlaybackFrame(List<MapLegTrack> tracks, double progress) {
    if (tracks.isEmpty) return null;
    final p = progress.clamp(0.0, 1.0);
    final scaled = p * tracks.length;
    final legIdx = scaled.floor().clamp(0, tracks.length - 1);
    final localT = (p >= 1.0) ? 1.0 : (scaled - legIdx).clamp(0.0, 1.0);
    final leg = tracks[legIdx];
    final pts = leg.points;
    if (pts.length < 2) {
      return PlaybackFrame(
        activeLegIndex: legIdx,
        activeDayIndex: leg.dayIndex,
        headPosition: leg.from.coord,
        bearingRad: 0,
        vehicle: leg.vehicle,
        activeTrail: [leg.from.coord],
        completedLegs: tracks.sublist(0, legIdx),
      );
    }

    final segScaled = localT * (pts.length - 1);
    final segIdx = segScaled.floor().clamp(0, pts.length - 2);
    final segT = segScaled - segIdx;
    final a = pts[segIdx];
    final b = pts[segIdx + 1];
    final head = LatLng(
      a.latitude + (b.latitude - a.latitude) * segT,
      a.longitude + (b.longitude - a.longitude) * segT,
    );
    final trail = <LatLng>[...pts.sublist(0, segIdx + 1), head];
    final dx = b.longitude - a.longitude;
    final dy = b.latitude - a.latitude;
    // Flutter Icon(Icons.flight_rounded) 默认朝上 (+Y / 北)，atan2(dx, dy) 得到顺时针偏北角
    final bearing = math.atan2(dx, dy);

    return PlaybackFrame(
      activeLegIndex: legIdx,
      activeDayIndex: leg.dayIndex,
      headPosition: head,
      bearingRad: bearing,
      vehicle: leg.vehicle,
      activeTrail: trail,
      completedLegs: tracks.sublist(0, legIdx),
    );
  }
}
