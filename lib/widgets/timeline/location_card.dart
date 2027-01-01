import 'package:flutter/material.dart';

import '../../models/price_quote.dart';
import '../../models/trip_models.dart';
import '../../theme/preview_theme.dart';
import '../../utils/cost_aggregator.dart';
import '../../utils/element_timeline_engine.dart';
import '../../utils/itinerary_checker.dart';
import '../../utils/ota_deeplink.dart';
import 'issue_note.dart';
import 'price_badge.dart';

/// 地点卡（四层信息）
///
/// ① 图标 26px 圆底 + 名称 14sp/600 单行省略 + chip / 「修改」
/// ② meta 11.5sp（停留·营业时间·⚠️ 冲突）
/// ③ 价格徽章（**仅当 `showPrice == true` 才渲染** —— 酒店/景点无数据源 → 不渲染）
/// ④ 操作区（OTA 深链 · 换一家 · 调整停留 · 移除）
///
/// 【PRD §5.7 chip 规则】餐饮人均价 / 交通里程 / `estimated==true` → 灰 chip「估算」
/// 【M6b】**不显示过路费**（属估算，客户端不实现）
/// 【PRD §8】营业时间冲突 → **卡片描边红框**；价格红态本轮不实现（【裁 P-3】）。
/// 【PR-08】酒店 / 景点无参考价 → **深链即价格功能的主要交付形态**（`🏨 去携程看价格 ↗`）。
class LocationCard extends StatelessWidget {
  final Location location;

  /// 到达/离开时刻文本（服务端 arrivalTime 优先，空则页面推算后传入）
  final String? arrivalText;
  final String? leaveText;

  /// 运行时价格缓存
  final PriceQuote? quote;

  /// 该地点是否属于**当前数据源支持**的类型（由页面传 `PriceSource.supports(loc)`）
  ///
  /// false → 不渲染徽章（酒店 / 景点本轮无数据源，渲染出来必然是"暂无参考价"，是噪音）。
  final bool showPrice;

  /// 该地点的**唯一**主问题（T04：由 `checkItineraryDay` 产出、页面传入）。
  ///
  /// null = 本设计列出的规则对该地点没有产出问题。
  ///
  /// ⛔ **不要**把它理解成"校验通过"：没有提示只表示列出的规则没触发，
  ///    不代表现实行程没问题 —— 所以页面**不渲染**「已校验通过」。
  ///
  /// ⛔ 中性级（CH-09）**不会**出现在这里：它是日级声明，不上卡片。
  final ItineraryIssue? issue;

  final VoidCallback onTap;
  final VoidCallback onOta;
  final VoidCallback onEditStay;
  final VoidCallback onRemove;
  final VoidCallback? onSwitchHotel;

  /// 手动补录实付金额（评审 2026-10-10 建议）
  ///
  /// null → 卡片不显示补录入口（例如只读场景）。
  /// ⛔ 与 `showPrice` **互不相关**：`showPrice` 管的是"数据源能否给参考价"，
  /// 补录管的是"用户愿不愿意填自己付的钱"。酒店 `showPrice==false` 恰恰
  /// **最需要**补录入口 —— 不要把两者绑在一起。
  final VoidCallback? onManualCost;

  /// 编辑/查看该站点的吃喝玩乐经验笔记（可选，不影响既有测试）
  final VoidCallback? onEditExperience;

  /// 点击该站点的照片角标查看关联照片（可选）
  final VoidCallback? onOpenPhotos;

  /// 出行人数（用于班次票价 `¥553×2`）。
  ///
  /// 由页面用 `PriceSource.peopleCount(trip)` 传入 —— widget **不自己算人数**，
  /// 避免"乘数语义"散落到多处（PR-10：乘数只允许有一个出口）。
  final int peopleCount;

  /// 双轨三时刻视图（可选；用于「出行 / 回忆」态展示预计 vs 真实/动态顺延时刻）
  final TimelineElementView? dualTrackView;

  /// 是否处于「出行态」（展示手动打卡辅助胶囊与动态顺延时刻）
  final bool isLiveMode;

  /// 是否处于「回忆态」（展示真实来源与偏差复盘标签）
  final bool isMemoryMode;

