import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner/models/schedule_option.dart';
import 'package:trip_planner/models/trip_models.dart';
import 'package:trip_planner/widgets/timeline/transport_edge_sheet.dart';

void main() {
  Location mkDepHub() => Location(
        id: 'hub-pek',
        name: '北京首都国际机场',
        address: '顺义区',
        city: '北京',
        type: LocationType.transport,
        hubKind: 'airport',
        arrivalTime: '06:30',
        leaveTime: '09:00',
        stayMinutes: 150,
      );

  Location mkArrHub() => Location(
        id: 'hub-pvg',
        name: '上海浦东国际机场',
        address: '浦东新区',
        city: '上海',
        type: LocationType.transport,
        hubKind: 'airport',
        arrivalTime: '11:25',
        leaveTime: '12:10',
        stayMinutes: 45,
        transport: Transport(
          type: TransportType.flight,
          scope: TransportScope.intercity,
          departureTime: '12:00',
          arrivalTime: '15:50',
          durationMinutes: 230,
        ),
      );

  final mockFlights = <ScheduleOption>[
    const ScheduleOption(
      id: 'flight:北京:上海:MU5104',
      vehicle: 'flight',
      fromCity: '北京',
      toCity: '上海',
      scheduleNo: 'MU5104',
      carrier: '东方航空',
      depHub: '首都T2',
      arrHub: '浦东T1',
      depTime: '09:00',
      arrTime: '11:25',
      durationMinutes: 145,
      hubMatched: true,
    ),
    const ScheduleOption(
      id: 'flight:北京:上海:CA1831',
      vehicle: 'flight',
      fromCity: '北京',
      toCity: '上海',
      scheduleNo: 'CA1831',
      carrier: '中国国航',
      depHub: '首都T3',
      arrHub: '浦东T2',
      depTime: '09:35',
      arrTime: '11:55',
      durationMinutes: 140,
      hubMatched: true,
    ),
  ];

  group('TransportEdgeSheet 可选航班选择与维护', () {
    testWidgets('打开即展示可选航班列表，点选 MU5104 后提交返回锁定航班号与时刻', (tester) async {
      TransportEdgeEditResult? popped;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  popped = await showModalBottomSheet<TransportEdgeEditResult>(
                    context: ctx,
                    isScrollControlled: true,
                    builder: (_) => TransportEdgeSheet(
                      targetLocation: mkArrHub(),
                      previousLocation: mkDepHub(),
                      fetcher: ({
                        required fromCity,
                        required toCity,
                        required vehicle,
                        depHub,
                        arrHub,
                        query,
                      }) async =>
                          mockFlights,
                    ),
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      expect(find.text('北京 → 上海'), findsOneWidget);
      expect(find.text('MU5104'), findsOneWidget);
      expect(find.text('09:00 → 11:25'), findsOneWidget);
      expect(find.text('匹配机场'), findsNWidgets(2));

      await tester.tap(find.text('MU5104'));
      await tester.pumpAndSettle();
      expect(find.text('选定 MU5104 并更新时刻'), findsOneWidget);

      await tester.tap(find.text('选定 MU5104 并更新时刻'));
      await tester.pumpAndSettle();

      expect(popped, isNotNull);
      expect(popped!.transport.flightNumber, 'MU5104');
      expect(popped!.departureTime, '09:00');
      expect(popped!.arrivalTime, '11:25');
      expect(popped!.transport.durationMinutes, 145);
      expect(popped!.transport.isFixed, isTrue);
    });

    testWidgets('无匹配航班时自动展开手动录入并支持同步保存到航班库', (tester) async {
      String? savedNo;
      TransportEdgeEditResult? popped;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  popped = await showModalBottomSheet<TransportEdgeEditResult>(
                    context: ctx,
                    isScrollControlled: true,
                    builder: (_) => TransportEdgeSheet(
                      targetLocation: mkArrHub(),
                      previousLocation: mkDepHub(),
                      fetcher: ({
                        required fromCity,
                        required toCity,
                        required vehicle,
                        depHub,
                        arrHub,
                        query,
                      }) async =>
                          const [],
                      saver: ({
                        required vehicle,
                        required fromCity,
                        required toCity,
                        required scheduleNo,
                        required depTime,
                        required arrTime,
                        carrier,
                        depHub,
                        arrHub,
                      }) async {
                        savedNo = scheduleNo;
                        return ScheduleOption(
                          id: 'user:$scheduleNo',
                          vehicle: vehicle,
                          fromCity: fromCity,
                          toCity: toCity,
                          scheduleNo: scheduleNo,
                          depTime: depTime,
                          arrTime: arrTime,
                          durationMinutes: 140,
                          source: 'user',
                        );
                      },
                    ),
                  );
                },
                child: const Text('打开空库'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开空库'));
      await tester.pumpAndSettle();

      expect(find.text('同步保存到航班库，下次直接选'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextField, '航班号 / 车次'), 'HO1252');
      await tester.enterText(find.widgetWithText(TextField, '出发 (HH:mm)'), '10:15');
      await tester.enterText(find.widgetWithText(TextField, '到达 (HH:mm)'), '12:35');
      await tester.pumpAndSettle();

      final submitBtn = find.text('选定 HO1252 并更新时刻');
      await tester.ensureVisible(submitBtn);
      await tester.pumpAndSettle();
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(savedNo, 'HO1252');
      expect(popped?.savedToCatalog, isTrue);
      expect(popped?.transport.durationMinutes, 140);
    });

    testWidgets('选择不同机场航班 CZ8887 时透传新起降枢纽坐标并更新航线里程', (tester) async {
      final czList = <ScheduleOption>[
        const ScheduleOption(
          id: 'flight:北京:上海:CZ8887',
          vehicle: 'flight',
          fromCity: '北京',
          toCity: '上海',
          scheduleNo: 'CZ8887',
          carrier: '南方航空',
          depHub: '大兴',
          arrHub: '浦东T2',
          depHubInfo: ScheduleHubInfo(
            name: '北京大兴国际机场',
            shortName: '大兴',
            city: '北京',
            address: '北京市大兴区榆垡镇苑景路',
            latitude: 39.5098,
            longitude: 116.4105,
            hubKind: 'airport',
          ),
          arrHubInfo: ScheduleHubInfo(
            name: '上海浦东国际机场T2',
            shortName: '浦东T2',
            city: '上海',
            address: '上海市浦东新区启航路300号',
            latitude: 31.1516,
            longitude: 121.8124,
            hubKind: 'airport',
          ),
          distanceKm: 1048,
          depTime: '11:30',
          arrTime: '13:50',
          durationMinutes: 140,
          hubMatched: false,
        ),
      ];

      TransportEdgeEditResult? popped;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  popped = await showModalBottomSheet<TransportEdgeEditResult>(
                    context: ctx,
                    isScrollControlled: true,
                    builder: (_) => TransportEdgeSheet(
                      targetLocation: mkArrHub(),
                      previousLocation: mkDepHub(),
                      fetcher: ({
                        required fromCity,
                        required toCity,
                        required vehicle,
                        depHub,
                        arrHub,
                        query,
                      }) async =>
                          czList,
                    ),
                  );
                },
                child: const Text('打开切机场'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开切机场'));
      await tester.pumpAndSettle();

      expect(find.text('将切换枢纽'), findsOneWidget);
      await tester.tap(find.text('CZ8887'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('选定 CZ8887 并更新时刻'));
      await tester.pumpAndSettle();

      expect(popped, isNotNull);
      expect(popped!.depHubInfo?.name, '北京大兴国际机场');
      expect(popped!.depHubInfo?.latitude, closeTo(39.5098, 0.001));
      expect(popped!.arrHubInfo?.name, '上海浦东国际机场T2');
      expect(popped!.transport.distance, 1048000);
    });
  });
}
