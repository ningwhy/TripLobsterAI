import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../models/schedule_option.dart';

class ApiException implements Exception {
  final String message;
  final int? statusCode;
  ApiException(this.message, {this.statusCode});
  @override
  String toString() => message;
}

/// 后端 API 客户端：统一超时、重试、错误处理
class ApiClient {
  static const Duration _timeout = Duration(seconds: 20);
  static const Duration _longTimeout = Duration(seconds: 60); // AI 生成
  /// 价格查询超时（具名常量，【裁 7】/ 设计 §8 A-3）：单次只发 1 次高德请求，60s 过长
  static const Duration priceTimeout = Duration(seconds: 30);
  /// 多城走廊规划超时（单次约百次高德调用）
  static const Duration corridorTimeout = Duration(seconds: 60);
  /// 天气默认超时（AI 生成的 20s 对单天天气太长）
  static const Duration weatherTimeout = Duration(seconds: 8);

  static Future<String?> get token async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('auth_token');
  }

  static Future<void> saveSession(String token, String username) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('auth_token', token);
    await prefs.setString('auth_username', username);
  }

  static Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('auth_token');
    await prefs.remove('auth_username');
  }

  static Future<String?> get username async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('auth_username');
  }

  static Future<dynamic> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool auth = false,
    Duration timeout = _timeout,
    int retries = 1,
  }) async {
    final uri = Uri.parse('${AppConfig.serverBaseUrl}$path');
    Object? lastError;
    for (var attempt = 0; attempt <= retries; attempt++) {
      try {
        final headers = <String, String>{'Content-Type': 'application/json'};
        if (auth) {
          final t = await token;
          if (t != null) headers['Authorization'] = 'Bearer $t';
        }
        final encoded = body != null ? jsonEncode(body) : null;
        late Future<http.Response> future;
        switch (method) {
          case 'POST':
            future = http.post(uri, headers: headers, body: encoded);
            break;
          case 'PUT':
            future = http.put(uri, headers: headers, body: encoded);
            break;
          case 'PATCH':
            future = http.patch(uri, headers: headers, body: encoded);
            break;
          case 'DELETE':
            future = http.delete(uri, headers: headers);
            break;
          default:
            future = http.get(uri, headers: headers);
        }
        final resp = await future.timeout(timeout);
        if (resp.statusCode == 401) {
          await clearSession();
          throw ApiException('登录已过期，请重新登录', statusCode: 401);
        }
        final data = resp.bodyBytes.isEmpty ? null : jsonDecode(utf8.decode(resp.bodyBytes));
        if (resp.statusCode >= 400) {
          throw ApiException(data?['error'] ?? '服务异常(${resp.statusCode})', statusCode: resp.statusCode);
        }
        return data;
      } on ApiException {
        rethrow; // 业务错误不重试
      } on SocketException {
        lastError = ApiException('无法连接服务器，请检查网络或服务器地址');
      } on TimeoutException {
        lastError = ApiException('服务器响应超时，请稍后再试');
      } catch (e) {
        lastError = ApiException('请求失败: $e');
      }
      if (attempt < retries) await Future.delayed(Duration(milliseconds: 400 * (attempt + 1)));
    }
    throw lastError is ApiException ? lastError : ApiException('请求失败');
  }

  // ---------- 账号 ----------
  static Future<Map<String, dynamic>> register(String username, String password) async {
    final data = await _request('POST', '/api/auth/register', body: {'username': username, 'password': password});
    await saveSession(data['token'], data['username']);
    return Map<String, dynamic>.from(data);
  }

  static Future<Map<String, dynamic>> login(String username, String password) async {
    final data = await _request('POST', '/api/auth/login', body: {'username': username, 'password': password});
    await saveSession(data['token'], data['username']);
    return Map<String, dynamic>.from(data);
  }

  static Future<void> logout() async {
    try {
      await _request('POST', '/api/auth/logout', auth: true, retries: 0);
    } catch (_) {}
    await clearSession();
  }

  // ---------- 云同步 ----------
  static Future<Map<String, dynamic>> pull({int since = 0}) async {
    final data = await _request('GET', '/api/sync/pull?since=$since', auth: true);
    return Map<String, dynamic>.from(data);
  }

  static Future<Map<String, dynamic>> push(List<Map<String, dynamic>> trips, List<Map<String, dynamic>> deleted) async {
    final data = await _request('POST', '/api/sync/push', body: {'trips': trips, 'deleted': deleted}, auth: true);
    return Map<String, dynamic>.from(data);
  }

  // ---------- AI 行程生成 ----------
  static Future<Map<String, dynamic>> generatePlan({
    required String city,
    required int days,
    required String startDate,
    required String pace,
    required List<String> interests,
    String tripMode = 'pureTransit',
    String intercityVehicle = 'highSpeedTrain',
    String description = '',
    String? fromCity,
    int adults = 2,
    int children = 0,
    int rooms = 1,
    String? roomType,
    String budget = 'comfort',
    List<String> mustVisit = const [],
    bool roundTrip = true,
    Map<String, dynamic>? homeLocation,
  }) async {
    final data = await _request('POST', '/api/planner/generate', body: {
      'city': city,
      'days': days,
      'startDate': startDate,
      'pace': pace,
      'interests': interests,
      'tripMode': tripMode,
      'intercityVehicle': intercityVehicle,
      'description': description,
      'roundTrip': roundTrip,
      'fromCity': fromCity,
      if (homeLocation != null) 'homeLocation': homeLocation,
      'adults': adults,
      'children': children,
      'rooms': rooms,
      'roomType': roomType,
      'budget': budget,
      'mustVisit': mustVisit,
    }, timeout: _longTimeout, retries: 0);
    return Map<String, dynamic>.from(data);
  }

  // ---------- 多城走廊规划（S1-S5 管线） ----------
  static Future<Map<String, dynamic>> generateCorridorPlan({
    required String origin,
    List<Map<String, dynamic>> cities = const [],
    required int days,
    required String startDate,
    required String pace,
    required List<String> interests,
    String tripMode = 'pureDrive',
    bool roundTrip = true,
    bool ev = false,
    String intercityVehicle = 'highSpeedTrain',
    List<Map<String, dynamic>> schedules = const [],
    String description = '',
    int adults = 2,
    int children = 0,
    int rooms = 1,
    String? roomType,
    String budget = 'comfort',
    List<String> mustVisit = const [],
  }) async {
    final data = await _request(
      'POST',
      '/api/planner/corridor',
      body: {
        'origin': origin,
        if (cities.isNotEmpty) 'cities': cities,
        'days': days,
        'startDate': startDate,
        'pace': pace,
        'interests': interests,
        'tripMode': tripMode,
        'roundTrip': roundTrip,
        'ev': ev,
        'intercityVehicle': intercityVehicle,
        if (schedules.isNotEmpty) 'schedules': schedules,
        'description': description,
        'adults': adults,
        'children': children,
        'rooms': rooms,
        'roomType': roomType,
        'budget': budget,
        'mustVisit': mustVisit,
      },
      timeout: corridorTimeout,
      retries: 0,
    );
    return Map<String, dynamic>.from(data);
  }

  // ---------- 编辑后自动重算时刻链（S6） ----------
  static Future<Map<String, dynamic>> recalcTrip({
    required Map<String, dynamic> tripJson,
    String scope = 'trip',
  }) async {
    final data = await _request(
      'POST',
      '/api/planner/recalc',
      body: {'scope': scope, 'trip': tripJson},
      timeout: _longTimeout,
      retries: 0,
    );
    return Map<String, dynamic>.from(data);
  }

  // ---------- 单边同城交通方式实时算路 ----------
  static Future<Map<String, dynamic>> fetchEdgeRoute({
    required Map<String, dynamic> from,
    required Map<String, dynamic> to,
    required String vehicle,
    String? departureTime,
  }) async {
    final data = await _request(
      'POST',
      '/api/planner/edge-route',
      body: {
        'from': from,
        'to': to,
        'vehicle': vehicle,
        if (departureTime != null && departureTime.isNotEmpty)
          'departureTime': departureTime,
      },
      timeout: const Duration(seconds: 12),
      retries: 0,
    );
    return Map<String, dynamic>.from(data);
  }

  // ---------- 当地天气联动 + 周边吃喝玩乐经验指南 ----------
  static Future<Map<String, dynamic>> fetchLocalGuide({
    required String city,
    String? date,
    double? lat,
    double? lon,
    List<Map<String, dynamic>> locations = const [],
  }) async {
    final data = await _request(
      'POST',
      '/api/guide/local',
      body: {
        'city': city,
        if (date != null) 'date': date,
        if (lat != null) 'lat': lat,
        if (lon != null) 'lon': lon,
        'locations': locations,
      },
      timeout: _timeout,
      retries: 0,
    );
    return Map<String, dynamic>.from(data);
  }

  // ---------- 粘贴小红书/攻略笔记一键解析 ----------
  static Future<Map<String, dynamic>> parseTravelNotes(String text) async {
    final data = await _request(
      'POST',
      '/api/guide/parse-notes',
      body: {'text': text},
      timeout: _timeout,
      retries: 0,
    );
    return Map<String, dynamic>.from(data);
  }

  // ---------- 一站式预订清单（服务端校验版） ----------
  static Future<Map<String, dynamic>> bookingManifest(Map<String, dynamic> tripJson) async {
    final data = await _request(
      'POST',
      '/api/booking/manifest',
      body: {'trip': tripJson},
      retries: 0,
    );
    return Map<String, dynamic>.from(data);
  }

  // ---------- 小队协同邀请码 & 照片地点×人物同步 ----------
  static Future<Map<String, dynamic>> createTripInvite(String tripId) async {
    final data = await _request(
      'POST',
      '/api/trips/${Uri.encodeComponent(tripId)}/invite',
      auth: true,
      retries: 0,
    );
    return Map<String, dynamic>.from(data);
  }

  static Future<Map<String, dynamic>> joinTripByCode({
    required String code,
    String? memberName,
  }) async {
    final data = await _request(
      'POST',
      '/api/trips/join',
      body: {
        'code': code,
        if (memberName != null && memberName.trim().isNotEmpty) 'memberName': memberName.trim(),
      },
      auth: true,
      retries: 0,
    );
    return Map<String, dynamic>.from(data);
  }

  static Future<Map<String, dynamic>> pullTripPhotos(String tripId, {int since = 0}) async {
    final data = await _request(
      'GET',
      '/api/trips/${Uri.encodeComponent(tripId)}/photos?since=$since',
      auth: true,
    );
    return Map<String, dynamic>.from(data);
  }

  static Future<Map<String, dynamic>> pushTripPhotos(
    String tripId,
    List<Map<String, dynamic>> photos,
  ) async {
    final data = await _request(
      'POST',
      '/api/trips/${Uri.encodeComponent(tripId)}/photos',
      body: {'photos': photos},
      auth: true,
      timeout: _longTimeout,
      retries: 0,
    );
    return Map<String, dynamic>.from(data);
  }

  static Future<Map<String, dynamic>> patchTripPhoto(
    String tripId,
    String photoId,
    Map<String, dynamic> patch,
  ) async {
    final data = await _request(
      'PATCH',
      '/api/trips/${Uri.encodeComponent(tripId)}/photos/${Uri.encodeComponent(photoId)}',
      body: patch,
      auth: true,
      retries: 0,
    );
    return Map<String, dynamic>.from(data);
  }

  static Future<Map<String, dynamic>> deleteTripPhotoRemote(
    String tripId,
    String photoId,
  ) async {
    final data = await _request(
      'DELETE',
      '/api/trips/${Uri.encodeComponent(tripId)}/photos/${Uri.encodeComponent(photoId)}',
      auth: true,
      retries: 0,
    );
    return Map<String, dynamic>.from(data);
  }

  // ---------- 航班 / 车次时刻库（查询与维护） ----------
  static Future<List<ScheduleOption>> fetchSchedules({
    required String fromCity,
    required String toCity,
    required String vehicle,
    String? depHub,
    String? arrHub,
    String? query,
  }) async {
    final params = <String, String>{
      'from': fromCity,
      'to': toCity,
      'vehicle': vehicle,
      if (depHub != null && depHub.isNotEmpty) 'depHub': depHub,
      if (arrHub != null && arrHub.isNotEmpty) 'arrHub': arrHub,
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
    };
    final qs = params.entries
        .map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
        .join('&');
    final data = await _request('GET', '/api/schedules?$qs', retries: 0);
    final raw = data['schedules'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => ScheduleOption.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  static Future<ScheduleOption> upsertSchedule({
    required String vehicle,
    required String fromCity,
    required String toCity,
    required String scheduleNo,
    required String depTime,
    required String arrTime,
    String? carrier,
    String? depHub,
    String? arrHub,
  }) async {
    final data = await _request(
      'POST',
      '/api/schedules',
      body: {
        'vehicle': vehicle,
        'fromCity': fromCity,
        'toCity': toCity,
        'scheduleNo': scheduleNo,
        'depTime': depTime,
        'arrTime': arrTime,
        if (carrier != null && carrier.trim().isNotEmpty) 'carrier': carrier.trim(),
        if (depHub != null && depHub.trim().isNotEmpty) 'depHub': depHub.trim(),
        if (arrHub != null && arrHub.trim().isNotEmpty) 'arrHub': arrHub.trim(),
      },
      retries: 0,
    );
    return ScheduleOption.fromJson(Map<String, dynamic>.from(data['schedule'] as Map));
  }

  // ---------- 天气 ----------
  static Future<Map<String, dynamic>> weather(
    double lat,
    double lon, {
    Duration timeout = weatherTimeout,
  }) async {
    final data = await _request('GET', '/api/weather?lat=$lat&lon=$lon', timeout: timeout, retries: 0);
    return Map<String, dynamic>.from(data);
  }

  // ---------- 参考价（高德 POI 静态参考价，非实时房价）----------
  /// GET /api/planner/prices?city=&name=&kind=
  ///
  /// 【M9】首屏不主动调用；由用户点「🔄 刷新参考价」触发。
  /// 【FX-06a 实测】酒店/景点的 `biz_ext.cost` 为空数组 → 返回的 reference 多为 null，
  /// 属"数据源不可用"，UI 必须走「暂无参考价」降级，不得编造。
  static Future<Map<String, dynamic>> lookupPrice({
    required String city,
    required String name,
    String kind = 'hotel',
  }) async {
    final q = Uri.encodeQueryComponent(city);
    final n = Uri.encodeQueryComponent(name);
    final data = await _request(
      'GET',
      '/api/planner/prices?city=$q&name=$n&kind=$kind',
      timeout: priceTimeout,
      retries: 0,
    );
    return Map<String, dynamic>.from(data);
  }

  // ---------- 路线（路线海报用，OSRM 代理） ----------
  static Future<Map<String, dynamic>> corridorRoute(List<List<double>> waypoints) async {
    final w = waypoints.map((p) => '${p[0].toStringAsFixed(5)},${p[1].toStringAsFixed(5)}').join(';');
    final data = await _request('GET', '/api/corridor/route?waypoints=${Uri.encodeQueryComponent(w)}', retries: 0);
    return Map<String, dynamic>.from(data);
  }

  // ---------- 示意图数据 ----------
  static Future<Map<String, dynamic>> geoBoundary(List<String> cities) async {
    final data = await _request('GET', '/api/geo/boundary?city=${Uri.encodeQueryComponent(cities.join(','))}');
    return Map<String, dynamic>.from(data);
  }

  static Future<Map<String, dynamic>> geoNature(String city, String bbox) async {
    final data = await _request('GET', '/api/geo/nature?city=${Uri.encodeQueryComponent(city)}&bbox=$bbox', retries: 0);
    return Map<String, dynamic>.from(data);
  }

  // ---------- OTA 联盟归因与真实地图轨迹 ----------
  /// 非阻塞记录 OTA 联盟外跳点击，返回服务端注入联盟参数后的 URL（失败时返回原始 URL）
  static Future<String> recordAffiliateClick({
    required String platform,
    required String kind,
    String? tripId,
    String? locationId,
    String itemName = '',
    String city = '',
    String depCity = '',
    String arrCity = '',
    String date = '',
    String source = 'app',
    required String targetUrl,
  }) async {
    try {
      final data = await _request(
        'POST',
        '/api/affiliate/click',
        body: {
          'platform': platform,
          'kind': kind,
          if (tripId != null) 'tripId': tripId,
          if (locationId != null) 'locationId': locationId,
          'itemName': itemName,
          'city': city,
          'depCity': depCity,
          'arrCity': arrCity,
          'date': date,
          'source': source,
          'targetUrl': targetUrl,
        },
        timeout: const Duration(milliseconds: 1500),
        retries: 0,
      );
      final decorated = (data?['decoratedUrl'] as String?)?.trim();
      return (decorated != null && decorated.isNotEmpty) ? decorated : targetUrl;
    } catch (_) {
      return targetUrl;
    }
  }

  /// 获取基于高德 GCJ-02 真实路网折线与跨城弧线的行程地图轨迹
  static Future<Map<String, dynamic>> fetchTripMapTracks(
    List<Map<String, dynamic>> segments,
  ) async {
    final data = await _request(
      'POST',
      '/api/map/trip-tracks',
      body: {'segments': segments},
      timeout: const Duration(seconds: 25),
      retries: 0,
    );
    return Map<String, dynamic>.from(data);
  }

  // ---------- 健康检查 ----------
  static Future<bool> health() async {
    try {
      final data = await _request('GET', '/');
      return data?['ok'] == true;
    } catch (_) {
      return false;
    }
  }
}
