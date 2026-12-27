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
        ? '次晨 $nextStartTime 从此酒店出发'
        : '次日从同一酒店继续出发';

    return Container(
      margin: const EdgeInsets.fromLTRB(20, 2, 12, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFEEF0FF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFD5D2FC)),
      ),
      child: Row(
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: OctopusColors.primary,
              borderRadius: BorderRadius.circular(7),
            ),
            child: const Icon(Icons.nightlight_round, size: 13, color: Colors.white),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'D$fromDayNumber → D$toDayNumber 跨天住宿分界',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: OctopusColors.primaryInk,
                  ),
                ),
                const SizedBox(height: 1.5),
                Text(
                  '入住「$hotelName」 · $wakeText',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: OctopusColors.ink,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
