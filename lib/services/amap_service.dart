import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';

/// 高德地图 Web API 服务
/// 所有请求经后端代理转发（Key 仅存于服务端 .env，客户端零密钥）
/// 代理返回与高德完全一致的结构，模型解析不受影响
class AmapService {
  static const Duration _timeout = Duration(seconds: 15);

  String get _baseUrl => '${AppConfig.serverBaseUrl}/api/amap/v3';

  /// POI 关键字搜索（融合 /v3/place/text 与 /v3/assistant/inputtips，防高德空数组崩溃，正确解析 cityname/adname）
  Future<List<AmapPoi>> searchPoi(
    String keyword, {
    String? city,
    bool cityLimit = false,
    bool forHome = false,
  }) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return [];
    final cleanCity = (city ?? '').trim();

    final textFuture = () async {
      try {
        final params = <String, String>{
          'keywords': kw,
          'city': cleanCity,
          'citylimit': (cityLimit && cleanCity.isNotEmpty) ? 'true' : 'false',
          'output': 'json',
          'offset': '30',
          'page': '1',
          'extensions': 'all',
        };
        final uri = Uri.parse('$_baseUrl/place/text').replace(queryParameters: params);
        final response = await http.get(uri).timeout(_timeout);
        if (response.statusCode == 200) {
          final data = jsonDecode(utf8.decode(response.bodyBytes));
          if (data is Map && data['status'] == '1' && data['pois'] is List) {
            final list = <AmapPoi>[];
            for (final raw in data['pois'] as List) {
              if (raw is! Map) continue;
              try {
                final poi = AmapPoi.fromJson(Map<String, dynamic>.from(raw));
                if (poi.name.isNotEmpty && poi.lat != null && poi.lng != null) {
                  list.add(poi);
                }
              } catch (e) {
                debugPrint('单条 POI 解析跳过: $e');
              }
            }
            return (ok: true, items: list);
          }
        }
        return (ok: false, items: const <AmapPoi>[]);
      } catch (e) {
        debugPrint('place/text 搜索失败: $e');
        return (ok: false, items: const <AmapPoi>[]);
      }
    }();

    final tipsFuture = () async {
      try {
        final params = <String, String>{
          'keywords': kw,
          'city': cleanCity,
          'citylimit': (cityLimit && cleanCity.isNotEmpty) ? 'true' : 'false',
          'datatype': 'all',
        };
        final uri = Uri.parse('$_baseUrl/assistant/inputtips').replace(queryParameters: params);
        final response = await http.get(uri).timeout(_timeout);
        if (response.statusCode == 200) {
          final data = jsonDecode(utf8.decode(response.bodyBytes));
          if (data is Map && data['status'] == '1' && data['tips'] is List) {
            final list = <AmapPoi>[];
            for (final raw in data['tips'] as List) {
              if (raw is! Map) continue;
              try {
                final poi = AmapPoi.fromInputTip(Map<String, dynamic>.from(raw));
                if (poi != null && poi.name.isNotEmpty && poi.lat != null && poi.lng != null) {
                  list.add(poi);
                }
              } catch (e) {
                debugPrint('单条 inputtip 解析跳过: $e');
              }
            }
            return (ok: true, items: list);
          }
        }
        return (ok: false, items: const <AmapPoi>[]);
      } catch (e) {
        debugPrint('inputtips 搜索失败: $e');
        return (ok: false, items: const <AmapPoi>[]);
      }
    }();

    final results = await Future.wait([textFuture, tipsFuture]);
    final textRes = results[0];
    final tipsRes = results[1];

    if (!textRes.ok && !tipsRes.ok) {
      throw Exception('网络连接失败，请检查网络后重试');
    }

    final merged = <AmapPoi>[];
    final seenIds = <String>{};
    final seenKeys = <String>{};

    void addUnique(AmapPoi p) {
      final id = p.id.trim();
      final key = '${p.name}|${p.lat!.toStringAsFixed(3)}|${p.lng!.toStringAsFixed(3)}';
      if (id.isNotEmpty && seenIds.contains(id)) return;
      if (seenKeys.contains(key)) return;
      if (id.isNotEmpty) seenIds.add(id);
      seenKeys.add(key);
      merged.add(p);
    }

    // 设家时：把小区/楼宇/门牌精确匹配的 inputtips 也提前融入
    if (forHome) {
      for (final p in tipsRes.items) {
        if (p.name.contains(kw)) addUnique(p);
      }
      for (final p in textRes.items) {
        addUnique(p);
      }
      for (final p in tipsRes.items) {
        addUnique(p);
      }
    } else {
      for (final p in textRes.items) {
        addUnique(p);
      }
      for (final p in tipsRes.items) {
        addUnique(p);
      }
    }

