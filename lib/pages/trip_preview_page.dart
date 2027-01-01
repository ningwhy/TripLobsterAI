import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/price_quote.dart';
import '../models/schedule_option.dart';
import '../models/trip_models.dart';
import '../models/trip_cost.dart';
import '../services/location_tracker_service.dart';
import '../services/price_repository.dart';
import '../services/price_source.dart';
import '../services/weather_repository.dart';
import '../theme/octopus_theme.dart';
import '../theme/preview_theme.dart';
import '../design_craft/design_craft.dart';
import '../utils/cost_aggregator.dart';
import '../utils/booking_manifest.dart';
import '../utils/date_fix.dart';
import '../utils/day_anchor.dart';
import '../utils/element_timeline_engine.dart';
import '../utils/itinerary_checker.dart';
import '../utils/itinerary_spring_engine.dart';
import '../utils/map_track_builder.dart';
import '../utils/ota_affiliate_center.dart';
import '../utils/ota_deeplink.dart';
import '../utils/scenic_zone_grouper.dart';
import '../providers/trip_provider.dart';
import '../widgets/common/octopus_bottom_sheet.dart';
import '../widgets/map/trip_share_poster_sheet.dart';
import '../widgets/ota/ota_compare_sheet.dart';
import '../widgets/timeline/day_anchor_table.dart';
import '../widgets/timeline/day_cost_bar.dart';
import '../widgets/timeline/day_group_header.dart';
import '../widgets/timeline/day_strip.dart';
import '../widgets/timeline/issue_note.dart';
import '../widgets/timeline/location_card.dart';
import '../widgets/timeline/location_element_sheet.dart';
import '../widgets/timeline/members_bar.dart';
import '../widgets/timeline/overnight_hinge_bridge.dart';
import '../widgets/timeline/price_refresh_bar.dart';
import '../widgets/timeline/preview_top_bar.dart';
import '../widgets/timeline/scenic_zone_card.dart';
import '../widgets/timeline/spring_pace_sheet.dart';
import '../widgets/timeline/timeline_row.dart';
import '../widgets/timeline/transport_connector.dart';
import '../widgets/timeline/transport_edge_sheet.dart';
import 'trip_create_page.dart';
import 'trip_members_page.dart';
import 'trip_map_page.dart';
import 'route_poster_page.dart';
import 'schematic_map_page.dart';
import 'location_search_page.dart';
import 'trip_booking_hub_page.dart';
import 'local_guide_page.dart';
import 'trip_photo_album_page.dart';
import 'zone_play_plan_page.dart';

/// 行程预览：常驻头 + 单个长列表 + 运行时聚合层
///
/// 结构（设计 §1.3 方案 A）：
/// ```
/// Scaffold └ Column
///   ├ PreviewTopBar     (navy 常驻)
///   ├ MembersBar        (成员为空整块隐藏)
///   ├ DayStrip          (常驻，≤7 等分 / >7 横滚)
///   ├ PriceRefreshBar   (常驻)
///   └ Expanded └ NotificationListener └ ListView
///        └ for each day: DayGroupHeader(锚点) + TimelineBlock + DayCostBar
/// ```
///
/// 【裁 1】当日已计价**不取中值**（取中值即估算）；分组尾显完整区间，日期条显下限。
/// 【PR-09】整日无可计价项 → `暂无可计价数据`，**不显示金额、不显示 `¥—`、绝不 `¥0`**。
/// 【M9】首屏 0 次 `/api/planner/prices`；【FX-06a】酒店/景点永久 0 次价格请求。
class TripPreviewPage extends StatefulWidget {
  final Trip trip;
  final bool enableAutoRecalc;
  final List<Map<String, dynamic>>? initialSuggestions;
  final List<String>? initialWarnings;
  final VoidCallback? onBackToAdjustParams;

  const TripPreviewPage({
    super.key,
    required this.trip,
    this.enableAutoRecalc = true,
    this.initialSuggestions,
    this.initialWarnings,
    this.onBackToAdjustParams,
  });

  @override
  State<TripPreviewPage> createState() => _TripPreviewPageState();
}

// 【T04】已删除本页私有的 `_Slot / _slots() / _isConflict()`：
// 时刻重建与可执行性判据统一由 `itinerary_checker.dart` 提供（纯函数、可测、不依赖 context）。
// 保留两套推算逻辑是本次要消除的**第四处死逻辑**（旧判据只读 closeTime 的首段时刻）。

enum _PreviewMode { plan, go, memory }

class _DayStopDragPayload {
  final int dayIndex;
  final String locationId;

  const _DayStopDragPayload({required this.dayIndex, required this.locationId});
}

class _TripPreviewPageState extends State<TripPreviewPage> with TickerProviderStateMixin {
  int _activeDayIndex = 0;
  _PreviewMode? _manualModeOverride;
  bool _recalculating = false;
  bool _needsRecalc = false;
  bool _recalcFailed = false;
  bool _showSyncedBadge = false;
  final Set<int> _restoredSuggestionIndices = {};
  String? _draggingLocationId;
  String? _hoverTargetLocationId;
  late final AnimationController _autoRecalcCtrl;
  late final AnimationController _syncedBadgeCtrl;
  String? _dissolvingLocationId;
  final LocationTrackerSource _locationTracker = const NativeLocationTrackerSource();
  LocationPermissionStatus _locationPermission = LocationPermissionStatus.notDetermined;
  bool _locating = false;
  String _locationStatusMsg = '';
  Timer? _gpsPollTimer;
  late final ScrollController _scrollController;
  final ScrollController _dayStripController = ScrollController();
  final GlobalKey _listKey = GlobalKey();
  late DayAnchorTable _anchor;

  late final WeatherRepository _weather;
  late final PriceRepository _prices;

  /// 价格数据源（PR-10）：语义与乘数全在这里，页面与聚合器都不含数据源语义。
  /// 将来切 OTA 只改这一行为 `OtaLivePriceSource()`。
  final PriceSource _priceSource = const AmapReferencePriceSource();

  /// 按行程起止日期自动推导当前状态（行前=规划、行中=出行、行后=回忆），支持在「⋯」菜单手动覆盖
  _PreviewMode get _autoMode {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final start = DateTime(widget.trip.startDate.year, widget.trip.startDate.month, widget.trip.startDate.day);
    final end = DateTime(widget.trip.endDate.year, widget.trip.endDate.month, widget.trip.endDate.day);
    if (today.isBefore(start)) return _PreviewMode.plan;
    if (today.isAfter(end)) return _PreviewMode.memory;
    return _PreviewMode.go;
  }

