import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_craft/craft_sfx.dart';
import '../../design_craft/craft_tokens.dart';
import '../../models/trip_models.dart';
import '../../theme/octopus_theme.dart';
import '../../theme/preview_theme.dart';
import '../../utils/itinerary_checker.dart';
import '../../utils/itinerary_spring_engine.dart';

/// 交互式「行程松紧弹簧」调节抽屉
///
/// 压紧弹簧 = 急行军高密度打卡；拉开弹簧 = 躺平式度假慢享。
/// 物理路程线与已锁定跨城班次保持刚性不变，实时预览每一站的经验时长变化与冲突。
class SpringPaceSheet extends StatefulWidget {
  final Trip trip;
  final int activeDayIndex;
  final VoidCallback onApplied;

  const SpringPaceSheet({
    super.key,
    required this.trip,
    required this.activeDayIndex,
    required this.onApplied,
  });

  @override
  State<SpringPaceSheet> createState() => _SpringPaceSheetState();
}

class _SpringPaceSheetState extends State<SpringPaceSheet> {
  late double _tension;
  bool _wholeTrip = false;

  TripDay get _activeDay => widget.trip.days[widget.activeDayIndex];

  @override
  void initState() {
    super.initState();
    _tension = ItinerarySpringEngine.estimateTension(_activeDay);
  }

  void _setTension(double v) {
    final next = (v.clamp(-1.0, 1.0) * 4).round() / 4.0;
    if ((next - _tension).abs() > 0.001) {
      CraftSfx.play(CraftSoundCue.toggle);
      setState(() => _tension = next);
    }
  }

  void _apply() {
    if (_wholeTrip) {
      ItinerarySpringEngine.applySpringToTrip(widget.trip, _tension);
    } else {
      ItinerarySpringEngine.applySpringToDay(_activeDay, _tension);
    }
    CraftSfx.play(CraftSoundCue.success);
    widget.onApplied();
    Navigator.pop(context);
  }

  Color _accentFor(double t) {
    if (t <= -0.5) return const Color(0xFFE55D6A);
    if (t >= 0.5) return const Color(0xFF1B8F5E);
    return OctopusColors.primary;
  }

  @override
  Widget build(BuildContext context) {
    final preset = SpringPreset.nearestTo(_tension);
    final accent = _accentFor(_tension);
    final summary = ItinerarySpringEngine.previewDaySpring(_activeDay, _tension);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: CraftPalette.hairline,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '行程松紧弹簧',
                      style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: CraftPalette.ink),
                    ),
                  ),
                  _scopeSwitch(),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${preset.label} · ${preset.hint}',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: accent),
              ),
              const SizedBox(height: 14),

              // 弹簧物理可视化
              Container(
                padding: const EdgeInsets.fromLTRB(14, 16, 14, 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: CraftPalette.hairline),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Text('🏃', style: TextStyle(fontSize: 18)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SizedBox(
                            height: 36,
                            child: TweenAnimationBuilder<double>(
                              tween: Tween(end: _tension),
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                              builder: (_, val, __) => CustomPaint(
                                painter: _SpringCoilPainter(
                                  tension: val,
                                  color: _accentFor(val),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Text('🏖️', style: TextStyle(fontSize: 18)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: accent,
                        thumbColor: accent,
                        inactiveTrackColor: CraftPalette.hairline,
                        overlayColor: accent.withValues(alpha: 0.14),
                      ),
                      child: Slider(
                        value: _tension,
                        min: -1.0,
                        max: 1.0,
                        divisions: 8,
                        onChanged: _setTension,
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        for (final p in SpringPreset.all)
                          GestureDetector(
                            onTap: () => _setTension(p.tension),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                              child: Text(
                                p.shortLabel,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: (p.tension - _tension).abs() < 0.15
                                      ? FontWeight.w800
                                      : FontWeight.w500,
                                  color: (p.tension - _tension).abs() < 0.15
                                      ? accent
                                      : CraftPalette.inkSub,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 实时预览摘要卡
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: CraftPalette.hairline),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '${summary.startText} 出发  →  ${summary.endText} 结束',
                          style: CraftTypography.tabular(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: CraftPalette.ink,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '有效停留 ${formatDurationMinutes(summary.totalStayMinutes)} · 路途固定 ${formatDurationMinutes(summary.totalTransitMinutes)}',
                      style: const TextStyle(fontSize: 13.5, color: PreviewColors.sub),
                    ),
                    if (summary.stopPreviews.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final sp in summary.stopPreviews.take(6))
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: CraftPalette.canvas,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${sp.name.length > 6 ? '${sp.name.substring(0, 6)}…' : sp.name} ${formatDurationMinutes(sp.newStayMinutes)}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: CraftPalette.ink,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                    if (summary.guardNote != null) ...[
                      const SizedBox(height: 9),
                      _warningPill(summary.guardNote!),
                    ] else if (summary.blockingIssues.isNotEmpty) ...[
                      const SizedBox(height: 9),
                      _warningPill('拉开后提示：${summary.blockingIssues.first}'),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _apply,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                  ),
                  child: Text(
                    _wholeTrip
                        ? '全行程应用「${preset.label}」'
                        : '第 ${_activeDay.dayNumber} 天应用「${preset.label}」',
                    style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _scopeSwitch() {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: CraftPalette.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _scopeBtn('第${_activeDay.dayNumber}天', !_wholeTrip, () => setState(() => _wholeTrip = false)),
          _scopeBtn('全行程', _wholeTrip, () => setState(() => _wholeTrip = true)),
        ],
      ),
    );
  }

  Widget _scopeBtn(String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: active ? OctopusColors.primarySoft : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? OctopusColors.primaryInk : CraftPalette.inkSub,
          ),
        ),
      ),
    );
  }

  Widget _warningPill(String text) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8E1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF7A4F01)),
      ),
    );
  }
}

class _SpringCoilPainter extends CustomPainter {
  final double tension; // -1 (压缩紧) .. +1 (拉开松)
  final Color color;

  _SpringCoilPainter({required this.tension, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    // 压紧时弹簧占中间 46% 宽度且波峰更高；拉开时占满 96% 宽度且波峰平缓舒展
    final frac = 0.46 + ((tension + 1) / 2) * 0.50;
    final activeW = size.width * frac;
    final left = (size.width - activeW) / 2;
    final right = left + activeW;
    final amp = 12.5 - ((tension + 1) / 2) * 5.0;

    final trackPaint = Paint()
      ..color = CraftPalette.hairline
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(0, cy), Offset(left, cy), trackPaint);
    canvas.drawLine(Offset(right, cy), Offset(size.width, cy), trackPaint);

    final coilPaint = Paint()
      ..color = color
      ..strokeWidth = 3.0 - ((tension + 1) / 2) * 0.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path()..moveTo(left, cy);
    const loops = 8;
    const steps = 96;
    for (var i = 1; i <= steps; i++) {
      final t = i / steps;
      final x = left + activeW * t;
      final y = cy + math.sin(t * loops * math.pi * 2) * amp;
      path.lineTo(x, y);
    }
    canvas.drawPath(path, coilPaint);
  }

  @override
  bool shouldRepaint(covariant _SpringCoilPainter old) =>
      old.tension != tension || old.color != color;
}
