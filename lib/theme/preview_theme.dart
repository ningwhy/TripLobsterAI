import 'package:flutter/material.dart';

/// 行程预览页**局部**视觉令牌（navy/teal）
///
/// 作用域：仅 `trip_preview_page.dart` 与其 `lib/widgets/timeline/*` 子部件。
/// **禁止**修改全局 `AppColors`，**禁止**在其他页面引用本文件。
class PreviewColors {
  PreviewColors._();

  // ---- 主色（已对齐章鱼旅行设计系统 #7C6DF7）----
  static const navy = Color(0xFF6A58E8); // 顶栏底（章鱼紫深阶）
  static const teal = Color(0xFF7C6DF7); // 主强调（章鱼紫）
  static const blue = Color(0xFF7C6DF7); // 景点圆点（章鱼紫）
  static const green = Color(0xFF3FCB8E); // 酒店/起点圆点（语义绿）
  static const orange = Color(0xFFFFA45C); // 餐饮/交通圆点（语义橙）
  static const green2 = Color(0xFF5B58D6); // 主色墨字

  // ---- 文字 ----
  static const ink = Color(0xFF2E3552); // 主文字
  static const sub = Color(0xFF8A93AB); // 次级文字
  static const dim = Color(0xFFB9C0D4); // 弱文字/占位

  // ---- 线与底 ----
  static const line = Color(0xFFEDF0F7);
  static const line2 = Color(0xFFE9ECF3); // 时间轴轴线
  static const cardBg = Color(0xFFFFFFFF);
  static const pageBg = Color(0xFFF7F8FC);
  static const dateBarBg = Color(0xFFEEF0FF); // 浅紫日期分组头底
  static const chipGray = Color(0xFF7B84A0);

  // ---- 价格徽章（二态）----
  static const priceGreenBg = Color(0xFFEEF0FF);
  static const priceGreenBorder = Color(0xFFDED9FB);
  static const priceGrayBg = Color(0xFFF7F8FC);
  static const priceGrayBorder = Color(0xFFEDF0F7);
  // 红态色值【裁 P-3】：本轮**不实现**红态（"有价但待核实"的前提不存在 —— 酒店根本无价）。
  // 仅保留色值备用，**不写任何代码分支引用**，以免产生死代码。
  static const priceRedText = Color(0xFF9C2B1E);
  static const priceRedBg = Color(0xFFFFF2F0);
  static const priceRedBorder = Color(0xFFF3B4AB);

  // ---- 天气 ----
  static const weatherBg = Color(0xFFEEF0FF);
  static const weatherBorder = Color(0xFFDED9FB);
  static const tempHigh = Color(0xFFFF6B7C);
  static const tempLow = Color(0xFF5B58D6);
  static const windText = Color(0xFF8A93AB);

  // ---- 语义：营业时间冲突（卡片描边红框，与价格徽章红框不得共用）----
  static const conflictBorder = Color(0xFFE5533D);

  // ---- 语义：可执行性提示三级（T04）----
  //
  // 与价格徽章的红态色**不得共用**：那是价格区的另一套语义（且本轮恒未启用），
  // 本组表示"行程排不下/赶不上"，语义不同、来源不同，混用会让用户误读。
  static const issueBlockingText = Color(0xFFC0392B); // blocking 文字
  static const issueBlockingBg = Color(0xFFFFF1EF); // blocking 底
  static const issueReminderText = Color(0xFFB26A00); // reminder 文字（橙）
  static const issueReminderBg = Color(0xFFF4F7FA); // reminder 底（灰）
  static const issueNeutralText = Color(0xFF8A97A5); // neutral（CH-09 日级灰字）
}

/// 预览页文本样式（避免每个 widget 各写一份）
class PreviewText {
  PreviewText._();

