import '../models/trip_models.dart';

/// 预订状态封闭常量（与服务端 `booking.js` 同构）
class BookingItemStatus {
  static const String pending = 'pending';
  static const String booked = 'booked';
  static const String notNeeded = 'notNeeded';

  const BookingItemStatus._();

  static String normalize(String? raw, {String? voucherCode}) {
    if (raw == booked || raw == notNeeded || raw == pending) return raw!;
    if (voucherCode != null && voucherCode.trim().isNotEmpty) return booked;
    return pending;
  }

  static String labelOf(String status) {
    switch (status) {
      case booked:
        return '已备齐';
      case notNeeded:
        return '无需预订';
      case pending:
      default:
        return '待预订';
    }
  }
}

/// 单个外部平台带参跳转链接
class BookingPlatformLink {
  final String platform; // ctrip | meituan | fliggy | railway12306 | amap
  final String label;
  final String url;
  final bool needsConfirm;

  const BookingPlatformLink({
    required this.platform,
    required this.label,
    required this.url,
    this.needsConfirm = true,
  });
}

/// 跨城车票 / 机票 / 船票 / 大巴预订项
class TransitBookingItem {
  final String id;
  final String locationId;
  final int dayNumber;
  final String date; // yyyy-MM-dd
  final TransportType vehicle;
  final String? flightNumber;
  final String depCity;
  final String depHub;
  final String arrCity;
  final String arrHub;
  final String? departureTime;
  final String? arrivalTime;
  final int? durationMinutes;
  final bool isFixed;
  final bool estimated;
  final int peopleCount;
  final num? unitPrice;
  final int? referenceTotal;
  final int? manualCost;
  final String status;
  final String? voucherCode;
  final String? voucherNote;
  final List<BookingPlatformLink> links;

  const TransitBookingItem({
    required this.id,
    required this.locationId,
    required this.dayNumber,
    required this.date,
    required this.vehicle,
    this.flightNumber,
    required this.depCity,
    required this.depHub,
    required this.arrCity,
    required this.arrHub,
    this.departureTime,
    this.arrivalTime,
    this.durationMinutes,
    required this.isFixed,
    required this.estimated,
    required this.peopleCount,
    this.unitPrice,
    this.referenceTotal,
    this.manualCost,
    required this.status,
    this.voucherCode,
    this.voucherNote,
    required this.links,
  });
}

/// 住宿预订项（连续夜晚入住同一酒店自动合并为 1 笔连住单）
class HotelBookingItem {
  final String id;
  final String primaryLocationId;
  final List<String> locationIds;
  final List<int> dayNumbers;
  final String name;
  final String city;
  final String address;
  final double? rating;
  final String checkIn; // yyyy-MM-dd
  final String checkOut; // yyyy-MM-dd
  final int nights;
  final int rooms;
  final RoomType? roomType;
  final int adults;
  final int children;
  final List<Map<String, dynamic>> candidates;
  final int? manualCost;
  final String status;
  final String? voucherCode;
  final String? voucherNote;
  final List<BookingPlatformLink> links;

  const HotelBookingItem({
    required this.id,
    required this.primaryLocationId,
    required this.locationIds,
    required this.dayNumbers,
    required this.name,
    required this.city,
    required this.address,
    this.rating,
    required this.checkIn,
    required this.checkOut,
    required this.nights,
    required this.rooms,
    this.roomType,
    required this.adults,
    required this.children,
    required this.candidates,
    this.manualCost,
    required this.status,
    this.voucherCode,
    this.voucherNote,
    required this.links,
  });

  bool get isConsecutiveStay => nights > 1;
}

/// 景点门票 / 场馆预约项
class TicketBookingItem {
  final String id;
  final String locationId;
  final int dayNumber;
  final String date;
  final String name;
  final String city;
  final String address;
  final String? arrivalTime;
  final String? openTime;
  final String? closeTime;
  final String? lastEntryTime;
  final bool? closedOnDate;
  final String? holidayName;
  final String? holidayStatus;
  final String? reservationHint;
  final int peopleCount;
  final int? manualCost;
  final String status;
  final String? voucherCode;
  final String? voucherNote;
  final List<BookingPlatformLink> links;