    return merged;
  }

  /// 获取 POI 详情
  Future<AmapPoi?> getPoiDetail(String poiId) async {
    try {
      final params = {
        'id': poiId,
        'extensions': 'all',
      };

      final uri = Uri.parse('$_baseUrl/place/detail').replace(queryParameters: params);
      final response = await http.get(uri).timeout(_timeout);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['status'] == '1' && data['pois'] != null) {
          final pois = data['pois'] as List;
          if (pois.isNotEmpty) {
            return AmapPoi.fromJson(pois.first);
          }
        }
      }
      return null;
    } catch (e) {
      debugPrint('获取详情失败: $e');
      return null;
    }
  }

  /// 驾车路线规划
  /// https://lbs.amap.com/api/webservice/guide/newroute/route
  Future<AmapRoute?> drivingRoute({
    required double originLng,
    required double originLat,
    required double destinationLng,
    required double destinationLat,
  }) async {
    try {
      final params = {
        'origin': '$originLng,$originLat',
        'destination': '$destinationLng,$destinationLat',
        'strategy': '0', // 0：最快速模式
        'extensions': 'all',
      };

      final uri = Uri.parse('$_baseUrl/direction/driving').replace(queryParameters: params);
      final response = await http.get(uri).timeout(_timeout);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['status'] == '1' && data['route'] != null) {
          return AmapRoute.fromJson(data['route']);
        }
      }
      return null;
    } catch (e) {
      debugPrint('路线规划失败: $e');
      return null;
    }
  }

  /// 公交路线规划
  Future<AmapRoute?> transitRoute({
    required double originLng,
    required double originLat,
    required double destinationLng,
    required double destinationLat,
    String? city,
  }) async {
    try {
      final params = {
        'origin': '$originLng,$originLat',
        'destination': '$destinationLng,$destinationLat',
        'city': city ?? 'beijing',
        'strategy': '0', // 0：最快捷
        'extensions': 'all',
      };

      final uri = Uri.parse('$_baseUrl/direction/transit/integrated').replace(queryParameters: params);
      final response = await http.get(uri).timeout(_timeout);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['status'] == '1' && data['route'] != null) {
          return AmapRoute.fromJson(data['route']);
        }
      }
      return null;
    } catch (e) {
      debugPrint('公交路线规划失败: $e');
      return null;
    }
  }

  /// 步行路线规划
  Future<AmapRoute?> walkingRoute({
    required double originLng,
    required double originLat,
    required double destinationLng,
    required double destinationLat,
  }) async {
    try {
      final params = {
        'origin': '$originLng,$originLat',
        'destination': '$destinationLng,$destinationLat',
        'extensions': 'all',
      };

      final uri = Uri.parse('$_baseUrl/direction/walking').replace(queryParameters: params);
      final response = await http.get(uri).timeout(_timeout);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['status'] == '1' && data['route'] != null) {
          return AmapRoute.fromJson(data['route']);
        }
      }
      return null;
    } catch (e) {
      debugPrint('步行路线规划失败: $e');
      return null;
    }
  }

  /// 地理编码（地址转坐标）
  Future<AmapGeocode?> geocode(String address, {String? city}) async {
    try {
      final params = {
        'address': address,
        'city': city ?? '',
      };

      final uri = Uri.parse('$_baseUrl/geocode/geo').replace(queryParameters: params);
      final response = await http.get(uri).timeout(_timeout);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['status'] == '1' && data['geocodes'] != null) {
          final geocodes = data['geocodes'] as List;
          if (geocodes.isNotEmpty) {
            return AmapGeocode.fromJson(geocodes.first);
          }
        }
      }
      return null;
    } catch (e) {
      debugPrint('地理编码失败: $e');
      return null;
    }
  }

  /// 逆地理编码（坐标转地址）
  Future<AmapReGeocode?> reGeocode(double lng, double lat) async {
    try {
      final params = {
        'location': '$lng,$lat',
        'extensions': 'all',
        'radius': '1000',
      };

      final uri = Uri.parse('$_baseUrl/geocode/regeo').replace(queryParameters: params);
      final response = await http.get(uri).timeout(_timeout);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['status'] == '1' && data['regeocode'] != null) {
          return AmapReGeocode.fromJson(data['regeocode']);
        }
      }
      return null;
    } catch (e) {
      debugPrint('逆地理编码失败: $e');
      return null;
    }
  }
}

