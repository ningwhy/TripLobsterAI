import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/day_weather.dart';
import '../models/trip_models.dart';
import '../providers/trip_provider.dart';
import '../services/api_client.dart';
import '../theme/app_colors.dart';

/// 当天当地天气联动 + 吃喝玩乐实测榜 + 避坑游玩经验页
///
/// 核心能力：
/// 1. 按天聚合当地气象预报与可执行的穿衣/雨天备案建议；
/// 2. 展示当日行程各站点的客观开放规则、预约避坑经验及用户自记的经验贴士；
/// 3. 拉取高德真实周边高分特色美食与玩乐 POI，支持「➕ 一键加入当日行程」。
class LocalGuidePage extends StatefulWidget {
  final Trip trip;
  final int initialDayIndex;

  const LocalGuidePage({
    super.key,
    required this.trip,
    this.initialDayIndex = 0,
  });

  @override
  State<LocalGuidePage> createState() => _LocalGuidePageState();
}

class _LocalGuidePageState extends State<LocalGuidePage> {
  late int _dayIdx;
  final Map<int, Map<String, dynamic>> _cache = {};
  final Set<int> _loadingDays = {};
  final Map<int, String> _errors = {};

  @override
  void initState() {
    super.initState();
    final maxIdx = widget.trip.days.isEmpty ? 0 : widget.trip.days.length - 1;
    _dayIdx = widget.initialDayIndex.clamp(0, maxIdx);
    _fetchForDay(_dayIdx);
  }

  TripDay? get _currentDay =>
      (_dayIdx >= 0 && _dayIdx < widget.trip.days.length)
          ? widget.trip.days[_dayIdx]
          : null;

  Location? _anchorOf(TripDay day) {
    for (final l in day.locations) {
      if (l.type == LocationType.attraction && l.latitude != null && l.longitude != null) {
        return l;
      }
    }
    for (final l in day.locations) {
      if (l.latitude != null && l.longitude != null) return l;
    }
    return day.locations.isNotEmpty ? day.locations.first : null;
  }

  String _cityOf(TripDay day) {
    for (final l in day.locations) {
      if (l.city != null && l.city!.trim().isNotEmpty) return l.city!.trim();
    }
    final anchor = _anchorOf(day);
    return anchor?.cityName ?? '';
  }

  Future<void> _fetchForDay(int idx, {bool force = false}) async {
    if (idx < 0 || idx >= widget.trip.days.length) return;
    if (!force && _cache.containsKey(idx)) return;
    if (_loadingDays.contains(idx)) return;

    final day = widget.trip.days[idx];
    final anchor = _anchorOf(day);
    final city = _cityOf(day);
    if (city.isEmpty && (anchor?.latitude == null || anchor?.longitude == null)) {
      return;
    }

    setState(() {
      _loadingDays.add(idx);
      _errors.remove(idx);
    });

    try {
      final data = await ApiClient.fetchLocalGuide(
        city: city,
        date: DateFormat('yyyy-MM-dd').format(day.date),
        lat: anchor?.latitude,
        lon: anchor?.longitude,
        locations: day.locations.map((l) => l.toJson()).toList(),
      );
      if (!mounted) return;
      setState(() => _cache[idx] = data);
    } catch (e) {
      if (!mounted) return;
      setState(() => _errors[idx] = e.toString());
    } finally {
      if (mounted) setState(() => _loadingDays.remove(idx));
    }
  }

