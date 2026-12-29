import 'package:flutter/material.dart';

import '../../design_craft/craft_tokens.dart';
import '../../theme/octopus_theme.dart';
import '../../theme/preview_theme.dart';
import '../../utils/itinerary_checker.dart';
import '../../utils/scenic_zone_grouper.dart';

/// 主时间轴上的「同景点区域」折叠卡
///
/// 当连续多个吃/玩/购点位位于同一景点区域（如迪士尼小镇内的餐饮与钟楼），
/// 主时间轴只展示一张清爽的区域总卡，内部步行与细分游玩方案进入二级页面查看。
class ScenicZoneCard extends StatelessWidget {
  final ScenicZoneGroup group;
  final String arrivalText;
  final String leaveText;
  final bool hasBlockingIssue;
  final VoidCallback onTap;

  const ScenicZoneCard({
    super.key,
    required this.group,
    required this.arrivalText,
    required this.leaveText,
    this.hasBlockingIssue = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final spotNames = group.uniqueSpotShortNames;
    final durText = formatDurationMinutes(group.totalDurationMinutes);
    final timeSpan = (arrivalText.isNotEmpty && leaveText.isNotEmpty)
        ? '$arrivalText–$leaveText'
        : arrivalText;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.fromLTRB(0, 0, 12, 0),
        padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
        decoration: BoxDecoration(
          color: PreviewColors.cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: hasBlockingIssue ? PreviewColors.conflictBorder : PreviewColors.line,
            width: hasBlockingIssue ? 1.5 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ① 图标 + 区域名称 + 含 N 处
            Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [OctopusColors.primary, Color(0xFF4F8DF7)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Icon(Icons.attractions_rounded, size: 16, color: Colors.white),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    group.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PreviewText.cardName.copyWith(fontSize: 16.5),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: OctopusColors.primarySoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '含 ${spotNames.length} 处',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: OctopusColors.primaryInk,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            // ② 总时长与时段
            Text(
              timeSpan.isNotEmpty ? '区域游玩 $durText · $timeSpan' : '区域游玩 $durText',
              style: const TextStyle(
                fontSize: 13.5,
                color: PreviewColors.sub,
              ),
            ),
            const SizedBox(height: 9),
            // ③ 内部亮点摘要 + 二级页入口
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFF6F7FB),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      spotNames.take(3).join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: CraftPalette.inkSub,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    '区域游玩方案',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: OctopusColors.primaryInk,
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, size: 17, color: OctopusColors.primaryInk),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
