import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner/models/trip_models.dart';
import 'package:trip_planner/services/price_source.dart';
import 'package:trip_planner/utils/booking_manifest.dart';
import 'package:trip_planner/utils/cost_aggregator.dart';

void main() {
  Trip buildSampleTrip() {
    return Trip(
      id: 'trip-b1',
      name: '北京-威海3日',
      startDate: DateTime(2026, 10, 1),
      endDate: DateTime(2026, 10, 3),
      adults: 2,
      children: 1,
      rooms: 1,
      roomType: RoomType.family,
      homeLocation: HomeLocation(name: '家', address: '北京', city: '北京'),
      days: [
        TripDay(
          date: DateTime(2026, 10, 1),
          dayNumber: 1,
          locations: [
            Location(
              id: 'dep-hub',
              name: '北京南站',
              address: '丰台区',
              city: '北京',
              type: LocationType.transport,
            ),
            Location(
              id: 'arr-hub',
              name: '威海站',
              address: '环翠区',
              city: '威海',
              type: LocationType.transport,
              transport: Transport(
                type: TransportType.highSpeedTrain,
                scope: TransportScope.intercity,
                departureTime: '08:00',
                arrivalTime: '13:15',
                estimated: true,
              ),
            ),
            Location(
              id: 'att-1',
              name: '威海博物馆',
              address: '威海市',
              city: '威海',
              type: LocationType.attraction,
            ),
            Location(
              id: 'h-1',
              name: '那香海温德姆花园酒店',
              address: '荣成那香海',
              city: '威海',
              type: LocationType.hotel,
            ),
          ],
        ),
        TripDay(
          date: DateTime(2026, 10, 2),
          dayNumber: 2,
          locations: [
            Location(
              id: 'att-2',
              name: '刘公岛',
              address: '威海市',
              city: '威海',
              type: LocationType.attraction,
            ),
            Location(
              id: 'h-2',
              name: '那香海温德姆花园酒店',
              address: '荣成那香海',
              city: '威海',
              type: LocationType.hotel,
              stayNote: '连住',
            ),
          ],
        ),
        TripDay(
          date: DateTime(2026, 10, 3),
          dayNumber: 3,
          locations: [
            Location(
              id: 'h-3',
              name: '济南泉城酒店',
              address: '济南市',
              city: '济南',
              type: LocationType.hotel,
            ),
          ],
        ),
      ],
    );
  }

  group('BookingManifestBuilder 一站式票务与连住合并', () {
    test('连续2晚同一家酒店自动合并为1笔2晚订单，异城酒店独立', () {
      final trip = buildSampleTrip();
      final m = BookingManifestBuilder.build(trip);

      expect(m.transports.length, 1);
      expect(m.transports.single.depCity, '北京');
      expect(m.transports.single.arrCity, '威海');
      expect(m.transports.single.peopleCount, 3);

      expect(m.hotels.length, 2);
      expect(m.hotels.first.name, '那香海温德姆花园酒店');
      expect(m.hotels.first.nights, 2);
      expect(m.hotels.first.isConsecutiveStay, isTrue);
      expect(m.hotels.first.checkIn, '2026-10-01');
      expect(m.hotels.first.checkOut, '2026-10-03');
      expect(m.hotels.last.nights, 1);

      expect(m.tickets.length, 2);
      expect(m.tickets.first.reservationHint, isNotNull);
    });

    test('applyHotelVoucher：连住实付总额只落首晚，CostAggregator 全程绝不双计', () {
      final trip = buildSampleTrip();
      final m = BookingManifestBuilder.build(trip);

      BookingManifestBuilder.applyHotelVoucher(
        trip,
        m.hotels.first,
        status: BookingItemStatus.booked,
        voucherCode: 'WYND-888',
        totalManualCost: 1160,
      );

      // 两晚都携带入住确认号，但只有首晚有 manualCost=1160
      final h1 = trip.days[0].locations.last;
      final h2 = trip.days[1].locations.last;
      expect(h1.voucherCode, 'WYND-888');
      expect(h2.voucherCode, 'WYND-888');
      expect(h1.manualCost, 1160);
      expect(h2.manualCost, isNull);

      const src = AmapReferencePriceSource();
      final day1Cost = CostAggregator.aggregateDay(trip.days[0], trip, const {}, src);
      final day2Cost = CostAggregator.aggregateDay(trip.days[1], trip, const {}, src);
      expect(day1Cost.low + day2Cost.low, 1160);
    });

    test('applyTransitVoucherAndSchedule：填入真实班次时刻后自动锚定 isFixed=true', () {
      final trip = buildSampleTrip();
      final changed = BookingManifestBuilder.applyTransitVoucherAndSchedule(
        trip,
        'arr-hub',
        status: BookingItemStatus.booked,
        flightNumber: 'g1087',
        departureTime: '08:30',
        arrivalTime: '13:45',
        totalManualCost: 980,
        voucherCode: '12306-EC99',
      );

      expect(changed, isTrue);
      final arrLoc = trip.days[0].locations[1];
      expect(arrLoc.transport!.flightNumber, 'G1087');
      expect(arrLoc.transport!.isFixed, isTrue);
      expect(arrLoc.transport!.estimated, isFalse);
      expect(arrLoc.transport!.durationMinutes, 315);
      expect(arrLoc.voucherCode, '12306-EC99');
      expect(arrLoc.manualCost, 980);
    });

    test('次晨 dayStart 酒店出发镜像节点不重复生成订单、不双计金额', () {
      final trip = buildSampleTrip();
      // 在 Day 2 头部插入 Day 1 酒店的 dayStart 出发镜像（stay=0）
      trip.days[1].locations.insert(
        0,
        Location(
          id: 'h1-morning',
          name: '那香海温德姆花园酒店',
          address: '环海路',
          city: '威海',
          type: LocationType.hotel,
          stayMinutes: 0,
          boundaryRole: 'dayStart',
          manualCost: 9999, // 即使误填也必须被 CostAggregator 跳过
          isAutoAdded: true,
        ),
      );
      // 在 Day 3 头部插入 Day 2 酒店的 dayStart 出发镜像
      trip.days[2].locations.insert(
        0,
        Location(
          id: 'h2-morning',
          name: '那香海温德姆花园酒店',
          address: '环海路',
          city: '威海',
          type: LocationType.hotel,
          stayMinutes: 0,
          boundaryRole: 'dayStart',
          isAutoAdded: true,
        ),
      );

      final m = BookingManifestBuilder.build(trip);
      expect(m.hotels.length, 2);
      expect(m.hotels.first.nights, 2);
      expect(m.hotels.last.nights, 1);

      const src = AmapReferencePriceSource();
      final d2Cost = CostAggregator.aggregateDay(trip.days[1], trip, const {}, src);
      expect(d2Cost.low, 0);
    });
  });
}
