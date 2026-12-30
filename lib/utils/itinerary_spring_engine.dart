import '../models/trip_models.dart';
import 'element_timeline_engine.dart';
import 'itinerary_checker.dart';

/// 停留点经验时长原型（对应「行程弹簧模型」中每类点的压缩下限 / 标准推荐 / 舒展上限）
class StayArchetypeProfile {
  final String id;
  final String label;
  final int minMinutes;
  final int normalMinutes;
  final int maxMinutes;
  final int stepMinutes;

  const StayArchetypeProfile({
    required this.id,
    required this.label,
    required this.minMinutes,
    required this.normalMinutes,
    required this.maxMinutes,
    required this.stepMinutes,
  });

  /// 为单点「调整停留」弹窗生成的 5–6 个贴合该点类型的经验时长档位
  List<int> get quickOptions {
    if (minMinutes == maxMinutes) return [normalMinutes];
    final midLow = _roundStep((minMinutes + normalMinutes) / 2);
    final midHigh = _roundStep((normalMinutes + maxMinutes) / 2);
    final set = <int>{minMinutes, midLow, normalMinutes, midHigh, maxMinutes};
    final list = set.where((v) => v >= minMinutes && v <= maxMinutes).toList()..sort();
    return list;
  }

  int _roundStep(double value) =>
      ((value / stepMinutes).round() * stepMinutes).clamp(minMinutes, maxMinutes);
}

/// 行程弹簧预设档位（-1.0 急行军 ↔ +1.0 躺平度假）
class SpringPreset {
  final String id;
  final double tension;
  final String label;
  final String shortLabel;
  final String hint;
  final int startClockMinutes;

  const SpringPreset({
    required this.id,
    required this.tension,
    required this.label,
    required this.shortLabel,
    required this.hint,
    required this.startClockMinutes,
  });

  static const List<SpringPreset> all = [
    SpringPreset(
      id: 'tight',
      tension: -1.0,
      label: '急行军',
      shortLabel: '急行军',
      hint: '早出压紧停留 · 高密度打卡',
      startClockMinutes: 8 * 60,
    ),
    SpringPreset(
      id: 'compact',
      tension: -0.5,
      label: '紧凑',
      shortLabel: '紧凑',
      hint: '干脆利落 · 留出傍晚弹性',
      startClockMinutes: 8 * 60 + 30,
    ),
    SpringPreset(
      id: 'balanced',
      tension: 0.0,
      label: '标准',
      shortLabel: '标准',
      hint: '经验推荐 · 张弛有度',
      startClockMinutes: 9 * 60,
    ),
    SpringPreset(
      id: 'leisure',
      tension: 0.5,
      label: '舒缓',
      shortLabel: '舒缓',
      hint: '慢逛细品 · 不赶路',
      startClockMinutes: 9 * 60 + 30,
    ),
    SpringPreset(
      id: 'relaxed',
      tension: 1.0,
      label: '躺平度假',
      shortLabel: '躺平',
      hint: '睡到自然醒 · 深度慢享',
      startClockMinutes: 10 * 60,
    ),
  ];

  static SpringPreset nearestTo(double tension) {
    var best = all[2];
    var bestDist = double.infinity;
    for (final p in all) {
      final d = (p.tension - tension).abs();
      if (d < bestDist) {
        bestDist = d;
        best = p;
      }
    }
    return best;
  }
}

class SpringStopPreview {
  final String name;
  final String archetypeLabel;
  final int oldStayMinutes;
  final int newStayMinutes;

  const SpringStopPreview({
    required this.name,
    required this.archetypeLabel,
    required this.oldStayMinutes,
    required this.newStayMinutes,
  });
}

class SpringDaySummary {
  final String startText;
  final String endText;
  final int totalStayMinutes;
  final int totalTransitMinutes;
  final List<String> blockingIssues;
  final String? guardNote;
  final List<SpringStopPreview> stopPreviews;

  const SpringDaySummary({
    required this.startText,
    required this.endText,
    required this.totalStayMinutes,
    required this.totalTransitMinutes,
    required this.blockingIssues,
    this.guardNote,
    required this.stopPreviews,
  });
}

/// 行程弹簧纯算法引擎：调节松紧度只缩放各停留点的经验停留时长，
/// 物理路程线与已锁定跨城班次保持刚性不变，全程零缝隙闭合。
class ItinerarySpringEngine {
  ItinerarySpringEngine._();

