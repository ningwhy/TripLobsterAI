import 'package:flutter/material.dart';

import '../../design_craft/craft_tokens.dart';
import '../../models/trip_models.dart';
import '../../theme/octopus_theme.dart';
import '../../theme/preview_theme.dart';

/// 时间线的一行：时间列(48) + 圆点列(26) + 卡片区
///
/// 圆点中心 = 48 + 13 = **61 ≈ 60**，与参考页 `.tl::before{left:60px}` 对齐。
/// 圆点 10×10，白填充 + 2.5px 语义描边。
class TimelineRow extends StatelessWidget {
  /// 左侧时间文本（无时刻留空）
  final String? timeText;

  /// 圆点语义色
  final Color dotColor;

  /// 卡片区
  final Widget child;

  const TimelineRow({
    super.key,
    this.timeText,
    required this.dotColor,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 56,
          child: Padding(
            padding: const EdgeInsets.only(top: 13, right: 6),
            child: _AnimatedTimeStamp(timeText: timeText ?? ''),
          ),
        ),
        SizedBox(
          width: 24,
          child: Padding(
            padding: const EdgeInsets.only(top: 17),
            child: Center(
              child: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: PreviewColors.cardBg,
                  shape: BoxShape.circle,
                  border: Border.all(color: dotColor, width: 2.5),
                ),
              ),
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }

  /// 圆点语义色：景点蓝 / 出发到家绿 / 酒店橙 / 交通灰蓝
  static Color dotColorOf(Location loc, {required bool isTripStart}) {
    if (isTripStart || loc.isDayStartAnchor || loc.isTripEndAnchor || loc.type == LocationType.home) {
      return PreviewColors.green;
    }
    switch (loc.type) {
      case LocationType.hotel:
        return PreviewColors.orange;
      case LocationType.transport:
        return const Color(0xFF8FA3AD); // 灰蓝
      case LocationType.attraction:
      case LocationType.restaurant:
      case LocationType.shopping:
      case LocationType.other:
        return PreviewColors.blue;
      case LocationType.home:
        // 上面的早退已覆盖；此处补分支仅为满足枚举穷尽（analyzer 硬性要求）
        return PreviewColors.green;
    }
  }
}

/// 一整天的"天块"：用 Stack 贯通轴线（**不用**每行画一段线）
///
/// 轴线：left 60 / width 2 / top 0 / bottom 16（末项不画到卡片底部以下）。
/// 不用 IntrinsicHeight + Expanded 逐行画线 —— 那样卡片高度变化会触发整块重排。
class TimelineBlock extends StatelessWidget {
  final List<Widget> rows;

  const TimelineBlock({super.key, required this.rows});

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    return Stack(
      children: [
        const Positioned(
          left: 67,
          top: 0,
          bottom: 16,
          width: 2,
          child: ColoredBox(color: PreviewColors.line2),
        ),
        Column(children: rows),
      ],
    );
  }
}

/// 时刻变动时的滚动数字与柔和高亮脉冲（仅在值变化时运行 360ms 有限动画，绝不闲置循环）
class _AnimatedTimeStamp extends StatefulWidget {
  final String timeText;

  const _AnimatedTimeStamp({required this.timeText});

  @override
  State<_AnimatedTimeStamp> createState() => _AnimatedTimeStampState();
}

class _AnimatedTimeStampState extends State<_AnimatedTimeStamp>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
  }

  @override
  void didUpdateWidget(covariant _AnimatedTimeStamp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.timeText != widget.timeText &&
        oldWidget.timeText.isNotEmpty &&
        widget.timeText.isNotEmpty) {
      _pulseCtrl.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _pulseCtrl,
      builder: (context, child) {
        final v = _pulseCtrl.value;
        final tintAlpha = _pulseCtrl.isAnimating ? (1.0 - v) : 0.0;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          decoration: BoxDecoration(
            color: OctopusColors.primarySoft.withValues(alpha: tintAlpha),
            borderRadius: BorderRadius.circular(6),
          ),
          child: child,
        );
      },
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        // 只保留当前帧节点，确保重算完成过渡中/后均不会残留重复旧文本
        layoutBuilder: (currentChild, _) => currentChild ?? const SizedBox.shrink(),
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.28),
              end: Offset.zero,
            ).animate(anim),
            child: child,
          ),
        ),
        child: Text(
          widget.timeText,
          key: ValueKey(widget.timeText),
          textAlign: TextAlign.right,
          style: PreviewText.timeCol.copyWith(fontFeatures: CraftTypography.tabularFeatures),
        ),
      ),
    );
  }
}
