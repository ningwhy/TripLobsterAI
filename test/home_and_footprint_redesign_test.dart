import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trip_planner/models/trip_models.dart';
import 'package:trip_planner/pages/footprint_page.dart';
import 'package:trip_planner/pages/home_page.dart';
import 'package:trip_planner/providers/trip_provider.dart';
import 'package:trip_planner/services/storage_service.dart';
import 'package:trip_planner/theme/octopus_theme.dart';

Trip _sampleTrip() => Trip(
      id: 't-bj-sh',
      name: '京沪迪士尼亲子5日',
      startDate: DateTime(2027, 1, 14),
      endDate: DateTime(2027, 1, 18),
      adults: 2,
      children: 2,
      homeLocation: HomeLocation(name: '家', address: '朝阳区', city: '北京', latitude: 39.92, longitude: 116.45),
      days: [
        TripDay(
          date: DateTime(2027, 1, 14),
          dayNumber: 1,
          locations: [
            Location(
              id: 'pek',
              name: '北京首都国际机场',
              address: '首都机场路',
              city: '北京',
              type: LocationType.transport,
              latitude: 40.0799,
              longitude: 116.6031,
            ),
            Location(
              id: 'pvg',
              name: '上海浦东国际机场',
              address: '浦东机场路',
              city: '上海',
              type: LocationType.transport,
              latitude: 31.1443,
              longitude: 121.8083,
            ),
            Location(
              id: 'disney',
              name: '上海迪士尼度假区',
              address: '川沙新镇',
              city: '上海',
              type: LocationType.attraction,
              latitude: 31.1434,
              longitude: 121.6579,
            ),
          ],
        ),
        TripDay(
          date: DateTime(2027, 1, 15),
          dayNumber: 2,
          locations: [
            Location(
              id: 'bund',
              name: '外滩',
              address: '中山东一路',
              city: '上海',
              type: LocationType.attraction,
              latitude: 31.2397,
              longitude: 121.4906,
            ),
          ],
        ),
      ],
    );

Future<TripProvider> _makeProvider({List<Trip> trips = const [], List<Footprint> footprints = const []}) async {
  SharedPreferences.setMockInitialValues({});
  final storage = StorageService();
  await storage.init();
  for (final t in trips) {
    await storage.saveTrip(t);
  }
  for (final f in footprints) {
    await storage.saveFootprint(f);
  }
  final provider = TripProvider(storage);
  await provider.loadData();
  return provider;
}

void main() {
  group('FootprintAggregator & FootprintPage 真实聚合与零假城市', () {
    test('聚合真实行程与手动足迹，绝不返回假城市广州/深圳/西安/昆明', () {
      final res = FootprintAggregator.summarize(
        [_sampleTrip()],
        [
          Footprint(
            city: '杭州',
            province: '浙江',
            latitude: 30.2741,
            longitude: 120.1551,
            visitedAt: DateTime(2026, 5, 1),
            visitCount: 2,
          ),
        ],
      );

      final names = res.cities.map((c) => c.city).toSet();
      expect(names, {'北京', '上海', '杭州'});
      expect(names.contains('广州'), isFalse);
      expect(names.contains('深圳'), isFalse);
      expect(names.contains('西安'), isFalse);
      expect(names.contains('昆明'), isFalse);
      expect(res.arcs.length, 1);
      expect(res.totalKm, greaterThan(1000));
      expect(res.totalDays, 2);
      expect(res.totalStops, 2);
    });

    testWidgets('零行程零足迹时展示诚实空态，无假地图点位', (tester) async {
      final provider = await _makeProvider();
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: MaterialApp(
            theme: OctopusTheme.build(),
            home: const FootprintPage(enableMapTiles: false),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('旅行足迹护照'), findsOneWidget);
      expect(find.text('还没有点亮足迹城市'), findsOneWidget);
      expect(find.text('广州'), findsNothing);
      expect(find.text('大理'), findsNothing);
    });

    testWidgets('支持星图与印章双模式切换', (tester) async {
      final provider = await _makeProvider(trips: [_sampleTrip()]);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: MaterialApp(
            theme: OctopusTheme.build(),
            home: const FootprintPage(enableMapTiles: false),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('上海'), findsWidgets);
      await tester.tap(find.text('印章'));
      await tester.pumpAndSettle();
      expect(find.text('北京'), findsOneWidget);
      expect(find.text('上海'), findsOneWidget);
    });
  });

  group('HomePage 弹性极光首页与悬浮毛玻璃胶囊 Dock', () {
    testWidgets('渲染弹性 CustomScrollView、登机牌英雄卡、悬浮 Dock 与创建启动器', (tester) async {
      final provider = await _makeProvider(trips: [_sampleTrip()]);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: MaterialApp(
            theme: OctopusTheme.build(),
            home: const HomePage(enableMapTiles: false),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(CustomScrollView), findsWidgets);
      expect(find.text('下一段旅程，从这里出发'), findsOneWidget);
      expect(find.text('京沪迪士尼亲子5日'), findsWidgets);
      expect(find.text('探索'), findsOneWidget);
      expect(find.text('足迹'), findsOneWidget);
      expect(find.text('相册'), findsWidgets);
      expect(find.text('我的'), findsOneWidget);

      // 切换至足迹 Tab
      await tester.tap(find.text('足迹'));
      await tester.pump();
      expect(find.text('旅行足迹护照'), findsOneWidget);

      // 切换至我的 Tab
      await tester.tap(find.text('我的'));
      await tester.pump();
      expect(find.text('触感微音效'), findsOneWidget);
      expect(find.text('动效交互实验室'), findsOneWidget);

      // 点击中间 + 启动创建弹层
      await tester.tap(find.byIcon(Icons.add_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('开启新旅程'), findsOneWidget);
      expect(find.text('AI 智能规划'), findsWidgets);
      expect(find.text('四步向导创建'), findsOneWidget);
    });
  });
}