  static const StayArchetypeProfile _boundaryZero = StayArchetypeProfile(
    id: 'boundaryZero', label: '起止锚点', minMinutes: 0, normalMinutes: 0, maxMinutes: 0, stepMinutes: 5,
  );
  static const StayArchetypeProfile _overnightHotel = StayArchetypeProfile(
    id: 'overnightHotel', label: '当晚住宿', minMinutes: 480, normalMinutes: 600, maxMinutes: 720, stepMinutes: 30,
  );
  static const StayArchetypeProfile _megaThemePark = StayArchetypeProfile(
    id: 'megaThemePark', label: '大型主题乐园', minMinutes: 300, normalMinutes: 360, maxMinutes: 450, stepMinutes: 30,
  );
  static const StayArchetypeProfile _majorMuseumOrZoo = StayArchetypeProfile(
    id: 'majorMuseumOrZoo', label: '大型博物院/动物园', minMinutes: 120, normalMinutes: 180, maxMinutes: 270, stepMinutes: 15,
  );
  static const StayArchetypeProfile _classicAttraction = StayArchetypeProfile(
    id: 'classicAttraction', label: '核心景区/园林古镇', minMinutes: 60, normalMinutes: 105, maxMinutes: 180, stepMinutes: 15,
  );
  static const StayArchetypeProfile _cityParkOrWalk = StayArchetypeProfile(
    id: 'cityParkOrWalk', label: '城市公园/生态绿道', minMinutes: 40, normalMinutes: 75, maxMinutes: 135, stepMinutes: 15,
  );
  static const StayArchetypeProfile _landmarkSpot = StayArchetypeProfile(
    id: 'landmarkSpot', label: '地标打卡/观景小点', minMinutes: 25, normalMinutes: 40, maxMinutes: 75, stepMinutes: 5,
  );
  static const StayArchetypeProfile _shoppingDistrict = StayArchetypeProfile(
    id: 'shoppingDistrict', label: '商圈街区/小镇市集', minMinutes: 45, normalMinutes: 90, maxMinutes: 150, stepMinutes: 15,
  );
  static const StayArchetypeProfile _quickDrinkSnack = StayArchetypeProfile(
    id: 'quickDrinkSnack', label: '茶饮咖啡/甜品小吃', minMinutes: 15, normalMinutes: 30, maxMinutes: 60, stepMinutes: 5,
  );
  static const StayArchetypeProfile _formalMeal = StayArchetypeProfile(
    id: 'formalMeal', label: '正餐美食', minMinutes: 45, normalMinutes: 75, maxMinutes: 105, stepMinutes: 15,
  );
  static const StayArchetypeProfile _airportDep = StayArchetypeProfile(
    id: 'airportDep', label: '机场值机候机', minMinutes: 90, normalMinutes: 120, maxMinutes: 150, stepMinutes: 15,
  );
  static const StayArchetypeProfile _airportArr = StayArchetypeProfile(
    id: 'airportArr', label: '机场到达出站', minMinutes: 30, normalMinutes: 45, maxMinutes: 60, stepMinutes: 15,
  );
  static const StayArchetypeProfile _stationDep = StayArchetypeProfile(
    id: 'stationDep', label: '车站候车检票', minMinutes: 35, normalMinutes: 55, maxMinutes: 80, stepMinutes: 5,
  );
  static const StayArchetypeProfile _stationArr = StayArchetypeProfile(
    id: 'stationArr', label: '车站到达出站', minMinutes: 15, normalMinutes: 25, maxMinutes: 40, stepMinutes: 5,
  );
  static const StayArchetypeProfile _rentalPickup = StayArchetypeProfile(
    id: 'rentalPickup', label: '租车取还车点', minMinutes: 20, normalMinutes: 30, maxMinutes: 45, stepMinutes: 5,
  );
  static const StayArchetypeProfile _evCharge = StayArchetypeProfile(
    id: 'evCharge', label: '充电补能站', minMinutes: 30, normalMinutes: 40, maxMinutes: 55, stepMinutes: 5,
  );
  static const StayArchetypeProfile _restStop = StayArchetypeProfile(
    id: 'restStop', label: '服务区休息', minMinutes: 15, normalMinutes: 20, maxMinutes: 35, stepMinutes: 5,
  );

