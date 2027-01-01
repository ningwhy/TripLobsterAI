import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/trip_cost.dart';
import '../models/trip_models.dart';
import '../providers/trip_provider.dart';
import '../services/api_client.dart';
import '../theme/app_colors.dart';
import '../theme/octopus_theme.dart';
import '../design_craft/design_craft.dart';
import 'location_search_page.dart';
import 'trip_preview_page.dart';

/// P0-2 AI 智能行程生成（单城深度游 + 多城走廊环线 + 攻略经验一键提取）
/// 交互原则（AI 副驾）：AI 给建议，用户做决策 —— 生成后先预览，可一键加回被收紧景点，采纳后继续精细编辑
class AiPlanPage extends StatefulWidget {
  final String? initialCity;

  const AiPlanPage({super.key, this.initialCity});

  @override
  State<AiPlanPage> createState() => _AiPlanPageState();
}

class _CorridorStopCity {
  final String name;
  bool isWaypoint; // true = 过路城（只玩2-3h不过夜），false = 过夜城

  _CorridorStopCity({required this.name, this.isWaypoint = false});
}

class _AiPlanPageState extends State<AiPlanPage> {
  static const _interests = [
    {'key': 'nature', 'label': '自然风光'},
    {'key': 'culture', 'label': '历史人文'},
    {'key': 'museum', 'label': '博物馆'},
    {'key': 'fun', 'label': '主题乐园'},
    {'key': 'shopping', 'label': '购物商圈'},
    {'key': 'arts', 'label': '文艺打卡'},
  ];

  final _cityController = TextEditingController();
  final _originController = TextEditingController();
  final _addStopController = TextEditingController();
  final _mustController = TextEditingController();
  final _descController = TextEditingController();

  DateTime _startDate = DateTime.now().add(const Duration(days: 14));
  int _days = 3;
  String _pace = 'normal';
  final Set<String> _selectedInterests = {'nature', 'culture'};

  // 多城走廊规划开关与参数
  bool _isCorridorMode = false;
  final List<_CorridorStopCity> _corridorCities = [];
  bool _roundTrip = true;
  bool _ev = false;

  // 从粘贴攻略提取出的实用经验贴士（采纳时自动挂载到匹配地点或首站备注）
  List<String> _importedExperienceNotes = [];
  // 用户在预览阶段勾选加回的被裁剪候选景点
  final Set<int> _restoredSuggestionIndices = {};

  bool _generating = false;
  int _step = 0; // 3 步极简引导：0=去哪 1=怎么去 2=偏好
  int _pipelineStageIndex = 0;
  Timer? _pipelineTimer;
  Map<String, dynamic>? _result;
  String? _error;
  TripMode _tripMode = TripMode.pureTransit;
  String _intercityVehicle = 'highSpeedTrain';
  int _adults = 2;
  int _children = 0;
  int _rooms = 1;
  RoomType? _roomType;
  String _budget = 'comfort';

