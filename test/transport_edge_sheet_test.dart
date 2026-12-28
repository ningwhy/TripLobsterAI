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

      await tester.tap(find.text('选定 HO1252 并更新时刻'));
      await tester.pumpAndSettle();

      expect(savedNo, 'HO1252');
      expect(popped?.savedToCatalog, isTrue);
      expect(popped?.transport.durationMinutes, 140);
    });
  });
}
