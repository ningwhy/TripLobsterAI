import 'dart:math' as math;

import '../models/photo_entry.dart';
import '../models/trip_models.dart';
import '../models/trip_photo.dart';
import 'element_timeline_engine.dart';
import 'itinerary_checker.dart';

/// 按行程元素（点或线）聚合的相册分组桶
class LocationPhotoBucket {
  final String? locationId;
  final String? transportId;
  final bool isLineElement;
  final String title;
  final String subtitle;
  final int? dayNumber;
  final LocationType? type;
  final List<TripPhoto> photos;

  const LocationPhotoBucket({
    required this.locationId,
    this.transportId,
    this.isLineElement = false,
    required this.title,
    required this.subtitle,
    this.dayNumber,
    this.type,
    required this.photos,
  });

  bool get isUnassigned => locationId == null && (transportId == null || transportId!.isEmpty);
}

/// 按人物（同行成员）聚合的相册分组桶
class PersonPhotoBucket {
  final String? memberId;
  final String memberName;
  final bool isAdmin;
  final List<TripPhoto> photos;
  final int taggedCount;
  final int shotCount;

  const PersonPhotoBucket({
    required this.memberId,
    required this.memberName,
    this.isAdmin = false,
    required this.photos,
    this.taggedCount = 0,
    this.shotCount = 0,
  });

  bool get isUntagged => memberId == null;
}

/// 照片 → 行程「地点 × 人物」纯函数时空匹配与聚合引擎
///
/// 铁律：
/// 1. 只处理真实拍摄时间落在行程日期范围内的照片；
/// 2. 匹配优先级：用户已手动归类 (`manual`) > 当日站点 GPS 距离命中 (`≤1.8km`) > 全程站点强 GPS 命中 (`≤0.8km`) > 当日可靠时刻窗命中 (`[arrival-20m, leave+25m]`) > 诚实归为当日随拍 (`dayOnly`)；
/// 3. 绝不凭空编造 GPS、拍摄时间或假人物标签。
class PhotoMatcher {
  PhotoMatcher._();

  /// 当日站点 GPS 吸附半径（公里）
  static const double kSameDayGpsRadiusKm = 1.8;

  /// 跨日/无时刻时强 GPS 吸附半径（公里）
  static const double kStrongGpsRadiusKm = 0.8;

  /// 时刻窗前缓冲（分钟）
  static const int kTimeLeadMinutes = 20;

  /// 时刻窗后缓冲（分钟）
  static const int kTimeTrailMinutes = 25;

  /// Haversine 球面距离（公里）
  static double haversineKm(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const double r = 6371.0;
    final double dLat = _deg2rad(lat2 - lat1);
    final double dLon = _deg2rad(lon2 - lon1);
    final double a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_deg2rad(lat1)) *
            math.cos(_deg2rad(lat2)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return 2 * r * math.asin(math.sqrt(a));
  }

  static double _deg2rad(double deg) => deg * math.pi / 180.0;

  static DateTime _dayOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  /// 生成稳定的跨设备照片主键：`{uploaderKey}:{assetId}`
  static String photoIdFor({required String assetId, String? uploaderMemberId}) {
    final prefix = (uploaderMemberId != null && uploaderMemberId.isNotEmpty)
        ? uploaderMemberId
        : 'local';
    return '$prefix:$assetId';
  }