  static final RegExp _quickDrinkSnackRe = RegExp(
    r'阿嬷手作|喜茶|奈雪|霸王茶姬|茶颜悦色|一点点|蜜雪|星巴克|瑞幸|Manner|M\s*Stand|咖啡|茶饮|奶茶|甜品|糖水|冰激凌|冰淇淋|烘焙|面包|蛋糕|小吃|生煎|锅贴|冷饮',
    caseSensitive: false,
  );
  static final RegExp _megaParkExcludeRe = RegExp(r'小镇|商业街|步行街|广场|酒店|民宿|地铁|停车场|售票|入口|出口|旗舰店|专卖店');
  static final RegExp _megaParkRe = RegExp(r'迪士尼|环球影城|环球度假区|长隆|海洋王国|海昌海洋公园|方特');
  static final RegExp _majorMuseumZooRe = RegExp(r'故宫|博物院|国家博物馆|科技馆|自然博物馆|动物园|野生动物|海洋馆|植物园|颐和园|圆明园');
  static final RegExp _landmarkSpotRe = RegExp(r'钟楼|鼓楼|纪念碑|观景台|牌坊|雕塑|网红|打卡|喷泉|灯塔|外滩观景|大桥');
  static final RegExp _shoppingDistrictRe = RegExp(r'步行街|商业街|小镇|太古里|新天地|市集|奥莱|老街|坊|商圈|购物中心|广场');
  static final RegExp _cityParkRe = RegExp(r'绿道|湿地|江滨|滨江|森林公园|公园');

  static StayArchetypeProfile profileFor(Location loc, {bool isDepartureHub = false}) {
    if (loc.isBoundaryMirror || loc.type == LocationType.home) return _boundaryZero;
    final name = loc.name;
    if (loc.hubKind == 'rental') return _rentalPickup;
    if (name.contains('充电站') || name.contains('充电桩') || name.contains('换电站')) return _evCharge;
    if (name.contains('服务区')) return _restStop;

    if (loc.type == LocationType.transport) {
      final isAirport = loc.hubKind == 'airport' || name.contains('机场');
      if (isAirport) return isDepartureHub ? _airportDep : _airportArr;
      return isDepartureHub ? _stationDep : _stationArr;
    }

    if (loc.type == LocationType.hotel) return _overnightHotel;

    if (_quickDrinkSnackRe.hasMatch(name)) return _quickDrinkSnack;

    if (!_megaParkExcludeRe.hasMatch(name) && _megaParkRe.hasMatch(name)) return _megaThemePark;

    if (loc.type == LocationType.restaurant) return _formalMeal;

    if (_landmarkSpotRe.hasMatch(name) && !_majorMuseumZooRe.hasMatch(name)) return _landmarkSpot;

    if (_majorMuseumZooRe.hasMatch(name)) return _majorMuseumOrZoo;

    if (loc.type == LocationType.shopping || _shoppingDistrictRe.hasMatch(name)) return _shoppingDistrict;

    if (_cityParkRe.hasMatch(name)) return _cityParkOrWalk;

    return _classicAttraction;
  }

  static int stayForTension(Location loc, double tension, {bool isDepartureHub = false}) {
    final p = profileFor(loc, isDepartureHub: isDepartureHub);
    if (p.minMinutes == p.maxMinutes) return p.normalMinutes;
    final t = tension.clamp(-1.0, 1.0);
    final raw = t < 0
        ? p.normalMinutes + t * (p.normalMinutes - p.minMinutes)
        : p.normalMinutes + t * (p.maxMinutes - p.normalMinutes);
    return ((raw / p.stepMinutes).round() * p.stepMinutes).clamp(p.minMinutes, p.maxMinutes);
  }

  /// 反推当前一天的平均弹簧松紧度（[-1.0, 1.0]，对齐到 0.25 格）
  static double estimateTension(TripDay day) {
    final locs = day.locations;
    var sum = 0.0;
    var count = 0;
    for (var i = 0; i < locs.length; i++) {
      final loc = locs[i];
      if (loc.isBoundaryMirror || loc.type == LocationType.home || loc.type == LocationType.hotel) continue;
      if (loc.type == LocationType.transport) continue;
      final p = profileFor(loc);
      final cur = loc.stayMinutes;
      if (cur == null || p.minMinutes == p.maxMinutes) continue;
      final ratio = cur < p.normalMinutes
          ? (cur - p.normalMinutes) / (p.normalMinutes - p.minMinutes)
          : (cur - p.normalMinutes) / (p.maxMinutes - p.normalMinutes);
      sum += ratio.clamp(-1.0, 1.0);
      count++;
    }
    if (count == 0) return 0.0;
    final avg = (sum / count).clamp(-1.0, 1.0);
    return (avg * 4).round() / 4.0;
  }

