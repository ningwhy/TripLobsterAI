import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'craft_sfx.dart';
import 'craft_tokens.dart';

// ===========================================================================
// 01 液态融合菜单（Gooey Effect / Metaballs Bridge）
// ===========================================================================

class GooeyActionItem {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color color;

  const GooeyActionItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color = CraftPalette.accent,
  });
}

/// 液态融合悬浮球菜单：点击 `+` 后子圆形按钮沿扇形拉伸、变细、拉丝断开并微回弹，收起时重新粘连融合
class GooeyActionMenu extends StatefulWidget {
  final List<GooeyActionItem> items;
  final Color primaryColor;
  final Color secondaryColor;
  final double mainSize;
  final double itemSize;

  const GooeyActionMenu({
    super.key,
    required this.items,
    this.primaryColor = CraftPalette.accent,
    this.secondaryColor = CraftPalette.accentDeep,
    this.mainSize = 56,
    this.itemSize = 44,
  });

  @override
  State<GooeyActionMenu> createState() => _GooeyActionMenuState();
}

class _GooeyActionMenuState extends State<GooeyActionMenu> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _open = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
      reverseDuration: const Duration(milliseconds: 300),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toggle() {
    CraftSfx.play(CraftSoundCue.pop);
    setState(() => _open = !_open);
    if (_open) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  void _select(GooeyActionItem item) {
    _toggle();
    item.onTap();
  }

  /// 计算第 i 个子按钮相对主按钮中心的最终位移（向上偏左扇形排布，避开右边缘）
  Offset _targetOffset(int index, int total) {
    if (total == 1) return const Offset(0, -78);
    if (total == 2) {
      return index == 0 ? const Offset(-72, -46) : const Offset(0, -82);
    }
    const radius = 84.0;
    // 从正左偏上(-158°)扫到正上(-90°)
    final t = index / (total - 1);
    final angle = (-158.0 + 68.0 * t) * math.pi / 180.0;
    return Offset(math.cos(angle) * radius, math.sin(angle) * radius);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final rawT = _controller.value;
        final isExp = _open || rawT > 0.01;
        final curSize = isExp ? 188.0 : (widget.mainSize + 8.0);
        final curAnchor = Offset(curSize - widget.mainSize / 2 - 4, curSize - widget.mainSize / 2 - 4);
        final curved = CraftSprings.liquid.transform(rawT).clamp(0.0, 1.12);
        final childOffsets = List<Offset>.generate(
          widget.items.length,
          (i) => _targetOffset(i, widget.items.length) * curved,
        );

        return SizedBox(
          width: curSize,
          height: curSize,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // 解析几何 Metaball 拉丝桥（当子圆离开主圆并在临界距离内时绘制双向收腰贝塞尔桥）
              if (rawT > 0.01 && rawT < 0.99)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _GooeyBridgePainter(
                        anchor: curAnchor,
                        mainRadius: widget.mainSize / 2,
                        childOffsets: childOffsets,
                        childRadius: widget.itemSize / 2,
                        color: widget.primaryColor,
                      ),
                    ),
                  ),
                ),

              // 子按钮
              if (isExp)
                for (var i = 0; i < widget.items.length; i++)
                  _buildChildButton(
                    item: widget.items[i],
                    center: curAnchor + childOffsets[i],
                    rawT: rawT,
                  ),

              // 主悬浮按钮（+ 旋转 45° 变形为 ×）
              Positioned(
                left: curAnchor.dx - widget.mainSize / 2,
                top: curAnchor.dy - widget.mainSize / 2,
                child: GestureDetector(
                  onTap: _toggle,
                  child: Container(
                    width: widget.mainSize,
                    height: widget.mainSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [widget.primaryColor, widget.secondaryColor],
                      ),
                      boxShadow: CraftShadows.accentGlow(color: widget.primaryColor),
                    ),
                    child: Transform.rotate(
                      angle: rawT * math.pi * 0.25,
                      child: const Icon(Icons.add_rounded, color: Colors.white, size: 28),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildChildButton({
    required GooeyActionItem item,
    required Offset center,
    required double rawT,
  }) {
    final visible = rawT > 0.02;
    final scale = (0.65 + 0.35 * rawT).clamp(0.0, 1.0);
    final showLabel = rawT > 0.72;
    return Positioned(
      left: center.dx - widget.itemSize / 2,
      top: center.dy - widget.itemSize / 2,
      child: IgnorePointer(
        ignoring: !_open,
        child: Opacity(
          opacity: visible ? rawT.clamp(0.0, 1.0) : 0.0,
          child: Transform.scale(
            scale: scale,
            child: Tooltip(
              message: item.label,
              child: GestureDetector(
                onTap: () => _select(item),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: widget.itemSize,
                      height: widget.itemSize,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: item.color,
                        boxShadow: CraftShadows.floating(color: item.color),
                      ),
                      child: Icon(item.icon, color: Colors.white, size: 20),
                    ),
                    if (showLabel)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: CraftPalette.obsidian.withValues(alpha: 0.86),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                            child: Text(
                              item.label,
                              style: const TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GooeyBridgePainter extends CustomPainter {
  final Offset anchor;
  final double mainRadius;
  final List<Offset> childOffsets;
  final double childRadius;
  final Color color;

  const _GooeyBridgePainter({
    required this.anchor,
    required this.mainRadius,
    required this.childOffsets,
    required this.childRadius,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    for (final offset in childOffsets) {
      final d = offset.distance;
      final maxBridge = (mainRadius + childRadius) * 1.48;
      if (d < 4 || d > maxBridge) continue;

      final tension = 1.0 - (d / maxBridge);
      final dir = offset / d;
      final perp = Offset(-dir.dy, dir.dx);

      final childCenter = anchor + offset;
      final p1 = anchor + dir * (mainRadius * 0.45) + perp * (mainRadius * 0.58 * tension);
      final p2 = anchor + dir * (mainRadius * 0.45) - perp * (mainRadius * 0.58 * tension);
      final p3 = childCenter - dir * (childRadius * 0.35) - perp * (childRadius * 0.58 * tension);
      final p4 = childCenter - dir * (childRadius * 0.35) + perp * (childRadius * 0.58 * tension);

      // 中段腰线随距离拉长向中心收缩，产生真实液态拉丝断裂感
      final mid = anchor + offset * 0.52;
      final waist = math.max(1.2, math.min(mainRadius, childRadius) * 0.42 * tension * tension);
      final cRight = mid + perp * waist;
      final cLeft = mid - perp * waist;

      final path = Path()
        ..moveTo(p1.dx, p1.dy)
        ..quadraticBezierTo(cRight.dx, cRight.dy, p4.dx, p4.dy)
        ..lineTo(p3.dx, p3.dy)
        ..quadraticBezierTo(cLeft.dx, cLeft.dy, p2.dx, p2.dy)
        ..close();

      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GooeyBridgePainter old) => true;
}

// ===========================================================================
// 02 粒子消散（Particle Dissolve）
// ===========================================================================

class _DissolveParticle {
  final double startX;
  final double startY;
  final double vx;
  final double vy;
  final double radius;
  final double delay;
  final Color color;

  const _DissolveParticle({
    required this.startX,
    required this.startY,
    required this.vx,
    required this.vy,
    required this.radius,
    required this.delay,
    required this.color,
  });
}

/// 粒子消散包装器：将 [dissolving] 置为 true 时从右向左瓦解为漂浮微粒并回调 [onDissolved]
class ParticleDissolve extends StatefulWidget {
  final Widget child;
  final bool dissolving;
  final VoidCallback? onDissolved;
  final Color particleColor;
  final Duration duration;

  const ParticleDissolve({
    super.key,
    required this.child,
    this.dissolving = false,
    this.onDissolved,
    this.particleColor = CraftPalette.accent,
    this.duration = const Duration(milliseconds: 420),
  });

  @override
  State<ParticleDissolve> createState() => _ParticleDissolveState();
}

class _ParticleDissolveState extends State<ParticleDissolve> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final List<_DissolveParticle> _particles;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: widget.duration);
    _particles = _generateParticles(widget.particleColor);
    _ctrl.addStatusListener((status) {
      if (status == AnimationStatus.completed && !_completed) {
        _completed = true;
        widget.onDissolved?.call();
      }
    });
    if (widget.dissolving) _start();
  }

  List<_DissolveParticle> _generateParticles(Color base) {
    final rng = math.Random(2026);
    final palette = [
      base,
      CraftPalette.beamSecondary,
      CraftPalette.beamHighlight,
      CraftPalette.inkDim,
    ];
    return List.generate(34, (i) {
      return _DissolveParticle(
        startX: 0.15 + rng.nextDouble() * 0.85,
        startY: 0.08 + rng.nextDouble() * 0.84,
        vx: 18 + rng.nextDouble() * 68,
        vy: -14 - rng.nextDouble() * 44,
        radius: 1.8 + rng.nextDouble() * 3.0,
        delay: (1.0 - (i / 34.0)) * 0.32,
        color: palette[i % palette.length],
      );
    });
  }

  void _start() {
    _completed = false;
    CraftSfx.play(CraftSoundCue.dissolve);
    _ctrl.forward(from: 0);
    // 兜底守卫：若减弱动态效果/页面切换导致 AnimationStatus.completed 延迟，480ms 后仍保证提交删除
    Future.delayed(widget.duration + const Duration(milliseconds: 60), () {
      if (mounted && widget.dissolving && !_completed) {
        _completed = true;
        widget.onDissolved?.call();
      }
    });
  }

  @override
  void didUpdateWidget(covariant ParticleDissolve oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.dissolving && !oldWidget.dissolving) {
      _start();
    } else if (!widget.dissolving && oldWidget.dissolving) {
      _completed = false;
      _ctrl.reset();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) {
        final t = _ctrl.value;
        if (t <= 0.001) return child!;
        final clipFraction = (1.0 - t * 1.15).clamp(0.0, 1.0);
        final heightFactor = t > 0.55 ? (1.0 - (t - 0.55) / 0.45).clamp(0.0, 1.0) : 1.0;

        return ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: heightFactor,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Opacity(
                  opacity: (1.0 - t * 0.92).clamp(0.0, 1.0),
                  child: ClipRect(
                    clipper: _RightToLeftClipper(clipFraction),
                    child: child,
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _ParticlePainter(particles: _particles, progress: t),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
      child: widget.child,
    );
  }
}

class _RightToLeftClipper extends CustomClipper<Rect> {
  final double widthFactor;
  const _RightToLeftClipper(this.widthFactor);

  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width * widthFactor, size.height);

  @override
  bool shouldReclip(covariant _RightToLeftClipper old) => old.widthFactor != widthFactor;
}

class _ParticlePainter extends CustomPainter {
  final List<_DissolveParticle> particles;
  final double progress;

  const _ParticlePainter({required this.particles, required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    for (final p in particles) {
      final localT = ((progress - p.delay) / (1.0 - p.delay)).clamp(0.0, 1.0);
      if (localT <= 0 || localT >= 1) continue;
      final eased = Curves.easeOutCubic.transform(localT);
      final x = p.startX * size.width + p.vx * eased;
      final y = p.startY * size.height + p.vy * eased;
      final opacity = (1.0 - localT).clamp(0.0, 1.0);
      final paint = Paint()
        ..color = p.color.withValues(alpha: opacity * 0.9)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(Offset(x, y), p.radius * (1.0 - 0.35 * localT), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ParticlePainter old) => old.progress != progress;
}

// ===========================================================================
// 03 灵动岛变形（Pill Morph / Dynamic Island）
// ===========================================================================

/// 曜石黑灵动岛胶囊变形容器：点击在紧凑实时药丸与完整信息卡之间丝滑弹簧变形
class DynamicIslandPill extends StatefulWidget {
  final Widget compact;
  final Widget expanded;
  final bool initiallyExpanded;
  final Color statusColor;
  final Color backgroundColor;
  final ValueChanged<bool>? onChanged;

  const DynamicIslandPill({
    super.key,
    required this.compact,
    required this.expanded,
    this.initiallyExpanded = false,
    this.statusColor = CraftPalette.ok,
    this.backgroundColor = CraftPalette.obsidian,
    this.onChanged,
  });

  @override
  State<DynamicIslandPill> createState() => _DynamicIslandPillState();
}

class _DynamicIslandPillState extends State<DynamicIslandPill> with SingleTickerProviderStateMixin {
  late bool _expanded;
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  void _toggle() {
    CraftSfx.play(CraftSoundCue.morph);
    setState(() => _expanded = !_expanded);
    widget.onChanged?.call(_expanded);
  }

  @override
  Widget build(BuildContext context) {
    final dur = CraftSprings.adaptiveDuration(context, CraftSprings.medium);
    return GestureDetector(
      onTap: _toggle,
      child: AnimatedContainer(
        duration: dur,
        curve: CraftSprings.morph,
        padding: EdgeInsets.symmetric(
          horizontal: _expanded ? 14 : 13,
          vertical: _expanded ? 13 : 8,
        ),
        decoration: BoxDecoration(
          color: widget.backgroundColor,
          borderRadius: BorderRadius.circular(_expanded ? 20 : 999),
          boxShadow: CraftShadows.floating(color: widget.backgroundColor),
        ),
        child: AnimatedSize(
          duration: dur,
          curve: CraftSprings.morph,
          alignment: Alignment.topCenter,
          child: _expanded
              ? widget.expanded
              : Row(
                  mainAxisSize: MainAxisSize.max,
                  children: [
                    AnimatedBuilder(
                      animation: _pulse,
                      builder: (_, __) {
                        final glow = 0.35 + 0.65 * _pulse.value;
                        return Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: widget.statusColor,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: widget.statusColor.withValues(alpha: glow * 0.7),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: 9),
                    Expanded(child: widget.compact),
                    const SizedBox(width: 6),
                    Icon(
                      Icons.unfold_more_rounded,
                      size: 15,
                      color: Colors.white.withValues(alpha: 0.62),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

// ===========================================================================
// 04 空间折叠（3D Accordion）
// ===========================================================================

/// 三维透视空间折叠面板：展开时以透视旋转角折纸式铺开子内容
class SpatialAccordion extends StatefulWidget {
  final Widget header;
  final Widget body;
  final bool initiallyExpanded;
  final bool? expanded;
  final Color backgroundColor;
  final ValueChanged<bool>? onChanged;

  const SpatialAccordion({
    super.key,
    required this.header,
    required this.body,
    this.initiallyExpanded = true,
    this.expanded,
    this.backgroundColor = CraftPalette.surface,
    this.onChanged,
  });

  @override
  State<SpatialAccordion> createState() => _SpatialAccordionState();
}

class _SpatialAccordionState extends State<SpatialAccordion> with SingleTickerProviderStateMixin {
  late bool _isExpanded;
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _isExpanded = widget.expanded ?? widget.initiallyExpanded;
    _ctrl = AnimationController(
      vsync: this,
      duration: CraftSprings.medium,
      value: _isExpanded ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant SpatialAccordion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expanded != null && widget.expanded != _isExpanded) {
      _isExpanded = widget.expanded!;
      if (_isExpanded) {
        _ctrl.forward();
      } else {
        _ctrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _toggle() {
    CraftSfx.play(CraftSoundCue.morph);
    setState(() => _isExpanded = !_isExpanded);
    if (_isExpanded) {
      _ctrl.forward();
    } else {
      _ctrl.reverse();
    }
    widget.onChanged?.call(_isExpanded);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: widget.backgroundColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: CraftPalette.hairline),
        boxShadow: CraftShadows.ambient(),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: _toggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Expanded(child: widget.header),
                  const SizedBox(width: 8),
                  AnimatedRotation(
                    turns: _isExpanded ? 0.5 : 0.0,
                    duration: CraftSprings.adaptiveDuration(context, CraftSprings.fast),
                    child: const Icon(Icons.keyboard_arrow_down_rounded, color: CraftPalette.inkSub, size: 20),
                  ),
                ],
              ),
            ),
          ),
          AnimatedBuilder(
            animation: _ctrl,
            builder: (context, child) {
              final t = CraftSprings.morph.transform(_ctrl.value);
              if (t <= 0.001) return const SizedBox.shrink();
              final angle = (1.0 - t) * -0.42;
              return ClipRect(
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: t.clamp(0.0, 1.0),
                  child: Opacity(
                    opacity: t.clamp(0.0, 1.0),
                    child: Transform(
                      alignment: Alignment.topCenter,
                      transform: Matrix4.identity()
                        ..setEntry(3, 2, 0.0016)
                        ..rotateX(angle),
                      child: child,
                    ),
                  ),
                ),
              );
            },
            child: Container(
              width: double.infinity,
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: CraftPalette.hairline)),
              ),
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 13),
              child: widget.body,
            ),
          ),
        ],
      ),
    );
  }
}

// ===========================================================================
// 05 流光边框（Border Beam）
// ===========================================================================

/// 克制流光边框卡片：仅在 `1.5px` 外圈路径上环绕极细追光束，`enabled == false` 时零动画开销
class BorderBeamCard extends StatefulWidget {
  final Widget child;
  final bool enabled;
  final double borderRadius;
  final double strokeWidth;
  final Color primaryColor;
  final Color secondaryColor;
  final Color? backgroundColor;
  final EdgeInsetsGeometry? padding;
  final Duration duration;

  const BorderBeamCard({
    super.key,
    required this.child,
    this.enabled = true,
    this.borderRadius = 18,
    this.strokeWidth = 1.6,
    this.primaryColor = CraftPalette.beamPrimary,
    this.secondaryColor = CraftPalette.beamSecondary,
    this.backgroundColor,
    this.padding,
    this.duration = const Duration(milliseconds: 3600),
  });

  @override
  State<BorderBeamCard> createState() => _BorderBeamCardState();
}

class _BorderBeamCardState extends State<BorderBeamCard> with SingleTickerProviderStateMixin {
  AnimationController? _ctrl;

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _ensureAnimating();
  }

  void _ensureAnimating() {
    _ctrl ??= AnimationController(vsync: this, duration: widget.duration)..repeat();
  }

  @override
  void didUpdateWidget(covariant BorderBeamCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled && !oldWidget.enabled) {
      _ensureAnimating();
      _ctrl?.repeat();
    } else if (!widget.enabled && oldWidget.enabled) {
      _ctrl?.stop();
    }
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inner = widget.padding != null
        ? Padding(padding: widget.padding!, child: widget.child)
        : widget.child;

    if (!widget.enabled || CraftSprings.reduceMotion(context) || _ctrl == null) {
      return widget.backgroundColor != null
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: widget.backgroundColor,
                borderRadius: BorderRadius.circular(widget.borderRadius),
              ),
              child: inner,
            )
          : inner;
    }

    return AnimatedBuilder(
      animation: _ctrl!,
      builder: (context, child) {
        return CustomPaint(
          foregroundPainter: _BorderBeamPainter(
            angle: _ctrl!.value * 2 * math.pi,
            borderRadius: widget.borderRadius,
            strokeWidth: widget.strokeWidth,
            primary: widget.primaryColor,
            secondary: widget.secondaryColor,
          ),
          child: child,
        );
      },
      child: widget.backgroundColor != null
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: widget.backgroundColor,
                borderRadius: BorderRadius.circular(widget.borderRadius),
              ),
              child: inner,
            )
          : inner,
    );
  }
}

class _BorderBeamPainter extends CustomPainter {
  final double angle;
  final double borderRadius;
  final double strokeWidth;
  final Color primary;
  final Color secondary;

  const _BorderBeamPainter({
    required this.angle,
    required this.borderRadius,
    required this.strokeWidth,
    required this.primary,
    required this.secondary,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(strokeWidth * 0.5),
      Radius.circular(borderRadius),
    );
    final shader = SweepGradient(
      center: Alignment.center,
      startAngle: 0,
      endAngle: 2 * math.pi,
      transform: GradientRotation(angle),
      colors: [
        Colors.transparent,
        Colors.transparent,
        secondary.withValues(alpha: 0.72),
        primary,
        Colors.transparent,
      ],
      stops: const [0.0, 0.58, 0.78, 0.90, 1.0],
    ).createShader(rect);

    final paint = Paint()
      ..shader = shader
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _BorderBeamPainter old) =>
      old.angle != angle || old.borderRadius != borderRadius;
}

// ===========================================================================
// 06 果冻回弹按压器（Squash & Stretch）
// ===========================================================================

/// 体积守恒果冻回弹包装器：按下微压扁，松手Q弹复位并触发微音效
class JellyTap extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final CraftSoundCue? sound;

  const JellyTap({
    super.key,
    required this.child,
    this.onTap,
    this.sound = CraftSoundCue.tap,
  });

  @override
  State<JellyTap> createState() => _JellyTapState();
}

class _JellyTapState extends State<JellyTap> {
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapDown: widget.onTap == null ? null : (_) => _setPressed(true),
      onTapCancel: widget.onTap == null ? null : () => _setPressed(false),
      onTapUp: widget.onTap == null
          ? null
          : (_) {
              _setPressed(false);
              if (widget.sound != null) CraftSfx.play(widget.sound!);
              widget.onTap?.call();
            },
      child: AnimatedScale(
        scale: _pressed ? 0.93 : 1.0,
        duration: CraftSprings.adaptiveDuration(
          context,
          _pressed ? const Duration(milliseconds: 90) : const Duration(milliseconds: 300),
        ),
        curve: _pressed ? Curves.easeOut : CraftSprings.jelly,
        child: widget.child,
      ),
    );
  }
}

