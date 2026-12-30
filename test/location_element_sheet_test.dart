import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner/models/trip_models.dart';
import 'package:trip_planner/utils/element_timeline_engine.dart';
import 'package:trip_planner/widgets/timeline/location_card.dart';
import 'package:trip_planner/widgets/timeline/location_element_sheet.dart';

void main() {
  testWidgets('LocationCard concise 酒店显示「住 · 连住」而非「玩 10小时」', (tester) async {
    final hotel = Location(
      name: '上海西岸美高梅酒店',
      address: '云锦路',
      type: LocationType.hotel,
      stayMinutes: 600,
      stayNote: '连住',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LocationCard(
            location: hotel,
            concise: true,
            showPrice: false,
            onTap: () {},
            onOta: () {},
            onEditStay: () {},
            onRemove: () {},
          ),
        ),
      ),
    );
    expect(find.text('住 · 连住'), findsOneWidget);
    expect(find.textContaining('玩 10小时'), findsNothing);
  });

  testWidgets('规划态下 LocationCard 不展示残留的真实打卡条', (tester) async {
    final loc = Location(
      id: 'p-plan',
      name: '迪士尼小镇钟楼',
      address: '迪士尼小镇',
      type: LocationType.attraction,
      stayMinutes: 75,
      arrivalTime: '17:34',
      leaveTime: '18:49',
      actualArrivalTime: '20:42',
      actualTimeSource: ActualTimeSource.gps,
    );
    final day = TripDay(date: DateTime(2027, 1, 14), dayNumber: 1, locations: [loc]);
    final view = ElementTimelineEngine.buildDayTimeline(day).pointViewFor(loc.id);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LocationCard(
            location: loc,
            concise: true,
            showPrice: false,
            dualTrackView: view,
            isLiveMode: false,
            isMemoryMode: false,
            onTap: () {},
            onOta: () {},
            onEditStay: () {},
            onRemove: () {},
          ),
        ),
      ),
    );
    expect(find.textContaining('20:42'), findsNothing);
    expect(find.textContaining('位置感知'), findsNothing);
  });

  testWidgets('交通枢纽弹窗：无票务/取票码/美团携程，展示候乘时长与关联班次入口', (tester) async {
    final hub = Location(
      id: 'hub-pek',
      name: '北京首都国际机场',
      address: '首都机场路11号',
      city: '北京',
      type: LocationType.transport,
      hubKind: 'airport',
      arrivalTime: '09:30',
      leaveTime: '11:30',
      stayMinutes: 120,
      isAutoAdded: true,
    );
    var saved = 0;
    var openedEdge = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LocationElementSheet(
            location: hub,
            onSaveChanged: () => saved++,
            onNav: () {},
            onCtrip: () {},
            onMeituan: () {},
            onEditStay: () {},
            onMoveDay: () {},
            onRemove: () {},
            onManualCost: () {},
            onOpenDayGuide: () {},
            onOpenPhotos: () {},
            linkedTransportLabel: '切换关联飞机 CZ8887',
            onEditLinkedTransport: () => openedEdge++,
          ),
        ),
      ),
    );

    expect(find.text('机场枢纽'), findsOneWidget);
    expect(find.text('09:30 到场  →  11:30 出发'), findsOneWidget);
    expect(find.text('预留候乘 2小时'), findsOneWidget);
    expect(find.text('切换关联飞机 CZ8887'), findsOneWidget);
    expect(find.text('高德导航'), findsOneWidget);

    // 严禁在交通枢纽出现票务 / 取票码 / 美团 / 携程
    expect(find.text('票务'), findsNothing);
    expect(find.textContaining('取票码'), findsNothing);
    expect(find.textContaining('美团'), findsNothing);
    expect(find.textContaining('携程'), findsNothing);

    await tester.tap(find.text('1小时30分'));
    await tester.pump();
    expect(hub.stayMinutes, 90);
    expect(hub.arrivalTime, '10:00');
    expect(saved, 1);

    await tester.tap(find.text('切换关联飞机 CZ8887'));
    await tester.pump();
    expect(openedEdge, 1);
  });

  testWidgets('餐饮弹窗：无票务/取票码，展示导航、美团点评、记消费', (tester) async {
    final food = Location(
      id: 'food-1',
      name: '阿嬷手作(迪士尼小镇店)',
      address: '迪士尼小镇',
      city: '上海',
      type: LocationType.restaurant,
      openTime: '10:00',
      closeTime: '22:00',
      cost: '27',
      stayMinutes: 60,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LocationElementSheet(
            location: food,
            onSaveChanged: () {},
            onNav: () {},
            onCtrip: () {},
            onMeituan: () {},
            onEditStay: () {},
            onMoveDay: () {},
            onRemove: () {},
            onManualCost: () {},
            onOpenDayGuide: () {},
            onOpenPhotos: () {},
          ),
        ),
      ),
    );

    expect(find.text('美食'), findsOneWidget);
    expect(find.text('高德导航'), findsOneWidget);
    expect(find.text('美团 / 点评'), findsOneWidget);
    expect(find.text('记消费'), findsOneWidget);
    expect(find.textContaining('取票码'), findsNothing);
    expect(find.text('待订'), findsNothing);
  });

  testWidgets('景点弹窗：渐进式展开（点「已订」才显示取票码），展示营业提示与相册数', (tester) async {
    final loc = Location(
      id: 'loc-disney',
      name: '上海迪士尼度假区',
      address: '川沙新镇',
      city: '上海',
      type: LocationType.attraction,
      openTime: '08:30',
      closeTime: '21:30',
      photoIds: const ['p1', 'p2'],
    );
    var savedCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LocationElementSheet(
            location: loc,
            onSaveChanged: () => savedCount++,
            onNav: () {},
            onCtrip: () {},
            onMeituan: () {},
            onEditStay: () {},
            onMoveDay: () {},
            onRemove: () {},
            onManualCost: () {},
            onOpenDayGuide: () {},
            onOpenPhotos: () {},
          ),
        ),
      ),
    );

    // 初始待订态：不展示取票码输入框，展示购票入口与营业提醒
    expect(find.text('取票码 / 确认号'), findsNothing);
    expect(find.text('携程看门票'), findsOneWidget);
    expect(find.textContaining('08:30–21:30'), findsOneWidget);
    expect(find.text('相册 2'), findsOneWidget);

    // 切到已订 → 展开取票码输入并回写
    await tester.tap(find.text('已订'));
    await tester.pump();
    expect(loc.bookingStatus, 'booked');
    expect(savedCount, 1);

    await tester.enterText(find.widgetWithText(TextField, '取票码 / 确认号'), 'SH8888');
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(loc.voucherCode, 'SH8888');
  });
}
