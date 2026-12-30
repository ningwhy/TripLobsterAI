import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_craft/craft_sfx.dart';
import '../../design_craft/craft_tokens.dart';
import '../../models/schedule_option.dart';
import '../../models/trip_models.dart';
import '../../services/api_client.dart';
import '../../theme/octopus_theme.dart';
import '../../theme/preview_theme.dart';
import '../../utils/itinerary_checker.dart';

/// 交通线编辑结果
class TransportEdgeEditResult {
  final Transport transport;
  final String? departureTime;
  final String? arrivalTime;
  final ScheduleHubInfo? depHubInfo;
  final ScheduleHubInfo? arrHubInfo;
  final bool isLocked;
  final bool savedToCatalog;
  final String? bookingStatus;
  final String? voucherCode;

  const TransportEdgeEditResult({
    required this.transport,
    this.departureTime,
    this.arrivalTime,
    this.depHubInfo,
    this.arrHubInfo,
    this.isLocked = false,
    this.savedToCatalog = false,
    this.bookingStatus,
    this.voucherCode,
  });
}

typedef ScheduleFetcher = Future<List<ScheduleOption>> Function({
  required String fromCity,
  required String toCity,
  required String vehicle,
  String? depHub,
  String? arrHub,
  String? query,
});

typedef ScheduleSaver = Future<ScheduleOption> Function({
  required String vehicle,
  required String fromCity,
  required String toCity,
  required String scheduleNo,
  required String depTime,
  required String arrTime,
  String? carrier,
  String? depHub,
  String? arrHub,
});

typedef EdgeRouteFetcher = Future<Transport> Function({
  required Location from,
  required Location to,
  required TransportType vehicle,
  String? departureTime,
});

/// 交通线编辑弹窗：支持直接选择并维护航班号 / 高铁车次、预计时刻、同城交通方式实时切换高德耗时/路线，以及本段票务与沿途相册
class TransportEdgeSheet extends StatefulWidget {
  final Location targetLocation;
  final Location? previousLocation;
  final String? fallbackFromCity;
  final ScheduleFetcher? fetcher;
  final ScheduleSaver? saver;
  final EdgeRouteFetcher? edgeRouteFetcher;
  final String? initialBookingStatus;
  final String? initialVoucherCode;
  final int photoCount;
  final VoidCallback? onOpenPhotos;
  final VoidCallback? onOpenBookingUrl;

  const TransportEdgeSheet({
    super.key,
    required this.targetLocation,
    this.previousLocation,
    this.fallbackFromCity,
    this.fetcher,
    this.saver,
    this.edgeRouteFetcher,
    this.initialBookingStatus,
    this.initialVoucherCode,
    this.photoCount = 0,
    this.onOpenPhotos,
    this.onOpenBookingUrl,
  });

  @override
  State<TransportEdgeSheet> createState() => _TransportEdgeSheetState();
}

class _TransportEdgeSheetState extends State<TransportEdgeSheet> {
  static const List<TransportType> _intercityTypes = [
    TransportType.flight,
    TransportType.highSpeedTrain,
    TransportType.train,
    TransportType.bus,
    TransportType.ship,
  ];
  static const List<TransportType> _intraTypes = [
    TransportType.taxi,
    TransportType.subway,
    TransportType.transit,
    TransportType.selfDrive,
    TransportType.walk,
  ];

  late TransportScope _scope;
  late TransportType _type;
  late final TextEditingController _searchCtrl;
  late final TextEditingController _noCtrl;
  late final TextEditingController _carrierCtrl;
  late final TextEditingController _depHubCtrl;
  late final TextEditingController _arrHubCtrl;
  late final TextEditingController _depCtrl;
  late final TextEditingController _arrCtrl;
  late final TextEditingController _durCtrl;
  late final TextEditingController _voucherCtrl;
  String? _bookingStatus;

