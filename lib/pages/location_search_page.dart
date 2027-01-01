import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../design_craft/craft_sfx.dart';
import '../models/trip_models.dart';
import '../services/amap_service.dart';
import '../services/location_tracker_service.dart';
import '../theme/octopus_theme.dart';
import '../utils/poi_classifier.dart';

/// 持久化最近选择的 POI 搜索历史（最多保留 10 条，按名称+城市去重）
class LocationSearchHistory {
  LocationSearchHistory._();

  static const String prefKey = 'recent_picked_pois_v1';
  static const int maxItems = 10;

  static Future<List<AmapPoi>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final out = <AmapPoi>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final m = Map<String, dynamic>.from(item);
        final name = (m['name'] ?? '').toString().trim();
        if (name.isEmpty) continue;
        final lat = (m['lat'] as num?)?.toDouble();
        final lng = (m['lng'] as num?)?.toDouble();
        out.add(
          AmapPoi(
            id: (m['id'] ?? '').toString(),
            name: name,
            type: (m['type'] ?? '').toString(),
            typecode: (m['typecode'] ?? '').toString(),
            address: (m['address'] ?? '').toString(),
            location: (lat != null && lng != null) ? '$lng,$lat' : '',
            city: (m['city'] ?? '').toString(),
            district: (m['district'] ?? '').toString(),
            lat: lat,
            lng: lng,
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  static Future<void> record(AmapPoi poi) async {
    final name = poi.name.trim();
    if (name.isEmpty) return;
    try {
      final current = List<AmapPoi>.from(await load());
      current.removeWhere((p) => p.name == name && p.city == poi.city);
      current.insert(0, poi);
      final trimmed = current.take(maxItems).toList();
      final encoded = jsonEncode(
        trimmed
            .map(
              (p) => <String, dynamic>{
                'id': p.id,
                'name': p.name,
                'address': p.address,
                'city': p.city,
                'district': p.district,
                'typecode': p.typecode,
                'lat': p.lat,
                'lng': p.lng,
              },
            )
            .toList(),
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, encoded);
    } catch (_) {
      // 非致命
    }
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(prefKey);
    } catch (_) {
      // 非致命
    }
  }
}

class LocationSearchPage extends StatefulWidget {
  final String? initialCity;
  final bool forHome;
  final String? title;
  final String? initialKeyword;
  final bool enableMapTiles;

  const LocationSearchPage({
    super.key,
    this.initialCity,
    this.forHome = false,
    this.title,
    this.initialKeyword,
    this.enableMapTiles = true,
  });

  @override
  State<LocationSearchPage> createState() => _LocationSearchPageState();
}

class _LocationSearchPageState extends State<LocationSearchPage> {
  final _searchController = TextEditingController();
  final _amapService = AmapService();
  final _locationTracker = const NativeLocationTrackerSource();

  List<AmapPoi> _results = [];
  List<AmapPoi> _suggestions = [];
  List<AmapPoi> _recentPois = [];
  bool _isLoading = false;
  bool _locatingHome = false;
  bool _cityOnly = false;
  String? _errorMsg;
  Timer? _debounce;
  int _searchSeq = 0;

  String get _cleanInitialCity {
    var c = (widget.initialCity ?? '').trim();
    if (c.endsWith('市') && c.length > 2) c = c.substring(0, c.length - 1);
    if (c.endsWith('特别行政区')) c = c.substring(0, c.length - 5);
    return c;
  }