  static bool isFixedIntercity(Location loc) {
    final t = loc.transport;
    return loc.type == LocationType.transport &&
        t?.scope == TransportScope.intercity &&
        t?.isFixed == true &&
        parseClockMinutes(t?.departureTime) != null &&
        parseClockMinutes(t?.arrivalTime) != null;
  }

  static bool _isPairedDepartureHub(List<Location> locs, int i) {
    return locs[i].type == LocationType.transport &&
        i + 1 < locs.length &&
        locs[i + 1].transport?.scope == TransportScope.intercity;
  }

  static TripDay _cloneDay(TripDay day) => TripDay.fromJson(day.toJson());

  /// 零副作用预览：计算将第 day 按松紧度 tension 调节后的摘要、起止时间、冲突与保护提示
  static SpringDaySummary previewDaySpring(TripDay day, double tension) {
    final cloned = _cloneDay(day);
    final oldStays = <int>[for (final l in day.locations) l.stayMinutes ?? 0];
    final guardNote = _applySpringInPlace(cloned, tension);
    return _buildSummary(cloned, oldStays, guardNote);
  }

  /// 就地应用弹簧松紧度到某一天（保留物理路程与已锁定班次）
  static SpringDaySummary applySpringToDay(TripDay day, double tension) {
    final oldStays = <int>[for (final l in day.locations) l.stayMinutes ?? 0];
    final guardNote = _applySpringInPlace(day, tension);
    return _buildSummary(day, oldStays, guardNote);
  }

  /// 应用弹簧松紧度到整趟行程的每一天
  static void applySpringToTrip(Trip trip, double tension) {
    for (final day in trip.days) {
      _applySpringInPlace(day, tension);
    }
  }

