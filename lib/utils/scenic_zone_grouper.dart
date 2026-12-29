import '../models/trip_models.dart';
import 'itinerary_checker.dart';

/// 主时间轴条目：单站点 或 同景点区域折叠组
sealed class DayTimelineEntry {
  const DayTimelineEntry();
}

class SingleSlotEntry extends DayTimelineEntry {
  final ItinerarySlot slot;
  const SingleSlotEntry(this.slot);
}

class ScenicZoneGroup extends DayTimelineEntry {
  final String zoneKey;
  final String title;
  final List<ItinerarySlot> slots;

  const ScenicZoneGroup({
    required this.zoneKey,
    required this.title,
    required this.slots,
  });

  Location get firstLocation => slots.first.location;

  /// 进入该景点区域的外部交通线（如：机场 → 迪士尼小镇 地铁 1小时56分）
  Transport? get incomingTransport => firstLocation.transport;

  int? get startMinutes => slots.first.arrival;

  int? get endMinutes => slots.last.leave;

  int get totalDurationMinutes {
    final s = startMinutes;
    final e = endMinutes;
    if (s != null && e != null && e >= s) return e - s;
    var sum = 0;
    for (var i = 0; i < slots.length; i++) {
      sum += slots[i].location.stayMinutes ?? 60;
      if (i > 0) {
        sum += slots[i].location.transport?.durationMinutes ??
            slots[i].location.transportMinutes ??
            0;
      }
    }
    return sum;
  }

  /// 去除冗余的 `(区域名店)` 后缀并保序去重，用于主轴区域卡片预览
  List<String> get uniqueSpotShortNames {
    final out = <String>[];
    final seen = <String>{};
    for (final s in slots) {
      final norm = normPoiName(s.location.name);
      if (norm.isEmpty || !seen.add(norm)) continue;
      out.add(shortSpotName(s.location.name, title));
    }
    return out;
  }

  /// 组内是否存在同名重复安排（如两家相同分店）
  bool get hasDuplicateStops {
    final seen = <String>{};
    for (final s in slots) {
      final norm = normPoiName(s.location.name);
      if (norm.isNotEmpty && !seen.add(norm)) return true;
    }
    return false;
  }

  /// 组内存在任一阻塞级问题时，主轴折叠卡描红提示
  bool hasBlockingIssue(DayCheckResult result) {
    for (final s in slots) {
      final issue = primaryIssueForLocation(result, s.location.id);
      if (issue?.severity == IssueSeverity.blocking) return true;
    }
    return false;
  }
}

/// 标准化 POI 名称（用于识别同一站点/分店重复）
String normPoiName(String raw) {
  return raw
      .replaceAll(RegExp(r'[\s()（）·\-_,，。、\.…]'), '')
      .toLowerCase();
}

/// 去掉分店后缀中重复的景点区域词，使二级页和主卡更清爽
String shortSpotName(String name, String zoneTitle) {
  var s = name.trim();
  final paren = RegExp(r'[（(]([^()（）]*)[)）]$');
  final m = paren.firstMatch(s);
  if (m != null) {
    final inner = m.group(1) ?? '';
    if (inner.contains(zoneTitle) ||
        inner.contains('小镇') ||
        inner.contains('度假区') ||
        inner.contains('景区') ||
        inner.contains('乐园') ||
        inner.contains('店') ||
        inner.endsWith('…')) {
      final stripped = s.substring(0, m.start).trim();
      if (stripped.isNotEmpty) s = stripped;
    }
  }
  return s;
}

