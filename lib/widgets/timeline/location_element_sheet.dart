import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_craft/craft_sfx.dart';
import '../../design_craft/craft_tokens.dart';
import '../../models/trip_models.dart';
import '../../theme/octopus_theme.dart';
import '../../theme/preview_theme.dart';
import '../../utils/cost_aggregator.dart';
import '../../utils/itinerary_checker.dart';

/// 点元素弹窗：按「点」的真实类型定制极简工作台，拒绝一刀切塞满无关字段
///
/// 4 种独立形态：
/// 1. 边界起止点（家 / 次晨酒店镜像 / 返程家）：出发或抵达时刻 + 高德导航
/// 2. 交通枢纽点（机场 / 火车站 / 港口 / 租车点）：候乘时长调节 + 跳转关联班次线 + 导航/相册（零票务/取票码/美团/携程）
/// 3. 吃 / 购点（餐厅 / 商圈）：美团点评 + 记消费 + 导航 + 简短备注 + 相册（零票务/取票码）
/// 4. 玩 / 住点（景点 / 酒店）：渐进式票务/订房（选「已订」才展开取票码输入）+ 客观提示 + 备注 + 导航/相册
class LocationElementSheet extends StatefulWidget {
  final Location location;
  final VoidCallback onSaveChanged;
  final VoidCallback onNav;
  final VoidCallback onCtrip;
  final VoidCallback onMeituan;
  final VoidCallback? onOpenCompare;
  final VoidCallback onEditStay;
  final VoidCallback onMoveDay;
  final VoidCallback onRemove;
  final VoidCallback onManualCost;
  final VoidCallback? onSwitchHotel;
  final VoidCallback onOpenDayGuide;
  final VoidCallback onOpenPhotos;
  final VoidCallback? onReplace;
  final VoidCallback? onRename;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onEditHome;
  final String? linkedTransportLabel;
  final VoidCallback? onEditLinkedTransport;
  final VoidCallback? onClearActualTiming;

  const LocationElementSheet({
    super.key,
    required this.location,
    required this.onSaveChanged,
    required this.onNav,
    required this.onCtrip,
    required this.onMeituan,
    this.onOpenCompare,
    required this.onEditStay,
    required this.onMoveDay,
    required this.onRemove,
    required this.onManualCost,
    this.onSwitchHotel,
    required this.onOpenDayGuide,
    required this.onOpenPhotos,
    this.onReplace,
    this.onRename,
    this.onMoveUp,
    this.onMoveDown,
    this.onEditHome,
    this.linkedTransportLabel,
    this.onEditLinkedTransport,
    this.onClearActualTiming,
  });

  @override
  State<LocationElementSheet> createState() => _LocationElementSheetState();
}

class _LocationElementSheetState extends State<LocationElementSheet> {
  static const List<int> _hubBufferOptions = [30, 45, 60, 90, 120];

  late final TextEditingController _voucherCtrl;
  late final TextEditingController _noteCtrl;

  Location get _loc => widget.location;

  @override
  void initState() {
    super.initState();
    _voucherCtrl = TextEditingController(text: _loc.voucherCode ?? '');
    _noteCtrl = TextEditingController(text: _loc.experienceNote ?? '');
  }

  @override
  void dispose() {
    _voucherCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _setBookingStatus(String status) {
    CraftSfx.play(CraftSoundCue.toggle);
    setState(() => _loc.bookingStatus = status);
    widget.onSaveChanged();
  }

  void _setHubBuffer(int minutes) {
    CraftSfx.play(CraftSoundCue.toggle);
    setState(() {
      _loc.stayMinutes = minutes;
      final leaveMin = parseClockMinutes(_loc.leaveTime);
      if (leaveMin != null && leaveMin >= minutes) {
        final hh = ((leaveMin - minutes) ~/ 60) % 24;
        final mm = (leaveMin - minutes) % 60;
        _loc.arrivalTime = '${hh.toString().padLeft(2, '0')}:${mm.toString().padLeft(2, '0')}';
      }
    });
    widget.onSaveChanged();
  }

  void _saveVoucher() {
    final v = _voucherCtrl.text.trim();
    _loc.voucherCode = v.isEmpty ? null : v;
    if (v.isNotEmpty && (_loc.bookingStatus == null || _loc.bookingStatus == 'pending')) {
      _loc.bookingStatus = 'booked';
    }
    widget.onSaveChanged();
    CraftSfx.play(CraftSoundCue.success);
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已保存凭证号')),
    );
  }

