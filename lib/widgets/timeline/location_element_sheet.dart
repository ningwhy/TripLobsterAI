import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_craft/craft_motion_primitives.dart';
import '../../design_craft/craft_sfx.dart';
import '../../design_craft/craft_tokens.dart';
import '../../models/trip_models.dart';
import '../../theme/octopus_theme.dart';
import '../../theme/preview_theme.dart';
import '../../utils/cost_aggregator.dart';
import '../../utils/ota_deeplink.dart';

enum _ElementTab { ticket, guide, photo }

/// 点元素专属工作台抽屉：将该站点的「票务 · 指南 · 相册」内聚在当前点上
class LocationElementSheet extends StatefulWidget {
  final Location location;
  final VoidCallback onSaveChanged;
  final VoidCallback onNav;
  final VoidCallback onCtrip;
  final VoidCallback onMeituan;
  final VoidCallback onEditStay;
  final VoidCallback onMoveDay;
  final VoidCallback onRemove;
  final VoidCallback onManualCost;
  final VoidCallback? onSwitchHotel;
  final VoidCallback onOpenDayGuide;
  final VoidCallback onOpenPhotos;

  const LocationElementSheet({
    super.key,
    required this.location,
    required this.onSaveChanged,
    required this.onNav,
    required this.onCtrip,
    required this.onMeituan,
    required this.onEditStay,
    required this.onMoveDay,
    required this.onRemove,
    required this.onManualCost,
    this.onSwitchHotel,
    required this.onOpenDayGuide,
    required this.onOpenPhotos,
  });

  @override
  State<LocationElementSheet> createState() => _LocationElementSheetState();
}

class _LocationElementSheetState extends State<LocationElementSheet> {
  _ElementTab _tab = _ElementTab.ticket;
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

