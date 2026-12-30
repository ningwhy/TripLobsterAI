import 'dart:math' as math;

import '../models/trip_models.dart';
import '../models/trip_photo.dart';
import 'itinerary_checker.dart';

/// 行程元素类型：点（Location）与线（Transport）统一抽象
enum TimelineElementKind { point, line }

/// 单个行程元素（点或线）的双轨三时刻视图（纯派生，不落库）
class TimelineElementView {
  final int index;
  final TimelineElementKind kind;
  final String id;
  final Location location;
  final Transport? transport;
  final String label;

  // 预计轨（基线计划，行中不覆盖）
  final int? plannedArrive;
  final int? plannedStay;
  final int? plannedLeave;

  // 真实轨（位置感知 / 手动打卡 / 照片反推）
  final int? actualArrive;
  final int? actualStay;
  final int? actualLeave;
  final String? actualSource;

  // 动态生效轨（保留预计轨不变的同时，从最新真实节点往后顺推）
  final int? effectiveArrive;
  final int? effectiveStay;
  final int? effectiveLeave;
  final int? delayMinutes;
  final bool isFixedAnchor;

  const TimelineElementView({
    required this.index,
    required this.kind,
    required this.id,
    required this.location,
    required this.transport,
    required this.label,
    this.plannedArrive,
    this.plannedStay,
    this.plannedLeave,
    this.actualArrive,
    this.actualStay,
    this.actualLeave,
    this.actualSource,
    this.effectiveArrive,
    this.effectiveStay,
    this.effectiveLeave,
    this.delayMinutes,
    this.isFixedAnchor = false,
  });

  bool get isPoint => kind == TimelineElementKind.point;
  bool get isLine => kind == TimelineElementKind.line;

  bool get hasActual =>
      actualArrive != null || actualLeave != null || actualStay != null;

  bool get isCompleted {
    if (isPoint && location.isBoundaryMirror) {
      return actualArrive != null || actualLeave != null;
    }
    return actualArrive != null && actualLeave != null;
  }

  /// 匹配照片或展示时优先使用真实时间窗，未记录则回退预计时间窗
  int? get matchWindowStart => actualArrive ?? plannedArrive;
  int? get matchWindowEnd => actualLeave ?? plannedLeave;
  bool get usesActualWindow => actualArrive != null && actualLeave != null;
}

/// 行中动态顺推预警级别
enum LiveDelaySeverity { warning, critical }

/// 行中延误撞上刚性航班/高铁或打烊时间的预警
class LiveDelayAlert {
  final LiveDelaySeverity severity;
  final String elementId;
  final TimelineElementKind kind;
  final String title;
  final String message;
  final int? delayMinutes;

  const LiveDelayAlert({
    required this.severity,
    required this.elementId,
    required this.kind,
    required this.title,
    required this.message,
    this.delayMinutes,
  });
}

/// 单日统一元素双轨时间轴视图
class DayElementTimeline {
  final int dayNumber;
  final List<TimelineElementView> elements;
  final List<LiveDelayAlert> alerts;
  final int? currentDelayMinutes;
  final int completedCount;
  final int gpsCount;
  final int manualCount;
  final int photoCount;

  const DayElementTimeline({
    required this.dayNumber,
    required this.elements,
    required this.alerts,
    this.currentDelayMinutes,
    required this.completedCount,
    required this.gpsCount,
    required this.manualCount,
    required this.photoCount,
  });

  TimelineElementView? pointViewFor(String locationId) {
    for (final e in elements) {
      if (e.isPoint && e.id == locationId) return e;
    }
    return null;
  }

  TimelineElementView? lineViewFor(String transportId) {
    for (final e in elements) {
      if (e.isLine && e.id == transportId) return e;
    }
    return null;
  }

  int get totalPlannedDuration {
    var sum = 0;
    for (final e in elements) {
      sum += e.plannedStay ?? 0;
    }
    return sum;
  }

  int get totalActualDuration {
    var sum = 0;
    for (final e in elements) {
      sum += e.actualStay ?? 0;
    }
    return sum;
  }

  bool get hasAnyActual => elements.any((e) => e.hasActual);
}

/// GPS 采样应用结果
class GpsApplyOutcome {
  final bool changed;
  final String? triggeredAction; // 'arrive' | 'leave' | 'arrive+leave'
  final String? locationId;
  final String? locationName;
  final String? nearestLocationName;
  final double? nearestDistanceMeters;
  final String message;

