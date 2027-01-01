import 'dart:async';

import 'package:flutter/material.dart';

import '../models/trip_models.dart';
import '../services/amap_service.dart';
import '../services/location_tracker_service.dart';
import '../theme/octopus_theme.dart';
import '../utils/poi_classifier.dart';

class LocationSearchPage extends StatefulWidget {
  final String? initialCity;
  final bool forHome;
  final String? title;
  final String? initialKeyword;

  const LocationSearchPage({
    super.key,
    this.initialCity,
    this.forHome = false,
    this.title,
    this.initialKeyword,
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
      Navigator.pop(context, loc);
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
                        : _suggestions.isNotEmpty
                            ? ListView(
                                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                                children: [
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
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
        trailing: const Icon(Icons.add_circle_outline_rounded, size: 20, color: OctopusColors.primary),
        onTap: () {
          final resolvedCity = poi.city.isNotEmpty
              ? poi.city
              : (_cleanInitialCity.isNotEmpty ? _cleanInitialCity : null);
          final location = Location(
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
          Navigator.pop(context, location);
        },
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
