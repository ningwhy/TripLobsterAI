import 'package:flutter/material.dart';

import '../models/trip_models.dart';

/// 4 大商业化合作 OTA 平台 + 官方铁路直连
enum OtaPlatformId {
  ctrip,
  qunar,
  meituan,
  fliggy,
  railway12306,
}

extension OtaPlatformMeta on OtaPlatformId {
  String get wireName => switch (this) {
        OtaPlatformId.ctrip => 'ctrip',
        OtaPlatformId.qunar => 'qunar',
        OtaPlatformId.meituan => 'meituan',
        OtaPlatformId.fliggy => 'fliggy',
        OtaPlatformId.railway12306 => 'railway12306',
      };

  String get displayName => switch (this) {
        OtaPlatformId.ctrip => '携程',
        OtaPlatformId.qunar => '去哪儿',
        OtaPlatformId.meituan => '美团',
        OtaPlatformId.fliggy => '飞猪',
        OtaPlatformId.railway12306 => '12306',
      };

  Color get brandColor => switch (this) {
        OtaPlatformId.ctrip => const Color(0xFF0066E5),
        OtaPlatformId.qunar => const Color(0xFF00BCD4),
        OtaPlatformId.meituan => const Color(0xFFFFB000),
        OtaPlatformId.fliggy => const Color(0xFFFF5E00),
        OtaPlatformId.railway12306 => const Color(0xFF1F7A52),
      };

  Color get softBgColor => switch (this) {
        OtaPlatformId.ctrip => const Color(0xFFEAF3FF),
        OtaPlatformId.qunar => const Color(0xFFE5FAFC),
        OtaPlatformId.meituan => const Color(0xFFFFF8E1),
        OtaPlatformId.fliggy => const Color(0xFFFFF0E6),
        OtaPlatformId.railway12306 => const Color(0xFFE8F5EE),
      };

  Color get textColor => switch (this) {
        OtaPlatformId.ctrip => const Color(0xFF004FB3),
        OtaPlatformId.qunar => const Color(0xFF007C91),
        OtaPlatformId.meituan => const Color(0xFF9C6200),
        OtaPlatformId.fliggy => const Color(0xFFC24100),
        OtaPlatformId.railway12306 => const Color(0xFF145C3C),
      };

  String get badgeShort => switch (this) {
        OtaPlatformId.ctrip => '携',
        OtaPlatformId.qunar => '去',
        OtaPlatformId.meituan => '美',
        OtaPlatformId.fliggy => '飞',
        OtaPlatformId.railway12306 => '铁',
      };
}

/// 单个带参 OTA 比价直达项
class OtaOfferLink {
  final OtaPlatformId platform;
  final String title;
  final String subtitle;
  final String url;
  final String searchKeyword;
  final String kind; // hotel | transit | ticket | dining
  final bool isRecommended;

  const OtaOfferLink({
    required this.platform,
    required this.title,
    required this.subtitle,
    required this.url,
    required this.searchKeyword,
    required this.kind,
    this.isRecommended = false,
  });
}

/// 4 大 OTA 联盟（携程 · 去哪儿 · 美团 · 飞猪）统一深链构建中心
///
/// 商业模式：App 对用户免费提供规划与记录能力，靠 4 大 OTA 平台联盟 CPS 分成实现可持续盈利。
/// 诚实原则：不伪造假实时价格与库存；明确提示实时价格与余票以下单平台为准。
class OtaAffiliateCenter {
  OtaAffiliateCenter._();

  static String _fmtDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static String _vehicleName(TransportType vehicle) => switch (vehicle) {
        TransportType.flight => '飞机',
        TransportType.highSpeedTrain => '高铁',
        TransportType.train => '火车',
        TransportType.bus => '大巴',
        TransportType.ship => '轮船',
        TransportType.taxi => '打车',
        TransportType.subway => '地铁',
        TransportType.walk => '步行',
        TransportType.transit => '公共交通',
        TransportType.selfDrive => '自驾',
        TransportType.other => '交通',
      };

  static String _cleanCity(String? raw) {
    if (raw == null) return '';
    return raw.trim().replaceAll(RegExp(r'(市|地区|自治州|特别行政区)$'), '');
  }

