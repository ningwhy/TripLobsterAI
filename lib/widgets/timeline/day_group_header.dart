import 'package:flutter/material.dart';

import '../../models/day_weather.dart';
import '../../models/trip_models.dart';
import '../../theme/octopus_theme.dart';
import '../../theme/preview_theme.dart';
import 'weather_badge.dart';

/// 分组头（锚点目标，key 挂在这一层）
///
/// 内容：`yyyy-MM-dd 星期X` + 地点数 + 路线摘要（`上一城→当日城 · 130km`，US-1；
/// 同城日/无跨城段隐藏）+ 可选「松紧」弹簧按钮 + 右侧天气徽章位。
class DayGroupHeader extends StatelessWidget {
  final TripDay day;
  final DayWeather? weather;
  final bool weatherLoading;
  final VoidCallback? onTuneSpring;
  final VoidCallback? onAddSpot;

  const DayGroupHeader({
    super.key,
    required this.day,
    this.weather,
    this.weatherLoading = false,
    this.onTuneSpring,
    this.onAddSpot,
  });

  static const _weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  @override
  Widget build(BuildContext context) {
    final d = day.date;
    final dateText = '${d.month}月${d.day}日';
    final nonMirrorCount = day.locations.where((l) => !l.isBoundaryMirror).length;
    final effectiveCount = nonMirrorCount > 0 ? nonMirrorCount : day.locations.length;

    return Container(
      color: PreviewColors.dateBarBg,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Text(
            '$dateText ${_weekdays[d.weekday - 1]}',
            style: PreviewText.groupHeader,
          ),
          if (effectiveCount > 0) ...[
            const SizedBox(width: 8),
            Text(
              '· $effectiveCount站',
              style: PreviewText.groupMeta,
            ),
          ],
          if (onTuneSpring != null && effectiveCount > 0) ...[
            const SizedBox(width: 8),
            GestureDetector(
              onTap: onTuneSpring,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: OctopusColors.primarySoft,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.tune_rounded, size: 13, color: OctopusColors.primaryInk),
                    SizedBox(width: 3),
                    Text(
                      '松紧',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: OctopusColors.primaryInk,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (onAddSpot != null) ...[
            const SizedBox(width: 6),
            GestureDetector(
              key: ValueKey('day_add_spot_${day.dayNumber}'),
              onTap: onAddSpot,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF9F2),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.add_rounded, size: 14, color: Color(0xFF1B8F5E)),
                    SizedBox(width: 1),
                    Text(
                      '加点',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1B8F5E),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const Spacer(),
          WeatherBadge(weather: weather, loading: weatherLoading),
        ],
      ),
    );
  }
}