  @override
  void initState() {
    super.initState();
    _cityOnly = _cleanInitialCity.isNotEmpty && !widget.forHome;
    _loadRecentPois();
    if ((widget.initialKeyword ?? '').trim().isNotEmpty) {
      _searchController.text = widget.initialKeyword!.trim();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _search(_searchController.text);
      });
    } else {
      _loadSuggestions();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadRecentPois() async {
    final loaded = await LocationSearchHistory.load();
    if (!mounted) return;
    setState(() => _recentPois = loaded);
  }

  Future<void> _clearRecentPois() async {
    CraftHaptics.selection();
    await LocationSearchHistory.clear();
    if (!mounted) return;
    setState(() => _recentPois = const []);
  }

  Future<void> _loadSuggestions() async {
    final city = _cleanInitialCity;
    final query = widget.forHome
        ? (city.isNotEmpty ? '$city住宅小区' : '北京')
        : (city.isNotEmpty ? '$city景点' : '北京景点');
    try {
      final pois = await _amapService.searchPoi(
        query,
        city: city.isNotEmpty ? city : null,
        cityLimit: city.isNotEmpty,
        forHome: widget.forHome,
      );
      if (!mounted) return;
      final filtered = _filterPois(pois).take(8).toList();
      setState(() => _suggestions = filtered);
    } catch (_) {
      // 推荐加载失败保持安静，不阻断主动搜索
    }
  }

  List<AmapPoi> _filterPois(List<AmapPoi> raw) {
    if (widget.forHome) {
      return raw.where((p) => p.name.isNotEmpty && p.lat != null && p.lng != null).toList();
    }
    return raw
        .where((p) => p.name.isNotEmpty && p.lat != null && p.lng != null && PoiClassifier.isStayable(p.typecode))
        .toList();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _searchSeq++;
        _results = [];
        _errorMsg = null;
        _isLoading = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 260), () => _search(trimmed));
  }

  Future<void> _search(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _results = [];
        _errorMsg = null;
        _isLoading = false;
      });
      return;
    }

    final seq = ++_searchSeq;
    setState(() {
      _isLoading = true;
      _errorMsg = null;
    });

    try {
      final city = _cityOnly && _cleanInitialCity.isNotEmpty ? _cleanInitialCity : null;
      final rawResults = await _amapService.searchPoi(
        trimmed,
        city: city,
        cityLimit: _cityOnly && city != null,
        forHome: widget.forHome,
      );
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _results = _filterPois(rawResults);
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _isLoading = false;
        _errorMsg = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _confirmLocationOnMiniMap(Location initialLoc, {AmapPoi? sourcePoi}) async {
    final confirmed = await showModalBottomSheet<Location>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _LocationMiniMapConfirmSheet(
        initialLocation: initialLoc,
        forHome: widget.forHome,
        enableMapTiles: widget.enableMapTiles,
        amapService: _amapService,
      ),
    );
    if (confirmed == null || !mounted) return;
    CraftHaptics.medium();
    final historyPoi = AmapPoi(
      id: sourcePoi?.id ?? '',
      name: confirmed.name,
      type: sourcePoi?.type ?? '',
      typecode: sourcePoi?.typecode ?? '',
      address: confirmed.address,
      location: (confirmed.longitude != null && confirmed.latitude != null)
          ? '${confirmed.longitude},${confirmed.latitude}'
          : '',
      city: confirmed.city ?? '',
      district: confirmed.district ?? '',
      lat: confirmed.latitude,
      lng: confirmed.longitude,
    );
    await LocationSearchHistory.record(historyPoi);
    if (!mounted) return;
    Navigator.pop(context, confirmed);
  }

  Future<void> _useCurrentGpsForHome() async {
    if (_locatingHome) return;
    setState(() => _locatingHome = true);
    try {
      final perm = await _locationTracker.requestPermission();
      if (!mounted) return;
      if (perm != LocationPermissionStatus.granted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('未获得定位权限，可直接在上方搜索小区或门牌')),
        );
        return;
      }
      final pos = await _locationTracker.getCurrentPosition();
      if (!mounted) return;
      if (pos == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('暂未获取到定位信号，请手动搜索')),
        );
        return;
      }
      final regeo = await _amapService.reGeocode(pos.longitude, pos.latitude);
      if (!mounted) return;
      final city = (regeo?.city ?? '').trim();
      final district = (regeo?.district ?? '').trim();
      final street = [regeo?.township ?? '', regeo?.street ?? '', regeo?.number ?? '']
          .where((s) => s.isNotEmpty)
          .join('');
      final addr = (regeo?.fullAddress ?? '').trim();
      final label = street.isNotEmpty
          ? street
          : (district.isNotEmpty ? '$city$district' : (addr.isNotEmpty ? addr : '我的当前位置'));
      final loc = Location(
        name: label,
        address: addr.isNotEmpty ? addr : '$city$district',
        latitude: pos.latitude,
        longitude: pos.longitude,
        city: city.isNotEmpty ? city : (_cleanInitialCity.isNotEmpty ? _cleanInitialCity : null),
        district: district.isNotEmpty ? district : null,
        type: LocationType.home,
        stayMinutes: 0,
      );
      await _confirmLocationOnMiniMap(loc);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('定位失败，请手动搜索：$e')),
      );
    } finally {
      if (mounted) setState(() => _locatingHome = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final city = _cleanInitialCity;
    final hasQuery = _searchController.text.trim().isNotEmpty;

    return Scaffold(
      backgroundColor: OctopusColors.cardPlain,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        title: Text(
          widget.title ?? (widget.forHome ? '设置家的位置' : '添加地点'),
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: OctopusColors.ink),
        ),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: OctopusColors.cardLine),
        ),
      ),
      body: Column(
        children: [
          // 搜索框 + 城市范围切换
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            color: Colors.white,
            child: Column(
              children: [
                TextField(
                  controller: _searchController,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  onSubmitted: _search,
                  onChanged: (v) {
                    setState(() {});
                    _onQueryChanged(v);
                  },
                  decoration: InputDecoration(
                    hintText: widget.forHome
                        ? '搜索小区、写字楼、街道门牌…'
                        : '搜索景点、餐厅、酒店、商圈…',
                    prefixIcon: const Icon(Icons.search_rounded),
                    filled: true,
                    fillColor: OctopusColors.cardPlain,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                    suffixIcon: _isLoading
                        ? const Padding(
                            padding: EdgeInsets.all(12),
                            child: SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : _searchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear_rounded),
                                onPressed: () {
                                  _debounce?.cancel();
                                  _searchController.clear();
                                  setState(() {
                                    _searchSeq++;
                                    _results = [];
                                    _errorMsg = null;
                                    _isLoading = false;
                                  });
                                },
                              )
                            : null,
                  ),
                ),
                if (city.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _scopeChip(
                        label: '📍 $city优先',
                        selected: _cityOnly,
                        onTap: () {
                          if (_cityOnly) return;
                          setState(() => _cityOnly = true);
                          if (_searchController.text.trim().isNotEmpty) {
                            _search(_searchController.text);
                          }
                        },
                      ),
                      const SizedBox(width: 8),
                      _scopeChip(
                        label: '🌐 全国搜索',
                        selected: !_cityOnly,
                        onTap: () {
                          if (!_cityOnly) return;
                          setState(() => _cityOnly = false);
                          if (_searchController.text.trim().isNotEmpty) {
                            _search(_searchController.text);
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),

          if (widget.forHome) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: InkWell(
                onTap: _locatingHome ? null : _useCurrentGpsForHome,
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  decoration: BoxDecoration(
                    color: OctopusColors.primarySoft,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: OctopusColors.primary.withValues(alpha: 0.25)),
                  ),
                  child: Row(
                    children: [
                      _locatingHome
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: OctopusColors.primary),
                            )
                          : const Icon(Icons.my_location_rounded, size: 19, color: OctopusColors.primaryInk),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          '使用当前定位作为家的位置',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: OctopusColors.primaryInk,
                          ),
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded, color: OctopusColors.primaryInk),
                    ],
                  ),
                ),
              ),
            ),
          ],

          // 结果区
          Expanded(
            child: _errorMsg != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.wifi_off_rounded, size: 40, color: OctopusColors.sub),
                          const SizedBox(height: 10),
                          Text(_errorMsg!, style: const TextStyle(fontSize: 14, color: OctopusColors.sub)),
                          const SizedBox(height: 12),
                          ElevatedButton(
                            onPressed: () => _search(_searchController.text),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: OctopusColors.primary,
                              foregroundColor: Colors.white,
                            ),
                            child: const Text('重试'),
                          ),
                        ],
                      ),
                    ),
                  )
                : _results.isNotEmpty
                    ? ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
                        itemCount: _results.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (context, index) => _buildResultItem(_results[index]),
                      )
                    : hasQuery && !_isLoading
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(28),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.search_off_rounded, size: 42, color: OctopusColors.dim),
                                  const SizedBox(height: 10),
                                  const Text(
                                    '未找到相关地点',
                                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: OctopusColors.ink),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    _cityOnly
                                        ? '可尝试点击上方「全国搜索」或换个简称'
                                        : '可尝试输入更完整的名称或附近地标',
                                    style: const TextStyle(fontSize: 13, color: OctopusColors.sub),
                                  ),
                                  if (_cityOnly) ...[
                                    const SizedBox(height: 12),
                                    OutlinedButton(
                                      onPressed: () {
                                        setState(() => _cityOnly = false);
                                        _search(_searchController.text);
                                      },
                                      child: const Text('切换全国搜索'),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          )
                        : (_recentPois.isNotEmpty || _suggestions.isNotEmpty)
                            ? ListView(
                                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                                children: [
                                  if (_recentPois.isNotEmpty) ...[
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
                                      child: Row(
                                        children: [
                                          const Icon(Icons.history_rounded, size: 15, color: OctopusColors.sub),
                                          const SizedBox(width: 4),
                                          const Text(
                                            '最近选择',
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                              color: OctopusColors.sub,
                                            ),
                                          ),
                                          const Spacer(),
                                          GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onTap: _clearRecentPois,
                                            child: const Padding(
                                              padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                              child: Text(
                                                '清空',
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: OctopusColors.primaryInk,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 4),
                                      child: Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: [
                                          for (final poi in _recentPois)
                                            ActionChip(
                                              backgroundColor: Colors.white,
                                              side: const BorderSide(color: OctopusColors.cardLine),
                                              label: Text(
                                                poi.city.isNotEmpty ? '${poi.name} · ${poi.city}' : poi.name,
                                                style: const TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                  color: OctopusColors.ink,
                                                ),
                                              ),
                                              onPressed: () => _openPoiConfirm(poi),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                  ],
                                  if (_suggestions.isNotEmpty) ...[
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
                                      child: Text(
                                        widget.forHome ? '推荐地点' : (city.isNotEmpty ? '$city热门推荐' : '热门推荐'),
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: OctopusColors.sub,
                                        ),
                                      ),
                                    ),
                                    for (final item in _suggestions) ...[
                                      _buildResultItem(item),
                                      const SizedBox(height: 6),
                                    ],
                                  ],
                                ],
                              )
                            : const Center(
                                child: Text(
                                  '输入关键词搜索地点',
                                  style: TextStyle(fontSize: 14, color: OctopusColors.sub),
                                ),
                              ),
          ),
        ],
      ),
    );
  }

  Widget _scopeChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? OctopusColors.primarySoft : OctopusColors.cardPlain,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? OctopusColors.primary : OctopusColors.cardLine),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? OctopusColors.primaryInk : OctopusColors.sub,
          ),
        ),
      ),
    );
  }

  Location _poiToLocation(AmapPoi poi) {
    final type = widget.forHome ? LocationType.home : PoiClassifier.classify(poi.typecode, name: poi.name);
    final subParts = <String>[
      if (poi.city.isNotEmpty) poi.city,
      if (poi.district.isNotEmpty && poi.district != poi.city) poi.district,
      if (poi.address.isNotEmpty && poi.address != '${poi.city}${poi.district}') poi.address,
    ];
    final subtitle = subParts.isNotEmpty ? subParts.join(' · ') : poi.cityName;
    final resolvedCity = poi.city.isNotEmpty
        ? poi.city
        : (_cleanInitialCity.isNotEmpty ? _cleanInitialCity : null);
    return Location(
      name: poi.name,
      address: poi.address.isNotEmpty ? poi.address : subtitle,
      latitude: poi.lat,
      longitude: poi.lng,
      city: resolvedCity,
      district: poi.district.isNotEmpty ? poi.district : null,
      type: type,
      hubKind: widget.forHome ? null : PoiClassifier.hubKindOf(poi.typecode),
      stayMinutes: widget.forHome ? 0 : _getDefaultStayTime(type),
    );
  }

  Future<void> _openPoiConfirm(AmapPoi poi) async {
    CraftHaptics.selection();
    await _confirmLocationOnMiniMap(_poiToLocation(poi), sourcePoi: poi);
  }

  Widget _buildResultItem(AmapPoi poi) {
    final type = widget.forHome ? LocationType.home : PoiClassifier.classify(poi.typecode, name: poi.name);
    final subParts = <String>[
      if (poi.city.isNotEmpty) poi.city,
      if (poi.district.isNotEmpty && poi.district != poi.city) poi.district,
      if (poi.address.isNotEmpty && poi.address != '${poi.city}${poi.district}') poi.address,
    ];
    final subtitle = subParts.isNotEmpty ? subParts.join(' · ') : poi.cityName;

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: _getTypeColor(type).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Icon(_getTypeIcon(type), color: _getTypeColor(type), size: 20),
        ),
        title: Text(
          poi.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: OctopusColors.ink),
        ),
        subtitle: Text(
          subtitle,
          style: const TextStyle(fontSize: 12.5, color: OctopusColors.sub),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(Icons.chevron_right_rounded, size: 20, color: OctopusColors.primary),
        onTap: () => _openPoiConfirm(poi),
      ),
    );
  }

  IconData _getTypeIcon(LocationType type) {
    switch (type) {
      case LocationType.home:
        return Icons.home_rounded;
      case LocationType.hotel:
        return Icons.hotel_rounded;
      case LocationType.attraction:
        return Icons.attractions_rounded;
      case LocationType.restaurant:
        return Icons.restaurant_rounded;
      case LocationType.shopping:
        return Icons.shopping_bag_rounded;
      case LocationType.transport:
        return Icons.directions_bus_rounded;
      default:
        return Icons.place_rounded;
    }
  }

  Color _getTypeColor(LocationType type) {
    switch (type) {
      case LocationType.home:
        return OctopusColors.primary;
      case LocationType.hotel:
        return const Color(0xFF1EB980);
      case LocationType.attraction:
        return OctopusColors.primary;
      case LocationType.restaurant:
        return const Color(0xFFF28B30);
      case LocationType.shopping:
        return const Color(0xFFEC4899);
      case LocationType.transport:
        return const Color(0xFFE55D6A);
      default:
        return const Color(0xFF95A5A6);
    }
  }

  int _getDefaultStayTime(LocationType type) {
    switch (type) {
      case LocationType.hotel:
        return 600;
      case LocationType.attraction:
        return 120;
      case LocationType.restaurant:
        return 75;
      case LocationType.shopping:
        return 90;
      default:
        return 60;
    }
  }
}