  /// 手动记录/微调真实到达时刻（无定位权限时的辅助通道）
  final VoidCallback? onRecordArrival;

  /// 手动记录/微调真实离开时刻（无定位权限时的辅助通道）
  final VoidCallback? onRecordLeave;

  /// 极简大字模式（预览页开启，减少冗余副行与操作链；默认 false 保持既有单测 100% 兼容）
  final bool concise;

  /// 是否显示长按拖拽排序手柄提示（仅在 concise 模式且站点可拖拽时开启）
  final bool showDragHandle;

  const LocationCard({
    super.key,
    required this.location,
    this.arrivalText,
    this.leaveText,
    this.quote,
    this.showPrice = true,
    this.issue,
    required this.onTap,
    required this.onOta,
    required this.onEditStay,
    required this.onRemove,
    this.onSwitchHotel,
    this.onManualCost,
    this.onEditExperience,
    this.onOpenPhotos,
    this.peopleCount = 1,
    this.dualTrackView,
    this.isLiveMode = false,
    this.isMemoryMode = false,
    this.onRecordArrival,
    this.onRecordLeave,
    this.concise = false,
    this.showDragHandle = false,
  });

  @override
  Widget build(BuildContext context) {
    final loc = location;
    final chip = chipText(loc);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.fromLTRB(0, 0, 12, 0),
        padding: EdgeInsets.fromLTRB(14, concise ? 13 : 10, 14, concise ? 12 : 8),
        decoration: BoxDecoration(
          color: PreviewColors.cardBg,
          borderRadius: BorderRadius.circular(concise ? 16 : 12),
          // 只有**阻塞**描红边：提醒级不描边（否则三级提示视觉上糊成一片，
          // 用户分不清哪个必须改）。红框语义专属于"排不下/赶不上"。
          border: issue?.severity == IssueSeverity.blocking
              ? Border.all(color: PreviewColors.conflictBorder, width: 1.5)
              : Border.all(color: PreviewColors.line, width: 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ① 图标 + 名称 + chip
            Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: _iconBg(loc),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(_icon(loc), size: 15, color: Colors.white),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    loc.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PreviewText.cardName,
                  ),
                ),
                if (loc.isDayStartAnchor) ...[
                  const SizedBox(width: 6),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0xFFEAF9F2),
                      borderRadius: BorderRadius.all(Radius.circular(6)),
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      child: Text(
                        '出发',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF1B8F5E),
                        ),
                      ),
                    ),
                  ),
                ] else if (loc.isTripEndAnchor) ...[
                  const SizedBox(width: 6),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0xFFEAF9F2),
                      borderRadius: BorderRadius.all(Radius.circular(6)),
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      child: Text(
                        '终点',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF1B8F5E),
                        ),
                      ),
                    ),
                  ),
                ] else if (loc.boundaryRole == 'nightStay') ...[
                  const SizedBox(width: 6),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0xFFEEF0FF),
                      borderRadius: BorderRadius.all(Radius.circular(6)),
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      child: Text(
                        '当晚',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF5B58D6),
                        ),
                      ),
                    ),
                  ),
                ] else if (!concise && loc.isAutoAdded) ...[
                  const SizedBox(width: 6),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0xFFEEF0FF),
                      borderRadius: BorderRadius.all(Radius.circular(5)),
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                      child: Text(
                        '系统枢纽',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF5B58D6),
                        ),
                      ),
                    ),
                  ),
                ],
                if (chip != null) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: PreviewColors.pageBg,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(chip, style: PreviewText.chip),
                  ),
                ],
                if (loc.fixed) ...[
                  const SizedBox(width: 4),
                  if (concise)
                    const Icon(Icons.push_pin_rounded, size: 14, color: PreviewColors.green2)
                  else
                    const Text('📌', style: TextStyle(fontSize: 10)),
                ],
                if (concise) ...[
                  if (showDragHandle) ...[
                    const SizedBox(width: 2),
                    const Icon(Icons.drag_indicator_rounded, size: 16, color: PreviewColors.dim),
                  ],
                  const SizedBox(width: 1),
                  const Icon(Icons.chevron_right_rounded, size: 18, color: PreviewColors.dim),
                ],
              ],
            ),
            // ② meta（concise 模式只展示 1 行最关键事实：停留时长 · 营业时间，不重复上方交通线）
            if (!concise || _conciseMetaText(loc).isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                concise ? _conciseMetaText(loc) : _metaText(loc, peopleCount: peopleCount),
                maxLines: concise ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                style: PreviewText.cardMeta,
              ),
            ],
            // ②-track 双轨三时刻展示（仅在「出行态 / 回忆态」渲染，规划态保持清爽纯预计视图）
            if (dualTrackView != null && (isLiveMode || isMemoryMode)) ...[
              const SizedBox(height: 5),
              _buildDualTrackStrip(dualTrackView!),
            ],
            // ②-bis 可执行性提示：**同地点最多一条**
            //
            // 去重由 `itinerary_checker.dart` 完成（severity 优先、同级按固定 code 优先级），
            // 这里**不做第二次判断** —— widget 不持有业务判据（设计 §1.5）。
            if (issue != null) ...[
              const SizedBox(height: 6),
              IssueNote(severity: issue!.severity, text: issue!.message),
              // 证据副行：**不是第二条问题**，是让用户核对结论来源的原文切片。
              // ⛔ 只显示服务端给的命中子句，**绝不**把结构化值反拼成"原文"
              //    （反拼出来的东西看起来像原文，实际是我们造的）。
              if (issue!.sourceRaw != null && issue!.sourceRaw!.trim().isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  '${PreviewStrings.openHoursSourcePrefix}${issue!.sourceRaw}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    height: 1.3,
                    color: PreviewColors.dim,
                  ),
                ),
              ],
            ],
            // ③ 价格区（手填 与 参考价 **互斥**，不同时显示）
            if (loc.manualCost != null) ...[
              const SizedBox(height: 6),
              _manualChip(loc.manualCost!),
            ] else if (showPrice) ...[
              const SizedBox(height: 6),
              PriceBadge(quote: quote),
            ],
            // ③-bis 票务凭证 / 经验贴士 / 关联照片标签（无数据时零渲染，且不使用 BoxDecoration.border 以免干扰外框检测）
            if (_hasVoucherOrPhotos(loc)) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  if (loc.bookingStatus == 'booked' ||
                      (loc.voucherCode != null && loc.voucherCode!.trim().isNotEmpty))
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xFFE8F8F0),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        child: Text(
                          loc.voucherCode != null && loc.voucherCode!.trim().isNotEmpty
                              ? '🎫 已备齐 · ${loc.voucherCode}'
                              : '🎫 已备齐',
                          style: TextStyle(
                            fontSize: concise ? 12 : 10.5,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF0D9B84),
                          ),
                        ),
                      ),
                    ),
                  if (loc.photoIds.isNotEmpty)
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
                            '📷 ${loc.photoIds.length}张照片',
                            style: TextStyle(
                              fontSize: concise ? 12 : 10.5,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF5B58D6),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
            if (loc.experienceNote != null && loc.experienceNote!.trim().isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                '💡 ${loc.experienceNote!.trim()}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: concise ? 12.5 : 11,
                  height: 1.35,
                  color: const Color(0xFF5B58D6),
                ),
              ),
            ],
            // ④ 操作区（concise 模式下仅保留核心按钮，其余收进点击卡片的底部抽屉，彻底告别满屏小字）
            if (concise) ...[
              if ((isLiveMode && (onRecordArrival != null || onRecordLeave != null)) ||
                  (!loc.isBoundaryMirror && onSwitchHotel != null)) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  children: [
                    if (isLiveMode && onRecordArrival != null)
                      _pillAction(
                        loc.actualArrivalTime == null ? (loc.isBoundaryMirror ? '记出发' : '记到达') : '改到达',
                        onRecordArrival!,
                        bg: const Color(0xFFEEF0FF),
                        fg: const Color(0xFF5B58D6),
                      ),
                    if (isLiveMode && !loc.isBoundaryMirror && onRecordLeave != null)
                      _pillAction(
                        loc.actualLeaveTime == null ? '记离开' : '改离开',
                        onRecordLeave!,
                        bg: const Color(0xFFEAF9F2),
                        fg: const Color(0xFF1B8F5E),
                      ),
                    if (!loc.isBoundaryMirror && onSwitchHotel != null)
                      _pillAction(
                        '换一家',
                        onSwitchHotel!,
                        bg: const Color(0xFFF3F4F8),
                        fg: PreviewColors.ink,
                      ),
                  ],
                ),
              ],
            ] else ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: loc.isBoundaryMirror
                    ? [
                        _action(OtaDeepLink.buttonText(OtaDeepLink.purposeOf(loc)), onOta),
                        if (isLiveMode && onRecordArrival != null)
                          _action(loc.actualArrivalTime == null ? '记录出发' : '改出发时间', onRecordArrival!, color: const Color(0xFF5B58D6)),
                      ]
                    : [
                        if (isLiveMode && onRecordArrival != null)
                          _action(loc.actualArrivalTime == null ? '📍 记到达' : '改到达', onRecordArrival!, color: const Color(0xFF5B58D6)),
                        if (isLiveMode && onRecordLeave != null)
                          _action(loc.actualLeaveTime == null ? '🚪 记离开' : '改离开', onRecordLeave!, color: const Color(0xFF1B8F5E)),
                        _action(OtaDeepLink.buttonText(OtaDeepLink.purposeOf(loc)), onOta),
                        _action('调整停留', onEditStay),
                        // 补录入口**不受 showPrice 限制**：酒店/景点无参考价源，
                        // 恰恰是最需要用户自己填的两类（见 `onManualCost` 注释）。
                        if (onManualCost != null)
                          _action(
                            loc.manualCost == null
                                ? PreviewStrings.manualCostAdd
                                : PreviewStrings.manualCostEdit,
                            onManualCost!,
                          ),
                        if (onSwitchHotel != null) _action('换一家', onSwitchHotel!),
                        if (onEditExperience != null) _action('经验贴士', onEditExperience!),
                        _action('移除', onRemove, color: PreviewColors.sub),
                      ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 双轨三时刻摘要条（预计 vs 真实/顺延，使用无边框 DecoratedBox 与 ` | ` 分隔，保持既有测试隔离）
  Widget _buildDualTrackStrip(TimelineElementView v) {
    final pArr = ElementTimelineEngine.formatDisplay(v.plannedArrive);
    final pLv = ElementTimelineEngine.formatDisplay(v.plannedLeave);
    final pRange = (pArr.isNotEmpty && pLv.isNotEmpty) ? '$pArr-$pLv' : pArr;

    final aArr = ElementTimelineEngine.formatDisplay(v.actualArrive);
    final aLv = ElementTimelineEngine.formatDisplay(v.actualLeave);
    final effArr = ElementTimelineEngine.formatDisplay(v.effectiveArrive);
    final delay = v.delayMinutes ?? 0;

    final hasActual = v.hasActual;
    final srcLabel = ActualTimeSource.labelOf(v.actualSource);
    String lineText;
    Color bg;
    Color fg;

    if (hasActual) {
      final actualSpan = (aArr.isNotEmpty && aLv.isNotEmpty)
          ? '$aArr-$aLv'
          : (aArr.isNotEmpty ? '到$aArr' : '离$aLv');
      final stayDiff = v.actualStay != null ? ' 停留${v.actualStay}分' : '';
      final delayText = delay > 3 ? ' (晚$delay分)' : (delay < -3 ? ' (早${-delay}分)' : ' (准点)');
      lineText = '真实 $actualSpan$stayDiff$delayText${srcLabel.isNotEmpty ? ' | $srcLabel' : ''}';
      bg = delay > 10 ? const Color(0xFFFFF3E0) : const Color(0xFFEAF9F2);
      fg = delay > 10 ? const Color(0xFFB26A00) : const Color(0xFF1B8F5E);
    } else if (delay > 3 && effArr.isNotEmpty) {
      lineText = '原预计 $pRange | 动态顺延至 $effArr (晚$delay分)';
      bg = const Color(0xFFFFF3E0);
      fg = const Color(0xFFB26A00);
    } else if (delay < -3 && effArr.isNotEmpty) {
      lineText = '原预计 $pRange | 预计提前至 $effArr (早${-delay}分)';
      bg = const Color(0xFFEEF0FF);
      fg = const Color(0xFF5B58D6);
    } else {
      lineText = pRange.isNotEmpty ? '预计 $pRange | 待感知到达' : '待感知到达/离开';
      bg = const Color(0xFFF3F4F8);
      fg = PreviewColors.sub;
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
        child: Text(
          lineText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: fg),
        ),
      ),
    );
  }

  /// 手填金额标记（点击可改）
  ///
  /// 用灰底而非绿底：绿底在 `price_badge.dart` 里已约定表示"数据源给的参考价"，
  /// 手填是**另一类来源**（来源透明第三层要求两者可辨），复用绿色会抹掉这个区分。
  Widget _manualChip(int amount) {
    return GestureDetector(
      onTap: onManualCost,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: PreviewColors.priceGrayBg,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: PreviewColors.priceGrayBorder, width: 1),
        ),
        child: Text(
          PreviewStrings.manualCostText('¥${CostAggregator.fmtAmount(amount)}'),
          style: PreviewText.badgeGray,
        ),
      ),
    );
  }

  Widget _pillAction(String text, VoidCallback onTap, {required Color bg, required Color fg}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 38),
        child: Align(
          alignment: Alignment.center,
          widthFactor: 1.0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              child: Text(
                text,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: fg),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// concise 模式单行核心副行（按站点类型使用准确动词，零重复、零废话）
  static String _conciseMetaText(Location loc) {
    final bits = <String>[];
    final stay = loc.stayMinutes;
    final note = loc.stayNote?.trim() ?? '';
    if (loc.type == LocationType.hotel && !loc.isBoundaryMirror) {
      bits.add(note.isNotEmpty ? '住 · $note' : '住一晚');
    } else if (stay != null && stay > 0 && !loc.isBoundaryMirror) {
      final verb = switch (loc.type) {
        LocationType.restaurant => '用餐',
        LocationType.transport => '候乘',
        LocationType.shopping => '逛',
        _ => '玩',
      };
      bits.add('$verb ${_dur(stay)}');
      if (note.isNotEmpty) bits.add(note);
    } else if (note.isNotEmpty) {
      bits.add(note);
    }
    if (loc.openTime != null && loc.closeTime != null) {
      bits.add('${loc.openTime}–${loc.closeTime}');
    }
    return bits.join(' · ');
  }

  Widget _action(String text, VoidCallback onTap, {Color? color}) {
    return GestureDetector(
      onTap: onTap,
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: color ?? PreviewColors.teal,
        ),
      ),
    );
  }

  // ---------------- 文案 ----------------

  /// chip 文案（PRD §5.7）
  ///
  /// 【FX-06a】酒店 / 景点 `biz_ext.cost` 探针实测 **0/20 全空** → chip 恒为 null，
  /// 不留任何占位（占位等于编造）。价格功能在这两类上走**深链**（PR-08），不走 chip。
  static String? chipText(Location loc) {
    final t = loc.transport;
    if (t != null && t.estimated == true) return '估算';
    switch (loc.type) {
      case LocationType.restaurant:
        // 餐饮：人均价（探针实测 18/20 有值），**随行程 payload 离线下发，0 次价格请求**。
        // SR-02：`planner.js` `normalizePoi()` 把 `biz_ext.cost` 归一（空数组 → null）、
        // `toLocation()` 透传，故这里通常能取到值；取不到则**不留占位**（占位等于编造）。
        //
        // ⚠️ 不要再把本类型当成"需联网取价"：`requestKindFor()` 恒 null，刷新按钮对它无效。
        //
        // 逗号处理必须与服务端 `costText()` 同口径：中英文逗号都要清掉。
        // 只清英文逗号的话，高德偶发的中文逗号会静默解析失败 → 明明有价却显示"无价"。
        final c = loc.cost;
        if (c == null || c.isEmpty) return null;
        final n = num.tryParse(c.replaceAll(',', '').replaceAll('，', ''));
        if (n == null) return null;
        return '${PreviewStrings.mealPerPersonSuffix} ¥${n.round()}';
      case LocationType.hotel:
        return null; // 酒店无价格源（探针 0/20）→ 不显示 chip，走 OTA 深链
      case LocationType.attraction:
        return null; // 门票无价格源（探针 0/20）→ 不显示 chip，走 OTA 深链
      case LocationType.transport:
        if (t == null) return null;
        if (t.distance != null && t.distance! > 0) {
          return '${(t.distance! / 1000).toStringAsFixed(0)}km';
        }
        return null;
      default:
        return null;
    }
  }

  /// meta 文案（地点 / 停留 / 营业时间 / ⚠️ 冲突 / 连住 / 班次票价）
  ///
  /// 【TL-10 回归 + US-1】首段补地址/城市：服务端 `normalizePoi` 已返回 `address`/`city`，
  /// 但此前**客户端零引用**（grep `\.address` 在 timeline 层 0 命中）。
  /// 多城走廊里"北京站/天津站"这类同名地点很常见，只显示名称无法区分是哪个城的。
  static String _metaText(Location loc, {int peopleCount = 1}) {
    final bits = <String>[];
    // 首段：城市 + 地址（同名地点的区分依据）。两者都空则跳过，不留空占位。
    final place = _placeText(loc);
    if (place.isNotEmpty) bits.add(place);
    if (arrivalTimeOf(loc) != null) bits.add(arrivalTimeOf(loc)!);
    final stay = loc.stayMinutes;
    if (stay != null && stay > 0) bits.add('停留${_dur(stay)}');
    // 营业时间是**目标日期**的解析结论（服务端 `parseOpenTime(poi,date)`）：
    // 只有服务端唯一命中某一时段时才会有值；多时段 / 解析失败 → 全 null，
    // 此时**不显示任何营业片段**（显示 "营业 null-null" 或部分信息都是误导）。
    if (loc.openTime != null && loc.closeTime != null) {
      bits.add('营业 ${loc.openTime}-${loc.closeTime}');
    }
    // 停止入场是**独立事实**，不是"营业时间"的一部分，单独成段更可核对
    if (loc.lastEntryTime != null && loc.lastEntryTime!.isNotEmpty) {
      bits.add('停止入场 ${loc.lastEntryTime}');
    }
    if (loc.stayNote != null && loc.stayNote!.isNotEmpty) bits.add(loc.stayNote!);
    final t = loc.transport;
    if (t != null) {
      // 【TL-10 回归】旧版有独立「交通行」展示车次/航班、起止时刻、时长、里程；
      // 新版卡片无独立交通行，这些信息若不进 meta 就整条丢失，故在此补齐。
      final label = (t.flightNumber != null && t.flightNumber!.isNotEmpty)
          ? t.flightNumber!
          : t.displayName;
      if (label.isNotEmpty) bits.add(label);
      final dep = t.departureTime;
      final arr = t.arrivalTime;
      if (dep != null && arr != null && dep.isNotEmpty && arr.isNotEmpty) {
        bits.add('$dep → $arr');
      }
      if (t.durationMinutes != null && t.durationMinutes! > 0) {
        bits.add(_dur(t.durationMinutes!));
      }
      // 【新增】班次票价：`¥553×2`。
      //
      // ⛔ `price == null` **不显示任何片段** —— 服务端估算分支恒 null
      // （`planner.js:475` / `multiCity.js:569,735`），此时写"暂无票价"是噪音，
      // 写 `¥0` 是撒谎。诚实缺失即留空。
      //
      // ⚠️ 只乘人数、**不乘 rooms**（与 `PriceSource.peopleCount` 同口径，PR-10 硬约束：
      // "人均"与"每间夜"是两套语义，房间数不得进入计价路径）。
      final fare = _fareText(t.price, n: peopleCount);
      if (fare.isNotEmpty) bits.add(fare);
      if (t.isScheduled) bits.add('班次固定');
      if (t.isEstimate) bits.add('时长为估算占位，班次以 12306/航司为准');
    }
    return bits.join(' · ');
  }

  /// 班次票价文案：`¥553×2`（[n] 为人数）。
  ///
  /// 单人（[n] <= 1）时省略 `×n` —— `¥553×1` 是噪音。
  /// ⛔ [price] 为 null / 非正数 → 返回空串（**不估算、不兜底、不显示 ¥0**）。
  static String _fareText(num? price, {int n = 1}) {
    if (price == null || !price.isFinite || price <= 0) return '';
    // 服务端给的是元（可能带小数），按元展示不换算单位
    final s = price == price.roundToDouble()
        ? price.round().toString()
        : price.toStringAsFixed(1);
    return n > 1 ? '¥$s×$n' : '¥$s';
  }

  /// 地点首段：城市 + 地址。
  ///
  /// 地址过长时截断（meta 只有 2 行，多城走廊的长地址会把班次信息挤出视野）。
  static String _placeText(Location loc) {
    // ⛔ `address` 是**非空** `String`（`Location.fromJson` 已做 `?? ''` 兜底），
    //    这里**不得**再写 `?? ''` —— 那不是防御，是死代码，会掩盖"该兜底的地方没兜底"。
    final city = (loc.city ?? '').trim();
    final addr = loc.address.trim();
    if (city.isEmpty && addr.isEmpty) return '';
    // 地址已含城市名时不重复"北京 · 北京市…"
    final addrHasCity = city.isNotEmpty && addr.contains(city);
    if (city.isEmpty) return _trunc(addr);
    if (addr.isEmpty || addrHasCity) return city;
    return '$city · ${_trunc(addr)}';
  }

  static String _trunc(String s, [int max = 12]) =>
      s.length <= max ? s : '${s.substring(0, max)}…';

  /// 优先用服务端时刻表
  static String? arrivalTimeOf(Location loc) =>
      (loc.arrivalTime != null && loc.arrivalTime!.isNotEmpty) ? loc.arrivalTime : null;

  static String _dur(int min) {
    final h = min ~/ 60;
    final m = min % 60;
    if (h == 0) return '$m分钟';
    return m == 0 ? '$h小时' : '$h小时$m分';
  }

  static bool _hasVoucherOrPhotos(Location loc) =>
      loc.bookingStatus == 'booked' ||
      (loc.voucherCode != null && loc.voucherCode!.trim().isNotEmpty) ||
      loc.photoIds.isNotEmpty;

  static Color _iconBg(Location loc) {
    if (loc.type == LocationType.transport) {
      switch (loc.hubKind) {
        case 'airport':
          return const Color(0xFFFF6B7C);
        case 'station':
          return PreviewColors.teal;
        case 'port':
          return const Color(0xFF3B6AF6);
        case 'rental':
          return PreviewColors.orange;
        default:
          return const Color(0xFF8FA3AD);
      }
    }
    switch (loc.type) {
      case LocationType.hotel:
        return PreviewColors.green;
      case LocationType.restaurant:
        return PreviewColors.orange;
      case LocationType.attraction:
        return PreviewColors.blue;
      case LocationType.shopping:
        return const Color(0xFFFF6B7C);
      case LocationType.home:
        return PreviewColors.green;
      default:
        return PreviewColors.chipGray;
    }
  }

  static IconData _icon(Location loc) {
    if (loc.isDayStartAnchor && loc.type == LocationType.hotel) {
      return Icons.wb_sunny_rounded;
    }
    if (loc.type == LocationType.transport) {
      switch (loc.hubKind) {
        case 'airport':
          return Icons.flight_rounded;
        case 'station':
          return Icons.train_rounded;
        case 'port':
          return Icons.directions_boat_rounded;
        case 'rental':
          return Icons.car_rental_rounded;
        default:
          return Icons.directions_bus_rounded;
      }
    }
    switch (loc.type) {
      case LocationType.hotel:
        return Icons.hotel_rounded;
      case LocationType.restaurant:
        return Icons.restaurant_rounded;
      case LocationType.attraction:
        return Icons.attractions_rounded;
      case LocationType.shopping:
        return Icons.shopping_bag_rounded;
      case LocationType.home:
        return Icons.home_rounded;
      default:
        return Icons.place_rounded;
    }
  }
}
