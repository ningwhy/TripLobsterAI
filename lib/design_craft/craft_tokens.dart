import 'package:flutter/material.dart';

/// 极简高端视觉令牌（零业务耦合，可整目录复用到任意 Flutter 项目）
///
/// 灵感基准：Apple Design Award (Flighty / Tripsy)、Linear、Rauno / Emil Kowalski 克制美学。
class CraftPalette {
  CraftPalette._();

  /// 温润白瓷画布（替代刺眼纯白或脏灰）
  static const Color canvas = Color(0xFFF7F8FB);

  /// 纯白主表面
  static const Color surface = Color(0xFFFFFFFF);

  /// 柔和次级底色（滑块槽 / 标签底）
  static const Color surfaceMuted = Color(0xFFF1F3F8);

  /// 极细中性描边（1px 发丝线）
  static const Color hairline = Color(0xFFEAECEF);

  /// 深曜石墨色（灵动岛胶囊 / 深色徽章）
  static const Color obsidian = Color(0xFF161E29);

  /// 曜石次级深灰
  static const Color obsidianSoft = Color(0xFF232D3B);

  /// 主墨色
  static const Color ink = Color(0xFF1D2735);

  /// 次级灰蓝文字
  static const Color inkSub = Color(0xFF6E7B8B);

  /// 弱化提示文字
  static const Color inkDim = Color(0xFFA2AEBC);

  /// 品牌靛紫主色
  static const Color accent = Color(0xFF7C6DF7);

  /// 品牌深靛
  static const Color accentDeep = Color(0xFF5D4CE0);

  /// 品牌柔光底
  static const Color accentSoft = Color(0xFFEEF0FF);

  /// 香槟流光副色（Border Beam）
  static const Color beamPrimary = Color(0xFF7C6DF7);
  static const Color beamSecondary = Color(0xFF5CE1E6);
  static const Color beamHighlight = Color(0xFFA599FF);

  /// 语义状态色（低饱和克制版）
  static const Color ok = Color(0xFF20B486);
  static const Color warn = Color(0xFFE58E26);
  static const Color danger = Color(0xFFE55365);
}

/// 分层环境光阴影（去重影、显质感）
class CraftShadows {
  CraftShadows._();

  static List<BoxShadow> ambient({Color color = const Color(0xFF161E29)}) => [
        BoxShadow(
          color: color.withValues(alpha: 0.045),
          blurRadius: 20,
          offset: const Offset(0, 6),
        ),
        BoxShadow(
          color: color.withValues(alpha: 0.025),
          blurRadius: 4,
          offset: const Offset(0, 1),
        ),
      ];

  static List<BoxShadow> floating({Color color = const Color(0xFF161E29)}) => [
        BoxShadow(
          color: color.withValues(alpha: 0.14),
          blurRadius: 28,
          offset: const Offset(0, 12),
        ),
        BoxShadow(
          color: color.withValues(alpha: 0.05),
          blurRadius: 6,
          offset: const Offset(0, 2),
        ),
      ];

  static List<BoxShadow> accentGlow({Color color = CraftPalette.accent}) => [
        BoxShadow(
          color: color.withValues(alpha: 0.34),
          blurRadius: 18,
          offset: const Offset(0, 8),
        ),
      ];
}

/// 精密排版工具（等宽数字对齐，参考 Flighty 航班屏 / 瑞士钟表）
class CraftTypography {
  CraftTypography._();

  static const List<FontFeature> tabularFeatures = [
    FontFeature.tabularFigures(),
  ];

  static TextStyle tabular({
    double fontSize = 13,
    FontWeight fontWeight = FontWeight.w700,
    Color color = CraftPalette.ink,
    double? letterSpacing,
    double? height,
  }) =>
      TextStyle(
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        letterSpacing: letterSpacing,
        height: height,
        fontFeatures: tabularFeatures,
      );
}

/// 物理曲线与时长令牌（Emil Kowalski / iOS Fluid Interfaces 风格）
class CraftSprings {
  CraftSprings._();

  /// 极速微反馈（高频操作：点击 / 切换）
  static const Duration fast = Duration(milliseconds: 180);

  /// 常规形态变形（胶囊 / 折叠）
  static const Duration medium = Duration(milliseconds: 340);

  /// 富有仪式感的转场（径向扩散 / 粒子消散）
  static const Duration expressive = Duration(milliseconds: 460);

  /// 利落微弹曲线
  static const Curve snappy = Cubic(0.2, 0.9, 0.25, 1.0);

  /// 灵动岛/共享几何变形曲线
  static const Curve morph = Cubic(0.22, 1.0, 0.36, 1.0);

  /// 果冻回弹（轻微超调，不拖沓）
  static const Curve jelly = Cubic(0.34, 1.42, 0.54, 1.0);

  /// 液态融合分离与回拉
  static const Curve liquid = Cubic(0.32, 1.28, 0.38, 1.0);

  /// 无障碍检测：系统开启「减弱动态效果」时降级为 instant
  static bool reduceMotion(BuildContext context) {
    return MediaQuery.maybeOf(context)?.disableAnimations ?? false;
  }

  /// 若用户开启减弱动态效果则返回零时长
  static Duration adaptiveDuration(BuildContext context, Duration base) {
    return reduceMotion(context) ? Duration.zero : base;
  }
}
