import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner/models/trip_models.dart';
import 'package:trip_planner/pages/trip_map_page.dart';
import 'package:trip_planner/utils/booking_manifest.dart';
import 'package:trip_planner/utils/map_track_builder.dart';
import 'package:trip_planner/utils/ota_affiliate_center.dart';
import 'package:trip_planner/widgets/map/trip_share_poster_sheet.dart';
import 'package:trip_planner/widgets/ota/ota_compare_sheet.dart';

Trip _sampleRealTrip() {
  return Trip(
    id: 'trip-sh-5d',
    name: '北京环线·上海5日',
    startDate: DateTime(2027, 1, 14),
    endDate: DateTime(2027, 1, 18),
    adults: 2,
    children: 2,
    rooms: 1,
    homeLocation: HomeLocation(name: '家', address: '朝阳区某小区', city: '北京', latitude: 39.92, longitude: 116.45),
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
            hubKind: 'airport',
            latitude: 40.0799,
            longitude: 116.6031,
          ),
          Location(
            id: 'pvg',
            name: '上海浦东国际机场',
            address: '浦东机场路',
            city: '上海',
            type: LocationType.transport,
            hubKind: 'airport',
            latitude: 31.1443,
            longitude: 121.8083,
            transport: Transport(
              type: TransportType.flight,
              scope: TransportScope.intercity,
              flightNumber: 'CZ8887',
              departureTime: '11:30',
              arrivalTime: '13:50',
              durationMinutes: 140,
            ),
          ),
          Location(
            id: 'd1-a',
            name: '阿嬷手作(迪士尼小镇店)',
            address: '迪士尼小镇',
            city: '上海',
            type: LocationType.restaurant,
            latitude: 31.1440,
            longitude: 121.6620,
          ),
          Location(
            id: 'd1-b',
            name: '迪士尼小镇钟楼',
            address: '迪士尼小镇',
            city: '上海',
            type: LocationType.attraction,
            latitude: 31.1436,
            longitude: 121.6634,
            photoIds: const ['ph1', 'ph2'],
          ),
          Location(
            id: 'h1',
            name: '上海西岸美高梅酒店',
            address: '云锦路',
            city: '上海',
            type: LocationType.hotel,
            latitude: 31.1670,
            longitude: 121.4640,
          ),
        ],
      ),
      TripDay(
        date: DateTime(2027, 1, 15),
        dayNumber: 2,
        locations: [
          Location(
            id: 'd2-hstart',
            name: '上海西岸美高梅酒店',
            address: '云锦路',
            city: '上海',
            type: LocationType.hotel,
            stayMinutes: 0,
            boundaryRole: 'dayStart',
            latitude: 31.1670,
            longitude: 121.4640,
          ),
          Location(
            id: 'd2-disney',
            name: '上海迪士尼度假区',
            address: '川沙新镇',
            city: '上海',
            type: LocationType.attraction,
            latitude: 31.1434,
            longitude: 121.6579,
          ),
        ],
      ),
    ],
  );
}