  List<ScheduleOption> _options = const [];
  String? _selectedScheduleId;
  ScheduleOption? _selectedOption;
  bool _loadingSchedules = false;
  bool _loadFailed = false;
  bool _showManualForm = false;
  bool _saveToCatalog = true;
  bool _saving = false;
  bool _loadingIntraRoute = false;
  int _intraReqSeq = 0;
  Transport? _liveIntraQuote;
  String? _intraRouteHint;
  String? _formError;
  Timer? _searchDebounce;

  String get _fromCity {
    final prevCity = _cleanCity(widget.previousLocation?.city);
    if (prevCity.isNotEmpty) return prevCity;
    final fb = _cleanCity(widget.fallbackFromCity);
    if (fb.isNotEmpty) return fb;
    return '';
  }

  String get _toCity => _cleanCity(widget.targetLocation.city);
  String get _depHub => widget.previousLocation?.name ?? '';
  String get _arrHub => widget.targetLocation.name;

  static String _cleanCity(String? raw) {
    return (raw ?? '').replaceAll(RegExp(r'(市|特别行政区|地区|自治州)$'), '').trim();
  }

  @override
  void initState() {
    super.initState();
    final existing = widget.targetLocation.transport;
    _scope = existing?.scope ??
        (widget.targetLocation.type == LocationType.transport
            ? TransportScope.intercity
            : TransportScope.intraCity);
    _type = existing?.type ??
        (_scope == TransportScope.intercity ? TransportType.flight : TransportType.taxi);
    if (_scope == TransportScope.intercity && !_intercityTypes.contains(_type)) {
      _type = _intercityTypes.first;
    } else if (_scope == TransportScope.intraCity && !_intraTypes.contains(_type)) {
      _type = _intraTypes.first;
    }

    _searchCtrl = TextEditingController();
    _noCtrl = TextEditingController(text: existing?.flightNumber ?? '');
    _carrierCtrl = TextEditingController();
    _depHubCtrl = TextEditingController(text: _depHub);
    _arrHubCtrl = TextEditingController(text: _arrHub);
    _depCtrl = TextEditingController(text: existing?.departureTime ?? '');
    _arrCtrl = TextEditingController(text: existing?.arrivalTime ?? '');
    _durCtrl = TextEditingController(
      text: (existing?.durationMinutes ?? widget.targetLocation.transportMinutes ?? 30).toString(),
    );
    _voucherCtrl = TextEditingController(text: widget.initialVoucherCode ?? '');
    _bookingStatus = widget.initialBookingStatus;
    if (_scope == TransportScope.intraCity && existing != null) {
      _liveIntraQuote = existing;
    }

    if (_scope == TransportScope.intercity) {
      _loadSchedules();
    }
  }