/// 识别地点所属的景点/度假区/大型复合区域
({String key, String zoneTitle})? extractScenicZone(Location loc) {
  if (loc.isBoundaryMirror ||
      loc.type == LocationType.hotel ||
      loc.type == LocationType.transport ||
      loc.type == LocationType.home) {
    return null;
  }

  final name = loc.name.trim();
  final addr = loc.address.trim();
  final text = '$name $addr';

  // 常见大型复合景区家族
  if (text.contains('迪士尼')) {
    final isParkOrResort = name.contains('乐园') || name.contains('度假区');
    return (
      key: '迪士尼',
      zoneTitle: isParkOrResort ? '上海迪士尼度假区' : '迪士尼小镇',
    );
  }
  if (text.contains('环球影城') || text.contains('环球度假区') || text.contains('环球城市大道')) {
    final isCityWalk = name.contains('城市大道');
    return (
      key: '环球度假区',
      zoneTitle: isCityWalk ? '环球城市大道' : '北京环球度假区',
    );
  }
  if (name.contains('故宫')) {
    return (key: '故宫博物院', zoneTitle: '故宫博物院');
  }
  if (name.contains('颐和园')) {
    return (key: '颐和园', zoneTitle: '颐和园');
  }

  // 从括号分店信息提取所在景区/小镇/商圈
  final parenRe = RegExp(r'[（(]([^()（）]{2,18})[)）]');
  final pm = parenRe.firstMatch(name);
  if (pm != null) {
    var area = (pm.group(1) ?? '').trim();
    area = area.replaceAll(RegExp(r'(旗舰店|分店|店|[东西南北中]区|\d+期|商场|购物中心)$'), '').trim();
    if (RegExp(r'(度假区|乐园|小镇|古镇|景区|古城|老街|步行街|博物院|公园|风景区|城市大道|动物园|植物园|影视城|新天地|太古里)$')
        .hasMatch(area)) {
      return (key: area, zoneTitle: area);
    }
  }

  // 名称自身以景区复合词开头
  final prefixRe = RegExp(
    r'^([\u4e00-\u9fa5A-Za-z0-9]{2,12}?(?:度假区|乐园|小镇|古镇|景区|古城|博物院|风景区|动物园|植物园|影视城))',
  );
  final xm = prefixRe.firstMatch(name);
  if (xm != null) {
    final z = xm.group(1)!;
    return (key: z, zoneTitle: z);
  }

  return null;
}

bool _isEligibleForZone(Location loc) {
  return !loc.isBoundaryMirror &&
      (loc.type == LocationType.attraction ||
          loc.type == LocationType.restaurant ||
          loc.type == LocationType.shopping);
}

bool _sharesZone(ItinerarySlot prev, ItinerarySlot next) {
  final a = prev.location;
  final b = next.location;
  if (!_isEligibleForZone(a) || !_isEligibleForZone(b)) return false;

  final za = extractScenicZone(a);
  final zb = extractScenicZone(b);
  if (za != null && zb != null) {
    if (za.key == zb.key || za.key.contains(zb.key) || zb.key.contains(za.key)) {
      return true;
    }
  }

  final dur = b.transport?.durationMinutes ?? b.transportMinutes ?? 999;
  // 同名重复点位且在步行/短途范围内 → 归入同组便于去重
  final na = normPoiName(a.name);
  final nb = normPoiName(b.name);
  if (na.isNotEmpty && na == nb && dur <= 15) {
    return true;
  }

  // 短距步行衔接（≤8分钟）且共享 3 字以上地标词
  final isShortWalk = b.transport?.type == TransportType.walk && dur <= 8;
  if (isShortWalk && (za != null || zb != null)) {
    final mergedKey = za?.key ?? zb?.key ?? '';
    if (mergedKey.length >= 2 &&
        (a.name.contains(mergedKey) || a.address.contains(mergedKey)) &&
        (b.name.contains(mergedKey) || b.address.contains(mergedKey))) {
      return true;
    }
  }

  return false;
}

String _pickZoneTitle(List<ItinerarySlot> run) {
  // 若组内存在主乐园/度假区大景点，优先用更大的度假区标题
  for (final s in run) {
    final z = extractScenicZone(s.location);
    if (z != null &&
        s.location.type == LocationType.attraction &&
        (z.zoneTitle.contains('度假区') || z.zoneTitle.contains('乐园') || z.zoneTitle.contains('博物院'))) {
      return z.zoneTitle;
    }
  }
  for (final s in run) {
    final z = extractScenicZone(s.location);
    if (z != null) return z.zoneTitle;
  }
  return run.first.location.name;
}

String _pickZoneKey(List<ItinerarySlot> run) {
  for (final s in run) {
    final z = extractScenicZone(s.location);
    if (z != null) return z.key;
  }
  return normPoiName(run.first.location.name);
}

/// 将主时间轴中连续属于同一景点区域（如迪士尼小镇内的吃/玩/购）合并为一个区域折叠组
List<DayTimelineEntry> groupDaySlotsByScenicZone(List<ItinerarySlot> slots) {
  final out = <DayTimelineEntry>[];
  var i = 0;
  while (i < slots.length) {
    final cur = slots[i];
    if (!_isEligibleForZone(cur.location)) {
      out.add(SingleSlotEntry(cur));
      i++;
      continue;
    }
    final run = <ItinerarySlot>[cur];
    var j = i + 1;
    while (j < slots.length && _sharesZone(run.last, slots[j])) {
      run.add(slots[j]);
      j++;
    }
    if (run.length >= 2) {
      out.add(
        ScenicZoneGroup(
          zoneKey: _pickZoneKey(run),
          title: _pickZoneTitle(run),
          slots: run,
        ),
      );
      i = j;
    } else {
      out.add(SingleSlotEntry(cur));
      i++;
    }
  }
  return out;
}
