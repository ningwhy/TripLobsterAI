/// 航班 / 车次对应的标准交通枢纽信息（用于联动更新起降机场/车站节点与坐标）
class ScheduleHubInfo {
  final String name;
  final String shortName;
  final String city;
  final String address;
  final double? latitude;
  final double? longitude;
  final String? hubKind; // 'airport' | 'station'

  const ScheduleHubInfo({
    required this.name,
    this.shortName = '',
    this.city = '',
    this.address = '',
    this.latitude,
    this.longitude,
    this.hubKind,
  });

  static ScheduleHubInfo? tryFromJson(dynamic raw) {
    if (raw is! Map) return null;
    final json = Map<String, dynamic>.from(raw);
    final name = (json['name'] as String?)?.trim() ?? '';
    if (name.isEmpty) return null;
    return ScheduleHubInfo(
      name: name,
      shortName: (json['shortName'] as String?) ?? '',
      city: (json['city'] as String?) ?? '',
      address: (json['address'] as String?) ?? '',
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      hubKind: json['hubKind'] as String?,
    );
  }
}

/// 可选航班 / 高铁 / 班次时刻条目（对应服务端 `/api/schedules`）
class ScheduleOption {
  final String id;
  final String vehicle; // 'flight' | 'highSpeedTrain' | 'train' | 'bus' | 'ship'
  final String fromCity;
  final String toCity;
  final String scheduleNo;
  final String carrier;
  final String depHub;
  final String arrHub;
  final ScheduleHubInfo? depHubInfo;
  final ScheduleHubInfo? arrHubInfo;
  final int? distanceKm;
  final String depTime; // HH:mm
  final String arrTime; // HH:mm
  final int durationMinutes;
  final bool hubMatched;
  final String source; // 'seed' | 'user'

  const ScheduleOption({
    required this.id,
    required this.vehicle,
    required this.fromCity,
    required this.toCity,
    required this.scheduleNo,
    this.carrier = '',
    this.depHub = '',
    this.arrHub = '',
    this.depHubInfo,
    this.arrHubInfo,
    this.distanceKm,
    required this.depTime,
    required this.arrTime,
    required this.durationMinutes,
    this.hubMatched = false,
    this.source = 'seed',
  });

  String get durationText {
    if (durationMinutes <= 0) return '';
    final h = durationMinutes ~/ 60;
    final m = durationMinutes % 60;
    if (h == 0) return '$m分';
    return m == 0 ? '$h小时' : '$h小时$m分';
  }

  String get hubRouteText {
    if (depHub.isNotEmpty && arrHub.isNotEmpty) return '$depHub → $arrHub';
    return depHub.isNotEmpty ? depHub : arrHub;
  }

  factory ScheduleOption.fromJson(Map<String, dynamic> json) => ScheduleOption(
        id: (json['id'] as String?) ?? '',
        vehicle: (json['vehicle'] as String?) ?? 'flight',
        fromCity: (json['fromCity'] as String?) ?? '',
        toCity: (json['toCity'] as String?) ?? '',
        scheduleNo: (json['scheduleNo'] as String?) ?? '',
        carrier: (json['carrier'] as String?) ?? '',
        depHub: (json['depHub'] as String?) ?? '',
        arrHub: (json['arrHub'] as String?) ?? '',
        depHubInfo: ScheduleHubInfo.tryFromJson(json['depHubInfo']),
        arrHubInfo: ScheduleHubInfo.tryFromJson(json['arrHubInfo']),
        distanceKm: (json['distanceKm'] as num?)?.round(),
        depTime: (json['depTime'] as String?) ?? '',
        arrTime: (json['arrTime'] as String?) ?? '',
        durationMinutes: (json['durationMinutes'] as num?)?.round() ?? 0,
        hubMatched: json['hubMatched'] == true,
        source: (json['source'] as String?) ?? 'seed',
      );
}