  static String? _applySpringInPlace(TripDay day, double tension) {
    final locs = day.locations;
    if (locs.isEmpty) return null;
    final t = tension.clamp(-1.0, 1.0);
    String? guardNote;

    // 1. 按各类型经验曲线计算弹性停留时长（过夜酒店维持 600m）
    final plannedStays = <int>[];
    for (var i = 0; i < locs.length; i++) {
      final loc = locs[i];
      if (loc.isBoundaryMirror || loc.type == LocationType.home) {
        plannedStays.add(0);
      } else if (loc.type == LocationType.hotel) {
        plannedStays.add(loc.stayMinutes != null && loc.stayMinutes! >= 480 ? loc.stayMinutes! : 600);
      } else {
        plannedStays.add(stayForTension(loc, t, isDepartureHub: _isPairedDepartureHub(locs, i)));
      }
    }

    // 检查是否存在早晨去程锁定航班/高铁：dayStart(0) → depHub(1) → arrHub(2)
    final hasMorningFixedLeg = locs.length >= 3 &&
        (locs[0].isBoundaryMirror || locs[0].type == LocationType.home) &&
        locs[1].type == LocationType.transport &&
        isFixedIntercity(locs[2]);

    // 查找当日第一个固定跨城班次（用于返程护航）
    final fixedArrIdx = locs.indexWhere(isFixedIntercity);

    if (hasMorningFixedLeg) {
      final depHub = locs[1];
      final arrHub = locs[2];
      final depMin = parseClockMinutes(arrHub.transport!.departureTime)!;
      final arrMin = parseClockMinutes(arrHub.transport!.arrivalTime)!;
      final travelToHub = depHub.transport?.durationMinutes ?? depHub.transportMinutes ?? 60;
      final hubStay = plannedStays[1];
      final rawStart = depMin - hubStay - travelToHub;
      final minFloor = depMin - travelToHub < 240 ? (depMin - travelToHub).clamp(0, 240) : 240;
      final startMin = rawStart < minFloor ? minFloor : rawStart;

      locs[0].stayMinutes = 0;
      locs[0].arrivalTime = ElementTimelineEngine.formatHHmm(startMin);
      locs[0].leaveTime = locs[0].arrivalTime;

      final actualHubArr = startMin + travelToHub;
      if (depHub.transport != null) {
        depHub.transport!.departureTime = ElementTimelineEngine.formatHHmm(startMin);
        depHub.transport!.arrivalTime = ElementTimelineEngine.formatHHmm(actualHubArr);
      }
      depHub.arrivalTime = ElementTimelineEngine.formatHHmm(actualHubArr);
      depHub.leaveTime = ElementTimelineEngine.formatHHmm(depMin);
      depHub.stayMinutes = (depMin - actualHubArr).clamp(0, 1440);

      final arrStay = plannedStays[2];
      arrHub.stayMinutes = arrStay;
      arrHub.arrivalTime = ElementTimelineEngine.formatHHmm(arrMin);
      arrHub.leaveTime = ElementTimelineEngine.formatHHmm(arrMin + arrStay);

      for (var i = 3; i < locs.length; i++) {
        locs[i].stayMinutes = plannedStays[i];
      }
      _forwardCascade(locs, 3, arrMin + arrStay);
      return null;
    }

    // 普通日 / 傍晚返程日
    var startMin = ((540 + t * 60) / 15).round() * 15; // -1 → 08:00, 0 → 09:00, +1 → 10:00
    for (var i = 0; i < locs.length; i++) {
      locs[i].stayMinutes = plannedStays[i];
    }

    // 若当天有固定跨城返程班次（位于 idx >= 2），保护候乘安全底线
    if (fixedArrIdx >= 2 && locs[fixedArrIdx - 1].type == LocationType.transport) {
      final depIdx = fixedArrIdx - 1;
      final arrHub = locs[fixedArrIdx];
      final depMin = parseClockMinutes(arrHub.transport!.departureTime)!;
      final minSafe = arrHub.transport!.type == TransportType.flight ? 45 : 20;
      final targetHubArr = depMin - minSafe;

      int calcHubArr(int sMin) {
        var cursor = sMin + plannedStays[0];
        for (var i = 1; i <= depIdx; i++) {
          cursor += locs[i].transport?.durationMinutes ?? locs[i].transportMinutes ?? 0;
          if (i < depIdx) cursor += plannedStays[i];
        }
        return cursor;
      }

      var hubArr = calcHubArr(startMin);
      if (hubArr > targetHubArr) {
        // Step A：先提前早晨出发时间（最早不早于 07:30）
        final pull = hubArr - targetHubArr;
        const earliestStart = 7 * 60 + 30;
        final nextStart = (startMin - pull).clamp(earliestStart, startMin);
        if (nextStart < startMin) {
          startMin = nextStart;
          hubArr = calcHubArr(startMin);
        }
        // Step B：若仍超时，压缩返程前弹性停留点至其经验下限
        if (hubArr > targetHubArr) {
          var remainingOverflow = hubArr - targetHubArr;
          for (var i = 0; i < depIdx && remainingOverflow > 0; i++) {
            final loc = locs[i];
            if (loc.isBoundaryMirror || loc.type == LocationType.home || loc.type == LocationType.hotel) continue;
            final p = profileFor(loc);
            final reducible = plannedStays[i] - p.minMinutes;
            if (reducible <= 0) continue;
            final cut = remainingOverflow < reducible ? remainingOverflow : reducible;
            plannedStays[i] -= cut;
            locs[i].stayMinutes = plannedStays[i];
            remainingOverflow -= cut;
          }
          guardNote = '受 ${ElementTimelineEngine.formatHHmm(depMin)} 返程班次约束，前序停留已自动保护候乘底线';
        }
      }

      locs[0].arrivalTime = ElementTimelineEngine.formatHHmm(startMin);
      locs[0].leaveTime = ElementTimelineEngine.formatHHmm(startMin + plannedStays[0]);
      _forwardCascade(locs, 1, startMin + plannedStays[0], stopBeforeIndex: depIdx);

      final prevLeave = parseClockMinutes(locs[depIdx - 1].leaveTime) ?? startMin;
      final segToHub = locs[depIdx].transport?.durationMinutes ?? locs[depIdx].transportMinutes ?? 0;
      final finalHubArr = prevLeave + segToHub;
      if (locs[depIdx].transport != null) {
        locs[depIdx].transport!.departureTime = ElementTimelineEngine.formatHHmm(prevLeave);
        locs[depIdx].transport!.arrivalTime = ElementTimelineEngine.formatHHmm(finalHubArr);
      }
      locs[depIdx].arrivalTime = ElementTimelineEngine.formatHHmm(finalHubArr);
      locs[depIdx].leaveTime = ElementTimelineEngine.formatHHmm(depMin);
      locs[depIdx].stayMinutes = (depMin - finalHubArr).clamp(0, 1440);

      final arrMin = parseClockMinutes(arrHub.transport!.arrivalTime)!;
      arrHub.arrivalTime = ElementTimelineEngine.formatHHmm(arrMin);
      arrHub.leaveTime = ElementTimelineEngine.formatHHmm(arrMin + plannedStays[fixedArrIdx]);
      _forwardCascade(locs, fixedArrIdx + 1, arrMin + plannedStays[fixedArrIdx]);
      return guardNote;
    }

    // 常规纯游玩日
    locs[0].arrivalTime = ElementTimelineEngine.formatHHmm(startMin);
    locs[0].leaveTime = ElementTimelineEngine.formatHHmm(startMin + plannedStays[0]);
    _forwardCascade(locs, 1, startMin + plannedStays[0]);
    return null;
  }