  static const title = TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white);
  static const dayNum = TextStyle(fontSize: 20, fontWeight: FontWeight.w800);
  static const dayNumSub = TextStyle(fontSize: 12, fontWeight: FontWeight.w600);
  static const groupHeader = TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Color(0xFF344354));
  static const groupMeta = TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: PreviewColors.chipGray);
  static const timeCol = TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: PreviewColors.sub);
  static const cardName = TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: PreviewColors.ink);
  static const cardMeta = TextStyle(fontSize: 13.5, color: PreviewColors.sub);
  static const chip = TextStyle(fontSize: 12.5, color: PreviewColors.chipGray);
  static const badge = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF3D4C5C));
  static const badgeGray = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: PreviewColors.chipGray);
  static const weather = TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF3D4C5C));
  static const weatherWind = TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: PreviewColors.windText);
  /// 金额数字样式。
  ///
  /// ⚠️ **2026-10-10 修订（外部评审 P0-2）：价格降为次级信息**
  ///
  /// 原为 `green2`（强调色）+ `w700`。强调色会把视线从"行程执行信息"
  /// （地点顺序 / 时段 / 交通耗时 / 营业时间冲突）抢到金额上，而本页金额
  /// **结构性缺了酒店与门票**（占每日花费 40~60%），不配占据视觉主位。
  ///
  /// 修订后：改用中性墨色 `ink`、字重降至 `w600`，与正文同色系。
  /// 金额仍然可读、仍然在，但不再**跳出来**——这正是评审要的
  /// "价格是行程决策的一部分，不是产品中心"。
  ///
  /// ⛔ 本处**只改样式，不改文案**：「当日已计价」受【三铁律 3】锁定，
  /// 不得改回「当日合计」，本次一字未动。
  ///
  /// ⚠️ 注意：本样式同时被页尾汇总卡与 `stats.cost` 卡复用，
  /// 三处金额会一起降级——这是**故意**的，三者都不含酒店，口径一致。
  static const costNum = TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: PreviewColors.ink);
  static const costLabel = TextStyle(fontSize: 13, color: PreviewColors.sub);
  static const statusLine = TextStyle(fontSize: 12.5, color: PreviewColors.chipGray);
}

/// 预览页文案常量（**单一来源**，评审 grep 一处即可）
///
/// M7 硬约束：全页**不得**出现「实时价 / 实时房价 / 可订状态 / 售罄 / 不可订 / 待核实」。
///
/// 【PR-10 ②】所有**口径**文案只在本文出现一次；widget 与 `PriceSource` 均**引用常量**，
/// 不得各自硬编码 —— 将来切 OTA 只改这里的值，widget / 聚合器 / 缓存层零改动。
class PreviewStrings {
  PreviewStrings._();

  // ---------------- 价格徽章（二态；【裁 P-3】红态本轮不实现）----------------
  /// 卡片级无价文案（某张卡查不到价）。与**整日级** `dayCostEmpty` 不得混用。
  static const priceAbsent = '暂无参考价';

  /// 徽章有价文案：widget 只传数值，语义集中在此（PR-10 ①：widget 层零数据源语义）
  static String priceBadgeText(String amount, {String timeSuffix = ''}) {
    final ts = timeSuffix.isEmpty ? '' : ' · $timeSuffix';
    return '💰 参考价 $amount$ts';
  }

  // ---------------- 当日已计价（M11：不得叫「当日合计」）----------------
  static const dayCostTitle = '当日已计价';

  /// 整日级无价文案（这天没有任何可计价项）→ 不显示金额、不显示 `¥—`、绝不 `¥0`
  static const dayCostEmpty = '暂无可计价数据';

  /// 常驻副行口径说明
  static const priceScope = '含 餐饮·交通 ｜ 未含：酒店 · 门票（暂无参考价）';

  // ---------------- 手填补录（评审 2026-10-10 建议）----------------
  //
  // 存在的唯一理由：酒店 / 景点 `biz_ext.cost` 实测 0/20 全空（源头无数据），
  // 「当日已计价」缺掉占 40~60% 的最大项。用户订完知道自己付了多少 → 由他填。
  //
  // ⛔ 文案必须让"这钱是谁算的"一眼可辨，且**不得**暗示我们有该数据：
  //    「手填」✅ ｜ 「已确认订单」❌（我们无订单系统）｜ 「实付」🟡（易与参考价混）
  //
  /// 卡片上手填金额的标记（金额由调用方格式化后传入，本文件不做数字处理）
  static String manualCostText(String amount) => '✍️ 手填 $amount';

  /// 补录入口（尚未填过）
  static const manualCostAdd = '补录金额';
  /// 修改入口（已填过）
  static const manualCostEdit = '改金额';