/// 底部 GCJ-02 小地图确认抽屉（普通地点可核对区县位置；设家模式支持拖动中心图钉精调门牌）
class _LocationMiniMapConfirmSheet extends StatefulWidget {
  final Location initialLocation;
  final bool forHome;
  final bool enableMapTiles;
  final AmapService amapService;

  const _LocationMiniMapConfirmSheet({
    required this.initialLocation,
    required this.forHome,
    required this.enableMapTiles,
    required this.amapService,
  });

  @override
  State<_LocationMiniMapConfirmSheet> createState() => _LocationMiniMapConfirmSheetState();
}

class _LocationMiniMapConfirmSheetState extends State<_LocationMiniMapConfirmSheet> {
  late final TextEditingController _nameCtrl;
  late double _lat;
  late double _lng;
  late String _address;
  String? _city;
  String? _district;
  bool _hasValidCoords = false;
  bool _isPanning = false;
  bool _regeocoding = false;
  bool _editingName = false;
  Timer? _regeoDebounce;

  @override
  void initState() {
    super.initState();
    final loc = widget.initialLocation;
    _nameCtrl = TextEditingController(text: loc.name);
    _address = loc.address;
    _city = loc.city;
    _district = loc.district;
    if (loc.latitude != null && loc.longitude != null && (loc.latitude!.abs() > 0.1 || loc.longitude!.abs() > 0.1)) {
      _lat = loc.latitude!;
      _lng = loc.longitude!;
      _hasValidCoords = true;
    } else {
      _lat = 39.9042;
      _lng = 116.4074;
    }
  }