// ===========================================================================
// 07 层叠卡片滑动牌组（Card Stack Swipe）
// ===========================================================================

/// 层叠卡片滑动牌组：支持左右拖拽飞出切换下一张，后卡纵深弹簧补位
class StackedCardDeck<T> extends StatefulWidget {
  final List<T> items;
  final Widget Function(BuildContext context, T item, int index, bool isFront) itemBuilder;
  final double height;
  final ValueChanged<T>? onSwipeAway;

  const StackedCardDeck({
    super.key,
    required this.items,
    required this.itemBuilder,
    this.height = 176,
    this.onSwipeAway,
  });

  @override
  State<StackedCardDeck<T>> createState() => _StackedCardDeckState<T>();
}

class _StackedCardDeckState<T> extends State<StackedCardDeck<T>> {
  int _frontIndex = 0;
  double _dragX = 0;

  void _nextCard() {
    if (widget.items.length <= 1) return;
    CraftSfx.play(CraftSoundCue.swipe);
    final swiped = widget.items[_frontIndex % widget.items.length];
    setState(() {
      _frontIndex = (_frontIndex + 1) % widget.items.length;
      _dragX = 0;
    });
    widget.onSwipeAway?.call(swiped);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final visibleCount = math.min(3, widget.items.length);

    return SizedBox(
      height: widget.height,
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          for (var depth = visibleCount - 1; depth >= 0; depth--)
            _buildCardLayer(depth),
        ],
      ),
    );
  }

  Widget _buildCardLayer(int depth) {
    final idx = (_frontIndex + depth) % widget.items.length;
    final item = widget.items[idx];
    final isFront = depth == 0;
    final scale = 1.0 - depth * 0.048;
    final yOffset = depth * 11.0;

    final card = AnimatedContainer(
      duration: _dragX.abs() > 1 && isFront
          ? Duration.zero
          : CraftSprings.adaptiveDuration(context, CraftSprings.medium),
      curve: CraftSprings.morph,
      transform: Matrix4.identity()
        ..translateByDouble(isFront ? _dragX : 0.0, yOffset, 0.0, 1.0)
        ..rotateZ(isFront ? (_dragX / 520.0).clamp(-0.22, 0.22) : 0.0)
        ..scaleByDouble(scale, scale, 1.0, 1.0),
      transformAlignment: Alignment.center,
      child: Opacity(
        opacity: (1.0 - depth * 0.16).clamp(0.6, 1.0),
        child: widget.itemBuilder(context, item, idx, isFront),
      ),
    );

    if (!isFront || widget.items.length <= 1) return card;

    return GestureDetector(
      onHorizontalDragUpdate: (d) => setState(() => _dragX += d.delta.dx),
      onHorizontalDragEnd: (d) {
        if (_dragX.abs() > 68 || (d.primaryVelocity ?? 0).abs() > 420) {
          _nextCard();
        } else {
          setState(() => _dragX = 0);
        }
      },
      child: card,
    );
  }
}

