import 'package:flutter/material.dart';

import 'craft_motion_primitives.dart';
import 'craft_sfx.dart';
import 'craft_tokens.dart';

/// 高阶动效 · 程序化合成音效 · 极简高端 UI 交互实验室（零业务依赖）
///
/// 方便在真机/模拟器上直接试听、把玩和验收跨项目设计武器库中的全部组件。
class CraftShowcasePage extends StatefulWidget {
  const CraftShowcasePage({super.key});

  @override
  State<CraftShowcasePage> createState() => _CraftShowcasePageState();
}

class _CraftShowcasePageState extends State<CraftShowcasePage> {
  bool _dissolving = false;
  int _seg = 0;
  int _counter = 1280;
  final List<({String title, String sub, Color color, String latency})> _cards = const [
    (title: '上海外滩 · 华尔道夫', sub: '一线江景 · 距外滩 120m', color: Color(0xFF7C6DF7), latency: '4.9 分'),
    (title: '上海迪士尼乐园酒店', sub: '烟花观景 · 早享入园通道', color: Color(0xFF20B486), latency: '4.8 分'),
    (title: '和平饭店（南京东路）', sub: '百年传奇 · 地铁口 200m', color: Color(0xFFE58E26), latency: '4.9 分'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CraftPalette.canvas,
      appBar: AppBar(
        backgroundColor: CraftPalette.surface,
        surfaceTintColor: CraftPalette.surface,
        elevation: 0,
        title: const Text(
          '动效 · 音效 · UI 灵感库',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: CraftPalette.ink),
        ),
        actions: [
          ValueListenableBuilder<bool>(
            valueListenable: CraftSfx.enabledNotifier,
            builder: (_, on, __) => IconButton(
              tooltip: on ? '静音微音效' : '开启微音效',
              onPressed: CraftSfx.toggleEnabled,
              icon: Icon(
                on ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                color: on ? CraftPalette.accent : CraftPalette.inkDim,
              ),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 120),
            children: [
              _sectionHeader('UI 微音效琴键（纯内存 PCM 合成 · 0 资源文件）'),
              _buildSfxPad(),
              const SizedBox(height: 18),
              _sectionHeader('03 灵动岛变形 · Pill Morph'),
              DynamicIslandPill(
                compact: const Row(
                  children: [
                    Text(
                      'GPS 感知中',
                      style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                    Spacer(),
                    Text(
                      '准点 · 18m',
                      style: TextStyle(color: Color(0xFF9BE8C8), fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                expanded: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          '实时出行状态',
                          style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w800),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: CraftPalette.ok.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            '● LIVE',
                            style: TextStyle(color: Color(0xFF7BE3B5), fontSize: 10, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '当前位于上海迪士尼乐园围栏内，已自动记录真实到达 09:42。',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.78), fontSize: 11.5, height: 1.4),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              _sectionHeader('04 空间折叠 · 3D Accordion'),
              SpatialAccordion(
                header: const Row(
                  children: [
                    Icon(Icons.layers_rounded, size: 18, color: CraftPalette.accent),
                    SizedBox(width: 8),
                    Text(
                      '五段式 AI 行程流水线',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: CraftPalette.ink),
                    ),
                  ],
                ),
                body: Column(
                  children: [
                    _stepRow('1. 四类停留点语义召回', '0.8 s', true),
                    _stepRow('2. 空间聚类与枢纽引力排序', '0.4 s', true),
                    _stepRow('3. 第五类交通枢纽对称注入', '0.3 s', true),
                    _stepRow('4. 高德实时路网零缝隙校准', '1.1 s', true),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              _sectionHeader('05 流光边框 · Border Beam + 10 数字滚轮'),
              BorderBeamCard(
                backgroundColor: CraftPalette.obsidian,
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const Icon(Icons.auto_awesome_rounded, color: CraftPalette.beamSecondary, size: 20),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '正在优化实时路线',
                            style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700),
                          ),
                          SizedBox(height: 2),
                          Text(
                            '仅 1.6px 追光边框 · 克制高级',
                            style: TextStyle(color: Color(0xFF9FB0C4), fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    JellyTap(
                      sound: CraftSoundCue.success,
                      onTap: () => setState(() => _counter += 18),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: RollingNumberText(
                          text: '$_counter ms',
                          style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              _sectionHeader('02 粒子消散 · Particle Dissolve'),
              ParticleDissolve(
                dissolving: _dissolving,
                onDissolved: () {
                  Future<void>.delayed(const Duration(milliseconds: 800), () {
                    if (mounted) setState(() => _dissolving = false);
                  });
                },
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: CraftPalette.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: CraftPalette.hairline),
                    boxShadow: CraftShadows.ambient(),
                  ),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '点击右侧体验卡片消散',
                              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: CraftPalette.ink),
                            ),
                            SizedBox(height: 2),
                            Text(
                              '34 颗微粒从右向左剥离飘散（自动复原演示）',
                              style: TextStyle(fontSize: 11, color: CraftPalette.inkSub),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => setState(() => _dissolving = true),
                        icon: const Icon(Icons.delete_outline_rounded, color: CraftPalette.danger),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              _sectionHeader('09 物理滑块分段 · Sliding Segmented Pill'),
              SlidingSegmentedPill<int>(
                value: _seg,
                onChanged: (v) => setState(() => _seg = v),
                options: const [
                  SegmentedPillOption(value: 0, label: '规划', icon: Icons.edit_calendar_outlined),
                  SegmentedPillOption(value: 1, label: '出行', icon: Icons.my_location_rounded),
                  SegmentedPillOption(value: 2, label: '回忆', icon: Icons.auto_awesome_outlined),
                ],
              ),
              const SizedBox(height: 18),
              _sectionHeader('07 层叠卡片 · Card Stack Swipe（左右滑切）'),
              StackedCardDeck(
                height: 146,
                items: _cards,
                itemBuilder: (_, c, __, ___) => Container(
                  width: double.infinity,
                  height: 116,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [c.color, c.color.withValues(alpha: 0.78)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: CraftShadows.floating(color: c.color),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            c.title,
                            style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800),
                          ),
                          const Spacer(),
                          Text(
                            c.latency,
                            style: CraftTypography.tabular(color: Colors.white, fontSize: 12),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        c.sub,
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.88), fontSize: 12),
                      ),
                      const Spacer(),
                      Text(
                        '← 左右滑动切换下一家酒店 →',
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.74), fontSize: 10.5),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _sectionHeader('06 果冻回弹 · Jelly Tap（右下角体验 01 液态融合）'),
              Align(
                alignment: Alignment.centerLeft,
                child: JellyTap(
                  sound: CraftSoundCue.success,
                  onTap: () {},
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                    decoration: BoxDecoration(
                      color: CraftPalette.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: CraftPalette.hairline),
                      boxShadow: CraftShadows.ambient(),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.star_rounded, color: Color(0xFFFFB020), size: 22),
                        SizedBox(width: 6),
                        Text(
                          '按住我感受 Q 弹回弹',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: CraftPalette.ink),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          // 01 液态融合演示 FAB
          Positioned(
            right: 12,
            bottom: 18,
            child: GooeyActionMenu(
              items: [
                GooeyActionItem(
                  icon: Icons.add_location_alt_rounded,
                  label: '加站点',
                  color: CraftPalette.ok,
                  onTap: () {},
                ),
                GooeyActionItem(
                  icon: Icons.map_rounded,
                  label: '路线图',
                  color: const Color(0xFF3B82F6),
                  onTap: () {},
                ),
                GooeyActionItem(
                  icon: Icons.auto_awesome_rounded,
                  label: '微音效',
                  color: CraftPalette.warn,
                  onTap: () => CraftSfx.play(CraftSoundCue.success),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, left: 2),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: CraftPalette.inkSub,
          letterSpacing: 0.2,
        ),
      ),
    );
  }

  Widget _buildSfxPad() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: CraftSoundCue.values
          .map(
            (cue) => JellyTap(
              sound: cue,
              onTap: () {},
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(
                  color: CraftPalette.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: CraftPalette.hairline),
                  boxShadow: CraftShadows.ambient(),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      cue.label,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: CraftPalette.ink),
                    ),
                    Text(
                      cue.spec,
                      style: CraftTypography.tabular(fontSize: 9.5, fontWeight: FontWeight.w500, color: CraftPalette.inkSub),
                    ),
                  ],
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _stepRow(String label, String time, bool done) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(
            done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
            size: 15,
            color: done ? CraftPalette.ok : CraftPalette.inkDim,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(label, style: const TextStyle(fontSize: 12.5, color: CraftPalette.ink)),
          ),
          Text(
            time,
            style: CraftTypography.tabular(fontSize: 11.5, color: CraftPalette.inkSub),
          ),
        ],
      ),
    );
  }
}