  const TicketBookingItem({
    required this.id,
    required this.locationId,
    required this.dayNumber,
    required this.date,
    required this.name,
    required this.city,
    required this.address,
    this.arrivalTime,
    this.openTime,
    this.closeTime,
    this.lastEntryTime,
    this.closedOnDate,
    this.holidayName,
    this.holidayStatus,
    this.reservationHint,
    required this.peopleCount,
    this.manualCost,
    required this.status,
    this.voucherCode,
    this.voucherNote,
    required this.links,
  });
}

/// 行程全量预订清单（离线纯函数现算，零网络即可工作）
class TripBookingManifest {
  final List<TransitBookingItem> transports;
  final List<HotelBookingItem> hotels;
  final List<TicketBookingItem> tickets;

  const TripBookingManifest({
    required this.transports,
    required this.hotels,
    required this.tickets,
  });

  int get totalCount => transports.length + hotels.length + tickets.length;

  int get bookedCount =>
      transports.where((e) => e.status == BookingItemStatus.booked).length +
      hotels.where((e) => e.status == BookingItemStatus.booked).length +
      tickets.where((e) => e.status == BookingItemStatus.booked).length;

  int get notNeededCount =>
      transports.where((e) => e.status == BookingItemStatus.notNeeded).length +
      hotels.where((e) => e.status == BookingItemStatus.notNeeded).length +
      tickets.where((e) => e.status == BookingItemStatus.notNeeded).length;

  int get actionableTotal => totalCount - notNeededCount;

  int get pendingCount => totalCount - bookedCount - notNeededCount;

  int get confirmedManualTotal {
    var sum = 0;
    for (final t in transports) {
      if (t.manualCost != null) sum += t.manualCost!;
    }
    for (final h in hotels) {
      if (h.manualCost != null) sum += h.manualCost!;
    }
    for (final tk in tickets) {
      if (tk.manualCost != null) sum += tk.manualCost!;
    }
    return sum;
  }
}

/// 一站式票务与预订聚合器（纯函数领域层，与 `server/src/booking.js` 算法严格对齐）
class BookingManifestBuilder {
  BookingManifestBuilder._();

  static String _fmtDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static String _cleanCity(String? raw) {
    if (raw == null) return '';
    return raw.trim().replaceAll(RegExp(r'(市|地区|自治州|特别行政区)$'), '');
  }

  static String _cityOf(Location? loc) {
    if (loc == null) return '';
    final c = _cleanCity(loc.city);
    if (c.isNotEmpty) return c;
    return _cleanCity(loc.cityName);
  }

  static List<BookingPlatformLink> buildHotelLinks({
    required String name,
    required String city,
    required String checkIn,
    required String checkOut,
  }) {
    final kw = Uri.encodeQueryComponent(name);
    final cityEnc = Uri.encodeQueryComponent(city);
    final searchFull = Uri.encodeComponent('${city.isEmpty ? '' : '$city '}$name');
    final params = <String>[
      'keyword=$kw',
      if (city.isNotEmpty) 'cityName=$cityEnc',
      if (checkIn.isNotEmpty) 'checkIn=${Uri.encodeQueryComponent(checkIn)}',
      if (checkOut.isNotEmpty) 'checkOut=${Uri.encodeQueryComponent(checkOut)}',
    ].join('&');

    return <BookingPlatformLink>[
      BookingPlatformLink(
        platform: 'ctrip',
        label: '携程查房型',
        url: 'https://m.ctrip.com/webapp/hotel/list?$params',
      ),
      BookingPlatformLink(
        platform: 'qunar',
        label: '去哪儿酒店',
        url: 'https://touch.qunar.com/hotel/hotellist?city=$cityEnc&keywords=$kw'
            '${checkIn.isNotEmpty ? '&checkInDate=${Uri.encodeQueryComponent(checkIn)}' : ''}'
            '${checkOut.isNotEmpty ? '&checkOutDate=${Uri.encodeQueryComponent(checkOut)}' : ''}',
      ),
      BookingPlatformLink(
        platform: 'meituan',
        label: '美团酒店比价',
        url: 'https://i.meituan.com/s/$searchFull',
      ),
      BookingPlatformLink(
        platform: 'fliggy',
        label: '飞猪酒店',
        url: 'https://h5.m.taobao.com/trip/hotel/searchlist/index.html?$params',
      ),
      BookingPlatformLink(
        platform: 'amap',
        label: '高德位置',
        url: 'https://uri.amap.com/search?keyword=${Uri.encodeQueryComponent('${city.isEmpty ? '' : '$city '}$name')}',
        needsConfirm: false,
      ),
    ];
  }