// ===========================================================================
// 08 径向扩散揭示转场（Circular Reveal）
// ===========================================================================

/// 从指定屏幕坐标向外径向圆形扩散揭示目标页面的高阶转场路由
class CircularRevealRoute<T> extends PageRouteBuilder<T> {
  final Widget page;
  final Offset centerOffset;

  CircularRevealRoute({
    required this.page,
    required this.centerOffset,
    Duration duration = const Duration(milliseconds: 460),
  }) : super(
          transitionDuration: duration,
          reverseTransitionDuration: const Duration(milliseconds: 300),
          pageBuilder: (context, animation, secondaryAnimation) => page,
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            if (CraftSprings.reduceMotion(context)) {
              return FadeTransition(opacity: animation, child: child);
            }
            final curved = CurvedAnimation(parent: animation, curve: CraftSprings.morph);
            return AnimatedBuilder(
              animation: curved,
              builder: (context, c) {
                return ClipPath(
                  clipper: _CircularRevealClipper(
                    center: centerOffset,
                    fraction: curved.value,
                  ),
                  child: c,
                );
              },
              child: child,
            );
          },
        );
}

class _CircularRevealClipper extends CustomClipper<Path> {
  final Offset center;
  final double fraction;

  const _CircularRevealClipper({required this.center, required this.fraction});