  static double _approxKm(Location a, Location b) {
    final lat1 = a.latitude;
    final lon1 = a.longitude;
    final lat2 = b.latitude;
    final lon2 = b.longitude;
    if (lat1 == null || lon1 == null || lat2 == null || lon2 == null) return 0;
    const r = 6371.0;
    final dLat = (lat2 - lat1) * math.pi / 180;
    final dLon = (lon2 - lon1) * math.pi / 180;
    final s = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180) *
            math.cos(lat2 * math.pi / 180) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return r * 2 * math.atan2(math.sqrt(s), math.sqrt(1 - s));
  }

  Transport _fallbackIntraQuote(TransportType vehicle) {
    final prev = widget.previousLocation;
    final existing = widget.targetLocation.transport;
    final distMeters = existing?.distance != null && existing!.distance! > 0
        ? existing.distance!
        : (prev != null ? _approxKm(prev, widget.targetLocation) * 1000 : 0.0);
    final km = distMeters / 1000.0;
    int estMin;
    String summary;
    double? taxiCost;
    double? transitCost;
    int? walkingMeters;
    switch (vehicle) {
      case TransportType.walk:
        estMin = km > 0 ? (km * 13.5).round().clamp(3, 180) : 15;
        walkingMeters = km > 0 ? distMeters.round() : null;
        summary = km > 0 ? '步行约 ${distMeters.round()}米' : '步行估算';
        break;
      case TransportType.taxi:
        estMin = km > 0 ? ((km / 32.0) * 60 + 5).round().clamp(5, 180) : 20;
        taxiCost = km > 0 ? (12 + math.max(0, km - 3) * 2.6).roundToDouble() : null;
        summary = km > 0 ? '打车约 ${km.toStringAsFixed(1)}km' : '打车估算';
        break;
      case TransportType.selfDrive:
        estMin = km > 0 ? ((km / 38.0) * 60 + 4).round().clamp(5, 180) : 20;
        summary = km > 0 ? '自驾约 ${km.toStringAsFixed(1)}km' : '自驾估算';
        break;
      case TransportType.subway:
      case TransportType.transit:
      default:
        estMin = km > 0 ? ((km / 24.0) * 60 + 12).round().clamp(8, 240) : 30;
        transitCost = km > 0 ? (2 + (km / 6).floor()).clamp(2, 12).toDouble() : null;
        summary = km > 0 ? '公交地铁约 ${km.toStringAsFixed(1)}km' : '公共交通估算';
        break;
    }
    return Transport(
      type: vehicle,
      scope: TransportScope.intraCity,
      durationMinutes: estMin,
      distance: distMeters > 0 ? distMeters : null,
      routeSummary: summary,
      walkingMeters: walkingMeters,
      transitCost: transitCost,
      taxiCost: taxiCost,
      isFixed: true,
      estimated: false,
    );
  }

  Future<void> _refreshIntraRoute(TransportType vehicle) async {
    final prev = widget.previousLocation;
    final reqSeq = ++_intraReqSeq;
    final depTime = prev?.leaveTime ?? widget.targetLocation.transport?.departureTime;

    if (widget.edgeRouteFetcher == null &&
        (prev == null ||
            prev.latitude == null ||
            prev.longitude == null ||
            widget.targetLocation.latitude == null ||
            widget.targetLocation.longitude == null)) {
      final fb = _fallbackIntraQuote(vehicle);
      setState(() {
        _loadingIntraRoute = false;
        _liveIntraQuote = fb;
        _durCtrl.text = '${fb.durationMinutes ?? 20}';
        _intraRouteHint = '按距离估算（缺少坐标）';
      });
      return;
    }

    setState(() {
      _loadingIntraRoute = true;
      _intraRouteHint = null;
    });

    try {
      Transport fetched;
      if (widget.edgeRouteFetcher != null && prev != null) {
        fetched = await widget.edgeRouteFetcher!(
          from: prev,
          to: widget.targetLocation,
          vehicle: vehicle,
          departureTime: depTime,
        );
      } else {
        final raw = await ApiClient.fetchEdgeRoute(
          from: {
            'name': prev!.name,
            'city': prev.city ?? '',
            'latitude': prev.latitude,
            'longitude': prev.longitude,
          },
          to: {
            'name': widget.targetLocation.name,
            'city': widget.targetLocation.city ?? '',
            'latitude': widget.targetLocation.latitude,
            'longitude': widget.targetLocation.longitude,
          },
          vehicle: vehicle.name,
          departureTime: depTime,
        );
        final tMap = raw['transport'];
        if (tMap is! Map) throw StateError('empty transport');
        fetched = Transport.fromJson(Map<String, dynamic>.from(tMap));
      }
      if (!mounted || reqSeq != _intraReqSeq) return;
      setState(() {
        _loadingIntraRoute = false;
        _liveIntraQuote = fetched;
        if (fetched.durationMinutes != null && fetched.durationMinutes! > 0) {
          _durCtrl.text = '${fetched.durationMinutes}';
        }
        _intraRouteHint = '已获取高德实时路线';
      });
    } catch (_) {
      if (!mounted || reqSeq != _intraReqSeq) return;
      final fb = _fallbackIntraQuote(vehicle);
      setState(() {
        _loadingIntraRoute = false;
        _liveIntraQuote = fb;
        _durCtrl.text = '${fb.durationMinutes ?? 20}';
        _intraRouteHint = '网络暂不可用，已按距离智能估算';
      });
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    _noCtrl.dispose();
    _carrierCtrl.dispose();
    _depHubCtrl.dispose();
    _arrHubCtrl.dispose();
    _depCtrl.dispose();
    _arrCtrl.dispose();
    _durCtrl.dispose();
    _voucherCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSchedules() async {
    if (_scope != TransportScope.intercity) return;
    if (_fromCity.isEmpty && _toCity.isEmpty) {
      setState(() {
        _options = const [];
        _loadingSchedules = false;
        _showManualForm = true;
      });
      return;
    }
    setState(() {
      _loadingSchedules = true;
      _loadFailed = false;
    });
    final fetcher = widget.fetcher ?? ApiClient.fetchSchedules;
    try {
      final list = await fetcher(
        fromCity: _fromCity,
        toCity: _toCity,
        vehicle: _type.name,
        depHub: _depHub,
        arrHub: _arrHub,
        query: _searchCtrl.text.trim(),
      );
      if (!mounted) return;
      final existingNo = _noCtrl.text.trim().toUpperCase();
      ScheduleOption? matchedOpt;
      if (existingNo.isNotEmpty) {
        for (final item in list) {
          if (item.scheduleNo.toUpperCase() == existingNo) {
            matchedOpt = item;
            break;
          }
        }
      }
      setState(() {
        _options = list;
        _loadingSchedules = false;
        _selectedScheduleId = matchedOpt?.id;
        _selectedOption = matchedOpt;
        if (list.isEmpty && _searchCtrl.text.trim().isEmpty) {
          _showManualForm = true;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _options = const [];
        _loadingSchedules = false;
        _loadFailed = true;
        _showManualForm = true;
      });
    }
  }

  void _onSearchChanged(String _) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 220), _loadSchedules);
  }

  void _selectSchedule(ScheduleOption opt) {
    CraftSfx.play(CraftSoundCue.toggle);
    setState(() {
      _selectedScheduleId = opt.id;
      _selectedOption = opt;
      _noCtrl.text = opt.scheduleNo;
      _carrierCtrl.text = opt.carrier;
      _depHubCtrl.text = opt.depHubInfo?.name ?? opt.depHub;
      _arrHubCtrl.text = opt.arrHubInfo?.name ?? opt.arrHub;
      _depCtrl.text = opt.depTime;
      _arrCtrl.text = opt.arrTime;
      _formError = null;
    });
  }

  Future<void> _submit() async {
    final existing = widget.targetLocation.transport;
    final isInter = _scope == TransportScope.intercity;
    final no = _noCtrl.text.trim().toUpperCase();
    final dep = _depCtrl.text.trim();
    final arr = _arrCtrl.text.trim();
    final durInput = int.tryParse(_durCtrl.text.trim());

    int? computedDur = durInput;
    if (isInter) {
      final dm = parseClockMinutes(dep);
      final am = parseClockMinutes(arr);
      if (dep.isNotEmpty && dm == null) {
        setState(() => _formError = '出发时刻格式须为 HH:mm');
        return;
      }
      if (arr.isNotEmpty && am == null) {
        setState(() => _formError = '到达时刻格式须为 HH:mm');
        return;
      }
      if (dm != null && am != null) {
        final diff = am >= dm ? am - dm : (am + 1440) - dm;
        if (diff > 0) computedDur = diff;
      }
    }

    var savedToCatalog = false;
    ScheduleOption? savedOption;
    final depHubInput = _depHubCtrl.text.trim();
    final arrHubInput = _arrHubCtrl.text.trim();
    final shouldPersistCatalog = isInter &&
        _showManualForm &&
        _saveToCatalog &&
        no.isNotEmpty &&
        dep.isNotEmpty &&
        arr.isNotEmpty &&
        _fromCity.isNotEmpty &&
        _toCity.isNotEmpty;

    if (shouldPersistCatalog) {
      setState(() {
        _saving = true;
        _formError = null;
      });
      final saver = widget.saver ?? ApiClient.upsertSchedule;
      try {
        savedOption = await saver(
          vehicle: _type.name,
          fromCity: _fromCity,
          toCity: _toCity,
          scheduleNo: no,
          depTime: dep,
          arrTime: arr,
          carrier: _carrierCtrl.text.trim(),
          depHub: depHubInput.isNotEmpty ? depHubInput : _depHub,
          arrHub: arrHubInput.isNotEmpty ? arrHubInput : _arrHub,
        );
        savedToCatalog = true;
      } catch (_) {
        // 即使维护库暂时失败，仍允许保存本次行程编辑
      } finally {
        if (mounted) setState(() => _saving = false);
      }
    }

    ScheduleHubInfo? resolvedDepHubInfo;
    ScheduleHubInfo? resolvedArrHubInfo;
    double? resolvedDistanceMeters = existing?.distance;

    if (isInter) {
      final chosen = _selectedOption ?? savedOption;
      if (chosen != null) {
        resolvedDepHubInfo = chosen.depHubInfo;
        resolvedArrHubInfo = chosen.arrHubInfo;
        if (chosen.distanceKm != null && chosen.distanceKm! > 0) {
          resolvedDistanceMeters = chosen.distanceKm! * 1000.0;
        }
      }
      // 若用户手动修改了机场/车站名但未命中预置坐标，仍传递名称以便同步节点
      if (resolvedDepHubInfo == null && depHubInput.isNotEmpty && depHubInput != _depHub) {
        resolvedDepHubInfo = ScheduleHubInfo(
          name: depHubInput,
          city: _fromCity,
          hubKind: _type == TransportType.flight ? 'airport' : 'station',
        );
      }
      if (resolvedArrHubInfo == null && arrHubInput.isNotEmpty && arrHubInput != _arrHub) {
        resolvedArrHubInfo = ScheduleHubInfo(
          name: arrHubInput,
          city: _toCity,
          hubKind: _type == TransportType.flight ? 'airport' : 'station',
        );
      }
    }

    final isLocked = isInter && (no.isNotEmpty || (dep.isNotEmpty && arr.isNotEmpty));
    final intraQuote = !isInter ? _liveIntraQuote : null;
    final intraSameType = intraQuote != null && intraQuote.type == _type;
    final updated = Transport(
      id: existing?.id,
      type: _type,
      scope: _scope,
      flightNumber: no.isNotEmpty ? no : null,
      departureTime: dep.isNotEmpty ? dep : existing?.departureTime,
      arrivalTime: arr.isNotEmpty ? arr : existing?.arrivalTime,
      durationMinutes: computedDur ?? intraQuote?.durationMinutes ?? existing?.durationMinutes,
      distance: isInter
          ? resolvedDistanceMeters
          : (intraSameType ? (intraQuote.distance ?? existing?.distance) : existing?.distance),
      price: existing?.price,
      isFixed: isInter ? (isLocked ? true : null) : true,
      estimated: isInter ? (isLocked ? false : existing?.estimated) : false,
      routeSummary: isInter ? null : (intraSameType ? intraQuote.routeSummary : null),
      walkingMeters: isInter ? null : (intraSameType ? intraQuote.walkingMeters : null),
      transitCost: isInter ? null : (intraSameType ? intraQuote.transitCost : null),
      taxiCost: isInter ? null : (intraSameType ? intraQuote.taxiCost : null),
      actualDepartureTime: existing?.actualDepartureTime,
      actualDurationMinutes: existing?.actualDurationMinutes,
      actualArrivalTime: existing?.actualArrivalTime,
      actualTimeSource: existing?.actualTimeSource,
      photoIds: existing?.photoIds ?? const [],
    );

    CraftSfx.play(CraftSoundCue.success);
    if (!mounted) return;
    Navigator.pop(
      context,
      TransportEdgeEditResult(
        transport: updated,
        departureTime: dep.isNotEmpty ? dep : null,
        arrivalTime: arr.isNotEmpty ? arr : null,
        depHubInfo: resolvedDepHubInfo,
        arrHubInfo: resolvedArrHubInfo,
        isLocked: isLocked,
        savedToCatalog: savedToCatalog,
        bookingStatus: _bookingStatus,
        voucherCode: _voucherCtrl.text.trim().isEmpty ? null : _voucherCtrl.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isInter = _scope == TransportScope.intercity;
    final types = isInter ? _intercityTypes : _intraTypes;
    final routeTitle = (_fromCity.isNotEmpty && _toCity.isNotEmpty && _fromCity != _toCity)
        ? '$_fromCity → $_toCity'
        : widget.targetLocation.name;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 12, 18, MediaQuery.of(context).viewInsets.bottom + 16),
        child: SingleChildScrollView(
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
                    color: CraftPalette.hairline,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Text(
                routeTitle,
                style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: CraftPalette.ink),
              ),
              const SizedBox(height: 2),
              Text(
                '到达 ${widget.targetLocation.name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, color: CraftPalette.inkSub),
              ),
              const SizedBox(height: 12),

              // 交通工具单行横滚（自动按当前线类型展示跨城或同城选项，不再出现冗余切换栏）
              SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: types.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final tp = types[idx];
                    final selected = _type == tp;
                    final label = Transport(type: tp, scope: _scope).displayName;
                    return ChoiceChip(
                      label: Text(
                        label,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected ? OctopusColors.primaryInk : CraftPalette.ink,
                        ),
                      ),
                      selected: selected,
                      selectedColor: OctopusColors.primarySoft,
                      backgroundColor: Colors.white,
                      side: BorderSide(
                        color: selected ? OctopusColors.primary : CraftPalette.hairline,
                      ),
                      onSelected: (_) {
                        setState(() => _type = tp);
                        if (isInter) {
                          _loadSchedules();
                        } else {
                          CraftSfx.play(CraftSoundCue.toggle);
                          _refreshIntraRoute(tp);
                        }
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),

              if (isInter) ...[
                _buildSchedulePickerArea(),
                const SizedBox(height: 10),
                _buildManualToggleAndForm(),
                if (widget.onOpenBookingUrl != null || widget.onOpenPhotos != null) ...[
                  const SizedBox(height: 8),
                  _buildLineTicketAndPhotosRow(),
                ],
              ] else ...[
                _buildIntraCitySummaryAndDuration(),
              ],

              if (_formError != null) ...[
                const SizedBox(height: 8),
                Text(
                  _formError!,
                  style: const TextStyle(fontSize: 13, color: CraftPalette.danger, fontWeight: FontWeight.w600),
                ),
              ],
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _saving ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: PreviewColors.teal,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                  ),
                  child: Text(
                    _saving
                        ? '保存中…'
                        : (isInter
                            ? (_noCtrl.text.trim().isNotEmpty
                                ? '选定 ${_noCtrl.text.trim().toUpperCase()} 并更新时刻'
                                : '保存交通线并更新时刻')
                            : '保存交通方式'),
                    style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _scopeChip(String label, bool selected, VoidCallback onTap) {
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: selected ? OctopusColors.primaryInk : CraftPalette.ink,
        ),
      ),
      selected: selected,
      selectedColor: OctopusColors.primarySoft,
      backgroundColor: Colors.white,
      side: BorderSide(color: selected ? OctopusColors.primary : CraftPalette.hairline),
      onSelected: (_) => onTap(),
    );
  }

  Widget _buildSchedulePickerArea() {
    final unitName = _type == TransportType.flight ? '航班' : '班次';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _searchCtrl,
          onChanged: _onSearchChanged,
          style: const TextStyle(fontSize: 14.5),
          decoration: InputDecoration(
            hintText: _type == TransportType.flight ? '搜航班号或航司，如 MU / CA' : '搜车次，如 G1 / G15',
            hintStyle: const TextStyle(fontSize: 13.5, color: CraftPalette.inkDim),
            prefixIcon: const Icon(Icons.search_rounded, size: 20, color: CraftPalette.inkSub),
            suffixIcon: _searchCtrl.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () {
                      _searchCtrl.clear();
                      _loadSchedules();
                    },
                  )
                : null,
            filled: true,
            fillColor: Colors.white,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: CraftPalette.hairline),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: CraftPalette.hairline),
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (_loadingSchedules)
          const SizedBox(
            height: 140,
            child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
          )
        else if (_options.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: CraftPalette.hairline),
            ),
            child: Text(
              _loadFailed
                  ? '暂未连上时刻库，请在下方手动录入$unitName'
                  : '当前航线暂无预置$unitName，可在下方手动录入并保存',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13.5, color: CraftPalette.inkSub),
            ),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 236),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: _options.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, idx) => _buildScheduleCard(_options[idx]),
            ),
          ),
      ],
    );
  }

  Widget _buildScheduleCard(ScheduleOption opt) {
    final selected = _selectedScheduleId == opt.id;
    final metaParts = <String>[
      if (opt.durationText.isNotEmpty) opt.durationText,
      if (opt.carrier.isNotEmpty) opt.carrier,
      if (opt.hubRouteText.isNotEmpty) opt.hubRouteText,
    ];
    return InkWell(
      onTap: () => _selectSchedule(opt),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: selected ? OctopusColors.primarySoft : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? OctopusColors.primary : CraftPalette.hairline,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  '${opt.depTime} → ${opt.arrTime}',
                  style: CraftTypography.tabular(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: CraftPalette.ink,
                  ),
                ),
                const Spacer(),
                Text(
                  opt.scheduleNo,
                  style: CraftTypography.tabular(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: OctopusColors.primaryInk,
                  ),
                ),
                if (selected) ...[
                  const SizedBox(width: 5),
                  const Icon(Icons.check_circle_rounded, size: 17, color: OctopusColors.primary),
                ],
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    metaParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: CraftPalette.inkSub),
                  ),
                ),
                if (opt.hubMatched)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEAF9F2),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      '匹配机场',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF1B8F5E)),
                    ),
                  )
                else if (opt.hubRouteText.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF4E5),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      '将切换枢纽',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFFB26A00)),
                    ),
                  )
                else if (opt.source == 'user')
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: OctopusColors.primarySoft,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      '已维护',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: OctopusColors.primaryInk),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildManualToggleAndForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => setState(() => _showManualForm = !_showManualForm),
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Icon(
                  _showManualForm ? Icons.expand_less_rounded : Icons.add_circle_outline_rounded,
                  size: 18,
                  color: OctopusColors.primaryInk,
                ),
                const SizedBox(width: 6),
                const Text(
                  '没找到？手动录入并维护到航班库',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: OctopusColors.primaryInk),
                ),
              ],
            ),
          ),
        ),
        if (_showManualForm) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _noCtrl,
                  onChanged: (_) => setState(() {
                    _selectedScheduleId = null;
                    _selectedOption = null;
                  }),
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  decoration: InputDecoration(
                    labelText: '航班号 / 车次',
                    hintText: 'MU5104',
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _carrierCtrl,
                  style: const TextStyle(fontSize: 15),
                  decoration: InputDecoration(
                    labelText: '航司(选填)',
                    hintText: '东航',
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _depHubCtrl,
                  onChanged: (_) => setState(() {
                    _selectedScheduleId = null;
                    _selectedOption = null;
                  }),
                  style: const TextStyle(fontSize: 14),
                  decoration: InputDecoration(
                    labelText: '出发机场/车站',
                    hintText: '如 大兴 / 北京南',
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _arrHubCtrl,
                  onChanged: (_) => setState(() {
                    _selectedScheduleId = null;
                    _selectedOption = null;
                  }),
                  style: const TextStyle(fontSize: 14),
                  decoration: InputDecoration(
                    labelText: '到达机场/车站',
                    hintText: '如 浦东T2 / 虹桥T2',
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _depCtrl,
                  style: CraftTypography.tabular(fontSize: 15.5, fontWeight: FontWeight.w600),
                  decoration: InputDecoration(
                    labelText: '出发 (HH:mm)',
                    hintText: '09:00',
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _arrCtrl,
                  style: CraftTypography.tabular(fontSize: 15.5, fontWeight: FontWeight.w600),
                  decoration: InputDecoration(
                    labelText: '到达 (HH:mm)',
                    hintText: '11:25',
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _saveToCatalog,
            activeTrackColor: OctopusColors.primary,
            title: const Text(
              '同步保存到航班库，下次直接选',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: CraftPalette.ink),
            ),
            onChanged: (v) => setState(() => _saveToCatalog = v),
          ),
        ],
      ],
    );
  }

  Widget _buildIntraCitySummaryAndDuration() {
    final active = _liveIntraQuote ?? widget.targetLocation.transport;
    final summary = active?.routeSummary?.trim();
    final distKm = active?.distance != null && active!.distance! > 0
        ? '${(active.distance! / 1000).toStringAsFixed(1)}km'
        : null;
    final costLabel = _type == TransportType.taxi && active?.taxiCost != null && active!.taxiCost! > 0
        ? '约¥${active.taxiCost!.round()}'
        : ((_type == TransportType.subway || _type == TransportType.transit) &&
                active?.transitCost != null &&
                active!.transitCost! > 0
            ? '票价¥${active.transitCost!.toStringAsFixed(active.transitCost! % 1 == 0 ? 0 : 1)}'
            : null);
    final curDur = int.tryParse(_durCtrl.text.trim());
    const presets = [10, 20, 30, 45, 60];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_loadingIntraRoute) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: OctopusColors.primary.withValues(alpha: 0.28)),
            ),
            child: const Row(
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: OctopusColors.primary),
                ),
                SizedBox(width: 8),
                Text(
                  '正在查询高德实时路线与耗时…',
                  style: TextStyle(fontSize: 13, color: CraftPalette.inkSub, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ] else if ((summary != null && summary.isNotEmpty) || distKm != null || costLabel != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: CraftPalette.hairline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  [
                    if (summary != null && summary.isNotEmpty) summary,
                    if (distKm != null && (summary == null || !summary.contains(distKm))) distKm,
                    if (costLabel != null && (summary == null || !summary.contains('¥'))) costLabel,
                  ].join(' · '),
                  style: const TextStyle(fontSize: 13.5, color: CraftPalette.ink, fontWeight: FontWeight.w600),
                ),
                if (_intraRouteHint != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    _intraRouteHint!,
                    style: const TextStyle(fontSize: 11.5, color: CraftPalette.inkSub),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final m in presets)
              ChoiceChip(
                label: Text('$m分', style: const TextStyle(fontSize: 13)),
                selected: curDur == m,
                selectedColor: OctopusColors.primarySoft,
                backgroundColor: Colors.white,
                side: BorderSide(color: curDur == m ? OctopusColors.primary : CraftPalette.hairline),
                onSelected: (_) => setState(() => _durCtrl.text = '$m'),
              ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _durCtrl,
          keyboardType: TextInputType.number,
          onChanged: (_) => setState(() {}),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          decoration: InputDecoration(
            labelText: '预计耗时（分钟）',
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      ],
    );
  }

  Widget _buildLineTicketAndPhotosRow() {
    final booked = _bookingStatus == 'booked';
    final showVoucherInput = booked || _voucherCtrl.text.trim().isNotEmpty;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: CraftPalette.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Text('票务', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: CraftPalette.inkSub)),
              const SizedBox(width: 8),
              _scopeChip('待购票', !booked, () => setState(() => _bookingStatus = 'pending')),
              const SizedBox(width: 6),
              _scopeChip('已出票', booked, () => setState(() => _bookingStatus = 'booked')),
              const Spacer(),
              if (widget.onOpenBookingUrl != null)
                TextButton(
                  onPressed: widget.onOpenBookingUrl,
                  style: TextButton.styleFrom(
                    foregroundColor: OctopusColors.primaryInk,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('去购票 ↗', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                ),
              if (widget.onOpenPhotos != null)
                IconButton(
                  tooltip: '沿途相册',
                  onPressed: () {
                    Navigator.pop(context);
                    widget.onOpenPhotos!();
                  },
                  icon: Badge(
                    isLabelVisible: widget.photoCount > 0,
                    label: Text('${widget.photoCount}'),
                    child: const Icon(Icons.photo_library_outlined, size: 19, color: CraftPalette.ink),
                  ),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          if (showVoucherInput) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _voucherCtrl,
              style: const TextStyle(fontSize: 13.5),
              decoration: InputDecoration(
                hintText: '订单号 / 座位号（选填）',
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