  @override
  void dispose() {
    _regeoDebounce?.cancel();
    _nameCtrl.dispose();
    super.dispose();
  }

  void _onMapPositionChanged(MapCamera camera, bool hasGesture) {
    if (!widget.forHome || !hasGesture) return;
    _regeoDebounce?.cancel();
    setState(() {
      _isPanning = true;
      _lat = camera.center.latitude;
      _lng = camera.center.longitude;
      _hasValidCoords = true;
    });
    _regeoDebounce = Timer(const Duration(milliseconds: 350), () async {
      if (!mounted) return;
      CraftHaptics.selection();
      setState(() {
        _isPanning = false;
        _regeocoding = true;
      });
      try {
        final regeo = await widget.amapService.reGeocode(_lng, _lat);
        if (!mounted || regeo == null) return;
        setState(() {
          if (regeo.fullAddress.isNotEmpty) _address = regeo.fullAddress;
          if (regeo.city.isNotEmpty) _city = regeo.city;
          if (regeo.district.isNotEmpty) _district = regeo.district;
          final street = [regeo.township, regeo.street, regeo.number]
              .where((s) => s.isNotEmpty)
              .join('');
          if (street.isNotEmpty && !_editingName) {
            _nameCtrl.text = street;
          }
        });
      } catch (_) {
        // 保持上次地址
      } finally {
        if (mounted) setState(() => _regeocoding = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final loc = widget.initialLocation;
    final regionTag = [
      if ((_city ?? '').trim().isNotEmpty) _city!.trim(),
      if ((_district ?? '').trim().isNotEmpty) _district!.trim(),
    ].join(' · ');

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          12,
          18,
          MediaQuery.viewInsetsOf(context).bottom + 18,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: OctopusColors.cardLine,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: OctopusColors.primarySoft,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    widget.forHome ? Icons.home_rounded : Icons.place_rounded,
                    color: OctopusColors.primaryInk,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _editingName
                      ? TextField(
                          controller: _nameCtrl,
                          autofocus: true,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: OctopusColors.ink),
                          decoration: const InputDecoration(
                            isDense: true,
                            hintText: '输入门牌或小区名称',
                            border: UnderlineInputBorder(),
                          ),
                          onSubmitted: (_) => setState(() => _editingName = false),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _nameCtrl.text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: OctopusColors.ink,
                              ),
                            ),
                            if (regionTag.isNotEmpty)
                              Text(
                                '📍 $regionTag',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: OctopusColors.primaryInk,
                                ),
                              ),
                          ],
                        ),
                ),
                if (widget.forHome)
                  IconButton(
                    tooltip: '修改门牌备注',
                    icon: Icon(
                      _editingName ? Icons.check_rounded : Icons.edit_outlined,
                      size: 19,
                      color: OctopusColors.primaryInk,
                    ),
                    onPressed: () => setState(() => _editingName = !_editingName),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _regeocoding ? '正在解析门牌地址…' : (_address.isNotEmpty ? _address : regionTag),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: OctopusColors.sub, height: 1.4),
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Container(
                height: 185,
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF1F8),
                  border: Border.all(color: OctopusColors.cardLine),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: _hasValidCoords
                    ? Stack(
                        children: [
                          FlutterMap(
                            options: MapOptions(
                              initialCenter: LatLng(_lat, _lng),
                              initialZoom: widget.forHome ? 16.0 : 14.5,
                              onPositionChanged: _onMapPositionChanged,
                              interactionOptions: const InteractionOptions(
                                flags: InteractiveFlag.drag |
                                    InteractiveFlag.pinchZoom |
                                    InteractiveFlag.doubleTapZoom,
                              ),
                            ),
                            children: [
                              if (widget.enableMapTiles)
                                TileLayer(
                                  urlTemplate:
                                      'https://webrd01.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=2&style=8&x={x}&y={y}&z={z}',
                                  userAgentPackageName: 'com.example.trip',
                                ),
                              if (!widget.forHome)
                                MarkerLayer(
                                  markers: [
                                    Marker(
                                      point: LatLng(_lat, _lng),
                                      width: 40,
                                      height: 40,
                                      alignment: Alignment.topCenter,
                                      child: const Icon(
                                        Icons.location_on_rounded,
                                        size: 38,
                                        color: OctopusColors.primary,
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                          if (widget.forHome) ...[
                            Center(
                              child: IgnorePointer(
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 140),
                                  transform: Matrix4.translationValues(0, _isPanning ? -18 : -10, 0),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(7),
                                        decoration: BoxDecoration(
                                          color: OctopusColors.primary,
                                          shape: BoxShape.circle,
                                          boxShadow: [
                                            BoxShadow(
                                              color: OctopusColors.primary.withValues(alpha: 0.35),
                                              blurRadius: 10,
                                              offset: const Offset(0, 4),
                                            ),
                                          ],
                                        ),
                                        child: const Icon(Icons.home_rounded, color: Colors.white, size: 19),
                                      ),
                                      Container(
                                        width: 3,
                                        height: 10,
                                        color: OctopusColors.primary,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              top: 10,
                              left: 0,
                              right: 0,
                              child: Center(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.66),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: const Text(
                                    '拖动地图可精确微调家门口位置',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      )
                    : const Center(
                        child: Text(
                          '暂无坐标信息',
                          style: TextStyle(fontSize: 13.5, color: OctopusColors.sub),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 48,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [OctopusColors.primary, OctopusColors.primaryDeep],
                  ),
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: [
                    BoxShadow(
                      color: OctopusColors.primary.withValues(alpha: 0.28),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: ElevatedButton(
                  key: const Key('confirmPickLocationBtn'),
                  onPressed: () {
                    final finalName = _nameCtrl.text.trim().isNotEmpty
                        ? _nameCtrl.text.trim()
                        : loc.name;
                    Navigator.pop(
                      context,
                      Location(
                        name: finalName,
                        address: _address.isNotEmpty ? _address : finalName,
                        latitude: _hasValidCoords ? _lat : loc.latitude,
                        longitude: _hasValidCoords ? _lng : loc.longitude,
                        city: _city,
                        district: _district,
                        type: loc.type,
                        hubKind: loc.hubKind,
                        stayMinutes: loc.stayMinutes,
                      ),
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.transparent,
                    shadowColor: Colors.transparent,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                  ),
                  child: Text(
                    widget.forHome ? '设为我的家' : '确认选择此地点',
                    style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
