import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/trip_cost.dart';
import '../models/trip_models.dart';
import '../providers/trip_provider.dart';
import '../services/api_client.dart';
import '../theme/app_colors.dart';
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
    _cityController.dispose();
    _originController.dispose();
    _addStopController.dispose();
    _mustController.dispose();
    _descController.dispose();
    super.dispose();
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
        _error = null;
        _result = null;
        _restoredSuggestionIndices.clear();
      });
      try {
        final result = await ApiClient.generatePlan(
          city: city,
          days: _days,
          startDate: DateFormat('yyyy-MM-dd').format(_startDate),
          pace: _pace,
          interests: _selectedInterests.toList(),
          tripMode: _tripMode.name,
          intercityVehicle: _intercityVehicle,
          description: _descController.text.trim(),
          fromCity: provider.homeLocation?.city,
          adults: _adults,
          children: _children,
          rooms: _rooms,
          roomType: _roomType?.name,
          budget: _budget,
          mustVisit: mustList,
        );
        setState(() => _result = result);
      } on ApiException catch (e) {
        setState(() => _error = e.message);
      } catch (_) {
        setState(() => _error = '生成失败，请稍后再试');
      } finally {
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
        : (provider.homeLocation?.city ?? '').trim();
    if (origin.isEmpty) {
      setState(() => _error = '多城走廊模式请填写出发城市（或先设置家的位置）');
      return;
    }

    setState(() {
      _generating = true;
      _error = null;
      _result = null;
      _restoredSuggestionIndices.clear();
    });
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
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = '多城走廊生成失败，请稍后再试');
    } finally {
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
      appBar: AppBar(
        title: const Text('AI 帮我规划'),
        backgroundColor: AppColors.primarySoft,
        actions: [
          if (_result == null && !_generating)
            TextButton.icon(
              onPressed: _openImportNotesSheet,
              icon: const Icon(Icons.content_paste_go_rounded, size: 17, color: AppColors.primary),
              label: const Text('导入攻略', style: TextStyle(fontSize: 13, color: AppColors.primary)),
            ),
        ],
      ),
      body: _generating
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(color: AppColors.primary),
                  const SizedBox(height: 16),
                  Text(
                    _isCorridorMode ? '正在串联多城走廊、排布住宿与途经点…' : '正在搜索真实景点并规划行程…',
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                  const SizedBox(height: 4),
                  const Text('地点、路网与节假日营业规则均来自真实数据', style: TextStyle(fontSize: 12, color: Colors.grey)),
                ],
              ),
            )
          : _result != null
              ? _buildResultView(_result!)
              : _buildFormView(),
    );
  }

  Widget _buildFormView() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // 顶部理念 + 粘贴攻略快捷卡
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.primarySoft,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              const Icon(Icons.auto_awesome, color: AppColors.primary, size: 20),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  '像跟团一样省心：支持单城深度游与多城自驾/高铁走廊，或直接粘贴小红书攻略一键转成可执行日程。',
                  style: TextStyle(fontSize: 12, color: AppColors.primaryInk, height: 1.45),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: _openImportNotesSheet,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.primary,
                  side: const BorderSide(color: AppColors.primary),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: Size.zero,
                ),
                child: const Text('粘贴攻略', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
        if (_importedExperienceNotes.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF8E1),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFFE082)),
            ),
            child: Row(
              children: [
                const Icon(Icons.tips_and_updates_outlined, size: 16, color: Color(0xFFB26A00)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '已携带 ${_importedExperienceNotes.length} 条攻略避坑经验，生成后将自动挂载到行程中',
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF7A4F01)),
                  ),
                ),
                GestureDetector(
                  onTap: () => setState(() => _importedExperienceNotes = []),
                  child: const Icon(Icons.close, size: 16, color: Color(0xFF7A4F01)),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),

        // 单城 vs 多城走廊切换
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(
              value: false,
              label: Text('单城深度游'),
              icon: Icon(Icons.location_city_rounded),
            ),
            ButtonSegment(
              value: true,
              label: Text('多城走廊 / 环线'),
              icon: Icon(Icons.alt_route_rounded),
            ),
          ],
          selected: {_isCorridorMode},
          onSelectionChanged: (s) {
            final multi = s.first;
            setState(() {
              _isCorridorMode = multi;
              if (multi && _days < 5) _days = 5;
              if (multi && _tripMode == TripMode.pureTransit) {
                _tripMode = TripMode.pureDrive;
              }
            });
          },
        ),
        const SizedBox(height: 16),

        if (!_isCorridorMode) ...[
          TextField(
            controller: _cityController,
            decoration: const InputDecoration(
              labelText: '目的地城市',
              hintText: '如：杭州、成都、大理',
              prefixIcon: Icon(Icons.location_city_outlined),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          _buildDepartureRow(),
        ] else ...[
          _buildCorridorCitiesSection(),
        ],

        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _pickDate,
                icon: const Icon(Icons.calendar_today, size: 16),
                label: Text('开始 ${DateFormat('M月d日').format(_startDate)}'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _pickDays,
                icon: const Icon(Icons.date_range, size: 16),
                label: Text('$_days 天'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        const Text('游玩节奏', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'relaxed', label: Text('轻松'), icon: Icon(Icons.self_improvement)),
            ButtonSegment(value: 'normal', label: Text('标准'), icon: Icon(Icons.balance)),
            ButtonSegment(value: 'packed', label: Text('特种兵'), icon: Icon(Icons.local_fire_department)),
          ],
          selected: {_pace},
          onSelectionChanged: (s) => setState(() => _pace = s.first),
        ),
        const SizedBox(height: 20),
        const Text('行程类型', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        SegmentedButton<TripMode>(
          segments: const [
            ButtonSegment(value: TripMode.pureDrive, label: Text('纯自驾'), icon: Icon(Icons.directions_car)),
            ButtonSegment(value: TripMode.pureTransit, label: Text('公共交通'), icon: Icon(Icons.directions_transit)),
            ButtonSegment(value: TripMode.transitPlusRental, label: Text('落地租车'), icon: Icon(Icons.flight_land)),
          ],
          selected: {_tripMode},
          onSelectionChanged: (s) => setState(() => _tripMode = s.first),
        ),
        if (_isCorridorMode && (_tripMode == TripMode.pureDrive || _tripMode == TripMode.transitPlusRental)) ...[
          const SizedBox(height: 8),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _ev,
            activeColor: AppColors.primary,
            title: const Text('新能源电车补能规划', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            subtitle: const Text('长途路段每 250km 自动搜寻充电站并预留 40 分钟补能，按电耗估算路费', style: TextStyle(fontSize: 11.5)),
            onChanged: (v) => setState(() => _ev = v),
          ),
        ],
        if (_tripMode != TripMode.pureDrive) ...[
          const SizedBox(height: 14),
          const Text('跨城交通（你选工具，AI 只建议班次）', style: TextStyle(fontSize: 13, color: AppColors.textSub)),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'flight', label: Text('✈️ 飞机')),
              ButtonSegment(value: 'highSpeedTrain', label: Text('🚄 高铁')),
              ButtonSegment(value: 'bus', label: Text('🚌 大巴')),
              ButtonSegment(value: 'ship', label: Text('⛴️ 轮船')),
            ],
            selected: {_intercityVehicle},
            onSelectionChanged: (s) => setState(() => _intercityVehicle = s.first),
            showSelectedIcon: false,
          ),
        ],
        const SizedBox(height: 20),
        const Text('兴趣偏好', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _interests.map((i) {
            final selected = _selectedInterests.contains(i['key']);
            return FilterChip(
              label: Text(i['label']!),
              selected: selected,
              onSelected: (v) => setState(() {
                if (v) {
                  _selectedInterests.add(i['key']!);
                } else {
                  _selectedInterests.remove(i['key']!);
                }
              }),
              selectedColor: AppColors.primarySoft,
              checkmarkColor: AppColors.primary,
            );
          }).toList(),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _mustController,
          decoration: const InputDecoration(
            labelText: '必去景点（可选，逗号分隔，收紧时永不裁剪）',
            hintText: '如：西湖, 灵隐寺, 刘公岛',
            prefixIcon: Icon(Icons.push_pin_outlined),
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _descController,
          maxLines: 3,
          maxLength: 120,
          decoration: const InputDecoration(
            labelText: '简短描述（AI 会据此调整行程）',
            hintText: '如：带爸妈和娃，想吃本地海鲜，节奏慢些\n首次去，想住看海连住酒店',
            prefixIcon: Icon(Icons.edit_note),
            border: OutlineInputBorder(),
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 20),
        const Text('出行人数与住宿', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: _stepper('大人', _adults, (v) => setState(() => _adults = v), min: 1)),
            const SizedBox(width: 10),
            Expanded(child: _stepper('小孩', _children, (v) => setState(() => _children = v), min: 0)),
            const SizedBox(width: 10),
            Expanded(child: _stepper('房间', _rooms, (v) => setState(() => _rooms = v), min: 1)),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          children: [
            for (final rt in RoomType.values)
              ChoiceChip(
                label: Text(rt.label),
                selected: _roomType == rt,
                onSelected: (_) => setState(() => _roomType = _roomType == rt ? null : rt),
                selectedColor: AppColors.mintCircle,
              ),
          ],
        ),
        const SizedBox(height: 12),
        const Text('酒店预算', style: TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'economy', label: Text('经济 · <¥200')),
            ButtonSegment(value: 'comfort', label: Text('舒适 · ¥200-500')),
            ButtonSegment(value: 'luxury', label: Text('高档 · >¥500')),
          ],
          selected: {_budget},
          onSelectionChanged: (s) => setState(() => _budget = s.first),
        ),
        if (_error != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF0F0),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFFFC1C1)),
            ),
            child: Text(_error!, style: const TextStyle(color: Color(0xFFCC3333), fontSize: 13)),
          ),
        ],
        const SizedBox(height: 24),
        ElevatedButton.icon(
          onPressed: _generate,
          icon: const Icon(Icons.auto_awesome),
          label: Text(_isCorridorMode ? '一键生成多城走廊行程' : '一键生成行程'),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ],
    );
  }

  Widget _buildCorridorCitiesSection() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _originController,
            decoration: const InputDecoration(
              labelText: '出发城市（必填）',
              hintText: '如：北京、上海、成都',
              prefixIcon: Icon(Icons.trip_origin_rounded, size: 18),
              isDense: true,
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _addStopController,
                  onSubmitted: _addCorridorCitiesFromInput,
                  decoration: const InputDecoration(
                    labelText: '途经 / 停留城市（最多8个，不填则由AI推荐）',
                    hintText: '如：天津、潍坊、威海（支持逗号一次加多个）',
                    prefixIcon: Icon(Icons.add_road_rounded, size: 18),
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: () => _addCorridorCitiesFromInput(_addStopController.text),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                ),
                child: const Text('添加'),
              ),
            ],
          ),
          if (_corridorCities.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text(
              '点击城市标签可切换「🌙 过夜城」与「☕ 过路城（路过玩2-3h不住宿）」；系统将自动按地理最优排序：',
              style: TextStyle(fontSize: 11.5, color: AppColors.textSub),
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
                        color: _corridorCities[i].isWaypoint
                            ? const Color(0xFF9A5B00)
                            : AppColors.primaryInk,
                      ),
                    ),
                    backgroundColor: _corridorCities[i].isWaypoint
                        ? const Color(0xFFFFF3E0)
                        : AppColors.primarySoft,
                    onPressed: () => setState(() {
                      _corridorCities[i].isWaypoint = !_corridorCities[i].isWaypoint;
                    }),
                    onDeleted: () => setState(() => _corridorCities.removeAt(i)),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 6),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _roundTrip,
            activeColor: AppColors.primary,
            title: const Text('环线返程（最后一天回到出发地）', style: TextStyle(fontSize: 13)),
            subtitle: const Text('开启后自动优化环线顺序，并在返程日预留回程车程', style: TextStyle(fontSize: 11.5)),
            onChanged: (v) => setState(() => _roundTrip = v),
          ),
        ],
      ),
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
              Row(
                children: [
                  Expanded(
                    child: Text(
                      trip['name'] as String,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppColors.primarySoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      source == 'rule' ? '规则精算' : 'AI 编排+实测',
                      style: const TextStyle(fontSize: 11, color: AppColors.primaryInk, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${trip['startDate']} 至 ${trip['endDate']} · ${days.length}天',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 8),
              const Text(
                '这是 AI 生成的建议行程，采纳后每个地点都可以修改、替换、预订票务并一键重算时间。',
                style: TextStyle(fontSize: 12, color: Colors.blueGrey),
              ),

              // 多城走廊段里程概览
              if (legs.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.cardLine),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('🛣️ 多城走廊路段概览', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 6),
                      ...legs.map((l) {
                        final km = (l['km'] as num?)?.round() ?? 0;
                        final mins = (l['minutes'] as num?)?.round() ?? 0;
                        final hrs = (mins / 60).toStringAsFixed(1);
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            '${l['from']} → ${l['to']} · 约 ${km}km / $hrs小时${l['isReturn'] == true ? '（返程）' : ''}',
                            style: const TextStyle(fontSize: 12, color: AppColors.textSub),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ],

              // 走廊油电过路费粗估小卡
              if (rawCost != null && !rawCost.isEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.local_gas_station_outlined, size: 16, color: AppColors.primaryInk),
                          const SizedBox(width: 6),
                          const Text('大交通/路费粗估', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppColors.primaryInk)),
                          const Spacer(),
                          Text('¥${rawCost.total}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppColors.primaryInk)),
                        ],
                      ),
                      if (rawCost.note != null) ...[
                        const SizedBox(height: 4),
                        Text(rawCost.note!, style: const TextStyle(fontSize: 11, color: AppColors.textSub)),
                      ],
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 12),
              ...days.map((d) {
                final day = Map<String, dynamic>.from(d as Map);
                final locations = (day['locations'] as List).cast<Map<dynamic, dynamic>>();
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 8, offset: const Offset(0, 2))],
                  ),
                  child: Theme(
                    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      initiallyExpanded: day['dayNumber'] == 1,
                      title: Text(
                        '第${day['dayNumber']}天 · ${day['date']}',
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                      ),
                      children: locations.map((l) {
                        final loc = Map<String, dynamic>.from(l);
                        final isMeal = loc['mealFor'] != null;
                        final isHotel = loc['type'] == 'hotel';
                        final stayNote = loc['stayNote']?.toString() ?? '';
                        final transport = loc['transportMinutes'] != null
                            ? '🚗 ${loc['transportMinutes']}分钟到达'
                            : '';
                        return ListTile(
                          dense: true,
                          leading: Icon(
                            isHotel
                                ? Icons.hotel_rounded
                                : (isMeal || loc['type'] == 'restaurant'
                                    ? Icons.restaurant
                                    : Icons.place),
                            size: 18,
                            color: isHotel
                                ? AppColors.cardGreen
                                : (isMeal ? AppColors.cardOrange : AppColors.primary),
                          ),
                          title: Text(
                            '${loc['name'] ?? ''}${stayNote.isNotEmpty ? ' ($stayNote)' : ''}',
                            style: const TextStyle(fontSize: 13),
                          ),
                          subtitle: Text(
                            '${loc['arrivalTime'] ?? ''} → ${loc['leaveTime'] ?? ''}'
                            '${loc['city'] != null && (loc['city'] as String).isNotEmpty ? ' · ${loc['city']}' : ''}'
                            '${loc['rating'] != null && (loc['rating'] as num) > 0 ? ' · 评分${loc['rating']}' : ''}'
                            '${transport.isNotEmpty ? ' · $transport' : ''}',
                            style: const TextStyle(fontSize: 11),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                );
              }),

              // 被收紧裁剪的候选景点：支持一键勾选加回（默认可撤销铁律）
              if (suggestions.isNotEmpty) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.cardLine),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '📌 因赶路或时长收紧暂未排入的景点（点击可加回）',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (var i = 0; i < suggestions.length; i++)
                            FilterChip(
                              selected: _restoredSuggestionIndices.contains(i),
                              selectedColor: AppColors.primarySoft,
                              checkmarkColor: AppColors.primary,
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
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF8E1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFFE082)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('⚠️ AI 规划说明', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 4),
                      ...warnings.map((w) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text(w, style: const TextStyle(fontSize: 12, height: 1.4)),
                          )),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => setState(() => _result = null),
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                    child: const Text('调整参数'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    onPressed: _adopt,
                    icon: const Icon(Icons.check, size: 18),
                    label: const Text('采纳并进入行程管家'),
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
          ),
        ),
      ],
    );
  }

  Widget _stepper(String label, int value, ValueChanged<int> onChanged, {int min = 0, int max = 9}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.cardLine),
      ),
      child: Row(
        children: [
          Expanded(child: Text('$label $value', style: const TextStyle(fontSize: 13, color: AppColors.textPrimary))),
          _stepBtn(Icons.remove_circle_outline, value > min, () => onChanged(value - 1)),
          _stepBtn(Icons.add_circle_outline, value < max, () => onChanged(value + 1)),
        ],
      ),
    );
  }

  Widget _stepBtn(IconData icon, bool enabled, VoidCallback onTap) {
    return IconButton(
      onPressed: enabled ? onTap : null,
      icon: Icon(icon, size: 20),
      color: AppColors.primaryDark,
      disabledColor: Colors.grey[300],
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      splashRadius: 16,
    );
  }

  Widget _buildDepartureRow() {
    return Consumer<TripProvider>(
      builder: (context, provider, _) {
        final home = provider.homeLocation;
        return InkWell(
          onTap: () async {
            final result = await Navigator.push<Location>(
              context,
              MaterialPageRoute(builder: (_) => const LocationSearchPage()),
            );
            if (result == null || !mounted) return;
            await provider.setHomeLocation(HomeLocation(
              id: 'home',
              name: result.name,
              address: result.address,
              latitude: result.latitude,
              longitude: result.longitude,
              city: result.city,
              district: result.district,
            ));
            if ((result.city?.isNotEmpty ?? false) && _originController.text.isEmpty) {
              _originController.text = result.city!;
            }
          },
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.cardLine),
            ),
            child: Row(
              children: [
                const Icon(Icons.home_outlined, size: 18, color: AppColors.primary),
                const SizedBox(width: 8),
                const Text('出发地', style: TextStyle(fontSize: 13, color: AppColors.textSub)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    home != null ? (home.city != null && home.city!.isNotEmpty ? home.city! : home.name) : '未设置，点击选择家的位置',
                    style: TextStyle(
                      fontSize: 13,
                      color: home != null ? AppColors.textPrimary : const Color(0xFFE58E26),
                      fontWeight: home != null ? FontWeight.w500 : FontWeight.normal,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Icon(
                  home != null ? Icons.check_circle : Icons.chevron_right,
                  size: 16,
                  color: home != null ? AppColors.cardGreen : Colors.grey,
                ),
              ],
            ),
          ),
        );
      },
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
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: List.generate(12, (i) => i + 1).map((n) {
            return InkWell(
              onTap: () => Navigator.pop(ctx, n),
              child: Container(
                width: MediaQuery.of(ctx).size.width / 4,
                padding: const EdgeInsets.symmetric(vertical: 18),
                alignment: Alignment.center,
                child: Text(
                  '$n天',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: n == _days ? FontWeight.bold : FontWeight.normal,
                    color: n == _days ? AppColors.primary : null,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
    if (picked != null) setState(() => _days = picked);
  }
}