  /// 从某个已变更站点出发，就地顺推当日后续站点时刻（遇固定跨城班次停止）
  static void cascadeFromIndex(TripDay day, int startIdx) {
    final locs = day.locations;
    if (startIdx < 0 || startIdx >= locs.length) return;
    final cur = locs[startIdx];
    final arr = parseClockMinutes(cur.arrivalTime);
    if (arr == null) return;
    final stay = cur.isBoundaryMirror ? 0 : (cur.stayMinutes ?? 0);
    final leave = arr + stay;
    cur.leaveTime = ElementTimelineEngine.formatHHmm(leave);
    _forwardCascade(locs, startIdx + 1, leave);
  }

  static void _forwardCascade(
    List<Location> locs,
    int fromIdx,
    int prevLeaveMin, {
    int? stopBeforeIndex,
  }) {
    var cursor = prevLeaveMin;
    final limit = stopBeforeIndex ?? locs.length;
    for (var i = fromIdx; i < limit && i < locs.length; i++) {
      final loc = locs[i];
      if (isFixedIntercity(loc)) break;
      final dur = loc.transport?.durationMinutes ?? loc.transportMinutes ?? 0;
      if (loc.transport != null) {
        loc.transport!.departureTime = ElementTimelineEngine.formatHHmm(cursor);
      }
      final arr = cursor + dur;
      if (loc.transport != null) {
        loc.transport!.arrivalTime = ElementTimelineEngine.formatHHmm(arr);
      }
      loc.arrivalTime = ElementTimelineEngine.formatHHmm(arr);
      final stay = loc.isBoundaryMirror ? 0 : (loc.stayMinutes ?? 0);
      final leave = arr + stay;
      loc.leaveTime = ElementTimelineEngine.formatHHmm(leave);
      cursor = leave;
    }
  }

  static SpringDaySummary _buildSummary(
    TripDay simulated,
    List<int> oldStays,
    String? guardNote,
  ) {
    final locs = simulated.locations;
    var totalStay = 0;
    var totalTransit = 0;
    final previews = <SpringStopPreview>[];

    for (var i = 0; i < locs.length; i++) {
      final loc = locs[i];
      if (i > 0) {
        totalTransit += loc.transport?.durationMinutes ?? loc.transportMinutes ?? 0;
      }
      if (!loc.isBoundaryMirror && loc.type != LocationType.hotel && loc.type != LocationType.home) {
        final s = loc.stayMinutes ?? 0;
        if (loc.type != LocationType.transport) {
          totalStay += s;
          previews.add(SpringStopPreview(
            name: loc.name,
            archetypeLabel: profileFor(loc).label,
            oldStayMinutes: i < oldStays.length ? oldStays[i] : s,
            newStayMinutes: s,
          ));
        }
      }
    }

    final check = checkItineraryDay(simulated);
    final blocking = check.issues
        .where((e) => e.severity == IssueSeverity.blocking)
        .map((e) => e.message)
        .toList();

    final startText = locs.isNotEmpty ? (locs.first.leaveTime ?? locs.first.arrivalTime ?? '--:--') : '--:--';
    final endText = locs.isNotEmpty
        ? (locs.last.type == LocationType.hotel && !locs.last.isBoundaryMirror
            ? (locs.last.arrivalTime ?? '--:--')
            : (locs.last.leaveTime ?? locs.last.arrivalTime ?? '--:--'))
        : '--:--';

    return SpringDaySummary(
      startText: startText,
      endText: endText,
      totalStayMinutes: totalStay,
      totalTransitMinutes: totalTransit,
      blockingIssues: blocking,
      guardNote: guardNote,
      stopPreviews: previews,
    );
  }
}