  /// 酒店 4 平台比价直达
  static List<OtaOfferLink> buildHotelOffers({
    required String name,
    required String city,
    String checkIn = '',
    String checkOut = '',
    int nights = 1,
    int adults = 2,
    int children = 0,
  }) {
    final c = _cleanCity(city);
    final kw = Uri.encodeQueryComponent(name);
    final cityEnc = Uri.encodeQueryComponent(c);
    final full = '${c.isEmpty ? '' : '$c '}$name'.trim();
    final fullEnc = Uri.encodeComponent(full);
    final ctripQuery = [
      'keyword=$kw',
      if (c.isNotEmpty) 'cityName=$cityEnc',
      if (checkIn.isNotEmpty) 'checkIn=${Uri.encodeQueryComponent(checkIn)}',
      if (checkOut.isNotEmpty) 'checkOut=${Uri.encodeQueryComponent(checkOut)}',
    ].join('&');
    final qunarUrl =
        'https://touch.qunar.com/hotel/hotellist?city=$cityEnc&keywords=$kw'
        '${checkIn.isNotEmpty ? '&checkInDate=${Uri.encodeQueryComponent(checkIn)}' : ''}'
        '${checkOut.isNotEmpty ? '&checkOutDate=${Uri.encodeQueryComponent(checkOut)}' : ''}';
    final guestTip = nights > 1 ? '$nights晚 · $adults大${children > 0 ? '$children小' : ''}' : '房型齐全 · 会员价';

    return [
      OtaOfferLink(
        platform: OtaPlatformId.ctrip,
        title: '携程酒店',
        subtitle: guestTip,
        url: 'https://m.ctrip.com/webapp/hotel/list?$ctripQuery',
        searchKeyword: full,
        kind: 'hotel',
        isRecommended: true,
      ),
      OtaOfferLink(
        platform: OtaPlatformId.qunar,
        title: '去哪儿酒店',
        subtitle: '低价日历 · 特惠比价',
        url: qunarUrl,
        searchKeyword: full,
        kind: 'hotel',
      ),
      OtaOfferLink(
        platform: OtaPlatformId.meituan,
        title: '美团酒店',
        subtitle: '连住券 · 钟点/套餐',
        url: 'https://i.meituan.com/s/$fullEnc',
        searchKeyword: full,
        kind: 'hotel',
      ),
      OtaOfferLink(
        platform: OtaPlatformId.fliggy,
        title: '飞猪酒店',
        subtitle: '信用住 · 机酒组合',
        url: 'https://h5.m.taobao.com/trip/hotel/searchlist/index.html?$ctripQuery',
        searchKeyword: full,
        kind: 'hotel',
      ),
    ];
  }