  @override
  void initState() {
    super.initState();
    if (widget.initialCity != null && widget.initialCity!.isNotEmpty) {
      _cityController.text = widget.initialCity!;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final homeCity = context.read<TripProvider>().homeLocation?.city;
      if (homeCity != null && homeCity.isNotEmpty && _originController.text.isEmpty) {
        _originController.text = homeCity;
      }
    });
  }

  @override
  void dispose() {
    _pipelineTimer?.cancel();
    _cityController.dispose();
    _originController.dispose();
    _addStopController.dispose();
    _mustController.dispose();
    _descController.dispose();
    super.dispose();
  }

  void _startPipelineProgress() {
    _pipelineTimer?.cancel();
    _pipelineTimer = Timer.periodic(const Duration(milliseconds: 1400), (_) {
      if (!mounted) return;
      if (_pipelineStageIndex < 4) {
        setState(() => _pipelineStageIndex++);
      }
    });
  }

  void _stopPipelineProgress() {
    _pipelineTimer?.cancel();
    _pipelineTimer = null;
  }

  Widget _buildGeneratingPipelineView() {
    const stages = [
      (title: '四类停留点语义召回', desc: '大模型筛选吃 · 住 · 玩 · 购，高德 POI 去幻觉落盘'),
      (title: '空间聚类与枢纽引力排序', desc: '全天乐园隔离 · 过夜锚点锁定 · 2-opt 最短路径'),
      (title: '第五类交通枢纽对称注入', desc: '按出行方式自动补充机场 / 高铁站 / 取车点与家起点'),
      (title: '游玩宽松度弹性排程', desc: '按节奏伸缩停留时长，超载非必去点柔和退入备选'),
      (title: '高德实时路网零缝隙校准', desc: '逐段请求地铁/驾车/步行耗时与票价，闭合全天时间链'),
    ];
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: BorderBeamCard(
          borderRadius: 22,
          strokeWidth: 1.8,
          backgroundColor: CraftPalette.surface,
          child: Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: CraftPalette.surface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: CraftPalette.hairline),
              boxShadow: CraftShadows.ambient(),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: OctopusColors.primarySoft,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: OctopusColors.primary),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _isCorridorMode ? '正在构建多城走廊行程' : '正在编排五段式点线行程',
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: OctopusColors.ink),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '第 ${_pipelineStageIndex + 1} / 5 阶段 · 真实数据实时计算',
                            style: CraftTypography.tabular(fontSize: 11.5, fontWeight: FontWeight.w500, color: OctopusColors.sub),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SpatialAccordion(
                  initiallyExpanded: true,
                  backgroundColor: CraftPalette.canvas,
                  header: const Text(
                    '实时流水线进度',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: OctopusColors.ink),
                  ),
                  body: Column(
                    children: [
                      for (var i = 0; i < stages.length; i++)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 1),
                                child: Icon(
                                  i < _pipelineStageIndex
                                      ? Icons.check_circle_rounded
                                      : (i == _pipelineStageIndex
                                          ? Icons.timelapse_rounded
                                          : Icons.radio_button_unchecked_rounded),
                                  size: 16,
                                  color: i < _pipelineStageIndex
                                      ? CraftPalette.ok
                                      : (i == _pipelineStageIndex ? OctopusColors.primary : CraftPalette.inkDim),
                                ),
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      stages[i].title,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: i <= _pipelineStageIndex ? FontWeight.w700 : FontWeight.w500,
                                        color: i <= _pipelineStageIndex ? OctopusColors.ink : OctopusColors.sub,
                                      ),
                                    ),
                                    if (i == _pipelineStageIndex)
                                      Text(
                                        stages[i].desc,
                                        style: const TextStyle(fontSize: 10.5, color: OctopusColors.sub, height: 1.3),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _addCorridorCitiesFromInput(String raw) {
    final names = raw
        .split(RegExp(r'[,，、→\-\s]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (names.isEmpty) return;
    setState(() {
      for (final n in names) {
        if (_corridorCities.length >= 8) break;
        if (!_corridorCities.any((c) => c.name == n)) {
          _corridorCities.add(_CorridorStopCity(name: n));
        }
      }
      _addStopController.clear();
    });
  }

  Future<void> _openImportNotesSheet() async {
    final notesCtrl = TextEditingController();
    String? sheetErr;
    var parsing = false;

    final parsed = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              18,
              20,
              MediaQuery.of(ctx).viewInsets.bottom + 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.auto_fix_high_rounded, color: AppColors.primary, size: 20),
                    SizedBox(width: 8),
                    Text(
                      '粘贴攻略 / 游记自动提取',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  '把小红书、公众号或群聊里的攻略文字粘贴进来，自动识别城市路线、天数、必去点与避坑经验。',
                  style: TextStyle(fontSize: 12, color: AppColors.textSub, height: 1.4),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: notesCtrl,
                  maxLines: 6,
                  decoration: InputDecoration(
                    hintText: '例如：国庆从北京开电车带娃去威海6天，路过潍坊吃肉火烧，必去【刘公岛】【那香海】，注意博物馆要提前预约…',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    filled: true,
                    fillColor: AppColors.cardPlain,
                  ),
                ),
                if (sheetErr != null) ...[
                  const SizedBox(height: 8),
                  Text(sheetErr!, style: const TextStyle(fontSize: 12, color: Colors.red)),
                ],
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: parsing
                        ? null
                        : () async {
                            final raw = notesCtrl.text.trim();
                            if (raw.isEmpty) {
                              setSheetState(() => sheetErr = '请先粘贴攻略文本');
                              return;
                            }
                            setSheetState(() {
                              parsing = true;
                              sheetErr = null;
                            });
                            try {
                              final res = await ApiClient.parseTravelNotes(raw);
                              if (ctx.mounted) Navigator.pop(ctx, res);
                            } on ApiException catch (e) {
                              setSheetState(() {
                                parsing = false;
                                sheetErr = e.message;
                              });
                            } catch (e) {
                              setSheetState(() {
                                parsing = false;
                                sheetErr = '提取失败，请检查网络连接';
                              });
                            }
                          },
                    icon: parsing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.bolt_rounded, size: 18),
                    label: Text(parsing ? '正在解析攻略…' : '提取路线与经验'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    notesCtrl.dispose();
    if (parsed == null || !mounted) return;

    final cities = (parsed['cities'] as List? ?? const []).map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
    final waypoints = (parsed['waypointCities'] as List? ?? const []).map((e) => e.toString()).toSet();
    final mustVisit = (parsed['mustVisit'] as List? ?? const []).map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
    final expNotes = (parsed['experienceNotes'] as List? ?? const []).map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
    final interests = (parsed['interests'] as List? ?? const []).map((e) => e.toString()).toList();
    final days = (parsed['days'] as num?)?.round();
    final pace = parsed['pace'] as String?;
    final mode = parsed['tripMode'] as String?;
    final isEv = parsed['ev'] == true;

    setState(() {
      if (days != null && days >= 1 && days <= 15) _days = days;
      if (pace != null && ['relaxed', 'normal', 'packed'].contains(pace)) _pace = pace;
      if (mode != null) {
        _tripMode = TripMode.values.firstWhere((e) => e.name == mode, orElse: () => _tripMode);
      }
      if (isEv) {
        _ev = true;
        if (_tripMode == TripMode.pureTransit) _tripMode = TripMode.pureDrive;
      }
      if (interests.isNotEmpty) {
        _selectedInterests.addAll(interests);
      }
      if (mustVisit.isNotEmpty) {
        _mustController.text = mustVisit.take(5).join('、');
      }
      _importedExperienceNotes = expNotes;

      if (cities.length >= 2) {
        _isCorridorMode = true;
        final homeCity = context.read<TripProvider>().homeLocation?.city ?? '';
        if (_originController.text.trim().isEmpty) {
          _originController.text = homeCity.isNotEmpty ? homeCity : cities.first;
        }
        final originClean = _originController.text.trim().replaceAll('市', '');
        final stopList = cities
            .where((c) => c.replaceAll('市', '') != originClean)
            .take(8)
            .map((c) => _CorridorStopCity(name: c, isWaypoint: waypoints.contains(c)))
            .toList();
        if (stopList.isNotEmpty) {
          _corridorCities
            ..clear()
            ..addAll(stopList);
        }
      } else if (cities.length == 1) {
        _isCorridorMode = false;
        _cityController.text = cities.first;
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '已提取 ${cities.length} 个城市、${mustVisit.length} 个必去点、${expNotes.length} 条实用经验',
        ),
      ),
    );
  }

  Future<void> _generate() async {
    final provider = context.read<TripProvider>();
    final mustList = _mustController.text
        .split(RegExp(r'[,，、\s]+'))
        .where((e) => e.trim().isNotEmpty)
        .take(5)
        .toList();

    if (!_isCorridorMode) {
      final city = _cityController.text.trim();
      if (city.isEmpty) {
        setState(() => _error = '请填写目的地城市');
        return;
      }
      setState(() {
        _generating = true;
        _pipelineStageIndex = 0;
        _error = null;
        _result = null;
        _restoredSuggestionIndices.clear();
      });
      _startPipelineProgress();
      try {
        final originText = _originController.text.trim();
        final home = provider.homeLocation;
        final fromCity = originText.isNotEmpty ? originText : (home?.displayCity.isNotEmpty == true ? home!.displayCity : null);
        final homeCity = (home?.displayCity ?? '').trim();
        final fromClean = (fromCity ?? '').replaceAll(RegExp(r'(市|地区|自治州)$'), '').trim();
        final passHome = home != null && (fromClean.isEmpty || homeCity == fromClean);
        final result = await ApiClient.generatePlan(
          city: city,
          days: _days,
          startDate: DateFormat('yyyy-MM-dd').format(_startDate),
          pace: _pace,
          interests: _selectedInterests.toList(),
          tripMode: _tripMode.name,
          intercityVehicle: _intercityVehicle,
          description: _descController.text.trim(),
          fromCity: fromCity,
          roundTrip: _roundTrip,
          homeLocation: passHome ? home.toJson() : null,
          adults: _adults,
          children: _children,
          rooms: _rooms,
          roomType: _roomType?.name,
          budget: _budget,
          mustVisit: mustList,
        );
        setState(() => _result = result);
        CraftSfx.play(CraftSoundCue.success);
      } on ApiException catch (e) {
        setState(() => _error = e.message);
      } catch (_) {
        setState(() => _error = '生成失败，请稍后再试');
      } finally {
        _stopPipelineProgress();
        setState(() => _generating = false);
      }
      return;
    }

    // 多城走廊规划分支（POST /api/planner/corridor）
    if (_addStopController.text.trim().isNotEmpty) {
      _addCorridorCitiesFromInput(_addStopController.text);
    }
    final origin = _originController.text.trim().isNotEmpty
        ? _originController.text.trim()
        : (provider.homeLocation?.displayCity ?? '').trim();
    if (origin.isEmpty) {
      setState(() => _error = '多城走廊模式请填写出发城市（或先设置家的位置）');
      return;
    }

    setState(() {
      _generating = true;
      _pipelineStageIndex = 0;
      _error = null;
      _result = null;
      _restoredSuggestionIndices.clear();
    });
    _startPipelineProgress();
    try {
      final citiesPayload = _corridorCities
          .map((c) => <String, dynamic>{
                'name': c.name,
                'stopType': c.isWaypoint ? 'waypoint' : 'overnight',
              })
          .toList();
      final result = await ApiClient.generateCorridorPlan(
        origin: origin,
        cities: citiesPayload,
        days: _days,
        startDate: DateFormat('yyyy-MM-dd').format(_startDate),
        pace: _pace,
        interests: _selectedInterests.toList(),
        tripMode: _tripMode.name,
        roundTrip: _roundTrip,
        ev: _ev,
        intercityVehicle: _intercityVehicle,
        description: _descController.text.trim(),
        adults: _adults,
        children: _children,
        rooms: _rooms,
        roomType: _roomType?.name,
        budget: _budget,
        mustVisit: mustList,
      );
      setState(() => _result = result);
      CraftSfx.play(CraftSoundCue.success);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = '多城走廊生成失败，请稍后再试');
    } finally {
      _stopPipelineProgress();
      setState(() => _generating = false);
    }
  }

  Future<void> _adopt() async {
    final trip = _buildTrip(_result!);
    final provider = context.read<TripProvider>();
    await provider.createTrip(trip);
    if (!mounted) return;
    Navigator.of(context).pop();
    await provider.autoSync();
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => TripPreviewPage(trip: trip)),
    );
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已采纳 AI 行程，可在时间线中随时调整并一键重算')),
    );
  }

  String? _costString(dynamic raw) {
    if (raw is String) return raw.isEmpty ? null : raw;
    if (raw is num) return raw.toString();
    return null;
  }

  bool _isMustVisit(String name) {
    final keys = _mustController.text
        .split(RegExp(r'[,，、;；\s]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (name.isEmpty || keys.isEmpty) return false;
    return keys.any((k) => name.contains(k) || k.contains(name));
  }

  bool? _readTriState(dynamic raw) => (raw is bool) ? raw : null;

  Transport? _buildTransport(dynamic raw) {
    if (raw is! Map) return null;
    final t = Map<String, dynamic>.from(raw);
    return Transport(
      type: TransportType.values.firstWhere(
        (e) => e.name == t['type'],
        orElse: () => TransportType.other,
      ),
      scope: TransportScope.values.firstWhere(
        (e) => e.name == t['scope'],
        orElse: () => TransportScope.intraCity,
      ),
      flightNumber: t['flightNumber'] as String?,
      departureTime: t['departureTime'] as String?,
      arrivalTime: t['arrivalTime'] as String?,
      durationMinutes: (t['durationMinutes'] as num?)?.round(),
      distance: (t['distance'] as num?)?.toDouble(),
      price: t['price'] as num?,
      isFixed: t['isFixed'] as bool?,
      estimated: t['estimated'] as bool?,
      routeSummary: t['routeSummary'] as String?,
      walkingMeters: (t['walkingMeters'] as num?)?.round(),
      transitCost: t['transitCost'] as num?,
      taxiCost: t['taxiCost'] as num?,
    );
  }

  /// 为地点匹配导入攻略中的相关经验句
  String? _matchImportedExperience(String locName) {
    if (locName.isEmpty || _importedExperienceNotes.isEmpty) return null;
    for (final note in _importedExperienceNotes) {
      if (note.contains(locName)) return note;
    }
    return null;
  }

  Trip _buildTrip(Map<String, dynamic> result) {
    final tripData = Map<String, dynamic>.from(result['trip'] as Map);
    final now = DateTime.now();

    TripCost? statsCost;
    final rawStats = result['stats'];
    if (rawStats is Map) {
      final rawCost = rawStats['cost'];
      if (rawCost is Map) {
        statsCost = TripCost.fromJson(Map<String, dynamic>.from(rawCost));
      }
    }

    final days = (tripData['days'] as List).map((d) {
      final day = Map<String, dynamic>.from(d as Map);
      return TripDay(
        date: DateTime.parse(day['date'] as String),
        dayNumber: day['dayNumber'] as int,
        locations: (day['locations'] as List).map((l) {
          final loc = Map<String, dynamic>.from(l as Map);
          final locName = (loc['name'] ?? '').toString();
          return Location(
            name: locName,
            address: loc['address'] ?? '',
            latitude: (loc['latitude'] as num?)?.toDouble(),
            longitude: (loc['longitude'] as num?)?.toDouble(),
            city: loc['city'],
            district: loc['district'],
            type: LocationType.values.firstWhere(
              (e) => e.name == loc['type'],
              orElse: () => LocationType.attraction,
            ),
            hubKind: loc['hubKind'],
            stayMinutes: loc['stayMinutes'],
            transportMinutes: loc['transportMinutes'],
            openTime: loc['openTime'],
            closeTime: loc['closeTime'],
            isAutoAdded: loc['isAutoAdded'] == true,
            hotelCandidates: (loc['hotelCandidates'] as List?)
                ?.map((e) => Map<String, dynamic>.from(e as Map))
                .toList(),
            arrivalTime: loc['arrivalTime'] as String?,
            leaveTime: loc['leaveTime'] as String?,
            rating: (loc['rating'] as num?)?.toDouble(),
            stayNote: loc['stayNote'] as String?,
            cost: _costString(loc['cost']),
            fixed: _isMustVisit(locName),
            transport: _buildTransport(loc['transport']),
            openHoursRaw: loc['openHoursRaw'] as String?,
            lastEntryTime: loc['lastEntryTime'] as String?,
            closedOnDate: _readTriState(loc['closedOnThisDate'] ?? loc['closedOnDate']),
            openSegments: (loc['openSegments'] as List?)
                ?.map(OpenSegment.tryFromJson)
                .whereType<OpenSegment>()
                .toList(),
            holidayName: loc['holidayName'] as String?,
            holidayStatus: loc['holidayStatus'] as String?,
            boundaryRole: loc['boundaryRole'] as String?,
            experienceNote: _matchImportedExperience(locName),
          );
        }).toList(),
      );
    }).toList();

    // 若用户在预览页勾选了「加回被收紧的候选景点」，将其加回到对应城市所在天（插在当晚酒店之前）
    if (_restoredSuggestionIndices.isNotEmpty && rawStats is Map) {
      final suggestions = (rawStats['suggestions'] as List? ?? const []);
      for (final idx in _restoredSuggestionIndices) {
        if (idx < 0 || idx >= suggestions.length) continue;
        final rawSug = suggestions[idx];
        if (rawSug is! Map) continue;
        final sug = Map<String, dynamic>.from(rawSug);
        final sugCity = (sug['city'] ?? '').toString();
        final restoredLoc = Location(
          name: (sug['name'] ?? '').toString(),
          address: (sug['address'] ?? '').toString(),
          latitude: (sug['lat'] as num?)?.toDouble() ?? (sug['latitude'] as num?)?.toDouble(),
          longitude: (sug['lng'] as num?)?.toDouble() ?? (sug['longitude'] as num?)?.toDouble(),
          city: sugCity.isEmpty ? null : sugCity,
          type: LocationType.attraction,
          stayMinutes: 90,
          rating: (sug['rating'] as num?)?.toDouble(),
          experienceNote: '已从收紧候选中手动加回，建议点顶栏「重算」校准时间链',
        );

        TripDay targetDay = days.first;
        if (sugCity.isNotEmpty) {
          for (final d in days) {
            if (d.locations.any((l) => (l.city ?? '').contains(sugCity) || sugCity.contains(l.city ?? '__'))) {
              targetDay = d;
              break;
            }
          }
        }
        final hotelIdx = targetDay.locations.lastIndexWhere((l) => l.type == LocationType.hotel);
        if (hotelIdx >= 0) {
          targetDay.locations.insert(hotelIdx, restoredLoc);
        } else {
          targetDay.locations.add(restoredLoc);
        }
      }
    }

    // 若有通用导入经验但未命中具体景点名，挂在首日首站 experienceNote 供随时查阅
    if (_importedExperienceNotes.isNotEmpty && days.isNotEmpty && days.first.locations.isNotEmpty) {
      final unmatched = _importedExperienceNotes
          .where((n) => !days.expand((d) => d.locations).any((l) => l.experienceNote == n))
          .toList();
      if (unmatched.isNotEmpty) {
        final first = days.first.locations.first;
        final joined = unmatched.take(3).join('；');
        first.experienceNote = first.experienceNote == null
            ? joined
            : '${first.experienceNote}；$joined';
      }
    }

    return Trip(
      name: tripData['name'] ?? 'AI 生成行程',
      startDate: DateTime.parse(tripData['startDate'] as String),
      endDate: DateTime.parse(tripData['endDate'] as String),
      days: days,
      tripMode: TripMode.values.firstWhere(
        (e) => e.name == tripData['tripMode'],
        orElse: () => TripMode.pureTransit,
      ),
      homeLocation: context.read<TripProvider>().homeLocation,
      adults: _adults,
      children: _children,
      rooms: _rooms,
      roomType: _roomType,
      budget: _budget,
      createdAt: now,
      updatedAt: now,
      statsCost: statsCost,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OctopusColors.cardPlain,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        centerTitle: true,
        title: const Text(
          'AI 智能规划',
          style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: OctopusColors.ink),
        ),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: OctopusColors.cardLine),
        ),
        actions: [
          if (_result == null && !_generating)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: TextButton.icon(
                onPressed: _openImportNotesSheet,
                style: TextButton.styleFrom(
                  backgroundColor: OctopusColors.primarySoft,
                  foregroundColor: OctopusColors.primaryInk,
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.content_paste_go_rounded, size: 15),
                label: const Text('粘贴攻略', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ),
        ],
      ),
      body: _generating
          ? _buildGeneratingPipelineView()
          : _result != null
              ? _buildResultView(_result!)
              : _buildFormView(),
    );
  }

  Widget _sectionCard({
    required String title,
    IconData? icon,
    Color? iconColor,
    Widget? trailing,
    required Widget child,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: OctopusColors.cardLine),
        boxShadow: AppColors.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 17, color: iconColor ?? OctopusColors.primary),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: OctopusColors.ink),
                ),
              ),
              if (trailing != null) trailing,
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  InputDecoration _softInput(String label, {String? hint, IconData? icon}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: const TextStyle(fontSize: 14, color: OctopusColors.sub),
      hintStyle: const TextStyle(fontSize: 14, color: OctopusColors.dim),
      prefixIcon: icon != null ? Icon(icon, size: 20, color: OctopusColors.primary) : null,
      filled: true,
      fillColor: OctopusColors.cardPlain,
      contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 15),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: OctopusColors.cardLine),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: OctopusColors.cardLine),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: OctopusColors.primary, width: 1.6),
      ),
    );
  }

  Widget _pillGroup<T>({
    required List<({T value, String label, IconData? icon})> options,
    required T selected,
    required ValueChanged<T> onSelect,
  }) {
    return Row(
      children: [
        for (var i = 0; i < options.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: GestureDetector(
              onTap: () => onSelect(options[i].value),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 6),
                decoration: BoxDecoration(
                  color: selected == options[i].value ? OctopusColors.primary : OctopusColors.cardPlain,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: selected == options[i].value ? OctopusColors.primary : OctopusColors.cardLine,
                  ),
                  boxShadow: selected == options[i].value
                      ? [
                          BoxShadow(
                            color: OctopusColors.primary.withValues(alpha: 0.25),
                            blurRadius: 8,
                            offset: const Offset(0, 3),
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (options[i].icon != null) ...[
                      Icon(
                        options[i].icon,
                        size: 16,
                        color: selected == options[i].value ? Colors.white : OctopusColors.sub,
                      ),
                      const SizedBox(width: 5),
                    ],
                    Flexible(
                      child: Text(
                        options[i].label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: selected == options[i].value ? Colors.white : OctopusColors.ink,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildFormView() {
    const stepTitles = ['想去哪儿？', '怎么出行？', '节奏与偏好'];
    return Column(
      children: [
        // 极简 3 步进度指示条
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  for (var i = 0; i < 3; i++) ...[
                    if (i > 0) const SizedBox(width: 6),
                    Expanded(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        height: 4.5,
                        decoration: BoxDecoration(
                          color: i <= _step ? OctopusColors.primary : OctopusColors.cardLine,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    stepTitles[_step],
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: OctopusColors.ink),
                  ),
                  const Spacer(),
                  Text(
                    '${_step + 1} / 3',
                    style: CraftTypography.tabular(fontSize: 13.5, color: OctopusColors.sub),
                  ),
                ],
              ),
            ],
          ),
        ),

        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: ListView(
              key: ValueKey(_step),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              children: [
                if (_step == 0) _buildStepDestination(),
                if (_step == 1) _buildStepTransport(),
                if (_step == 2) _buildStepPreferences(),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFEFF1),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFFFC5CC)),
                    ),
                    child: Text(_error!, style: const TextStyle(color: Color(0xFFD63B4D), fontSize: 14, fontWeight: FontWeight.w600)),
                  ),
                ],
              ],
            ),
          ),
        ),

        // 底部双栏简洁导航
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: OctopusColors.cardLine)),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                if (_step > 0) ...[
                  OutlinedButton(
                    onPressed: () => setState(() {
                      _error = null;
                      _step--;
                    }),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: OctopusColors.ink,
                      side: const BorderSide(color: OctopusColors.cardLine, width: 1.4),
                      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                    ),
                    child: const Text('上一步', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [OctopusColors.primary, OctopusColors.primaryDeep],
                      ),
                      borderRadius: BorderRadius.circular(999),
                      boxShadow: [
                        BoxShadow(
                          color: OctopusColors.primary.withValues(alpha: 0.3),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: ElevatedButton(
                      onPressed: () {
                        if (_step == 0 && !_isCorridorMode && _cityController.text.trim().isEmpty) {
                          setState(() => _error = '请填写目的地城市');
                          return;
                        }
                        if (_step < 2) {
                          CraftSfx.play(CraftSoundCue.toggle);
                          setState(() {
                            _error = null;
                            _step++;
                          });
                        } else {
                          _generate();
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        shadowColor: Colors.transparent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                      ),
                      child: Text(
                        _step < 2 ? '下一步' : '生成行程',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStepDestination() {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: OctopusColors.cardLine),
          ),
          child: Row(
            children: [
              _modeTab(
                selected: !_isCorridorMode,
                icon: Icons.location_city_rounded,
                label: '单城',
                onTap: () => setState(() => _isCorridorMode = false),
              ),
              _modeTab(
                selected: _isCorridorMode,
                icon: Icons.alt_route_rounded,
                label: '多城环线',
                onTap: () => setState(() {
                  _isCorridorMode = true;
                  if (_days < 5) _days = 5;
                  if (_tripMode == TripMode.pureTransit) _tripMode = TripMode.pureDrive;
                }),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (_importedExperienceNotes.isNotEmpty) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF4EA),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                const Icon(Icons.tips_and_updates_rounded, size: 18, color: OctopusColors.cardOrange),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '已导入 ${_importedExperienceNotes.length} 条攻略笔记',
                    style: const TextStyle(fontSize: 13.5, color: Color(0xFF9A5B00), fontWeight: FontWeight.w600),
                  ),
                ),
                GestureDetector(
                  onTap: () => setState(() => _importedExperienceNotes = []),
                  child: const Icon(Icons.close_rounded, size: 18, color: Color(0xFF9A5B00)),
                ),
              ],
            ),
          ),
        ],
        _sectionCard(
          title: '城市与日期',
          icon: Icons.flight_takeoff_rounded,
          trailing: _homeQuickChip(),
          child: Column(
            children: [
              if (!_isCorridorMode) ...[
                TextField(
                  controller: _originController,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  decoration: _softInput('出发地', hint: '北京', icon: Icons.trip_origin_rounded),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _cityController,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  decoration: _softInput('目的地', hint: '上海', icon: Icons.place_rounded),
                ),
              ] else
                _buildCorridorCitiesFields(),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _tapTile(
                      icon: Icons.calendar_month_rounded,
                      label: '出发',
                      value: DateFormat('M月d日').format(_startDate),
                      onTap: _pickDate,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _tapTile(
                      icon: Icons.schedule_rounded,
                      label: '天数',
                      value: '$_days 天',
                      onTap: _pickDays,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SwitchListTile.adaptive(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                value: _roundTrip,
                activeTrackColor: OctopusColors.primary,
                title: const Text(
                  '自动安排返程',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: OctopusColors.ink),
                ),
                onChanged: (v) => setState(() => _roundTrip = v),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStepTransport() {
    return Column(
      children: [
        _sectionCard(
          title: '出行方式',
          icon: Icons.directions_transit_rounded,
          iconColor: OctopusColors.cardOrange,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _pillGroup<TripMode>(
                selected: _tripMode,
                onSelect: (v) => setState(() => _tripMode = v),
                options: const [
                  (value: TripMode.pureTransit, label: '公共交通', icon: null),
                  (value: TripMode.pureDrive, label: '纯自驾', icon: null),
                  (value: TripMode.transitPlusRental, label: '落地租车', icon: null),
                ],
              ),
              if (_tripMode != TripMode.pureDrive) ...[
                const SizedBox(height: 18),
                const Text('往返工具', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: OctopusColors.sub)),
                const SizedBox(height: 10),
                _pillGroup<String>(
                  selected: _intercityVehicle,
                  onSelect: (v) => setState(() => _intercityVehicle = v),
                  options: const [
                    (value: 'flight', label: '✈️ 飞机', icon: null),
                    (value: 'highSpeedTrain', label: '🚄 高铁', icon: null),
                    (value: 'bus', label: '🚌 大巴', icon: null),
                    (value: 'ship', label: '⛴️ 船', icon: null),
                  ],
                ),
              ],
              if (_isCorridorMode && (_tripMode == TripMode.pureDrive || _tripMode == TripMode.transitPlusRental)) ...[
                const SizedBox(height: 12),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: _ev,
                  activeTrackColor: OctopusColors.primary,
                  title: const Text('电车自动规划充电', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                  onChanged: (v) => setState(() => _ev = v),
                ),
              ],
            ],
          ),
        ),
        _sectionCard(
          title: '同行与住宿',
          icon: Icons.people_rounded,
          iconColor: OctopusColors.cardGreen,
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(child: _stepper('大人', _adults, (v) => setState(() => _adults = v), min: 1)),
                  const SizedBox(width: 10),
                  Expanded(child: _stepper('小孩', _children, (v) => setState(() => _children = v), min: 0)),
                  const SizedBox(width: 10),
                  Expanded(child: _stepper('房间', _rooms, (v) => setState(() => _rooms = v), min: 1)),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final rt in RoomType.values)
                    GestureDetector(
                      onTap: () => setState(() => _roomType = _roomType == rt ? null : rt),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                        decoration: BoxDecoration(
                          color: _roomType == rt ? OctopusColors.primarySoft : OctopusColors.cardPlain,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: _roomType == rt ? OctopusColors.primary : OctopusColors.cardLine,
                          ),
                        ),
                        child: Text(
                          rt.label,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: _roomType == rt ? FontWeight.w700 : FontWeight.w500,
                            color: _roomType == rt ? OctopusColors.primaryInk : OctopusColors.ink,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStepPreferences() {
    return Column(
      children: [
        _sectionCard(
          title: '节奏与档位',
          icon: Icons.tune_rounded,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _pillGroup<String>(
                selected: _pace,
                onSelect: (v) => setState(() => _pace = v),
                options: const [
                  (value: 'relaxed', label: '轻松', icon: null),
                  (value: 'normal', label: '标准', icon: null),
                  (value: 'packed', label: '特种兵', icon: null),
                ],
              ),
              const SizedBox(height: 14),
              _pillGroup<String>(
                selected: _budget,
                onSelect: (v) => setState(() => _budget = v),
                options: const [
                  (value: 'economy', label: '经济', icon: null),
                  (value: 'comfort', label: '舒适', icon: null),
                  (value: 'luxury', label: '高档', icon: null),
                ],
              ),
            ],
          ),
        ),
        _sectionCard(
          title: '想去什么地方',
          icon: Icons.auto_awesome_rounded,
          iconColor: OctopusColors.cardRed,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 9,
                children: _interests.map((i) {
                  final selected = _selectedInterests.contains(i['key']);
                  return GestureDetector(
                    onTap: () => setState(() {
                      if (selected) {
                        _selectedInterests.remove(i['key']!);
                      } else {
                        _selectedInterests.add(i['key']!);
                      }
                    }),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
                      decoration: BoxDecoration(
                        color: selected ? OctopusColors.primarySoft : OctopusColors.cardPlain,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: selected ? OctopusColors.primary : OctopusColors.cardLine,
                        ),
                      ),
                      child: Text(
                        i['label']!,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected ? OctopusColors.primaryInk : OctopusColors.ink,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _mustController,
                style: const TextStyle(fontSize: 15),
                decoration: _softInput('必去景点（可选）', hint: '迪士尼、外滩', icon: Icons.push_pin_rounded),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _descController,
                style: const TextStyle(fontSize: 15),
                maxLines: 2,
                decoration: _softInput('补充要求（可选）', hint: '如：迪士尼过夜', icon: Icons.edit_note_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _modeTab({
    required bool selected,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            gradient: selected
                ? const LinearGradient(colors: [OctopusColors.primary, OctopusColors.primaryDeep])
                : null,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: selected ? Colors.white : OctopusColors.sub),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : OctopusColors.sub,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tapTile({
    required IconData icon,
    required String label,
    required String value,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: OctopusColors.cardPlain,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: OctopusColors.cardLine),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: OctopusColors.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(fontSize: 10.5, color: OctopusColors.sub)),
                  const SizedBox(height: 1),
                  Text(
                    value,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: OctopusColors.ink),
                  ),
                ],
              ),
            ),
            const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: OctopusColors.sub),
          ],
        ),
      ),
    );
  }

  Widget _homeQuickChip() {
    return Consumer<TripProvider>(
      builder: (context, provider, _) {
        final home = provider.homeLocation;
        final hasHome = home != null && home.displayLabel.isNotEmpty;
        return GestureDetector(
          onTap: () async {
            final result = await Navigator.push<Location>(
              context,
              MaterialPageRoute(
                builder: (_) => LocationSearchPage(
                  forHome: true,
                  initialCity: home?.displayCity,
                ),
              ),
            );
            if (result == null || !mounted) return;
            final newHome = HomeLocation(
              id: 'home',
              name: result.name,
              address: result.address,
              latitude: result.latitude,
              longitude: result.longitude,
              city: result.city,
              district: result.district,
            );
            await provider.setHomeLocation(newHome);
            final newCity = newHome.displayCity;
            if (newCity.isNotEmpty && mounted) {
              setState(() => _originController.text = newCity);
            }
            if (!mounted) return;
            ScaffoldMessenger.of(this.context).showSnackBar(
              SnackBar(content: Text('已设置家的位置：${newHome.displayLabel}')),
            );
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: hasHome ? const Color(0xFFEAF9F2) : OctopusColors.primarySoft,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  hasHome ? Icons.home_rounded : Icons.my_location_rounded,
                  size: 13,
                  color: hasHome ? const Color(0xFF1B8F5E) : OctopusColors.primaryInk,
                ),
                const SizedBox(width: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 140),
                  child: Text(
                    hasHome ? home.displayLabel : '设置家地址',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: hasHome ? const Color(0xFF1B8F5E) : OctopusColors.primaryInk,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCorridorCitiesFields() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _originController,
          decoration: _softInput('出发城市（必填）', hint: '如：北京、上海、成都', icon: Icons.trip_origin_rounded),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _addStopController,
                onSubmitted: _addCorridorCitiesFromInput,
                decoration: _softInput(
                  '途经 / 停留城市（最多8个）',
                  hint: '如：苏州、杭州（逗号分隔）',
                  icon: Icons.add_road_rounded,
                ),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              onPressed: () => _addCorridorCitiesFromInput(_addStopController.text),
              style: ElevatedButton.styleFrom(
                backgroundColor: OctopusColors.primary,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: const Text('添加', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        if (_corridorCities.isNotEmpty) ...[
          const SizedBox(height: 10),
          const Text(
            '点击标签可切换「🌙 过夜城」与「☕ 过路城」：',
            style: TextStyle(fontSize: 11.5, color: OctopusColors.sub),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < _corridorCities.length; i++)
                InputChip(
                  label: Text(
                    '${_corridorCities[i].isWaypoint ? "☕ 过路" : "🌙 过夜"} · ${_corridorCities[i].name}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _corridorCities[i].isWaypoint ? const Color(0xFF9A5B00) : OctopusColors.primaryInk,
                    ),
                  ),
                  backgroundColor: _corridorCities[i].isWaypoint ? const Color(0xFFFFF4EA) : OctopusColors.primarySoft,
                  side: BorderSide.none,
                  onPressed: () => setState(() {
                    _corridorCities[i].isWaypoint = !_corridorCities[i].isWaypoint;
                  }),
                  onDeleted: () => setState(() => _corridorCities.removeAt(i)),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildResultView(Map<String, dynamic> result) {
    final trip = Map<String, dynamic>.from(result['trip'] as Map);
    final days = trip['days'] as List;
    final warnings = (result['warnings'] as List? ?? []).cast<String>();
    final rawStats = result['stats'] is Map
        ? Map<String, dynamic>.from(result['stats'] as Map)
        : <String, dynamic>{};
    final source = (rawStats['source'] ?? 'rule').toString();
    final legs = (rawStats['legs'] as List? ?? const []).whereType<Map>().toList();
    final suggestions = (rawStats['suggestions'] as List? ?? const []).whereType<Map>().toList();
    final rawCost = rawStats['cost'] is Map
        ? TripCost.fromJson(Map<String, dynamic>.from(rawStats['cost'] as Map))
        : null;

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // 顶部行程概览卡（章鱼紫渐变）
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [OctopusColors.primary, OctopusColors.primaryDeep],
                  ),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                      color: OctopusColors.primary.withValues(alpha: 0.25),
                      blurRadius: 14,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            trip['name'] as String,
                            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Colors.white),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            source == 'rule' ? '规则精算' : 'AI 编排+实测',
                            style: const TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${trip['startDate']} · ${days.length}天 · $_adults大${_children > 0 ? '$_children小' : ''}',
                      style: TextStyle(fontSize: 14, color: Colors.white.withValues(alpha: 0.92), fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ),

              if (legs.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: OctopusColors.cardLine),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('🛣️ 多城走廊路段概览', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: OctopusColors.ink)),
                      const SizedBox(height: 6),
                      ...legs.map((l) {
                        final km = (l['km'] as num?)?.round() ?? 0;
                        final mins = (l['minutes'] as num?)?.round() ?? 0;
                        final hrs = (mins / 60).toStringAsFixed(1);
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            '${l['from']} → ${l['to']} · 约 ${km}km / $hrs小时${l['isReturn'] == true ? '（返程）' : ''}',
                            style: const TextStyle(fontSize: 12, color: OctopusColors.sub),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ],

              if (rawCost != null && !rawCost.isEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: OctopusColors.primarySoft,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.local_gas_station_rounded, size: 16, color: OctopusColors.primaryInk),
                          const SizedBox(width: 6),
                          const Text('大交通/路费粗估', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: OctopusColors.primaryInk)),
                          const Spacer(),
                          Text('¥${rawCost.total}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: OctopusColors.primaryInk)),
                        ],
                      ),
                      if (rawCost.note != null) ...[
                        const SizedBox(height: 4),
                        Text(rawCost.note!, style: const TextStyle(fontSize: 11, color: OctopusColors.sub)),
                      ],
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 14),
              ...days.map((d) {
                final day = Map<String, dynamic>.from(d as Map);
                final locations = (day['locations'] as List).cast<Map<dynamic, dynamic>>();
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: OctopusColors.cardLine),
                    boxShadow: AppColors.cardShadow,
                  ),
                  child: Theme(
                    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      initiallyExpanded: true,
                      tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                      title: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                            decoration: BoxDecoration(
                              color: OctopusColors.primarySoft,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'Day ${day['dayNumber']}',
                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: OctopusColors.primaryInk),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${day['date']} · ${locations.length}站',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: OctopusColors.ink),
                            ),
                          ),
                          InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => _addStopInResultDay(day),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEAF9F2),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.add_rounded, size: 14, color: Color(0xFF1B8F5E)),
                                  Text(
                                    '加点',
                                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF1B8F5E)),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      children: List.generate(locations.length, (locIdx) {
                        final loc = Map<String, dynamic>.from(locations[locIdx]);
                        final isMeal = loc['mealFor'] != null || loc['type'] == 'restaurant';
                        final isHotel = loc['type'] == 'hotel';
                        final isHub = loc['type'] == 'transport' || loc['hubKind'] != null;
                        final isHome = loc['type'] == 'home';
                        final isMirror = loc['boundaryRole'] == 'dayStart' || loc['boundaryRole'] == 'tripEnd';
                        final canEditPoint = !isHub && !isHome && !isMirror;
                        final tr = loc['transport'] is Map ? Map<String, dynamic>.from(loc['transport'] as Map) : null;
                        final isIntercity = tr?['scope'] == 'intercity';
                        final stayNote = loc['stayNote']?.toString() ?? '';
                        return ListTile(
                          dense: true,
                          leading: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: isHub
                                  ? const Color(0xFFFFEFF1)
                                  : isHotel
                                      ? const Color(0xFFEAF9F2)
                                      : isMeal
                                          ? const Color(0xFFFFF4EA)
                                          : OctopusColors.primarySoft,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              isHub
                                  ? Icons.flight_rounded
                                  : isHome
                                      ? Icons.home_rounded
                                      : isHotel
                                          ? Icons.hotel_rounded
                                          : isMeal
                                              ? Icons.restaurant_rounded
                                              : Icons.place_rounded,
                              size: 17,
                              color: isHub
                                  ? OctopusColors.cardRed
                                  : isHotel
                                      ? OctopusColors.cardGreen
                                      : isMeal
                                          ? OctopusColors.cardOrange
                                          : OctopusColors.primary,
                            ),
                          ),
                          title: Text(
                            '${loc['name'] ?? ''}${stayNote.isNotEmpty ? ' · $stayNote' : ''}',
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: OctopusColors.ink),
                          ),
                          subtitle: Text(
                            '${loc['arrivalTime'] ?? ''} – ${loc['leaveTime'] ?? ''}'
                            '${isIntercity && tr?['departureTime'] != null ? ' · 跨城 ${tr?['departureTime']}→${tr?['arrivalTime']}' : ''}',
                            style: CraftTypography.tabular(fontSize: 12.5, fontWeight: FontWeight.w500, color: OctopusColors.sub),
                          ),
                          trailing: canEditPoint
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: '换地点',
                                      visualDensity: VisualDensity.compact,
                                      icon: const Icon(Icons.find_replace_rounded, size: 18, color: OctopusColors.primaryInk),
                                      onPressed: () => _replaceStopInResultDay(day, locIdx),
                                    ),
                                    IconButton(
                                      tooltip: '删除',
                                      visualDensity: VisualDensity.compact,
                                      icon: const Icon(Icons.close_rounded, size: 18, color: OctopusColors.sub),
                                      onPressed: () => _removeStopInResultDay(day, locIdx),
                                    ),
                                  ],
                                )
                              : null,
                        );
                      }),
                    ),
                  ),
                );
              }),

              if (suggestions.isNotEmpty) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: OctopusColors.cardLine),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '📌 暂未排入的备选景点（点击可加回）',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: OctopusColors.ink),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (var i = 0; i < suggestions.length; i++)
                            FilterChip(
                              selected: _restoredSuggestionIndices.contains(i),
                              selectedColor: OctopusColors.primarySoft,
                              checkmarkColor: OctopusColors.primary,
                              label: Text(
                                '${suggestions[i]['city'] != null ? '${suggestions[i]['city']}·' : ''}${suggestions[i]['name'] ?? ''}',
                                style: const TextStyle(fontSize: 12),
                              ),
                              onSelected: (sel) => setState(() {
                                if (sel) {
                                  _restoredSuggestionIndices.add(i);
                                } else {
                                  _restoredSuggestionIndices.remove(i);
                                }
                              }),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],

              if (warnings.isNotEmpty)
                SpatialAccordion(
                  initiallyExpanded: false,
                  header: Text(
                    '行程说明（${warnings.length} 条）',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, color: OctopusColors.ink),
                  ),
                  body: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: warnings
                        .map((w) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Text(w, style: const TextStyle(fontSize: 13.5, height: 1.45, color: OctopusColors.sub)),
                            ))
                        .toList(),
                  ),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: OctopusColors.cardLine)),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => setState(() => _result = null),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: OctopusColors.primaryInk,
                      side: const BorderSide(color: Color(0xFFC9C2FA), width: 1.4),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                    ),
                    child: const Text('调整参数', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    onPressed: _adopt,
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: const Text('采纳并进入行程管家', style: TextStyle(fontWeight: FontWeight.w800)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: OctopusColors.primary,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  String? _inferResultDayCity(Map<String, dynamic> day) {
    final locs = (day['locations'] as List? ?? const []);
    for (final raw in locs) {
      if (raw is Map && raw['type'] != 'home' && raw['type'] != 'transport') {
        final c = (raw['city'] ?? '').toString().trim();
        if (c.isNotEmpty) return c;
      }
    }
    final fallback = _cityController.text.trim();
    return fallback.isNotEmpty ? fallback : null;
  }

  Map<String, dynamic> _locationToResultMap(Location loc) => {
        'name': loc.name,
        'address': loc.address,
        'latitude': loc.latitude,
        'longitude': loc.longitude,
        'city': loc.city,
        'district': loc.district,
        'type': loc.type.name,
        'hubKind': loc.hubKind,
        'stayMinutes': loc.stayMinutes ?? 90,
        'transportMinutes': 20,
        'transport': {
          'type': _tripMode == TripMode.pureDrive ? 'selfDrive' : 'transit',
          'scope': 'intraCity',
          'durationMinutes': 20,
        },
        'isAutoAdded': false,
      };

  Future<void> _addStopInResultDay(Map<String, dynamic> day) async {
    final city = _inferResultDayCity(day);
    final picked = await Navigator.push<Location>(
      context,
      MaterialPageRoute(builder: (_) => LocationSearchPage(initialCity: city, title: '添加到 Day ${day['dayNumber']}')),
    );
    if (picked == null || !mounted || _result == null) return;
    final rawDays = ((_result!['trip'] as Map)['days'] as List);
    final targetIdx = rawDays.indexWhere((d) => d is Map && d['dayNumber'] == day['dayNumber']);
    if (targetIdx < 0) return;
    final targetDay = rawDays[targetIdx] as Map;
    final list = List<dynamic>.from(targetDay['locations'] as List? ?? const []);
    // 插在当晚入住酒店或返程出发枢纽/回家终点之前
    var insertAt = list.length;
    for (var i = list.length - 1; i >= 0; i--) {
      final m = list[i] is Map ? list[i] as Map : const {};
      final isTailAnchor = m['boundaryRole'] == 'nightStay' ||
          m['boundaryRole'] == 'tripEnd' ||
          m['type'] == 'home' ||
          m['type'] == 'hotel' ||
          m['type'] == 'transport';
      if (isTailAnchor) {
        insertAt = i;
      } else {
        break;
      }
    }
    list.insert(insertAt, _locationToResultMap(picked));
    setState(() {
      targetDay['locations'] = list;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已添加「${picked.name}」到 Day ${day['dayNumber']}')),
    );
  }

  Future<void> _replaceStopInResultDay(Map<String, dynamic> day, int locIdx) async {
    final city = _inferResultDayCity(day);
    final picked = await Navigator.push<Location>(
      context,
      MaterialPageRoute(builder: (_) => LocationSearchPage(initialCity: city, title: '替换此地点')),
    );
    if (picked == null || !mounted || _result == null) return;
    final rawDays = ((_result!['trip'] as Map)['days'] as List);
    final targetIdx = rawDays.indexWhere((d) => d is Map && d['dayNumber'] == day['dayNumber']);
    if (targetIdx < 0) return;
    final targetDay = rawDays[targetIdx] as Map;
    final list = List<dynamic>.from(targetDay['locations'] as List? ?? const []);
    if (locIdx < 0 || locIdx >= list.length) return;
    final oldMap = list[locIdx] is Map ? Map<String, dynamic>.from(list[locIdx] as Map) : <String, dynamic>{};
    list[locIdx] = {
      ..._locationToResultMap(picked),
      if (oldMap['boundaryRole'] != null) 'boundaryRole': oldMap['boundaryRole'],
      if (oldMap['arrivalTime'] != null) 'arrivalTime': oldMap['arrivalTime'],
      if (oldMap['leaveTime'] != null) 'leaveTime': oldMap['leaveTime'],
    };
    setState(() {
      targetDay['locations'] = list;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已替换为「${picked.name}」')),
    );
  }

  void _removeStopInResultDay(Map<String, dynamic> day, int locIdx) {
    if (_result == null) return;
    final rawDays = ((_result!['trip'] as Map)['days'] as List);
    final targetIdx = rawDays.indexWhere((d) => d is Map && d['dayNumber'] == day['dayNumber']);
    if (targetIdx < 0) return;
    final targetDay = rawDays[targetIdx] as Map;
    final list = List<dynamic>.from(targetDay['locations'] as List? ?? const []);
    if (locIdx < 0 || locIdx >= list.length) return;
    final removed = list.removeAt(locIdx);
    final removedName = removed is Map ? (removed['name'] ?? '').toString() : '';
    setState(() {
      targetDay['locations'] = list;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已移除「$removedName」'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            if (!mounted) return;
            setState(() {
              list.insert(locIdx.clamp(0, list.length), removed);
              targetDay['locations'] = list;
            });
          },
        ),
      ),
    );
  }

  Widget _stepper(String label, int value, ValueChanged<int> onChanged, {int min = 0, int max = 9}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: OctopusColors.cardPlain,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: OctopusColors.cardLine),
      ),
      child: Column(
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: OctopusColors.sub)),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _stepBtn(Icons.remove_rounded, value > min, () => onChanged(value - 1)),
              Text(
                '$value',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: OctopusColors.ink),
              ),
              _stepBtn(Icons.add_rounded, value < max, () => onChanged(value + 1)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stepBtn(IconData icon, bool enabled, VoidCallback onTap) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: enabled ? OctopusColors.primarySoft : const Color(0xFFECEEF5),
          shape: BoxShape.circle,
        ),
        child: Icon(
          icon,
          size: 15,
          color: enabled ? OctopusColors.primaryInk : OctopusColors.dim,
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _startDate,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 730)),
    );
    if (picked != null) setState(() => _startDate = picked);
  }

  Future<void> _pickDays() async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Wrap(
            children: List.generate(12, (i) => i + 1).map((n) {
              return InkWell(
                onTap: () => Navigator.pop(ctx, n),
                child: Container(
                  width: MediaQuery.of(ctx).size.width / 4,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  alignment: Alignment.center,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: n == _days ? OctopusColors.primarySoft : Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$n天',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: n == _days ? FontWeight.w800 : FontWeight.w500,
                        color: n == _days ? OctopusColors.primaryInk : OctopusColors.ink,
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ),
    );
    if (picked != null) setState(() => _days = picked);
  }
}