  static List<BookingPlatformLink> buildTransitLinks({
    required TransportType vehicle,
    required String depCity,
    required String arrCity,
    required String date,
  }) {
    final dep = Uri.encodeQueryComponent(depCity);
    final arr = Uri.encodeQueryComponent(arrCity);
    final dt = Uri.encodeQueryComponent(date);

    if (vehicle == TransportType.flight) {
      return <BookingPlatformLink>[
        BookingPlatformLink(
          platform: 'ctrip',
          label: '携程机票',
          url: 'https://m.ctrip.com/html5/flight/swift/index?dcity=$dep&acity=$arr&ddate=$dt',
        ),
        BookingPlatformLink(
          platform: 'qunar',
          label: '去哪儿机票',
          url: 'https://touch.qunar.com/flight/domestic/list?depCity=$dep&arrCity=$arr&depDate=$dt',
        ),
        BookingPlatformLink(
          platform: 'fliggy',
          label: '飞猪机票',
          url: 'https://h5.m.taobao.com/trip/flight/search/index.html?depCityName=$dep&arrCityName=$arr&depDate=$dt',
        ),
        BookingPlatformLink(
          platform: 'meituan',
          label: '美团机票',
          url: 'https://i.meituan.com/s/${Uri.encodeComponent('$depCity到$arrCity 机票')}',
        ),
      ];
    }
    if (vehicle == TransportType.bus || vehicle == TransportType.ship) {
      final noun = vehicle == TransportType.ship ? '船票' : '汽车票';
      return <BookingPlatformLink>[
        BookingPlatformLink(
          platform: 'ctrip',
          label: '携程$noun',
          url: 'https://m.ctrip.com/webapp/bus/?from=$dep&to=$arr&date=$dt',
        ),
        BookingPlatformLink(
          platform: 'qunar',
          label: '去哪儿$noun',
          url: 'https://touch.qunar.com/bus/list?from=$dep&to=$arr&date=$dt',
        ),
        BookingPlatformLink(
          platform: 'fliggy',
          label: '飞猪$noun',
          url: 'https://h5.m.taobao.com/trip/bus/search/index.html?depCity=$dep&arrCity=$arr&depDate=$dt',
        ),
        BookingPlatformLink(
          platform: 'meituan',
          label: '美团$noun',
          url: 'https://i.meituan.com/s/${Uri.encodeComponent('$depCity到$arrCity $noun')}',
        ),
      ];
    }
    return <BookingPlatformLink>[
      BookingPlatformLink(
        platform: 'railway12306',
        label: '12306查余票',
        url: 'https://kyfw.12306.cn/otn/leftTicket/init?linktypeid=dc&fs=$dep&ts=$arr&date=$dt',
      ),
      BookingPlatformLink(
        platform: 'ctrip',
        label: '携程火车票',
        url: 'https://m.ctrip.com/webapp/train/v2/index?departCityName=$dep&arriveCityName=$arr&departDate=$dt',
      ),
      BookingPlatformLink(
        platform: 'qunar',
        label: '去哪儿火车票',
        url: 'https://touch.qunar.com/train/list?startStation=$dep&endStation=$arr&date=$dt',
      ),
      BookingPlatformLink(
        platform: 'fliggy',
        label: '飞猪火车票',
        url: 'https://h5.m.taobao.com/trip/train/search/index.html?depCity=$dep&arrCity=$arr&depDate=$dt',
      ),
      BookingPlatformLink(
        platform: 'meituan',
        label: '美团火车票',
        url: 'https://i.meituan.com/s/${Uri.encodeComponent('$depCity到$arrCity 火车票')}',
      ),
    ];
  }

