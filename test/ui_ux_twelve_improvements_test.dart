import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trip_planner/models/trip_models.dart';
import 'package:trip_planner/pages/location_search_page.dart';
import 'package:trip_planner/pages/trip_preview_page.dart';
import 'package:trip_planner/pages/zone_play_plan_page.dart';
import 'package:trip_planner/providers/trip_provider.dart';
import 'package:trip_planner/services/amap_service.dart';
import 'package:trip_planner/services/storage_service.dart';
import 'package:trip_planner/widgets/common/octopus_bottom_sheet.dart';
import 'package:trip_planner/widgets/timeline/timeline_row.dart';

class _TrackingTripProvider extends TripProvider {
  _TrackingTripProvider() : super(StorageService());

  int recalcCalls = 0;
  int updateCalls = 0;
  bool shouldFailRecalc = false;
  Trip? lastSaved;

  @override
  Future<void> updateTrip(Trip trip) async {
    updateCalls++;
    lastSaved = trip;
  }

  @override
  Future<List<String>> recalcTripSchedule(
    Trip trip, {
    String scope = 'trip',
    List<int>? dayNumbers,
  }) async {
    recalcCalls++;
    if (shouldFailRecalc) {
      throw Exception('mock network error');
    }
    return const [];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Item 7: OctopusBottomSheet iOS 原生底部抽屉', () {
    testWidgets('showConfirm 渲染圆角底部抽屉而非 AlertDialog，取消/确认返回值准确', (tester) async {
      bool? lastResult;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                children: [
                  ElevatedButton(
                    onPressed: () async {
                      lastResult = await OctopusBottomSheet.showConfirm(
                        ctx,
                        title: '移除必去点？',
                        message: '确定要移除测试景点吗？',
                        confirmLabel: '确定移除',
                        cancelLabel: '取消',
                        isDestructive: true,
                      );
                    },
                    child: const Text('打开确认'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开确认'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('移除必去点？'), findsOneWidget);
      await tester.tap(find.text('确定移除'));
      await tester.pumpAndSettle();
      expect(lastResult, isTrue);

      await tester.tap(find.text('打开确认'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(lastResult, isFalse);
    });

    testWidgets('showTextInput 支持清空与保存返回', (tester) async {
      String? lastValue = 'INIT';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  lastValue = await OctopusBottomSheet.showTextInput(
                    ctx,
                    title: '修改名称',
                    initialValue: '外滩',
                    clearLabel: '清空',
                  );
                },
                child: const Text('打开输入'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开输入'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      await tester.enterText(find.byType(TextField), '豫园');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(lastValue, '豫园');

      await tester.tap(find.text('打开输入'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清空'));
      await tester.pumpAndSettle();
      expect(lastValue, '');
    });
  });

  group('Item 11: TimelineRow 时刻滚动动画', () {
    testWidgets('timeText 变化后平滑切换且不残留旧时刻', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: TimelineRow(
              timeText: '09:30',
              dotColor: Colors.blue,
              child: Text('景点卡片'),
            ),
          ),
        ),
      );
      expect(find.text('09:30'), findsOneWidget);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: TimelineRow(
              timeText: '10:15',
              dotColor: Colors.blue,
              child: Text('景点卡片'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('10:15'), findsOneWidget);
      expect(find.text('09:30'), findsNothing);
    });
  });

  group('Items 1, 2 & 3: TripPreviewPage 状态胶囊合并 + 1.5s 自动重算 + 长按拖拽排序', () {
    Trip buildSampleTrip() {
      final date = DateTime(2027, 5, 1);
      return Trip(
        name: '上海3日测试',
        startDate: date,
        endDate: date,
        days: [
          TripDay(
            date: date,
            dayNumber: 1,
            locations: [
              Location(
                id: 's1',
                name: '外滩',
                address: '中山东一路',
                city: '上海',
                type: LocationType.attraction,
                stayMinutes: 90,
                arrivalTime: '09:00',
                leaveTime: '10:30',
                latitude: 31.2362,
                longitude: 121.4903,
              ),
              Location(
                id: 's2',
                name: '豫园',
                address: '福佑路168号',
                city: '上海',
                type: LocationType.attraction,
                stayMinutes: 90,
                arrivalTime: '11:00',
                leaveTime: '12:30',
                latitude: 31.2272,
                longitude: 121.4921,
                transport: Transport(
                  type: TransportType.subway,
                  scope: TransportScope.intraCity,
                  durationMinutes: 30,
                ),
              ),
              Location(
                id: 'h1',
                name: '外滩和平饭店',
                address: '南京东路20号',
                city: '上海',
                type: LocationType.hotel,
                boundaryRole: 'nightStay',
                stayMinutes: 600,
                arrivalTime: '20:00',
                leaveTime: '06:00',
                latitude: 31.2389,
                longitude: 121.4901,
              ),
            ],
          ),
        ],
      );
    }

    testWidgets('渲染合并状态胶囊并隐藏旧黄色横幅，支持 AI 备选与调参数入口', (tester) async {
      final provider = _TrackingTripProvider();
      final trip = buildSampleTrip();
      var adjusted = false;

      await tester.pumpWidget(
        ChangeNotifierProvider<TripProvider>.value(
          value: provider,
          child: MaterialApp(
            home: TripPreviewPage(
              trip: trip,
              initialSuggestions: const [
                {'name': '静安寺', 'city': '上海', 'address': '南京西路1686号'},
              ],
              initialWarnings: const ['测试提示说明'],
              onBackToAdjustParams: () => adjusted = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('unified_status_capsule_bar')), findsOneWidget);
      expect(find.textContaining('建议重算真实车程'), findsNothing);
      expect(find.byKey(const ValueKey('capsule_ai_suggestions')), findsOneWidget);
      expect(find.byKey(const ValueKey('capsule_adjust_params')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('capsule_adjust_params')));
      await tester.pump();
      expect(adjusted, isTrue);
    });

    testWidgets('长按拖拽可重排同日可移动景点并在 1.5s 后自动触发 recalcTripSchedule', (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final provider = _TrackingTripProvider();
      final trip = buildSampleTrip();

      await tester.pumpWidget(
        ChangeNotifierProvider<TripProvider>.value(
          value: provider,
          child: MaterialApp(home: TripPreviewPage(trip: trip)),
        ),
      );
      await tester.pumpAndSettle();

      final dragFirst = find.byKey(const ValueKey('drag_stop_s1'));
      final dragSecond = find.byKey(const ValueKey('drag_stop_s2'));
      expect(dragFirst, findsOneWidget);
      expect(dragSecond, findsOneWidget);
      // 过夜酒店锚点保持锁定，不渲染拖拽源
      expect(find.byKey(const ValueKey('drag_stop_h1')), findsNothing);

      final startCenter = tester.getCenter(dragFirst);
      final endCenter = tester.getCenter(dragSecond);
      final gesture = await tester.startGesture(startCenter);
      await tester.pump(const Duration(milliseconds: 500));
      await gesture.moveTo(endCenter);
      await tester.pump(const Duration(milliseconds: 120));
      await gesture.up();
      await tester.pump();

      // 验证同日顺序已互换，酒店锚点仍在末尾
      expect(trip.days[0].locations.map((l) => l.id).toList(), ['s2', 's1', 'h1']);

      // 等待 1.5s 防抖自动重算完成
      await tester.pump(const Duration(milliseconds: 1650));
      await tester.pumpAndSettle();
      expect(provider.recalcCalls, 1);
    });
  });

  group('Item 8: ZonePlayPlanPage 左滑删除与撤销', () {
    testWidgets('左滑删除区域内景点后点击「撤销」恢复原位置', (tester) async {
      final provider = _TrackingTripProvider();
      final day = TripDay(
        date: DateTime(2027, 1, 14),
        dayNumber: 1,
        locations: [
          Location(
            id: 'f1',
            name: '阿嬷手作(迪士尼小镇店)',
            address: '迪士尼小镇',
            type: LocationType.restaurant,
            stayMinutes: 60,
            arrivalTime: '16:00',
            leaveTime: '17:00',
          ),
          Location(
            id: 'a1',
            name: '迪士尼小镇钟楼',
            address: '迪士尼小镇',
            type: LocationType.attraction,
            stayMinutes: 60,
            arrivalTime: '17:05',
            leaveTime: '18:05',
            transport: Transport(type: TransportType.walk, scope: TransportScope.intraCity, durationMinutes: 5),
          ),
        ],
      );
      final trip = Trip(
        name: '上海测试',
        startDate: DateTime(2027, 1, 14),
        endDate: DateTime(2027, 1, 15),
        days: [day],
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<TripProvider>.value(
          value: provider,
          child: MaterialApp(
            home: ZonePlayPlanPage(
              trip: trip,
              dayIndex: 0,
              zoneKey: '迪士尼小镇',
              initialTitle: '迪士尼小镇',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(find.byKey(const ValueKey('zone_dismiss_a1')), const Offset(-450, 0));
      await tester.pumpAndSettle();

      expect(trip.days[0].locations.length, 1);
      expect(find.text('撤销'), findsOneWidget);

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();

      expect(trip.days[0].locations.map((l) => l.id).toList(), ['f1', 'a1']);
    });
  });

  group('Items 9 & 10: 搜索历史持久化与小地图确认抽屉', () {
    test('LocationSearchHistory 支持去重、置顶、最多 10 条及清空', () async {
      for (var i = 0; i < 12; i++) {
        await LocationSearchHistory.record(
          AmapPoi(
            id: 'id_$i',
            name: '地点$i',
            type: '风景名胜',
            typecode: '110000',
            address: '地址$i',
            location: '${116.4 + i * 0.001},${39.9 + i * 0.001}',
            city: '北京',
            district: '朝阳区',
            lat: 39.9 + i * 0.001,
            lng: 116.4 + i * 0.001,
          ),
        );
      }
      var list = await LocationSearchHistory.load();
      expect(list.length, 10);
      expect(list.first.name, '地点11');

      // 重复记录老元素时置顶且不增加长度
      await LocationSearchHistory.record(
        AmapPoi(
          id: 'id_5',
          name: '地点5',
          type: '风景名胜',
          typecode: '110000',
          address: '地址5',
          location: '116.405,39.905',
          city: '北京',
          district: '朝阳区',
          lat: 39.905,
          lng: 116.405,
        ),
      );
      list = await LocationSearchHistory.load();
      expect(list.length, 10);
      expect(list.first.name, '地点5');

      await LocationSearchHistory.clear();
      expect(await LocationSearchHistory.load(), isEmpty);
    });

    testWidgets('LocationSearchPage(forHome: true) 展示历史标签并弹出小地图确认抽屉', (tester) async {
      await LocationSearchHistory.record(
        AmapPoi(
          id: 'home_1',
          name: '望京SOHO',
          type: '商务住宅',
          typecode: '120302',
          address: '北京市朝阳区阜通东大街1号',
          location: '116.4810,39.9967',
          city: '北京',
          district: '朝阳区',
          lat: 39.9967,
          lng: 116.4810,
        ),
      );

      Location? picked;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  picked = await Navigator.push<Location>(
                    ctx,
                    MaterialPageRoute<Location>(
                      builder: (_) => const LocationSearchPage(
                        forHome: true,
                        enableMapTiles: false,
                      ),
                    ),
                  );
                },
                child: const Text('打开选家'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开选家'));
      await tester.pumpAndSettle();

      expect(find.text('最近选择'), findsOneWidget);
      expect(find.text('望京SOHO · 北京'), findsOneWidget);

      await tester.tap(find.text('望京SOHO · 北京'));
      await tester.pumpAndSettle();

      expect(find.text('拖动地图可精确微调家门口位置'), findsOneWidget);
      expect(find.byKey(const Key('confirmPickLocationBtn')), findsOneWidget);
      expect(find.text('设为我的家'), findsOneWidget);

      await tester.tap(find.byKey(const Key('confirmPickLocationBtn')));
      await tester.pumpAndSettle();

      expect(picked, isNotNull);
      expect(picked!.name, '望京SOHO');
      expect(picked!.type, LocationType.home);
      expect(picked!.latitude, closeTo(39.9967, 0.0001));
    });
  });
}
