import 'package:flutter/material.dart';

import '../../models/trip_models.dart';
import '../../theme/octopus_theme.dart';
import '../../theme/preview_theme.dart';
import '../../utils/element_timeline_engine.dart';

/// 时间轴上的「线」组件：独立展示从上一站到达当前站的交通段（[Transport]）。
///
/// 视觉分层：
/// - [TransportScope.intercity]（跨城大交通）：醒目圆角卡片（航班/高铁号、起降时刻、在途时长、锁定/估算态、可点击编辑班次）
/// - [TransportScope.intraCity]（同城转场）：轻巧沿轴胶囊（交通工具 + 耗时 + 里程，可点击切换方式）
class TransportConnector extends StatelessWidget {
  final Transport transport;
  final VoidCallback? onTap;
  final TimelineElementView? dualTrackView;
  final bool isLiveMode;
  final bool isMemoryMode;
  final VoidCallback? onOpenPhotos;
  final VoidCallback? onRecordActual;

  const TransportConnector({
    super.key,
    required this.transport,
    this.onTap,
    this.dualTrackView,
    this.isLiveMode = false,
    this.isMemoryMode = false,
    this.onOpenPhotos,
    this.onRecordActual,
  });

  @override
  Widget build(BuildContext context) {
    final isIntercity = transport.isIntercity;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // 左侧时间列留白（56）+ 轴线圆点列（24）= 80，与 TimelineRow 严格对齐
        const SizedBox(width: 56),
        SizedBox(
          width: 24,
          child: Center(
            child: Container(
              width: isIntercity ? 8 : 6,
              height: isIntercity ? 8 : 6,
              decoration: BoxDecoration(
                color: isIntercity ? OctopusColors.cardRed : OctopusColors.primary.withValues(alpha: 0.45),
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 2, 12, 8),
            child: isIntercity ? _buildIntercityBar() : _buildIntraCityPill(),
          ),
        ),
      ],
    );
  }

  Widget _buildIntercityBar() {
    final t = transport;
    final hasNo = t.flightNumber != null && t.flightNumber!.trim().isNotEmpty;
    final title = hasNo ? '${t.displayName} ${t.flightNumber!.trim()}' : '${t.displayName} · 建议班次';
    final timeRange = (t.departureTime != null &&
            t.departureTime!.isNotEmpty &&
            t.arrivalTime != null &&
            t.arrivalTime!.isNotEmpty)
        ? '${t.departureTime} → ${t.arrivalTime}'
        : null;
    final durText = (t.durationMinutes != null && t.durationMinutes! > 0) ? _fmtDur(t.durationMinutes!) : null;
    final locked = t.isScheduled || hasNo;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: locked ? const Color(0xFFEEF0FF) : const Color(0xFFFFF3F5),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: locked ? const Color(0xFFD0CAFC) : const Color(0xFFFFCCD4),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: locked ? OctopusColors.primaryInk : const Color(0xFFC93A4E),
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: locked ? OctopusColors.primary : OctopusColors.cardRed,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          locked ? '已定' : '待定',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                  if (timeRange != null || durText != null) ...[
                    const SizedBox(height: 5),
                    Text(
                      [
                        if (timeRange != null) timeRange,
                        if (durText != null) durText,
                      ].join(' · '),
                      style: TextStyle(
                        fontSize: 14,
                        color: locked ? OctopusColors.ink : const Color(0xFF8C2A3A),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                  ..._buildLineExtras(),
                ],
              ),
            ),
            if (onTap != null)
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: locked ? OctopusColors.primaryInk : const Color(0xFFC93A4E),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildIntraCityPill() {
    final t = transport;
    final parts = <String>[t.displayName];
    if (t.durationMinutes != null && t.durationMinutes! > 0) {
      parts.add(_fmtDur(t.durationMinutes!));
    }
    if (t.transitCost != null &&
        t.transitCost! > 0 &&
        (t.type == TransportType.subway || t.type == TransportType.transit)) {
      parts.add('¥${t.transitCost!.round()}');
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1.0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: OctopusColors.cardLine),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        parts.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: OctopusColors.ink,
                        ),
                      ),
                      if (onTap != null) ...[
                        const SizedBox(width: 4),
                        const Icon(Icons.chevron_right_rounded, size: 16, color: PreviewColors.dim),
                      ],
                    ],
                  ),
                  ..._buildLineExtras(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildLineExtras() {
    final t = transport;
    final items = <Widget>[];
    final v = dualTrackView;
    if (v != null && (isLiveMode || isMemoryMode)) {
      final aDep = ElementTimelineEngine.formatDisplay(v.actualArrive);
      final aArr = ElementTimelineEngine.formatDisplay(v.actualLeave);
      final effDep = ElementTimelineEngine.formatDisplay(v.effectiveArrive);
      final delay = v.delayMinutes ?? 0;
      String? label;
      Color bg = const Color(0xFFF3F4F8);
      Color fg = PreviewColors.sub;
      if (v.hasActual) {
        final span = (aDep.isNotEmpty && aArr.isNotEmpty)
            ? '$aDep→$aArr'
            : (aDep.isNotEmpty ? '出发$aDep' : '到达$aArr');
        final dur = v.actualStay != null ? ' 耗时${_fmtDur(v.actualStay!)}' : '';
        final src = ActualTimeSource.labelOf(v.actualSource);
        label = '真实 $span$dur${src.isNotEmpty ? ' | $src' : ''}';
        bg = const Color(0xFFEAF9F2);
        fg = const Color(0xFF1B8F5E);
      } else if (delay > 3 && effDep.isNotEmpty) {
        label = '预计顺延至 $effDep 出发 (晚$delay分)';
        bg = const Color(0xFFFFF3E0);
        fg = const Color(0xFFB26A00);
      }
      if (label != null) {
        items.add(const SizedBox(height: 3));
        items.add(
          DecoratedBox(
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: fg),
              ),
            ),
          ),
        );
      }
    }

    if (t.photoIds.isNotEmpty || (isLiveMode && onRecordActual != null)) {
      items.add(const SizedBox(height: 4));
      items.add(
        Wrap(
          spacing: 6,
          runSpacing: 3,
          children: [
            if (t.photoIds.isNotEmpty)
              GestureDetector(
                onTap: onOpenPhotos,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF0FF),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Text(
                      '📷 ${t.photoIds.length}张沿途照片',
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: Color(0xFF5B58D6)),
                    ),
                  ),
                ),
              ),
            if (isLiveMode && onRecordActual != null)
              GestureDetector(
                onTap: onRecordActual,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3F0FF),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Text(
                      '记在途真实时刻',
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: Color(0xFF5B58D6)),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }
    return items;
  }

  static String _fmtDur(int min) {
    final h = min ~/ 60;
    final m = min % 60;
    if (h == 0) return '$m分钟';
    return m == 0 ? '$h小时' : '$h小时$m分';
  }
}
