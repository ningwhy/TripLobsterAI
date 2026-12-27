import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/price_quote.dart';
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
import '../utils/ota_deeplink.dart';
import '../providers/trip_provider.dart';
import '../widgets/timeline/day_anchor_table.dart';
import '../widgets/timeline/day_cost_bar.dart';
import '../widgets/timeline/day_group_header.dart';
import '../widgets/timeline/day_strip.dart';
import '../widgets/timeline/issue_note.dart';
import '../widgets/timeline/location_card.dart';
import '../widgets/timeline/members_bar.dart';
import '../widgets/timeline/overnight_hinge_bridge.dart';
import '../widgets/timeline/price_refresh_bar.dart';
import '../widgets/timeline/preview_top_bar.dart';
import '../widgets/timeline/timeline_row.dart';
import '../widgets/timeline/transport_connector.dart';
import 'trip_create_page.dart';
import 'trip_members_page.dart';
import 'trip_map_page.dart';
import 'route_poster_page.dart';
import 'schematic_map_page.dart';
import 'location_search_page.dart';
import 'trip_booking_hub_page.dart';
import 'local_guide_page.dart';
import 'trip_photo_album_page.dart';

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

  const TripPreviewPage({super.key, required this.trip});

  @override
  State<TripPreviewPage> createState() => _TripPreviewPageState();
}

// 【T04】已删除本页私有的 `_Slot / _slots() / _isConflict()`：
// 时刻重建与可执行性判据统一由 `itinerary_checker.dart` 提供（纯函数、可测、不依赖 context）。
// 保留两套推算逻辑是本次要消除的**第四处死逻辑**（旧判据只读 closeTime 的首段时刻）。

enum _PreviewMode { plan, go, memory }