  /// 离线兜底的本地站点客观经验推导（无网络也能看每个点的预约/停止入场/自记经验）
  List<Map<String, String>> _localFallbackSpotTips(Location loc) {
    final list = <Map<String, String>>[];
    if (loc.lastEntryTime != null && loc.lastEntryTime!.isNotEmpty) {
      list.add({
        'tag': '停止入场',
        'text': '${loc.lastEntryTime} 停止入场${loc.closeTime != null ? '（${loc.closeTime} 闭馆）' : ''}，请提前抵达',
      });
    }
    if (loc.closedOnDate == true) {
      list.add({
        'tag': '闭馆预警',
        'text': '所选日期当日闭馆${loc.openHoursRaw != null ? '（${loc.openHoursRaw}）' : ''}',
      });
    } else if (loc.holidayStatus == HolidayStatus.holidayExcludedClose) {
      list.add({
        'tag': '节假日核实',
        'text': '逢${loc.holidayName ?? "法定节假日"}，请以场馆公众号最新开放公告为准',
      });
    }
    if (RegExp(r'博物|故宫|纪念馆|科技馆|美术馆').hasMatch(loc.name)) {
      list.add({
        'tag': '预约经验',
        'text': '公立馆常需提前 3-7 天实名分时预约，入馆请带身份证原件',
      });
    }
    if (loc.experienceNote != null && loc.experienceNote!.trim().isNotEmpty) {
      list.add({
        'tag': '我的经验',
        'text': loc.experienceNote!.trim(),
      });
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final days = widget.trip.days;
    final day = _currentDay;

    return Scaffold(
      backgroundColor: AppColors.cardPlain,
      appBar: AppBar(
        title: const Text('当地天气与吃喝玩乐指南'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: '刷新当日情报',
            onPressed: () => _fetchForDay(_dayIdx, force: true),
          ),
        ],
      ),
      body: days.isEmpty || day == null
          ? const Center(child: Text('行程暂无天安排'))
          : Column(
              children: [
                _buildDaySelector(days),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
                    children: [
                      _buildWeatherAndAdviceCard(day),
                      const SizedBox(height: 14),
                      _buildSpotExperienceSection(day),
                      const SizedBox(height: 14),
                      _buildNearbySection(
                        day: day,
                        title: '🍜 周边高分特色美食',
                        subtitle: '来自高德实测 POI，可一键加入当日行程',
                        listKey: 'dining',
                        type: LocationType.restaurant,
                      ),
                      const SizedBox(height: 14),
                      _buildNearbySection(
                        day: day,
                        title: '🎡 顺路吃喝玩乐与人文打卡',
                        subtitle: '附近口碑景点/展馆/休闲去处',
                        listKey: 'play',
                        type: LocationType.attraction,
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildDaySelector(List<TripDay> days) {
    return Container(
      height: 50,
      color: Colors.white,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        itemCount: days.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final d = days[i];
          final city = _cityOf(d);
          final selected = i == _dayIdx;
          return ChoiceChip(
            selected: selected,
            selectedColor: AppColors.primary,
            label: Text(
              'Day ${d.dayNumber}${city.isNotEmpty ? ' · $city' : ''}',
              style: TextStyle(
                fontSize: 12,
                color: selected ? Colors.white : AppColors.textPrimary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
            showCheckmark: false,
            onSelected: (_) {
              setState(() => _dayIdx = i);
              _fetchForDay(i);
            },
          );
        },
      ),
    );
  }

  Widget _buildWeatherAndAdviceCard(TripDay day) {
    final loading = _loadingDays.contains(_dayIdx);
    final payload = _cache[_dayIdx];
    final rawWeather = payload?['weather'];
    final tips = (payload?['weatherTips'] as List? ?? const []).whereType<Map>().toList();
    final dateStr = DateFormat('yyyy-MM-dd').format(day.date);
    final city = _cityOf(day);

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.cardLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.wb_sunny_outlined, size: 18, color: AppColors.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${city.isEmpty ? "当日" : city}当地天气 · $dateStr',
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold),
                ),
              ),
              if (loading)
                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ),
          const SizedBox(height: 10),
          if (rawWeather is Map) ...[
            Builder(
              builder: (_) {
                final code = (rawWeather['code'] as num?)?.round() ?? -1;
                final maxT = (rawWeather['max'] as num?)?.round() ?? 0;
                final minT = (rawWeather['min'] as num?)?.round() ?? 0;
                final precip = (rawWeather['precipProb'] as num?)?.round() ?? 0;
                final wind = (rawWeather['windSpeed'] as num?)?.round() ?? 0;
                return Row(
                  children: [
                    Text(DayWeather.wmoEmoji(code), style: const TextStyle(fontSize: 30)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${DayWeather.wmoDesc(code)} · $minT°C ~ $maxT°C',
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '最大降水概率 $precip% · 最大风速 ${wind}km/h',
                            style: const TextStyle(fontSize: 12, color: AppColors.textSub),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
            if (tips.isNotEmpty) ...[
              const SizedBox(height: 10),
              ...tips.map((t) => Container(
                    margin: const EdgeInsets.only(top: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: t['level'] == 'warning'
                          ? const Color(0xFFFFF1EF)
                          : AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '【${t['tag'] ?? '出行建议'}】${t['text'] ?? ''}',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: t['level'] == 'warning'
                            ? const Color(0xFFC0392B)
                            : AppColors.primaryInk,
                      ),
                    ),
                  )),
            ],
          ] else
            Text(
              loading
                  ? '正在获取 Open-Meteo 当日气象预报…'
                  : '该日期超出 16 天气象预报窗口或暂无坐标，不估算天气（临近出发 16 天内自动显示精准预报与穿衣避雨建议）。',
              style: const TextStyle(fontSize: 12, color: AppColors.textSub, height: 1.45),
            ),
        ],
      ),
    );
  }

  Widget _buildSpotExperienceSection(TripDay day) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.cardLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.lightbulb_outline_rounded, size: 18, color: Color(0xFFE58E26)),
              SizedBox(width: 6),
              Text('当日各站游玩经验与避坑笔记', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 4),
          const Text('汇总场馆预约规则、停止入场提醒与你记录的吃玩心得', style: TextStyle(fontSize: 11.5, color: AppColors.textSub)),
          const SizedBox(height: 8),
          if (day.locations.isEmpty)
            const Text('当日暂无站点', style: TextStyle(fontSize: 12, color: AppColors.textSub))
          else
            ...day.locations.map((loc) {
              final tips = _localFallbackSpotTips(loc);
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            loc.name,
                            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () => _editExperienceNote(loc),
                          icon: const Icon(Icons.edit_note_rounded, size: 15),
                          label: Text(
                            loc.experienceNote == null || loc.experienceNote!.isEmpty ? '写经验' : '改经验',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.primary,
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ],
                    ),
                    if (tips.isEmpty)
                      const Text('暂无特别避坑提示，可点击右侧记录你的美食/机位经验', style: TextStyle(fontSize: 11.5, color: AppColors.textSub))
                    else
                      ...tips.map((t) => Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              '· [${t['tag']}] ${t['text']}',
                              style: const TextStyle(fontSize: 12, color: AppColors.textSub, height: 1.4),
                            ),
                          )),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildNearbySection({
    required TripDay day,
    required String title,
    required String subtitle,
    required String listKey,
    required LocationType type,
  }) {
    final loading = _loadingDays.contains(_dayIdx);
    final err = _errors[_dayIdx];
    final items = (_cache[_dayIdx]?[listKey] as List? ?? const []).whereType<Map>().toList();

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.cardLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold)),
          const SizedBox(height: 2),
          Text(subtitle, style: const TextStyle(fontSize: 11.5, color: AppColors.textSub)),
          const SizedBox(height: 10),
          if (loading && items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (items.isEmpty)
            Text(
              err != null
                  ? '暂未连上服务端拉取周边推荐（$err）'
                  : '暂无周边高德实测推荐数据',
              style: const TextStyle(fontSize: 12, color: AppColors.textSub),
            )
          else
            ...items.map((raw) {
              final p = Map<String, dynamic>.from(raw);
              final name = (p['name'] ?? '').toString();
              final rating = p['rating'];
              final cost = p['costPerPerson']?.toString();
              final cat = (p['category'] ?? '').toString();
              final distM = (p['distanceMeters'] as num?)?.round();
              final alreadyInDay = day.locations.any((l) => l.name == name);

              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.cardPlain,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(name, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 3),
                          Text(
                            [
                              if (cat.isNotEmpty) cat,
                              if (rating != null) '评分 $rating',
                              if (cost != null && cost.isNotEmpty) '人均 ¥$cost',
                              if (distM != null && distM > 0) '距锚点 ${(distM / 1000).toStringAsFixed(1)}km',
                            ].join(' · '),
                            style: const TextStyle(fontSize: 11.5, color: AppColors.textSub),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: alreadyInDay ? null : () => _addGuidePoiToDay(day, p, type),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.primary,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        minimumSize: Size.zero,
                      ),
                      child: Text(
                        alreadyInDay ? '已在行程' : '+ 加入当日',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Future<void> _addGuidePoiToDay(
    TripDay day,
    Map<String, dynamic> poi,
    LocationType type,
  ) async {
    final loc = Location(
      name: (poi['name'] ?? '').toString(),
      address: (poi['address'] ?? '').toString(),
      city: (poi['city'] as String?)?.isNotEmpty == true ? poi['city'] as String : _cityOf(day),
      district: poi['district'] as String?,
      latitude: (poi['latitude'] as num?)?.toDouble(),
      longitude: (poi['longitude'] as num?)?.toDouble(),
      type: type,
      stayMinutes: type == LocationType.restaurant ? 75 : 90,
      rating: (poi['rating'] as num?)?.toDouble(),
      cost: poi['costPerPerson']?.toString(),
      openHoursRaw: poi['openHours']?.toString(),
    );

    final list = List<Location>.from(day.locations);
    final hotelIdx = list.lastIndexWhere((l) => l.type == LocationType.hotel);
    if (hotelIdx >= 0) {
      list.insert(hotelIdx, loc);
    } else {
      list.add(loc);
    }
    day.locations = list;
    await context.read<TripProvider>().updateTrip(widget.trip);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已将「${loc.name}」加入第${day.dayNumber}天（返回预览页可一键重算时刻）')),
    );
  }

  Future<void> _editExperienceNote(Location loc) async {
    final ctrl = TextEditingController(text: loc.experienceNote ?? '');
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('「${loc.name}」吃玩与避坑经验', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: ctrl,
          maxLines: 4,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '记录必点招牌菜、最佳拍照机位、停车/预约提醒…',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          if (loc.experienceNote != null && loc.experienceNote!.isNotEmpty)
            TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('清空')),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (saved == null || !mounted) return;
    loc.experienceNote = saved.trim().isEmpty ? null : saved.trim();
    await context.read<TripProvider>().updateTrip(widget.trip);
    if (mounted) setState(() {});
  }
}
