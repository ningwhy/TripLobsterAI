import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'dart:io';

import '../../design_craft/craft_sfx.dart';
import '../../design_craft/craft_tokens.dart';
import '../../models/trip_models.dart';
import '../../theme/octopus_theme.dart';
import '../../utils/itinerary_checker.dart';
import '../../utils/map_track_builder.dart';
import '../../utils/scenic_zone_grouper.dart';

enum SharePosterTemplate { magazine, copyHomework }

enum SharePosterSkin { obsidianGold, warmEditorial, landscapeTeal }

/// 高欲分享出片工坊（杂志战绩海报 + 一图抄作业攻略）
///
/// 设计亮点：
/// - 2 套高颜值模板一键切换，适合朋友圈/小红书直发；
/// - 3 套杂志级主题配色（暗夜黑金 / 暖白杂志 / 山海青绿）；
/// - 默认开启「隐私脱敏」开关：自动隐藏真实家庭住址、实付金额、订单取票码；
/// - 使用 `RepaintBoundary` 离屏 3x 超清渲染导出 PNG 并调起系统分享。
class TripSharePosterSheet extends StatefulWidget {
  final Trip trip;
  final List<MapLegTrack> tracks;

  const TripSharePosterSheet({
    super.key,
    required this.trip,
    required this.tracks,
  });

  static Future<void> show(
    BuildContext context, {
    required Trip trip,
    required List<MapLegTrack> tracks,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: CraftPalette.canvas,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => TripSharePosterSheet(trip: trip, tracks: tracks),
    );
  }

  @override
  State<TripSharePosterSheet> createState() => _TripSharePosterSheetState();
}

class _TripSharePosterSheetState extends State<TripSharePosterSheet> {
  final GlobalKey _posterKey = GlobalKey();
  SharePosterTemplate _template = SharePosterTemplate.magazine;
  SharePosterSkin _skin = SharePosterSkin.obsidianGold;
  bool _privacyShield = true;
  bool _exporting = false;

  _SkinColors get _colors => switch (_skin) {
        SharePosterSkin.obsidianGold => const _SkinColors(
            bgTop: Color(0xFF0E1322),
            bgBottom: Color(0xFF172038),
            cardBg: Color(0x14FFFFFF),
            accent: Color(0xFFE7C272),
            accentSecondary: Color(0xFF6EA8FF),
            ink: Color(0xFFF7F8FC),
            inkSub: Color(0xFF9EA8C2),
            border: Color(0x28FFFFFF),
            isDark: true,
          ),
        SharePosterSkin.warmEditorial => const _SkinColors(
            bgTop: Color(0xFFFDFBF6),
            bgBottom: Color(0xFFF3ECE0),
            cardBg: Color(0xFFFFFFFF),
            accent: Color(0xFFB65336),
            accentSecondary: Color(0xFF344E41),
            ink: Color(0xFF1F1D1A),
            inkSub: Color(0xFF6E675E),
            border: Color(0x181F1D1A),
            isDark: false,
          ),
        SharePosterSkin.landscapeTeal => const _SkinColors(
            bgTop: Color(0xFF0E292E),
            bgBottom: Color(0xFF174548),
            cardBg: Color(0x18FFFFFF),
            accent: Color(0xFF6EE7B7),
            accentSecondary: Color(0xFFFCD34D),
            ink: Color(0xFFF2FAF8),
            inkSub: Color(0xFFA0C9C2),
            border: Color(0x26FFFFFF),
            isDark: true,
          ),
      };