/// POI 点位
class AmapPoi {
  final String id;
  final String name;
  final String type;
  final String typecode;
  final String address;
  final String location; // 经纬度 "lng,lat"
  final String city;
  final String district;
  final double? lat;
  final double? lng;

  AmapPoi({
    required this.id,
    required this.name,
    required this.type,
    required this.typecode,
    required this.address,
    required this.location,
    required this.city,
    required this.district,
    this.lat,
    this.lng,
  });

  static String _str(dynamic v) {
    if (v is String) return v.trim();
    if (v is num) return v.toString();
    return '';
  }

  static String _cleanCityName(String raw) {
    var t = raw.trim();
    if (t.endsWith('特别行政区')) return t.substring(0, t.length - 5);
    if (t.endsWith('市') && t.length > 2) return t.substring(0, t.length - 1);
    return t;
  }

  static (String city, String district) _extractCityAndDistrict(Map<String, dynamic> json) {
    String firstNonEmpty(List<String> list) {
      for (final s in list) {
        if (s.isNotEmpty) return s;
      }
      return '';
    }

    var rawCity = firstNonEmpty([
      _str(json['city']),
      _str(json['cityname']),
      _str(json['pname']),
    ]);
    var rawDistrict = firstNonEmpty([
      _str(json['district']),
      _str(json['adname']),
    ]);

    // inputtips 接口经常把「北京市朝阳区」合并放在 district 字段里
    if (rawCity.isEmpty && rawDistrict.isNotEmpty) {
      final m = RegExp(r'^(.+?(?:市|自治州|地区|特别行政区))(.*)$').firstMatch(rawDistrict);
      if (m != null) {
        rawCity = (m.group(1) ?? '').trim();
        rawDistrict = (m.group(2) ?? '').trim();
      }
    }

    return (_cleanCityName(rawCity), rawDistrict);
  }

  static (double? lat, double? lng, String rawLoc) _parseLocation(Map<String, dynamic> json) {
    var locStr = _str(json['location']);
    if (!locStr.contains(',')) {
      locStr = _str(json['entr_location']);
    }
    if (!locStr.contains(',')) return (null, null, '');
    final parts = locStr.split(',');
    if (parts.length < 2) return (null, null, locStr);
    final lng = double.tryParse(parts[0].trim());
    final lat = double.tryParse(parts[1].trim());
    if (lng == null || lat == null || !lng.isFinite || !lat.isFinite) {
      return (null, null, locStr);
    }
    return (lat, lng, locStr);
  }

  factory AmapPoi.fromJson(Map<String, dynamic> json) {
    final (lat, lng, locStr) = _parseLocation(json);
    final (city, district) = _extractCityAndDistrict(json);

    return AmapPoi(
      id: _str(json['id']),
      name: _str(json['name']),
      type: _str(json['type']),
      typecode: _str(json['typecode']),
      address: _str(json['address']),
      location: locStr,
      city: city,
      district: district,
      lat: lat,
      lng: lng,
    );
  }

  /// 解析高德 /v3/assistant/inputtips 单条结果
  static AmapPoi? fromInputTip(Map<String, dynamic> json) {
    final (lat, lng, locStr) = _parseLocation(json);
    if (lat == null || lng == null) return null;
    final name = _str(json['name']);
    if (name.isEmpty) return null;
    final (city, district) = _extractCityAndDistrict(json);
    final addrRaw = _str(json['address']);
    final address = addrRaw.isNotEmpty
        ? addrRaw
        : [city, district].where((s) => s.isNotEmpty).join('');
    return AmapPoi(
      id: _str(json['id']),
      name: name,
      type: _str(json['type']),
      typecode: _str(json['typecode']),
      address: address,
      location: locStr,
      city: city,
      district: district,
      lat: lat,
      lng: lng,
    );
  }

  String get cityName => city.isNotEmpty ? city : district;
}

/// 路线规划结果
class AmapRoute {
  final String origin; // 起点坐标
  final String destination; // 终点坐标
  final List<AmapPath> paths; // 路线列表
  final int distance; // 总距离(米)
  final int duration; // 总时间(秒)

  AmapRoute({
    required this.origin,
    required this.destination,
    required this.paths,
    required this.distance,
    required this.duration,
  });