  @override
  Path getClip(Size size) {
    final maxDist = math.max(
      math.max(center.distance, (center - Offset(size.width, 0)).distance),
      math.max((center - Offset(0, size.height)).distance, (center - Offset(size.width, size.height)).distance),
    );
    final radius = maxDist * fraction;
    return Path()..addOval(Rect.fromCircle(center: center, radius: radius));
  }

  @override
  bool shouldReclip(covariant _CircularRevealClipper old) =>
      old.fraction != fraction || old.center != center;
}

// ===========================================================================
// 09 物理滑块分段控制器（Sliding Segmented Pill）
// ===========================================================================

class SegmentedPillOption<T> {
  final T value;
  final String label;
  final IconData? icon;

  const SegmentedPillOption({
    required this.value,
    required this.label,
    this.icon,
  });
}

/// 弹簧滑块分段控制器：底块平滑滑移替代生硬瞬切
class SlidingSegmentedPill<T> extends StatelessWidget {
  final List<SegmentedPillOption<T>> options;
  final T value;
  final ValueChanged<T> onChanged;
  final Color activeColor;
  final Color trackColor;

  const SlidingSegmentedPill({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.activeColor = CraftPalette.accent,
    this.trackColor = CraftPalette.surfaceMuted,
  });

  @override
  Widget build(BuildContext context) {
    final idx = math.max(0, options.indexWhere((o) => o.value == value));
    final count = options.length;
    final dur = CraftSprings.adaptiveDuration(context, const Duration(milliseconds: 280));

    return LayoutBuilder(
      builder: (context, constraints) {
        final innerWidth = math.max(0.0, constraints.maxWidth - 6);
        final segWidth = count > 0 ? innerWidth / count : 0.0;
        return Container(
          height: 42,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: trackColor,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Stack(
            children: [
              AnimatedPositioned(
                duration: dur,
                curve: CraftSprings.snappy,
                left: idx * segWidth,
                top: 0,
                bottom: 0,
                width: segWidth,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: activeColor,
                    borderRadius: BorderRadius.circular(8.5),
                    boxShadow: [
                      BoxShadow(
                        color: activeColor.withValues(alpha: 0.24),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  for (final opt in options)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (opt.value != value) {
                            CraftSfx.play(CraftSoundCue.toggle);
                            onChanged(opt.value);
                          }
                        },
                        child: Center(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (opt.icon != null) ...[
                                Icon(
                                  opt.icon,
                                  size: 15.5,
                                  color: opt.value == value ? Colors.white : CraftPalette.ink,
                                ),
                                const SizedBox(width: 5),
                              ],
                              Text(
                                opt.label,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: opt.value == value ? Colors.white : CraftPalette.ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

// ===========================================================================
// 10 数字滚轮跳动文本（Rolling Tabular Number）
// ===========================================================================

/// 等宽数字滚轮变化动画：数据变化时旧值上滚淡出、新值下滚入场
class RollingNumberText extends StatelessWidget {
  final String text;
  final TextStyle style;

  const RollingNumberText({
    super.key,
    required this.text,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    final tabularStyle = style.copyWith(fontFeatures: CraftTypography.tabularFeatures);
    return AnimatedSwitcher(
      duration: CraftSprings.adaptiveDuration(context, const Duration(milliseconds: 240)),
      switchInCurve: CraftSprings.morph,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, anim) => SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.38),
          end: Offset.zero,
        ).animate(anim),
        child: FadeTransition(opacity: anim, child: child),
      ),
      child: Text(
        text,
        key: ValueKey(text),
        style: tabularStyle,
      ),
    );
  }
}

// ===========================================================================
// 11 克制级联入场（Staggered Entrance）
// ===========================================================================

/// 克制级联入场：首次挂载 `translateY(10px -> 0) + opacity(0 -> 1)`，错峰 35ms
class StaggeredEntrance extends StatefulWidget {
  final Widget child;
  final int index;

  const StaggeredEntrance({
    super.key,
    required this.child,
    this.index = 0,
  });

  @override
  State<StaggeredEntrance> createState() => _StaggeredEntranceState();
}

class _StaggeredEntranceState extends State<StaggeredEntrance> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
    Future<void>.delayed(Duration(milliseconds: math.min(280, widget.index * 35)), () {
      if (mounted) _ctrl.forward();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (CraftSprings.reduceMotion(context)) return widget.child;
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) {
        final t = CraftSprings.morph.transform(_ctrl.value);
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, (1.0 - t) * 12),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}