  static List<BookingPlatformLink> buildTicketLinks({
    required String name,
    required String city,
  }) {
    final full = '${city.isEmpty ? '' : '$city '}$name';
    return <BookingPlatformLink>[
      BookingPlatformLink(
        platform: 'ctrip',
        label: '携程门票',
        url: 'https://piao.ctrip.com/ticket/list?keyword=${Uri.encodeQueryComponent(full)}',
      ),
      BookingPlatformLink(
        platform: 'qunar',
        label: '去哪儿门票',
        url: 'https://touch.piao.qunar.com/touch/list.htm?keyword=${Uri.encodeQueryComponent(full)}',
      ),
      BookingPlatformLink(
        platform: 'meituan',
        label: '美团门票/团购',
        url: 'https://www.meituan.com/s/${Uri.encodeComponent(full)}',
      ),
      BookingPlatformLink(
        platform: 'fliggy',
        label: '飞猪门票',
        url: 'https://h5.m.taobao.com/trip/ticket/search/index.html?keyword=${Uri.encodeQueryComponent(full)}',
      ),
      BookingPlatformLink(
        platform: 'amap',
        label: '高德导航',
        url: 'https://uri.amap.com/search?keyword=${Uri.encodeQueryComponent(full)}',
        needsConfirm: false,
      ),
    ];
  }