  /// 将设备相册中的真实 [PhotoEntry] 匹配到指定 [Trip] 的天与地点
  static List<TripPhoto> matchEntriesToTrip({
    required Trip trip,
    required List<PhotoEntry> entries,
    Member? uploader,
    Map<String, TripPhoto> existingByPhotoId = const <String, TripPhoto>{},
    int? nowEpochMs,
  }) {
    if (trip.days.isEmpty || entries.isEmpty) return const <TripPhoto>[];

    final ts = nowEpochMs ?? DateTime.now().millisecondsSinceEpoch;
    final dayByDate = <DateTime, TripDay>{};
    final timelinesByDayNumber = <int, DayElementTimeline>{};
    final slotsByDayNumber = <int, List<ItinerarySlot>>{};

    for (final day in trip.days) {
      final key = _dayOnly(day.date);
      dayByDate[key] = day;
      timelinesByDayNumber[day.dayNumber] = ElementTimelineEngine.buildDayTimeline(day);
      slotsByDayNumber[day.dayNumber] = checkItineraryDay(day).slots;
    }

    final sortedDates = dayByDate.keys.toList()..sort();
    final minDate = sortedDates.first;
    final maxDate = sortedDates.last;

    final out = <TripPhoto>[];
    final seenIds = <String>{};

    for (final entry in entries) {
      final pid = photoIdFor(
        assetId: entry.assetId,
        uploaderMemberId: uploader?.id,
      );
      if (!seenIds.add(pid)) continue;

      final existing = existingByPhotoId[pid];
      if (existing != null && existing.deleted) continue;

      final entryDay = _dayOnly(entry.createdAt);
      // 只吸纳拍摄日期落在行程起止日期内的照片
      if (entryDay.isBefore(minDate) || entryDay.isAfter(maxDate)) {
        continue;
      }

      // 若用户此前已手动指定归属地点/线且该元素仍在行程中，尊重用户决策
      if (existing != null &&
          existing.matchSource == PhotoMatchSource.manual &&
          ((existing.locationId == null && existing.transportId == null) ||
              (existing.locationId != null &&
                  trip.allLocations.any((l) => l.id == existing.locationId)) ||
              (existing.transportId != null &&
                  trip.allLocations.any((l) => l.transport?.id == existing.transportId)))) {
        out.add(
          existing.copyWith(
            localAssetId: entry.assetId,
            uploaderMemberId: existing.uploaderMemberId ?? uploader?.id,
            uploaderName: existing.uploaderName ?? uploader?.name,
          ),
        );
        continue;
      }

      final matchedDay = dayByDate[entryDay];
      final dayNumber = matchedDay?.dayNumber;
      Location? matchedLoc;
      Transport? matchedLine;
      String? matchedLineLabel;
      String matchSource = PhotoMatchSource.dayOnly;

      // 优先级 1：当日站点 GPS 最近邻匹配（≤ 1.8km）
      if (entry.hasLocation && matchedDay != null) {
        var bestKm = double.infinity;
        for (final loc in matchedDay.locations) {
          if (loc.latitude == null || loc.longitude == null) continue;
          final d = haversineKm(
            entry.latitude!,
            entry.longitude!,
            loc.latitude!,
            loc.longitude!,
          );
          if (d <= kSameDayGpsRadiusKm && d < bestKm) {
            bestKm = d;
            matchedLoc = loc;
          }
        }
        if (matchedLoc != null) {
          matchSource = PhotoMatchSource.gps;
        }
      }

      // 优先级 2：全行程站点强 GPS 命中（≤ 0.8km，应对跨午夜或日期临界拍摄）
      if (matchedLoc == null && entry.hasLocation) {
        var bestKm = double.infinity;
        for (final day in trip.days) {
          for (final loc in day.locations) {
            if (loc.latitude == null || loc.longitude == null) continue;
            final d = haversineKm(
              entry.latitude!,
              entry.longitude!,
              loc.latitude!,
              loc.longitude!,
            );
            if (d <= kStrongGpsRadiusKm && d < bestKm) {
              bestKm = d;
              matchedLoc = loc;
            }
          }
        }
        if (matchedLoc != null) {
          matchSource = PhotoMatchSource.gps;
        }
      }

      // 优先级 3：双轨元素时刻窗匹配（优先真实时间窗 [actual]，无真实值回退预计时间窗 [planned]）
      if (matchedLoc == null && dayNumber != null) {
        final timeline = timelinesByDayNumber[dayNumber];
        final shotMin = entry.createdAt.hour * 60 + entry.createdAt.minute;

        // 3a. 先检查是否严格落在某条长程/在途「线元素」内部（如飞机云海、轮渡江景、自驾沿途）
        if (timeline != null) {
          for (var ei = 0; ei < timeline.elements.length; ei++) {
            final el = timeline.elements[ei];
            if (!el.isLine || el.transport == null) continue;
            final start = el.matchWindowStart;
            final end = el.matchWindowEnd;
            if (start == null || end == null) continue;
            final dur = end - start;
            if (dur < 12) continue;
            // 若两端点已有真实停留时间窗且照片落入其中，优先归点
            final prevEl = ei > 0 ? timeline.elements[ei - 1] : null;
            final nextEl = ei + 1 < timeline.elements.length ? timeline.elements[ei + 1] : null;
            final inPrevActual = prevEl != null &&
                prevEl.usesActualWindow &&
                shotMin >= prevEl.actualArrive! &&
                shotMin <= prevEl.actualLeave!;
            final inNextActual = nextEl != null &&
                nextEl.usesActualWindow &&
                shotMin >= nextEl.actualArrive! &&
                shotMin <= nextEl.actualLeave!;
            if (!inPrevActual && !inNextActual && shotMin > start + 2 && shotMin < end - 2) {
              matchedLine = el.transport;
              matchedLineLabel = el.label;
              matchSource = PhotoMatchSource.timeWindow;
              break;
            }
          }
        }

        // 3b. 再匹配「点元素」时间窗（有真实时间窗用更紧的 ±10m，预计时间窗用 [-20m, +25m]）
        if (matchedLine == null) {
          var bestGap = 999999;
          if (timeline != null) {
            for (final el in timeline.elements) {
              if (!el.isPoint) continue;
              final arr = el.matchWindowStart;
              final lv = el.matchWindowEnd;
              if (arr == null || lv == null) continue;
              final lead = el.usesActualWindow ? 10 : kTimeLeadMinutes;
              final trail = el.usesActualWindow ? 10 : kTimeTrailMinutes;
              if (shotMin >= arr - lead && shotMin <= lv + trail) {
                final mid = (arr + lv) ~/ 2;
                var gap = (shotMin - mid).abs();
                if (el.location.type == LocationType.transport) gap += 15;
                if (el.usesActualWindow) gap -= 5;
                if (gap < bestGap) {
                  bestGap = gap;
                  matchedLoc = el.location;
                }
              }
            }
          }
          // 兼容回退：若 timeline 无锚点则检查 checker slots
          if (matchedLoc == null) {
            final slots = slotsByDayNumber[dayNumber] ?? const <ItinerarySlot>[];
            for (final slot in slots) {
              final arr = slot.arrival;
              final lv = slot.leave;
              if (arr == null || lv == null) continue;
              if (shotMin >= arr - kTimeLeadMinutes && shotMin <= lv + kTimeTrailMinutes) {
                final mid = (arr + lv) ~/ 2;
                var gap = (shotMin - mid).abs();
                if (slot.location.type == LocationType.transport) gap += 15;
                if (gap < bestGap) {
                  bestGap = gap;
                  matchedLoc = slot.location;
                }
              }
            }
          }
          if (matchedLoc != null) {
            matchSource = PhotoMatchSource.timeWindow;
          }
        }
      }

      // 默认把拍摄者加入人物列表（若已有人工编辑的 peopleMemberIds 则保留已有）
      final defaultPeople = existing != null
          ? existing.peopleMemberIds
          : (uploader != null ? <String>[uploader.id] : const <String>[]);

      out.add(
        TripPhoto(
          photoId: pid,
          tripId: trip.id,
          localAssetId: entry.assetId,
          uploaderMemberId: existing?.uploaderMemberId ?? uploader?.id,
          uploaderName: existing?.uploaderName ?? uploader?.name,
          takenAt: entry.createdAt,
          latitude: entry.latitude,
          longitude: entry.longitude,
          width: entry.width,
          height: entry.height,
          dayNumber: dayNumber,
          locationId: matchedLoc?.id,
          locationName: matchedLoc?.name ?? matchedLineLabel,
          transportId: matchedLine?.id,
          elementKind: matchedLine != null
              ? 'line'
              : (matchedLoc != null ? 'point' : null),
          matchSource: matchSource,
          peopleMemberIds: defaultPeople,
          caption: existing?.caption ?? '',
          thumbBase64: existing?.thumbBase64,
          updatedAt: existing?.updatedAt != null && existing!.updatedAt > 0
              ? existing.updatedAt
              : ts,
        ),
      );
    }

    out.sort((a, b) => a.takenAt.compareTo(b.takenAt));
    return out;
  }

