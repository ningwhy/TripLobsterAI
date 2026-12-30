import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner/models/trip_models.dart';
import 'package:trip_planner/widgets/timeline/transport_edge_sheet.dart';

void main() {
  group('JSON 数值容错与反序列化', () {
    test('Location.fromJson 与 Transport.fromJson 接收整数经纬度/浮点耗时不抛异常', () {
      final loc = Location.fromJson({
        'id': 'loc-int',
        'name': '北京天安门',
        'address': '东城区',
        'latitude': 40,
        'longitude': 116,
        'type': 'attraction',
        'stayMinutes': 90.0,
        'transportMinutes': 25.0,
        'transport': {
          'type': 'taxi',
          'scope': 'intraCity',
          'isFixed': true,
          'durationMinutes': 25.0,
          'distance': 12500,
          'price': 0,
          'walkingMeters': 120.0,
          'transitCost': 5,
          'taxiCost': 42,
          'routeSummary': '打车约12.5公里',
        },
      });

      expect(loc.latitude, 40.0);
      expect(loc.longitude, 116.0);
      expect(loc.stayMinutes, 90);
      expect(loc.transportMinutes, 25);
      expect(loc.transport?.type, TransportType.taxi);
      expect(loc.transport?.isFixed, isTrue);
      expect(loc.transport?.durationMinutes, 25);
      expect(loc.transport?.taxiCost, 42.0);
      expect(loc.transport?.transitCost, 5.0);
      expect(loc.transport?.walkingMeters, 120);
      expect(loc.transport?.routeSummary, '打车约12.5公里');
    });

    test('TripDay.fromJson 接收浮点 dayNumber 不抛异常', () {
      final day = TripDay.fromJson({
        'id': 'd1',
        'date': '2026-05-02T00:00:00.000',
        'dayNumber': 1.0,
        'locations': [],
      });
      expect(day.dayNumber, 1);
    });
  });

  group('TransportEdgeSheet 同城交通方式实时切换', () {
    testWidgets('从地铁切换为打车后拉取新耗时/费用并保留 isFixed=true 与 routeSummary', (tester) async {
      final prev = Location(
        id: 'p1',
        name: '广州塔',
        address: '海珠区',
        city: '广州',
        latitude: 23.1065,
        longitude: 113.3245,
        type: LocationType.attraction,
        leaveTime: '15:00',
      );
      final target = Location(
        id: 'p2',
        name: '广州长隆野生动物世界',
        address: '番禺区',
        city: '广州',
        latitude: 23.0056,
        longitude: 113.3292,
        type: LocationType.attraction,
        transportMinutes: 52,
        transport: Transport(
          type: TransportType.subway,
          scope: TransportScope.intraCity,
          durationMinutes: 52,
          distance: 15200,
          routeSummary: '地铁3号线 · 票价¥5',
          transitCost: 5,
        ),
      );

      TransportEdgeEditResult? popped;
      TransportType? requestedVehicle;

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
                      targetLocation: target,
                      previousLocation: prev,
                      edgeRouteFetcher: ({
                        required from,
                        required to,
                        required vehicle,
                        departureTime,
                      }) async {
                        requestedVehicle = vehicle;
                        return Transport(
                          type: vehicle,
                          scope: TransportScope.intraCity,
                          isFixed: true,
                          estimated: false,
                          durationMinutes: 24,
                          distance: 14800,
                          routeSummary: '打车约14.8公里',
                          taxiCost: 46,
                        );
                      },
                    ),
                  );
                },
                child: const Text('编辑交通线'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('编辑交通线'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('🚕 打车'));
      await tester.pumpAndSettle();

      expect(requestedVehicle, TransportType.taxi);
      expect(find.textContaining('打车约14.8公里'), findsOneWidget);
      expect(find.textContaining('约¥46'), findsOneWidget);

      await tester.tap(find.text('保存交通方式'));
      await tester.pumpAndSettle();

      expect(popped, isNotNull);
      expect(popped!.transport.type, TransportType.taxi);
      expect(popped!.transport.isFixed, isTrue);
      expect(popped!.transport.durationMinutes, 24);
      expect(popped!.transport.routeSummary, '打车约14.8公里');
      expect(popped!.transport.taxiCost, 46.0);
    });
  });
}