  void _saveExperience() {
    final v = _noteCtrl.text.trim();
    _loc.experienceNote = v.isEmpty ? null : v;
    widget.onSaveChanged();
    CraftSfx.play(CraftSoundCue.success);
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已保存游玩经验')),
    );
  }

  List<({String tag, String text})> _objectiveTips() {
    final list = <({String tag, String text})>[];
    if (_loc.openTime != null && _loc.closeTime != null) {
      list.add((tag: '营业时间', text: '${_loc.openTime}–${_loc.closeTime}'));
    }
    if (_loc.lastEntryTime != null && _loc.lastEntryTime!.isNotEmpty) {
      list.add((tag: '停止入场', text: '${_loc.lastEntryTime} 停止检票/入园'));
    }
    if (_loc.closedOnDate == true) {
      list.add((tag: '闭馆提醒', text: _loc.openHoursRaw ?? '当日闭馆'));
    } else if (_loc.holidayStatus == HolidayStatus.holidayExcludedClose) {
      list.add((tag: '节假日', text: '逢${_loc.holidayName ?? '法定节假日'}，请以官方公告为准'));
    }
    if (RegExp(r'博物|故宫|纪念馆|科技馆|美术馆').hasMatch(_loc.name)) {
      list.add((tag: '预约', text: '建议提前 3–7 天实名分时预约，携带身份证'));
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final loc = _loc;
    final subLine = [
      if (loc.city != null && loc.city!.trim().isNotEmpty) loc.city!.trim(),
      if (loc.address.trim().isNotEmpty) loc.address.trim(),
    ].join(' · ');

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 12, 18, MediaQuery.of(context).viewInsets.bottom + 14),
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
              // 顶部站点标题
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          loc.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: CraftPalette.ink),
                        ),
                        if (subLine.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            subLine,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13, color: CraftPalette.inkSub),
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, color: CraftPalette.inkSub),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // 点元素专属三合一：票务 / 指南 / 相册
              SlidingSegmentedPill<_ElementTab>(
                value: _tab,
                onChanged: (v) => setState(() => _tab = v),
                activeColor: OctopusColors.primary,
                options: [
                  const SegmentedPillOption(value: _ElementTab.ticket, label: '票务', icon: Icons.confirmation_number_outlined),
                  const SegmentedPillOption(value: _ElementTab.guide, label: '指南', icon: Icons.lightbulb_outline_rounded),
                  SegmentedPillOption(
                    value: _ElementTab.photo,
                    label: loc.photoIds.isNotEmpty ? '相册 ${loc.photoIds.length}' : '相册',
                    icon: Icons.photo_library_outlined,
                  ),
                ],
              ),
              const SizedBox(height: 14),

              if (_tab == _ElementTab.ticket) _buildTicketPanel(),
              if (_tab == _ElementTab.guide) _buildGuidePanel(),
              if (_tab == _ElementTab.photo) _buildPhotoPanel(),

              if (!loc.isBoundaryMirror) ...[
                const SizedBox(height: 14),
                const Divider(height: 1, color: CraftPalette.hairline),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _footerAction(Icons.timelapse_rounded, '调停留', CraftPalette.ink, () {
                      Navigator.pop(context);
                      widget.onEditStay();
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
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTicketPanel() {
    final loc = _loc;
    final status = loc.bookingStatus ?? 'pending';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 预订状态芯片
        Row(
          children: [
            _statusChip('待订', status == 'pending', () => _setBookingStatus('pending')),
            const SizedBox(width: 8),
            _statusChip('已订', status == 'booked', () => _setBookingStatus('booked')),
            const SizedBox(width: 8),
            _statusChip('无需', status == 'notNeeded', () => _setBookingStatus('notNeeded')),
            const Spacer(),
            TextButton.icon(
              onPressed: () {
                Navigator.pop(context);
                widget.onManualCost();
              },
              icon: const Icon(Icons.edit_outlined, size: 15),
              label: Text(
                loc.manualCost != null ? '¥${CostAggregator.fmtAmount(loc.manualCost!)}' : '记金额',
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
              style: TextButton.styleFrom(
                foregroundColor: OctopusColors.primaryInk,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        // 取票码 / 订单号
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _voucherCtrl,
                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                decoration: InputDecoration(
                  labelText: '取票码 / 确认号',
                  hintText: '入园或入住出示',
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (_voucherCtrl.text.trim().isNotEmpty)
              IconButton(
                tooltip: '复制凭证',
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: _voucherCtrl.text.trim()));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制凭证号')));
                },
                icon: const Icon(Icons.copy_rounded, color: OctopusColors.primaryInk),
              ),
            ElevatedButton(
              onPressed: _saveVoucher,
              style: ElevatedButton.styleFrom(
                backgroundColor: OctopusColors.primary,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('保存', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // 外部平台一键直达
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _linkButton(Icons.map_rounded, '高德导航', const Color(0xFF1B8F5E), () {
              Navigator.pop(context);
              widget.onNav();
            }),
            _linkButton(
              Icons.open_in_new_rounded,
              '携程 · ${OtaDeepLink.buttonText(OtaDeepLink.purposeOf(loc))}',
              OctopusColors.primaryInk,
              () {
                Navigator.pop(context);
                widget.onCtrip();
              },
            ),
            _linkButton(Icons.storefront_rounded, '美团比价', const Color(0xFFD97706), () {
              Navigator.pop(context);
              widget.onMeituan();
            }),
            if (widget.onSwitchHotel != null)
              _linkButton(Icons.swap_calls_rounded, '换一家酒店', PreviewColors.ink, () {
                Navigator.pop(context);
                widget.onSwitchHotel!();
              }),
          ],
        ),
      ],
    );
  }

  Widget _buildGuidePanel() {
    final tips = _objectiveTips();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tips.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: CraftPalette.hairline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final t in tips)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      '${t.tag} · ${t.text}',
                      style: const TextStyle(fontSize: 13.5, color: CraftPalette.ink, height: 1.35),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        TextField(
          controller: _noteCtrl,
          maxLines: 3,
          style: const TextStyle(fontSize: 14.5),
          decoration: InputDecoration(
            labelText: '我的游玩 / 避坑经验',
            hintText: '记下招牌菜、机位或预约提醒…',
            filled: true,
            fillColor: Colors.white,
            contentPadding: const EdgeInsets.all(13),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  widget.onOpenDayGuide();
                },
                icon: const Icon(Icons.wb_sunny_outlined, size: 17),
                label: const Text('当日天气与周边', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF0D9B84),
                  side: const BorderSide(color: Color(0xFFA7E3D5)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              onPressed: _saveExperience,
              style: ElevatedButton.styleFrom(
                backgroundColor: OctopusColors.primary,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('存笔记', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPhotoPanel() {
    final count = _loc.photoIds.length;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: CraftPalette.hairline),
      ),
      child: Column(
        children: [
          Icon(
            count > 0 ? Icons.photo_library_rounded : Icons.add_a_photo_outlined,
            size: 36,
            color: OctopusColors.primary,
          ),
          const SizedBox(height: 8),
          Text(
            count > 0 ? '本站已关联 $count 张照片' : '暂未关联本站照片',
            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: CraftPalette.ink),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () {
                Navigator.pop(context);
                widget.onOpenPhotos();
              },
              icon: const Icon(Icons.photo_library_outlined, size: 17),
              label: const Text('打开本站相册', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
              style: ElevatedButton.styleFrom(
                backgroundColor: OctopusColors.primary,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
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
          color: Colors.white,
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
