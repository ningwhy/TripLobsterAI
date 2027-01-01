import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design_craft/craft_motion_primitives.dart';
import '../design_craft/craft_sfx.dart';
import '../design_craft/craft_tokens.dart';
import '../models/trip_models.dart';
import '../providers/trip_provider.dart';
import '../theme/octopus_theme.dart';
import '../theme/preview_theme.dart';
import '../utils/itinerary_checker.dart';
import '../utils/itinerary_spring_engine.dart';
import '../utils/ota_deeplink.dart';
import '../utils/scenic_zone_grouper.dart';
import '../utils/element_timeline_engine.dart';
import '../widgets/common/octopus_bottom_sheet.dart';
import '../widgets/timeline/location_element_sheet.dart';
import '../widgets/timeline/transport_edge_sheet.dart';
import 'local_guide_page.dart';
import 'location_search_page.dart';
import 'trip_photo_album_page.dart';

/// 区域内游玩方案二级页
///
/// 承接主时间轴中折叠起来的同一景点区域（如迪士尼小镇内的吃/玩/购），
/// 展示区域内顺序动线、内部步行连接、重复点位一键合并，并可逐点点击进入详情弹窗。
class ZonePlayPlanPage extends StatefulWidget {
  final Trip trip;
  final int dayIndex;
  final String zoneKey;
  final String initialTitle;

  const ZonePlayPlanPage({
    super.key,
    required this.trip,
    required this.dayIndex,
    required this.zoneKey,
    required this.initialTitle,
  });

  @override
  State<ZonePlayPlanPage> createState() => _ZonePlayPlanPageState();
}

class _ZonePlayPlanPageState extends State<ZonePlayPlanPage> {
  bool _scheduleMutated = false;
  bool _recalculating = false;
  String? _dissolvingLocationId;

  TripDay get _day => widget.trip.days[widget.dayIndex];

  List<ItinerarySlot> _resolveCurrentSlots() {
    final result = checkItineraryDay(_day);
    final entries = groupDaySlotsByScenicZone(result.slots);
    for (final e in entries) {
      if (e is ScenicZoneGroup && e.zoneKey == widget.zoneKey) {
        return e.slots;
      }
    }
    // 合并/删除后只剩 1 个点位时仍平滑保留显示，避免突然跳空
    final fallback = result.slots.where((s) {
      final z = extractScenicZone(s.location);
      return z != null && (z.key == widget.zoneKey || z.key.contains(widget.zoneKey) || widget.zoneKey.contains(z.key));
    }).toList();
    return fallback;
  }