  void _saveNote({String msg = '已保存备注'}) {
    final v = _noteCtrl.text.trim();
    _loc.experienceNote = v.isEmpty ? null : v;
    widget.onSaveChanged();
    CraftSfx.play(CraftSoundCue.success);
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  List<({String tag, String text})> _objectiveTips() {
    final list = <({String tag, String text})>[];
    if (_loc.openTime != null && _loc.closeTime != null) {
      list.add((tag: '营业', text: '${_loc.openTime}–${_loc.closeTime}'));
    }
    if (_loc.lastEntryTime != null && _loc.lastEntryTime!.isNotEmpty) {
      list.add((tag: '停入', text: '${_loc.lastEntryTime} 停止入园/检票'));
    }
    if (_loc.closedOnDate == true) {
      list.add((tag: '闭馆', text: _loc.openHoursRaw ?? '当日闭馆'));
    } else if (_loc.holidayStatus == HolidayStatus.holidayExcludedClose) {
      list.add((tag: '节假日', text: '逢${_loc.holidayName ?? '法定节假日'}，请以官方公告为准'));
    }
    if (RegExp(r'博物|故宫|纪念馆|科技馆|美术馆').hasMatch(_loc.name)) {
      list.add((tag: '预约', text: '建议提前实名分时预约，携带身份证'));
    }
    return list;
  }

  String get _categoryLabel {
    if (_loc.isBoundaryMirror || _loc.type == LocationType.home) {
      return _loc.isTripEndAnchor ? '返程终点' : '出发起点';
    }
    switch (_loc.type) {
      case LocationType.transport:
        if (_loc.hubKind == 'airport' || _loc.name.contains('机场')) return '机场枢纽';
        if (_loc.hubKind == 'station' || _loc.name.contains('站')) return '车站枢纽';
        if (_loc.hubKind == 'rental') return '取还车点';
        if (_loc.hubKind == 'port' || _loc.name.contains('港')) return '港口码头';
        return '交通枢纽';
      case LocationType.hotel:
        return '住宿';
      case LocationType.restaurant:
        return '美食';
      case LocationType.shopping:
        return '逛购';
      case LocationType.attraction:
        return '景点';
      case LocationType.home:
        return '出发起点';
      case LocationType.other:
        return '地点';
    }
  }

  Color get _categoryColor {
    if (_loc.isBoundaryMirror || _loc.type == LocationType.home) return PreviewColors.green2;
    switch (_loc.type) {
      case LocationType.transport:
        return const Color(0xFFE55D6A);
      case LocationType.hotel:
        return const Color(0xFF1EB980);
      case LocationType.restaurant:
        return const Color(0xFFF28B30);
      case LocationType.shopping:
        return const Color(0xFFEC4899);
      case LocationType.attraction:
        return OctopusColors.primary;
      case LocationType.home:
        return PreviewColors.green2;
      case LocationType.other:
        return CraftPalette.inkSub;
    }
  }

  String get _headerMeta {
    final loc = _loc;
    final parts = <String>[];
    if (loc.city != null && loc.city!.trim().isNotEmpty) {
      parts.add(loc.city!.trim());
    }
    if (loc.type == LocationType.hotel && !loc.isBoundaryMirror) {
      parts.add(loc.stayNote?.isNotEmpty == true ? '当晚入住 · ${loc.stayNote}' : '当晚入住');
    } else if (loc.type == LocationType.restaurant || loc.type == LocationType.shopping) {
      if (loc.openTime != null && loc.closeTime != null) {
        parts.add('${loc.openTime}–${loc.closeTime}');
      }
      final costStr = loc.cost?.trim();
      if (costStr != null && costStr.isNotEmpty) {
        parts.add(costStr.startsWith('¥') ? '人均 $costStr' : '人均 ¥$costStr');
      }
      if (loc.stayMinutes != null && loc.stayMinutes! > 0) {
        parts.add('停留 ${formatDurationMinutes(loc.stayMinutes!)}');
      }
    } else if (loc.address.trim().isNotEmpty) {
      parts.add(loc.address.trim());
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final loc = _loc;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 10, 18, MediaQuery.of(context).viewInsets.bottom + 14),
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
              _buildHeader(),
              const SizedBox(height: 14),
              if (loc.isBoundaryMirror || loc.type == LocationType.home)
                _buildBoundaryBody()
              else if (loc.type == LocationType.transport)
                _buildTransportHubBody()
              else if (loc.type == LocationType.restaurant || loc.type == LocationType.shopping)
                _buildFoodOrShopBody()
              else
                _buildAttractionOrHotelBody(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final meta = _headerMeta;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: _categoryColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      _categoryLabel,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: _categoryColor,
                      ),
                    ),
                  ),
                  if (_loc.fixed && !_loc.isBoundaryMirror) ...[
                    const SizedBox(width: 6),
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () {
                        setState(() => _loc.fixed = false);
                        widget.onSaveChanged();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEAF9F2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          '📌 必去 · 点此解锁',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF1B8F5E)),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      _loc.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: CraftPalette.ink,
                        height: 1.25,
                      ),
                    ),
                  ),
                  if (widget.onRename != null && !_loc.isBoundaryMirror)
                    IconButton(
                      tooltip: '修改名称',
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.only(left: 4),
                      constraints: const BoxConstraints(),
                      icon: const Icon(Icons.edit_rounded, size: 17, color: CraftPalette.inkSub),
                      onPressed: () {
                        Navigator.pop(context);
                        widget.onRename!();
                      },
                    ),
                ],
              ),
              if (meta.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  meta,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, color: CraftPalette.inkSub, height: 1.3),
                ),
              ],
              if (_loc.hasActualTiming && widget.onClearActualTiming != null) ...[
                const SizedBox(height: 6),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () {
                    CraftSfx.play(CraftSoundCue.toggle);
                    widget.onClearActualTiming!();
                    setState(() {});
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEAF9F2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '已记真实 ${_loc.actualArrivalTime ?? _loc.actualLeaveTime ?? ''} · 重置',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF1B8F5E),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        IconButton(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close_rounded, color: CraftPalette.inkSub),
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }

  // ---------------- ① 边界起止点 ----------------
  Widget _buildBoundaryBody() {
    final timeStr = _loc.isTripEndAnchor
        ? (_loc.arrivalTime ?? _loc.leaveTime ?? '--:--')
        : (_loc.leaveTime ?? _loc.arrivalTime ?? '--:--');
    final verb = _loc.isTripEndAnchor ? '抵达' : '出发';
    final photoCount = _loc.photoIds.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: CraftPalette.hairline),
          ),
          child: Row(
            children: [
              const Icon(Icons.schedule_rounded, size: 18, color: PreviewColors.green2),
              const SizedBox(width: 8),
              Text(
                '预计 $timeStr $verb',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: CraftPalette.ink),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_loc.type == LocationType.home && widget.onEditHome != null) ...[
          ElevatedButton.icon(
            onPressed: () {
              Navigator.pop(context);
              widget.onEditHome!();
            },
            icon: const Icon(Icons.home_rounded, size: 18),
            label: const Text('设置 / 修改家的地址', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
            style: ElevatedButton.styleFrom(
              backgroundColor: OctopusColors.primary,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 10),
        ],
        Row(
          children: [
            Expanded(child: _primaryNavButton()),
            if (photoCount > 0) ...[
              const SizedBox(width: 10),
              Expanded(child: _secondaryPhotoButton(photoCount)),
            ],
          ],
        ),
      ],
    );
  }

  // ---------------- ② 交通枢纽（无票务/无取票码/无美团携程） ----------------
  Widget _buildTransportHubBody() {
    final arr = _loc.arrivalTime ?? '--:--';
    final dep = _loc.leaveTime ?? '--:--';
    final stayMin = _loc.stayMinutes ?? 60;
    final photoCount = _loc.photoIds.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: CraftPalette.hairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '$arr 到场  →  $dep 出发',
                    style: CraftTypography.tabular(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: CraftPalette.ink,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '预留候乘 ${formatDurationMinutes(stayMin)}',
                style: const TextStyle(fontSize: 13.5, color: CraftPalette.inkSub),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final m in _hubBufferOptions) ...[
                      ChoiceChip(
                        label: Text(
                          formatDurationMinutes(m),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: stayMin == m ? FontWeight.w700 : FontWeight.w500,
                            color: stayMin == m ? OctopusColors.primaryInk : CraftPalette.ink,
                          ),
                        ),
                        selected: stayMin == m,
                        selectedColor: OctopusColors.primarySoft,
                        backgroundColor: CraftPalette.canvas,
                        side: BorderSide(color: stayMin == m ? OctopusColors.primary : CraftPalette.hairline),
                        onSelected: (_) => _setHubBuffer(m),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        if (widget.onEditLinkedTransport != null) ...[
          const SizedBox(height: 10),
          InkWell(
            onTap: () {
              Navigator.pop(context);
              widget.onEditLinkedTransport!();
            },
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              decoration: BoxDecoration(
                color: OctopusColors.primarySoft,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: OctopusColors.primary.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.connecting_airports_rounded, size: 20, color: OctopusColors.primaryInk),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.linkedTransportLabel ?? '修改关联航班 / 车次',
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: OctopusColors.primaryInk,
                      ),
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, size: 20, color: OctopusColors.primaryInk),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(child: _primaryNavButton()),
            const SizedBox(width: 10),
            Expanded(child: _secondaryPhotoButton(photoCount)),
          ],
        ),
        if (!_loc.isAutoAdded) ...[
          const SizedBox(height: 10),
          const Divider(height: 1, color: CraftPalette.hairline),
          Center(
            child: _footerAction(Icons.delete_outline_rounded, '移除此枢纽', CraftPalette.danger, () {
              Navigator.pop(context);
              widget.onRemove();
            }),
          ),
        ],
      ],
    );
  }

  // ---------------- ③ 吃 / 购（无票务/无取票码） ----------------
  Widget _buildFoodOrShopBody() {
    final loc = _loc;
    final photoCount = loc.photoIds.length;
    final isFood = loc.type == LocationType.restaurant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 3 个清晰快捷操作
        Row(
          children: [
            Expanded(
              child: _quickActionTile(
                icon: Icons.map_rounded,
                label: '高德导航',
                color: const Color(0xFF1B8F5E),
                onTap: () {
                  Navigator.pop(context);
                  widget.onNav();
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _quickActionTile(
                icon: Icons.storefront_rounded,
                label: '美团 / 点评',
                color: const Color(0xFFD97706),
                onTap: () {
                  Navigator.pop(context);
                  widget.onMeituan();
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _quickActionTile(
                icon: Icons.receipt_long_outlined,
                label: loc.manualCost != null ? '¥${CostAggregator.fmtAmount(loc.manualCost!)}' : '记消费',
                color: OctopusColors.primaryInk,
                onTap: () {
                  Navigator.pop(context);
                  widget.onManualCost();
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _noteCtrl,
          maxLines: 2,
          style: const TextStyle(fontSize: 14.5),
          decoration: InputDecoration(
            hintText: isFood ? '记下招牌菜、排号提醒…' : '记下必买清单、逛街备注…',
            filled: true,
            fillColor: Colors.white,
            contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: ElevatedButton(
                onPressed: () => _saveNote(msg: '已保存备注'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: OctopusColors.primary,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('保存备注', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: _secondaryPhotoButton(photoCount)),
          ],
        ),
        const SizedBox(height: 12),
        const Divider(height: 1, color: CraftPalette.hairline),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.spaceEvenly,
          spacing: 4,
          runSpacing: 2,
          children: [
            if (widget.onReplace != null)
              _footerAction(Icons.find_replace_rounded, '换地点', OctopusColors.primaryInk, () {
                Navigator.pop(context);
                widget.onReplace!();
              }),
            _footerAction(Icons.timelapse_rounded, '调停留', CraftPalette.ink, () {
              Navigator.pop(context);
              widget.onEditStay();
            }),
            if (widget.onMoveUp != null)
              _footerAction(Icons.arrow_upward_rounded, '上移', CraftPalette.ink, () {
                Navigator.pop(context);
                widget.onMoveUp!();
              }),
            if (widget.onMoveDown != null)
              _footerAction(Icons.arrow_downward_rounded, '下移', CraftPalette.ink, () {
                Navigator.pop(context);
                widget.onMoveDown!();
              }),
            _footerAction(Icons.swap_horiz_rounded, '移到他日', CraftPalette.ink, () {
              Navigator.pop(context);
              widget.onMoveDay();
            }),
            _footerAction(Icons.delete_outline_rounded, '移除', CraftPalette.danger, () {
              Navigator.pop(context);
              widget.onRemove();
            }),
          ],
        ),
      ],
    );
  }

  // ---------------- ④ 玩 / 住（单页渐进式展开，选「已订」才出取票码） ----------------
  Widget _buildAttractionOrHotelBody() {
    final loc = _loc;
    final isHotel = loc.type == LocationType.hotel;
    final status = loc.bookingStatus ?? 'pending';
    final tips = _objectiveTips();
    final photoCount = loc.photoIds.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 门票 / 订房卡
        Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: CraftPalette.hairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _statusChip('待订', status == 'pending', () => _setBookingStatus('pending')),
                  const SizedBox(width: 8),
                  _statusChip('已订', status == 'booked', () => _setBookingStatus('booked')),
                  if (!isHotel) ...[
                    const SizedBox(width: 8),
                    _statusChip('免票', status == 'notNeeded', () => _setBookingStatus('notNeeded')),
                  ],
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onManualCost();
                    },
                    icon: const Icon(Icons.edit_outlined, size: 15),
                    label: Text(
                      loc.manualCost != null ? '¥${CostAggregator.fmtAmount(loc.manualCost!)}' : '记实付',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                    style: TextButton.styleFrom(
                      foregroundColor: OctopusColors.primaryInk,
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ],
              ),
              if (status == 'booked') ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _voucherCtrl,
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                        decoration: InputDecoration(
                          labelText: '取票码 / 确认号',
                          hintText: isHotel ? '办理入住出示' : '检票入园出示',
                          filled: true,
                          fillColor: CraftPalette.canvas,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                    if (_voucherCtrl.text.trim().isNotEmpty)
                      IconButton(
                        tooltip: '复制凭证',
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: _voucherCtrl.text.trim()));
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制凭证号')));
                        },
                        icon: const Icon(Icons.copy_rounded, color: OctopusColors.primaryInk),
                      ),
                    const SizedBox(width: 6),
                    ElevatedButton(
                      onPressed: _saveVoucher,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: OctopusColors.primary,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      child: const Text('保存', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
              ] else if (status == 'pending') ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _linkButton(
                      Icons.open_in_new_rounded,
                      isHotel ? '携程看房型' : '携程看门票',
                      OctopusColors.primaryInk,
                      () {
                        Navigator.pop(context);
                        widget.onCtrip();
                      },
                    ),
                    _linkButton(
                      Icons.storefront_rounded,
                      isHotel ? '美团酒店' : '美团门票',
                      const Color(0xFFD97706),
                      () {
                        Navigator.pop(context);
                        widget.onMeituan();
                      },
                    ),
                    if (widget.onOpenCompare != null)
                      _linkButton(
                        Icons.compare_arrows_rounded,
                        '4平台比价',
                        const Color(0xFF007C91),
                        () {
                          Navigator.pop(context);
                          widget.onOpenCompare!();
                        },
                      ),
                    if (isHotel && widget.onSwitchHotel != null)
                      _linkButton(Icons.swap_calls_rounded, '换一家酒店', CraftPalette.ink, () {
                        Navigator.pop(context);
                        widget.onSwitchHotel!();
                      }),
                  ],
                ),
              ],
            ],
          ),
        ),
        if (tips.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F6FF),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final t in tips)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 1.5),
                    child: Text(
                      '${t.tag} · ${t.text}',
                      style: const TextStyle(fontSize: 13, color: CraftPalette.ink, height: 1.3),
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _noteCtrl,
                maxLines: 2,
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  hintText: isHotel ? '入住偏好、接驳提醒…' : '游玩攻略、预约或避坑备注…',
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              onPressed: () => _saveNote(msg: '已保存游玩笔记'),
              style: ElevatedButton.styleFrom(
                backgroundColor: OctopusColors.primarySoft,
                foregroundColor: OctopusColors.primaryInk,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 15),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('存笔记', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: _primaryNavButton()),
            const SizedBox(width: 10),
            Expanded(child: _secondaryPhotoButton(photoCount)),
          ],
        ),
        const SizedBox(height: 12),
        const Divider(height: 1, color: CraftPalette.hairline),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.spaceEvenly,
          spacing: 4,
          runSpacing: 2,
          children: [
            if (widget.onReplace != null)
              _footerAction(
                Icons.find_replace_rounded,
                isHotel ? '搜酒店' : '换地点',
                OctopusColors.primaryInk,
                () {
                  Navigator.pop(context);
                  widget.onReplace!();
                },
              ),
            if (!isHotel)
              _footerAction(Icons.timelapse_rounded, '调停留', CraftPalette.ink, () {
                Navigator.pop(context);
                widget.onEditStay();
              })
            else if (widget.onSwitchHotel != null)
              _footerAction(Icons.swap_calls_rounded, '换酒店', CraftPalette.ink, () {
                Navigator.pop(context);
                widget.onSwitchHotel!();
              }),
            if (widget.onMoveUp != null)
              _footerAction(Icons.arrow_upward_rounded, '上移', CraftPalette.ink, () {
                Navigator.pop(context);
                widget.onMoveUp!();
              }),
            if (widget.onMoveDown != null)
              _footerAction(Icons.arrow_downward_rounded, '下移', CraftPalette.ink, () {
                Navigator.pop(context);
                widget.onMoveDown!();
              }),
            _footerAction(Icons.swap_horiz_rounded, '移到他日', CraftPalette.ink, () {
              Navigator.pop(context);
              widget.onMoveDay();
            }),
            _footerAction(Icons.delete_outline_rounded, '移除', CraftPalette.danger, () {
              Navigator.pop(context);
              widget.onRemove();
            }),
          ],
        ),
      ],
    );
  }

  Widget _primaryNavButton() {
    return ElevatedButton.icon(
      onPressed: () {
        Navigator.pop(context);
        widget.onNav();
      },
      icon: const Icon(Icons.map_rounded, size: 17),
      label: const Text('高德导航', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF1B8F5E),
        foregroundColor: Colors.white,
        elevation: 0,
        padding: const EdgeInsets.symmetric(vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  Widget _secondaryPhotoButton(int count) {
    return OutlinedButton.icon(
      onPressed: () {
        Navigator.pop(context);
        widget.onOpenPhotos();
      },
      icon: const Icon(Icons.photo_library_outlined, size: 17),
      label: Text(
        count > 0 ? '相册 $count' : '本站相册',
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
      style: OutlinedButton.styleFrom(
        foregroundColor: OctopusColors.primaryInk,
        backgroundColor: Colors.white,
        side: const BorderSide(color: CraftPalette.hairline),
        padding: const EdgeInsets.symmetric(vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  Widget _quickActionTile({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(13),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: CraftPalette.hairline),
        ),
        child: Column(
          children: [
            Icon(icon, size: 21, color: color),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusChip(String label, bool active, VoidCallback onTap) {
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
          color: active ? OctopusColors.primaryInk : CraftPalette.ink,
        ),
      ),
      selected: active,
      selectedColor: OctopusColors.primarySoft,
      backgroundColor: Colors.white,
      side: BorderSide(color: active ? OctopusColors.primary : CraftPalette.hairline),
      onSelected: (_) => onTap(),
    );
  }

  Widget _linkButton(IconData icon, String label, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          color: CraftPalette.canvas,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: CraftPalette.hairline),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color)),
          ],
        ),
      ),
    );
  }

  Widget _footerAction(IconData icon, String label, Color color, VoidCallback onTap) {
    return TextButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 16, color: color),
      label: Text(label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: color)),
    );
  }
}
