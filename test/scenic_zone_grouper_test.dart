import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:trip_planner/models/trip_models.dart';
import 'package:trip_planner/pages/trip_preview_page.dart';
import 'package:trip_planner/pages/zone_play_plan_page.dart';
import 'package:trip_planner/providers/trip_provider.dart';
import 'package:trip_planner/services/storage_service.dart';
import 'package:trip_planner/utils/itinerary_checker.dart';
import 'package:trip_planner/utils/scenic_zone_grouper.dart';
import 'package:trip_planner/widgets/timeline/day_strip.dart';
import 'package:trip_planner/widgets/timeline/scenic_zone_card.dart';

class _FakeTripProvider extends TripProvider {
  _FakeTripProvider() : super(StorageService());
  Trip? saved;
  @override
  Future<void> updateTrip(Trip trip) async {
    saved = trip;
  }
}

void main() {
  ItinerarySlot slotOf(
    Location loc, {
    int? arr,
    int? leave,
  }) =>
      ItinerarySlot(
        location: loc,
        timeReliable: arr != null && leave != null,
        sourceWrapped: false,
        arrival: arr,
        leave: leave,
      );

  test('同景点区域合并：阿嬷手作+迪士尼小镇钟楼+重复阿嬷手作合并为 1 组并标出重复', () {
    final pvg = Location(id: 'h1', name: '上海浦东国际机场', address: '浦东', type: LocationType.transport, stayMinutes: 45);
    final a1 = Location(
      id: 'f1',
      name: '阿嬷手作(迪士尼小镇店)',
      address: '迪士尼小镇',
      type: LocationType.restaurant,
      stayMinutes: 60,
      transport: Transport(type: TransportType.subway, scope: TransportScope.intraCity, durationMinutes: 116),
    );
    final bell = Location(
      id: 'a1',
      name: '迪士尼小镇钟楼',
      address: '迪士尼小镇',
      type: LocationType.attraction,
      stayMinutes: 75,
      transport: Transport(type: TransportType.walk, scope: TransportScope.intraCity, durationMinutes: 3),
    );
    final a2 = Location(
      id: 'f2',
      name: '阿嬷手作(迪士尼小镇店)',
      address: '迪士尼小镇',
      type: LocationType.restaurant,
      stayMinutes: 60,
      transport: Transport(type: TransportType.walk, scope: TransportScope.intraCity, durationMinutes: 3),
    );
    final hotel = Location(id: 'ht1', name: '上海西岸美高梅酒店', address: '云锦路', type: LocationType.hotel, stayMinutes: 600);

    final entries = groupDaySlotsByScenicZone([
      slotOf(pvg, arr: 830, leave: 875),
      slotOf(a1, arr: 991, leave: 1051),
      slotOf(bell, arr: 1054, leave: 1129),
      slotOf(a2, arr: 1132, leave: 1192),
      slotOf(hotel, arr: 1244, leave: 1844),
    ]);

    expect(entries.length, 3);
    expect(entries[0], isA<SingleSlotEntry>());
    expect(entries[1], isA<ScenicZoneGroup>());
    expect(entries[2], isA<SingleSlotEntry>());

    final group = entries[1] as ScenicZoneGroup;
    expect(group.title, '迪士尼小镇');
    expect(group.slots.length, 3);
    expect(group.hasDuplicateStops, isTrue);
    expect(group.uniqueSpotShortNames, ['阿嬷手作', '迪士尼小镇钟楼']);
    expect(group.incomingTransport?.type, TransportType.subway);
  });

  test('不同区域站点不会被错误合并', () {
    final bund = Location(id: 'b', name: '外滩', address: '中山东一路', type: LocationType.attraction, stayMinutes: 90);
    final jingan = Location(
      id: 'j',
      name: '静安寺',
      address: '南京西路',
      type: LocationType.attraction,
      stayMinutes: 60,
      transport: Transport(type: TransportType.subway, scope: TransportScope.intraCity, durationMinutes: 25),
    );
    final entries = groupDaySlotsByScenicZone([
      slotOf(bund, arr: 600, leave: 690),
      slotOf(jingan, arr: 715, leave: 775),
    ]);
    expect(entries.length, 2);
    expect(entries.every((e) => e is SingleSlotEntry), isTrue);
  });

  testWidgets('ScenicZoneCard 点击进入二级页 ZonePlayPlanPage 并支持一键合并去重', (tester) async {
    final fakeProvider = _FakeTripProvider();
    final day = TripDay(
      date: DateTime(2027, 1, 14),
      dayNumber: 1,
      locations: [
        Location(id: 'f1', name: '阿嬷手作(迪士尼小镇店)', address: '迪士尼小镇', type: LocationType.restaurant, stayMinutes: 60, arrivalTime: '16:31', leaveTime: '17:31'),
        Location(id: 'a1', name: '迪士尼小镇钟楼', address: '迪士尼小镇', type: LocationType.attraction, stayMinutes: 75, arrivalTime: '17:34', leaveTime: '18:49', transport: Transport(type: TransportType.walk, scope: TransportScope.intraCity, durationMinutes: 3)),
        Location(id: 'f2', name: '阿嬷手作(迪士尼小镇店)', address: '迪士尼小镇', type: LocationType.restaurant, stayMinutes: 60, arrivalTime: '18:52', leaveTime: '19:52', transport: Transport(type: TransportType.walk, scope: TransportScope.intraCity, durationMinutes: 3)),
      ],
    );
    final trip = Trip(
      name: '上海测试',
      startDate: DateTime(2027, 1, 14),
      endDate: DateTime(2027, 1, 15),
      days: [day],
    );
    final check = checkItineraryDay(day);
    final group = groupDaySlotsByScenicZone(check.slots).first as ScenicZoneGroup;

    await tester.pumpWidget(
      ChangeNotifierProvider<TripProvider>.value(
        value: fakeProvider,
        child: MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ScenicZoneCard(
                group: group,
                arrivalText: '16:31',
                leaveText: '19:52',
                onTap: () => Navigator.push(
                  ctx,
                  MaterialPageRoute(
                    builder: (_) => ZonePlayPlanPage(
                      trip: trip,
                      dayIndex: 0,
                      zoneKey: group.zoneKey,
                      initialTitle: group.title,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('迪士尼小镇'), findsOneWidget);
    expect(find.text('含 2 处'), findsOneWidget);
    expect(find.text('区域游玩方案'), findsOneWidget);

    await tester.tap(find.text('区域游玩方案'));
    await tester.pumpAndSettle();

    expect(find.text('发现相同店名重复安排'), findsOneWidget);
    await tester.tap(find.text('一键合并去重'));
    await tester.pumpAndSettle();

    expect(trip.days[0].locations.length, 2);
    expect(find.text('发现相同店名重复安排'), findsNothing);
    expect(fakeProvider.saved, isNotNull);
  });

  testWidgets('TripPreviewPage 点击顶部 D5 后滚动到第 5 天并保持 D5 高亮', (tester) async {
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeProvider = _FakeTripProvider();
    final days = List<TripDay>.generate(5, (d) {
      final date = DateTime(2027, 1, 14 + d);
      return TripDay(
        date: date,
        dayNumber: d + 1,
        locations: [
          for (var k = 0; k < 4; k++)
            Location(
              id: 'd${d}_l$k',
              name: '第${d + 1}天景点${k + 1}',
              address: '测试路${k + 1}号',
              city: '上海',
              type: LocationType.attraction,
              stayMinutes: 90,
              arrivalTime: '${(9 + k * 2).toString().padLeft(2, '0')}:00',
              leaveTime: '${(10 + k * 2).toString().padLeft(2, '0')}:30',
            ),
        ],
      );
    });
    final trip = Trip(
      name: '5日跳转测试',
      startDate: DateTime(2027, 1, 14),
      endDate: DateTime(2027, 1, 18),
      days: days,
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<TripProvider>.value(
        value: fakeProvider,
        child: MaterialApp(home: TripPreviewPage(trip: trip)),
      ),
    );
    await tester.pumpAndSettle();

    final listScrollable = find.byType(ListView).first;
    final beforeOffset = tester.state<ScrollableState>(
      find.descendant(of: listScrollable, matching: find.byType(Scrollable)),
    ).position.pixels;
    expect(beforeOffset, 0);

    await tester.tap(find.text('D5'));
    await tester.pumpAndSettle();

    final afterOffset = tester.state<ScrollableState>(
      find.descendant(of: listScrollable, matching: find.byType(Scrollable)),
    ).position.pixels;
    expect(afterOffset, greaterThan(400));
    expect(find.textContaining('1月18日'), findsWidgets);

    final dayStrip = tester.widget<DayStrip>(find.byType(DayStrip));
    expect(dayStrip.activeIndex, 4);
  });
}