  /// 从 [Trip] 构建一站式预订与凭证清单
  static TripBookingManifest build(Trip trip) {
    final adults = trip.adults < 1 ? 1 : trip.adults;
    final children = trip.children < 0 ? 0 : trip.children;
    final peopleCount = adults + children;
    final rooms = trip.rooms < 1 ? 1 : trip.rooms;
    final homeCity = _cleanCity(trip.homeLocation?.city);

    final transports = <TransitBookingItem>[];
    final hotels = <HotelBookingItem>[];
    final tickets = <TicketBookingItem>[];

    final flat = <({int dayIdx, String date, int dayNumber, Location loc})>[];
    for (var di = 0; di < trip.days.length; di++) {
      final day = trip.days[di];
      final date = _fmtDate(day.date);
      for (final loc in day.locations) {
        flat.add((dayIdx: di, date: date, dayNumber: day.dayNumber, loc: loc));
      }
    }

    // 1. 跨城交通票务
    for (var i = 0; i < flat.length; i++) {
      final entry = flat[i];
      final loc = entry.loc;
      final t = loc.transport;
      if (t == null || t.scope != TransportScope.intercity) continue;

      final prevLoc = i > 0 ? flat[i - 1].loc : null;
      final depCity = _cityOf(prevLoc).isNotEmpty ? _cityOf(prevLoc) : homeCity;
      final arrCity = _cityOf(loc);
      final unit = (t.price != null && t.price! > 0) ? t.price : null;
      final refTotal = unit != null ? (unit * peopleCount).round() : null;

      transports.add(
        TransitBookingItem(
          id: 'transit:${loc.id}',
          locationId: loc.id,
          dayNumber: entry.dayNumber,
          date: entry.date,
          vehicle: t.type,
          flightNumber: t.flightNumber,
          depCity: depCity,
          depHub: (prevLoc != null && prevLoc.type == LocationType.transport)
              ? prevLoc.name
              : depCity,
          arrCity: arrCity,
          arrHub: loc.name,
          departureTime: t.departureTime,
          arrivalTime: t.arrivalTime,
          durationMinutes: t.durationMinutes,
          isFixed: t.isScheduled,
          estimated: t.isEstimate,
          peopleCount: peopleCount,
          unitPrice: unit,
          referenceTotal: refTotal,
          manualCost: loc.manualCost,
          status: BookingItemStatus.normalize(
            loc.bookingStatus,
            voucherCode: loc.voucherCode,
          ),
          voucherCode: loc.voucherCode,
          voucherNote: loc.voucherNote,
          links: buildTransitLinks(
            vehicle: t.type,
            depCity: depCity,
            arrCity: arrCity,
            date: entry.date,
          ),
        ),
      );
    }

    // 2. 酒店住宿（自动合并连续夜晚的同一家酒店）
    final nightly = <({int dayIdx, DateTime dateObj, int dayNumber, Location loc})>[];
    for (var di = 0; di < trip.days.length; di++) {
      final day = trip.days[di];
      for (final loc in day.locations) {
        if (loc.type == LocationType.hotel && !loc.isDayStartAnchor) {
          nightly.add((
            dayIdx: di,
            dateObj: DateTime(day.date.year, day.date.month, day.date.day),
            dayNumber: day.dayNumber,
            loc: loc,
          ));
        }
      }
    }

    var cursor = 0;
    while (cursor < nightly.length) {
      final head = nightly[cursor];
      final headCity = _cityOf(head.loc);
      final group = [head];

      while (cursor + 1 < nightly.length) {
        final next = nightly[cursor + 1];
        final nextCity = _cityOf(next.loc);
        final contiguous = next.dayIdx == group.last.dayIdx + 1;
        final sameName = next.loc.name.trim() == head.loc.name.trim();
        final sameCity = headCity.isEmpty || nextCity.isEmpty || headCity == nextCity;
        if (contiguous && sameName && sameCity) {
          group.add(next);
          cursor++;
        } else {
          break;
        }
      }
      cursor++;

      final checkIn = _fmtDate(head.dateObj);
      final checkOut = _fmtDate(group.last.dateObj.add(const Duration(days: 1)));
      final statuses = group
          .map((g) => BookingItemStatus.normalize(
                g.loc.bookingStatus,
                voucherCode: g.loc.voucherCode,
              ))
          .toList();
      final voucherCode = group
          .map((g) => g.loc.voucherCode)
          .firstWhere((v) => v != null && v.trim().isNotEmpty, orElse: () => null);
      final voucherNote = group
          .map((g) => g.loc.voucherNote)
          .firstWhere((v) => v != null && v.trim().isNotEmpty, orElse: () => null);

      String mergedStatus = BookingItemStatus.pending;
      if (voucherCode != null || statuses.contains(BookingItemStatus.booked)) {
        mergedStatus = BookingItemStatus.booked;
      } else if (statuses.every((s) => s == BookingItemStatus.notNeeded)) {
        mergedStatus = BookingItemStatus.notNeeded;
      }

      int? mergedManualCost;
      for (final g in group) {
        if (g.loc.manualCost != null && g.loc.manualCost! >= 0) {
          mergedManualCost = (mergedManualCost ?? 0) + g.loc.manualCost!;
        }
      }

      hotels.add(
        HotelBookingItem(
          id: 'hotel:${head.loc.id}',
          primaryLocationId: head.loc.id,
          locationIds: group.map((g) => g.loc.id).toList(),
          dayNumbers: group.map((g) => g.dayNumber).toList(),
          name: head.loc.name,
          city: headCity,
          address: head.loc.address,
          rating: head.loc.rating,
          checkIn: checkIn,
          checkOut: checkOut,
          nights: group.length,
          rooms: rooms,
          roomType: trip.roomType,
          adults: adults,
          children: children,
          candidates: head.loc.hotelCandidates ?? const <Map<String, dynamic>>[],
          manualCost: mergedManualCost,
          status: mergedStatus,
          voucherCode: voucherCode,
          voucherNote: voucherNote,
          links: buildHotelLinks(
            name: head.loc.name,
            city: headCity,
            checkIn: checkIn,
            checkOut: checkOut,
          ),
        ),
      );
    }

    // 3. 景点门票与预约
    final reservationRe = RegExp(r'博物|故宫|纪念馆|科技馆|美术馆|迪士尼|环球|乐园|海洋馆');
    for (final entry in flat) {
      final loc = entry.loc;
      if (loc.type != LocationType.attraction) continue;
      final city = _cityOf(loc);

      tickets.add(
        TicketBookingItem(
          id: 'ticket:${loc.id}',
          locationId: loc.id,
          dayNumber: entry.dayNumber,
          date: entry.date,
          name: loc.name,
          city: city,
          address: loc.address,
          arrivalTime: loc.arrivalTime,
          openTime: loc.openTime,
          closeTime: loc.closeTime,
          lastEntryTime: loc.lastEntryTime,
          closedOnDate: loc.closedOnDate,
          holidayName: loc.holidayName,
          holidayStatus: loc.holidayStatus,
          reservationHint: reservationRe.hasMatch(loc.name)
              ? '热门场馆建议提前 3-7 天实名预约'
              : null,
          peopleCount: peopleCount,
          manualCost: loc.manualCost,
          status: BookingItemStatus.normalize(
            loc.bookingStatus,
            voucherCode: loc.voucherCode,
          ),
          voucherCode: loc.voucherCode,
          voucherNote: loc.voucherNote,
          links: buildTicketLinks(name: loc.name, city: city),
        ),
      );
    }

    return TripBookingManifest(
      transports: transports,
      hotels: hotels,
      tickets: tickets,
    );
  }

