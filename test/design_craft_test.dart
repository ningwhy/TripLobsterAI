import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner/design_craft/design_craft.dart';

void main() {
  group('CraftWaveSynthesizer 程序化合成微音效', () {
    test('8 种语义音效均输出合法 44.1kHz 16-bit 单声道 WAV 且尾端收敛防爆音', () {
      for (final cue in CraftSoundCue.values) {
        final wav = CraftWaveSynthesizer.wavFor(cue);
        expect(wav.length, greaterThan(44), reason: '$cue WAV 过短');

        final bd = ByteData.sublistView(wav);
        final riff = String.fromCharCodes(wav.sublist(0, 4));
        final wave = String.fromCharCodes(wav.sublist(8, 12));
        expect(riff, 'RIFF');
        expect(wave, 'WAVE');
        expect(bd.getUint16(20, Endian.little), 1); // PCM
        expect(bd.getUint16(22, Endian.little), 1); // Mono
        expect(bd.getUint32(24, Endian.little), 44100);
        expect(bd.getUint16(34, Endian.little), 16);

        var maxAmp = 0;
        for (var off = 44; off + 1 < wav.length; off += 2) {
          final s = bd.getInt16(off, Endian.little).abs();
          if (s > maxAmp) maxAmp = s;
        }
        expect(maxAmp, greaterThan(500), reason: '$cue 静音异常');

        final lastSample = bd.getInt16(wav.length - 2, Endian.little).abs();
        expect(lastSample, lessThan(200), reason: '$cue 尾端未收敛防爆音');
      }
    });
  });

  group('design_craft 动效原语组件测试', () {
    Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: Center(child: child)));

    testWidgets('GooeyActionMenu 展开并触发子按钮', (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        wrap(
          GooeyActionMenu(
            items: [
              GooeyActionItem(
                icon: Icons.map_rounded,
                label: '地图',
                onTap: () => tapped = true,
              ),
            ],
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.add_rounded));
      await tester.pumpAndSettle();
      expect(find.text('地图'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.map_rounded));
      await tester.pumpAndSettle();
      expect(tapped, isTrue);
    });

    testWidgets('DynamicIslandPill 点击在紧凑态与展开态之间切换', (tester) async {
      await tester.pumpWidget(
        wrap(
          const DynamicIslandPill(
            compact: Text('紧凑态'),
            expanded: Text('展开详情面板'),
          ),
        ),
      );
      expect(find.text('紧凑态'), findsOneWidget);
      expect(find.text('展开详情面板'), findsNothing);
      await tester.tap(find.text('紧凑态'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(find.text('展开详情面板'), findsOneWidget);
    });

    testWidgets('SlidingSegmentedPill 切换值回调正确', (tester) async {
      var current = 0;
      await tester.pumpWidget(
        wrap(
          StatefulBuilder(
            builder: (_, setState) => SlidingSegmentedPill<int>(
              value: current,
              onChanged: (v) => setState(() => current = v),
              options: const [
                SegmentedPillOption(value: 0, label: '规划'),
                SegmentedPillOption(value: 1, label: '出行'),
                SegmentedPillOption(value: 2, label: '回忆'),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('出行'));
      await tester.pumpAndSettle();
      expect(current, 1);
    });

    testWidgets('ParticleDissolve 触发后执行 onDissolved 回调', (tester) async {
      var dissolved = false;
      var flag = false;
      await tester.pumpWidget(
        wrap(
          StatefulBuilder(
            builder: (_, setState) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ParticleDissolve(
                  dissolving: flag,
                  onDissolved: () => dissolved = true,
                  child: const SizedBox(width: 200, height: 60, child: Text('待消散卡片')),
                ),
                TextButton(
                  onPressed: () => setState(() => flag = true),
                  child: const Text('触发'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('触发'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(dissolved, isTrue);
    });

    testWidgets('SpatialAccordion 支持折叠与展开', (tester) async {
      await tester.pumpWidget(
        wrap(
          const SpatialAccordion(
            initiallyExpanded: false,
            header: Text('头部标题'),
            body: Text('折叠内容'),
          ),
        ),
      );
      expect(find.text('折叠内容'), findsNothing);
      await tester.tap(find.text('头部标题'));
      await tester.pumpAndSettle();
      expect(find.text('折叠内容'), findsOneWidget);
    });

    testWidgets('StackedCardDeck 渲染多张层叠卡并响应左滑切换', (tester) async {
      String? swiped;
      await tester.pumpWidget(
        wrap(
          StackedCardDeck<String>(
            items: const ['酒店A', '酒店B', '酒店C'],
            onSwipeAway: (item) => swiped = item,
            itemBuilder: (_, item, __, ___) => SizedBox(
              width: 300,
              height: 120,
              child: Text(item),
            ),
          ),
        ),
      );
      await tester.drag(find.text('酒店A'), const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(swiped, '酒店A');
    });

    testWidgets('BorderBeamCard 启闭双态均正常渲染子组件', (tester) async {
      await tester.pumpWidget(
        wrap(
          const BorderBeamCard(
            enabled: true,
            child: Text('流光内容'),
          ),
        ),
      );
      expect(find.text('流光内容'), findsOneWidget);
      await tester.pumpWidget(
        wrap(
          const BorderBeamCard(
            enabled: false,
            child: Text('静态内容'),
          ),
        ),
      );
      expect(find.text('静态内容'), findsOneWidget);
    });
  });
}