  /// 跨城大交通（飞机 / 高铁 / 火车 / 大巴 / 轮船）4 平台比价直达
  static List<OtaOfferLink> buildTransitOffers({
    required TransportType vehicle,
    required String depCity,
    required String arrCity,
    String date = '',
    String? flightNumber,
  }) {
    final dep = _cleanCity(depCity);
    final arr = _cleanCity(arrCity);
    final depEnc = Uri.encodeQueryComponent(dep);
    final arrEnc = Uri.encodeQueryComponent(arr);
    final dtEnc = Uri.encodeQueryComponent(date);
    final kwBase = '${dep.isEmpty ? '' : '$dep到'}$arr ${flightNumber?.trim().isNotEmpty == true ? flightNumber!.trim() : _vehicleName(vehicle)}'.trim();
    final kwEnc = Uri.encodeComponent(kwBase);

    if (vehicle == TransportType.flight) {
      return [
        OtaOfferLink(
          platform: OtaPlatformId.ctrip,
          title: '携程机票',
          subtitle: flightNumber?.isNotEmpty == true ? '查 $flightNumber 含税价' : '航司直连 · 退改清晰',
          url: 'https://m.ctrip.com/html5/flight/swift/index?dcity=$depEnc&acity=$arrEnc${date.isNotEmpty ? '&ddate=$dtEnc' : ''}',
          searchKeyword: kwBase,
          kind: 'transit',
          isRecommended: true,
        ),
        OtaOfferLink(
          platform: OtaPlatformId.qunar,
          title: '去哪儿机票',
          subtitle: '全网低价对比 · 降价提醒',
          url: 'https://touch.qunar.com/flight/domestic/list?depCity=$depEnc&arrCity=$arrEnc${date.isNotEmpty ? '&depDate=$dtEnc' : ''}',
          searchKeyword: kwBase,
          kind: 'transit',
        ),
        OtaOfferLink(
          platform: OtaPlatformId.fliggy,
          title: '飞猪机票',
          subtitle: '学生/特价票 · 里程叠加',
          url: 'https://h5.m.taobao.com/trip/flight/search/index.html?depCityName=$depEnc&arrCityName=$arrEnc${date.isNotEmpty ? '&depDate=$dtEnc' : ''}',
          searchKeyword: kwBase,
          kind: 'transit',
        ),
        OtaOfferLink(
          platform: OtaPlatformId.meituan,
          title: '美团机票',
          subtitle: '新人红包 · 接送机联动',
          url: 'https://i.meituan.com/s/$kwEnc',
          searchKeyword: kwBase,
          kind: 'transit',
        ),
      ];
    }

    if (vehicle == TransportType.bus || vehicle == TransportType.ship) {
      final noun = vehicle == TransportType.ship ? '船票' : '汽车票';
      return [
        OtaOfferLink(
          platform: OtaPlatformId.ctrip,
          title: '携程$noun',
          subtitle: '实时余票 · 在线选座',
          url: 'https://m.ctrip.com/webapp/bus/?from=$depEnc&to=$arrEnc${date.isNotEmpty ? '&date=$dtEnc' : ''}',
          searchKeyword: kwBase,
          kind: 'transit',
          isRecommended: true,
        ),
        OtaOfferLink(
          platform: OtaPlatformId.qunar,
          title: '去哪儿$noun',
          subtitle: '班次全 · 退票便捷',
          url: 'https://touch.qunar.com/bus/list?from=$depEnc&to=$arrEnc${date.isNotEmpty ? '&date=$dtEnc' : ''}',
          searchKeyword: kwBase,
          kind: 'transit',
        ),
        OtaOfferLink(
          platform: OtaPlatformId.fliggy,
          title: '飞猪$noun',
          subtitle: '官方客运直连',
          url: 'https://h5.m.taobao.com/trip/bus/search/index.html?depCity=$depEnc&arrCity=$arrEnc${date.isNotEmpty ? '&depDate=$dtEnc' : ''}',
          searchKeyword: kwBase,
          kind: 'transit',
        ),
        OtaOfferLink(
          platform: OtaPlatformId.meituan,
          title: '美团$noun',
          subtitle: '团购优惠 · 顺路查吃住',
          url: 'https://i.meituan.com/s/$kwEnc',
          searchKeyword: kwBase,
          kind: 'transit',
        ),
      ];
    }

    // 高铁 / 火车：4 大 OTA + 12306 官方查余票
    return [
      OtaOfferLink(
        platform: OtaPlatformId.ctrip,
        title: '携程火车票',
        subtitle: '智能抢票 · 联程方案',
        url: 'https://m.ctrip.com/webapp/train/v2/index?departCityName=$depEnc&arriveCityName=$arrEnc${date.isNotEmpty ? '&departDate=$dtEnc' : ''}',
        searchKeyword: kwBase,
        kind: 'transit',
        isRecommended: true,
      ),
      OtaOfferLink(
        platform: OtaPlatformId.qunar,
        title: '去哪儿火车票',
        subtitle: '多程组合 · 低价中转',
        url: 'https://touch.qunar.com/train/list?startStation=$depEnc&endStation=$arrEnc${date.isNotEmpty ? '&date=$dtEnc' : ''}',
        searchKeyword: kwBase,
        kind: 'transit',
      ),
      OtaOfferLink(
        platform: OtaPlatformId.fliggy,
        title: '飞猪火车票',
        subtitle: '出票快 · 信用购票',
        url: 'https://h5.m.taobao.com/trip/train/search/index.html?depCity=$depEnc&arrCity=$arrEnc${date.isNotEmpty ? '&depDate=$dtEnc' : ''}',
        searchKeyword: kwBase,
        kind: 'transit',
      ),
      OtaOfferLink(
        platform: OtaPlatformId.meituan,
        title: '美团火车票',
        subtitle: '站内攻略 · 优惠券包',
        url: 'https://i.meituan.com/s/$kwEnc',
        searchKeyword: kwBase,
        kind: 'transit',
      ),
      OtaOfferLink(
        platform: OtaPlatformId.railway12306,
        title: '12306 官方',
        subtitle: '零服务费官方余票',
        url: 'https://kyfw.12306.cn/otn/leftTicket/init?linktypeid=dc&fs=$depEnc&ts=$arrEnc${date.isNotEmpty ? '&date=$dtEnc' : ''}',
        searchKeyword: kwBase,
        kind: 'transit',
      ),
    ];
  }