  /// 将连住酒店的凭证与实付总价回写到 [Trip]：
  /// - 所有关联晚的 `bookingStatus` / `voucherCode` / `voucherNote` 同步更新；
  /// - `manualCost` **只写入首晚**、后续连住晚置 `null`，保证 `CostAggregator` 全程不双计！
  static void applyHotelVoucher(
    Trip trip,
    HotelBookingItem item, {
    required String status,
    String? voucherCode,
    String? voucherNote,
    int? totalManualCost,
  }) {
    final idSet = item.locationIds.toSet();
    final cleanCode = (voucherCode != null && voucherCode.trim().isNotEmpty)
        ? voucherCode.trim()
        : null;
    final cleanNote = (voucherNote != null && voucherNote.trim().isNotEmpty)
        ? voucherNote.trim()
        : null;

    for (final day in trip.days) {
      for (final loc in day.locations) {
        if (!idSet.contains(loc.id)) continue;
        loc.bookingStatus = status;
        loc.voucherCode = cleanCode;
        loc.voucherNote = cleanNote;
        if (loc.id == item.primaryLocationId) {
          loc.manualCost = totalManualCost;
        } else {
          loc.manualCost = null;
        }
      }
    }
  }

  /// 将已订车票/机票班次、时刻、凭证与实付金额回写到跨城节点，并可锚定为固定班次（`isFixed = true`）
  static bool applyTransitVoucherAndSchedule(
    Trip trip,
    String locationId, {
    required String status,
    String? flightNumber,
    String? departureTime,
    String? arrivalTime,
    int? totalManualCost,
    String? voucherCode,
    String? voucherNote,
  }) {
    var scheduleChanged = false;
    final hhmmRe = RegExp(r'^([01]?\d|2[0-3]):([0-5]\d)$');

    for (final day in trip.days) {
      for (final loc in day.locations) {
        if (loc.id != locationId) continue;
        loc.bookingStatus = status;
        loc.voucherCode = (voucherCode != null && voucherCode.trim().isNotEmpty)
            ? voucherCode.trim()
            : null;
        loc.voucherNote = (voucherNote != null && voucherNote.trim().isNotEmpty)
            ? voucherNote.trim()
            : null;
        loc.manualCost = totalManualCost;

        final t = loc.transport;
        if (t != null) {
          if (flightNumber != null && flightNumber.trim().isNotEmpty) {
            t.flightNumber = flightNumber.trim().toUpperCase();
          }
          final dep = departureTime?.trim() ?? '';
          final arr = arrivalTime?.trim() ?? '';
          if (hhmmRe.hasMatch(dep) && hhmmRe.hasMatch(arr)) {
            final depParts = dep.split(':').map(int.parse).toList();
            final arrParts = arr.split(':').map(int.parse).toList();
            final depPad =
                '${depParts[0].toString().padLeft(2, '0')}:${depParts[1].toString().padLeft(2, '0')}';
            final arrPad =
                '${arrParts[0].toString().padLeft(2, '0')}:${arrParts[1].toString().padLeft(2, '0')}';
            if (t.departureTime != depPad || t.arrivalTime != arrPad) {
              scheduleChanged = true;
            }
            t.departureTime = depPad;
            t.arrivalTime = arrPad;
            var dur = (arrParts[0] * 60 + arrParts[1]) -
                (depParts[0] * 60 + depParts[1]);
            if (dur <= 0) dur += 1440;
            t.durationMinutes = dur;
            t.isFixed = true;
            t.estimated = false;
            loc.arrivalTime = arrPad;
            final stay = loc.stayMinutes ?? 45;
            final leaveMin = (arrParts[0] * 60 + arrParts[1] + stay) % 1440;
            loc.leaveTime =
                '${(leaveMin ~/ 60).toString().padLeft(2, '0')}:${(leaveMin % 60).toString().padLeft(2, '0')}';
          }
        }
      }
    }
    return scheduleChanged;
  }

  /// 回写单张景点门票凭证与实付金额
  static void applyTicketVoucher(
    Trip trip,
    String locationId, {
    required String status,
    String? voucherCode,
    String? voucherNote,
    int? totalManualCost,
  }) {
    for (final day in trip.days) {
      for (final loc in day.locations) {
        if (loc.id != locationId) continue;
        loc.bookingStatus = status;
        loc.voucherCode = (voucherCode != null && voucherCode.trim().isNotEmpty)
            ? voucherCode.trim()
            : null;
        loc.voucherNote = (voucherNote != null && voucherNote.trim().isNotEmpty)
            ? voucherNote.trim()
            : null;
        loc.manualCost = totalManualCost;
      }
    }
  }
}