  const GpsApplyOutcome({
    required this.changed,
    this.triggeredAction,
    this.locationId,
    this.locationName,
    this.nearestLocationName,
    this.nearestDistanceMeters,
    required this.message,
  });
}

/// 照片 EXIF 自动反推结果
class PhotoBackfillOutcome {
  final int updatedPoints;
  final int updatedLines;
  final List<String> updatedLocationNames;

  const PhotoBackfillOutcome({
    required this.updatedPoints,
    required this.updatedLines,
    required this.updatedLocationNames,
  });

  bool get hasUpdates => updatedPoints > 0 || updatedLines > 0;
}

/// 统一「点 + 线」元素双轨三时刻核心算法引擎（纯函数 / 零 BuildContext）
///
/// 领域公理：
/// 1. 行程每一天展开为严格交替的元素序列：E_0(点) -> E_1(线) -> E_2(点) -> ... -> E_{2n}(点)
/// 2. 每个元素拥有 3 个时间值（到达/开始 arrive、停留/耗时 stay、离开/结束 leave）× 2 条轨道（预计 planned / 真实 actual）
/// 3. 零缝隙咬合：arrive(E_{k+1}) == leave(E_k)，leave(E_k) == arrive(E_k) + stay(E_k)
/// 4. 行中真实轨绝不覆盖预计轨基线；下游未完成元素基于最新真实节点顺推动态生效轨（effective）并对固定班次/打烊做实时预警
/// 5. 真实时间来源优先级：手动微调(3) >= 位置感知 GPS(2) > 照片 EXIF 反推(1)
class ElementTimelineEngine {
  ElementTimelineEngine._();

  static const double kHubEnterMeters = 650.0;
  static const double kHubLeaveMeters = 950.0;
  static const double kPlaceEnterMeters = 260.0;
  static const double kPlaceLeaveMeters = 400.0;

  static final RegExp _largeVenueRe = RegExp(r'迪士尼|度假区|环球影城|机场|高铁|火车站|主题乐园');