  _PreviewMode get _mode => _manualModeOverride ?? _autoMode;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _weather = WeatherRepository();
    _prices = PriceRepository(source: _priceSource);
    _prices.addListener(_onPricesChanged);
    _weather.addListener(_onWeatherChanged);
    _anchor = DayAnchorTable(dayCount: _days.length);
    _autoRecalcCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted && _needsRecalc && !_recalculating) {
          _recalcSchedule(silentSuccess: true);
        }
      });
    _syncedBadgeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _showSyncedBadge = false);
        }
      });
    // 天气并发预取（不阻塞首屏）；若今天处于行程中，自动探测定位权限
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _weather.prefetch(_days);
      _scheduleMeasure();
      if (_mode == _PreviewMode.go) {
        _bootstrapLiveGps();
      }
    });
  }

  @override
  void dispose() {
    _gpsPollTimer?.cancel();
    _autoRecalcCtrl.dispose();
    _syncedBadgeCtrl.dispose();
    _prices.removeListener(_onPricesChanged);
    _weather.removeListener(_onWeatherChanged);
    _scrollController.dispose();
    _dayStripController.dispose();
    super.dispose();
  }

  void _onPricesChanged() {
    if (!mounted) return;
    setState(_anchor.markDirty); // 价格徽章改变卡片高度 → 偏移表失效，下一帧重测
  }

  void _onWeatherChanged() {
    if (!mounted) return;
    setState(_anchor.markDirty);
  }

  bool _measureAnchorsNow() {
    final ctx = _listKey.currentContext;
    if (ctx == null || !_scrollController.hasClients) return false;
    final box = ctx.findRenderObject();
    if (box is! RenderBox) return false;
    _anchor.measure(box, _scrollController.position);
    return _anchor.offsetOf(_activeDayIndex) != null;
  }

  void _scheduleMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _measureAnchorsNow();
    });
  }

  // ---------------- 数据 ----------------

  /// 展示用天列表：先做 FX-04 存量日期校正（**不写库**，用户编辑时才写回）
  List<TripDay> get _days {
    final trip = widget.trip;
    if (trip.days.isEmpty) {
      return List<TripDay>.generate(
        3,
        (i) => TripDay(
          date: trip.startDate.add(Duration(days: i)),
          dayNumber: i + 1,
          locations: const [],
        ),
      );
    }
    return DateFix.corrected(trip);
  }

  /// 用户任一次编辑时把校正后的日期写回（FX-04）
  void _persistDays(List<TripDay> days) {
    widget.trip.days = days;
  }

  /// 当日聚合（每次 build 现算，不落库 —— PRD TL-07）
  ///
  /// 乘法与"哪些类型可计价"全部由 `_priceSource` 决定，聚合器只做区间相加。
  DayCost _costOf(TripDay day) =>
      CostAggregator.aggregateDay(day, widget.trip, _prices.snapshot, _priceSource);

  PriceQuote? _quoteOf(Location loc) =>
      _prices.snapshot[PriceRepositoryKey.of(loc.city, loc.name)];

  // ---------------- 交互 ----------------

  void _onDayTap(int i) {
    setState(() => _activeDayIndex = i); // 立即高亮，不等动画
    _centerDayStripCell(i); // >7 天横滚模式：选中格滚到中间
    _scrollToDay(i);
  }

  Future<void> _scrollToDay(int i) async {
    if (!_scrollController.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToDay(i);
      });
      return;
    }
    _anchor.isProgrammatic = true;
    _measureAnchorsNow();
    double? target = _anchor.targetFor(i);

    // 超长行程（超出 cacheExtent）渐进挂载目标分组头后再精确滚动
    for (var step = 0; step < 8 && mounted && target == null && _scrollController.hasClients; step++) {
      final pos = _scrollController.position;
      final next = (pos.pixels + pos.viewportDimension * 1.5).clamp(0.0, pos.maxScrollExtent);
      if ((next - pos.pixels).abs() < 1.0) break;
      _scrollController.jumpTo(next);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      _measureAnchorsNow();
      target = _anchor.targetFor(i);
    }

    if (mounted && _scrollController.hasClients) {
      final maxExt = _scrollController.position.maxScrollExtent;
      final clamped = (target ?? maxExt).clamp(0.0, maxExt);
      await _scrollController.animateTo(
        clamped,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
      if (!mounted) return;
      _measureAnchorsNow();
    }
    // 动画结束后直接复位抑制标记，不再用 activeIndex 反向覆盖用户点击的末日高亮
    _anchor.isProgrammatic = false;
  }

  /// 【横滚接线】>7 天时把选中格横向居中（PM 规格：`animateTo`，300ms）。
  ///
  /// `DayAnchor.centeredScrollOffset` 内已做首/末格钳制（负 → 0，超 → maxScroll），
  /// 故这里只需取真实视口宽与最大滚动量，不用自己判边界。
  ///
  /// 此前 `DayAnchor.centeredScrollOffset` 是**零调用点**的死代码
  /// （`_dayStripController` 只声明/dispose/传入，从未被驱动）。
  void _centerDayStripCell(int i) {
    final c = _dayStripController;
    if (!c.hasClients) return;
    final pos = c.position;
    // 视口尺寸未就绪时不猜，避免用错宽度把选中格推出屏幕
    if (!pos.hasViewportDimension || !pos.hasContentDimensions) return;

    final offset = DayAnchor.centeredScrollOffset(
      index: i,
      count: _days.length,
      cellWidth: DayStrip.cellWidth,
      viewportWidth: pos.viewportDimension,
      maxScroll: pos.maxScrollExtent,
    );
    // 已在目标位置就不动画，避免每次点击都触发一次无谓的横向滚动
    if ((c.offset - offset).abs() < 0.5) return;
    c.animateTo(
      offset,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  bool _onScroll(ScrollNotification n) {
    if (_anchor.isDirty) _scheduleMeasure();
    if (_anchor.isProgrammatic) return false; // 程序化滚动期间不抢高亮
    if (!_scrollController.hasClients) return false;
    final idx = _anchor.activeIndex(_scrollController.offset);
    if (idx != _activeDayIndex) setState(() => _activeDayIndex = idx);
    return false;
  }

  /// 行程级副标题：出发日期 + 总天数。
  ///
  /// 【TL-10 回归】旧版预览页顶部有「出发日期」元信息卡，重写时整条掉了，此处补回。
  /// 分组头虽有每天日期，但行程级出发日与天数是另一回事——用户核对"这趟行程
  /// 拿对了没"看的是出发日，不是其中某一天。
  String get _tripSubtitle {
    final d = widget.trip.startDate;
    return '${d.month}月${d.day}日 · ${widget.trip.totalDays}天';
  }

  // ---------------- build ----------------

  @override
  Widget build(BuildContext context) {
    final days = _days;
    if (_activeDayIndex >= days.length) _activeDayIndex = 0;
    if (_anchor.dayCount != days.length) {
      _anchor = DayAnchorTable(dayCount: days.length);
      _scheduleMeasure();
    }

    // 【三态】单值不带 `≥`、真区间带 `≥`、无数据 `—`；必须传 high，否则退化成单值。
    // ⚠️ 每 day 只算一次：`_costOf` 会跑一遍全量聚合，重复调用是 O(n²)。
    final dayCosts = days.map(_costOf).toList();
    final costTexts = dayCosts
        .map((c) => CostAggregator.lowerBoundText(c.low, c.high))
        .toList();
    final hasHome = days
        .map((d) => d.locations.any((l) => l.type == LocationType.home))
        .toList();
    final activeDay = days[_activeDayIndex];
    final activeTimeline = ElementTimelineEngine.buildDayTimeline(activeDay);

    final hasNetworkPriceSource = widget.trip.allLocations
        .any((l) => _priceSource.supports(l) && _priceSource.needsNetwork(l));
    return Scaffold(
      backgroundColor: PreviewColors.pageBg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            PreviewTopBar(
              title: widget.trip.name,
              onBack: () => Navigator.of(context).maybePop(),
              onMore: _showMoreMenu,
              recalculating: _recalculating,
              subtitle: _tripSubtitle,
            ),
            if (widget.trip.members.isNotEmpty)
              MembersBar(
                trip: widget.trip,
                onInvite: _onInvite,
                onTap: _openMembers,
              ),
            Container(
              color: PreviewColors.navy,
              padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
              child: DayStrip(
                days: days,
                activeIndex: _activeDayIndex,
                costTexts: costTexts,
                hasHome: hasHome,
                onTap: _onDayTap,
                scrollController: days.length > 7 ? _dayStripController : null,
              ),
            ),
            if (_mode == _PreviewMode.go) _buildLiveModePanel(activeDay, activeTimeline),
            if (_mode == _PreviewMode.memory) _buildMemoryModePanel(activeTimeline),
            _buildUnifiedStatusCapsuleBar(),
            if (hasNetworkPriceSource)
              PriceRefreshBar(
                loading: _prices.isLoading,
                enabled: hasNetworkPriceSource,
                status: _prices.refreshStatus.isNotEmpty
                    ? _prices.refreshStatus
                    : PreviewStrings.priceOfflineNote,
                onRefresh: _refreshPrices,
              ),
            Expanded(
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScroll,
                child: ListView(
                  key: _listKey,
                  controller: _scrollController,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(12000),
                  padding: const EdgeInsets.fromLTRB(0, 0, 0, 96),
                  children: [
                    for (var i = 0; i < days.length; i++) _buildDaySection(i, days[i], days),
                    _buildTripCostFooter(days),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: GooeyActionMenu(
        primaryColor: OctopusColors.primary,
        secondaryColor: OctopusColors.primaryDeep,
        items: [
          GooeyActionItem(
            icon: Icons.map_rounded,
            label: '路线图',
            color: const Color(0xFF3B82F6),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => TripMapPage(trip: widget.trip)),
            ),
          ),
          GooeyActionItem(
            icon: Icons.add_location_alt_rounded,
            label: '加站点',
            color: PreviewColors.teal,
            onTap: () => _addLocationToDay(dayIndex: _activeDayIndex),
          ),
        ],
      ),
    );
  }

  Widget _buildDaySection(int index, TripDay day, List<TripDay> allDays) {
    // 【T04】当日只算一次校验结果与双轨时间轴视图：避免 build 内重复计算。
    final result = checkItineraryDay(day);
    final timeline = ElementTimelineEngine.buildDayTimeline(day);
    final slots = result.slots;
    final isTripStartDay = day.dayNumber == 1;
    final isLive = _mode == _PreviewMode.go;
    final isMemory = _mode == _PreviewMode.memory;

    final rows = <Widget>[];
    final entries = groupDaySlotsByScenicZone(slots);
    for (var ei = 0; ei < entries.length; ei++) {
      final entry = entries[ei];
      if (entry is ScenicZoneGroup) {
        final incoming = entry.incomingTransport;
        if (incoming != null) {
          final firstLoc = entry.firstLocation;
          final lineView = timeline.lineViewFor(incoming.id);
          rows.add(
            TransportConnector(
              transport: incoming,
              dualTrackView: lineView,
              isLiveMode: isLive,
              isMemoryMode: isMemory,
              onTap: () => _editTransportEdge(firstLoc),
              onOpenPhotos: incoming.photoIds.isNotEmpty
                  ? () => _openPhotoAlbum(initialTransportId: incoming.id)
                  : null,
              onRecordActual: isLive ? () => _recordLineActualTime(day, firstLoc, incoming) : null,
            ),
          );
        }
        rows.add(
          TimelineRow(
            timeText: _clockText(entry.startMinutes),
            dotColor: OctopusColors.primary,
            child: ScenicZoneCard(
              group: entry,
              arrivalText: _clockText(entry.startMinutes),
              leaveText: _clockText(entry.endMinutes),
              hasBlockingIssue: entry.hasBlockingIssue(result),
              onTap: () => _openZonePlayPlan(index, entry),
            ),
          ),
        );
        rows.add(const SizedBox(height: 7));
        continue;
      }

      final s = (entry as SingleSlotEntry).slot;
      final loc = s.location;
      final pointView = timeline.pointViewFor(loc.id);
      // 独立的「线」组件：在目标点之前显式呈现跨城大交通卡或同城转场胶囊，点击可直接编辑班次/交通方式
      if (loc.transport != null) {
        final edge = loc.transport!;
        final lineView = timeline.lineViewFor(edge.id);
        rows.add(
          TransportConnector(
            transport: edge,
            dualTrackView: lineView,
            isLiveMode: isLive,
            isMemoryMode: isMemory,
            onTap: () => _editTransportEdge(loc),
            onOpenPhotos: edge.photoIds.isNotEmpty
                ? () => _openPhotoAlbum(initialTransportId: edge.id)
                : null,
            onRecordActual: isLive ? () => _recordLineActualTime(day, loc, edge) : null,
          ),
        );
      }
      final isActiveLiveStop = isLive &&
          !loc.isBoundaryMirror &&
          loc.actualArrivalTime != null &&
          loc.actualLeaveTime == null;
      final cardWidget = loc.isBoundaryMirror
          ? _buildBoundaryAnchorPill(loc)
          : LocationCard(
        location: loc,
        arrivalText: _clockText(s.arrival),
        leaveText: _clockText(s.leave),
        quote: _quoteOf(loc),
        // 酒店/景点本轮无价格源 → 不渲染徽章（渲染出来必然是"暂无参考价"，是噪音）
        showPrice: _priceSource.supports(loc),
        // 该地点的唯一主问题（去重已在 checker 内完成）
        issue: primaryIssueForLocation(result, loc.id),
        onTap: () => _showLocationSheet(loc),
        onOta: () => _openOta(loc),
        onEditStay: () => _editStay(loc),
        onRemove: () => _removeLocation(loc),
        // 【TL-10 回归】旧版判据是「过滤掉自己之后还有候选」，不是「原始长度 > 1」。
        // 当 hotelCandidates 里不含当前酒店时，旧版能换、新版会误判为不能换。
        onSwitchHotel:
            loc.type == LocationType.hotel &&
                    (loc.hotelCandidates ?? const <Map<String, dynamic>>[])
                        .where((c) => c['name'] != loc.name)
                        .isNotEmpty
                ? () => _showHotelSwitch(loc)
                : null,
        // 手填补录：**不受 supports() 限制** —— 酒店/景点恰恰最需要它
        onManualCost: () => _editManualCost(loc),
        onEditExperience: () => _editExperienceNote(loc),
        onOpenPhotos: () => _openPhotoAlbum(initialLocationId: loc.id),
        // 乘数唯一出口（PR-10）：票价 `¥553×2` 用它，widget 不自己算人数
        peopleCount: _priceSource.peopleCount(widget.trip),
        dualTrackView: pointView,
        isLiveMode: isLive,
        isMemoryMode: isMemory,
        onRecordArrival: isLive ? () => _recordPointActualTime(day, loc, isArrival: true) : null,
        onRecordLeave: isLive && !loc.isBoundaryMirror
            ? () => _recordPointActualTime(day, loc, isArrival: false)
            : null,
        concise: true,
        showDragHandle: _isDraggableStop(loc),
      );
      final canSwipeDelete = !loc.isBoundaryMirror && !loc.isAutoAdded && loc.type != LocationType.transport;
      final canDrag = _isDraggableStop(loc);
      final isDraggingThis = _draggingLocationId == loc.id;
      final isHoverTarget = _hoverTargetLocationId == loc.id;
      final timelineRowWidget = Opacity(
        opacity: isDraggingThis ? 0.35 : 1.0,
        child: TimelineRow(
          // ⛔ 不用 `% 1440` 后再显示：跨午夜时 1470 分钟要显示"次日 00:30"，
          //    绕回成 00:30 会让用户以为当天凌晨就结束了（CH-04 的意义正在于此）。
          timeText: _clockText(
            (isLive || isMemory) && pointView?.actualArrive != null
                ? pointView!.actualArrive
                : (isLive && pointView?.effectiveArrive != null
                    ? pointView!.effectiveArrive
                    : s.arrival),
          ),
          dotColor: TimelineRow.dotColorOf(loc, isTripStart: isTripStartDay && ei == 0),
          child: isActiveLiveStop
              ? BorderBeamCard(
                  borderRadius: 12,
                  strokeWidth: 1.6,
                  primaryColor: OctopusColors.primary,
                  secondaryColor: CraftPalette.beamSecondary,
                  child: cardWidget,
                )
              : cardWidget,
        ),
      );
      Widget stopRowWidget = ParticleDissolve(
        key: ValueKey('dissolve_${loc.id}'),
        dissolving: _dissolvingLocationId == loc.id,
        onDissolved: () => _commitRemoveLocation(loc),
        child: canSwipeDelete
            ? Dismissible(
                key: ValueKey('dismiss_${loc.id}'),
                direction: DismissDirection.endToStart,
                confirmDismiss: (_) async {
                  if (loc.fixed) {
                    final ok = await _confirmRemoveFixed(loc);
                    if (!ok) return false;
                  }
                  await _commitRemoveLocation(loc);
                  return false; // 由 _commitRemoveLocation 驱动受控更新与撤销
                },
                background: Container(
                  margin: const EdgeInsets.fromLTRB(56, 0, 12, 0),
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  alignment: Alignment.centerRight,
                  decoration: BoxDecoration(
                    color: CraftPalette.danger,
                    borderRadius: BorderRadius.circular(16),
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
                child: timelineRowWidget,
              )
            : timelineRowWidget,
      );
      if (canDrag) {
        final baseStopRow = stopRowWidget;
        stopRowWidget = DragTarget<_DayStopDragPayload>(
          onWillAcceptWithDetails: (details) {
            final d = details.data;
            final ok = d.dayIndex == index && _canDragBetween(day, d.locationId, loc.id);
            if (ok && _hoverTargetLocationId != loc.id) {
              CraftHaptics.selection();
              setState(() => _hoverTargetLocationId = loc.id);
            }
            return ok;
          },
          onLeave: (_) {
            if (_hoverTargetLocationId == loc.id) {
              setState(() => _hoverTargetLocationId = null);
            }
          },
          onAcceptWithDetails: (details) {
            setState(() {
              _hoverTargetLocationId = null;
              _draggingLocationId = null;
            });
            _dragMoveStopWithinDay(index, details.data.locationId, loc.id);
          },
          builder: (context, _, __) {
            final draggable = LongPressDraggable<_DayStopDragPayload>(
              key: ValueKey('drag_stop_${loc.id}'),
              data: _DayStopDragPayload(dayIndex: index, locationId: loc.id),
              delay: const Duration(milliseconds: 340),
              axis: Axis.vertical,
              onDragStarted: () {
                CraftHaptics.medium();
                setState(() => _draggingLocationId = loc.id);
              },
              onDragEnd: (_) {
                if (mounted) {
                  setState(() {
                    _draggingLocationId = null;
                    _hoverTargetLocationId = null;
                  });
                }
              },
              onDraggableCanceled: (_, __) {
                if (mounted) {
                  setState(() {
                    _draggingLocationId = null;
                    _hoverTargetLocationId = null;
                  });
                }
              },
              feedback: Material(
                elevation: 10,
                borderRadius: BorderRadius.circular(16),
                color: Colors.transparent,
                child: SizedBox(
                  width: (MediaQuery.sizeOf(context).width - 80).clamp(220.0, 420.0),
                  child: Opacity(
                    opacity: 0.94,
                    child: cardWidget,
                  ),
                ),
              ),
              child: baseStopRow,
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isHoverTarget)
                  Container(
                    height: 3.5,
                    margin: const EdgeInsets.fromLTRB(80, 0, 12, 4),
                    decoration: BoxDecoration(
                      color: OctopusColors.primary,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                draggable,
              ],
            );
          },
        );
      }
      rows.add(stopRowWidget);
      rows.add(const SizedBox(height: 7));
    }

    // 跨天住宿铰链桥：连接当日 nightStay 酒店与次晨 dayStart 酒店
    OvernightHingeBridge? bridge;
    if (index + 1 < allDays.length) {
      final nextDay = allDays[index + 1];
      Location? nightHotel;
      for (var i = day.locations.length - 1; i >= 0; i--) {
        final l = day.locations[i];
        if (l.type == LocationType.hotel && !l.isDayStartAnchor) {
          nightHotel = l;
          break;
        }
      }
      if (nightHotel != null) {
        final nextFirst = nextDay.locations.isNotEmpty ? nextDay.locations.first : null;
        bridge = OvernightHingeBridge(
          fromDayNumber: day.dayNumber,
          toDayNumber: nextDay.dayNumber,
          hotelName: nightHotel.name,
          nextStartTime: nextFirst?.arrivalTime,
        );
      }
    }

    return Column(
      key: _anchor.keys[index],
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DayGroupHeader(
          day: day,
          weather: _weather.peek(day),
          weatherLoading: _weather.isPending(day),
          onTuneSpring: () => _openSpringSheet(index),
          onAddSpot: () => _addLocationToDay(dayIndex: index),
        ),
        // 日级摘要内联在此（不新增组件、不新增页面）：
        // 阻塞摘要 → 提醒计数 → CH-09 灰字；完全无问题时**零高度**。
        _buildDaySummary(result),
        if (slots.isEmpty)
          _buildEmptyDay()
        else
          TimelineBlock(rows: rows),
        DayCostBar(cost: _costOf(day)),
        if (bridge != null) bridge,
      ],
    );
  }

  /// 时刻文本；时刻未知（时间链无锚）时返回空串，**不显示 00:00 之类的假值**。
  String _clockText(int? minutes) =>
      minutes == null ? '' : formatClockMinutes(minutes);

  /// 日级摘要（T04）
  ///
  /// 规则（设计 §1.4）：
  /// - 有阻塞 → 只显示阻塞摘要（**不叠加**提醒计数，避免"3 条"这种需要心算的数字）；
  /// - 无阻塞有提醒 → 显示提醒计数；
  /// - CH-09 灰字**始终**是最后一行（它是"没校验"的声明，不是问题）；
  /// - 完全无问题 → `SizedBox.shrink()`（零高度）。
  ///
  /// ⛔ **不渲染「已校验通过」**：没有提示只表示本设计列出的规则未触发，
  ///    不代表现实行程得到保证（设计 §1.6 语义第五问）。
  Widget _buildDaySummary(DayCheckResult result) {
    // 极简模式：只在存在真实冲突（blocking）或紧迫提醒（reminder）时提示，不再每天堆砌长灰字 CH-09
    if (result.blockingCount == 0 && result.reminderCount == 0) {
      return const SizedBox.shrink();
    }

    final rows = <Widget>[];
    if (result.blockingCount > 0) {
      rows.add(
        IssueNote(
          severity: IssueSeverity.blocking,
          text: '${PreviewStrings.daySummaryBlocking}（${result.blockingCount} 处）',
        ),
      );
    } else if (result.reminderCount > 0) {
      rows.add(
        IssueNote(
          severity: IssueSeverity.reminder,
          text: PreviewStrings.daySummaryReminder(result.reminderCount),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      ),
    );
  }

  /// 行程级费用出口：
  /// - 有 `stats.cost` → 独立小卡（items + total + note + 口径冲突说明）【裁 2】
  /// - 无 → 行程"可归集合计"（仅卡片可归集价格），明写未含油电过路
  ///
  /// ⚠️ **标题语义修订（2026-10-10 外部评审 P0）**
  ///
  /// 原标题 `全行程已计价` 会被读成"整趟旅行的费用已全部核算"，
  /// 而本卡实际只累加**卡片级可归集价格**（餐饮 + 交通班次），
  /// **酒店与门票完全不在内**——酒店通常占每日花费 40~60%。
  ///
  /// 注意区分：这**不是**「页面在骗人」（常驻副行已明示口径 `含 餐饮·交通 ｜ 未含：酒店 · 门票`），
  /// 而是**标题这个 7 字短语自身携带了错误含义**。用户扫一眼标题就走，副行拦不住。
  /// 因此修法是**改标题语义**，不是删卡——副行的诚实披露有独立价值，删了才是真损失。
  ///
  /// 【三铁律 3】只锁定「当日已计价」不得改回「当日合计」；本卡标题不在其列，
  /// 且本修订的方向与铁律一致（**让标题更弱、更准**，不是更强）。
  Widget _buildTripCostFooter(List<TripDay> days) {
    final stats = widget.trip.statsCost;
    if (stats != null) return _buildStatsCostCard(stats);

    var low = 0;
    var high = 0;
    var missing = 0;
    for (final d in days) {
      final c = _costOf(d);
      low += c.low;
      high += c.high;
      missing += c.missingCount;
    }
    final isEmptyAmount = low == 0 && high == 0;
    final amount = isEmptyAmount
        ? PreviewStrings.dayCostEmpty
        : (low == high
            ? '¥${CostAggregator.fmtAmount(low)}'
            : '¥${CostAggregator.fmtAmount(low)}–${CostAggregator.fmtAmount(high)}');

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: PreviewColors.cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: PreviewColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.account_balance_wallet_outlined, size: 16, color: PreviewColors.green2),
              const SizedBox(width: 6),
              const Text('已计入部分费用', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: PreviewColors.ink)),
              const Spacer(),
              // 空态不出金额（不显示 ¥0、不显示 ¥—）
              if (isEmptyAmount)
                Flexible(child: Text(amount, style: PreviewText.costLabel))
              else
                Text(amount, style: PreviewText.costNum),
            ],
          ),
          const SizedBox(height: 6),
          // 【常驻副行】与分组尾同一口径文案，**空态也必须显示**（诚实性承载点）
          Text(
            '${PreviewStrings.priceScope}${missing > 0 ? ' · $missing 项未取到价' : ''}',
            style: PreviewText.costLabel,
          ),
        ],
      ),
    );
  }

  /// 【裁 2 / M6】`stats.cost` 与「当日已计价」**并列**展示，卡面明写口径不同、不可相加
  Widget _buildStatsCostCard(TripCost stats) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: PreviewColors.cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: PreviewColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.account_balance_wallet_outlined, size: 16, color: PreviewColors.green2),
              const SizedBox(width: 6),
              const Text('费用预估（服务端口径）',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: PreviewColors.ink)),
              const Spacer(),
              Text('¥${CostAggregator.fmtAmount(stats.total)}', style: PreviewText.costNum),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: stats.sortedItems
                .map((e) => Text('${e.key} ¥${CostAggregator.fmtAmount(e.value)}', style: PreviewText.costLabel))
                .toList(),
          ),
          if (stats.note != null && stats.note!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(stats.note!, style: PreviewText.costLabel),
          ],
          const SizedBox(height: 6),
          // 【常驻副行】与分组尾同口径：本卡**只含服务端那几项**，不含餐饮/交通参考价。
          // 明写出来，避免用户把它与「当日已计价」当成同一口径相加。
          const Text(PreviewStrings.priceScope, style: PreviewText.costLabel),
          const SizedBox(height: 6),
          const Text(TripCost.scopeConflictNote,
              style: TextStyle(fontSize: 11, color: PreviewColors.priceRedText)),
        ],
      ),
    );
  }

  Widget _buildEmptyDay() {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      padding: const EdgeInsets.symmetric(vertical: 28),
      decoration: BoxDecoration(
        color: PreviewColors.cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: PreviewColors.line),
      ),
      child: Column(
        children: [
          const Icon(Icons.calendar_month_outlined, size: 36, color: PreviewColors.dim),
          const SizedBox(height: 8),
          const Text('这一天还没有安排', style: TextStyle(fontSize: 13, color: PreviewColors.sub)),
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: () => _addLocationToDay(dayIndex: _activeDayIndex),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('添加地点'),
            style: TextButton.styleFrom(foregroundColor: PreviewColors.green2),
          ),
        ],
      ),
    );
  }

  // ---------------- 业务动作 ----------------

  Future<void> _refreshPrices() async {
    await _prices.refreshTrip(widget.trip);
  }

  void _onInvite() {
    _openMembers();
  }

  /// 打开成员管理页：按 id 从 TripProvider 读真实成员，⛔ 不带示例数据。
  /// `PreviewStrings.inviteTodo` 常量保留（其他位置/后续接入仍可引用），此处不再用占位 SnackBar。
  void _openMembers() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => TripMembersPage(tripId: widget.trip.id),
      ),
    );
  }

  /// 进入完整编辑页（T04：await 返回后重算可执行性提示）
  ///
  /// ⛔ async 纪律：**第一个 await 之前**捕获 Provider；await 之后先
  ///    `if (!mounted) return;` 再用 context / setState。
  ///
  /// 编辑页会改日期、改顺序、挪动地点 —— 返回后**必须**重建锚点表并触发重算，
  /// 否则用户看到的是编辑前的提示（比没有提示更糟：他会以为改了没用）。
  Future<void> _openEdit() async {
    final provider = context.read<TripProvider>();
    provider.setCurrentTrip(widget.trip);
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => TripCreatePage(trip: widget.trip, initialStep: 2)),
    );
    if (!mounted) return;
    setState(_anchor.markDirty);
  }

  Future<void> _saveTrip() async {
    final provider = context.read<TripProvider>();
    await provider.updateTrip(widget.trip);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('行程已保存')));
  }

  String? _inferCityForDay(TripDay day) {
    for (final l in day.locations) {
      if (l.type != LocationType.home && l.type != LocationType.transport) {
        final c = (l.city ?? '').trim();
        if (c.isNotEmpty) return c;
      }
    }
    for (final l in widget.trip.allLocations) {
      if (l.type != LocationType.home && l.type != LocationType.transport) {
        final c = (l.city ?? '').trim();
        if (c.isNotEmpty) return c;
      }
    }
    return null;
  }

  static double _approxKm(Location a, Location b) {
    final lat1 = a.latitude;
    final lon1 = a.longitude;
    final lat2 = b.latitude;
    final lon2 = b.longitude;
    if (lat1 == null || lon1 == null || lat2 == null || lon2 == null) return 4.0;
    const r = 6371.0;
    final dLat = (lat2 - lat1) * math.pi / 180;
    final dLon = (lon2 - lon1) * math.pi / 180;
    final s = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180) *
            math.cos(lat2 * math.pi / 180) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return r * 2 * math.atan2(math.sqrt(s), math.sqrt(1 - s));
  }

  Transport _makeEstimatedIntraEdge(Location? prev, Location target) {
    final km = prev != null ? _approxKm(prev, target) : 4.0;
    final isDrive = widget.trip.tripMode != TripMode.pureTransit;
    if (km < 1.1 && !isDrive) {
      final mins = (km * 13).round().clamp(4, 25);
      return Transport(
        type: TransportType.walk,
        scope: TransportScope.intraCity,
        durationMinutes: mins,
        distance: (km * 1000).roundToDouble(),
        routeSummary: '步行约 ${(km * 1000).round()}米',
      );
    }
    final type = isDrive ? TransportType.selfDrive : TransportType.subway;
    final mins = isDrive
        ? ((km / 34) * 60 + 6).round().clamp(8, 120)
        : ((km / 24) * 60 + 12).round().clamp(10, 120);
    return Transport(
      type: type,
      scope: TransportScope.intraCity,
      durationMinutes: mins,
      distance: (km * 1000).roundToDouble(),
      routeSummary: '${isDrive ? "驾车" : "公共交通"}约 ${km.toStringAsFixed(1)}km',
    );
  }

  void _cascadeLocalDayTimings(TripDay day, {int fromIndex = 0}) {
    final locs = day.locations;
    if (locs.isEmpty) return;
    var startIdx = fromIndex.clamp(0, locs.length - 1);
    int? curLeave;
    if (startIdx == 0) {
      final first = locs.first;
      final baseArr = parseClockMinutes(first.arrivalTime) ?? 540;
      first.arrivalTime ??= ElementTimelineEngine.formatHHmm(baseArr);
      final stay = first.isBoundaryMirror ? 0 : (first.stayMinutes ?? 60);
      first.leaveTime = ElementTimelineEngine.formatHHmm(baseArr + stay);
      curLeave = baseArr + stay;
      startIdx = 1;
    } else {
      curLeave = parseClockMinutes(locs[startIdx - 1].leaveTime) ??
          parseClockMinutes(locs[startIdx - 1].arrivalTime) ??
          540;
    }

    for (var m = startIdx; m < locs.length; m++) {
      final cur = locs[m];
      if (cur.transport?.scope == TransportScope.intercity && cur.transport?.isFixed == true) {
        final fixedDep = parseClockMinutes(cur.transport?.departureTime);
        if (fixedDep != null && m > 0 && locs[m - 1].type == LocationType.transport) {
          locs[m - 1].leaveTime = cur.transport!.departureTime;
        }
        final fixedArr = parseClockMinutes(cur.transport?.arrivalTime);
        if (fixedArr != null) {
          cur.arrivalTime = cur.transport!.arrivalTime;
          final stay = cur.stayMinutes ?? 45;
          cur.leaveTime = ElementTimelineEngine.formatHHmm(fixedArr + stay);
          curLeave = fixedArr + stay;
        }
        continue;
      }
      cur.transport ??= _makeEstimatedIntraEdge(locs[m - 1], cur);
      final edgeDur = cur.transport?.durationMinutes ?? cur.transportMinutes ?? 20;
      cur.transportMinutes = edgeDur;
      cur.transport!.departureTime = ElementTimelineEngine.formatHHmm(curLeave!);
      final curArr = curLeave + edgeDur;
      cur.transport!.arrivalTime = ElementTimelineEngine.formatHHmm(curArr);
      cur.arrivalTime = ElementTimelineEngine.formatHHmm(curArr);
      final stay = cur.isBoundaryMirror ? 0 : (cur.stayMinutes ?? 60);
      cur.leaveTime = ElementTimelineEngine.formatHHmm(curArr + stay);
      curLeave = curArr + stay;
    }
  }

  /// 计算当天新站点的最佳插入下标：排在当晚 nightStay 酒店、返程出发枢纽或回家终点之前
  int _bestInsertIndexForDay(TripDay day) {
    final locs = day.locations;
    var insertAt = locs.length;
    for (var k = locs.length - 1; k >= 0; k--) {
      final l = locs[k];
      final isReturnHub = k > 0 &&
          (l.type == LocationType.transport ||
              l.isTripEndAnchor ||
              (l.type == LocationType.hotel && !l.isDayStartAnchor));
      if (isReturnHub) {
        insertAt = k;
      } else {
        break;
      }
    }
    if (locs.isNotEmpty && insertAt == 0 && (locs.first.isDayStartAnchor || locs.first.type == LocationType.home)) {
      insertAt = 1;
    }
    return insertAt;
  }

  Future<void> _addLocationToDay({int? dayIndex}) async {
    final days = _days;
    final i = (dayIndex ?? _activeDayIndex).clamp(0, days.length - 1);
    final day = days[i];
    final dayCity = _inferCityForDay(day);
    final provider = context.read<TripProvider>();

    final result = await Navigator.push<Location>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationSearchPage(
          initialCity: dayCity,
          title: '添加到第 ${day.dayNumber} 天',
        ),
      ),
    );
    if (result == null || !mounted) return;

    final updatedDays = _days;
    if (i >= updatedDays.length) return;
    final targetDay = updatedDays[i];
    final locations = List<Location>.from(targetDay.locations);

    final nightHotelIdx = locations.lastIndexWhere((l) => l.type == LocationType.hotel && !l.isDayStartAnchor);
    if (result.type == LocationType.hotel && nightHotelIdx >= 0 && i < updatedDays.length - 1) {
      final replaceNight = await OctopusBottomSheet.showConfirm(
        context,
        title: '添加酒店方式',
        message: '要将第 ${targetDay.dayNumber} 晚住宿替换为「${result.name}」，还是作为普通停留点加入？',
        confirmLabel: '替换当晚酒店',
        cancelLabel: '作为停留点',
        icon: Icons.hotel_rounded,
      );
      if (!mounted) return;
      if (replaceNight) {
        await _switchHotel(locations[nightHotelIdx], {
          'name': result.name,
          'address': result.address,
          'latitude': result.latitude,
          'longitude': result.longitude,
          'cost': result.cost,
        });
        return;
      }
    }

    final insertAt = _bestInsertIndexForDay(targetDay);
    result.stayMinutes ??= result.type == LocationType.hotel ? 600 : 90;
    if (insertAt > 0) {
      result.transport = _makeEstimatedIntraEdge(locations[insertAt - 1], result);
      result.transportMinutes = result.transport?.durationMinutes;
    }
    locations.insert(insertAt, result);
    final nextDayObj = TripDay(
      id: targetDay.id,
      date: targetDay.date,
      dayNumber: targetDay.dayNumber,
      locations: locations,
    );
    _cascadeLocalDayTimings(nextDayObj, fromIndex: insertAt > 0 ? insertAt : 0);
    updatedDays[i] = nextDayObj;
    _persistDays(updatedDays);
    await provider.updateTrip(widget.trip);
    if (!mounted) return;
    CraftHaptics.light();
    setState(() => _activeDayIndex = i);
    _scheduleAutoRecalc();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已添加「${result.name}」到第 ${targetDay.dayNumber} 天，即将自动同步时刻'),
      ),
    );
  }

  Future<bool> _confirmRemoveFixed(Location loc) async {
    CraftSfx.play(CraftSoundCue.warning);
    final ok = await OctopusBottomSheet.showConfirm(
      context,
      title: '移除必去点？',
      message: '「${loc.name}」当前被标记为必去点，确定仍要从行程中移除吗？',
      confirmLabel: '确定移除',
      cancelLabel: '取消',
      isDestructive: true,
      icon: Icons.push_pin_rounded,
    );
    if (ok) loc.fixed = false;
    return ok;
  }

  Future<void> _removeLocation(Location loc) async {
    if (loc.fixed) {
      final ok = await _confirmRemoveFixed(loc);
      if (!ok || !mounted) return;
    }
    if (_dissolvingLocationId != null) return;
    setState(() => _dissolvingLocationId = loc.id);
  }

  Future<void> _commitRemoveLocation(Location loc) async {
    final days = _days;
    int? removedDayIdx;
    int? removedPos;
    for (var di = 0; di < days.length; di++) {
      final list = List<Location>.from(days[di].locations);
      final idx = list.indexWhere((l) => l.id == loc.id);
      if (idx >= 0) {
        removedDayIdx = di;
        removedPos = idx;
        list.removeAt(idx);
        if (list.isNotEmpty && idx == 0) {
          list.first.transport = null;
          list.first.transportMinutes = null;
        }
        final updatedDay = TripDay(id: days[di].id, date: days[di].date, dayNumber: days[di].dayNumber, locations: list);
        if (list.isNotEmpty) {
          _cascadeLocalDayTimings(updatedDay, fromIndex: idx.clamp(0, list.length - 1));
        }
        days[di] = updatedDay;
        if (loc.type == LocationType.hotel &&
            !loc.isDayStartAnchor &&
            di + 1 < days.length &&
            days[di + 1].locations.isNotEmpty &&
            days[di + 1].locations.first.isDayStartAnchor &&
            days[di + 1].locations.first.name == loc.name) {
          final nextList = List<Location>.from(days[di + 1].locations)..removeAt(0);
          if (nextList.isNotEmpty) {
            nextList.first.transport = null;
            nextList.first.transportMinutes = null;
          }
          days[di + 1] = TripDay(
            id: days[di + 1].id,
            date: days[di + 1].date,
            dayNumber: days[di + 1].dayNumber,
            locations: nextList,
          );
        }
        break;
      }
    }
    if (removedDayIdx == null || removedPos == null) {
      if (mounted) setState(() => _dissolvingLocationId = null);
      return;
    }
    final provider = context.read<TripProvider>();
    _persistDays(days);
    await provider.updateTrip(widget.trip);
    if (!mounted) return;
    CraftHaptics.destructive();
    setState(() => _dissolvingLocationId = null);
    _scheduleAutoRecalc();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已移除「${loc.name}」'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () async {
            final restoreDays = _days;
            if (removedDayIdx! < restoreDays.length) {
              final list = List<Location>.from(restoreDays[removedDayIdx].locations);
              final insertAt = removedPos!.clamp(0, list.length);
              list.insert(insertAt, loc);
              final restoredDay = TripDay(
                id: restoreDays[removedDayIdx].id,
                date: restoreDays[removedDayIdx].date,
                dayNumber: restoreDays[removedDayIdx].dayNumber,
                locations: list,
              );
              _cascadeLocalDayTimings(restoredDay, fromIndex: insertAt);
              restoreDays[removedDayIdx] = restoredDay;
              _persistDays(restoreDays);
              await provider.updateTrip(widget.trip);
              if (mounted) _scheduleAutoRecalc();
            }
          },
        ),
      ),
    );
  }

  Future<void> _replaceLocation(Location loc) async {
    final days = _days;
    var dayIdx = -1;
    var posIdx = -1;
    for (var di = 0; di < days.length; di++) {
      final idx = days[di].locations.indexWhere((l) => l.id == loc.id);
      if (idx >= 0) {
        dayIdx = di;
        posIdx = idx;
        break;
      }
    }
    if (dayIdx < 0) return;
    final provider = context.read<TripProvider>();
    final city = (loc.city ?? '').trim().isNotEmpty ? loc.city : _inferCityForDay(days[dayIdx]);
    final isHotel = loc.type == LocationType.hotel && !loc.isDayStartAnchor;

    final picked = await Navigator.push<Location>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationSearchPage(
          initialCity: city,
          title: isHotel ? '更换当晚酒店' : '更换「${loc.name}」',
          initialKeyword: isHotel ? '${city ?? ""}酒店' : null,
        ),
      ),
    );
    if (picked == null || !mounted) return;

    if (isHotel) {
      await _switchHotel(loc, {
        'name': picked.name,
        'address': picked.address,
        'latitude': picked.latitude,
        'longitude': picked.longitude,
        'cost': picked.cost,
      });
      return;
    }

    loc.name = picked.name;
    loc.address = picked.address;
    loc.latitude = picked.latitude;
    loc.longitude = picked.longitude;
    loc.city = picked.city ?? loc.city;
    loc.district = picked.district ?? loc.district;
    loc.type = picked.type;
    loc.stayMinutes = picked.stayMinutes ?? loc.stayMinutes;
    loc.clearOpenHoursFacts();

    final curDays = _days;
    if (dayIdx < curDays.length && posIdx > 0 && posIdx < curDays[dayIdx].locations.length) {
      loc.transport = _makeEstimatedIntraEdge(curDays[dayIdx].locations[posIdx - 1], loc);
      loc.transportMinutes = loc.transport?.durationMinutes;
      _cascadeLocalDayTimings(curDays[dayIdx], fromIndex: posIdx);
    }
    _persistDays(curDays);
    await provider.updateTrip(widget.trip);
    if (!mounted) return;
    CraftHaptics.light();
    _scheduleAutoRecalc();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已更换为「${picked.name}」，即将自动同步时刻'),
      ),
    );
  }

  Future<void> _renameLocation(Location loc) async {
    final provider = context.read<TripProvider>();
    final nextName = await OctopusBottomSheet.showTextInput(
      context,
      title: '修改地点名称',
      initialValue: loc.name,
      hintText: '输入新名称',
      confirmLabel: '保存',
    );
    if (nextName == null || nextName.trim().isEmpty || !mounted) return;
    loc.name = nextName.trim();
    _persistDays(_days);
    await provider.updateTrip(widget.trip);
    if (mounted) setState(_anchor.markDirty);
  }

  bool _isDraggableStop(Location loc) =>
      !loc.isBoundaryMirror &&
      loc.type != LocationType.home &&
      loc.type != LocationType.transport &&
      !(loc.type == LocationType.hotel && !loc.isDayStartAnchor);

  bool _canDragBetween(TripDay day, String fromId, String toId) {
    if (fromId == toId) return false;
    final fromIdx = day.locations.indexWhere((l) => l.id == fromId);
    final toIdx = day.locations.indexWhere((l) => l.id == toId);
    if (fromIdx < 0 || toIdx < 0) return false;
    if (!_isDraggableStop(day.locations[fromIdx]) || !_isDraggableStop(day.locations[toIdx])) {
      return false;
    }
    final lo = math.min(fromIdx, toIdx);
    final hi = math.max(fromIdx, toIdx);
    for (var k = lo; k <= hi; k++) {
      if (day.locations[k].type == LocationType.transport) return false;
    }
    return true;
  }

  Future<void> _dragMoveStopWithinDay(int dayIndex, String draggedId, String targetId) async {
    final days = _days;
    if (dayIndex < 0 || dayIndex >= days.length) return;
    final day = days[dayIndex];
    if (!_canDragBetween(day, draggedId, targetId)) return;
    final list = List<Location>.from(day.locations);
    final fromIdx = list.indexWhere((l) => l.id == draggedId);
    final toIdx = list.indexWhere((l) => l.id == targetId);
    if (fromIdx < 0 || toIdx < 0 || fromIdx == toIdx) return;

    final moved = list.removeAt(fromIdx);
    list.insert(toIdx, moved);
    final lo = math.min(fromIdx, toIdx);
    final hi = math.max(fromIdx, toIdx);
    for (var k = lo; k <= math.min(hi + 1, list.length - 1); k++) {
      if (k > 0 && list[k].transport?.scope != TransportScope.intercity) {
        list[k].transport = _makeEstimatedIntraEdge(list[k - 1], list[k]);
        list[k].transportMinutes = list[k].transport?.durationMinutes;
      }
    }
    final updatedDay = TripDay(
      id: day.id,
      date: day.date,
      dayNumber: day.dayNumber,
      locations: list,
    );
    _cascadeLocalDayTimings(updatedDay, fromIndex: lo);
    days[dayIndex] = updatedDay;
    _persistDays(days);
    await context.read<TripProvider>().updateTrip(widget.trip);
    if (!mounted) return;
    CraftHaptics.light();
    CraftSfx.play(CraftSoundCue.pop);
    _scheduleAutoRecalc();
  }

  Future<void> _reorderWithinDay(Location loc, int delta) async {
    final days = _days;
    for (var di = 0; di < days.length; di++) {
      final list = List<Location>.from(days[di].locations);
      final idx = list.indexWhere((l) => l.id == loc.id);
      if (idx < 0) continue;
      final targetIdx = idx + delta;
      if (targetIdx < 0 || targetIdx >= list.length) return;
      final other = list[targetIdx];
      if (other.isBoundaryMirror ||
          other.type == LocationType.home ||
          other.type == LocationType.transport ||
          (other.type == LocationType.hotel && !other.isDayStartAnchor)) {
        return;
      }
      list.removeAt(idx);
      list.insert(targetIdx, loc);
      final updatedDay = TripDay(
        id: days[di].id,
        date: days[di].date,
        dayNumber: days[di].dayNumber,
        locations: list,
      );
      _cascadeLocalDayTimings(updatedDay, fromIndex: math.min(idx, targetIdx));
      days[di] = updatedDay;
      _persistDays(days);
      await context.read<TripProvider>().updateTrip(widget.trip);
      if (!mounted) return;
      CraftHaptics.light();
      _scheduleAutoRecalc();
      return;
    }
  }

  Future<void> _editHomeForTrip(Location homeNode) async {
    final provider = context.read<TripProvider>();
    final curHome = provider.homeLocation;
    final picked = await Navigator.push<Location>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationSearchPage(
          forHome: true,
          initialCity: curHome?.displayCity ?? homeNode.city,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final newHome = HomeLocation(
      id: 'home',
      name: picked.name,
      address: picked.address,
      latitude: picked.latitude,
      longitude: picked.longitude,
      city: picked.city,
      district: picked.district,
    );
    await provider.setHomeLocation(newHome);
    widget.trip.homeLocation = newHome;

    final days = _days;
    for (final d in days) {
      for (final l in d.locations) {
        if (l.type == LocationType.home) {
          l.name = newHome.name;
          l.address = newHome.address;
          l.latitude = newHome.latitude;
          l.longitude = newHome.longitude;
          l.city = newHome.displayCity;
          l.district = newHome.district;
        }
      }
    }
    _persistDays(days);
    await provider.updateTrip(widget.trip);
    if (!mounted) return;
    setState(() {
      _needsRecalc = true;
      _anchor.markDirty();
    });
    await _recalcSchedule(
      successPrefix: '已更新家的地址为「${newHome.displayLabel}」并重算往返接驳时刻',
      fallbackMessage: '已更新家的地址为「${newHome.displayLabel}」',
    );
  }

  /// 手动补录实付金额（评审 2026-10-10 建议）
  ///
  /// 用途：酒店 / 门票的 `biz_ext.cost` 实测 0/20 全空（源头无数据），
  /// 「当日已计价」缺掉占 40~60% 的最大项。用户订完知道自己付了多少 → 由他填。
  /// 这是**真实数据**，不是估算，故不违反三铁律。
  ///
  /// ⛔ 语义：填的是**该项总价**，不乘人数（见 `Location.manualCost` 注释）。
  Future<void> _editManualCost(Location loc) async {
    // 两个依赖都在**第一个 await 之前**捕获（use_build_context_synchronously）：
    // showDialog 期间用户可能返回上一页，await 之后 context 已失效。
    final provider = context.read<TripProvider>();
    final messenger = ScaffoldMessenger.of(context);

    final raw = await OctopusBottomSheet.showTextInput(
      context,
      title: PreviewStrings.manualCostDialogTitle,
      subtitle: PreviewStrings.manualCostDialogHint,
      initialValue: loc.manualCost == null ? '' : '${loc.manualCost}',
      prefixText: '¥ ',
      hintText: '0',
      keyboardType: const TextInputType.numberWithOptions(decimal: false, signed: false),
      confirmLabel: '确定',
      clearLabel: loc.manualCost != null ? PreviewStrings.manualCostClear : null,
    );
    if (!mounted) return;
    if (raw == null) return; // 取消 / 点遮罩关闭 → 什么都不做

    int? next;
    final t = raw.trim();
    if (t.isEmpty) {
      next = null; // 空串 = 清除手填值
    } else {
      final n = int.tryParse(t);
      // 负数拒绝：负金额无意义，且会让聚合结果变小、对不上任何真实支出。
      // 小数拒绝（用 int.tryParse 而非 num）：元为单位已够用，
      // 允许小数会引入"四舍五入后与用户填的不一致"的对账问题。
      if (n == null || n < 0) {
        messenger.showSnackBar(
          const SnackBar(content: Text('请输入 0 或正整数（单位：元）')),
        );
        return;
      }
      next = n;
    }

    loc.manualCost = next;
    _persistDays(_days);
    await provider.updateTrip(widget.trip);
    if (!mounted) return;
    setState(() {});
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          next == null
              ? '已清除「${loc.name}」的手填金额'
              : '已记下「${loc.name}」实付 ¥${CostAggregator.fmtAmount(next)}',
        ),
      ),
    );
  }

  void _openSpringSheet(int dayIndex) {
    final days = _days;
    if (dayIndex < 0 || dayIndex >= days.length) return;
    _persistDays(days);
    final provider = context.read<TripProvider>();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: CraftPalette.canvas,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => SpringPaceSheet(
        trip: widget.trip,
        activeDayIndex: dayIndex,
        onApplied: () {
          provider.updateTrip(widget.trip);
          if (mounted) _scheduleAutoRecalc();
        },
      ),
    );
  }

  void _editStay(Location loc) {
    final profile = ItinerarySpringEngine.profileFor(loc);
    final options = profile.quickOptions;
    showModalBottomSheet(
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
                  '${profile.label} · 经验建议 ${formatDurationMinutes(profile.minMinutes)}–${formatDurationMinutes(profile.maxMinutes)}（标准 ${formatDurationMinutes(profile.normalMinutes)}）',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: OctopusColors.primaryInk),
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: options.map((m) {
                  final selected = loc.stayMinutes == m;
                  final isRecommended = m == profile.normalMinutes && options.length > 1;
                  final label = isRecommended
                      ? '${formatDurationMinutes(m)} · 推荐'
                      : formatDurationMinutes(m);
                  return ChoiceChip(
                    label: Text(label),
                    selected: selected,
                    onSelected: (_) async {
                      Navigator.pop(ctx);
                      loc.stayMinutes = m;
                      final days = _days;
                      for (final day in days) {
                        final idx = day.locations.indexWhere((l) => l.id == loc.id);
                        if (idx >= 0) {
                          ItinerarySpringEngine.cascadeFromIndex(day, idx);
                          break;
                        }
                      }
                      _persistDays(days);
                      await context.read<TripProvider>().updateTrip(widget.trip);
                      if (mounted) {
                        CraftHaptics.selection();
                        _scheduleAutoRecalc();
                      }
                    },
                    selectedColor: PreviewColors.priceGreenBg,
                    backgroundColor: Colors.white,
                    labelStyle: TextStyle(
                      fontSize: 13.5,
                      color: selected ? PreviewColors.green2 : PreviewColors.ink,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.normal,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 6),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _switchHotel(Location loc, Map<String, dynamic> cand) async {
    final days = _days;
    final newName = cand['name']?.toString() ?? loc.name;
    final newAddr = cand['address']?.toString() ?? loc.address;
    final newLat = (cand['latitude'] as num?)?.toDouble() ?? loc.latitude;
    final newLng = (cand['longitude'] as num?)?.toDouble() ?? loc.longitude;
    final newCost = cand['cost']?.toString() ?? loc.cost;

    loc.name = newName;
    loc.address = newAddr;
    loc.latitude = newLat;
    loc.longitude = newLng;
    loc.cost = newCost;

    // 住宿铰链跨天联动：切换第 k 晚酒店时，自动同步第 k+1 天头部的 dayStart 出发镜像酒店
    var syncedNextDay = false;
    for (var di = 0; di < days.length; di++) {
      if (days[di].locations.any((l) => l.id == loc.id)) {
        if (di + 1 < days.length && days[di + 1].locations.isNotEmpty) {
          final nextFirst = days[di + 1].locations.first;
          if (nextFirst.isDayStartAnchor && nextFirst.type == LocationType.hotel) {
            nextFirst.name = newName;
            nextFirst.address = newAddr;
            nextFirst.latitude = newLat;
            nextFirst.longitude = newLng;
            nextFirst.city = loc.city ?? nextFirst.city;
            nextFirst.cost = newCost;
            syncedNextDay = true;
          }
        }
        break;
      }
    }

    _persistDays(days);
    await context.read<TripProvider>().updateTrip(widget.trip);
    if (!mounted) return;
    CraftHaptics.light();
    _scheduleAutoRecalc();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          syncedNextDay ? '已切换酒店并同步次日出发起点，即将自动重算' : '已切换酒店，即将自动重算次日交通',
        ),
      ),
    );
  }

  void _showHotelSwitch(Location loc) {
    final cands = (loc.hotelCandidates ?? []).where((c) => c['name'] != loc.name).toList();
    showModalBottomSheet(
      context: context,
      backgroundColor: CraftPalette.canvas,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: CraftPalette.hairline,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const Text(
                '左右滑动切换候选酒店',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: CraftPalette.ink),
              ),
              const SizedBox(height: 2),
              const Text(
                'AI 已按位置 / 口碑 / 星级 / 预算筛选（切换后次日出发自动联动）',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: CraftPalette.inkSub),
              ),
              const SizedBox(height: 14),
              StackedCardDeck<Map<String, dynamic>>(
                height: 162,
                items: cands,
                itemBuilder: (_, c, idx, isFront) {
                  final rating = c['rating'];
                  return Container(
                    width: double.infinity,
                    height: 132,
                    padding: const EdgeInsets.all(15),
                    decoration: BoxDecoration(
                      color: CraftPalette.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: isFront ? OctopusColors.primary.withValues(alpha: 0.35) : CraftPalette.hairline,
                      ),
                      boxShadow: CraftShadows.floating(),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: OctopusColors.primarySoft,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(Icons.hotel_rounded, size: 17, color: OctopusColors.primary),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                c['name']?.toString() ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: CraftPalette.ink),
                              ),
                            ),
                            if (rating != null)
                              Text(
                                '★ $rating',
                                style: CraftTypography.tabular(fontSize: 12, color: CraftPalette.warn),
                              ),
                          ],
                        ),
                        const SizedBox(height: 7),
                        Text(
                          c['reason']?.toString() ?? c['address']?.toString() ?? '精选同档位住宿',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5, color: CraftPalette.inkSub, height: 1.35),
                        ),
                        const Spacer(),
                        Row(
                          children: [
                            Text(
                              '候选 ${idx + 1}/${cands.length}',
                              style: CraftTypography.tabular(fontSize: 10.5, fontWeight: FontWeight.w500, color: CraftPalette.inkDim),
                            ),
                            const Spacer(),
                            if (isFront)
                              JellyTap(
                                sound: CraftSoundCue.success,
                                onTap: () {
                                  Navigator.pop(ctx);
                                  _switchHotel(loc, c);
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: OctopusColors.primary,
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: const Text(
                                    '选定这家',
                                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 零停留边界镜像锚点（家 / 次晨续住酒店）：紧凑单行胶囊，避免在跨天桥下方再出现重复大卡
  Widget _buildBoundaryAnchorPill(Location loc) {
    final isEnd = loc.isTripEndAnchor;
    final icon = loc.type == LocationType.home ? Icons.home_rounded : Icons.hotel_rounded;
    return GestureDetector(
      onTap: () => _showLocationSheet(loc),
      child: Container(
        margin: const EdgeInsets.fromLTRB(0, 0, 12, 0),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        decoration: BoxDecoration(
          color: const Color(0xFFF4FAF7),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFD7EFE3)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 16, color: const Color(0xFF1B8F5E)),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                loc.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: CraftPalette.ink,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              isEnd ? '回到终点' : '出发',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color(0xFF1B8F5E),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openZonePlayPlan(int dayIndex, ScenicZoneGroup group) async {
    final mutated = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ZonePlayPlanPage(
          trip: widget.trip,
          dayIndex: dayIndex,
          zoneKey: group.zoneKey,
          initialTitle: group.title,
        ),
      ),
    );
    if (!mounted) return;
    if (mutated == true) {
      _scheduleAutoRecalc();
    } else {
      setState(_anchor.markDirty);
    }
  }

  void _showLocationSheet(Location loc) {
    final provider = context.read<TripProvider>();
    final hasHotelCandidates = loc.type == LocationType.hotel &&
        (loc.hotelCandidates ?? const <Map<String, dynamic>>[])
            .where((c) => c['name'] != loc.name)
            .isNotEmpty;

    Location? linkedEdgeTarget;
    String? linkedTransportLabel;
    if (loc.type == LocationType.transport) {
      if (loc.transport?.scope == TransportScope.intercity) {
        linkedEdgeTarget = loc;
      } else {
        for (final day in _days) {
          final idx = day.locations.indexWhere((l) => l.id == loc.id);
          if (idx >= 0 && idx + 1 < day.locations.length) {
            final next = day.locations[idx + 1];
            if (next.transport?.scope == TransportScope.intercity) {
              linkedEdgeTarget = next;
            }
            break;
          }
        }
      }
      final edge = linkedEdgeTarget?.transport;
      if (edge != null) {
        final no = edge.flightNumber?.trim();
        linkedTransportLabel = no != null && no.isNotEmpty
            ? '切换关联${edge.displayName} $no'
            : '选择 / 修改关联${edge.displayName}班次';
      }
    }

    bool canMoveUp = false;
    bool canMoveDown = false;
    final isNormalMovable = !loc.isBoundaryMirror &&
        loc.type != LocationType.home &&
        loc.type != LocationType.transport &&
        !(loc.type == LocationType.hotel && !loc.isDayStartAnchor);
    if (isNormalMovable) {
      for (final d in _days) {
        final idx = d.locations.indexWhere((l) => l.id == loc.id);
        if (idx >= 0) {
          bool movableNeighbor(int k) {
            if (k < 0 || k >= d.locations.length) return false;
            final o = d.locations[k];
            return !o.isBoundaryMirror &&
                o.type != LocationType.home &&
                o.type != LocationType.transport &&
                !(o.type == LocationType.hotel && !o.isDayStartAnchor);
          }

          canMoveUp = movableNeighbor(idx - 1);
          canMoveDown = movableNeighbor(idx + 1);
          break;
        }
      }
    }
    final canReplace = !loc.isBoundaryMirror &&
        loc.type != LocationType.home &&
        loc.type != LocationType.transport;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: CraftPalette.canvas,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => LocationElementSheet(
        location: loc,
        onSaveChanged: () {
          _persistDays(_days);
          provider.updateTrip(widget.trip);
          if (mounted) setState(_anchor.markDirty);
        },
        onNav: () => _openExternal(OtaDeepLink.build(loc, OtaDeepLink.nav)),
        onCtrip: () => _openOta(loc),
        onMeituan: () => _openOtaWith(loc, OtaDeepLink.meituan),
        onOpenCompare: () => _openCompareForLocation(loc),
        onEditStay: () => _editStay(loc),
        onMoveDay: () => _moveLocationToDay(loc),
        onRemove: () => _removeLocation(loc),
        onManualCost: () => _editManualCost(loc),
        onSwitchHotel: hasHotelCandidates ? () => _showHotelSwitch(loc) : null,
        onOpenDayGuide: _openLocalGuide,
        onOpenPhotos: () => _openPhotoAlbum(initialLocationId: loc.id),
        onReplace: canReplace ? () => _replaceLocation(loc) : null,
        onRename: !loc.isBoundaryMirror ? () => _renameLocation(loc) : null,
        onMoveUp: canMoveUp ? () => _reorderWithinDay(loc, -1) : null,
        onMoveDown: canMoveDown ? () => _reorderWithinDay(loc, 1) : null,
        onEditHome: loc.type == LocationType.home ? () => _editHomeForTrip(loc) : null,
        linkedTransportLabel: linkedTransportLabel,
        onEditLinkedTransport:
            linkedEdgeTarget != null ? () => _editTransportEdge(linkedEdgeTarget!) : null,
        onClearActualTiming: () {
          for (final day in _days) {
            if (ElementTimelineEngine.clearPointActualTiming(day, loc.id)) {
              _persistDays(_days);
              provider.updateTrip(widget.trip);
              if (mounted) setState(_anchor.markDirty);
              break;
            }
          }
        },
      ),
    );
  }

  void _showPosterSheet() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Text('生成行程海报',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: PreviewColors.ink)),
            ),
            ListTile(
              leading: const Icon(Icons.auto_awesome_rounded, size: 22, color: OctopusColors.primary),
              title: const Text('杂志战绩海报 & 一图抄作业（推荐）', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              subtitle: const Text('3x 高清出片 · 隐私脱敏 · 真实航迹绘景', style: PreviewText.cardMeta),
              onTap: () {
                Navigator.pop(ctx);
                final built = MapTrackBuilder.buildInstantTracks(widget.trip);
                TripSharePosterSheet.show(
                  context,
                  trip: widget.trip,
                  tracks: built.tracks,
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.satellite_alt_rounded, size: 22, color: Color(0xFF5B9BD5)),
              title: const Text('卫星路线图', style: TextStyle(fontSize: 14)),
              subtitle: const Text('卫星底图 + 真实路线，硬核风', style: PreviewText.cardMeta),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.push(context, MaterialPageRoute(builder: (_) => RoutePosterPage(trip: widget.trip)));
              },
            ),
            ListTile(
              leading: const Icon(Icons.map_rounded, size: 22, color: Color(0xFFC9A227)),
              title: const Text('手绘示意图（游戏风）', style: TextStyle(fontSize: 14)),
              subtitle: const Text('羊皮纸底图 + 贴纸点位 + 山水标注', style: PreviewText.cardMeta),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.push(context, MaterialPageRoute(builder: (_) => SchematicMapPage(trip: widget.trip)));
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  List<({int index, Map<String, dynamic> data})> get _unrestoredSuggestions {
    final list = widget.initialSuggestions;
    if (list == null || list.isEmpty) return const [];
    final out = <({int index, Map<String, dynamic> data})>[];
    for (var i = 0; i < list.length; i++) {
      if (!_restoredSuggestionIndices.contains(i)) {
        out.add((index: i, data: list[i]));
      }
    }
    return out;
  }

  /// 合并后的单条紧凑状态胶囊栏（待订票务 · 自动重算状态 · AI 备选 · 调参数）
  Widget _buildUnifiedStatusCapsuleBar() {
    final pendingBookings = _mode == _PreviewMode.plan
        ? BookingManifestBuilder.build(widget.trip).pendingCount
        : 0;
    final hasRecalcPill = _recalculating || _recalcFailed || _needsRecalc || _showSyncedBadge;
    final unrestored = _unrestoredSuggestions;
    final hasAdjust = widget.onBackToAdjustParams != null;

    if (pendingBookings <= 0 && !hasRecalcPill && unrestored.isEmpty && !hasAdjust) {
      return const SizedBox.shrink();
    }

    Widget? recalcPill;
    if (_recalculating) {
      recalcPill = _statusPill(
        key: const ValueKey('capsule_recalculating'),
        bg: OctopusColors.primarySoft,
        fg: OctopusColors.primaryInk,
        leading: const SizedBox(
          width: 12,
          height: 12,
          child: CircularProgressIndicator(strokeWidth: 2, color: OctopusColors.primary),
        ),
        label: '正在同步路线时刻…',
        onTap: null,
      );
    } else if (_recalcFailed) {
      recalcPill = _statusPill(
        key: const ValueKey('capsule_recalc_failed'),
        bg: const Color(0xFFFFEFEF),
        fg: CraftPalette.danger,
        icon: Icons.error_outline_rounded,
        label: '同步失败 · 点此重试',
        onTap: () => _recalcSchedule(),
      );
    } else if (_needsRecalc) {
      recalcPill = _statusPill(
        key: const ValueKey('capsule_recalc_pending'),
        bg: const Color(0xFFFFF8E1),
        fg: const Color(0xFF9A5B00),
        icon: Icons.sync_rounded,
        label: widget.enableAutoRecalc ? '即将自动同步…' : '点此同步时刻',
        onTap: () => _recalcSchedule(),
      );
    } else if (_showSyncedBadge) {
      recalcPill = _statusPill(
        key: const ValueKey('capsule_recalc_synced'),
        bg: const Color(0xFFEAF9F2),
        fg: const Color(0xFF1B8F5E),
        icon: Icons.check_circle_rounded,
        label: '时刻已同步',
        onTap: null,
      );
    }

    return Container(
      key: const ValueKey('unified_status_capsule_bar'),
      color: Colors.white,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                if (pendingBookings > 0) ...[
                  _statusPill(
                    key: const ValueKey('capsule_pending_booking'),
                    bg: const Color(0xFFFFF8EC),
                    fg: const Color(0xFF8A5A00),
                    label: '🎫 $pendingBookings项待订 · 比价 ›',
                    onTap: _openBookingHub,
                  ),
                  const SizedBox(width: 8),
                ],
                if (recalcPill != null) ...[
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: recalcPill,
                  ),
                  const SizedBox(width: 8),
                ],
                if (unrestored.isNotEmpty) ...[
                  _statusPill(
                    key: const ValueKey('capsule_ai_suggestions'),
                    bg: OctopusColors.primarySoft,
                    fg: OctopusColors.primaryInk,
                    icon: Icons.push_pin_outlined,
                    label: '备选+${unrestored.length}',
                    onTap: _showRestoreSuggestionsSheet,
                  ),
                  const SizedBox(width: 8),
                ],
                if (hasAdjust)
                  _statusPill(
                    key: const ValueKey('capsule_adjust_params'),
                    bg: const Color(0xFFF3F4F8),
                    fg: OctopusColors.ink,
                    icon: Icons.tune_rounded,
                    label: '调参数',
                    onTap: widget.onBackToAdjustParams,
                  ),
              ],
            ),
          ),
          AnimatedBuilder(
            animation: _autoRecalcCtrl,
            builder: (_, __) {
              if (!_autoRecalcCtrl.isAnimating && !_recalculating) {
                return const Divider(height: 1, color: PreviewColors.line);
              }
              return SizedBox(
                height: 2,
                child: LinearProgressIndicator(
                  value: _recalculating ? null : _autoRecalcCtrl.value,
                  backgroundColor: PreviewColors.line,
                  valueColor: const AlwaysStoppedAnimation<Color>(OctopusColors.primary),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _statusPill({
    Key? key,
    required Color bg,
    required Color fg,
    IconData? icon,
    Widget? leading,
    required String label,
    VoidCallback? onTap,
  }) {
    final pill = Container(
      key: key,
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 11),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[
            leading,
            const SizedBox(width: 6),
          ] else if (icon != null) ...[
            Icon(icon, size: 14, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: fg),
          ),
        ],
      ),
    );
    if (onTap == null) return pill;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        CraftHaptics.selection();
        onTap();
      },
      child: pill,
    );
  }

  void _showRestoreSuggestionsSheet() {
    final unrestored = _unrestoredSuggestions;
    final warnings = widget.initialWarnings ?? const <String>[];
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.65),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: OctopusColors.cardLine,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const Text(
                  '备选景点与行程说明',
                  style: TextStyle(fontSize: 17.5, fontWeight: FontWeight.w800, color: OctopusColors.ink),
                ),
                const SizedBox(height: 10),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      if (unrestored.isNotEmpty) ...[
                        const Text(
                          '暂未排入的景点（点击一键加回行程）',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: OctopusColors.sub),
                        ),
                        const SizedBox(height: 8),
                        for (final item in unrestored)
                          Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: OctopusColors.cardPlain,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: OctopusColors.cardLine),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        (item.data['name'] ?? '').toString(),
                                        style: const TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                          color: OctopusColors.ink,
                                        ),
                                      ),
                                      if ((item.data['city'] ?? '').toString().isNotEmpty)
                                        Text(
                                          (item.data['city'] ?? '').toString(),
                                          style: const TextStyle(fontSize: 12.5, color: OctopusColors.sub),
                                        ),
                                    ],
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: () {
                                    Navigator.pop(ctx);
                                    _restoreAiSuggestion(item.index, item.data);
                                  },
                                  style: TextButton.styleFrom(
                                    backgroundColor: OctopusColors.primarySoft,
                                    foregroundColor: OctopusColors.primaryInk,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                                  ),
                                  icon: const Icon(Icons.add_rounded, size: 16),
                                  label: const Text('加回行程', style: TextStyle(fontWeight: FontWeight.w700)),
                                ),
                              ],
                            ),
                          ),
                      ],
                      if (warnings.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          '生成说明（${warnings.length} 条）',
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: OctopusColors.sub),
                        ),
                        const SizedBox(height: 6),
                        for (final w in warnings)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Text(
                              '• $w',
                              style: const TextStyle(fontSize: 13.5, height: 1.45, color: OctopusColors.ink),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _restoreAiSuggestion(int index, Map<String, dynamic> sug) async {
    final days = _days;
    if (days.isEmpty) return;
    final sugCity = (sug['city'] ?? '').toString().trim();
    var targetDayIdx = _activeDayIndex.clamp(0, days.length - 1);
    if (sugCity.isNotEmpty) {
      for (var i = 0; i < days.length; i++) {
        if (days[i].locations.any((l) => (l.city ?? '').contains(sugCity) || sugCity.contains(l.city ?? '__'))) {
          targetDayIdx = i;
          break;
        }
      }
    }
    final targetDay = days[targetDayIdx];
    final insertAt = _bestInsertIndexForDay(targetDay);
    final locs = List<Location>.from(targetDay.locations);
    final restoredLoc = Location(
      name: (sug['name'] ?? '').toString(),
      address: (sug['address'] ?? '').toString(),
      latitude: (sug['lat'] as num?)?.toDouble() ?? (sug['latitude'] as num?)?.toDouble(),
      longitude: (sug['lng'] as num?)?.toDouble() ?? (sug['longitude'] as num?)?.toDouble(),
      city: sugCity.isEmpty ? null : sugCity,
      type: LocationType.attraction,
      stayMinutes: 90,
      rating: (sug['rating'] as num?)?.toDouble(),
      experienceNote: '已从备选景点一键加回',
    );
    if (insertAt > 0) {
      restoredLoc.transport = _makeEstimatedIntraEdge(locs[insertAt - 1], restoredLoc);
      restoredLoc.transportMinutes = restoredLoc.transport?.durationMinutes;
    }
    locs.insert(insertAt, restoredLoc);
    final updatedDay = TripDay(
      id: targetDay.id,
      date: targetDay.date,
      dayNumber: targetDay.dayNumber,
      locations: locs,
    );
    _cascadeLocalDayTimings(updatedDay, fromIndex: insertAt);
    days[targetDayIdx] = updatedDay;
    _persistDays(days);
    await context.read<TripProvider>().updateTrip(widget.trip);
    if (!mounted) return;
    CraftHaptics.light();
    setState(() {
      _restoredSuggestionIndices.add(index);
      _activeDayIndex = targetDayIdx;
    });
    _scheduleAutoRecalc();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已将「${restoredLoc.name}」加回第 ${targetDay.dayNumber} 天')),
    );
  }

  void _openCompareForLocation(Location loc, {Location? previousLocation}) {
    TripDay? foundDay;
    Location? foundPrev = previousLocation;
    for (final d in _days) {
      final idx = d.locations.indexWhere((l) => l.id == loc.id);
      if (idx >= 0) {
        foundDay = d;
        if (foundPrev == null && idx > 0) foundPrev = d.locations[idx - 1];
        break;
      }
    }
    final offers = OtaAffiliateCenter.buildForLocation(
      location: loc,
      trip: widget.trip,
      day: foundDay,
      previousLocation: foundPrev,
    );
    final isTransit = loc.transport?.scope == TransportScope.intercity;
    final dateStr = foundDay != null
        ? '${foundDay.date.year}-${foundDay.date.month.toString().padLeft(2, '0')}-${foundDay.date.day.toString().padLeft(2, '0')}'
        : '';
    final depCity = foundPrev?.city ?? foundPrev?.cityName ?? widget.trip.homeLocation?.city ?? '';
    final arrCity = loc.city ?? loc.cityName;
    final title = isTransit
        ? '${depCity.isNotEmpty ? '$depCity → ' : ''}${arrCity.isNotEmpty ? arrCity : loc.name}'
            '${loc.transport?.flightNumber?.isNotEmpty == true ? ' · ${loc.transport!.flightNumber}' : ''}'
        : loc.name;
    final contextParts = <String>[
      if (dateStr.isNotEmpty) dateStr,
      '${widget.trip.adults}大${widget.trip.children > 0 ? '${widget.trip.children}小' : ''}',
      if (loc.type == LocationType.hotel) '${widget.trip.rooms}间',
    ];
    final provider = context.read<TripProvider>();

    OtaCompareSheet.show(
      context,
      title: title,
      contextLine: contextParts.join(' · '),
      offers: offers,
      tripId: widget.trip.id,
      locationId: loc.id,
      city: arrCity,
      depCity: depCity,
      arrCity: arrCity,
      date: dateStr,
      source: isTransit ? 'transit_edge' : 'location_sheet',
      initialCost: loc.manualCost,
      initialVoucher: loc.voucherCode,
      onBookedConfirmed: (actualCost, voucher, platformName) {
        loc.bookingStatus = BookingItemStatus.booked;
        if (actualCost != null && actualCost >= 0) loc.manualCost = actualCost;
        if (voucher != null && voucher.isNotEmpty) loc.voucherCode = voucher;
        _persistDays(_days);
        provider.updateTrip(widget.trip);
        if (mounted) {
          setState(_anchor.markDirty);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                platformName != null ? '已标记在$platformName订妥并同步行程' : '已标记订妥并同步行程',
              ),
            ),
          );
        }
      },
    );
  }

  /// 花钱类 OTA 跳转：二次确认（三铁律第 3 条）
  Future<void> _openOta(Location loc) => _openOtaWith(loc, OtaDeepLink.purposeOf(loc));

  /// 指定用途的 OTA 跳转（【TL-10】美团比价等固定渠道入口走这里）
  Future<void> _openOtaWith(Location loc, String purpose) async {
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
    if (!go) return;
    await _openExternal(url);
  }

  Future<void> _openExternal(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未能打开链接，可复制地点名称到对应 App 搜索')),
      );
    }
  }

  // ---------------- 线编辑 + 跨天移动 ----------------

  Future<void> _editTransportEdge(Location loc) async {
    final days = _days;
    TripDay? targetDay;
    var locIdx = -1;
    Location? prevLoc;
    for (final day in days) {
      final idx = day.locations.indexWhere((l) => l.id == loc.id);
      if (idx >= 0) {
        targetDay = day;
        locIdx = idx;
        if (idx > 0) prevLoc = day.locations[idx - 1];
        break;
      }
    }

    final edgeId = loc.transport?.id;
    final result = await showModalBottomSheet<TransportEdgeEditResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: CraftPalette.canvas,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (sheetCtx) => TransportEdgeSheet(
        targetLocation: loc,
        previousLocation: prevLoc,
        fallbackFromCity: widget.trip.homeLocation?.city,
        initialBookingStatus: loc.bookingStatus,
        initialVoucherCode: loc.voucherCode,
        photoCount: loc.transport?.photoIds.length ?? 0,
        onOpenPhotos: edgeId != null
            ? () => _openPhotoAlbum(initialTransportId: edgeId)
            : null,
        onOpenBookingUrl: () {
          Navigator.pop(sheetCtx);
          _openCompareForLocation(loc, previousLocation: prevLoc);
        },
      ),
    );
    if (result == null || !mounted) return;

    var hubChanged = false;
    bool applyHubInfo(Location target, ScheduleHubInfo info) {
      final changed = target.name != info.name ||
          (info.latitude != null && target.latitude != info.latitude) ||
          (info.longitude != null && target.longitude != info.longitude);
      target.name = info.name;
      if (info.address.isNotEmpty) target.address = info.address;
      if (info.city.isNotEmpty) target.city = info.city;
      if (info.latitude != null) target.latitude = info.latitude;
      if (info.longitude != null) target.longitude = info.longitude;
      if (info.hubKind != null) target.hubKind = info.hubKind;
      return changed;
    }

    // 同步出发枢纽（例如：首都机场 → 大兴机场）
    if (result.depHubInfo != null &&
        prevLoc != null &&
        prevLoc.type == LocationType.transport) {
      if (applyHubInfo(prevLoc, result.depHubInfo!)) hubChanged = true;
    }
    // 同步到达枢纽（例如：浦东机场 → 虹桥机场）
    if (result.arrHubInfo != null && loc.type == LocationType.transport) {
      if (applyHubInfo(loc, result.arrHubInfo!)) hubChanged = true;
    }

    final oldDur = loc.transport?.durationMinutes ?? loc.transportMinutes;
    loc.transport = result.transport;
    if (result.bookingStatus != null) loc.bookingStatus = result.bookingStatus;
    if (result.voucherCode != null || result.bookingStatus != null) {
      loc.voucherCode = result.voucherCode;
    }
    if (result.transport.durationMinutes != null) {
      loc.transportMinutes = result.transport.durationMinutes;
    }
    if (result.isLocked && result.arrivalTime != null && result.arrivalTime!.isNotEmpty) {
      loc.arrivalTime = result.arrivalTime;
      final arrMin = parseClockMinutes(result.arrivalTime);
      final stay = loc.stayMinutes ?? 45;
      if (arrMin != null) {
        loc.leaveTime = ElementTimelineEngine.formatHHmm(arrMin + stay);
      }
    }
    // 零缝隙联动出发枢纽：若前一站是跨城出发机场/车站，同步其 leaveTime = 航班起飞时刻
    if (result.isLocked &&
        prevLoc != null &&
        prevLoc.type == LocationType.transport &&
        result.departureTime != null &&
        result.departureTime!.isNotEmpty) {
      prevLoc.leaveTime = result.departureTime;
      final depMin = parseClockMinutes(result.departureTime);
      final firstLoc = targetDay != null && targetDay.locations.isNotEmpty
          ? targetDay.locations.first
          : null;
      final isPrecededByDayStart = locIdx == 2 &&
          firstLoc != null &&
          (firstLoc.isDayStartAnchor ||
              (firstLoc.type == LocationType.home && (firstLoc.stayMinutes ?? 0) == 0));

      if (isPrecededByDayStart) {
        // 早晨去程航班：保留候机/候车缓冲时长，避免把 stayMinutes 错误覆写为「新起飞-旧到场」
        final defaultStay = result.transport.type == TransportType.flight ? 120 : 60;
        final hubStay = (prevLoc.stayMinutes != null && prevLoc.stayMinutes! > 0)
            ? prevLoc.stayMinutes!
            : defaultStay;
        prevLoc.stayMinutes = hubStay;
        if (depMin != null && depMin >= hubStay) {
          prevLoc.arrivalTime = ElementTimelineEngine.formatHHmm(depMin - hubStay);
        }
      } else {
        final prevArr = parseClockMinutes(prevLoc.arrivalTime);
        if (depMin != null && prevArr != null && depMin >= prevArr) {
          prevLoc.stayMinutes = depMin - prevArr;
        }
      }
    }

    // 同城交通耗时变更后，立即在本地顺推当日后续站点时刻（遇已锁定跨城班次停止）
    final newDur = result.transport.durationMinutes;
    if (!result.isLocked && !hubChanged && targetDay != null && locIdx >= 0 && newDur != null) {
      final oldArrMin = parseClockMinutes(loc.arrivalTime);
      final initialPrevLeave = parseClockMinutes(prevLoc?.leaveTime) ??
          (oldArrMin != null ? oldArrMin - (oldDur ?? newDur) : null);
      if (initialPrevLeave != null) {
        var curPrevLeave = initialPrevLeave;
        for (var m = locIdx; m < targetDay.locations.length; m++) {
          final cur = targetDay.locations[m];
          if (m > locIdx &&
              cur.transport?.scope == TransportScope.intercity &&
              cur.transport?.isFixed == true) {
            break;
          }
          final edgeDur = m == locIdx
              ? newDur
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
          final curLeave = curArr + stay;
          cur.leaveTime = ElementTimelineEngine.formatHHmm(curLeave);
          curPrevLeave = curLeave;
        }
      }
    }

    _persistDays(days);
    await context.read<TripProvider>().updateTrip(widget.trip);
    if (!mounted) return;

    final no = result.transport.flightNumber;
    final catalogHint = result.savedToCatalog ? '（已存入航班库）' : '';
    if (result.isLocked || hubChanged) {
      setState(() {
        _needsRecalc = true;
        _anchor.markDirty();
      });
      final hubText = (hubChanged && prevLoc != null)
          ? '已切换至 ${prevLoc.name} → ${loc.name}（${no ?? '班次'}）$catalogHint'
          : '已选定 ${no ?? '班次'} ${result.departureTime ?? ''}→${result.arrivalTime ?? ''}$catalogHint';
      await _recalcSchedule(
        successPrefix: '$hubText，已重算前后交通与时刻',
        fallbackMessage: '$hubText，请手动重算前后交通时刻',
      );
      return;
    }

    setState(() {
      _needsRecalc = false;
      _recalcFailed = false;
      _showSyncedBadge = true;
      _anchor.markDirty();
    });
    _syncedBadgeCtrl.forward(from: 0);
    CraftHaptics.selection();
    final durText = result.transport.durationMinutes != null
        ? '（${formatDurationMinutes(result.transport.durationMinutes!)}）'
        : '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已切换为${result.transport.displayName}$durText，后续时刻已同步更新'),
      ),
    );
  }

  Future<void> _moveLocationToDay(Location loc) async {
    final days = _days;
    var fromDayIdx = -1;
    for (var i = 0; i < days.length; i++) {
      if (days[i].locations.any((l) => l.id == loc.id)) {
        fromDayIdx = i;
        break;
      }
    }
    if (fromDayIdx < 0) return;

    final targetIdx = await showModalBottomSheet<int>(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
              child: Text(
                '将「${loc.name}」移动到哪一天？',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: PreviewColors.ink),
              ),
            ),
            for (var i = 0; i < days.length; i++)
              ListTile(
                enabled: i != fromDayIdx,
                leading: CircleAvatar(
                  radius: 14,
                  backgroundColor: i == fromDayIdx ? PreviewColors.line : PreviewColors.dateBarBg,
                  child: Text(
                    'D${days[i].dayNumber}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: i == fromDayIdx ? PreviewColors.sub : PreviewColors.green2,
                    ),
                  ),
                ),
                title: Text('第 ${days[i].dayNumber} 天（${days[i].date.month}/${days[i].date.day}）'),
                trailing: i == fromDayIdx ? const Text('当前天', style: TextStyle(fontSize: 11, color: PreviewColors.sub)) : null,
                onTap: () => Navigator.pop(ctx, i),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );

    if (targetIdx == null || targetIdx == fromDayIdx || !mounted) return;
    final fromList = List<Location>.from(days[fromDayIdx].locations)..removeWhere((l) => l.id == loc.id);
    final toList = List<Location>.from(days[targetIdx].locations)..add(loc);
    days[fromDayIdx] = TripDay(
      id: days[fromDayIdx].id,
      date: days[fromDayIdx].date,
      dayNumber: days[fromDayIdx].dayNumber,
      locations: fromList,
    );
    days[targetIdx] = TripDay(
      id: days[targetIdx].id,
      date: days[targetIdx].date,
      dayNumber: days[targetIdx].dayNumber,
      locations: toList,
    );
    _persistDays(days);
    await context.read<TripProvider>().updateTrip(widget.trip);
    if (!mounted) return;
    CraftHaptics.light();
    _scheduleAutoRecalc();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已将「${loc.name}」移到第 ${days[targetIdx].dayNumber} 天，即将自动重算'),
      ),
    );
  }

  // ---------------- 三态切换与双轨实时感知 ----------------

  // ---------------- 「⋯」更多菜单（收起所有低频行程级操作） ----------------

  void _showMoreMenu() {
    final manifest = BookingManifestBuilder.build(widget.trip);
    final actionable = manifest.actionableTotal <= 0 ? manifest.totalCount : manifest.actionableTotal;
    final photoTotal = widget.trip.allLocations.fold<int>(0, (s, l) => s + l.photoIds.length);
    final modeLabel = switch (_mode) {
      _PreviewMode.plan => '规划',
      _PreviewMode.go => '出行',
      _PreviewMode.memory => '回忆',
    };

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: CraftPalette.canvas,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: CraftPalette.hairline,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                // 视图模式切换（默认自动按行程日期）
                Text(
                  '当前视图：$modeLabel${_manualModeOverride == null ? '（按日期自动）' : ''}',
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: CraftPalette.inkSub),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    _modeChip(ctx, '自动', _manualModeOverride == null, () {
                      Navigator.pop(ctx);
                      _setModeOverride(null);
                    }),
                    _modeChip(ctx, '规划', _manualModeOverride == _PreviewMode.plan, () {
                      Navigator.pop(ctx);
                      _setModeOverride(_PreviewMode.plan);
                    }),
                    _modeChip(ctx, '出行', _manualModeOverride == _PreviewMode.go, () {
                      Navigator.pop(ctx);
                      _setModeOverride(_PreviewMode.go);
                    }),
                    _modeChip(ctx, '回忆', _manualModeOverride == _PreviewMode.memory, () {
                      Navigator.pop(ctx);
                      _setModeOverride(_PreviewMode.memory);
                    }),
                  ],
                ),
                const SizedBox(height: 12),
                // 全行程总表快捷行
                Row(
                  children: [
                    Expanded(
                      child: _sheetSummaryBtn(
                        Icons.confirmation_number_outlined,
                        '票务总表 ${manifest.bookedCount}/$actionable',
                        OctopusColors.primaryInk,
                        () {
                          Navigator.pop(ctx);
                          _openBookingHub();
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _sheetSummaryBtn(
                        Icons.photo_library_outlined,
                        photoTotal > 0 ? '全部相册 $photoTotal' : '全部相册',
                        const Color(0xFFB26A00),
                        () {
                          Navigator.pop(ctx);
                          _openPhotoAlbum();
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _menuTile(Icons.tune_rounded, '行程松紧弹簧（急行军 ↔ 躺平）', () {
                  Navigator.pop(ctx);
                  _openSpringSheet(_activeDayIndex);
                }),
                _menuTile(Icons.auto_fix_high_rounded, '重新校准交通与时刻', () {
                  Navigator.pop(ctx);
                  _recalcSchedule();
                }),
                _menuTile(Icons.edit_outlined, '编辑行程', () {
                  Navigator.pop(ctx);
                  _openEdit();
                }),
                _menuTile(Icons.group_outlined, widget.trip.members.isEmpty ? '添加同行成员' : '管理同行成员 (${widget.trip.members.length})', () {
                  Navigator.pop(ctx);
                  _openMembers();
                }),
                _menuTile(Icons.wb_sunny_outlined, '查看当日天气与周边指南', () {
                  Navigator.pop(ctx);
                  _openLocalGuide();
                }),
                _menuTile(Icons.ios_share_rounded, '生成行程海报', () {
                  Navigator.pop(ctx);
                  _showPosterSheet();
                }),
                _menuTile(Icons.bookmark_border_rounded, '保存行程', () {
                  Navigator.pop(ctx);
                  _saveTrip();
                }),
                if (widget.trip.days.any((d) => d.locations
                    .any((l) => l.hasActualTiming || (l.transport?.hasActualTiming ?? false))))
                  _menuTile(Icons.restore_rounded, '清空已记录的真实打卡时刻', () async {
                    Navigator.pop(ctx);
                    final provider = context.read<TripProvider>();
                    ElementTimelineEngine.clearAllActualTimings(widget.trip);
                    await provider.updateTrip(widget.trip);
                    if (!mounted) return;
                    setState(_anchor.markDirty);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已清空真实打卡时刻，恢复纯规划视图')),
                    );
                  }),
                ValueListenableBuilder<bool>(
                  valueListenable: CraftSfx.enabledNotifier,
                  builder: (_, on, __) => SwitchListTile.adaptive(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                    dense: true,
                    activeTrackColor: OctopusColors.primary,
                    value: on,
                    title: const Text('界面微音效', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: CraftPalette.ink)),
                    onChanged: (_) => CraftSfx.toggleEnabled(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _modeChip(BuildContext ctx, String label, bool selected, VoidCallback onTap) {
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: selected ? OctopusColors.primaryInk : CraftPalette.ink,
        ),
      ),
      selected: selected,
      selectedColor: OctopusColors.primarySoft,
      backgroundColor: Colors.white,
      side: BorderSide(color: selected ? OctopusColors.primary : CraftPalette.hairline),
      onSelected: (_) => onTap(),
    );
  }

  Widget _sheetSummaryBtn(IconData icon, String label, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: CraftPalette.hairline),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _menuTile(IconData icon, String label, VoidCallback onTap) {
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 6),
      leading: Icon(icon, size: 20, color: CraftPalette.ink),
      title: Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: CraftPalette.ink)),
      trailing: const Icon(Icons.chevron_right_rounded, size: 18, color: CraftPalette.inkDim),
      onTap: onTap,
    );
  }

  Future<void> _setModeOverride(_PreviewMode? override) async {
    setState(() {
      _manualModeOverride = override;
      _anchor.markDirty();
    });
    _gpsPollTimer?.cancel();
    _gpsPollTimer = null;
    if (_mode == _PreviewMode.go) {
      await _bootstrapLiveGps();
    }
  }

  Future<void> _bootstrapLiveGps() async {
    final perm = await _locationTracker.checkPermission();
    if (!mounted) return;
    setState(() => _locationPermission = perm);
    if (perm == LocationPermissionStatus.granted) {
      await _sampleGpsOnce(silentIfNoChange: true);
      if (!mounted || _mode != _PreviewMode.go) return;
      _gpsPollTimer = Timer.periodic(const Duration(seconds: 25), (_) {
        if (mounted && _mode == _PreviewMode.go) {
          _sampleGpsOnce(silentIfNoChange: true);
        }
      });
    }
  }

  Future<void> _requestLocationAndTrack() async {
    final perm = await _locationTracker.requestPermission();
    if (!mounted) return;
    setState(() => _locationPermission = perm);
    if (perm == LocationPermissionStatus.granted) {
      await _sampleGpsOnce();
      _gpsPollTimer?.cancel();
      _gpsPollTimer = Timer.periodic(const Duration(seconds: 25), (_) {
        if (mounted && _mode == _PreviewMode.go) {
          _sampleGpsOnce(silentIfNoChange: true);
        }
      });
    } else {
      setState(() {
        _locationStatusMsg = '未获得定位权限，已自动降级为「手动打卡 / 照片 EXIF 反推」辅助模式';
      });
    }
  }

  Future<void> _sampleGpsOnce({bool silentIfNoChange = false}) async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      final pos = await _locationTracker.getCurrentPosition();
      if (!mounted) return;
      if (pos == null) {
        if (!silentIfNoChange) {
          setState(() => _locationStatusMsg = '暂未获取到有效 GPS 信号，可先手动记录到达/离开');
        }
        return;
      }
      final days = _days;
      // 仅在当天日历匹配真实行程某一天时才自动写入，避免在未来/非行程日造成幽灵打卡
      final stampDate = DateTime(pos.timestamp.year, pos.timestamp.month, pos.timestamp.day);
      final matchIdx = days.indexWhere(
        (d) => d.date.year == stampDate.year && d.date.month == stampDate.month && d.date.day == stampDate.day,
      );
      if (matchIdx < 0) {
        if (!silentIfNoChange || _locationStatusMsg.isEmpty) {
          setState(() {
            _locationStatusMsg =
                '当前不在行程日期内（${widget.trip.startDate.month}/${widget.trip.startDate.day} 出发），出行当日将自动感知到达与离开';
          });
        }
        return;
      }
      final day = days[matchIdx];
      final outcome = ElementTimelineEngine.applyGpsPosition(
        day: day,
        latitude: pos.latitude,
        longitude: pos.longitude,
        timestamp: pos.timestamp,
      );
      if (outcome.changed) {
        _persistDays(days);
        await context.read<TripProvider>().updateTrip(widget.trip);
      }
      if (!mounted) return;
      setState(() {
        _locationStatusMsg = outcome.message;
        _anchor.markDirty();
      });
      if (outcome.changed) {
        CraftSfx.play(CraftSoundCue.success);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(outcome.message)));
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Widget _buildLiveModePanel(TripDay activeDay, DayElementTimeline timeline) {
    final permGranted = _locationPermission == LocationPermissionStatus.granted;
    final delay = timeline.currentDelayMinutes ?? 0;
    final delayChipText = delay > 3
        ? '晚 $delay 分钟'
        : (delay < -3 ? '早 ${-delay} 分钟' : '准点');
    final statusColor = timeline.alerts.any((a) => a.severity == LiveDelaySeverity.critical)
        ? CraftPalette.danger
        : (!permGranted || delay > 10 ? CraftPalette.warn : CraftPalette.ok);

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DynamicIslandPill(
            statusColor: statusColor,
            initiallyExpanded: timeline.alerts.isNotEmpty || !permGranted,
            compact: Row(
              children: [
                Text(
                  permGranted ? 'GPS 感知中' : '未开启定位 · 辅助模式',
                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                Text(
                  delayChipText,
                  style: CraftTypography.tabular(
                    fontSize: 11.5,
                    color: delay > 10 ? const Color(0xFFFFCA80) : const Color(0xFF9BE8C8),
                  ),
                ),
              ],
            ),
            expanded: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      permGranted ? Icons.gps_fixed_rounded : Icons.gps_off_rounded,
                      size: 15,
                      color: statusColor,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            permGranted ? '实时 GPS 位置感知 · $delayChipText' : '未开启定位权限 · 已切换照片/手动辅助',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white),
                          ),
                          if (_locationStatusMsg.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              _locationStatusMsg,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 10.5, color: Colors.white.withValues(alpha: 0.72)),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    TextButton(
                      onPressed: _locating
                          ? null
                          : (permGranted ? () => _sampleGpsOnce() : _requestLocationAndTrack),
                      style: TextButton.styleFrom(
                        backgroundColor: permGranted ? CraftPalette.ok : OctopusColors.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      child: Text(
                        _locating ? '定位中…' : (permGranted ? '立即感知' : '开启定位'),
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                if (timeline.alerts.isNotEmpty) const SizedBox(height: 8),
                for (final alert in timeline.alerts)
                  Container(
                    margin: const EdgeInsets.only(top: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                    decoration: BoxDecoration(
                      color: (alert.severity == LiveDelaySeverity.critical
                              ? CraftPalette.danger
                              : CraftPalette.warn)
                          .withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                      '${alert.title}：${alert.message}',
                      style: const TextStyle(fontSize: 10.5, height: 1.3, color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMemoryModePanel(DayElementTimeline timeline) {
    final total = timeline.elements.length;
    final pH = (timeline.totalPlannedDuration / 60.0).toStringAsFixed(1);
    final aH = (timeline.totalActualDuration / 60.0).toStringAsFixed(1);
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: const Color(0xFFEEF0FF),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'D${timeline.dayNumber} 双轨复盘 · 已完成 ${timeline.completedCount}/$total 个元素',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: OctopusColors.primaryInk,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '预计 ${pH}h vs 真实 ${aH}h · 📍${timeline.gpsCount} 📷${timeline.photoCount} ✋${timeline.manualCount}',
                    style: const TextStyle(fontSize: 10.5, color: PreviewColors.sub),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () => _openPhotoAlbum(),
              style: TextButton.styleFrom(
                backgroundColor: OctopusColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              child: const Text('照片反推/相册', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _recordPointActualTime(TripDay day, Location loc, {required bool isArrival}) async {
    final baseStr = isArrival ? (loc.actualArrivalTime ?? loc.arrivalTime) : (loc.actualLeaveTime ?? loc.leaveTime);
    final baseMin = parseClockMinutes(baseStr);
    final now = TimeOfDay.now();
    final initial = baseMin != null
        ? TimeOfDay(hour: (baseMin ~/ 60) % 24, minute: baseMin % 60)
        : now;
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
      helpText: isArrival ? '记录「${loc.name}」真实到达时间' : '记录「${loc.name}」真实离开时间',
    );
    if (picked == null || !mounted) return;
    final hhmm = '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    final ok = isArrival
        ? ElementTimelineEngine.recordPointArrival(day, loc.id, hhmm, source: ActualTimeSource.manual)
        : ElementTimelineEngine.recordPointLeave(day, loc.id, hhmm, source: ActualTimeSource.manual);
    if (!ok) return;
    _persistDays(_days);
    await context.read<TripProvider>().updateTrip(widget.trip);
    if (!mounted) return;
    setState(_anchor.markDirty);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已记录「${loc.name}」${isArrival ? '到达' : '离开'} $hhmm（已联动相邻交通线）')),
    );
  }

  Future<void> _recordLineActualTime(TripDay day, Location loc, Transport edge) async {
    final res = await OctopusBottomSheet.showDualTextInput(
      context,
      title: '记录「${edge.displayName} → ${loc.name}」真实时间',
      firstLabel: '真实出发/上车时间 (HH:mm)',
      secondLabel: '真实抵达/下车时间 (HH:mm)',
      firstInitial: edge.actualDepartureTime ?? edge.departureTime ?? '',
      secondInitial: edge.actualArrivalTime ?? edge.arrivalTime ?? '',
    );
    if (res == null || !mounted) return;
    final dep = res.first.trim();
    final arr = res.second.trim();
    ElementTimelineEngine.recordLineTiming(
      day,
      edge.id,
      depHHmm: dep.isEmpty ? null : dep,
      arrHHmm: arr.isEmpty ? null : arr,
      source: ActualTimeSource.manual,
    );
    _persistDays(_days);
    await context.read<TripProvider>().updateTrip(widget.trip);
    if (!mounted) return;
    setState(_anchor.markDirty);
  }

  // ---------------- 动态重算 ----------------

  void _scheduleAutoRecalc() {
    if (!mounted) return;
    setState(() {
      _needsRecalc = true;
      _recalcFailed = false;
      _showSyncedBadge = false;
      _anchor.markDirty();
    });
    if (widget.enableAutoRecalc) {
      _autoRecalcCtrl.forward(from: 0);
    }
  }

  Future<void> _recalcSchedule({
    String? successPrefix,
    String? fallbackMessage,
    bool silentSuccess = false,
  }) async {
    if (_recalculating) return;
    _autoRecalcCtrl.stop();
    setState(() {
      _recalculating = true;
      _recalcFailed = false;
    });
    try {
      final warnings = await context.read<TripProvider>().recalcTripSchedule(
            widget.trip,
            scope: 'trip',
          );
      if (!mounted) return;
      CraftHaptics.light();
      setState(() {
        _needsRecalc = false;
        _recalcFailed = false;
        _showSyncedBadge = true;
        _anchor.markDirty();
      });
      _syncedBadgeCtrl.forward(from: 0);
      if (!silentSuccess || warnings.isNotEmpty) {
        final base = successPrefix ?? '已重算全行程交通耗时与到达时刻';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(warnings.isEmpty ? base : '$base · ${warnings.first}'),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _recalcFailed = true;
        _needsRecalc = true;
        _showSyncedBadge = false;
      });
      if (!silentSuccess) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(fallbackMessage ?? '重算失败：$e'),
            action: SnackBarAction(label: '重试重算', onPressed: _recalcSchedule),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _recalculating = false);
    }
  }

  Future<void> _editExperienceNote(Location loc) async {
    final provider = context.read<TripProvider>();
    final saved = await OctopusBottomSheet.showTextInput(
      context,
      title: '「${loc.name}」游玩与避坑经验',
      initialValue: loc.experienceNote ?? '',
      hintText: '如：招牌菜、最佳机位、提前预约时间、避坑提醒…',
      maxLines: 3,
      clearLabel: (loc.experienceNote != null && loc.experienceNote!.isNotEmpty) ? '清空' : null,
    );
    if (saved == null || !mounted) return;
    loc.experienceNote = saved.trim().isEmpty ? null : saved.trim();
    _persistDays(_days);
    await provider.updateTrip(widget.trip);
    if (mounted) setState(_anchor.markDirty);
  }

  Future<void> _openBookingHub() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => TripBookingHubPage(trip: widget.trip)),
    );
    if (!mounted) return;
    setState(_anchor.markDirty);
  }

  Future<void> _openLocalGuide() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LocalGuidePage(
          trip: widget.trip,
          initialDayIndex: _activeDayIndex,
        ),
      ),
    );
    if (!mounted) return;
    setState(_anchor.markDirty);
  }

  Future<void> _openPhotoAlbum({String? initialLocationId, String? initialTransportId}) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TripPhotoAlbumPage(
          trip: widget.trip,
          initialLocationId: initialLocationId,
          initialTransportId: initialTransportId,
        ),
      ),
    );
    if (!mounted) return;
    setState(_anchor.markDirty);
  }
}
