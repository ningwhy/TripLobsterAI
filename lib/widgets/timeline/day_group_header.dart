import 'package:flutter/material.dart';

import '../../models/day_weather.dart';
import '../../models/trip_models.dart';
import '../../theme/preview_theme.dart';
import 'weather_badge.dart';

/// 分组头（锚点目标，key 挂在这一层）
///
/// 内容：`yyyy-MM-dd 星期X` + 地点数 + 路线摘要（`上一城→当日城 · 130km`，US-1；
/// 同城日/无跨城段隐藏）+ 右侧天气徽章位。
class DayGroupHeader extends StatelessWidget {
  final TripDay day;
  final DayWeather? weather;
  final bool weatherLoading;

  const DayGroupHeader({
    super.key,
    required this.day,
    this.weather,
    this.weatherLoading = false,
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
          const Spacer(),
          WeatherBadge(weather: weather, loading: weatherLoading),
        ],
      ),
    );
  }
}