  factory AmapRoute.fromJson(Map<String, dynamic> json) {
    List<AmapPath> paths = [];
    if (json['paths'] != null) {
      final pathList = json['paths'] as List;
      paths = pathList.map((p) => AmapPath.fromJson(p)).toList();
    }

    return AmapRoute(
      origin: json['origin'] ?? '',
      destination: json['destination'] ?? '',
      paths: paths,
      distance: int.tryParse(json['distance']?.toString() ?? '0') ?? 0,
      duration: int.tryParse(json['duration']?.toString() ?? '0') ?? 0,
    );
  }

  String get durationText {
    final hours = duration ~/ 3600;
    final mins = (duration % 3600) ~/ 60;
    if (hours > 0) {
      return '$hours小时$mins分钟';
    }
    return '$mins分钟';
  }

  String get distanceText {
    if (distance >= 1000) {
      return '${(distance / 1000).toStringAsFixed(1)}公里';
    }
    return '$distance米';
  }
}

/// 单条路线
class AmapPath {
  final int distance; // 距离(米)
  final int duration; // 时间(秒)
  final List<AmapStep> steps; // 步骤列表

  AmapPath({
    required this.distance,
    required this.duration,
    required this.steps,
  });

  factory AmapPath.fromJson(Map<String, dynamic> json) {
    List<AmapStep> steps = [];
    if (json['steps'] != null) {
      final stepList = json['steps'] as List;
      steps = stepList.map((s) => AmapStep.fromJson(s)).toList();
    }

    return AmapPath(
      distance: int.tryParse(json['distance']?.toString() ?? '0') ?? 0,
      duration: int.tryParse(json['duration']?.toString() ?? '0') ?? 0,
      steps: steps,
    );
  }
}

/// 路线步骤
class AmapStep {
  final String instruction; // 导航描述
  final String road; // 道路名称
  final int distance; // 距离(米)
  final int duration; // 时间(秒)
  final String polyline; // 坐标点串

  AmapStep({
    required this.instruction,
    required this.road,
    required this.distance,
    required this.duration,
    required this.polyline,
  });

  factory AmapStep.fromJson(Map<String, dynamic> json) {
    return AmapStep(
      instruction: json['instruction'] ?? '',
      road: json['road'] ?? '',
      distance: int.tryParse(json['distance']?.toString() ?? '0') ?? 0,
      duration: int.tryParse(json['duration']?.toString() ?? '0') ?? 0,
      polyline: json['polyline'] ?? '',
    );
  }
}

/// 地理编码结果
class AmapGeocode {
  final String province;
  final String city;
  final String district;
  final String location; // "lng,lat"

  AmapGeocode({
    required this.province,
    required this.city,
    required this.district,
    required this.location,
  });

  factory AmapGeocode.fromJson(Map<String, dynamic> json) {
    return AmapGeocode(
      province: json['province'] ?? '',
      city: json['city'] ?? '',
      district: json['district'] ?? '',
      location: json['location'] ?? '',
    );
  }

  double? get lat {
    if (location.isEmpty || !location.contains(',')) return null;
    return double.tryParse(location.split(',')[1]);
  }

  double? get lng {
    if (location.isEmpty || !location.contains(',')) return null;
    return double.tryParse(location.split(',')[0]);
  }
}

/// 逆地理编码结果
class AmapReGeocode {
  final String province;
  final String city;
  final String district;
  final String township;
  final String street;
  final String number;
  final String description;

  AmapReGeocode({
    required this.province,
    required this.city,
    required this.district,
    required this.township,
    required this.street,
    required this.number,
    required this.description,
  });

  factory AmapReGeocode.fromJson(Map<String, dynamic> json) {
    final rawAddr = json['addressComponent'];
    final address = rawAddr is Map ? Map<String, dynamic>.from(rawAddr) : const <String, dynamic>{};
    String str(dynamic v) => v is String ? v.trim() : (v is num ? v.toString() : '');
    final province = str(address['province']);
    var city = str(address['city']);
    if (city.isEmpty) city = province;
    if (city.endsWith('市') && city.length > 2) {
      city = city.substring(0, city.length - 1);
    } else if (city.endsWith('特别行政区')) {
      city = city.substring(0, city.length - 5);
    }
    final streetNum = address['streetNumber'];
    final streetMap = streetNum is Map ? Map<String, dynamic>.from(streetNum) : const <String, dynamic>{};
    return AmapReGeocode(
      province: province,
      city: city,
      district: str(address['district']),
      township: str(address['township']),
      street: str(address['street']).isNotEmpty ? str(address['street']) : str(streetMap['street']),
      number: str(address['number']).isNotEmpty ? str(address['number']) : str(streetMap['number']),
      description: str(json['formatted_address']),
    );
  }