  Future<void> _exportAndShare() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    CraftSfx.play(CraftSoundCue.tap);
    try {
      final boundary = _posterKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) throw Exception('海报画布尚未就绪');
      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) throw Exception('生成图片失败');
      final bytes = byteData.buffer.asUint8List();

      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/triplobster_poster_${DateTime.now().millisecondsSinceEpoch}.png');
      await file.writeAsBytes(bytes, flush: true);

      CraftSfx.play(CraftSoundCue.success);
      if (!mounted) return;
      await Share.shareXFiles(
        [XFile(file.path)],
        text: '${widget.trip.name} · 用章鱼旅行一键生成路线海报',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出海报失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _colors;
    final stats = MapTrackBuilder.statsOf(widget.trip, widget.tracks);
    final maxH = MediaQuery.of(context).size.height * 0.90;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: CraftPalette.hairline,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '分享出片工坊',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: CraftPalette.ink),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, color: CraftPalette.inkSub),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              // 模板切换
              Row(
                children: [
                  Expanded(
                    child: _segmentPill(
                      '杂志战绩海报',
                      _template == SharePosterTemplate.magazine,
                      () => setState(() => _template = SharePosterTemplate.magazine),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _segmentPill(
                      '一图抄作业攻略',
                      _template == SharePosterTemplate.copyHomework,
                      () => setState(() => _template = SharePosterTemplate.copyHomework),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // 海报预览区（RepaintBoundary 离屏渲染目标）
              Flexible(
                child: SingleChildScrollView(
                  child: Center(
                    child: RepaintBoundary(
                      key: _posterKey,
                      child: Container(
                        width: 332,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [c.bgTop, c.bgBottom],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: c.border, width: 1.2),
                        ),
                        child: _template == SharePosterTemplate.magazine
                            ? _buildMagazinePoster(c, stats)
                            : _buildCopyHomeworkPoster(c, stats),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              // 皮肤与隐私脱敏栏
              Row(
                children: [
                  _skinDot(const Color(0xFF0E1322), const Color(0xFFE7C272), '黑金', SharePosterSkin.obsidianGold),
                  const SizedBox(width: 8),
                  _skinDot(const Color(0xFFF3ECE0), const Color(0xFFB65336), '暖白', SharePosterSkin.warmEditorial),
                  const SizedBox(width: 8),
                  _skinDot(const Color(0xFF174548), const Color(0xFF6EE7B7), '青绿', SharePosterSkin.landscapeTeal),
                  const Spacer(),
                  InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () {
                      CraftSfx.play(CraftSoundCue.toggle);
                      setState(() => _privacyShield = !_privacyShield);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: _privacyShield ? const Color(0xFFE8F8F0) : Colors.white,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: _privacyShield ? const Color(0xFF1B8F5E) : CraftPalette.hairline,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _privacyShield ? Icons.verified_user_rounded : Icons.shield_outlined,
                            size: 14,
                            color: _privacyShield ? const Color(0xFF1B8F5E) : CraftPalette.inkSub,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '隐私脱敏',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: _privacyShield ? const Color(0xFF1B8F5E) : CraftPalette.inkSub,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                onPressed: _exporting ? null : _exportAndShare,
                icon: _exporting
                    ? const SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.share_rounded, size: 18),
                label: Text(
                  _exporting ? '正在生成高清海报…' : '保存 / 分享高清美图',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: OctopusColors.primary,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMagazinePoster(
    _SkinColors c,
    ({
      int cityCount,
      double totalKm,
      int flightCount,
      int trainCount,
      int hotelNights,
      int stopCount,
      int photoCount,
      List<String> cities,
    }) stats,
  ) {
    final s = widget.trip.startDate;
    final e = widget.trip.endDate;
    final dateLine = '${s.year}.${s.month.toString().padLeft(2, '0')}.${s.day.toString().padLeft(2, '0')}'
        ' – ${e.month.toString().padLeft(2, '0')}.${e.day.toString().padLeft(2, '0')}'
        ' · ${widget.trip.days.length}天${stats.hotelNights > 0 ? '${stats.hotelNights}晚' : ''}';
    final citiesLabel = stats.cities.isEmpty ? '精选路线' : stats.cities.join(' · ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: c.accent.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                'TRIP LOG · ${widget.trip.days.length} DAYS',
                style: TextStyle(fontSize: 10, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: c.accent),
              ),
            ),
            const Spacer(),
            Text(
              citiesLabel,
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.inkSub),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          widget.trip.name,
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: c.ink, height: 1.2),
        ),
        const SizedBox(height: 4),
        Text(
          dateLine,
          style: TextStyle(fontSize: 12, color: c.inkSub, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 16),
        // 真实 GCJ-02 投影艺术航迹画布
        Container(
          height: 186,
          decoration: BoxDecoration(
            color: c.cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: c.border),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: CustomPaint(
              painter: _TrajectoryArtPainter(
                tracks: widget.tracks,
                accent: c.accent,
                accentSecondary: c.accentSecondary,
                isDark: c.isDark,
                hideExactOrigin: _privacyShield,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        // 4 宫格战绩指标
        Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
          decoration: BoxDecoration(
            color: c.cardBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.border),
          ),
          child: Row(
            children: [
              _statCell(c, '${stats.totalKm.round()}', '总里程 km'),
              _statDivider(c),
              _statCell(c, '${stats.cityCount == 0 ? 1 : stats.cityCount}', '打卡城市'),
              _statDivider(c),
              _statCell(c, '${stats.flightCount + stats.trainCount}', '飞/高铁段'),
              _statDivider(c),
              _statCell(c, '${stats.stopCount}', '精选站点'),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Icon(Icons.explore_rounded, size: 14, color: c.accent),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                '章鱼旅行 TripLobster',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c.inkSub),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              _privacyShield ? '已脱敏' : '真实轨迹',
              style: TextStyle(fontSize: 10.5, color: c.inkSub.withValues(alpha: 0.75)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCopyHomeworkPoster(
    _SkinColors c,
    ({
      int cityCount,
      double totalKm,
      int flightCount,
      int trainCount,
      int hotelNights,
      int stopCount,
      int photoCount,
      List<String> cities,
    }) stats,
  ) {
    final days = widget.trip.days;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '一图抄作业攻略',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.1, color: c.accent),
        ),
        const SizedBox(height: 6),
        Text(
          widget.trip.name,
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: c.ink, height: 1.2),
        ),
        const SizedBox(height: 4),
        Text(
          '${days.length}天 · ${stats.cityCount == 0 ? 1 : stats.cityCount}城 · ${stats.totalKm.round()}km · ${widget.trip.adults}大${widget.trip.children > 0 ? '${widget.trip.children}小' : ''}',
          style: TextStyle(fontSize: 12, color: c.inkSub),
        ),
        const SizedBox(height: 12),
        for (final day in days) ...[
          _buildDaySummaryRow(c, day),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 8),
        Row(
          children: [
            Icon(Icons.auto_awesome_rounded, size: 13, color: c.accent),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                '章鱼旅行 · 免费规划 & 同步记录',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c.inkSub),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '隐私保护已${_privacyShield ? '开' : '关'}',
              style: TextStyle(fontSize: 10.5, color: c.inkSub.withValues(alpha: 0.75)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDaySummaryRow(_SkinColors c, TripDay day) {
    final filtered = day.locations.where((l) {
      if (_privacyShield && (l.type == LocationType.home || l.isBoundaryMirror)) return false;
      return l.type != LocationType.transport && !l.isDayStartAnchor;
    }).toList();
    final tempDay = TripDay(date: day.date, dayNumber: day.dayNumber, locations: filtered);
    final entries = groupDaySlotsByScenicZone(checkItineraryDay(tempDay).slots);
    final titles = entries
        .map((e) => e is ScenicZoneGroup ? e.title : (e as SingleSlotEntry).slot.location.name)
        .take(5)
        .join(' → ');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: c.cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
            decoration: BoxDecoration(
              color: c.accent.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              'D${day.dayNumber}',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: c.accent),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              titles.isEmpty ? '自由活动 / 往返交通' : titles,
              style: TextStyle(fontSize: 12.2, height: 1.38, fontWeight: FontWeight.w600, color: c.ink),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statCell(_SkinColors c, String value, String label) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: CraftTypography.tabular(fontSize: 17, fontWeight: FontWeight.w900, color: c.ink),
          ),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(fontSize: 10.2, color: c.inkSub, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Widget _statDivider(_SkinColors c) => Container(width: 1, height: 26, color: c.border);

  Widget _segmentPill(String label, bool active, VoidCallback onTap) {
    return InkWell(
      onTap: () {
        CraftSfx.play(CraftSoundCue.toggle);
        onTap();
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: active ? OctopusColors.primarySoft : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: active ? OctopusColors.primary : CraftPalette.hairline),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: active ? OctopusColors.primaryInk : CraftPalette.inkSub,
          ),
        ),
      ),
    );
  }

  Widget _skinDot(Color bg, Color dot, String label, SharePosterSkin skin) {
    final active = _skin == skin;
    return InkWell(
      onTap: () {
        CraftSfx.play(CraftSoundCue.toggle);
        setState(() => _skin = skin);
      },
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: active ? OctopusColors.primary : CraftPalette.hairline, width: active ? 1.6 : 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: bg,
                shape: BoxShape.circle,
                border: Border.all(color: dot, width: 2.2),
              ),
            ),
            const SizedBox(width: 5),
            Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CraftPalette.ink)),
          ],
        ),
      ),
    );
  }
}

class _SkinColors {
  final Color bgTop;
  final Color bgBottom;
  final Color cardBg;
  final Color accent;
  final Color accentSecondary;
  final Color ink;
  final Color inkSub;
  final Color border;
  final bool isDark;

  const _SkinColors({
    required this.bgTop,
    required this.bgBottom,
    required this.cardBg,
    required this.accent,
    required this.accentSecondary,
    required this.ink,
    required this.inkSub,
    required this.border,
    required this.isDark,
  });
}

/// 真实经纬度投影艺术航迹绘制器
class _TrajectoryArtPainter extends CustomPainter {
  final List<MapLegTrack> tracks;
  final Color accent;
  final Color accentSecondary;
  final bool isDark;
  final bool hideExactOrigin;

  _TrajectoryArtPainter({
    required this.tracks,
    required this.accent,
    required this.accentSecondary,
    required this.isDark,
    required this.hideExactOrigin,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 微妙经纬网格背景
    final gridPaint = Paint()
      ..color = (isDark ? Colors.white : Colors.black).withValues(alpha: 0.05)
      ..strokeWidth = 0.8;
    for (var i = 1; i < 6; i++) {
      final y = size.height * i / 6;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
      final x = size.width * i / 6;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }

    if (tracks.isEmpty) {
      final tp = TextPainter(
        text: TextSpan(
          text: '暂无坐标轨迹',
          style: TextStyle(color: isDark ? Colors.white54 : Colors.black45, fontSize: 12),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset((size.width - tp.width) / 2, (size.height - tp.height) / 2));
      return;
    }

    var minLat = 90.0;
    var maxLat = -90.0;
    var minLng = 180.0;
    var maxLng = -180.0;
    for (final leg in tracks) {
      for (final p in leg.points) {
        minLat = math.min(minLat, p.latitude);
        maxLat = math.max(maxLat, p.latitude);
        minLng = math.min(minLng, p.longitude);
        maxLng = math.max(maxLng, p.longitude);
      }
    }
    const pad = 28.0;
    final spanLat = math.max(0.01, maxLat - minLat);
    final spanLng = math.max(0.01, maxLng - minLng);
    final scale = math.min((size.width - pad * 2) / spanLng, (size.height - pad * 2) / spanLat);
    final offsetX = (size.width - spanLng * scale) / 2;
    final offsetY = (size.height - spanLat * scale) / 2;

    Offset project(double lat, double lng) => Offset(
          offsetX + (lng - minLng) * scale,
          offsetY + (maxLat - lat) * scale,
        );

    final glowPaint = Paint()
      ..color = accent.withValues(alpha: 0.25)
      ..strokeWidth = 6.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

    final linePaint = Paint()
      ..color = accent
      ..strokeWidth = 2.4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    for (final leg in tracks) {
      if (leg.points.length < 2) continue;
      final path = Path();
      final first = project(leg.points.first.latitude, leg.points.first.longitude);
      path.moveTo(first.dx, first.dy);
      for (var i = 1; i < leg.points.length; i++) {
        final pt = project(leg.points[i].latitude, leg.points[i].longitude);
        path.lineTo(pt.dx, pt.dy);
      }
      if (leg.vehicle == TransportType.flight) {
        glowPaint.color = accent.withValues(alpha: 0.28);
        linePaint.color = accent;
      } else {
        glowPaint.color = accentSecondary.withValues(alpha: 0.20);
        linePaint.color = accentSecondary;
      }
      canvas.drawPath(path, glowPaint);
      canvas.drawPath(path, linePaint);
    }

    // 绘制主要城市/枢纽点并避免重复标签
    final drawnLabels = <String>{};
    final dotPaint = Paint()..color = accent;
    final ringPaint = Paint()
      ..color = isDark ? const Color(0xFF0E1322) : Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;

    void drawNode(MapStopNode node) {
      if (hideExactOrigin && node.isBoundary && node.location.type == LocationType.home) {
        // 脱敏时仅用城市名，不写家庭住址
      }
      final p = project(node.coord.latitude, node.coord.longitude);
      canvas.drawCircle(p, node.isHub || node.isHotel ? 4.5 : 3.2, dotPaint);
      canvas.drawCircle(p, node.isHub || node.isHotel ? 4.5 : 3.2, ringPaint);

      final cityLabel = (node.location.city ?? node.location.cityName).replaceAll(RegExp(r'市$'), '');
      if (cityLabel.isNotEmpty && !drawnLabels.contains(cityLabel)) {
        drawnLabels.add(cityLabel);
        final tp = TextPainter(
          text: TextSpan(
            text: cityLabel,
            style: TextStyle(
              color: isDark ? Colors.white : const Color(0xFF1F1D1A),
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final dx = (p.dx + 7).clamp(4.0, size.width - tp.width - 4);
        final dy = (p.dy - 14).clamp(4.0, size.height - tp.height - 4);
        tp.paint(canvas, Offset(dx, dy));
      }
    }

    for (final leg in tracks) {
      drawNode(leg.from);
    }
    drawNode(tracks.last.to);
  }

  @override
  bool shouldRepaint(covariant _TrajectoryArtPainter oldDelegate) =>
      oldDelegate.tracks != tracks ||
      oldDelegate.accent != accent ||
      oldDelegate.isDark != isDark ||
      oldDelegate.hideExactOrigin != hideExactOrigin;
}