void main() {
  group('OtaAffiliateCenter & BookingManifest 4平台覆盖', () {
    test('酒店 / 机票 / 高铁 / 门票全部包含携程、去哪儿、美团、飞猪（高铁附 12306）', () {
      final hotel = OtaAffiliateCenter.buildHotelOffers(
        name: '上海西岸美高梅酒店',
        city: '上海',
        checkIn: '2027-01-14',
        checkOut: '2027-01-16',
        nights: 2,
      );
      expect(hotel.map((e) => e.platform).toSet(),
          {OtaPlatformId.ctrip, OtaPlatformId.qunar, OtaPlatformId.meituan, OtaPlatformId.fliggy});
      expect(hotel.firstWhere((e) => e.platform == OtaPlatformId.qunar).url, contains('checkInDate=2027-01-14'));

      final flight = OtaAffiliateCenter.buildTransitOffers(
        vehicle: TransportType.flight,
        depCity: '北京',
        arrCity: '上海',
        date: '2027-01-14',
        flightNumber: 'CZ8887',
      );
      expect(flight.length, 4);
      expect(flight.map((e) => e.platform).toSet(),
          {OtaPlatformId.ctrip, OtaPlatformId.qunar, OtaPlatformId.fliggy, OtaPlatformId.meituan});

      final train = OtaAffiliateCenter.buildTransitOffers(
        vehicle: TransportType.highSpeedTrain,
        depCity: '北京',
        arrCity: '上海',
        date: '2027-01-14',
      );
      expect(train.map((e) => e.platform), contains(OtaPlatformId.railway12306));
      expect(train.map((e) => e.platform), contains(OtaPlatformId.qunar));

      final ticket = OtaAffiliateCenter.buildTicketOffers(name: '上海迪士尼度假区', city: '上海');
      expect(ticket.map((e) => e.platform).toSet(),
          {OtaPlatformId.ctrip, OtaPlatformId.meituan, OtaPlatformId.qunar, OtaPlatformId.fliggy});

      final manifestLinks = BookingManifestBuilder.buildHotelLinks(
        name: '美高梅',
        city: '上海',
        checkIn: '2027-01-14',
        checkOut: '2027-01-15',
      );
      expect(manifestLinks.any((l) => l.platform == 'qunar'), isTrue);
    });

    testWidgets('OtaCompareSheet 渲染 4 平台并支持购后一键登记金额与确认号', (tester) async {
      int? savedCost;
      String? savedVoucher;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OtaCompareSheet(
              title: '北京 → 上海 · CZ8887',
              contextLine: '2027-01-14 · 2大2小',
              offers: OtaAffiliateCenter.buildTransitOffers(
                vehicle: TransportType.flight,
                depCity: '北京',
                arrCity: '上海',
                date: '2027-01-14',
                flightNumber: 'CZ8887',
              ),
              onBookedConfirmed: (cost, voucher, platform) {
                savedCost = cost;
                savedVoucher = voucher;
              },
            ),
          ),
        ),
      );

      expect(find.text('携程机票'), findsOneWidget);
      expect(find.text('去哪儿机票'), findsOneWidget);
      expect(find.text('飞猪机票'), findsOneWidget);
      expect(find.text('美团机票'), findsOneWidget);

      await tester.tap(find.text('已在平台订妥？登记金额与取票码'));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, '实付总金额 ¥'), '3280');
      await tester.enterText(find.widgetWithText(TextField, '确认号 / 取票码（选填）'), 'CZ-8899');
      final saveBtn = find.text('标记已订妥并保存');
      await tester.ensureVisible(saveBtn);
      await tester.pumpAndSettle();
      await tester.tap(saveBtn);
      await tester.pump();

      expect(savedCost, 3280);
      expect(savedVoucher, 'CZ-8899');
    });
  });

  group('MapTrackBuilder & TripMapPage 真实轨迹与出片工坊', () {
    test('语义缩放：未展开时折叠迪士尼小镇，展开时绽放全部子站，且飞行段包含地面投影弦线', () {
      final trip = _sampleRealTrip();
      final collapsed = MapTrackBuilder.buildInstantTracks(trip, zoomExpanded: false);
      expect(collapsed.nodes.any((n) => n.isZoneCluster && n.zoneGroup!.title == '迪士尼小镇'), isTrue);

      final flightLeg = collapsed.tracks.firstWhere((t) => t.vehicle == TransportType.flight);
      expect(flightLeg.points.length, greaterThan(20));
      expect(flightLeg.shadowPoints.length, greaterThan(10));
      expect(flightLeg.distanceKm, greaterThan(1000));

      final expanded = MapTrackBuilder.buildInstantTracks(trip, zoomExpanded: true);
      expect(expanded.nodes.any((n) => n.location.name == '迪士尼小镇钟楼'), isTrue);

      final frame = MapTrackBuilder.samplePlaybackFrame(collapsed.tracks, 0.5);
      expect(frame, isNotNull);
      expect(frame!.activeTrail, isNotEmpty);
    });

    testWidgets('TripMapPage 使用真实行程数据且无假石家庄/武汉，支持切日与打开出片工坊', (tester) async {
      final trip = _sampleRealTrip();
      await tester.pumpWidget(
        MaterialApp(
          home: TripMapPage(trip: trip, enableMapTiles: false),
        ),
      );
      await tester.pump();

      // 彻底清除历史假数据
      expect(find.textContaining('石家庄'), findsNothing);
      expect(find.textContaining('武汉'), findsNothing);
      expect(find.textContaining('长沙'), findsNothing);

      // 展示真实航班徽章与控制条
      expect(find.textContaining('CZ8887'), findsWidgets);
      expect(find.text('全程'), findsOneWidget);
      expect(find.text('D1'), findsOneWidget);
      expect(find.text('D2'), findsOneWidget);
      expect(find.text('巡航回放'), findsOneWidget);
      expect(find.text('出片'), findsOneWidget);

      // 切换 D2 聚光灯
      await tester.tap(find.text('D2'));
      await tester.pump();
      expect(find.text('上海迪士尼度假区'), findsOneWidget);

      // 打开分享出片工坊并切换模板
      await tester.tap(find.text('出片'));
      await tester.pumpAndSettle();
      expect(find.text('分享出片工坊'), findsOneWidget);
      expect(find.text('杂志战绩海报'), findsOneWidget);
      expect(find.text('一图抄作业攻略'), findsOneWidget);
      expect(find.text('隐私脱敏'), findsOneWidget);

      await tester.tap(find.text('一图抄作业攻略'));
      await tester.pump();
      expect(find.byType(TripSharePosterSheet), findsOneWidget);
    });

    testWidgets('无坐标行程展示诚实空状态，不渲染假地图点位', (tester) async {
      final emptyTrip = Trip(
        id: 'empty-1',
        name: '空坐标行程',
        startDate: DateTime(2027, 2, 1),
        endDate: DateTime(2027, 2, 2),
        days: [TripDay(date: DateTime(2027, 2, 1), dayNumber: 1, locations: const [])],
      );
      await tester.pumpWidget(
        MaterialApp(home: TripMapPage(trip: emptyTrip, enableMapTiles: false)),
      );
      await tester.pump();
      expect(find.text('当前行程还没有带坐标的地点'), findsOneWidget);
    });
  });
}