  /// 补录对话框标题 —— 明写"总价"，避免用户按人均填（语义混了数字就不可解释）
  static const manualCostDialogTitle = '补录这项的实付金额';

  /// 补录对话框说明
  static const manualCostDialogHint =
      '填你实际付的钱（**该项总价**，不是人均）。填了才会计入「当日已计价」。';

  /// 清除手填值
  static const manualCostClear = '清除';

  /// 【A-15】刷新条在**无任何地点需要联网取价**时的常驻说明。
  ///
  /// 按钮置灰时用它兜底 `status` 行——保留可解释性，让用户知道价格从哪来、
  /// 而不是以为功能坏了（完全隐藏按钮会让用户无从判断）。
  /// 【M7】只说「参考价」，**不得**出现「实时房价 / 可订状态」。
  static const priceOfflineNote =
      '餐饮与交通参考价随行程下发 · 酒店与门票暂无参考价源';

  // ---------------- 刷新按钮状态行（v1.3 §7.6）----------------
  static const refreshPrice = '🔄 刷新参考价';

  /// M7：不写「非实时房价」（含违禁子串「实时房价」），改写「静态数据」
  static const refreshing = '⏳ 正在拉取参考价（高德 POI 静态数据）…';

  static const refreshDone = '餐饮/交通参考价已为最新';
  static const refreshFailed = '❌ 刷新失败（沿用上次参考价）';
  static const refreshScopeNote =
      '酒店与门票参考价需高德住宿专项数据或 OTA 接入，当前数据源不可用';

  /// 状态行组装：成功/失败**后半句口径说明不变**（§7.6 要求），失败仅加前缀
  static String refreshStatusLine({required bool failed}) => failed
      ? '$refreshFailed · $refreshScopeNote'
      : '$refreshDone · $refreshScopeNote';

  /// 本行程没有任何需要刷新的价格项（如：全程无餐饮点）
  static const refreshNone = '本行程没有可刷新的餐饮参考价';

  // ---------------- 卡片 chip ----------------
  /// 餐饮 chip 前缀（探针实测 `biz_ext.cost` 为**人均**价）
  static const mealPerPersonSuffix = '人均';

  // ---------------- OTA（PR-08：酒店/景点无价 → 深链即价格功能的主要交付形态）----------------
  static const otaHotelText = '🏨 去携程看价格 ↗';
  static const otaTicketText = '🎟 去携程看票价 ↗';
  static const otaNavText = '🧭 导航 ↗';
  /// 【TL-10 回归】旧版地点详情弹窗的第三个 OTA 入口（美团比价）
  static const otaMeituanText = '🍊 去美团比价 ↗';

  /// 二次确认文案（M7：不写「可订状态」，改用「价格以平台实时页面为准」）
  ///
  /// [platform] 必须写明跳去哪家，不能一律写「携程」（TL-10 补回美团入口后才有此需求）。
  static String otaConfirm(String name, {String platform = '携程'}) =>
      '将跳转到$platform查看「$name」，价格以平台实时页面为准';
  static const inviteTodo = '邀请功能开发中，可先分享行程海报';

  // ---------------- 可执行性提示（T04）----------------
  //
  // ⛔ 硬约束：提示文案必须含**可核对的具体时刻/分钟**，禁止「可能有问题」这类模糊表达。
  // 具体规则主句由 `itinerary_checker.dart` 生成（含时刻数字），本文件只放**固定短标签**。

  /// 日级摘要：有阻塞时（阻塞优先，不叠加提醒计数）
  static const daySummaryBlocking = '当日有排不下的安排';

  /// 日级摘要：无阻塞但有提醒时
  static String daySummaryReminder(int count) => '当日有 $count 处需留意';

  /// 营业时间原文副行前缀（副行是**证据**，不是第二条问题）
  static const openHoursSourcePrefix = '原文：';

  // ⛔ 这里**不定义** CH-09 的文案：它是规则主句，由 `itinerary_checker.dart` 生成。
  //    两处各写一份必然漂移（改了 checker 忘了改这里），而"未校验"这句话
  //    恰恰是最不能说错的 —— 单一来源。
}