  /// 按行程元素顺序（点 + 线交替）聚合照片（含末尾「当日随拍 / 未归类地点」桶）
  static List<LocationPhotoBucket> groupByLocation(
    Trip trip,
    List<TripPhoto> photos,
  ) {
    final active = photos.where((p) => !p.deleted).toList()
      ..sort((a, b) => a.takenAt.compareTo(b.takenAt));

    final byLocId = <String, List<TripPhoto>>{};
    final byTransportId = <String, List<TripPhoto>>{};
    final unassigned = <TripPhoto>[];
    final validLocIds = trip.allLocations.map((l) => l.id).toSet();
    final validTransportIds = trip.allLocations
        .map((l) => l.transport?.id)
        .whereType<String>()
        .toSet();

    for (final p in active) {
      if (p.transportId != null && validTransportIds.contains(p.transportId)) {
        byTransportId.putIfAbsent(p.transportId!, () => <TripPhoto>[]).add(p);
      } else if (p.locationId != null && validLocIds.contains(p.locationId)) {
        byLocId.putIfAbsent(p.locationId!, () => <TripPhoto>[]).add(p);
      } else {
        unassigned.add(p);
      }
    }

    final buckets = <LocationPhotoBucket>[];
    for (final day in trip.days) {
      for (final loc in day.locations) {
        final edge = loc.transport;
        if (edge != null) {
          final lineList = byTransportId[edge.id];
          if (lineList != null && lineList.isNotEmpty) {
            buckets.add(
              LocationPhotoBucket(
                locationId: null,
                transportId: edge.id,
                isLineElement: true,
                title: '${edge.displayName} → ${loc.name}',
                subtitle: '第${day.dayNumber}天 · 在途沿线照片',
                dayNumber: day.dayNumber,
                type: LocationType.transport,
                photos: List<TripPhoto>.unmodifiable(lineList),
              ),
            );
          }
        }
        final list = byLocId[loc.id];
        if (list == null || list.isEmpty) continue;
        buckets.add(
          LocationPhotoBucket(
            locationId: loc.id,
            title: loc.name,
            subtitle: '第${day.dayNumber}天${loc.city != null && loc.city!.isNotEmpty ? ' · ${loc.city}' : ''}',
            dayNumber: day.dayNumber,
            type: loc.type,
            photos: List<TripPhoto>.unmodifiable(list),
          ),
        );
      }
    }

    if (unassigned.isNotEmpty) {
      buckets.add(
        LocationPhotoBucket(
          locationId: null,
          title: '旅途随拍（未归入具体站点）',
          subtitle: '可点击任意照片手动指定所属地点',
          photos: List<TripPhoto>.unmodifiable(unassigned),
        ),
      );
    }
    return buckets;
  }