  /// 将分钟数格式化为存储用 `HH:mm`（mod 1440）
  static String formatHHmm(int minutes) {
    final norm = ((minutes % kMinutesPerDay) + kMinutesPerDay) % kMinutesPerDay;
    final h = (norm ~/ 60).toString().padLeft(2, '0');
    final m = (norm % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }

  /// 将 `DateTime` 转为当天 `HH:mm`
  static String formatDateTimeHHmm(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  /// 展示用时刻（跨午夜显示「次日 HH:mm」）
  static String formatDisplay(int? minutes) =>
      minutes == null ? '' : formatClockMinutes(minutes);

  /// 相对参考时刻单调展开跨午夜分钟数（允许早到最多 3 小时不误判为次日）
  static int? _unwrapMin(int? rawMin, int? refMin) {
    if (rawMin == null) return null;
    if (refMin == null) return rawMin;
    var val = rawMin;
    while (val < refMin - 180) {
      val += kMinutesPerDay;
    }
    return val;
  }

  /// 计算某站点进入/离开的动态地理围栏半径（米）
  static ({double enterMeters, double leaveMeters}) geofenceRadiusFor(Location loc) {
    final isLarge = loc.hubKind == 'airport' ||
        loc.hubKind == 'station' ||
        loc.hubKind == 'port' ||
        _largeVenueRe.hasMatch(loc.name);
    return isLarge
        ? (enterMeters: kHubEnterMeters, leaveMeters: kHubLeaveMeters)
        : (enterMeters: kPlaceEnterMeters, leaveMeters: kPlaceLeaveMeters);
  }

  /// 球面距离（米）
  static double distanceMeters(double lat1, double lon1, double lat2, double lon2) {
    const r = 6371000.0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLon = (lon2 - lon1) * math.pi / 180.0;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180.0) *
            math.cos(lat2 * math.pi / 180.0) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return 2 * r * math.asin(math.sqrt(a));
  }

  /// 构建单日统一元素双轨时间轴视图（预计 / 真实 / 动态生效预测 + 风险预警）
  static DayElementTimeline buildDayTimeline(TripDay day) {
    final locs = day.locations;
    if (locs.isEmpty) {
      return DayElementTimeline(
        dayNumber: day.dayNumber,
        elements: const [],
        alerts: const [],
        completedCount: 0,
        gpsCount: 0,
        manualCount: 0,
        photoCount: 0,
      );
    }

    // 1. 收集原始交替元素描述符（点 / 线）
    final raw = <({
      TimelineElementKind kind,
      String id,
      Location loc,
      Transport? transport,
      String label,
      int? rawPArr,
      int? rawPStay,
      int? rawPLv,
      int? rawAArr,
      int? rawAStay,
      int? rawALv,
      String? aSrc,
      bool isFixed,
    })>[];

    for (var i = 0; i < locs.length; i++) {
      final loc = locs[i];
      if (loc.transport != null) {
        final t = loc.transport!;
        raw.add((
          kind: TimelineElementKind.line,
          id: t.id,
          loc: loc,
          transport: t,
          label: '${t.displayName} → ${loc.name}',
          rawPArr: parseClockMinutes(t.departureTime),
          rawPStay: t.durationMinutes ?? loc.transportMinutes,
          rawPLv: parseClockMinutes(t.arrivalTime),
          rawAArr: parseClockMinutes(t.actualDepartureTime),
          rawAStay: t.actualDurationMinutes,
          rawALv: parseClockMinutes(t.actualArrivalTime),
          aSrc: t.actualTimeSource,
          isFixed: t.isScheduled,
        ));
      }
      raw.add((
        kind: TimelineElementKind.point,
        id: loc.id,
        loc: loc,
        transport: null,
        label: loc.name,
        rawPArr: parseClockMinutes(loc.arrivalTime),
        rawPStay: loc.stayMinutes,
        rawPLv: parseClockMinutes(loc.leaveTime),
        rawAArr: parseClockMinutes(loc.actualArrivalTime),
        rawAStay: loc.actualStayMinutes,
        rawALv: parseClockMinutes(loc.actualLeaveTime),
        aSrc: loc.actualTimeSource,
        isFixed: false,
      ));
    }

    // 2. 推导预计轨（planned）
    final pArr = List<int?>.filled(raw.length, null);
    final pStay = List<int?>.filled(raw.length, null);
    final pLv = List<int?>.filled(raw.length, null);

    int? pCursor;
    for (var i = 0; i < raw.length; i++) {
      final r = raw[i];
      final arr = r.rawPArr != null
          ? _unwrapMin(r.rawPArr, pCursor)
          : pCursor;
      final stay = r.rawPStay;
      int? lv;
      if (arr != null && stay != null) {
        lv = arr + stay;
      } else if (r.rawPLv != null) {
        lv = _unwrapMin(r.rawPLv, arr ?? pCursor);
      }
      pArr[i] = arr;
      pStay[i] = stay ?? (arr != null && lv != null ? math.max(0, lv - arr) : null);
      pLv[i] = lv;
      if (lv != null) {
        pCursor = lv;
      } else if (arr != null) {
        pCursor = arr;
      }
    }

    // 3. 推导真实轨（actual）—— 绝不编造未发生的真实时间
    final aArr = List<int?>.filled(raw.length, null);
    final aStay = List<int?>.filled(raw.length, null);
    final aLv = List<int?>.filled(raw.length, null);

    int? aRef = pArr.firstWhere((e) => e != null, orElse: () => null);
    for (var i = 0; i < raw.length; i++) {
      final r = raw[i];
      final ref = aRef ?? pArr[i];
      final arr = _unwrapMin(r.rawAArr, ref);
      final lv = _unwrapMin(r.rawALv, arr ?? ref);
      int? stay = r.rawAStay;
      if (stay == null && arr != null && lv != null) {
        stay = math.max(0, lv - arr);
      }
      aArr[i] = arr;
      aStay[i] = stay;
      aLv[i] = (lv == null && arr != null && stay != null) ? (arr + stay) : lv;
      if (aLv[i] != null) {
        aRef = aLv[i];
      } else if (aArr[i] != null) {
        aRef = aArr[i];
      }
    }

    // 4. 推导动态生效轨（effective）—— 以真实已记录节点为锚往后顺推，严守刚性班次蓄水池与打烊预警
    final eArr = List<int?>.filled(raw.length, null);
    final eStay = List<int?>.filled(raw.length, null);
    final eLv = List<int?>.filled(raw.length, null);
    final delays = List<int?>.filled(raw.length, null);
    final alerts = <LiveDelayAlert>[];

    int? cursor = pArr.first;
    int? latestDelay;

    for (var i = 0; i < raw.length; i++) {
      final r = raw[i];
      final isMirrorZero = r.kind == TimelineElementKind.point && r.loc.isBoundaryMirror;

      if (aLv[i] != null || (isMirrorZero && aArr[i] != null)) {
        final effA = aArr[i] ?? pArr[i];
        final effL = aLv[i] ?? effA;
        eArr[i] = effA;
        eLv[i] = effL;
        eStay[i] = aStay[i] ?? (effA != null && effL != null ? math.max(0, effL - effA) : pStay[i]);
        cursor = effL ?? effA;
        if (effL != null && pLv[i] != null) {
          delays[i] = effL - pLv[i]!;
          latestDelay = delays[i];
        } else if (effA != null && pArr[i] != null) {
          delays[i] = effA - pArr[i]!;
          latestDelay = delays[i];
        }
        continue;
      }

      if (aArr[i] != null) {
        final effA = aArr[i]!;
        final baseStay = pStay[i] ?? 0;
        var effL = effA + baseStay;
        var effS = baseStay;
        // 若下一元素是固定班次线，当前交通枢纽充当弹性蓄水池
        if (i + 1 < raw.length && raw[i + 1].isFixed && pArr[i + 1] != null) {
          final fixedDep = pArr[i + 1]!;
          final slack = fixedDep - effA;
          final minCheckIn = raw[i + 1].transport?.type == TransportType.flight ? 45 : 20;
          if (slack < minCheckIn) {
            alerts.add(LiveDelayAlert(
              severity: LiveDelaySeverity.critical,
              elementId: raw[i + 1].id,
              kind: TimelineElementKind.line,
              title: '赶不上固定班次风险',
              message:
                  '${formatDisplay(effA)} 到达「${r.loc.name}」，距 ${formatDisplay(fixedDep)} 发车仅剩 ${math.max(0, slack)} 分钟（建议预留 $minCheckIn 分钟）',
              delayMinutes: minCheckIn - slack,
            ));
          }
          effS = math.max(0, slack);
          effL = math.max(effA, fixedDep);
        }
        eArr[i] = effA;
        eStay[i] = effS;
        eLv[i] = effL;
        cursor = effL;
        if (pArr[i] != null) {
          delays[i] = effA - pArr[i]!;
          latestDelay = delays[i];
        }
        continue;
      }

      // 未来未发生元素：固定班次不可漂移
      if (r.isFixed && pArr[i] != null) {
        final fixedDep = pArr[i]!;
        final dur = pStay[i] ?? 0;
        eArr[i] = fixedDep;
        eStay[i] = dur;
        eLv[i] = fixedDep + dur;
        delays[i] = 0;
        cursor = fixedDep + dur;
        continue;
      }

      final effA = cursor ?? pArr[i];
      var effS = pStay[i] ?? 0;
      var effL = effA != null ? effA + effS : pLv[i];

      // 下游若是固定班次线，且当前是枢纽点，自动吸收早到/压缩晚到
      if (effA != null && i + 1 < raw.length && raw[i + 1].isFixed && pArr[i + 1] != null) {
        final fixedDep = pArr[i + 1]!;
        final slack = fixedDep - effA;
        final minCheckIn = raw[i + 1].transport?.type == TransportType.flight ? 45 : 20;
        if (slack < minCheckIn) {
          alerts.add(LiveDelayAlert(
            severity: LiveDelaySeverity.critical,
            elementId: raw[i + 1].id,
            kind: TimelineElementKind.line,
            title: '可能错过固定班次',
            message:
                '按当前进度预计 ${formatDisplay(effA)} 到达「${r.loc.name}」，距 ${formatDisplay(fixedDep)} 发车仅剩 ${math.max(0, slack)} 分钟',
            delayMinutes: minCheckIn - slack,
          ));
        }
        effS = math.max(0, slack);
        effL = math.max(effA, fixedDep);
      }

      eArr[i] = effA;
      eStay[i] = effS;
      eLv[i] = effL;
      cursor = effL ?? effA;

      if (effA != null && pArr[i] != null) {
        final d = effA - pArr[i]!;
        delays[i] = d;
        // 仅在产生实质延误（>0）时做下游打烊预警
        if (d > 0 && r.kind == TimelineElementKind.point && !isMirrorZero && r.loc.closedOnDate != true) {
          final lastEntry = parseClockMinutes(r.loc.lastEntryTime);
          final close = parseClockMinutes(r.loc.closeTime);
          final cutoff = lastEntry ?? close;
          if (cutoff != null) {
            final unwrappedCutoff = _unwrapMin(cutoff, pArr[i]);
            if (unwrappedCutoff != null && effA > unwrappedCutoff) {
              alerts.add(LiveDelayAlert(
                severity: LiveDelaySeverity.warning,
                elementId: r.id,
                kind: TimelineElementKind.point,
                title: '延误可能导致无法入园',
                message:
                    '当前晚点 $d 分钟，预计 ${formatDisplay(effA)} 到达「${r.loc.name}」（晚于 ${formatDisplay(unwrappedCutoff)} ${lastEntry != null ? '停止入场' : '打烊'}），建议压缩前站或改打车',
                delayMinutes: d,
              ));
            }
          }
        }
      }
    }

    // 5. 装配最终视图与统计
    final elements = <TimelineElementView>[];
    var completed = 0;
    var gpsCount = 0;
    var manualCount = 0;
    var photoCount = 0;

    for (var i = 0; i < raw.length; i++) {
      final r = raw[i];
      final v = TimelineElementView(
        index: i,
        kind: r.kind,
        id: r.id,
        location: r.loc,
        transport: r.transport,
        label: r.label,
        plannedArrive: pArr[i],
        plannedStay: pStay[i],
        plannedLeave: pLv[i],
        actualArrive: aArr[i],
        actualStay: aStay[i],
        actualLeave: aLv[i],
        actualSource: r.aSrc,
        effectiveArrive: eArr[i],
        effectiveStay: eStay[i],
        effectiveLeave: eLv[i],
        delayMinutes: delays[i],
        isFixedAnchor: r.isFixed,
      );
      elements.add(v);
      if (v.isCompleted) completed++;
      switch (r.aSrc) {
        case ActualTimeSource.gps:
          gpsCount++;
          break;
        case ActualTimeSource.manual:
          manualCount++;
          break;
        case ActualTimeSource.photo:
          photoCount++;
          break;
      }
    }

    return DayElementTimeline(
      dayNumber: day.dayNumber,
      elements: List.unmodifiable(elements),
      alerts: List.unmodifiable(alerts),
      currentDelayMinutes: latestDelay,
      completedCount: completed,
      gpsCount: gpsCount,
      manualCount: manualCount,
      photoCount: photoCount,
    );
  }

  static bool _canWriteSource(String? existingSource, String incomingSource, {bool allowForceManual = false}) {
    if (allowForceManual && incomingSource == ActualTimeSource.manual) return true;
    return ActualTimeSource.priorityOf(incomingSource) >= ActualTimeSource.priorityOf(existingSource);
  }

  static int? _diffMinutes(String? startHHmm, String? endHHmm) {
    final s = parseClockMinutes(startHHmm);
    final e = parseClockMinutes(endHHmm);
    if (s == null || e == null) return null;
    final unwrappedEnd = _unwrapMin(e, s) ?? e;
    return math.max(0, unwrappedEnd - s);
  }

  /// 零缝隙记录「点元素」的真实到达时间，并自动联动封口前序「线元素」的离开时间
  static bool recordPointArrival(
    TripDay day,
    String locationId,
    String hhmm, {
    required String source,
  }) {
    final idx = day.locations.indexWhere((l) => l.id == locationId);
    if (idx < 0) return false;
    final loc = day.locations[idx];
    if (loc.actualArrivalTime != null && !_canWriteSource(loc.actualTimeSource, source)) {
      return false;
    }

    loc.actualArrivalTime = hhmm;
    loc.actualTimeSource = source;
    if (loc.isBoundaryMirror && loc.actualLeaveTime == null) {
      loc.actualLeaveTime = hhmm;
      loc.actualStayMinutes = 0;
    } else if (loc.actualLeaveTime != null) {
      loc.actualStayMinutes = _diffMinutes(hhmm, loc.actualLeaveTime);
    }

    // 零缝隙联动：同步封口到达本站的前序「线」
    final edge = loc.transport;
    if (edge != null && (edge.actualArrivalTime == null || _canWriteSource(edge.actualTimeSource, source))) {
      edge.actualArrivalTime = hhmm;
      edge.actualTimeSource = edge.actualTimeSource ?? source;
      if (edge.actualDepartureTime == null && idx > 0) {
        final prev = day.locations[idx - 1];
        if (prev.actualLeaveTime != null) {
          edge.actualDepartureTime = prev.actualLeaveTime;
        }
      }
      if (edge.actualDepartureTime != null) {
        edge.actualDurationMinutes = _diffMinutes(edge.actualDepartureTime, hhmm);
      }
    }
    return true;
  }

  /// 零缝隙记录「点元素」的真实离开时间，并自动开启后序「线元素」的出发时间
  static bool recordPointLeave(
    TripDay day,
    String locationId,
    String hhmm, {
    required String source,
  }) {
    final idx = day.locations.indexWhere((l) => l.id == locationId);
    if (idx < 0) return false;
    final loc = day.locations[idx];
    if (loc.actualLeaveTime != null && !_canWriteSource(loc.actualTimeSource, source)) {
      return false;
    }

    loc.actualLeaveTime = hhmm;
    loc.actualTimeSource = source;
    if (loc.actualArrivalTime != null) {
      loc.actualStayMinutes = _diffMinutes(loc.actualArrivalTime, hhmm);
    } else if (loc.isBoundaryMirror) {
      loc.actualArrivalTime = hhmm;
      loc.actualStayMinutes = 0;
    }

    // 零缝隙联动：同步开启下一段「线」的进入/出发时刻
    if (idx + 1 < day.locations.length) {
      final nextEdge = day.locations[idx + 1].transport;
      if (nextEdge != null && (nextEdge.actualDepartureTime == null || _canWriteSource(nextEdge.actualTimeSource, source))) {
        nextEdge.actualDepartureTime = hhmm;
        nextEdge.actualTimeSource = nextEdge.actualTimeSource ?? source;
        if (nextEdge.actualArrivalTime != null) {
          nextEdge.actualDurationMinutes = _diffMinutes(hhmm, nextEdge.actualArrivalTime);
        }
      }
    }
    return true;
  }

  /// 零缝隙记录「线元素」的真实出发/抵达时间，并双向联动前后相邻点
  static bool recordLineTiming(
    TripDay day,
    String transportId, {
    String? depHHmm,
    String? arrHHmm,
    required String source,
  }) {
    for (var i = 0; i < day.locations.length; i++) {
      final loc = day.locations[i];
      final edge = loc.transport;
      if (edge == null || edge.id != transportId) continue;

      if (depHHmm != null && depHHmm.isNotEmpty) {
        edge.actualDepartureTime = depHHmm;
        edge.actualTimeSource = source;
        if (i > 0) {
          final prev = day.locations[i - 1];
          prev.actualLeaveTime = depHHmm;
          prev.actualTimeSource = prev.actualTimeSource ?? source;
          if (prev.actualArrivalTime != null) {
            prev.actualStayMinutes = _diffMinutes(prev.actualArrivalTime, depHHmm);
          }
        }
      }
      if (arrHHmm != null && arrHHmm.isNotEmpty) {
        edge.actualArrivalTime = arrHHmm;
        edge.actualTimeSource = source;
        loc.actualArrivalTime = arrHHmm;
        loc.actualTimeSource = loc.actualTimeSource ?? source;
        if (loc.actualLeaveTime != null) {
          loc.actualStayMinutes = _diffMinutes(arrHHmm, loc.actualLeaveTime);
        }
      }
      if (edge.actualDepartureTime != null && edge.actualArrivalTime != null) {
        edge.actualDurationMinutes = _diffMinutes(edge.actualDepartureTime, edge.actualArrivalTime);
      }
      return true;
    }
    return false;
  }

  /// 最优通道：基于实时 GPS 坐标运行动态地理围栏状态机，自动写入真实到达/离开时间
  static GpsApplyOutcome applyGpsPosition({
    required TripDay day,
    required double latitude,
    required double longitude,
    required DateTime timestamp,
  }) {
    final locs = day.locations;
    if (locs.isEmpty) {
      return const GpsApplyOutcome(
        changed: false,
        message: '当日暂无站点可进行位置感知',
      );
    }

    Location? nearest;
    double nearestDist = double.infinity;
    final candidates = <({Location loc, int idx, double dist})>[];

    for (var i = 0; i < locs.length; i++) {
      final loc = locs[i];
      if (loc.latitude == null || loc.longitude == null) continue;
      final d = distanceMeters(latitude, longitude, loc.latitude!, loc.longitude!);
      candidates.add((loc: loc, idx: i, dist: d));
      if (d < nearestDist) {
        nearestDist = d;
        nearest = loc;
      }
    }

    if (nearest == null) {
      return const GpsApplyOutcome(
        changed: false,
        message: '当日站点缺少经纬度坐标，请改用手动打卡',
      );
    }

    final hhmm = formatDateTimeHHmm(timestamp);
    var changed = false;
    final actions = <String>[];
    String? hitLocId;
    String? hitLocName;

    // 1. 优先检查是否有正在停留中的站点已被离开（距离 > leaveMeters）
    for (final c in candidates) {
      final fence = geofenceRadiusFor(c.loc);
      final inProgress = c.loc.actualArrivalTime != null &&
          c.loc.actualLeaveTime == null &&
          !c.loc.isBoundaryMirror;
      if (inProgress && c.dist > fence.leaveMeters) {
        if (recordPointLeave(day, c.loc.id, hhmm, source: ActualTimeSource.gps)) {
          changed = true;
          actions.add('leave');
          hitLocId = c.loc.id;
          hitLocName = c.loc.name;
        }
      }
    }

    // 2. 检查是否进入某个站点围栏（距离 <= enterMeters）；若多个重合则取最近且尚未记离开的站
    candidates.sort((a, b) => a.dist.compareTo(b.dist));
    for (final c in candidates) {
      final fence = geofenceRadiusFor(c.loc);
      if (c.dist > fence.enterMeters) break;
      if (c.loc.actualArrivalTime == null) {
        // 如果之前有某站已到达未离开，进入新站视为自动离开前站
        for (var j = 0; j < c.idx; j++) {
          final prev = locs[j];
          if (prev.actualArrivalTime != null && prev.actualLeaveTime == null) {
            if (recordPointLeave(day, prev.id, hhmm, source: ActualTimeSource.gps)) {
              changed = true;
              if (!actions.contains('leave')) actions.add('leave');
            }
          }
        }
        if (recordPointArrival(day, c.loc.id, hhmm, source: ActualTimeSource.gps)) {
          changed = true;
          actions.add('arrive');
          hitLocId = c.loc.id;
          hitLocName = c.loc.name;
          break;
        }
      } else {
        hitLocId ??= c.loc.id;
        hitLocName ??= c.loc.name;
        break;
      }
    }

    final distText = nearestDist >= 1000
        ? '${(nearestDist / 1000).toStringAsFixed(1)}km'
        : '${nearestDist.round()}m';
    final triggered = actions.isEmpty ? null : actions.join('+');

    String msg;
    if (changed && actions.contains('arrive') && actions.contains('leave')) {
      msg = '📍 位置感知：已自动完成前站离开并记录「$hitLocName」到达 ($hhmm)';
    } else if (changed && actions.contains('arrive')) {
      msg = '📍 位置感知：已自动记录到达「$hitLocName」($hhmm)';
    } else if (changed && actions.contains('leave')) {
      msg = '📍 位置感知：已自动记录离开「$hitLocName」($hhmm)';
    } else {
      msg = '📍 当前距「${nearest.name}」约 $distText';
    }

    return GpsApplyOutcome(
      changed: changed,
      triggeredAction: triggered,
      locationId: hitLocId,
      locationName: hitLocName,
      nearestLocationName: nearest.name,
      nearestDistanceMeters: nearestDist,
      message: msg,
    );
  }

  /// 无位置权限时的辅助通道：用已匹配到站点的照片 EXIF 最早/最晚时间自动补全真实时间，并闭合相邻线
  static PhotoBackfillOutcome backfillActualTimesFromPhotos(
    Trip trip,
    List<TripPhoto> photos,
  ) {
    final active = photos.where((p) => !p.deleted && p.locationId != null && p.locationId!.isNotEmpty).toList();
    if (active.isEmpty) {
      return const PhotoBackfillOutcome(
        updatedPoints: 0,
        updatedLines: 0,
        updatedLocationNames: [],
      );
    }

    final byLocId = <String, List<TripPhoto>>{};
    for (final p in active) {
      byLocId.putIfAbsent(p.locationId!, () => <TripPhoto>[]).add(p);
    }

    var updatedPoints = 0;
    var updatedLines = 0;
    final updatedNames = <String>[];

    for (final day in trip.days) {
      final locs = day.locations;
      for (final loc in locs) {
        final list = byLocId[loc.id];
        if (list == null || list.isEmpty) continue;
        // 尊重 GPS 与手动记录：仅填补空缺或同为 photo 来源的记录
        if (ActualTimeSource.priorityOf(loc.actualTimeSource) >
            ActualTimeSource.priorityOf(ActualTimeSource.photo)) {
          continue;
        }
        list.sort((a, b) => a.takenAt.compareTo(b.takenAt));
        final firstHHmm = formatDateTimeHHmm(list.first.takenAt);
        final lastHHmm = formatDateTimeHHmm(list.last.takenAt);

        var touched = false;
        if (loc.actualArrivalTime == null || loc.actualTimeSource == ActualTimeSource.photo) {
          loc.actualArrivalTime = firstHHmm;
          touched = true;
        }
        if (list.length >= 2) {
          if (loc.actualLeaveTime == null || loc.actualTimeSource == ActualTimeSource.photo) {
            loc.actualLeaveTime = lastHHmm;
            loc.actualStayMinutes = _diffMinutes(loc.actualArrivalTime, lastHHmm);
            touched = true;
          }
        } else if (loc.isBoundaryMirror && loc.actualLeaveTime == null) {
          loc.actualLeaveTime = firstHHmm;
          loc.actualStayMinutes = 0;
          touched = true;
        }
        if (touched) {
          loc.actualTimeSource = ActualTimeSource.photo;
          updatedPoints++;
          updatedNames.add(loc.name);
        }
      }

      // 零缝隙闭合相邻两点之间的「线」元素
      for (var i = 1; i < locs.length; i++) {
        final prev = locs[i - 1];
        final cur = locs[i];
        final edge = cur.transport;
        if (edge == null) continue;
        if (ActualTimeSource.priorityOf(edge.actualTimeSource) >
            ActualTimeSource.priorityOf(ActualTimeSource.photo)) {
          continue;
        }
        var touched = false;
        if (prev.actualLeaveTime != null && edge.actualDepartureTime == null) {
          edge.actualDepartureTime = prev.actualLeaveTime;
          touched = true;
        }
        if (cur.actualArrivalTime != null && edge.actualArrivalTime == null) {
          edge.actualArrivalTime = cur.actualArrivalTime;
          touched = true;
        }
        if (edge.actualDepartureTime != null && edge.actualArrivalTime != null) {
          edge.actualDurationMinutes = _diffMinutes(edge.actualDepartureTime, edge.actualArrivalTime);
          edge.actualTimeSource = ActualTimeSource.photo;
        }
        if (touched) {
          edge.actualTimeSource = edge.actualTimeSource ?? ActualTimeSource.photo;
          updatedLines++;
        }
      }
    }

    return PhotoBackfillOutcome(
      updatedPoints: updatedPoints,
      updatedLines: updatedLines,
      updatedLocationNames: updatedNames,
    );
  }

  /// 清空单个站点及其相邻交通线上的派生真实打卡时刻（保留预计轨与照片关联）
  static bool clearPointActualTiming(TripDay day, String locationId) {
    final locs = day.locations;
    final idx = locs.indexWhere((l) => l.id == locationId);
    if (idx < 0) return false;
    final loc = locs[idx];
    var changed = false;

    if (loc.hasActualTiming) {
      loc.actualArrivalTime = null;
      loc.actualLeaveTime = null;
      loc.actualStayMinutes = null;
      loc.actualTimeSource = null;
      changed = true;
    }

    final inEdge = loc.transport;
    if (inEdge != null && inEdge.actualArrivalTime != null) {
      inEdge.actualArrivalTime = null;
      inEdge.actualDurationMinutes = null;
      if (inEdge.actualDepartureTime == null) inEdge.actualTimeSource = null;
      changed = true;
    }

    if (idx + 1 < locs.length) {
      final outEdge = locs[idx + 1].transport;
      if (outEdge != null && outEdge.actualDepartureTime != null) {
        outEdge.actualDepartureTime = null;
        outEdge.actualDurationMinutes = null;
        if (outEdge.actualArrivalTime == null) outEdge.actualTimeSource = null;
        changed = true;
      }
    }

    return changed;
  }

  /// 清空整趟行程已记录的所有真实打卡时刻（恢复纯规划视图）
  static int clearAllActualTimings(Trip trip) {
    var cleared = 0;
    for (final day in trip.days) {
      for (final loc in day.locations) {
        if (loc.hasActualTiming) {
          loc.actualArrivalTime = null;
          loc.actualLeaveTime = null;
          loc.actualStayMinutes = null;
          loc.actualTimeSource = null;
          cleared++;
        }
        final edge = loc.transport;
        if (edge != null && edge.hasActualTiming) {
          edge.actualDepartureTime = null;
          edge.actualArrivalTime = null;
          edge.actualDurationMinutes = null;
          edge.actualTimeSource = null;
          cleared++;
        }
      }
    }
    return cleared;
  }
}