class _TripPreviewPageState extends State<TripPreviewPage> {
  int _activeDayIndex = 0;
  _PreviewMode _mode = _PreviewMode.plan;
  bool _recalculating = false;
  bool _needsRecalc = false;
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

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _weather = WeatherRepository();
    _prices = PriceRepository(source: _priceSource);
    _prices.addListener(_onPricesChanged);
    _weather.addListener(_onWeatherChanged);
    _anchor = DayAnchorTable(dayCount: _days.length);
    // 天气并发预取（不阻塞首屏）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _weather.prefetch(_days);
      _scheduleMeasure();
    });
  }

  @override
  void dispose() {
    _gpsPollTimer?.cancel();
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

  void _scheduleMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _listKey.currentContext;
      if (ctx == null || !_scrollController.hasClients) return;
      final box = ctx.findRenderObject();
      if (box is! RenderBox) return;
      _anchor.measure(box, _scrollController.position);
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
    _anchor.isProgrammatic = true;
    final target = _anchor.targetFor(i);
    if (target == null) {
      // 偏移表尚未测量 → 下一帧重测后重试一次
      _scheduleMeasure();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final t = _anchor.targetFor(i);
        if (t != null) {
          _animateTo(t, i);
        } else {
          _anchor.isProgrammatic = false;
        }
      });
      return;
    }
    _animateTo(target, i);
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

  Future<void> _animateTo(double target, int i) async {
    await _scrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeInOut,
    );
    if (!mounted) return;
    _anchor.isProgrammatic = false;
    // 动画结束做一次 spy 校正（防停在两个分组之间）
    final idx = _anchor.activeIndex(_scrollController.offset);
    if (idx != _activeDayIndex) setState(() => _activeDayIndex = idx);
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
    final ymd = '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
    return '出发 $ymd · 共 ${widget.trip.totalDays} 天';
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

    return Scaffold(
      backgroundColor: PreviewColors.pageBg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            PreviewTopBar(
              onBack: () => Navigator.of(context).maybePop(),
              onRecalc: _recalcSchedule,
              recalculating: _recalculating,
              onEdit: _openEdit,
              onPoster: _showPosterSheet,
              onSave: _saveTrip,
              subtitle: _tripSubtitle,
            ),
            MembersBar(
              trip: widget.trip,
              onInvite: _onInvite,
              onTap: _openMembers,
            ),
            _buildTripMetaBar(),
            Container(
              color: PreviewColors.navy,
              padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
              child: DayStrip(
                days: days,
                activeIndex: _activeDayIndex,
                costTexts: costTexts,
                hasHome: hasHome,
                onTap: _onDayTap,
                scrollController: days.length > 7 ? _dayStripController : null,
              ),
            ),
            _buildModeSwitcher(),
            if (_mode == _PreviewMode.go) _buildLiveModePanel(activeDay, activeTimeline),
            if (_mode == _PreviewMode.memory) _buildMemoryModePanel(activeTimeline),
            _buildWorkspaceQuickStrip(),
            if (_needsRecalc) _buildRecalcPromptBanner(),
            PriceRefreshBar(
              loading: _prices.isLoading,
              // 【A-15】置灰**由数据源驱动**：只要有任一地点「既计价、又需要联网」就亮起。
              //
              // 两层判断缺一不可（架构师 v1.9 指出，采纳）：
              // - `supports(l)`    = 该类型是否被计价（餐饮/跨城 ✅，酒店/景点 ❌）
              // - `needsNetwork(l)` = 是否需要联网取价（本轮恒 false）
              // 少了 `supports` 的话，若将来出现「支持计价但数据随 payload 下发」的类型，
              // 按钮会亮起却拉回一条根本不会被引用的价 —— `priceOf` 首行即
              // `if (!supports(loc)) return null`，白烧配额且无任何报错。
              //
              // 本轮二者恒 false → 恒置灰；OTA 接入后只改 `requestKindFor` 一处即自动亮起。
              enabled: widget.trip.allLocations
                  .any((l) => _priceSource.supports(l) && _priceSource.needsNetwork(l)),
              // 无可刷项时兜底常驻说明，避免用户以为功能坏了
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
            icon: Icons.auto_awesome_rounded,
            label: '灵感库',
            color: CraftPalette.warn,
            onTap: () => Navigator.of(context).push(
              CircularRevealRoute<void>(
                centerOffset: Offset(
                  MediaQuery.of(context).size.width - 44,
                  MediaQuery.of(context).size.height - 84,
                ),
                page: const CraftShowcasePage(),
              ),
            ),
          ),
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
            onTap: _addLocationToDay,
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
    for (var k = 0; k < slots.length; k++) {
      final s = slots[k];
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
      final cardWidget = LocationCard(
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
      );
      rows.add(
        ParticleDissolve(
          dissolving: _dissolvingLocationId == loc.id,
          onDissolved: () => _commitRemoveLocation(loc),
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
            dotColor: TimelineRow.dotColorOf(loc, isTripStart: isTripStartDay && k == 0),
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
        ),
      );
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
    if (!result.hasAnyIssue) return const SizedBox.shrink();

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
    for (final issue in result.displayIssues) {
      if (issue.code != ItineraryIssueCode.ch09OpenHoursUnknown) continue;
      // 文案来自 checker（单一来源）：改了规则不会产生"摘要说 1 个、卡片说 2 个"的漂移
      rows.add(IssueNote(severity: IssueSeverity.neutral, text: issue.message));
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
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
            onPressed: _addLocationToDay,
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
      MaterialPageRoute(builder: (_) => TripCreatePage(trip: widget.trip)),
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

  Future<void> _addLocationToDay() async {
    final result = await Navigator.push<Location>(
      context,
      MaterialPageRoute(builder: (_) => const LocationSearchPage()),
    );
    if (result == null || !mounted) return;
    final days = _days;
    final i = _activeDayIndex;
    if (i >= days.length) return;
    final day = days[i];
    final locations = List<Location>.from(day.locations)..add(result);
    days[i] = TripDay(id: day.id, date: day.date, dayNumber: day.dayNumber, locations: locations);
    _persistDays(days); // FX-04：编辑即写回校正日期
    await context.read<TripProvider>().updateTrip(widget.trip);
    if (!mounted) return;
    setState(() {
      _needsRecalc = true;
      _anchor.markDirty();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已添加「${result.name}」到第${day.dayNumber}天'),
        action: SnackBarAction(label: '重算时刻', onPressed: _recalcSchedule),
      ),
    );
  }

  void _removeLocation(Location loc) {
    if (loc.fixed) {
      // 【裁 4】必去点保护由客户端维护
      CraftSfx.play(CraftSoundCue.warning);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('「${loc.name}」是必去点，不能移除')),
      );
      return;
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
        days[di] = TripDay(id: days[di].id, date: days[di].date, dayNumber: days[di].dayNumber, locations: list);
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
    setState(() {
      _dissolvingLocationId = null;
      _needsRecalc = true;
      _anchor.markDirty();
    });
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
              restoreDays[removedDayIdx] = TripDay(
                id: restoreDays[removedDayIdx].id,
                date: restoreDays[removedDayIdx].date,
                dayNumber: restoreDays[removedDayIdx].dayNumber,
                locations: list,
              );
              _persistDays(restoreDays);
              await provider.updateTrip(widget.trip);
              if (mounted) setState(_anchor.markDirty);
            }
          },
        ),
      ),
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

    final controller = TextEditingController(
      text: loc.manualCost == null ? '' : '${loc.manualCost}',
    );
    final raw = await showDialog<String?>(
      context: context,
      builder: (ctx) => _manualCostDialog(ctx, controller, loc.manualCost),
    );
    controller.dispose();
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

  Widget _manualCostDialog(
    BuildContext ctx,
    TextEditingController controller,
    int? initial,
  ) {
    return AlertDialog(
      title: const Text(
        PreviewStrings.manualCostDialogTitle,
        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: PreviewColors.ink),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            PreviewStrings.manualCostDialogHint,
            style: TextStyle(fontSize: 12, color: PreviewColors.sub),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: false, signed: false),
            decoration: const InputDecoration(
              prefixText: '¥ ',
              hintText: '0',
              isDense: true,
            ),
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
        ],
      ),
      actions: [
        // 已填过才给"清除"：没填过时该按钮毫无意义，且会让人以为有东西可清
        if (initial != null)
          TextButton(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text(PreviewStrings.manualCostClear),
          ),
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, controller.text),
          child: const Text('确定'),
        ),
      ],
    );
  }

  void _editStay(Location loc) {
    const options = [30, 60, 90, 120, 150, 180, 240];
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('停留时长', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: PreviewColors.ink)),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: options.map((m) {
                  final selected = loc.stayMinutes == m;
                  return ChoiceChip(
                    label: Text(formatDurationMinutes(m)),
                    selected: selected,
                    onSelected: (_) async {
                      Navigator.pop(ctx);
                      loc.stayMinutes = m;
                      final days = _days;
                      _persistDays(days);
                      await context.read<TripProvider>().updateTrip(widget.trip);
                      if (mounted) {
                        setState(() {
                          _needsRecalc = true;
                          _anchor.markDirty();
                        });
                      }
                    },
                    selectedColor: PreviewColors.priceGreenBg,
                    labelStyle: TextStyle(
                      fontSize: 13,
                      color: selected ? PreviewColors.green2 : PreviewColors.ink,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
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
    setState(() {
      _needsRecalc = true;
      _anchor.markDirty();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          syncedNextDay ? '已切换酒店并同步次日出发起点，可一键重算路线' : '已切换酒店，可一键重算次日出发交通时长',
        ),
        action: SnackBarAction(label: '立即重算', onPressed: _recalcSchedule),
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

  void _showLocationSheet(Location loc) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Text(loc.name,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: PreviewColors.ink)),
            ),
            if (loc.stayNote != null && loc.stayNote!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(loc.stayNote!, style: PreviewText.cardMeta),
                ),
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('查看房型与价格（跳转第三方）', style: PreviewText.cardMeta),
              ),
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.map_rounded, size: 20, color: PreviewColors.green),
              title: const Text('高德·详情与导航', style: TextStyle(fontSize: 14)),
              onTap: () {
                Navigator.pop(ctx);
                _openExternal(OtaDeepLink.build(loc, OtaDeepLink.nav));
              },
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.flight_takeoff_rounded, size: 20, color: PreviewColors.teal),
              title: Text('携程·${OtaDeepLink.buttonText(OtaDeepLink.purposeOf(loc))}',
                  style: const TextStyle(fontSize: 14)),
              onTap: () {
                Navigator.pop(ctx);
                _openOta(loc);
              },
            ),
            // 【TL-10 回归】旧版此处有「美团·比价」，重写时丢失，补回。
            // 用途固定传 meituan（不按地点类型推导）：任何地点都能比价。
            ListTile(
              dense: true,
              leading: const Icon(Icons.storefront_rounded, size: 20, color: Color(0xFFE58E26)),
              title: const Text('美团·比价', style: TextStyle(fontSize: 14)),
              onTap: () {
                Navigator.pop(ctx);
                _openOtaWith(loc, OtaDeepLink.meituan);
              },
            ),
            const Divider(height: 1, indent: 20, endIndent: 20),
            ListTile(
              dense: true,
              leading: const Icon(Icons.confirmation_number_outlined, color: PreviewColors.teal),
              title: const Text('进入一站式票务与预订管家'),
              onTap: () {
                Navigator.pop(ctx);
                _openBookingHub();
              },
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.lightbulb_outline_rounded, color: Color(0xFFE58E26)),
              title: const Text('记录吃玩与避坑经验'),
              onTap: () {
                Navigator.pop(ctx);
                _editExperienceNote(loc);
              },
            ),
            Row(
              children: [
                Expanded(
                  child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.arrow_upward_rounded, size: 18),
                    title: const Text('上移一站', style: TextStyle(fontSize: 13.5)),
                    onTap: () {
                      Navigator.pop(ctx);
                      _moveLocation(loc, -1);
                    },
                  ),
                ),
                Expanded(
                  child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.arrow_downward_rounded, size: 18),
                    title: const Text('下移一站', style: TextStyle(fontSize: 13.5)),
                    onTap: () {
                      Navigator.pop(ctx);
                      _moveLocation(loc, 1);
                    },
                  ),
                ),
              ],
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.alt_route_rounded, color: PreviewColors.teal),
              title: Text(loc.transport?.isIntercity == true ? '编辑跨城班次 / 航班号与起降时刻' : '编辑到达本站交通方式'),
              onTap: () {
                Navigator.pop(ctx);
                _editTransportEdge(loc);
              },
            ),
            if (_days.length > 1)
              ListTile(
                dense: true,
                leading: const Icon(Icons.drive_file_move_outlined, color: PreviewColors.green2),
                title: const Text('移到其他天'),
                onTap: () {
                  Navigator.pop(ctx);
                  _moveLocationToDay(loc);
                },
              ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.timelapse_outlined, color: PreviewColors.green2),
              title: const Text('调整停留时长'),
              onTap: () {
                Navigator.pop(ctx);
                _editStay(loc);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('从行程中移除', style: TextStyle(color: Colors.red)),
              onTap: () {
                Navigator.pop(ctx);
                _removeLocation(loc);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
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
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(OtaDeepLink.confirmTitle(purpose)),
        content: Text(OtaDeepLink.confirmText(loc, purpose)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('继续')),
        ],
      ),
    );
    if (go != true) return;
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

  // ---------------- 行程级点线元信息条 + 线编辑 + 跨天移动 ----------------

  Widget _buildTripMetaBar() {
    final t = widget.trip;
    final modeText = switch (t.tripMode) {
      TripMode.pureDrive => '🚗 纯自驾',
      TripMode.pureTransit => '🚄 公共交通',
      TripMode.transitPlusRental => '✈️+🚗 落地租车',
    };
    final partyText = t.children > 0 ? '${t.adults}大${t.children}小' : '${t.adults}成人';
    final budgetText = switch (t.budget) {
      'economy' => '经济档',
      'luxury' => '高档',
      _ => '舒适档',
    };
    final homeCity = t.homeLocation?.city?.trim();
    final chips = <String>[
      if (homeCity != null && homeCity.isNotEmpty) '🏠 $homeCity出发',
      modeText,
      '$partyText · ${t.rooms}间',
      budgetText,
    ];
    return Container(
      width: double.infinity,
      color: PreviewColors.navy,
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        children: chips
            .map(
              (c) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  c,
                  style: const TextStyle(fontSize: 10.5, color: Colors.white, fontWeight: FontWeight.w600),
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  Future<void> _editTransportEdge(Location loc) async {
    final existing = loc.transport;
    var scope = existing?.scope ??
        (loc.type == LocationType.transport ? TransportScope.intercity : TransportScope.intraCity);
    var type = existing?.type ??
        (scope == TransportScope.intercity ? TransportType.flight : TransportType.taxi);
    final noCtrl = TextEditingController(text: existing?.flightNumber ?? '');
    final depCtrl = TextEditingController(text: existing?.departureTime ?? '');
    final arrCtrl = TextEditingController(text: existing?.arrivalTime ?? '');
    final durCtrl = TextEditingController(
      text: (existing?.durationMinutes ?? loc.transportMinutes ?? 30).toString(),
    );

    const intercityTypes = [
      TransportType.flight,
      TransportType.highSpeedTrain,
      TransportType.train,
      TransportType.bus,
      TransportType.ship,
    ];
    const intraTypes = [
      TransportType.taxi,
      TransportType.subway,
      TransportType.transit,
      TransportType.selfDrive,
      TransportType.walk,
    ];

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final isInter = scope == TransportScope.intercity;
          final types = isInter ? intercityTypes : intraTypes;
          if (!types.contains(type)) type = types.first;
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).viewInsets.bottom + 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '编辑到达「${loc.name}」的交通线',
                    style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, color: PreviewColors.ink),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      ChoiceChip(
                        label: const Text('跨城大交通'),
                        selected: isInter,
                        selectedColor: PreviewColors.dateBarBg,
                        onSelected: (_) => setModalState(() => scope = TransportScope.intercity),
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: const Text('同城转场'),
                        selected: !isInter,
                        selectedColor: PreviewColors.dateBarBg,
                        onSelected: (_) => setModalState(() => scope = TransportScope.intraCity),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: types.map((tp) {
                      final tmp = Transport(type: tp, scope: scope);
                      return ChoiceChip(
                        label: Text(tmp.displayName, style: const TextStyle(fontSize: 12)),
                        selected: type == tp,
                        selectedColor: PreviewColors.dateBarBg,
                        onSelected: (_) => setModalState(() => type = tp),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  if (isInter) ...[
                    TextField(
                      controller: noCtrl,
                      decoration: const InputDecoration(
                        labelText: '航班号 / 车次（如 MU5104 / G12）',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: depCtrl,
                            decoration: const InputDecoration(
                              labelText: '出发时刻 (HH:mm)',
                              hintText: '08:30',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: arrCtrl,
                            decoration: const InputDecoration(
                              labelText: '到达时刻 (HH:mm)',
                              hintText: '10:40',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    TextField(
                      controller: durCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: '预计耗时（分钟）',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: PreviewColors.teal,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                      ),
                      child: const Text('保存交通线并更新时刻', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    final no = noCtrl.text.trim();
    final dep = depCtrl.text.trim();
    final arr = arrCtrl.text.trim();
    final dur = int.tryParse(durCtrl.text.trim());
    noCtrl.dispose();
    depCtrl.dispose();
    arrCtrl.dispose();
    durCtrl.dispose();

    if (saved != true || !mounted) return;

    int? computedDur = dur;
    if (scope == TransportScope.intercity) {
      final dm = parseClockMinutes(dep);
      final am = parseClockMinutes(arr);
      if (dm != null && am != null) {
        final diff = am >= dm ? am - dm : (am + 1440) - dm;
        if (diff > 0) computedDur = diff;
      }
    }

    final isLocked = scope == TransportScope.intercity && (no.isNotEmpty || (dep.isNotEmpty && arr.isNotEmpty));
    loc.transport = Transport(
      id: existing?.id,
      type: type,
      scope: scope,
      flightNumber: no.isNotEmpty ? no : null,
      departureTime: dep.isNotEmpty ? dep : existing?.departureTime,
      arrivalTime: arr.isNotEmpty ? arr : existing?.arrivalTime,
      durationMinutes: computedDur ?? existing?.durationMinutes,
      distance: existing?.distance,
      price: existing?.price,
      isFixed: isLocked ? true : existing?.isFixed,
      estimated: isLocked ? false : existing?.estimated,
      // 手动改交通线后清空过期的高德路线摘要，重算后刷新最新实时路线
      routeSummary: null,
      walkingMeters: null,
      transitCost: null,
      taxiCost: null,
    );
    if (computedDur != null) loc.transportMinutes = computedDur;
    if (isLocked && arr.isNotEmpty) loc.arrivalTime = arr;

    _persistDays(_days);
    await context.read<TripProvider>().updateTrip(widget.trip);
    if (!mounted) return;
    setState(() {
      _needsRecalc = true;
      _anchor.markDirty();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(isLocked ? '已锁定「${loc.name}」班次时刻' : '已更新到达「${loc.name}」的交通方式'),
        action: SnackBarAction(label: '重算后续时刻', onPressed: _recalcSchedule),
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
    setState(() {
      _needsRecalc = true;
      _anchor.markDirty();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已将「${loc.name}」移到第 ${days[targetIdx].dayNumber} 天'),
        action: SnackBarAction(label: '重算时刻', onPressed: _recalcSchedule),
      ),
    );
  }

  // ---------------- 三态切换与双轨实时感知 ----------------

  Widget _buildModeSwitcher() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(10, 8, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: SlidingSegmentedPill<_PreviewMode>(
              value: _mode,
              onChanged: _switchMode,
              activeColor: OctopusColors.primary,
              options: const [
                SegmentedPillOption(value: _PreviewMode.plan, label: '规划', icon: Icons.edit_calendar_outlined),
                SegmentedPillOption(value: _PreviewMode.go, label: '出行', icon: Icons.my_location_rounded),
                SegmentedPillOption(value: _PreviewMode.memory, label: '回忆', icon: Icons.auto_awesome_outlined),
              ],
            ),
          ),
          const SizedBox(width: 6),
          ValueListenableBuilder<bool>(
            valueListenable: CraftSfx.enabledNotifier,
            builder: (_, on, __) => InkWell(
              borderRadius: BorderRadius.circular(9),
              onTap: CraftSfx.toggleEnabled,
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: CraftPalette.surfaceMuted,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  on ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                  size: 16,
                  color: on ? OctopusColors.primary : CraftPalette.inkDim,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _switchMode(_PreviewMode next) async {
    if (_mode == next) return;
    setState(() {
      _mode = next;
      _anchor.markDirty();
    });
    _gpsPollTimer?.cancel();
    _gpsPollTimer = null;

    if (next == _PreviewMode.go) {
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
      final day = days[_activeDayIndex];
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
    final depCtrl = TextEditingController(text: edge.actualDepartureTime ?? edge.departureTime ?? '');
    final arrCtrl = TextEditingController(text: edge.actualArrivalTime ?? edge.arrivalTime ?? '');
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('记录「${edge.displayName} → ${loc.name}」真实时间', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: depCtrl,
              decoration: const InputDecoration(labelText: '真实出发/上车时间 (HH:mm)', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: arrCtrl,
              decoration: const InputDecoration(labelText: '真实抵达/下车时间 (HH:mm)', border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
        ],
      ),
    );
    final dep = depCtrl.text.trim();
    final arr = arrCtrl.text.trim();
    depCtrl.dispose();
    arrCtrl.dispose();
    if (saved != true || !mounted) return;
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

  // ---------------- 一站式工作台快捷条 & 动态重算 ----------------

  Widget _buildWorkspaceQuickStrip() {
    final manifest = BookingManifestBuilder.build(widget.trip);
    final actionable = manifest.actionableTotal <= 0 ? manifest.totalCount : manifest.actionableTotal;
    final photoTotal = widget.trip.allLocations.fold<int>(0, (s, l) => s + l.photoIds.length);

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: _hubPill(
              icon: Icons.confirmation_number_outlined,
              label: '票务预订 ${manifest.bookedCount}/$actionable',
              color: const Color(0xFF5B58D6),
              bg: const Color(0xFFEEF0FF),
              onTap: _openBookingHub,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: _hubPill(
              icon: Icons.explore_outlined,
              label: '天气与吃玩经验',
              color: const Color(0xFF0D9B84),
              bg: const Color(0xFFF0FBF8),
              onTap: _openLocalGuide,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: _hubPill(
              icon: Icons.photo_library_outlined,
              label: photoTotal > 0 ? '小队相册 ($photoTotal)' : '地点·人物相册',
              color: const Color(0xFFB26A00),
              bg: const Color(0xFFFFF8E1),
              onTap: () => _openPhotoAlbum(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _hubPill({
    required IconData icon,
    required String label,
    required Color color,
    required Color bg,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecalcPromptBanner() {
    return Container(
      color: const Color(0xFFFFF8E1),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Row(
        children: [
          const Icon(Icons.sync_rounded, size: 15, color: Color(0xFFB26A00)),
          const SizedBox(width: 6),
          const Expanded(
            child: Text(
              '站点顺序、住宿或停留已改动，建议重算真实车程与到达时刻',
              style: TextStyle(fontSize: 11.5, color: Color(0xFF7A4F01)),
            ),
          ),
          TextButton(
            onPressed: _recalculating ? null : _recalcSchedule,
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF5B58D6),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(_recalculating ? '重算中…' : '一键重算', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Future<void> _recalcSchedule() async {
    if (_recalculating) return;
    setState(() => _recalculating = true);
    try {
      final warnings = await context.read<TripProvider>().recalcTripSchedule(
            widget.trip,
            scope: 'trip',
          );
      if (!mounted) return;
      setState(() {
        _needsRecalc = false;
        _anchor.markDirty();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            warnings.isEmpty ? '已重算全行程交通耗时与到达时刻' : '已重算：${warnings.first}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('重算失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _recalculating = false);
    }
  }

  Future<void> _moveLocation(Location loc, int delta) async {
    final days = _days;
    for (var di = 0; di < days.length; di++) {
      final list = List<Location>.from(days[di].locations);
      final idx = list.indexWhere((l) => l.id == loc.id);
      if (idx < 0) continue;
      final nextIdx = idx + delta;
      if (nextIdx < 0 || nextIdx >= list.length) return;
      final item = list.removeAt(idx);
      list.insert(nextIdx, item);
      days[di] = TripDay(
        id: days[di].id,
        date: days[di].date,
        dayNumber: days[di].dayNumber,
        locations: list,
      );
      _persistDays(days);
      await context.read<TripProvider>().updateTrip(widget.trip);
      if (!mounted) return;
      setState(() {
        _needsRecalc = true;
        _anchor.markDirty();
      });
      return;
    }
  }

  Future<void> _editExperienceNote(Location loc) async {
    final provider = context.read<TripProvider>();
    final ctrl = TextEditingController(text: loc.experienceNote ?? '');
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('「${loc.name}」游玩与避坑经验', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '如：招牌菜、最佳机位、提前预约时间、避坑提醒…',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          if (loc.experienceNote != null && loc.experienceNote!.isNotEmpty)
            TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('清空')),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('保存')),
        ],
      ),
    );
    ctrl.dispose();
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
