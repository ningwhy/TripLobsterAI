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
        depTime: (json['depTime'] as String?) ?? '',
        arrTime: (json['arrTime'] as String?) ?? '',
        durationMinutes: (json['durationMinutes'] as num?)?.round() ?? 0,
        hubMatched: json['hubMatched'] == true,
        source: (json['source'] as String?) ?? 'seed',
      );
}
