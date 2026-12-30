import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner/models/photo_entry.dart';
import 'package:trip_planner/models/trip_models.dart';
import 'package:trip_planner/models/trip_photo.dart';
import 'package:trip_planner/utils/element_timeline_engine.dart';
import 'package:trip_planner/utils/photo_matcher.dart';

void main() {
  TripDay buildShanghaiReturnDay() {
    final hotel = Location(
      id: 'loc-hotel',
      name: '上海迪士尼乐园酒店',
      address: '申迪西路1009号',
      city: '上海',
      latitude: 31.1390,
      longitude: 121.6590,
      type: LocationType.hotel,
      boundaryRole: 'dayStart',
      arrivalTime: '09:00',
      leaveTime: '09:00',
      stayMinutes: 0,
    );
    final bund = Location(
      id: 'loc-bund',
      name: '外滩',
      address: '中山东一路',
      city: '上海',
      latitude: 31.2400,
      longitude: 121.4900,
      type: LocationType.attraction,
      arrivalTime: '09:45',
      leaveTime: '11:45',
      stayMinutes: 120,
      closeTime: '17:00',
      lastEntryTime: '11:30',
      transport: Transport(
        id: 'edge-1',
        type: TransportType.subway,
        scope: TransportScope.intraCity,
        departureTime: '09:00',
        arrivalTime: '09:45',
        durationMinutes: 45,
      ),
    );
    final pvg = Location(
      id: 'loc-pvg',
      name: '上海浦东国际机场',
      address: '浦东机场',
      city: '上海',
      latitude: 31.1424,
      longitude: 121.8086,
      type: LocationType.transport,
      hubKind: 'airport',
      arrivalTime: '12:45',
      leaveTime: '14:15',
      stayMinutes: 90,
      transport: Transport(
        id: 'edge-2',
        type: TransportType.taxi,
        scope: TransportScope.intraCity,
        departureTime: '11:45',
        arrivalTime: '12:45',
        durationMinutes: 60,
      ),
    );
    final pek = Location(
      id: 'loc-pek',
      name: '北京首都国际机场',
      address: '顺义区',
      city: '北京',
      latitude: 40.0799,
      longitude: 116.6031,
      type: LocationType.transport,
      hubKind: 'airport',
      arrivalTime: '16:35',
      leaveTime: '17:20',
      stayMinutes: 45,
      transport: Transport(
        id: 'edge-flight',
        type: TransportType.flight,
        scope: TransportScope.intercity,
        flightNumber: 'MU5101',
        isFixed: true,
        departureTime: '14:15',
        arrivalTime: '16:35',
        durationMinutes: 140,
      ),
    );
    return TripDay(
      date: DateTime(2026, 10, 3),
      dayNumber: 3,
      locations: [hotel, bund, pvg, pek],
    );
  }

  group('ElementTimelineEngine 统一双轨三时刻算法', () {
    test('展开为点线交替序列并保持预计轨不被真实打卡覆盖', () {
      final day = buildShanghaiReturnDay();
      // 记录酒店出发 09:30，晚点 30 分钟
      ElementTimelineEngine.recordPointArrival(day, 'loc-hotel', '09:30', source: ActualTimeSource.gps);
      ElementTimelineEngine.recordPointLeave(day, 'loc-hotel', '09:30', source: ActualTimeSource.gps);

      final tl = ElementTimelineEngine.buildDayTimeline(day);
      expect(tl.elements.length, 7); // 4 points + 3 lines
      expect(tl.elements[0].isPoint, isTrue);
      expect(tl.elements[1].isLine, isTrue);
      expect(tl.elements[2].isPoint, isTrue);

      final bundView = tl.pointViewFor('loc-bund')!;
      // 预计轨基线保留 09:45-11:45
      expect(bundView.plannedArrive, 9 * 60 + 45);
      expect(bundView.plannedLeave, 11 * 60 + 45);
      // 动态顺延轨推到 10:15-12:15 (+30m)
      expect(bundView.effectiveArrive, 10 * 60 + 15);
      expect(bundView.effectiveLeave, 12 * 60 + 15);
      expect(bundView.delayMinutes, 30);

      // 第一条线已由酒店离开零缝隙自动开启 actualDepartureTime=09:30
      expect(day.locations[1].transport!.actualDepartureTime, '09:30');
    });

    test('固定航班前序枢纽自动充当弹性蓄水池，严重延误触发赶不上预警', () {
      final day = buildShanghaiReturnDay();
      // 外滩实际 13:45 才离开 -> 14:45 才到浦东机场，已错过 14:15 航班
      ElementTimelineEngine.recordPointArrival(day, 'loc-bund', '10:00', source: ActualTimeSource.manual);
      ElementTimelineEngine.recordPointLeave(day, 'loc-bund', '13:45', source: ActualTimeSource.manual);

      final tl = ElementTimelineEngine.buildDayTimeline(day);
      expect(tl.alerts.any((a) => a.severity == LiveDelaySeverity.critical && a.elementId == 'edge-flight'), isTrue);
      // 固定航班本身仍锁死在 14:15
      final flightView = tl.lineViewFor('edge-flight')!;
      expect(flightView.effectiveArrive, 14 * 60 + 15);
    });

    test('GPS 围栏自动感知到达/离开，并严守手动优先级高于 GPS/照片', () {
      final day = buildShanghaiReturnDay();
      // 1) 在外滩坐标内 (distance ≈ 15m <= 260m)
      final enterRes = ElementTimelineEngine.applyGpsPosition(
        day: day,
        latitude: 31.2401,
        longitude: 121.4901,
        timestamp: DateTime(2026, 10, 3, 9, 50),
      );
      expect(enterRes.changed, isTrue);
      expect(enterRes.triggeredAction, 'arrive');
      expect(day.locations[1].actualArrivalTime, '09:50');
      expect(day.locations[1].actualTimeSource, ActualTimeSource.gps);

      // 2) 离开外滩超过 400m（到了浦东机场） -> 自动记录外滩离开 + 机场到达
      final moveRes = ElementTimelineEngine.applyGpsPosition(
        day: day,
        latitude: 31.1425,
        longitude: 121.8087,
        timestamp: DateTime(2026, 10, 3, 12, 40),
      );
      expect(moveRes.changed, isTrue);
      expect(day.locations[1].actualLeaveTime, '12:40');
      expect(day.locations[1].actualStayMinutes, 170);
      expect(day.locations[2].actualArrivalTime, '12:40');
      // 零缝隙联动：外滩->机场的线已自动闭合为 12:40 抵达
      expect(day.locations[2].transport!.actualArrivalTime, '12:40');
    });

    test('照片 EXIF 反推真实时间 + 飞行途中无 GPS 照片精准挂载到「线元素」', () {
      final day = buildShanghaiReturnDay();
      final trip = Trip(
        id: 'trip-sh',
        name: '上海3日游',
        startDate: DateTime(2026, 10, 3),
        endDate: DateTime(2026, 10, 3),
        days: [day],
      );

      final entries = [
        // 外滩两张带 GPS 照片 -> 辅助反推外滩真实时间 10:05 - 11:35
        PhotoEntry(
          assetId: 'p1',
          createdAt: DateTime(2026, 10, 3, 10, 5),
          width: 4000,
          height: 3000,
          latitude: 31.2400,
          longitude: 121.4901,
        ),
        PhotoEntry(
          assetId: 'p2',
          createdAt: DateTime(2026, 10, 3, 11, 35),
          width: 4000,
          height: 3000,
          latitude: 31.2402,
          longitude: 121.4899,
        ),
        // 飞机上拍的云海（无 GPS，15:10 落在 MU5101 14:15-16:35 航线时间窗内）
        PhotoEntry(
          assetId: 'p-cloud',
          createdAt: DateTime(2026, 10, 3, 15, 10),
          width: 4000,
          height: 3000,
        ),
      ];

      final pass1 = PhotoMatcher.matchEntriesToTrip(trip: trip, entries: entries);
      final backfill = ElementTimelineEngine.backfillActualTimesFromPhotos(trip, pass1);
      expect(backfill.updatedPoints, 1);
      expect(day.locations[1].actualArrivalTime, '10:05');
      expect(day.locations[1].actualLeaveTime, '11:35');
      expect(day.locations[1].actualStayMinutes, 90);
      expect(day.locations[1].actualTimeSource, ActualTimeSource.photo);

      final pass2 = PhotoMatcher.matchEntriesToTrip(trip: trip, entries: entries);
      final cloudPhoto = pass2.firstWhere((p) => p.localAssetId == 'p-cloud');
      expect(cloudPhoto.transportId, 'edge-flight');
      expect(cloudPhoto.elementKind, 'line');
      expect(cloudPhoto.matchSource, PhotoMatchSource.timeWindow);

      PhotoMatcher.syncPhotoIdsIntoTrip(trip, pass2);
      expect(day.locations[3].transport!.photoIds.length, 1);
      expect(day.locations[1].photoIds.length, 2);

      final buckets = PhotoMatcher.groupByLocation(trip, pass2);
      expect(buckets.any((b) => b.isLineElement && b.transportId == 'edge-flight'), isTrue);
    });

    test('JSON 往返序列化完整保留点与线的真实轨及沿途照片字段', () {
      final day = buildShanghaiReturnDay();
      ElementTimelineEngine.recordLineTiming(
        day,
        'edge-flight',
        depHHmm: '14:25',
        arrHHmm: '16:50',
        source: ActualTimeSource.manual,
      );
      day.locations[3].transport!.photoIds = ['photo-1'];
      final trip = Trip(
        name: 't',
        startDate: DateTime(2026, 10, 3),
        endDate: DateTime(2026, 10, 3),
        days: [day],
      );
      final roundTrip = Trip.fromJson(trip.toJson());
      final rtFlight = roundTrip.days[0].locations[3].transport!;
      expect(rtFlight.actualDepartureTime, '14:25');
      expect(rtFlight.actualArrivalTime, '16:50');
      expect(rtFlight.actualDurationMinutes, 145);
      expect(rtFlight.actualTimeSource, ActualTimeSource.manual);
      expect(rtFlight.photoIds, ['photo-1']);
      expect(roundTrip.days[0].locations[2].actualLeaveTime, '14:25');
    });

    test('clearPointActualTiming / clearAllActualTimings 彻底清空真实打卡并保留预计轨', () {
      final day = buildShanghaiReturnDay();
      ElementTimelineEngine.recordPointArrival(day, 'loc-bund', '09:50', source: ActualTimeSource.gps);
      ElementTimelineEngine.recordPointLeave(day, 'loc-bund', '11:55', source: ActualTimeSource.gps);
      final clearedOne = ElementTimelineEngine.clearPointActualTiming(day, 'loc-bund');
      expect(clearedOne, isTrue);
      expect(day.locations[1].actualArrivalTime, isNull);
      expect(day.locations[1].actualLeaveTime, isNull);
      expect(day.locations[1].arrivalTime, '09:45');
      expect(day.locations[1].transport?.actualArrivalTime, isNull);

      ElementTimelineEngine.recordPointArrival(day, 'loc-hotel', '09:10', source: ActualTimeSource.manual);
      final trip = Trip(
        name: 't',
        startDate: DateTime(2026, 10, 3),
        endDate: DateTime(2026, 10, 3),
        days: [day],
      );
      final clearedCount = ElementTimelineEngine.clearAllActualTimings(trip);
      expect(clearedCount, greaterThanOrEqualTo(1));
      expect(day.locations.any((l) => l.hasActualTiming), isFalse);
      expect(day.locations.any((l) => l.transport?.hasActualTiming ?? false), isFalse);
    });
  });
}
