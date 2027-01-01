import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trip_planner/models/trip_models.dart';
import 'package:trip_planner/services/amap_service.dart';
import 'package:trip_planner/widgets/timeline/day_group_header.dart';
import 'package:trip_planner/widgets/timeline/location_element_sheet.dart';

void main() {
  group('AmapPoi / AmapReGeocode 安全解析（防空数组崩溃 + cityname/adname 映射）', () {
    test('place/text 返回 cityname/adname 且 address/tel 为 [] 时安全解析', () {
      final poi = AmapPoi.fromJson({
        'id': 'B000A123',
        'name': '回龙观村',
        'type': '地名地址信息;普通地名;村庄级地名',
        'typecode': '190108',
        'address': <dynamic>[],
        'tel': <dynamic>[],
        'pname': '北京市',
        'cityname': '北京市',
        'adname': '昌平区',
        'location': '116.3345,40.0721',
      });
      expect(poi.name, '回龙观村');
      expect(poi.address, '');
      expect(poi.city, '北京');
      expect(poi.district, '昌平区');
      expect(poi.lat, closeTo(40.0721, 0.0001));
      expect(poi.lng, closeTo(116.3345, 0.0001));
    });

    test('直辖市 cityname 为空数组时回退 pname 解析出城市', () {
      final poi = AmapPoi.fromJson({
        'id': 'B001',
        'name': '外滩',
        'pname': '上海市',
        'cityname': <dynamic>[],
        'adname': '黄浦区',
        'location': '121.4903,31.2362',
      });
      expect(poi.city, '上海');
      expect(poi.district, '黄浦区');
    });

    test('inputtips 合并 district="广州市海珠区" 时拆分出 city 和 district', () {
      final poi = AmapPoi.fromInputTip({
        'id': 'B0FF99',
        'name': '珠江帝景苑',
        'district': '广州市海珠区',
        'address': '艺洲路',
        'location': '113.3321,23.1032',
        'typecode': '120302',
      });
      expect(poi, isNotNull);
      expect(poi!.city, '广州');
      expect(poi.district, '海珠区');
      expect(poi.address, '艺洲路');
    });

    test('AmapReGeocode 直辖市 city 为 [] 时从 province 恢复', () {
      final regeo = AmapReGeocode.fromJson({
        'formatted_address': '北京市朝阳区望京SOHO',
        'addressComponent': {
          'province': '北京市',
          'city': <dynamic>[],
          'district': '朝阳区',
          'township': '望京街道',
          'streetNumber': {'street': '阜通东大街', 'number': '1号'},
        },
      });
      expect(regeo.city, '北京');
      expect(regeo.district, '朝阳区');
      expect(regeo.street, '阜通东大街');
      expect(regeo.number, '1号');
    });
  });

  group('HomeLocation.displayCity / displayLabel 兼容历史空 city 缓存', () {
    test('新数据正确去除市后缀并拼装标签', () {
      final home = HomeLocation(
        name: '望京SOHO',
        address: '阜通东大街1号',
        city: '北京市',
        district: '朝阳区',
        latitude: 39.9967,
        longitude: 116.4810,
      );
      expect(home.displayCity, '北京');
      expect(home.displayLabel, '北京 · 望京SOHO');
    });

    test('历史旧数据 city 为空串时自动从 address 提取城市', () {
      final home = HomeLocation(
        name: '万科城市花园',
        address: '广州市黄埔区大沙东路',
        city: '',
      );
      expect(home.displayCity, '广州');
      expect(home.displayLabel, '广州 · 万科城市花园');
    });
  });

  group('DayGroupHeader 与 LocationElementSheet 增删改入口', () {
    testWidgets('DayGroupHeader 渲染「加点」按钮并触发回调', (tester) async {
      var added = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DayGroupHeader(
              day: TripDay(date: DateTime(2026, 5, 10), dayNumber: 1, locations: const []),
              onAddSpot: () => added++,
            ),
          ),
        ),
      );
      expect(find.text('加点'), findsOneWidget);
      await tester.tap(find.text('加点'));
      await tester.pump();
      expect(added, 1);
    });

    testWidgets('景点弹窗展示 换地点 / 上移 / 下移 / 修改名称 / 必去解锁', (tester) async {
      var replaced = 0;
      var movedUp = 0;
      var movedDown = 0;
      var renamed = 0;
      final loc = Location(
        id: 'spot-1',
        name: '广州塔',
        address: '阅江西路222号',
        city: '广州',
        type: LocationType.attraction,
        fixed: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LocationElementSheet(
              location: loc,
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
              onReplace: () => replaced++,
              onRename: () => renamed++,
              onMoveUp: () => movedUp++,
              onMoveDown: () => movedDown++,
            ),
          ),
        ),
      );

      expect(find.text('📌 必去 · 点此解锁'), findsOneWidget);
      expect(find.text('换地点'), findsOneWidget);
      expect(find.text('上移'), findsOneWidget);
      expect(find.text('下移'), findsOneWidget);

      await tester.tap(find.text('📌 必去 · 点此解锁'));
      await tester.pump();
      expect(loc.fixed, isFalse);

      await tester.tap(find.text('换地点'));
      await tester.pump();
      expect(replaced, 1);
      expect(renamed, 0);
      expect(movedUp, 0);
      expect(movedDown, 0);
    });

    testWidgets('边界家节点弹窗展示「设置 / 修改家的地址」按钮', (tester) async {
      var editedHome = 0;
      final home = Location(
        id: 'home-1',
        name: '北京出发地',
        address: '北京市区',
        city: '北京',
        type: LocationType.home,
        boundaryRole: 'dayStart',
        arrivalTime: '07:00',
        leaveTime: '07:00',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LocationElementSheet(
              location: home,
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
              onEditHome: () => editedHome++,
            ),
          ),
        ),
      );

      expect(find.text('设置 / 修改家的地址'), findsOneWidget);
      await tester.tap(find.text('设置 / 修改家的地址'));
      await tester.pump();
      expect(editedHome, 1);
    });
  });
}
