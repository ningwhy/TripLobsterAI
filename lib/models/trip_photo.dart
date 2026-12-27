import 'dart:convert';
import 'dart:typed_data';

/// 照片与行程地点的匹配来源
class PhotoMatchSource {
  /// 基于真实 GPS 经纬度与站点坐标距离命中
  static const String gps = 'gps';

  /// 无 GPS 或距离未命中时，基于拍摄时刻落在当日站点到达~离开时段内命中
  static const String timeWindow = 'timeWindow';

  /// 仅拍摄日期落在行程某一天内，未归入具体站点（诚实标记「旅途随拍」）
  static const String dayOnly = 'dayOnly';

  /// 用户手动指定/调整归属站点
  static const String manual = 'manual';

  const PhotoMatchSource._();

  static String labelOf(String? source) {
    switch (source) {
      case gps:
        return 'GPS定位匹配';
      case timeWindow:
        return '日程时段匹配';
      case manual:
        return '手动归类';
      case dayOnly:
      default:
        return '当日随拍';
    }
  }
}

/// 小队共享/本地归档的行程照片实体（按「地点 × 人物」双维度组织）
///
/// 设计要点：
/// - 原图保留在拍摄者本地设备相册（通过 [localAssetId] 按需加载高清图）；
/// - 跨设备小队同步只传结构化元数据 + 可选轻量缩略图 [thumbBase64]（≤64KB），兼顾组内共享体验与零云存储炸弹；
/// - 人物关联分两层：[uploaderMemberId]（谁拍的）+ [peopleMemberIds]（照片里有哪些同行成员）。
class TripPhoto {
  final String photoId;
  final String tripId;
  final String? localAssetId;
  final String? uploaderMemberId;
  final String? uploaderName;
  final DateTime takenAt;
  final double? latitude;
  final double? longitude;
  final int width;
  final int height;
  final int? dayNumber;
  final String? locationId;
  final String? locationName;
  final String? transportId;
  final String? elementKind; // 'point' | 'line'
  final String? matchSource;
  final List<String> peopleMemberIds;
  final String caption;
  final String? thumbBase64;
  final int updatedAt;
  final bool deleted;

  const TripPhoto({
    required this.photoId,
    required this.tripId,
    required this.takenAt,
    this.localAssetId,
    this.uploaderMemberId,
    this.uploaderName,
    this.latitude,
    this.longitude,
    this.width = 0,
    this.height = 0,
    this.dayNumber,
    this.locationId,
    this.locationName,
    this.transportId,
    this.elementKind,
    this.matchSource,
    this.peopleMemberIds = const <String>[],
    this.caption = '',
    this.thumbBase64,
    int? updatedAt,
    this.deleted = false,
  }) : updatedAt = updatedAt ?? 0;

  bool get hasGps => latitude != null && longitude != null;

  bool get hasMatchedLocation =>
      locationId != null && locationId!.isNotEmpty;

  bool get hasMatchedLine =>
      transportId != null && transportId!.isNotEmpty;

  bool get hasMatchedElement => hasMatchedLocation || hasMatchedLine;

  /// 解码云同步携带的轻量缩略图（无效或缺失时返回 null）
  Uint8List? decodeThumbBytes() {
    final b64 = thumbBase64;
    if (b64 == null || b64.isEmpty) return null;
    try {
      return base64Decode(b64);
    } catch (_) {
      return null;
    }
  }

  /// 该照片是否与指定成员相关（该成员出镜 或 由该成员拍摄）
  bool involvesMember(String memberId, {bool includeUploader = true}) {
    if (peopleMemberIds.contains(memberId)) return true;
    if (includeUploader && uploaderMemberId == memberId) return true;
    return false;
  }

  TripPhoto copyWith({
    String? localAssetId,
    String? uploaderMemberId,
    String? uploaderName,
    int? dayNumber,
    bool clearDayNumber = false,
    String? locationId,
    bool clearLocation = false,
    String? locationName,
    String? transportId,
    bool clearTransport = false,
    String? elementKind,
    String? matchSource,
    List<String>? peopleMemberIds,
    String? caption,
    String? thumbBase64,
    int? updatedAt,
    bool? deleted,
  }) {
    return TripPhoto(
      photoId: photoId,
      tripId: tripId,
      localAssetId: localAssetId ?? this.localAssetId,
      uploaderMemberId: uploaderMemberId ?? this.uploaderMemberId,
      uploaderName: uploaderName ?? this.uploaderName,
      takenAt: takenAt,
      latitude: latitude,
      longitude: longitude,
      width: width,
      height: height,
      dayNumber: clearDayNumber ? null : (dayNumber ?? this.dayNumber),
      locationId: clearLocation ? null : (locationId ?? this.locationId),
      locationName: (clearLocation && clearTransport) ? null : (clearLocation ? null : (locationName ?? this.locationName)),
      transportId: clearTransport ? null : (transportId ?? this.transportId),
      elementKind: clearTransport && clearLocation ? null : (elementKind ?? this.elementKind),
      matchSource: matchSource ?? this.matchSource,
      peopleMemberIds: peopleMemberIds ?? this.peopleMemberIds,
      caption: caption ?? this.caption,
      thumbBase64: thumbBase64 ?? this.thumbBase64,
      updatedAt: updatedAt ?? this.updatedAt,
      deleted: deleted ?? this.deleted,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'photoId': photoId,
        'tripId': tripId,
        'localAssetId': localAssetId,
        'uploaderMemberId': uploaderMemberId,
        'uploaderName': uploaderName,
        'takenAt': takenAt.toIso8601String(),
        'latitude': latitude,
        'longitude': longitude,
        'width': width,
        'height': height,
        'dayNumber': dayNumber,
        'locationId': locationId,
        'locationName': locationName,
        'transportId': transportId,
        'elementKind': elementKind,
        'matchSource': matchSource,
        'peopleMemberIds': peopleMemberIds,
        'caption': caption,
        'thumbBase64': thumbBase64,
        'updatedAt': updatedAt,
        'deleted': deleted,
      };

  factory TripPhoto.fromJson(Map<String, dynamic> json) {
    final rawPeople = json['peopleMemberIds'];
    final people = rawPeople is List
        ? rawPeople.map((e) => e.toString()).where((s) => s.isNotEmpty).toSet().toList()
        : const <String>[];
    return TripPhoto(
      photoId: (json['photoId'] as String?) ?? '',
      tripId: (json['tripId'] as String?) ?? '',
      localAssetId: json['localAssetId'] as String?,
      uploaderMemberId: json['uploaderMemberId'] as String?,
      uploaderName: json['uploaderName'] as String?,
      takenAt: DateTime.tryParse((json['takenAt'] as String?) ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      width: (json['width'] as num?)?.round() ?? 0,
      height: (json['height'] as num?)?.round() ?? 0,
      dayNumber: (json['dayNumber'] as num?)?.round(),
      locationId: json['locationId'] as String?,
      locationName: json['locationName'] as String?,
      transportId: json['transportId'] as String?,
      elementKind: json['elementKind'] as String?,
      matchSource: json['matchSource'] as String?,
      peopleMemberIds: people,
      caption: (json['caption'] as String?) ?? '',
      thumbBase64: json['thumbBase64'] as String?,
      updatedAt: (json['updatedAt'] as num?)?.round() ?? 0,
      deleted: json['deleted'] == true,
    );
  }
}