  Future<void> _deduplicateZone(List<ItinerarySlot> zoneSlots) async {
    final seenNames = <String>{};
    final removeIds = <String>{};
    for (final s in zoneSlots) {
      final key = normPoiName(s.location.name);
      if (key.isEmpty) continue;
      if (!seenNames.add(key)) {
        removeIds.add(s.location.id);
      }
    }
    if (removeIds.isEmpty) return;

    final provider = context.read<TripProvider>();
    final nextLocs = _day.locations.where((l) => !removeIds.contains(l.id)).toList();
    widget.trip.days[widget.dayIndex] = TripDay(
      id: _day.id,
      date: _day.date,
      dayNumber: _day.dayNumber,
      locations: nextLocs,
    );
    await provider.updateTrip(widget.trip);
    CraftSfx.play(CraftSoundCue.success);
    if (!mounted) return;
    setState(() => _scheduleMutated = true);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已合并 ${removeIds.length} 个重复点位')),
    );
  }

  Future<void> _recalcFromZone() async {
    if (_recalculating) return;
    setState(() => _recalculating = true);
    try {
      final warnings = await context.read<TripProvider>().recalcTripSchedule(
            widget.trip,
            scope: 'trip',
          );
      if (!mounted) return;
      setState(() => _scheduleMutated = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            warnings.isEmpty ? '已重新校准区域及后续交通时刻' : '已校准：${warnings.first}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('校准失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _recalculating = false);
    }
  }

  String? get _zoneCity {
    for (final l in _day.locations) {
      if (l.type != LocationType.home && l.type != LocationType.transport) {
        final c = (l.city ?? '').trim();
        if (c.isNotEmpty) return c;
      }
    }
    return null;
  }

  Future<void> _addSpotToZone(List<ItinerarySlot> zoneSlots) async {
    final result = await Navigator.push<Location>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationSearchPage(
          initialCity: _zoneCity,
          title: '添加到${widget.initialTitle}',
        ),
      ),
    );
    if (result == null || !mounted) return;
    final provider = context.read<TripProvider>();
    // 保留原地址并标注所在区域，确保新加入点位仍归属于当前区域方案
    if (!result.address.contains(widget.initialTitle) && !result.name.contains(widget.zoneKey)) {
      result.address = result.address.trim().isEmpty
          ? widget.initialTitle
          : '${result.address.trim()} · ${widget.initialTitle}';
    }
    result.stayMinutes = result.stayMinutes ?? 60;
    result.transport = Transport(
      type: TransportType.walk,
      scope: TransportScope.intraCity,
      durationMinutes: 5,
    );
    result.transportMinutes = 5;

    final locs = List<Location>.from(_day.locations);
    var insertAt = locs.length;
    if (zoneSlots.isNotEmpty) {
      final lastId = zoneSlots.last.location.id;
      final found = locs.indexWhere((l) => l.id == lastId);
      if (found >= 0) insertAt = found + 1;
    }
    locs.insert(insertAt, result);
    widget.trip.days[widget.dayIndex] = TripDay(
      id: _day.id,
      date: _day.date,
      dayNumber: _day.dayNumber,
      locations: locs,
    );
    await provider.updateTrip(widget.trip);
    CraftSfx.play(CraftSoundCue.success);
    if (!mounted) return;
    setState(() => _scheduleMutated = true);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已添加「${result.name}」到${widget.initialTitle}')),
    );
  }

  Future<void> _openExternal(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未能打开链接，可复制地点名称搜索')),
      );
    }
  }

  Future<void> _openOta(Location loc, String purpose) async {
    final url = OtaDeepLink.build(loc, purpose);
    if (!OtaDeepLink.needsConfirm(purpose)) {
      await _openExternal(url);
      return;
    }
    if (!mounted) return;
    final go = await OctopusBottomSheet.showConfirm(
      context,
      title: OtaDeepLink.confirmTitle(purpose),
      message: OtaDeepLink.confirmText(loc, purpose),
      confirmLabel: '继续跳转',
      cancelLabel: '取消',
      icon: Icons.open_in_new_rounded,
    );
    if (go) await _openExternal(url);
  }

  Future<void> _replaceSpotInZone(Location loc) async {
    final provider = context.read<TripProvider>();
    final picked = await Navigator.push<Location>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationSearchPage(
          initialCity: loc.city ?? _zoneCity,
          title: '更换「${loc.name}」',
        ),
      ),
    );
    if (picked == null || !mounted) return;
    loc.name = picked.name;
    loc.address = picked.address.contains(widget.initialTitle) || picked.name.contains(widget.zoneKey)
        ? picked.address
        : '${picked.address} · ${widget.initialTitle}';
    loc.latitude = picked.latitude;
    loc.longitude = picked.longitude;
    loc.city = picked.city ?? loc.city;
    loc.district = picked.district ?? loc.district;
    loc.type = picked.type;
    loc.clearOpenHoursFacts();
    await provider.updateTrip(widget.trip);
    if (!mounted) return;
    setState(() => _scheduleMutated = true);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已更换为「${picked.name}」')),
    );
  }

  void _openSpotSheet(Location loc) {
    final provider = context.read<TripProvider>();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: CraftPalette.canvas,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => LocationElementSheet(
        location: loc,
        onSaveChanged: () {
          provider.updateTrip(widget.trip);
          if (mounted) setState(() {});
        },
        onNav: () => _openExternal(OtaDeepLink.build(loc, OtaDeepLink.nav)),
        onCtrip: () => _openOta(loc, OtaDeepLink.purposeOf(loc)),
        onMeituan: () => _openOta(loc, OtaDeepLink.meituan),
        onEditStay: () => _editStay(loc),
        onMoveDay: () => _moveToOtherDay(loc),
        onRemove: () => _removeSpot(loc),
        onManualCost: () => _editManualCost(loc),
        onReplace: () => _replaceSpotInZone(loc),
        onOpenDayGuide: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => LocalGuidePage(trip: widget.trip, initialDayIndex: widget.dayIndex),
          ),
        ),
        onOpenPhotos: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => TripPhotoAlbumPage(trip: widget.trip, initialLocationId: loc.id),
          ),
        ),
      ),
    );
  }

  void _editStay(Location loc) {
    final profile = ItinerarySpringEngine.profileFor(loc);
    final options = profile.quickOptions;
    final provider = context.read<TripProvider>();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: CraftPalette.canvas,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${loc.name} · 停留时长',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: CraftPalette.ink),
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: OctopusColors.primarySoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${profile.label} · 经验建议 ${formatDurationMinutes(profile.minMinutes)}–${formatDurationMinutes(profile.maxMinutes)}',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: OctopusColors.primaryInk),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final m in options)
                    ChoiceChip(
                      label: Text(
                        m == profile.normalMinutes && options.length > 1
                            ? '${formatDurationMinutes(m)} · 推荐'
                            : formatDurationMinutes(m),
                      ),
                      selected: loc.stayMinutes == m,
                      selectedColor: PreviewColors.priceGreenBg,
                      backgroundColor: Colors.white,
                      onSelected: (_) async {
                        Navigator.pop(ctx);
                        loc.stayMinutes = m;
                        final idx = _day.locations.indexWhere((l) => l.id == loc.id);
                        if (idx >= 0) {
                          ItinerarySpringEngine.cascadeFromIndex(_day, idx);
                        }
                        await provider.updateTrip(widget.trip);
                        if (mounted) setState(() => _scheduleMutated = true);
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _commitRemoveSpot(Location loc) async {
    final provider = context.read<TripProvider>();
    final curList = List<Location>.from(_day.locations);
    final removedIdx = curList.indexWhere((l) => l.id == loc.id);
    if (removedIdx < 0) {
      if (mounted) setState(() => _dissolvingLocationId = null);
      return;
    }
    curList.removeAt(removedIdx);
    final updatedDay = TripDay(
      id: _day.id,
      date: _day.date,
      dayNumber: _day.dayNumber,
      locations: curList,
    );
    if (curList.isNotEmpty) {
      ItinerarySpringEngine.cascadeFromIndex(
        updatedDay,
        (removedIdx - 1).clamp(0, curList.length - 1),
      );
    }
    widget.trip.days[widget.dayIndex] = updatedDay;
    await provider.updateTrip(widget.trip);
    CraftHaptics.destructive();
    CraftSfx.play(CraftSoundCue.dissolve);
    if (!mounted) return;
    setState(() {
      _dissolvingLocationId = null;
      _scheduleMutated = true;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已移除「${loc.name}」'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () async {
            final restoreList = List<Location>.from(_day.locations);
            final insertAt = removedIdx.clamp(0, restoreList.length);
            restoreList.insert(insertAt, loc);
            final restoredDay = TripDay(
              id: _day.id,
              date: _day.date,
              dayNumber: _day.dayNumber,
              locations: restoreList,
            );
            ItinerarySpringEngine.cascadeFromIndex(restoredDay, insertAt);
            widget.trip.days[widget.dayIndex] = restoredDay;
            await provider.updateTrip(widget.trip);
            if (mounted) {
              setState(() => _scheduleMutated = true);
            }
          },
        ),
      ),
    );
  }

  Future<void> _removeSpot(Location loc) async {
    if (loc.fixed) {
      CraftSfx.play(CraftSoundCue.warning);
      final ok = await OctopusBottomSheet.showConfirm(
        context,
        title: '移除必去点？',
        message: '「${loc.name}」被标记为必去点，确定仍要移除吗？',
        confirmLabel: '确定移除',
        cancelLabel: '取消',
        isDestructive: true,
        icon: Icons.push_pin_rounded,
      );
      if (!ok || !mounted) return;
      loc.fixed = false;
    }
    if (_dissolvingLocationId != null) return;
    setState(() => _dissolvingLocationId = loc.id);
  }

  Future<void> _moveToOtherDay(Location loc) async {
    final days = widget.trip.days;
    final provider = context.read<TripProvider>();
    final targetIdx = await showModalBottomSheet<int>(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('移动到哪一天？', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            for (var i = 0; i < days.length; i++)
              ListTile(
                enabled: i != widget.dayIndex,
                title: Text('第 ${days[i].dayNumber} 天（${days[i].date.month}/${days[i].date.day}）'),
                onTap: () => Navigator.pop(ctx, i),
              ),
          ],
        ),
      ),
    );
    if (targetIdx == null || !mounted) return;
    final fromList = List<Location>.from(days[widget.dayIndex].locations)..removeWhere((l) => l.id == loc.id);
    final toList = List<Location>.from(days[targetIdx].locations)..add(loc);
    days[widget.dayIndex] = TripDay(id: days[widget.dayIndex].id, date: days[widget.dayIndex].date, dayNumber: days[widget.dayIndex].dayNumber, locations: fromList);
    days[targetIdx] = TripDay(id: days[targetIdx].id, date: days[targetIdx].date, dayNumber: days[targetIdx].dayNumber, locations: toList);
    await provider.updateTrip(widget.trip);
    if (mounted) setState(() => _scheduleMutated = true);
  }

  Future<void> _editManualCost(Location loc) async {
    final provider = context.read<TripProvider>();
    final raw = await OctopusBottomSheet.showTextInput(
      context,
      title: '记录实付总金额（元）',
      initialValue: loc.manualCost == null ? '' : '${loc.manualCost}',
      prefixText: '¥ ',
      hintText: '0',
      keyboardType: const TextInputType.numberWithOptions(decimal: false, signed: false),
      confirmLabel: '确定',
      clearLabel: loc.manualCost != null ? '清除' : null,
    );
    if (raw == null || !mounted) return;
    final t = raw.trim();
    loc.manualCost = t.isEmpty ? null : int.tryParse(t);
    await provider.updateTrip(widget.trip);
    if (mounted) setState(() {});
  }

  bool _hasDuplicates(List<ItinerarySlot> slots) {
    final seen = <String>{};
    for (final s in slots) {
      final k = normPoiName(s.location.name);
      if (k.isNotEmpty && !seen.add(k)) return true;
    }
    return false;
  }

  String _typeLabel(LocationType t) => switch (t) {
        LocationType.attraction => '玩',
        LocationType.restaurant => '吃',
        LocationType.shopping => '购',
        LocationType.hotel => '住',
        LocationType.transport => '行',
        LocationType.home => '家',
        LocationType.other => '点',
      };

  Color _typeColor(LocationType t) => switch (t) {
        LocationType.attraction => OctopusColors.primary,
        LocationType.restaurant => const Color(0xFFF28B30),
        LocationType.shopping => const Color(0xFFEC4899),
        LocationType.hotel => const Color(0xFF1EB980),
        LocationType.transport => const Color(0xFFE55D6A),
        LocationType.home => PreviewColors.green2,
        LocationType.other => CraftPalette.inkSub,
      };

  @override
  Widget build(BuildContext context) {
    final zoneSlots = _resolveCurrentSlots();
    final hasDup = _hasDuplicates(zoneSlots);
    final startMin = zoneSlots.isNotEmpty ? zoneSlots.first.arrival : null;
    final endMin = zoneSlots.isNotEmpty ? zoneSlots.last.leave : null;
    final totalMin = (startMin != null && endMin != null && endMin >= startMin)
        ? endMin - startMin
        : zoneSlots.fold<int>(0, (s, e) => s + (e.location.stayMinutes ?? 60));

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _scheduleMutated);
      },
      child: Scaffold(
      backgroundColor: PreviewColors.pageBg,
      appBar: AppBar(
        backgroundColor: PreviewColors.navy,
        foregroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
          onPressed: () => Navigator.pop(context, _scheduleMutated),
        ),
        title: Text(
          '${widget.initialTitle} · 区域方案',
          style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w700),
        ),
        actions: [
          if (_scheduleMutated)
            TextButton.icon(
              onPressed: _recalculating ? null : _recalcFromZone,
              icon: _recalculating
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.sync_rounded, size: 16, color: Colors.white),
              label: Text(
                _recalculating ? '校准中' : '校准时刻',
                style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
      body: zoneSlots.isEmpty
          ? const Center(
              child: Text('该区域内暂无停留点', style: TextStyle(fontSize: 15, color: PreviewColors.sub)),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 32),
              children: [
                // 概览卡
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: PreviewColors.line),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        widget.initialTitle,
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: CraftPalette.ink),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (startMin != null && endMin != null)
                            '${formatClockMinutes(startMin)}–${formatClockMinutes(endMin)}',
                          '共 ${formatDurationMinutes(totalMin)}',
                          '${zoneSlots.length} 个点位',
                        ].join(' · '),
                        style: const TextStyle(fontSize: 13.5, color: PreviewColors.sub),
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        onPressed: () => _openExternal(OtaDeepLink.build(zoneSlots.first.location, OtaDeepLink.nav)),
                        icon: const Icon(Icons.map_rounded, size: 18),
                        label: const Text('高德导航至该区域', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1B8F5E),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ],
                  ),
                ),

                if (hasDup) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF8E1),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFF5D487)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.merge_rounded, size: 18, color: Color(0xFFB26A00)),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            '发现相同店名重复安排',
                            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: Color(0xFF7A4F01)),
                          ),
                        ),
                        TextButton(
                          onPressed: () => _deduplicateZone(zoneSlots),
                          style: TextButton.styleFrom(
                            foregroundColor: OctopusColors.primaryInk,
                            backgroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                          ),
                          child: const Text('一键合并去重', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 16),
                const Padding(
                  padding: EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    '区域内游玩动线',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: CraftPalette.ink),
                  ),
                ),

                for (var idx = 0; idx < zoneSlots.length; idx++) ...[
                  if (idx > 0) _buildInternalConnector(zoneSlots[idx - 1].location, zoneSlots[idx]),
                  _buildSubStopCard(idx + 1, zoneSlots[idx]),
                ],

                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: () => _addSpotToZone(zoneSlots),
                  icon: const Icon(Icons.add_location_alt_outlined, size: 18),
                  label: const Text('添加区域内去处', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: OctopusColors.primaryInk,
                    backgroundColor: Colors.white,
                    side: BorderSide(color: OctopusColors.primary.withValues(alpha: 0.35)),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ],
            ),
    ),
    );
  }

  Future<void> _editInternalEdge(Location prevLoc, Location targetLoc) async {
    final result = await showModalBottomSheet<TransportEdgeEditResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: CraftPalette.canvas,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => TransportEdgeSheet(
        targetLocation: targetLoc,
        previousLocation: prevLoc,
        fallbackFromCity: widget.trip.homeLocation?.city,
        initialBookingStatus: targetLoc.bookingStatus,
        initialVoucherCode: targetLoc.voucherCode,
      ),
    );
    if (result == null || !mounted) return;
    targetLoc.transport = result.transport;
    if (result.transport.durationMinutes != null) {
      targetLoc.transportMinutes = result.transport.durationMinutes;
    }
    // 顺推当日后续时刻
    final locs = _day.locations;
    final locIdx = locs.indexWhere((l) => l.id == targetLoc.id);
    if (locIdx > 0 && result.transport.durationMinutes != null) {
      final prevLeave = parseClockMinutes(locs[locIdx - 1].leaveTime);
      if (prevLeave != null) {
        var curPrevLeave = prevLeave;
        for (var m = locIdx; m < locs.length; m++) {
          final cur = locs[m];
          if (m > locIdx &&
              cur.transport?.scope == TransportScope.intercity &&
              cur.transport?.isFixed == true) {
            break;
          }
          final edgeDur = m == locIdx
              ? result.transport.durationMinutes!
              : (cur.transport?.durationMinutes ?? cur.transportMinutes ?? 0);
          if (cur.transport != null) {
            cur.transport!.departureTime = ElementTimelineEngine.formatHHmm(curPrevLeave);
          }
          final curArr = curPrevLeave + edgeDur;
          if (cur.transport != null) {
            cur.transport!.arrivalTime = ElementTimelineEngine.formatHHmm(curArr);
          }
          cur.arrivalTime = ElementTimelineEngine.formatHHmm(curArr);
          final stay = cur.isBoundaryMirror ? 0 : (cur.stayMinutes ?? 0);
          cur.leaveTime = ElementTimelineEngine.formatHHmm(curArr + stay);
          curPrevLeave = curArr + stay;
        }
      }
    }
    await context.read<TripProvider>().updateTrip(widget.trip);
    if (!mounted) return;
    setState(() => _scheduleMutated = true);
    final durText = result.transport.durationMinutes != null
        ? '（${formatDurationMinutes(result.transport.durationMinutes!)}）'
        : '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已切换为${result.transport.displayName}$durText')),
    );
  }

  Widget _buildInternalConnector(Location prevLoc, ItinerarySlot slot) {
    final edge = slot.location.transport;
    final dur = edge?.durationMinutes ?? slot.location.transportMinutes ?? 3;
    final label = (edge?.type == TransportType.walk || edge == null)
        ? '区域内步行 · ${formatDurationMinutes(dur)}'
        : '${edge.displayName} · ${formatDurationMinutes(dur)}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 4, 0, 4),
      child: Row(
        children: [
          Container(width: 2, height: 22, color: const Color(0xFFD5D9E6)),
          const SizedBox(width: 10),
          InkWell(
            onTap: () => _editInternalEdge(prevLoc, slot.location),
            borderRadius: BorderRadius.circular(999),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: const Color(0xFFD5D9E6)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: const TextStyle(fontSize: 12.5, color: CraftPalette.inkSub, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(width: 2),
                  const Icon(Icons.chevron_right_rounded, size: 15, color: CraftPalette.inkSub),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubStopCard(int stepNo, ItinerarySlot slot) {
    final loc = slot.location;
    final color = _typeColor(loc.type);
    final timeSpan = [
      if (slot.arrival != null) formatClockMinutes(slot.arrival!),
      if (slot.leave != null) formatClockMinutes(slot.leave!),
    ].join('–');
    final meta = <String>[
      if (loc.stayMinutes != null && loc.stayMinutes! > 0) '停留 ${formatDurationMinutes(loc.stayMinutes!)}',
      if (loc.openTime != null && loc.closeTime != null) '${loc.openTime}–${loc.closeTime}',
      if (loc.cost != null && loc.cost!.trim().isNotEmpty)
        loc.cost!.trim().startsWith('¥') ? '人均 ${loc.cost!.trim()}' : '人均 ¥${loc.cost!.trim()}',
    ].join(' · ');

    final card = InkWell(
      onTap: () => _openSpotSheet(loc),
      borderRadius: BorderRadius.circular(15),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: PreviewColors.line),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
              child: Text(
                '$stepNo',
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Colors.white),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          _typeLabel(loc.type),
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          shortSpotName(loc.name, widget.initialTitle),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: CraftPalette.ink),
                        ),
                      ),
                    ],
                  ),
                  if (timeSpan.isNotEmpty || meta.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Text(
                      [if (timeSpan.isNotEmpty) timeSpan, if (meta.isNotEmpty) meta].join(' · '),
                      style: const TextStyle(fontSize: 13, color: PreviewColors.sub),
                    ),
                  ],
                  if (loc.experienceNote != null && loc.experienceNote!.trim().isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Text(
                      loc.experienceNote!.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, color: CraftPalette.inkSub),
                    ),
                  ],
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, size: 19, color: CraftPalette.inkDim),
          ],
        ),
      ),
    );
    return ParticleDissolve(
      key: ValueKey('zone_dissolve_${loc.id}'),
      dissolving: _dissolvingLocationId == loc.id,
      onDissolved: () => _commitRemoveSpot(loc),
      child: Dismissible(
        key: ValueKey('zone_dismiss_${loc.id}'),
        direction: DismissDirection.endToStart,
        confirmDismiss: (_) async {
          if (loc.fixed) {
            CraftSfx.play(CraftSoundCue.warning);
            final ok = await OctopusBottomSheet.showConfirm(
              context,
              title: '移除必去点？',
              message: '「${loc.name}」被标记为必去点，确定仍要移除吗？',
              confirmLabel: '确定移除',
              cancelLabel: '取消',
              isDestructive: true,
              icon: Icons.push_pin_rounded,
            );
            if (!ok) return false;
            loc.fixed = false;
          }
          await _commitRemoveSpot(loc);
          return false;
        },
        background: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          alignment: Alignment.centerRight,
          decoration: BoxDecoration(
            color: CraftPalette.danger,
            borderRadius: BorderRadius.circular(15),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.delete_outline_rounded, color: Colors.white, size: 19),
              SizedBox(width: 4),
              Text('删除', style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w800)),
            ],
          ),
        ),
        child: card,
      ),
    );
  }
}