  /// 景点门票 / 乐园票 / 玩乐体验 4 平台比价直达
  static List<OtaOfferLink> buildTicketOffers({
    required String name,
    required String city,
    String date = '',
  }) {
    final c = _cleanCity(city);
    final full = '${c.isEmpty ? '' : '$c '}$name'.trim();
    final fullEnc = Uri.encodeQueryComponent(full);
    final fullPathEnc = Uri.encodeComponent(full);

    return [
      OtaOfferLink(
        platform: OtaPlatformId.ctrip,
        title: '携程门票',
        subtitle: '官方旗舰 · 扫码入园',
        url: 'https://piao.ctrip.com/ticket/list?keyword=$fullEnc',
        searchKeyword: full,
        kind: 'ticket',
        isRecommended: true,
      ),
      OtaOfferLink(
        platform: OtaPlatformId.meituan,
        title: '美团门票',
        subtitle: '当日团购 · 秒出票',
        url: 'https://www.meituan.com/s/$fullPathEnc',
        searchKeyword: full,
        kind: 'ticket',
      ),
      OtaOfferLink(
        platform: OtaPlatformId.qunar,
        title: '去哪儿门票',
        subtitle: '多日套票 · 家庭特惠',
        url: 'https://touch.piao.qunar.com/touch/list.htm?keyword=$fullEnc',
        searchKeyword: full,
        kind: 'ticket',
      ),
      OtaOfferLink(
        platform: OtaPlatformId.fliggy,
        title: '飞猪门票',
        subtitle: '乐园官方 · 优速通套餐',
        url: 'https://h5.m.taobao.com/trip/ticket/search/index.html?keyword=$fullEnc',
        searchKeyword: full,
        kind: 'ticket',
      ),
    ];
  }

  /// 美食 / 商圈团购比价（优先美团 + 携程美食林 + 去哪儿/飞猪周边）
  static List<OtaOfferLink> buildDiningOffers({
    required String name,
    required String city,
  }) {
    final c = _cleanCity(city);
    final full = '${c.isEmpty ? '' : '$c '}$name'.trim();
    final fullEnc = Uri.encodeQueryComponent(full);
    final fullPathEnc = Uri.encodeComponent(full);
    return [
      OtaOfferLink(
        platform: OtaPlatformId.meituan,
        title: '美团团购',
        subtitle: '双人套餐 · 排号买单',
        url: 'https://www.meituan.com/s/$fullPathEnc',
        searchKeyword: full,
        kind: 'dining',
        isRecommended: true,
      ),
      OtaOfferLink(
        platform: OtaPlatformId.ctrip,
        title: '携程美食',
        subtitle: '口碑榜单 · 周边推荐',
        url: 'https://you.ctrip.com/searchsite/food?query=$fullEnc',
        searchKeyword: full,
        kind: 'dining',
      ),
      OtaOfferLink(
        platform: OtaPlatformId.qunar,
        title: '去哪儿攻略',
        subtitle: '本地实测 · 避坑点评',
        url: 'https://touch.qunar.com/hotel/hotellist?keywords=$fullEnc',
        searchKeyword: full,
        kind: 'dining',
      ),
      OtaOfferLink(
        platform: OtaPlatformId.fliggy,
        title: '飞猪玩乐',
        subtitle: '商圈体验券 · 联票',
        url: 'https://h5.m.taobao.com/trip/ticket/search/index.html?keyword=$fullEnc',
        searchKeyword: full,
        kind: 'dining',
      ),
    ];
  }

  /// 从 [Location] 一键生成带行程上下文的 4 平台比价清单
  static List<OtaOfferLink> buildForLocation({
    required Location location,
    Trip? trip,
    TripDay? day,
    Location? previousLocation,
  }) {
    final date = day != null ? _fmtDate(day.date) : '';
    final city = _cleanCity(location.city ?? location.cityName);

    if (location.transport?.scope == TransportScope.intercity) {
      final depCity = _cleanCity(
        previousLocation?.city ?? previousLocation?.cityName ?? trip?.homeLocation?.city,
      );
      return buildTransitOffers(
        vehicle: location.transport!.type,
        depCity: depCity,
        arrCity: city,
        date: date,
        flightNumber: location.transport?.flightNumber,
      );
    }

    if (location.type == LocationType.hotel) {
      final nextDate = day != null ? _fmtDate(day.date.add(const Duration(days: 1))) : '';
      return buildHotelOffers(
        name: location.name,
        city: city,
        checkIn: date,
        checkOut: nextDate,
        adults: trip?.adults ?? 2,
        children: trip?.children ?? 0,
      );
    }

    if (location.type == LocationType.restaurant || location.type == LocationType.shopping) {
      return buildDiningOffers(name: location.name, city: city);
    }

    return buildTicketOffers(name: location.name, city: city, date: date);
  }
}