  /// 按同行成员（出镜人物 / 拍摄者）聚合照片
  static List<PersonPhotoBucket> groupByPerson(
    Trip trip,
    List<TripPhoto> photos, {
    bool includeUploader = true,
  }) {
    final active = photos.where((p) => !p.deleted).toList()
      ..sort((a, b) => a.takenAt.compareTo(b.takenAt));

    final buckets = <PersonPhotoBucket>[];
    final validMemberIds = trip.members.map((m) => m.id).toSet();

    for (final member in trip.members) {
      final matched = <TripPhoto>[];
      var tagged = 0;
      var shot = 0;
      for (final p in active) {
        final isTagged = p.peopleMemberIds.contains(member.id);
        final isShot = p.uploaderMemberId == member.id;
        if (isTagged) tagged++;
        if (isShot) shot++;
        if (isTagged || (includeUploader && isShot)) {
          matched.add(p);
        }
      }
      buckets.add(
        PersonPhotoBucket(
          memberId: member.id,
          memberName: member.name,
          isAdmin: member.isAdmin,
          photos: List<TripPhoto>.unmodifiable(matched),
          taggedCount: tagged,
          shotCount: shot,
        ),
      );
    }

    final untagged = active.where((p) {
      final hasValidTagged = p.peopleMemberIds.any(validMemberIds.contains);
      final hasValidUploader =
          includeUploader && p.uploaderMemberId != null && validMemberIds.contains(p.uploaderMemberId);
      return !hasValidTagged && !hasValidUploader;
    }).toList();

    if (untagged.isNotEmpty) {
      buckets.add(
        PersonPhotoBucket(
          memberId: null,
          memberName: '未关联成员',
          photos: List<TripPhoto>.unmodifiable(untagged),
        ),
      );
    }
    return buckets;
  }

  /// 将有效照片 ID 同步回写至 `Location.photoIds`、`Transport.photoIds` 与 `Member.photoIds`，
  /// 保证时间线点/线卡片与成员管理页展示的照片计数 100% 源自真实关联记录。
  static void syncPhotoIdsIntoTrip(Trip trip, List<TripPhoto> photos) {
    final active = photos.where((p) => !p.deleted).toList();
    final byLoc = <String, List<String>>{};
    final byTransport = <String, List<String>>{};
    final byMember = <String, Set<String>>{};

    for (final p in active) {
      if (p.transportId != null && p.transportId!.isNotEmpty) {
        byTransport.putIfAbsent(p.transportId!, () => <String>[]).add(p.photoId);
      } else if (p.locationId != null && p.locationId!.isNotEmpty) {
        byLoc.putIfAbsent(p.locationId!, () => <String>[]).add(p.photoId);
      }
      if (p.uploaderMemberId != null && p.uploaderMemberId!.isNotEmpty) {
        byMember.putIfAbsent(p.uploaderMemberId!, () => <String>{}).add(p.photoId);
      }
      for (final mid in p.peopleMemberIds) {
        if (mid.isNotEmpty) {
          byMember.putIfAbsent(mid, () => <String>{}).add(p.photoId);
        }
      }
    }

    for (final day in trip.days) {
      for (final loc in day.locations) {
        loc.photoIds = byLoc[loc.id] ?? const <String>[];
        if (loc.transport != null) {
          loc.transport!.photoIds = byTransport[loc.transport!.id] ?? const <String>[];
        }
      }
    }
    for (final m in trip.members) {
      m.photoIds = (byMember[m.id]?.toList() ?? const <String>[]);
    }
  }
}
