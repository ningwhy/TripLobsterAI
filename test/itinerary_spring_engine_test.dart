import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner/models/trip_models.dart';
import 'package:trip_planner/utils/itinerary_spring_engine.dart';
import 'package:trip_planner/widgets/timeline/spring_pace_sheet.dart';

void main() {
  TripDay buildPurePlayDay() => TripDay(
        date: DateTime(2027, 1, 15),
        dayNumber: 2,
        locations: [
          Location(
            id: 'h-start',
            name: '上海和平饭店',
            address: '南京东路',
            type: LocationType.hotel,
            boundaryRole: 'dayStart',
            stayMinutes: 0,
            arrivalTime: '09:00',
            leaveTime: '09:00',
          ),
          Location(
            id: 'a-museum',
            name: '上海博物院',
            address: '人民大道',
            type: LocationType.attraction,
            stayMinutes: 180,
            arrivalTime: '09:20',
            leaveTime: '12:20',
            transport: Transport(
              type: TransportType.subway,
              scope: TransportScope.intraCity,
              durationMinutes: 20,
              departureTime: '09:00',
              arrivalTime: '09:20',
            ),
            transportMinutes: 20,
          ),
          Location(
            id: 'f-tea',
            name: '阿嬷手作(新天地店)',
            address: '新天地',
            type: LocationType.restaurant,
            stayMinutes: 30,
            arrivalTime: '12:35',
            leaveTime: '13:05',
            transport: Transport(
              type: TransportType.taxi,
              scope: TransportScope.intraCity,
              durationMinutes: 15,
              departureTime: '12:20',
              arrivalTime: '12:35',
            ),
            transportMinutes: 15,
          ),
          Location(
            id: 'a-bell',
            name: '外滩钟楼',
            address: '外滩',
            type: LocationType.attraction,
            stayMinutes: 40,
            arrivalTime: '13:20',
            leaveTime: '14:00',
            transport: Transport(
              type: TransportType.subway,
              scope: TransportScope.intraCity,
              durationMinutes: 15,
              departureTime: '13:05',
              arrivalTime: '13:20',
            ),
            transportMinutes: 15,
          ),
          Location(
            id: 'f-dinner',
            name: '老正兴菜馆',
            address: '福州路',
            type: LocationType.restaurant,
            stayMinutes: 75,
            arrivalTime: '14:10',
            leaveTime: '15:25',
            transport: Transport(
              type: TransportType.walk,
              scope: TransportScope.intraCity,
              durationMinutes: 10,
              departureTime: '14:00',
              arrivalTime: '14:10',
            ),
            transportMinutes: 10,
          ),
        ],
      );

  group('ItinerarySpringEngine 经验时长原型与弹簧伸缩', () {
    test('各类型停留点命中对应经验时长区间', () {
      expect(
        ItinerarySpringEngine.profileFor(
          Location(name: '阿嬷手作(迪士尼小镇店)', address: '', type: LocationType.restaurant),
        ).normalMinutes,
        30,
      );
      expect(
        ItinerarySpringEngine.profileFor(
          Location(name: '迪士尼小镇钟楼', address: '', type: LocationType.attraction),
        ).normalMinutes,
        40,
      );
      expect(
        ItinerarySpringEngine.profileFor(
          Location(name: '故宫博物院', address: '', type: LocationType.attraction),
        ).normalMinutes,
        180,
      );
      expect(
        ItinerarySpringEngine.profileFor(
          Location(name: '上海迪士尼度假区', address: '', type: LocationType.attraction),
        ).normalMinutes,
        360,
      );
      expect(
        ItinerarySpringEngine.profileFor(
          Location(name: '老正兴菜馆', address: '', type: LocationType.restaurant),
        ).normalMinutes,
        75,
      );
    });

    test('压紧(-1.0) < 标准(0.0) < 拉开(+1.0)，物理路程保持刚性不变且零缝隙闭合', () {
      final day = buildPurePlayDay();
      final tight = ItinerarySpringEngine.previewDaySpring(day, -1.0);
      final normal = ItinerarySpringEngine.previewDaySpring(day, 0.0);
      final relaxed = ItinerarySpringEngine.previewDaySpring(day, 1.0);

      expect(tight.totalStayMinutes, lessThan(normal.totalStayMinutes));
      expect(normal.totalStayMinutes, lessThan(relaxed.totalStayMinutes));
      expect(tight.totalTransitMinutes, 60);
      expect(normal.totalTransitMinutes, 60);
      expect(relaxed.totalTransitMinutes, 60);

      // 实际应用到 day 并校验零缝隙
      ItinerarySpringEngine.applySpringToDay(day, 1.0);
      expect(day.locations[1].transport?.durationMinutes, 20);
      expect(day.locations[0].leaveTime, day.locations[1].transport?.departureTime);
      expect(day.locations[1].arrivalTime, day.locations[1].transport?.arrivalTime);
      expect(day.locations[2].transport?.departureTime, day.locations[1].leaveTime);
      expect(day.locations[3].transport?.departureTime, day.locations[2].leaveTime);
    });

    test('早晨去程固定航班：拉开弹簧倒推家出发时刻，航班时刻刚性锁定', () {
      final day = TripDay(
        date: DateTime(2027, 1, 14),
        dayNumber: 1,
        locations: [
          Location(id: 'home', name: '家', address: '', type: LocationType.home, boundaryRole: 'dayStart', stayMinutes: 0, arrivalTime: '08:10', leaveTime: '08:10'),
          Location(
            id: 'pek',
            name: '北京首都国际机场',
            address: '',
            type: LocationType.transport,
            hubKind: 'airport',
            stayMinutes: 120,
            arrivalTime: '09:30',
            leaveTime: '11:30',
            transport: Transport(type: TransportType.taxi, scope: TransportScope.intraCity, durationMinutes: 80, departureTime: '08:10', arrivalTime: '09:30'),
            transportMinutes: 80,
          ),
          Location(
            id: 'pvg',
            name: '上海浦东国际机场',
            address: '',
            type: LocationType.transport,
            hubKind: 'airport',
            stayMinutes: 45,
            arrivalTime: '13:50',
            leaveTime: '14:35',
            transport: Transport(type: TransportType.flight, scope: TransportScope.intercity, flightNumber: 'CZ8887', departureTime: '11:30', arrivalTime: '13:50', durationMinutes: 140, isFixed: true),
          ),
          Location(
            id: 'town',
            name: '迪士尼小镇',
            address: '',
            type: LocationType.shopping,
            stayMinutes: 90,
            arrivalTime: '15:25',
            leaveTime: '16:55',
            transport: Transport(type: TransportType.subway, scope: TransportScope.intraCity, durationMinutes: 50, departureTime: '14:35', arrivalTime: '15:25'),
            transportMinutes: 50,
          ),
        ],
      );

      ItinerarySpringEngine.applySpringToDay(day, 1.0);
      // 11:30 - 150(候机舒展上限) - 80(固定车程) = 07:40
      expect(day.locations[0].leaveTime, '07:40');
      expect(day.locations[1].leaveTime, '11:30');
      expect(day.locations[2].arrivalTime, '13:50');
      expect(day.locations[2].stayMinutes, 60);
      expect(day.locations[3].stayMinutes, 150);
      expect(day.locations[3].arrivalTime, '15:40');
    });

    test('傍晚返程固定航班：拉到躺平自动保护候乘安全底线不误机', () {
      final day = TripDay(
        date: DateTime(2027, 1, 18),
        dayNumber: 5,
        locations: [
          Location(id: 'a1', name: '上海博物院', address: '', type: LocationType.attraction, stayMinutes: 180, arrivalTime: '09:00', leaveTime: '12:00'),
          Location(
            id: 'a2',
            name: '迪士尼小镇',
            address: '',
            type: LocationType.shopping,
            stayMinutes: 90,
            arrivalTime: '12:30',
            leaveTime: '14:00',
            transport: Transport(type: TransportType.subway, scope: TransportScope.intraCity, durationMinutes: 30),
            transportMinutes: 30,
          ),
          Location(
            id: 'pvg',
            name: '上海浦东国际机场',
            address: '',
            type: LocationType.transport,
            hubKind: 'airport',
            stayMinutes: 120,
            arrivalTime: '13:20',
            leaveTime: '15:20',
            transport: Transport(type: TransportType.taxi, scope: TransportScope.intraCity, durationMinutes: 40),
            transportMinutes: 40,
          ),
          Location(
            id: 'pek',
            name: '北京首都国际机场',
            address: '',
            type: LocationType.transport,
            hubKind: 'airport',
            stayMinutes: 45,
            arrivalTime: '17:40',
            leaveTime: '18:25',
            transport: Transport(type: TransportType.flight, scope: TransportScope.intercity, flightNumber: 'CA1502', departureTime: '15:20', arrivalTime: '17:40', durationMinutes: 140, isFixed: true),
          ),
        ],
      );

      final summary = ItinerarySpringEngine.applySpringToDay(day, 1.0);
      expect(summary.guardNote, isNotNull);
      expect(day.locations[2].leaveTime, '15:20');
      expect(day.locations[2].stayMinutes, greaterThanOrEqualTo(45));
      expect(day.locations[3].arrivalTime, '17:40');
    });
  });

  testWidgets('SpringPaceSheet 点击「躺平」实时延后结束时间并可一键应用', (tester) async {
    final day = buildPurePlayDay();
    final trip = Trip(
      name: '弹簧测试',
      startDate: DateTime(2027, 1, 15),
      endDate: DateTime(2027, 1, 15),
      days: [day],
    );
    var applied = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SpringPaceSheet(
            trip: trip,
            activeDayIndex: 0,
            onApplied: () => applied = true,
          ),
        ),
      ),
    );

    await tester.tap(find.text('急行军'));
    await tester.pumpAndSettle();
    expect(find.text('第 2 天应用「急行军」'), findsOneWidget);

    await tester.tap(find.text('躺平'));
    await tester.pumpAndSettle();
    expect(find.text('第 2 天应用「躺平度假」'), findsOneWidget);

    await tester.tap(find.text('第 2 天应用「躺平度假」'));
    await tester.pumpAndSettle();

    expect(applied, isTrue);
    expect(day.locations[0].leaveTime, '10:00');
    expect(day.locations[2].stayMinutes, 60); // 阿嬷手作躺平上限 60分
    expect(day.locations[3].stayMinutes, 75); // 外滩钟楼躺平上限 75分
  });
}
