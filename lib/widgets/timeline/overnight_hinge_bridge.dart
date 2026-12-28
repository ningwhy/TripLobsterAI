import 'package:flutter/material.dart';

import '../../theme/octopus_theme.dart';

/// 跨天住宿铰链桥：连接第 d 天末尾的 nightStay 酒店与第 d+1 天开头的 dayStart 酒店镜像
class OvernightHingeBridge extends StatelessWidget {
  final int fromDayNumber;
  final int toDayNumber;
  final String hotelName;
  final String? nextStartTime;

  const OvernightHingeBridge({
    super.key,
    required this.fromDayNumber,
    required this.toDayNumber,
    required this.hotelName,
    this.nextStartTime,
  });

  @override
  Widget build(BuildContext context) {
    final wakeText = (nextStartTime != null && nextStartTime!.isNotEmpty)
        ? ' · 次晨 $nextStartTime'
        : '';

    return Container(
      margin: const EdgeInsets.fromLTRB(14, 2, 14, 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFEEF0FF),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          const Icon(Icons.nightlight_round, size: 17, color: OctopusColors.primaryInk),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '宿 $hotelName$wakeText',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13.5,
                color: OctopusColors.primaryInk,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