  String get fullAddress => description;
}

/// 跨城公共交通班次
class IntercityTransitLine {
  final String type; // 交通类型：flight(飞机), train(火车), bus(汽车)
  final String lineName; // 航班号/车次号
  final String departureTime; // 出发时间
  final String arrivalTime; // 到达时间
  final int duration; // 耗时(分钟)
  final double? price; // 价格(元)
  final String? airline; // 航空公司
  final String? airport; // 出发/到达机场

  IntercityTransitLine({
    required this.type,
    required this.lineName,
    required this.departureTime,
    required this.arrivalTime,
    required this.duration,
    this.price,
    this.airline,
    this.airport,
  });

  factory IntercityTransitLine.fromJson(Map<String, dynamic> json, String type) {
    return IntercityTransitLine(
      type: type,
      lineName: json['line_name'] ?? json['flight_no'] ?? json['train_no'] ?? '',
      departureTime: json['dep_time'] ?? '',
      arrivalTime: json['arr_time'] ?? '',
      duration: int.tryParse(json['duration']?.toString() ?? '0') ?? 0,
      price: double.tryParse(json['price']?.toString() ?? ''),
      airline: json['airline'],
      airport: json['dep_airport'] ?? json['arr_airport'],
    );
  }

  String get typeIcon {
    switch (type) {
      case 'flight':
        return '✈️';
      case 'train':
        return '🚄';
      case 'bus':
        return '🚌';
      default:
        return '🚗';
    }
  }

  String get typeName {
    switch (type) {
      case 'flight':
        return '飞机';
      case 'train':
        return '火车';
      case 'bus':
        return '汽车';
      default:
        return '其他';
    }
  }
}

/// 跨城公共交通规划结果
class IntercityTransitResult {
  final String origin;
  final String destination;
  final List<IntercityTransitLine> flights;
  final List<IntercityTransitLine> trains;
  final List<IntercityTransitLine> buses;

  IntercityTransitResult({
    required this.origin,
    required this.destination,
    required this.flights,
    required this.trains,
    required this.buses,
  });

  List<IntercityTransitLine> get allLines => [...flights, ...trains, ...buses];
}

/// 高德跨城公共交通规划 API
/// https://lbs.amap.com/api/webservice/guide/newroute/intercity-transit
Future<IntercityTransitResult?> getIntercityTransit({
  required double originLng,
  required double originLat,
  required double destinationLng,
  required double destinationLat,
  String? originCity,
  String? destinationCity,
}) async {
  try {
    final params = <String, String>{
      'origin': '$originLng,$originLat',
      'destination': '$destinationLng,$destinationLat',
      'strategy': '0', // 0:最经济, 1:最快捷, 2:最少换乘
      'extensions': 'all',
    };

    // 添加城市名称（如果提供）
    if (originCity != null && originCity.isNotEmpty) {
      params['city'] = originCity;
    }
    if (destinationCity != null && destinationCity.isNotEmpty) {
      params['destinationCity'] = destinationCity;
    }

    final uri = Uri.parse('${AppConfig.serverBaseUrl}/api/amap/v3/intercity/transit').replace(queryParameters: params);

    final response = await http.get(uri).timeout(const Duration(seconds: 15));

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
  
      if (data['status'] != '1') {
        return null;
      }

      final List<IntercityTransitLine> flights = [];
      final List<IntercityTransitLine> trains = [];
      final List<IntercityTransitLine> buses = [];

        // 解析航班
        if (data['flight'] != null) {
          final flightList = data['flight'] as List;
          for (var f in flightList) {
            flights.add(IntercityTransitLine.fromJson(f, 'flight'));
          }
        }

        // 解析火车
        if (data['train'] != null) {
          final trainList = data['train'] as List;
          for (var t in trainList) {
            trains.add(IntercityTransitLine.fromJson(t, 'train'));
          }
        }

        // 解析汽车
        if (data['bus'] != null) {
          final busList = data['bus'] as List;
          for (var b in busList) {
            buses.add(IntercityTransitLine.fromJson(b, 'bus'));
          }
        }

        return IntercityTransitResult(
          origin: '$originLng,$originLat',
          destination: '$destinationLng,$destinationLat',
          flights: flights,
          trains: trains,
          buses: buses,
        );
      }
      return null;
    } catch (e) {
      debugPrint('跨城公共交通规划失败: $e');
      return null;
    }
  }
