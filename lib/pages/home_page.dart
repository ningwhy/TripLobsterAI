import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../providers/trip_provider.dart';
import '../models/trip_models.dart';
import '../theme/app_colors.dart';
import '../theme/octopus_theme.dart';
import '../design_craft/design_craft.dart';
import '../services/api_client.dart';
import 'trip_create_page.dart';
import 'trip_preview_page.dart';
import 'trip_booking_hub_page.dart';
import 'local_guide_page.dart';
import 'trip_photo_album_page.dart';
import 'footprint_page.dart';
import 'location_search_page.dart';
import 'ai_plan_page.dart';
import 'cloud_settings_page.dart';
import 'gallery_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;
  Timer? _clockTimer;
  String _clock = '';
  final GlobalKey _tripSectionKey = GlobalKey();
  final GlobalKey _craftBtnKey = GlobalKey();

  void _openCraftShowcase() {
    Offset origin = const Offset(320, 88);
    final box = _craftBtnKey.currentContext?.findRenderObject();
    if (box is RenderBox) {
      origin = box.localToGlobal(Offset(box.size.width / 2, box.size.height / 2));
    }
    CraftSfx.play(CraftSoundCue.morph);
    Navigator.of(context).push(
      CircularRevealRoute<void>(
        centerOffset: origin,
        page: const CraftShowcasePage(),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _tickClock();
    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) => _tickClock());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<TripProvider>().autoSync();
    });
  }

  void _tickClock() {
    final now = DateFormat('H:mm').format(DateTime.now());
    if (now != _clock) setState(() => _clock = now);
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OctopusColors.cardPlain,
      body: IndexedStack(
        index: _tab,
        children: [
          _buildHomeTab(),
          const SafeArea(bottom: false, child: FootprintPage()),
          const SafeArea(bottom: false, child: GalleryPage()),
          SafeArea(bottom: false, child: _buildMineTab()),
        ],
      ),
      bottomNavigationBar: _buildBottomBar(),
    );
  }

  // ================= 底部导航（章鱼紫 FAB） =================
  Widget _buildBottomBar() {
    return SafeArea(
      top: false,
      child: SizedBox(
        height: 76,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                height: 62,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
                  border: const Border(
                    top: BorderSide(color: OctopusColors.cardLine, width: 1),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: OctopusColors.ink.withValues(alpha: 0.06),
                      blurRadius: 16,
                      offset: const Offset(0, -4),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    _navItem(0, Icons.home_rounded, '首页'),
                    _navItem(1, Icons.map_rounded, '足迹'),
                    const Spacer(),
                    _navItem(2, Icons.photo_library_rounded, '相册'),
                    _navItem(3, Icons.person_rounded, '我的'),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: Center(
                child: JellyTap(
                  sound: CraftSoundCue.pop,
                  onTap: () => _createNewTrip(context),
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [OctopusColors.primary, OctopusColors.primaryDeep],
                      ),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 3.5),
                      boxShadow: [
                        BoxShadow(
                          color: OctopusColors.primary.withValues(alpha: 0.38),
                          blurRadius: 14,
                          offset: const Offset(0, 5),
                        ),
                      ],
                    ),
                    child: const Icon(Icons.add_rounded, color: Colors.white, size: 30),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _navItem(int tab, IconData icon, String label) {
    final active = _tab == tab;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _tab = tab),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              decoration: BoxDecoration(
                color: active ? OctopusColors.primarySoft : Colors.transparent,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                children: [
                  Icon(
                    icon,
                    size: 21,
                    color: active ? OctopusColors.primary : OctopusColors.sub,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? OctopusColors.primaryInk : OctopusColors.sub,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ================= 首页 Tab（章鱼旅行新版） =================
  Widget _buildHomeTab() {
    return ListView(
      padding: const EdgeInsets.only(bottom: 28),
      children: [
        _buildHeroHeader(),
        _sectionTitle('一站式出行工具', badge: '全部打通'),
        _buildQuickActions(),
        _sectionTitle('精选灵感路线', icon: Icons.auto_awesome_rounded, iconColor: OctopusColors.primary),
        _buildInspirationRow(),
        _sectionTitle('我的行程', key: _tripSectionKey),
        Consumer<TripProvider>(
          builder: (context, provider, _) {
            if (provider.trips.isEmpty) return _buildEmptyState();
            return Column(
              children: provider.trips.map((t) => _buildTripCard(context, t)).toList(),
            );
          },
        ),
      ],
    );
  }

  Widget _buildHeroHeader() {
    final home = context.watch<TripProvider>().homeLocation;
    final city = (home?.city?.isNotEmpty ?? false) ? home!.city! : '上海';
    final topInset = MediaQuery.of(context).padding.top;

    return Container(
      padding: EdgeInsets.fromLTRB(18, topInset + 14, 18, 20),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF7C6DF7), Color(0xFF6352E6)],
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            right: -28,
            top: -26,
            child: Container(
              width: 130,
              height: 130,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
          ),
          Positioned(
            right: 48,
            top: 44,
            child: Container(
              width: 66,
              height: 66,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.07),
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
                    ),
                    child: const Center(child: Text('🐙', style: TextStyle(fontSize: 22))),
                  ),
                  const SizedBox(width: 11),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '章鱼旅行',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            letterSpacing: 0.4,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          '行程 · 票务 · 天气攻略 · 团队相册',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFFE6E3FF),
                          ),
                        ),
                      ],
                    ),
                  ),
                  GestureDetector(
                    key: _craftBtnKey,
                    onTap: _openCraftShowcase,
                    child: Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.auto_awesome_rounded, size: 13, color: Colors.white),
                          SizedBox(width: 3),
                          Text(
                            '灵感库',
                            style: TextStyle(fontSize: 11.5, color: Colors.white, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => _editHomeLocation(context),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.location_on_rounded, size: 13, color: Colors.white),
                          const SizedBox(width: 3),
                          Text(
                            city,
                            style: const TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _clock,
                            style: const TextStyle(fontSize: 11, color: Color(0xFFE4E0FF)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              // AI 智能规划 / 攻略导入主搜索条（05 克制流光边框）
              BorderBeamCard(
                borderRadius: 18,
                strokeWidth: 1.8,
                primaryColor: Colors.white,
                secondaryColor: const Color(0xFF9BE7FF),
                duration: const Duration(milliseconds: 4200),
                child: Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  elevation: 0,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () {
                      CraftSfx.play(CraftSoundCue.tap);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const AiPlanPage()),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        boxShadow: [
                          BoxShadow(
                          color: const Color(0xFF2E2278).withValues(alpha: 0.18),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.auto_awesome_rounded, color: OctopusColors.primary, size: 20),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '想去哪里玩？支持多城连玩与攻略粘贴',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: OctopusColors.ink,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'AI 自动排日程 · 算门票车票 · 查天气避坑',
                                style: TextStyle(fontSize: 11, color: OctopusColors.sub),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [OctopusColors.primary, OctopusColors.primaryDeep],
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Text(
                            'AI 规划',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String text, {IconData? icon, Color? iconColor, String? badge, Key? key}) {
    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 10),
      child: Row(
        children: [
          Container(
            width: 3.5,
            height: 15,
            decoration: BoxDecoration(
              color: OctopusColors.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            text,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: OctopusColors.ink,
            ),
          ),
          if (icon != null) ...[
            const SizedBox(width: 5),
            Icon(icon, size: 16, color: iconColor ?? OctopusColors.primary),
          ],
          if (badge != null) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: OctopusColors.primarySoft,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                badge,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: OctopusColors.primaryInk,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ---- 一站式出行工具（四语义色卡片） ----
  Widget _buildQuickActions() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: _quickActionCard(
              icon: Icons.edit_calendar_rounded,
              label: '四步建行程',
              sub: '选交通定酒店',
              accent: OctopusColors.primary,
              bg: OctopusColors.primarySoft,
              onTap: () => _createNewTrip(context),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _quickActionCard(
              icon: Icons.confirmation_number_rounded,
              label: '票务管家',
              sub: '车票酒店门票',
              accent: OctopusColors.cardRed,
              bg: const Color(0xFFFFEFF1),
              onTap: _openLatestBookingHub,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _quickActionCard(
              icon: Icons.wb_sunny_rounded,
              label: '当地指南',
              sub: '天气吃玩避坑',
              accent: OctopusColors.cardOrange,
              bg: const Color(0xFFFFF4EA),
              onTap: _openLatestLocalGuide,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _quickActionCard(
              icon: Icons.photo_camera_back_rounded,
              label: '团队相册',
              sub: '按地点人物管',
              accent: OctopusColors.cardGreen,
              bg: const Color(0xFFEAF9F2),
              onTap: _openLatestPhotoAlbum,
            ),
          ),
        ],
      ),
    );
  }

  Widget _quickActionCard({
    required IconData icon,
    required String label,
    required String sub,
    required Color accent,
    required Color bg,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: OctopusColors.cardLine),
            boxShadow: AppColors.cardShadow,
          ),
          child: Column(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
                child: Icon(icon, color: accent, size: 21),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: OctopusColors.ink,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 9.5, color: OctopusColors.sub),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Trip? _latestTrip() {
    final provider = context.read<TripProvider>();
    return provider.currentTrip ?? (provider.trips.isNotEmpty ? provider.trips.first : null);
  }

  void _openLatestBookingHub() {
    final trip = _latestTrip();
    if (trip == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('先用 AI 规划或四步引导创建一个行程，就能一键生成票务预订清单')),
      );
      Navigator.push(context, MaterialPageRoute(builder: (_) => const AiPlanPage()));
      return;
    }
    Navigator.push(context, MaterialPageRoute(builder: (_) => TripBookingHubPage(trip: trip)));
  }

  void _openLatestLocalGuide() {
    final trip = _latestTrip();
    if (trip == null) {
      final homeCity = context.read<TripProvider>().homeLocation?.city ?? '杭州';
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('先创建一个行程，就能查看每天当地天气、吃喝玩乐榜与避坑经验')),
      );
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => AiPlanPage(initialCity: homeCity)),
      );
      return;
    }
    Navigator.push(context, MaterialPageRoute(builder: (_) => LocalGuidePage(trip: trip)));
  }

  void _openLatestPhotoAlbum() {
    final trip = _latestTrip();
    if (trip == null) {
      setState(() => _tab = 2);
      return;
    }
    Navigator.push(context, MaterialPageRoute(builder: (_) => TripPhotoAlbumPage(trip: trip)));
  }

  // ---- 精选灵感路线（章鱼旅行语义渐变） ----
  static const _inspo = [
    {'city': '杭州', 'title': '杭州湖山慢游', 'sub': '3天 · 西湖灵隐', 'emoji': '🍃', 'c1': 0xFF7C6DF7, 'c2': 0xFF5B58D6},
    {'city': '上海', 'title': '上海 Citywalk', 'sub': '3天 · 外滩武康路', 'emoji': '🏙️', 'c1': 0xFF3FCB8E, 'c2': 0xFF23A670},
    {'city': '成都', 'title': '成都茶馆美食', 'sub': '4天 · 熊猫宽窄巷', 'emoji': '🐼', 'c1': 0xFFFFA45C, 'c2': 0xFFE87A35},
    {'city': '苏州', 'title': '苏杭多城走廊', 'sub': '5天 · 园林西湖', 'emoji': '🚄', 'c1': 0xFFFF6B7C, 'c2': 0xFFE34B60},
  ];

  Widget _buildInspirationRow() {
    return SizedBox(
      height: 132,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: _inspo
            .map((d) => Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: _inspoCard(d),
                ))
            .toList(),
      ),
    );
  }

  Widget _inspoCard(Map<String, dynamic> d) {
    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => AiPlanPage(initialCity: d['city'] as String)),
      ),
      child: Container(
        width: 148,
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(d['c1'] as int), Color(d['c2'] as int)],
          ),
          boxShadow: [
            BoxShadow(
              color: Color(d['c1'] as int).withValues(alpha: 0.26),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    d['sub'] as String,
                    style: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.w600),
                  ),
                ),
                Text(d['emoji'] as String, style: const TextStyle(fontSize: 22)),
              ],
            ),
            const Spacer(),
            Text(
              d['title'] as String,
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                Text(
                  '一键生成同款',
                  style: TextStyle(fontSize: 10.5, color: Colors.white.withValues(alpha: 0.88)),
                ),
                const SizedBox(width: 2),
                Icon(Icons.arrow_forward_rounded, size: 12, color: Colors.white.withValues(alpha: 0.9)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ---- 我的行程 ----
  Widget _buildEmptyState() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: OctopusColors.cardLine),
          boxShadow: AppColors.cardShadow,
        ),
        child: Column(
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: OctopusColors.primarySoft,
                borderRadius: BorderRadius.circular(22),
              ),
              child: const Center(child: Text('🐙', style: TextStyle(fontSize: 34))),
            ),
            const SizedBox(height: 14),
            const Text(
              '还没有规划中的行程',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: OctopusColors.ink),
            ),
            const SizedBox(height: 5),
            const Text(
              '用 AI 一键生成，或四步引导手动搭配交通与酒店',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: OctopusColors.sub),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const AiPlanPage()),
                    ),
                    icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                    label: const Text('AI 一键规划', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: OctopusColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _createNewTrip(context),
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const Text('四步创建', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: OctopusColors.primaryInk,
                      side: const BorderSide(color: Color(0xFFC9C2FA), width: 1.4),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTripCard(BuildContext context, Trip trip) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: OctopusColors.cardLine),
        boxShadow: AppColors.cardShadow,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () {
            context.read<TripProvider>().setCurrentTrip(trip);
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => TripPreviewPage(trip: trip)),
            );
          },
          onLongPress: () => _showTripMenu(context, trip),
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: const BoxDecoration(
                        color: OctopusColors.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        trip.name,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: OctopusColors.ink,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: OctopusColors.primarySoft,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '${trip.totalDays}天',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: OctopusColors.primaryInk,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.calendar_today_rounded, size: 13.5, color: OctopusColors.sub),
                    const SizedBox(width: 4),
                    Text(
                      _formatDateRange(trip.startDate, trip.endDate),
                      style: const TextStyle(fontSize: 12.5, color: OctopusColors.sub),
                    ),
                    const SizedBox(width: 14),
                    const Icon(Icons.place_outlined, size: 14.5, color: OctopusColors.sub),
                    const SizedBox(width: 3),
                    Text(
                      '${trip.allLocations.length}个地点',
                      style: const TextStyle(fontSize: 12.5, color: OctopusColors.sub),
                    ),
                    if (trip.members.isNotEmpty) ...[
                      const SizedBox(width: 14),
                      const Icon(Icons.people_outline_rounded, size: 14.5, color: OctopusColors.sub),
                      const SizedBox(width: 3),
                      Text(
                        '${trip.members.length}人同行',
                        style: const TextStyle(fontSize: 12.5, color: OctopusColors.sub),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                // 行程内一站式直达胶囊条
                Row(
                  children: [
                    _tripPill(
                      icon: Icons.confirmation_number_outlined,
                      label: '票务预订',
                      color: OctopusColors.cardRed,
                      bg: const Color(0xFFFFEFF1),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => TripBookingHubPage(trip: trip)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _tripPill(
                      icon: Icons.wb_sunny_outlined,
                      label: '天气指南',
                      color: OctopusColors.cardOrange,
                      bg: const Color(0xFFFFF4EA),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => LocalGuidePage(trip: trip)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _tripPill(
                      icon: Icons.photo_library_outlined,
                      label: '团队相册',
                      color: OctopusColors.cardGreen,
                      bg: const Color(0xFFEAF9F2),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => TripPhotoAlbumPage(trip: trip)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tripPill({
    required IconData icon,
    required String label,
    required Color color,
    required Color bg,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 13.5, color: color),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showTripMenu(BuildContext context, Trip trip) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined, color: OctopusColors.primaryInk),
              title: const Text('编辑行程'),
              onTap: () {
                Navigator.pop(ctx);
                context.read<TripProvider>().setCurrentTrip(trip);
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => TripCreatePage(trip: trip)),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: OctopusColors.cardRed),
              title: const Text('删除行程', style: TextStyle(color: OctopusColors.cardRed)),
              onTap: () {
                Navigator.pop(ctx);
                _confirmDeleteTrip(context, trip);
              },
            ),
          ],
        ),
      ),
    );
  }

  String _formatDateRange(DateTime start, DateTime end) {
    return '${start.month}/${start.day} - ${end.month}/${end.day}';
  }

  void _createNewTrip(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const TripCreatePage()),
    );
  }

  void _editHomeLocation(BuildContext context) async {
    final result = await Navigator.push<Location>(
      context,
      MaterialPageRoute(builder: (_) => const LocationSearchPage()),
    );

    if (result != null && context.mounted) {
      final homeLocation = HomeLocation(
        id: 'home',
        name: result.name,
        address: result.address,
        latitude: result.latitude ?? 0,
        longitude: result.longitude ?? 0,
        city: result.city,
        district: result.district,
      );
      await context.read<TripProvider>().setHomeLocation(homeLocation);

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已设置家的位置: ${result.name}')),
        );
      }
    }
  }

  void _confirmDeleteTrip(BuildContext context, Trip trip) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('删除行程'),
        content: Text('确定要删除「${trip.name}」吗？此操作不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              context.read<TripProvider>().deleteTrip(trip.id);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('已删除「${trip.name}」')),
              );
            },
            style: TextButton.styleFrom(foregroundColor: OctopusColors.cardRed),
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }

  // ================= 我的 Tab =================
  Widget _buildMineTab() {
    return Container(
      color: OctopusColors.cardPlain,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FutureBuilder<String?>(
            future: ApiClient.username,
            builder: (context, snap) {
              final name = snap.data;
              return GestureDetector(
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudSettingsPage())),
                child: Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [OctopusColors.primary, OctopusColors.primaryDeep],
                    ),
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: OctopusColors.primary.withValues(alpha: 0.28),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.22),
                          shape: BoxShape.circle,
                        ),
                        child: const Center(child: Text('🐙', style: TextStyle(fontSize: 26))),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name ?? '未登录',
                              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              name != null ? '已连接云端同步 · 团队行程实时共享' : '点击登录，开启云同步与小队协同相册',
                              style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.9)),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded, color: Colors.white),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: OctopusColors.cardLine),
              boxShadow: AppColors.cardShadow,
            ),
            child: Column(
              children: [
                _mineTile(Icons.cloud_sync_rounded, '云同步与服务器设置', OctopusColors.primarySoft, OctopusColors.primary,
                    () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudSettingsPage()))),
                const Divider(height: 1, indent: 56, color: OctopusColors.cardLine),
                _mineTile(Icons.group_add_rounded, '输入邀请码加入同行行程', const Color(0xFFFFEFF1), OctopusColors.cardRed,
                    () => _joinSharedTripDialog(context)),
                const Divider(height: 1, indent: 56, color: OctopusColors.cardLine),
                _mineTile(Icons.home_rounded, '家的位置', const Color(0xFFFFF4EA), OctopusColors.cardOrange,
                    () => _editHomeLocation(context)),
                const Divider(height: 1, indent: 56, color: OctopusColors.cardLine),
                _mineTile(Icons.map_rounded, '旅行足迹', const Color(0xFFEAF9F2), OctopusColors.cardGreen,
                    () => setState(() => _tab = 1)),
                const Divider(height: 1, indent: 56, color: OctopusColors.cardLine),
                _mineTile(Icons.info_outline_rounded, '关于章鱼旅行', OctopusColors.primarySoft, OctopusColors.primaryInk,
                    _showAbout),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const Center(
            child: Text('章鱼旅行 · TripLobsterAI v1.2', style: TextStyle(fontSize: 12, color: OctopusColors.sub)),
          ),
        ],
      ),
    );
  }

  Widget _mineTile(IconData icon, String title, Color bg, Color fg, VoidCallback onTap) {
    return ListTile(
      onTap: onTap,
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
        child: Icon(icon, color: fg, size: 20),
      ),
      title: Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: OctopusColors.ink)),
      trailing: const Icon(Icons.chevron_right_rounded, size: 20, color: OctopusColors.sub),
    );
  }

  Future<void> _joinSharedTripDialog(BuildContext context) async {
    final token = await ApiClient.token;
    if (!context.mounted) return;
    if (token == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先进入「云同步与服务器设置」注册/登录账号，再输入邀请码加入小队行程')),
      );
      Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudSettingsPage()));
      return;
    }
    final codeCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dlg) => AlertDialog(
        title: const Text('输入 6 位邀请码加入行程'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: codeCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: '6 位小队邀请码'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: '你的同行昵称（选填）'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dlg, false), child: const Text('取消')),
          ElevatedButton(
            onPressed: () => Navigator.pop(dlg, true),
            style: ElevatedButton.styleFrom(backgroundColor: OctopusColors.primary, foregroundColor: Colors.white),
            child: const Text('加入行程'),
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
      final trip = await context.read<TripProvider>().joinSharedTrip(
            code: code,
            memberName: nick,
          );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已加入「${trip.name}」')),
      );
      Navigator.push(context, MaterialPageRoute(builder: (_) => TripPreviewPage(trip: trip)));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('加入失败：$e')),
      );
    }
  }

  void _showAbout() {
    showAboutDialog(
      context: context,
      applicationName: '章鱼旅行 · TripLobsterAI',
      applicationVersion: 'v1.2',
      applicationIcon: const Text('🐙', style: TextStyle(fontSize: 34)),
      children: const [
        Text('一站式自由行智能副驾：单城/多城走廊规划 · 节假日可执行性体检 · 车票酒店门票预订管家 · 当地天气与吃喝玩乐指南 · 小队地点×人物相册同步'),
      ],
    );
  }
}
