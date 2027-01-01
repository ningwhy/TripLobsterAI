import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../design_craft/design_craft.dart';
import '../models/trip_models.dart';
import '../providers/trip_provider.dart';
import '../services/api_client.dart';
import '../theme/octopus_theme.dart';
import '../utils/booking_manifest.dart';
import '../utils/map_track_builder.dart';
import '../widgets/map/trip_share_poster_sheet.dart';
import 'ai_plan_page.dart';
import 'cloud_settings_page.dart';
import 'footprint_page.dart';
import 'gallery_page.dart';
import 'location_search_page.dart';
import 'trip_booking_hub_page.dart';
import 'trip_create_page.dart';
import 'trip_map_page.dart';
import 'trip_photo_album_page.dart';
import 'trip_preview_page.dart';

/// 章鱼旅行主壳层（弹性极光首页 + 真实 GCJ-02 足迹星图 + 时光相册 + 旅人中心 + 悬浮毛玻璃胶囊 Dock）
class HomePage extends StatefulWidget {
  final bool enableMapTiles;

  const HomePage({
    super.key,
    this.enableMapTiles = true,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;
  final ScrollController _homeScrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<TripProvider>().autoSync();
    });
  }

  @override
  void dispose() {
    _homeScrollCtrl.dispose();
    super.dispose();
  }

  void _switchTab(int tab) {
    if (_tab == tab) {
      if (tab == 0 && _homeScrollCtrl.hasClients && _homeScrollCtrl.offset > 0) {
        CraftSfx.play(CraftSoundCue.tap);
        _homeScrollCtrl.animateTo(
          0,
          duration: const Duration(milliseconds: 360),
          curve: Curves.easeOutCubic,
        );
      }
      return;
    }
    CraftSfx.play(CraftSoundCue.toggle);
    setState(() => _tab = tab);
  }

  @override
  Widget build(BuildContext context) {
    final darkStatusBar = _tab == 1 || _tab == 0;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: darkStatusBar ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        extendBody: true,
        backgroundColor: OctopusColors.cardPlain,
        body: IndexedStack(
          index: _tab,
          children: [
            _buildHomeTab(),
            FootprintPage(enableMapTiles: widget.enableMapTiles),
            const GalleryPage(),
            _buildMineTab(),
          ],
        ),
        bottomNavigationBar: _buildFloatingGlassDock(),
      ),
    );
  }

  // ================= 悬浮毛玻璃胶囊 Dock =================
  Widget _buildFloatingGlassDock() {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final padBottom = bottomInset > 0 ? bottomInset + 4 : 14.0;

    return Padding(
      padding: EdgeInsets.fromLTRB(18, 0, 18, padBottom),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            height: 64,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: _tab == 1
                  ? const Color(0xCC12192E)
                  : Colors.white.withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(32),
              border: Border.all(
                color: _tab == 1
                    ? Colors.white.withValues(alpha: 0.14)
                    : Colors.white.withValues(alpha: 0.9),
                width: 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: _tab == 1 ? 0.34 : 0.10),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Row(
              children: [
                _dockItem(0, Icons.explore_rounded, '探索'),
                _dockItem(1, Icons.public_rounded, '足迹'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: JellyTap(
                    sound: CraftSoundCue.pop,
                    onTap: _openCreateLaunchSheet,
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF8B7BFF), OctopusColors.primaryDeep],
                        ),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: OctopusColors.primary.withValues(alpha: 0.42),
                            blurRadius: 14,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: const Icon(Icons.add_rounded, color: Colors.white, size: 28),
                    ),
                  ),
                ),
                _dockItem(2, Icons.photo_library_rounded, '相册'),
                _dockItem(3, Icons.person_rounded, '我的'),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _dockItem(int tab, IconData icon, String label) {
    final active = _tab == tab;
    final dark = _tab == 1;
    final activeFg = dark ? const Color(0xFFFFE5A3) : OctopusColors.primaryInk;
    final inactiveFg = dark ? Colors.white.withValues(alpha: 0.56) : OctopusColors.sub;
    final activeBg = dark
        ? Colors.white.withValues(alpha: 0.12)
        : OctopusColors.primarySoft;

    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _switchTab(tab),
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: active ? activeBg : Colors.transparent,
              borderRadius: BorderRadius.circular(22),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 21, color: active ? activeFg : inactiveFg),
                const SizedBox(height: 1.5),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                    color: active ? activeFg : inactiveFg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ================= 弹性极光首页 Tab（零白顶撕裂 + iOS 阻尼回弹 + 吸顶毛玻璃） =================
  Widget _buildHomeTab() {
    final topInset = MediaQuery.of(context).padding.top;
    final heroBackdropBase = topInset + 298.0;

    return Stack(
      children: [
        // 动态拉伸极光背景：下拉时向上无缝延展至屏幕最顶端（彻底消灭白顶）
        AnimatedBuilder(
          animation: _homeScrollCtrl,
          builder: (context, _) {
            final offset = _homeScrollCtrl.hasClients ? _homeScrollCtrl.offset : 0.0;
            final h = (heroBackdropBase - offset).clamp(0.0, 960.0);
            if (h <= 0) return const SizedBox.shrink();
            return Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: h,
              child: ClipRRect(
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(offset > 80 ? 18 : 34),
                ),
                child: _buildAuroraBackdrop(),
              ),
            );
          },
        ),

        // 主弹性滚动列表
        Consumer<TripProvider>(
          builder: (context, provider, _) {
            final trips = provider.trips;
            final featuredTrip = provider.currentTrip ?? (trips.isNotEmpty ? trips.first : null);
            final home = provider.homeLocation;
            final city = (home != null && home.displayCity.isNotEmpty) ? home.displayCity : '定位出发城';

            return CustomScrollView(
              controller: _homeScrollCtrl,
              physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
              slivers: [
                CupertinoSliverRefreshControl(
                  onRefresh: () async {
                    CraftSfx.play(CraftSoundCue.pop);
                    await provider.syncNow();
                  },
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(18, topInset + 14, 18, 0),
                    child: _buildHeroContent(city),
                  ),
                ),
                if (featuredTrip != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
                      child: _buildBoardingPassCard(featuredTrip),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: _sectionHeader('精选灵感', trailing: '一键生成'),
                ),
                SliverToBoxAdapter(
                  child: _buildInspirationCarousel(),
                ),
                SliverToBoxAdapter(
                  child: _sectionHeader(
                    '我的行程',
                    trailing: trips.isEmpty ? null : '${trips.length} 份',
                  ),
                ),
                if (trips.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: _buildEmptyTripsCard(),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverList.separated(
                      itemCount: trips.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (context, idx) => _buildTripCard(trips[idx]),
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 120)),
              ],
            );
          },
        ),

        // 吸顶毛玻璃导航条（上滑 >64pt 平滑淡入，防止白色内容与状态栏相撞）
        AnimatedBuilder(
          animation: _homeScrollCtrl,
          builder: (context, _) {
            final offset = _homeScrollCtrl.hasClients ? _homeScrollCtrl.offset : 0.0;
            final t = ((offset - 64.0) / 72.0).clamp(0.0, 1.0);
            if (t <= 0.01) return const SizedBox.shrink();
            return Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Opacity(
                opacity: t,
                child: ClipRect(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                    child: Container(
                      padding: EdgeInsets.fromLTRB(18, topInset + 10, 14, 12),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.88),
                        border: Border(
                          bottom: BorderSide(color: OctopusColors.cardLine.withValues(alpha: t)),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Text('🐙', style: TextStyle(fontSize: 20)),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              '章鱼旅行',
                              style: TextStyle(
                                fontSize: 17.5,
                                fontWeight: FontWeight.w800,
                                color: OctopusColors.ink,
                              ),
                            ),
                          ),
                          JellyTap(
                            sound: CraftSoundCue.tap,
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const AiPlanPage()),
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [OctopusColors.primary, OctopusColors.primaryDeep],
                                ),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.auto_awesome_rounded, size: 13, color: Colors.white),
                                  SizedBox(width: 4),
                                  Text(
                                    'AI 规划',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildAuroraBackdrop() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF14112E), Color(0xFF312783), Color(0xFF6352E6)],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            right: -60,
            top: -50,
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFF9F8CFF).withValues(alpha: 0.38),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: -50,
            bottom: -40,
            child: Container(
              width: 210,
              height: 210,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFF38D4B8).withValues(alpha: 0.24),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroContent(String city) {
    const prompts = [
      ('🏰 上海迪士尼亲子', '上海'),
      ('🍃 杭州西湖漫游', '杭州'),
      ('🐼 成都美食4日', '成都'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
              ),
              child: const Text('🐙', style: TextStyle(fontSize: 21)),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                '章鱼旅行',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 23,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.2,
                ),
              ),
            ),
            JellyTap(
              sound: CraftSoundCue.tap,
              onTap: () => _editHomeLocation(context),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.location_on_rounded, size: 14, color: Color(0xFFFFE5A3)),
                    const SizedBox(width: 3),
                    Text(
                      city,
                      style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        const Text(
          '下一段旅程，从这里出发',
          style: TextStyle(
            color: Colors.white,
            fontSize: 21,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
          ),
        ),
        const SizedBox(height: 14),
        // 流光 AI 命令框
        BorderBeamCard(
          enabled: _tab == 0,
          borderRadius: 20,
          strokeWidth: 1.7,
          primaryColor: Colors.white,
          secondaryColor: const Color(0xFF9BE7FF),
          duration: const Duration(milliseconds: 4200),
          child: JellyTap(
            sound: CraftSoundCue.tap,
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const AiPlanPage()),
            ),
            child: Container(
              padding: const EdgeInsets.fromLTRB(15, 11, 8, 11),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF140D3A).withValues(alpha: 0.34),
                    blurRadius: 22,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Row(
                children: [
                  const Icon(Icons.auto_awesome_rounded, color: OctopusColors.primary, size: 22),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      '输入想去哪，或粘贴攻略…',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: OctopusColors.sub,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9.5),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [OctopusColors.primary, OctopusColors.primaryDeep],
                      ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Text(
                      'AI 规划',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(
            children: [
              for (final p in prompts)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: JellyTap(
                    sound: CraftSoundCue.tap,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => AiPlanPage(initialCity: p.$2)),
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                      ),
                      child: Text(
                        p.$1,
                        style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  // ---- 登机牌式当前/最近行程英雄卡 ----
  Widget _buildBoardingPassCard(Trip trip) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final start = DateTime(trip.startDate.year, trip.startDate.month, trip.startDate.day);
    final end = DateTime(trip.endDate.year, trip.endDate.month, trip.endDate.day);

    final String statusText;
    final Color statusColor;
    if (!today.isBefore(start) && !today.isAfter(end)) {
      statusText = '出行中 · D${today.difference(start).inDays + 1}';
      statusColor = const Color(0xFF1EB980);
    } else if (today.isBefore(start)) {
      final d = start.difference(today).inDays;
      statusText = d == 0 ? '今日出发' : '还有 $d 天出发';
      statusColor = OctopusColors.primary;
    } else {
      statusText = '已完成回忆';
      statusColor = const Color(0xFFD99026);
    }

    final manifest = BookingManifestBuilder.build(trip);
    final cities = <String>[];
    for (final l in trip.allLocations) {
      if (l.type == LocationType.home || l.isBoundaryMirror) continue;
      final c = (l.city ?? l.cityName).replaceAll(RegExp(r'市$'), '');
      if (c.isNotEmpty && !cities.contains(c)) cities.add(c);
    }
    final routeSummary = cities.isEmpty ? '${trip.totalDays}天行程' : cities.take(3).join(' · ');

    return JellyTap(
      sound: CraftSoundCue.tap,
      onTap: () {
        context.read<TripProvider>().setCurrentTrip(trip);
        Navigator.push(context, MaterialPageRoute(builder: (_) => TripPreviewPage(trip: trip)));
      },
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: OctopusColors.cardLine),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF1D1A42).withValues(alpha: 0.10),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          statusText,
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: statusColor),
                        ),
                      ),
                      const Spacer(),
                      if (manifest.pendingCount > 0)
                        Text(
                          '待备齐 ${manifest.pendingCount} 项',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFB26A00),
                          ),
                        )
                      else
                        const Text(
                          '全部就绪',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF1B8F5E),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    trip.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w900,
                      color: OctopusColors.ink,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${_formatDateRange(trip.startDate, trip.endDate)} · ${trip.totalDays}天 · $routeSummary',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: OctopusColors.sub,
                    ),
                  ),
                ],
              ),
            ),
            // 撕票虚线分隔
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: List.generate(
                  28,
                  (i) => Expanded(
                    child: Container(
                      height: 1,
                      color: i.isEven ? const Color(0xFFE3E7F0) : Colors.transparent,
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Row(
                children: [
                  _boardingAction(
                    icon: Icons.map_rounded,
                    label: '地图',
                    color: const Color(0xFF2563EB),
                    bg: const Color(0xFFEFF6FF),
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TripMapPage(trip: trip))),
                  ),
                  const SizedBox(width: 8),
                  _boardingAction(
                    icon: Icons.confirmation_number_rounded,
                    label: '比价票务',
                    color: const Color(0xFFD97706),
                    bg: const Color(0xFFFFF7E6),
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TripBookingHubPage(trip: trip))),
                  ),
                  const SizedBox(width: 8),
                  _boardingAction(
                    icon: Icons.photo_library_rounded,
                    label: '相册',
                    color: const Color(0xFF16A34A),
                    bg: const Color(0xFFECFDF3),
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TripPhotoAlbumPage(trip: trip))),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 42,
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: OctopusColors.primarySoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.arrow_forward_rounded, size: 19, color: OctopusColors.primaryInk),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _boardingAction({
    required IconData icon,
    required String label,
    required Color color,
    required Color bg,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: JellyTap(
        sound: CraftSoundCue.tap,
        onTap: onTap,
        child: Container(
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 4),
              Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: color)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionHeader(String title, {String? trailing}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 24, 18, 12),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w900,
              color: OctopusColors.ink,
              letterSpacing: -0.2,
            ),
          ),
          const Spacer(),
          if (trailing != null)
            Text(
              trailing,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: OctopusColors.sub),
            ),
        ],
      ),
    );
  }

  static const _inspo = [
    {'city': '杭州', 'title': '杭州', 'sub': '江南水乡 · 3日', 'emoji': '🍃', 'c1': 0xFF14453D, 'c2': 0xFF0E2A2F},
    {'city': '上海', 'title': '上海', 'sub': '外滩奇梦 · 4日', 'emoji': '🏙️', 'c1': 0xFF2B246D, 'c2': 0xFF18153E},
    {'city': '成都', 'title': '成都', 'sub': '烟火巴蜀 · 4日', 'emoji': '🐼', 'c1': 0xFF7C351E, 'c2': 0xFF3E1C14},
    {'city': '大理', 'title': '大理', 'sub': '风花雪月 · 5日', 'emoji': '🏔️', 'c1': 0xFF1B4965, 'c2': 0xFF0F2638},
  ];

  Widget _buildInspirationCarousel() {
    return SizedBox(
      height: 142,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _inspo.length,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (_, idx) {
          final d = _inspo[idx];
          return JellyTap(
            sound: CraftSoundCue.tap,
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => AiPlanPage(initialCity: d['city'] as String)),
            ),
            child: Container(
              width: 204,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(d['c1'] as int), Color(d['c2'] as int)],
                ),
                boxShadow: [
                  BoxShadow(
                    color: Color(d['c2'] as int).withValues(alpha: 0.28),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Stack(
                children: [
                  Positioned(
                    right: -4,
                    top: -2,
                    child: Text(d['emoji'] as String, style: const TextStyle(fontSize: 40)),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          d['sub'] as String,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        d['title'] as String,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 25,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildEmptyTripsCard() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: OctopusColors.cardLine),
      ),
      child: Column(
        children: [
          const Text('🧭', style: TextStyle(fontSize: 38)),
          const SizedBox(height: 10),
          const Text(
            '还没有行程',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: OctopusColors.ink),
          ),
          const SizedBox(height: 4),
          const Text(
            'AI 一句话规划，或用四步向导自由定制',
            style: TextStyle(fontSize: 13.5, color: OctopusColors.sub),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AiPlanPage())),
                  icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                  label: const Text('AI 一键规划', style: TextStyle(fontWeight: FontWeight.w800)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: OctopusColors.primary,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _createNewTrip(context),
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: const Text('四步创建', style: TextStyle(fontWeight: FontWeight.w800)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: OctopusColors.primaryInk,
                    side: const BorderSide(color: Color(0xFFD2CBFA), width: 1.4),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTripCard(Trip trip) {
    final stops = trip.allLocations.where((l) => l.type != LocationType.home && !l.isBoundaryMirror).length;
    return JellyTap(
      sound: CraftSoundCue.tap,
      onTap: () {
        context.read<TripProvider>().setCurrentTrip(trip);
        Navigator.push(context, MaterialPageRoute(builder: (_) => TripPreviewPage(trip: trip)));
      },
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 15, 10, 15),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: OctopusColors.cardLine),
          boxShadow: [
            BoxShadow(
              color: OctopusColors.ink.withValues(alpha: 0.04),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: OctopusColors.primarySoft,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                '${trip.totalDays}天',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                  color: OctopusColors.primaryInk,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    trip.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: OctopusColors.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${_formatDateRange(trip.startDate, trip.endDate)} · $stops 站${trip.members.isNotEmpty ? ' · ${trip.members.length}人' : ''}',
                    style: const TextStyle(fontSize: 13, color: OctopusColors.sub, fontWeight: FontWeight.w500),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => TripMapPage(trip: trip))),
              icon: const Icon(Icons.map_outlined, size: 20, color: OctopusColors.primaryInk),
              tooltip: '真实地图',
              visualDensity: VisualDensity.compact,
            ),
            IconButton(
              onPressed: () => _showTripMenu(trip),
              icon: const Icon(Icons.more_horiz_rounded, size: 21, color: OctopusColors.sub),
              tooltip: '更多操作',
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }

  // ================= 「+」创建启动器弹层 =================
  void _openCreateLaunchSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: OctopusColors.cardLine,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const Text(
                '开启新旅程',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: OctopusColors.ink),
              ),
              const SizedBox(height: 14),
              _launchTile(
                icon: Icons.auto_awesome_rounded,
                title: 'AI 智能规划',
                subtitle: '输入目的地或粘贴攻略，自动排好景点酒店与往返交通',
                gradient: const [Color(0xFF8B7BFF), Color(0xFF5D4BE0)],
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const AiPlanPage()));
                },
              ),
              const SizedBox(height: 10),
              _launchTile(
                icon: Icons.route_rounded,
                title: '四步向导创建',
                subtitle: '自由定制多城路线、出行节奏与同行成员',
                gradient: const [Color(0xFF28C79B), Color(0xFF159B74)],
                onTap: () {
                  Navigator.pop(ctx);
                  _createNewTrip(context);
                },
              ),
              const SizedBox(height: 10),
              TextButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  _joinSharedTripDialog(context);
                },
                icon: const Icon(Icons.group_add_rounded, size: 18, color: OctopusColors.primaryInk),
                label: const Text(
                  '输入 6 位邀请码加入同行小队',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: OctopusColors.primaryInk),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _launchTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required List<Color> gradient,
    required VoidCallback onTap,
  }) {
    return JellyTap(
      sound: CraftSoundCue.tap,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: gradient, begin: Alignment.topLeft, end: Alignment.bottomRight),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: Colors.white, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 3),
                  Text(subtitle, style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 12.5)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: Colors.white, size: 22),
          ],
        ),
      ),
    );
  }

  // ================= 我的 Tab（旅人中心 Bento Hub） =================
  Widget _buildMineTab() {
    final topInset = MediaQuery.of(context).padding.top;
    return Consumer<TripProvider>(
      builder: (context, provider, _) {
        final fpStats = FootprintAggregator.summarize(provider.trips, provider.footprints);
        final home = provider.homeLocation;
        final homeCity = (home != null && home.displayLabel.isNotEmpty)
            ? home.displayLabel
            : '未设置';

        return Container(
          color: OctopusColors.cardPlain,
          child: CustomScrollView(
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(16, topInset + 14, 16, 120),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    FutureBuilder<String?>(
                      future: ApiClient.username,
                      builder: (context, snap) {
                        final name = snap.data;
                        return JellyTap(
                          sound: CraftSoundCue.tap,
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const CloudSettingsPage()),
                          ),
                          child: Container(
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [Color(0xFF14112E), Color(0xFF3E31AC)],
                              ),
                              borderRadius: BorderRadius.circular(26),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF281F78).withValues(alpha: 0.28),
                                  blurRadius: 22,
                                  offset: const Offset(0, 10),
                                ),
                              ],
                            ),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      width: 56,
                                      height: 56,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.16),
                                        shape: BoxShape.circle,
                                        border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
                                      ),
                                      child: const Text('🐙', style: TextStyle(fontSize: 28)),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            name ?? '登录开启云同步',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 19,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            name != null ? '已连接云端 · 小队行程实时共享' : '多设备同步行程与小队相册',
                                            style: TextStyle(
                                              color: Colors.white.withValues(alpha: 0.72),
                                              fontSize: 12.5,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const Icon(Icons.chevron_right_rounded, color: Colors.white70),
                                  ],
                                ),
                                const SizedBox(height: 18),
                                Container(
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Row(
                                    children: [
                                      _mineStat('${provider.trips.length}', '行程'),
                                      _mineStatDivider(),
                                      _mineStat('${fpStats.cities.length}', '足迹城市'),
                                      _mineStatDivider(),
                                      _mineStat('${fpStats.totalStops}', '累计站点'),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                    // 2×2 Bento 快捷瓷砖
                    Row(
                      children: [
                        Expanded(
                          child: _bentoTile(
                            icon: Icons.group_add_rounded,
                            title: '加入同行',
                            sub: '6位邀请码',
                            color: OctopusColors.cardRed,
                            bg: const Color(0xFFFFEFF1),
                            onTap: () => _joinSharedTripDialog(context),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _bentoTile(
                            icon: Icons.home_rounded,
                            title: '常驻出发城',
                            sub: homeCity,
                            color: OctopusColors.cardOrange,
                            bg: const Color(0xFFFFF4EA),
                            onTap: () => _editHomeLocation(context),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _bentoTile(
                            icon: Icons.confirmation_number_rounded,
                            title: '票务管家',
                            sub: '4平台比价',
                            color: OctopusColors.primaryInk,
                            bg: OctopusColors.primarySoft,
                            onTap: () {
                              final t = provider.currentTrip ?? (provider.trips.isNotEmpty ? provider.trips.first : null);
                              if (t == null) {
                                Navigator.push(context, MaterialPageRoute(builder: (_) => const AiPlanPage()));
                                return;
                              }
                              Navigator.push(context, MaterialPageRoute(builder: (_) => TripBookingHubPage(trip: t)));
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ValueListenableBuilder<bool>(
                            valueListenable: CraftSfx.enabledNotifier,
                            builder: (context, enabled, _) => _bentoTile(
                              icon: enabled ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                              title: '触感微音效',
                              sub: enabled ? '已开启' : '已静音',
                              color: const Color(0xFF16A34A),
                              bg: const Color(0xFFECFDF3),
                              onTap: () => CraftSfx.toggleEnabled(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    // 简洁设置卡
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: OctopusColors.cardLine),
                      ),
                      child: Material(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(22),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            _mineListTile(
                              Icons.cloud_sync_rounded,
                              '云端同步与账号',
                              OctopusColors.primarySoft,
                              OctopusColors.primary,
                              () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudSettingsPage())),
                            ),
                            const Divider(height: 1, indent: 62, color: OctopusColors.cardLine),
                            _mineListTile(
                              Icons.auto_awesome_rounded,
                              '动效交互实验室',
                              const Color(0xFFFFF7E6),
                              const Color(0xFFD97706),
                              () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CraftShowcasePage())),
                            ),
                            const Divider(height: 1, indent: 62, color: OctopusColors.cardLine),
                            _mineListTile(
                              Icons.info_outline_rounded,
                              '关于章鱼旅行',
                              const Color(0xFFF1F5F9),
                              OctopusColors.ink,
                              _showAbout,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    const Center(
                      child: Text(
                        '章鱼旅行 · TripLobsterAI',
                        style: TextStyle(fontSize: 12, color: OctopusColors.sub, fontWeight: FontWeight.w500),
                      ),
                    ),
                  ]),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _mineStat(String value, String label) => Expanded(
        child: Column(
          children: [
            Text(
              value,
              style: CraftTypography.tabular(fontSize: 19, fontWeight: FontWeight.w900, color: Colors.white),
            ),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(fontSize: 11.5, color: Colors.white.withValues(alpha: 0.65))),
          ],
        ),
      );

  Widget _mineStatDivider() => Container(width: 1, height: 22, color: Colors.white.withValues(alpha: 0.16));

  Widget _bentoTile({
    required IconData icon,
    required String title,
    required String sub,
    required Color color,
    required Color bg,
    required VoidCallback onTap,
  }) {
    return JellyTap(
      sound: CraftSoundCue.tap,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: OctopusColors.cardLine),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, size: 20, color: color),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: OctopusColors.ink),
            ),
            const SizedBox(height: 2),
            Text(
              sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: OctopusColors.sub),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mineListTile(IconData icon, String title, Color bg, Color fg, VoidCallback onTap) {
    return ListTile(
      onTap: () {
        CraftSfx.play(CraftSoundCue.tap);
        onTap();
      },
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(11)),
        child: Icon(icon, color: fg, size: 19),
      ),
      title: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: OctopusColors.ink)),
      trailing: const Icon(Icons.chevron_right_rounded, size: 20, color: OctopusColors.sub),
    );
  }

  void _showTripMenu(Trip trip) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: OctopusColors.cardLine, borderRadius: BorderRadius.circular(999)),
            ),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.auto_awesome_rounded, color: OctopusColors.primary),
              title: const Text('生成分享海报', style: TextStyle(fontWeight: FontWeight.w700)),
              onTap: () {
                Navigator.pop(ctx);
                final built = MapTrackBuilder.buildInstantTracks(trip);
                TripSharePosterSheet.show(context, trip: trip, tracks: built.tracks);
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined, color: OctopusColors.primaryInk),
              title: const Text('编辑行程', style: TextStyle(fontWeight: FontWeight.w700)),
              onTap: () {
                Navigator.pop(ctx);
                context.read<TripProvider>().setCurrentTrip(trip);
                Navigator.push(context, MaterialPageRoute(builder: (_) => TripCreatePage(trip: trip)));
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded, color: OctopusColors.cardRed),
              title: const Text('删除行程', style: TextStyle(color: OctopusColors.cardRed, fontWeight: FontWeight.w700)),
              onTap: () {
                Navigator.pop(ctx);
                _confirmDeleteTrip(trip);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  String _formatDateRange(DateTime start, DateTime end) => '${start.month}/${start.day}–${end.month}/${end.day}';

  void _createNewTrip(BuildContext context) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => const TripCreatePage()));
  }

  void _editHomeLocation(BuildContext context) async {
    final provider = context.read<TripProvider>();
    final curHome = provider.homeLocation;
    final result = await Navigator.push<Location>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationSearchPage(
          forHome: true,
          initialCity: curHome?.displayCity,
        ),
      ),
    );
    if (result != null && context.mounted) {
      final newHome = HomeLocation(
        id: 'home',
        name: result.name,
        address: result.address,
        latitude: result.latitude ?? 0,
        longitude: result.longitude ?? 0,
        city: result.city,
        district: result.district,
      );
      await provider.setHomeLocation(newHome);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已设置家的位置：${newHome.displayLabel}')),
        );
      }
    }
  }

  void _confirmDeleteTrip(Trip trip) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除行程'),
        content: Text('确定要删除「${trip.name}」吗？此操作不可恢复。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              context.read<TripProvider>().deleteTrip(trip.id);
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已删除「${trip.name}」')));
            },
            style: TextButton.styleFrom(foregroundColor: OctopusColors.cardRed),
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }

  Future<void> _joinSharedTripDialog(BuildContext context) async {
    final token = await ApiClient.token;
    if (!context.mounted) return;
    if (token == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先登录后再输入邀请码加入同行行程')),
      );
      Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudSettingsPage()));
      return;
    }
    final codeCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dlg) => AlertDialog(
        title: const Text('加入同行小队'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: codeCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: '6 位邀请码'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: '你的昵称（选填）'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dlg, false), child: const Text('取消')),
          ElevatedButton(
            onPressed: () => Navigator.pop(dlg, true),
            style: ElevatedButton.styleFrom(backgroundColor: OctopusColors.primary, foregroundColor: Colors.white),
            child: const Text('加入'),
          ),
        ],
      ),
    );
    final code = codeCtrl.text.trim();
    final nick = nameCtrl.text.trim();
    codeCtrl.dispose();
    nameCtrl.dispose();
    if (ok != true || code.isEmpty || !context.mounted) return;
    try {
      final trip = await context.read<TripProvider>().joinSharedTrip(code: code, memberName: nick);
      if (!context.mounted) return;
      CraftSfx.play(CraftSoundCue.success);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已加入「${trip.name}」')));
      Navigator.push(context, MaterialPageRoute(builder: (_) => TripPreviewPage(trip: trip)));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('加入失败：$e')));
    }
  }

  void _showAbout() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('🐙', style: TextStyle(fontSize: 40)),
              const SizedBox(height: 8),
              const Text('章鱼旅行 · TripLobsterAI', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
              const SizedBox(height: 8),
              const Text(
                '免费规划与记录每一段真实旅程：AI 一键排期 · 高德 GCJ-02 真实航迹与出片海报 · 四平台比价预订 · 小队照片自动归档。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, color: OctopusColors.sub, height: 1.5),
              ),
              const SizedBox(height: 18),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx),
                style: ElevatedButton.styleFrom(
                  backgroundColor: OctopusColors.primary,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(double.infinity, 46),
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: const Text('知道了', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
