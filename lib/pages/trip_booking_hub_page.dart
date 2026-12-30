import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/trip_models.dart';
import '../providers/trip_provider.dart';
import '../services/api_client.dart';
import '../theme/app_colors.dart';
import '../utils/booking_manifest.dart';
import '../utils/cost_aggregator.dart';
import '../utils/ota_affiliate_center.dart';

/// 一站式预订与票务凭证管家页
///
/// 把散落在行程各天的【跨城车票/机票/船票】【酒店住宿（自动识别连住合并）】【景点门票/预约】
/// 统一收纳到一个工作台，支持多平台带参跳转比价、购后登记班次/取票码/实付金额，以及行中一键复制出示凭证。
class TripBookingHubPage extends StatefulWidget {
  final Trip trip;

  const TripBookingHubPage({super.key, required this.trip});

  @override
  State<TripBookingHubPage> createState() => _TripBookingHubPageState();
}

enum _HubFilter { all, transit, hotel, ticket, bookedOnly }

class _TripBookingHubPageState extends State<TripBookingHubPage> {
  _HubFilter _filter = _HubFilter.all;
  bool _recalculating = false;

  TripBookingManifest get _manifest => BookingManifestBuilder.build(widget.trip);

  @override
  Widget build(BuildContext context) {
    final manifest = _manifest;

    return Scaffold(
      backgroundColor: AppColors.cardPlain,
      appBar: AppBar(
        title: const Text('一站式票务与预订管家'),
        actions: [
          if (_recalculating)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14),
              child: Center(
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else
            TextButton.icon(
              onPressed: _recalcAfterAnchor,
              icon: const Icon(Icons.auto_fix_high_rounded, size: 16, color: AppColors.primary),
              label: const Text('校准时刻', style: TextStyle(fontSize: 12.5, color: AppColors.primary)),
            ),
        ],
      ),
      body: Column(
        children: [
          _buildOverviewHeader(manifest),
          _buildFilterStrip(manifest),
          Expanded(
            child: _buildList(manifest),
          ),
        ],
      ),
    );
  }

  Widget _buildOverviewHeader(TripBookingManifest m) {
    final actionable = m.actionableTotal;
    final ratio = actionable <= 0 ? 1.0 : (m.bookedCount / actionable).clamp(0.0, 1.0);

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.primary, AppColors.primaryDark],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: AppColors.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.confirmation_number_outlined, color: Colors.white, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '已预订 ${m.bookedCount} / ${actionable <= 0 ? m.totalCount : actionable}',
                  style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800),
                ),
              ),
              if (m.confirmedManualTotal > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '已记 ¥${CostAggregator.fmtAmount(m.confirmedManualTotal)}',
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: m.totalCount == 0 ? 0 : ratio,
              minHeight: 7,
              backgroundColor: Colors.white.withValues(alpha: 0.22),
              valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF3FCB8E)),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '车票 ${m.transports.length} · 酒店 ${m.hotels.length} · 门票 ${m.tickets.length}',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.92),
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterStrip(TripBookingManifest m) {
    final items = <({_HubFilter f, String label})>[
      (f: _HubFilter.all, label: '全部 ${m.totalCount}'),
      (f: _HubFilter.transit, label: '车票 ${m.transports.length}'),
      (f: _HubFilter.hotel, label: '酒店 ${m.hotels.length}'),
      (f: _HubFilter.ticket, label: '门票 ${m.tickets.length}'),
      (f: _HubFilter.bookedOnly, label: '凭证 ${m.bookedCount}'),
    ];

    return SizedBox(
      height: 46,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, idx) {
          final item = items[idx];
          final active = _filter == item.f;
          return ChoiceChip(
            label: Text(item.label, style: const TextStyle(fontSize: 13.5)),
            selected: active,
            selectedColor: AppColors.primarySoft,
            labelStyle: TextStyle(
              color: active ? AppColors.primaryInk : AppColors.textSub,
              fontWeight: active ? FontWeight.w600 : FontWeight.normal,
            ),
            onSelected: (_) => setState(() => _filter = item.f),
          );
        },
      ),
    );
  }

  Widget _buildList(TripBookingManifest m) {
    final cards = <Widget>[];

    bool keepStatus(String status) =>
        _filter != _HubFilter.bookedOnly || status == BookingItemStatus.booked;

    if (_filter == _HubFilter.all ||
        _filter == _HubFilter.transit ||
        _filter == _HubFilter.bookedOnly) {
      final list = m.transports.where((e) => keepStatus(e.status)).toList();
      if (list.isNotEmpty) {
        cards.add(_sectionHeader('🚄 跨城车票 / 机票 / 船票', '购票后填入真实起止时刻，可一键锚定并重算后续日程'));
        cards.addAll(list.map(_buildTransitCard));
      }
    }

    if (_filter == _HubFilter.all ||
        _filter == _HubFilter.hotel ||
        _filter == _HubFilter.bookedOnly) {
      final list = m.hotels.where((e) => keepStatus(e.status)).toList();
      if (list.isNotEmpty) {
        cards.add(_sectionHeader('🏨 酒店住宿（连住自动合并）', '连续多晚入住同一酒店已合并为 1 笔入住单，实付房费不重复计入'));
        cards.addAll(list.map(_buildHotelCard));
      }
    }

    if (_filter == _HubFilter.all ||
        _filter == _HubFilter.ticket ||
        _filter == _HubFilter.bookedOnly) {
      final list = m.tickets.where((e) => keepStatus(e.status)).toList();
      if (list.isNotEmpty) {
        cards.add(_sectionHeader('🎟 景点门票与场馆预约', '免票公园可一键标为「无需预订」，热门博物馆建议提前实名预约'));
        cards.addAll(list.map(_buildTicketCard));
      }
    }

    if (cards.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            _filter == _HubFilter.bookedOnly
                ? '还没有登记已备齐的凭证。\n在任一车票、酒店或景点卡点「登记凭证/实付」即可收纳在此处方便出示。'
                : '当前行程暂无需要预订的跨城交通、酒店或景点。',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: AppColors.textSub, height: 1.5),
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: cards,
    );
  }

  Widget _sectionHeader(String title, String sub) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 12, 2, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: AppColors.textPrimary)),
          const SizedBox(height: 2),
          Text(sub, style: const TextStyle(fontSize: 11.5, color: AppColors.textSub)),
        ],
      ),
    );
  }

  Widget _statusBadge(String status) {
    final (Color bg, Color fg) = switch (status) {
      BookingItemStatus.booked => (const Color(0xFFE8F8F0), const Color(0xFF0D9B84)),
      BookingItemStatus.notNeeded => (const Color(0xFFF1F3F6), AppColors.textSub),
      _ => (const Color(0xFFFFF3E0), const Color(0xFFB26A00)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
      child: Text(
        BookingItemStatus.labelOf(status),
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }

  Widget _voucherStrip(String? code, String? note, int? manualCost) {
    if ((code == null || code.isEmpty) &&
        (note == null || note.isEmpty) &&
        manualCost == null) {
      return const SizedBox.shrink();
    }
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.cardPlain,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          const Icon(Icons.qr_code_2_rounded, size: 16, color: AppColors.primary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              [
                if (code != null && code.isNotEmpty) '凭证/订单号：$code',
                if (note != null && note.isNotEmpty) note,
                if (manualCost != null) '实付 ¥${CostAggregator.fmtAmount(manualCost)}',
              ].join(' · '),
              style: const TextStyle(fontSize: 12, color: AppColors.textPrimary, fontWeight: FontWeight.w500),
            ),
          ),
          if (code != null && code.isNotEmpty)
            InkWell(
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: code));
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('已复制凭证号：$code')),
                );
              },
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text('复制', style: TextStyle(fontSize: 11.5, color: AppColors.primary, fontWeight: FontWeight.w600)),
              ),
            ),
        ],
      ),
    );
  }

  Color _platformColor(String platform) => switch (platform) {
        'ctrip' => OtaPlatformId.ctrip.brandColor,
        'qunar' => OtaPlatformId.qunar.brandColor,
        'meituan' => OtaPlatformId.meituan.textColor,
        'fliggy' => OtaPlatformId.fliggy.brandColor,
        'railway12306' => OtaPlatformId.railway12306.brandColor,
        _ => AppColors.primaryInk,
      };

  Widget _linksRow(String itemTitle, List<BookingPlatformLink> links, VoidCallback onEditVoucher) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final link in links)
            OutlinedButton.icon(
              onPressed: () => _openPlatformLink(itemTitle, link),
              icon: Icon(Icons.open_in_new_rounded, size: 13, color: _platformColor(link.platform)),
              label: Text(
                link.label,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: _platformColor(link.platform)),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: _platformColor(link.platform),
                side: BorderSide(color: _platformColor(link.platform).withValues(alpha: 0.35)),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ElevatedButton.icon(
            onPressed: onEditVoucher,
            icon: const Icon(Icons.edit_note_rounded, size: 15),
            label: const Text('登记凭证 / 实付', style: TextStyle(fontSize: 11.5)),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primarySoft,
              foregroundColor: AppColors.primaryInk,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTransitCard(TransitBookingItem item) {
    final routeTitle =
        '${item.depCity.isEmpty ? item.depHub : item.depCity} → ${item.arrCity.isEmpty ? item.arrHub : item.arrCity}';
    final timeStr = (item.departureTime != null && item.arrivalTime != null)
        ? '${item.departureTime} → ${item.arrivalTime}'
        : '待选具体时刻';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.cardLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$routeTitle${item.flightNumber != null && item.flightNumber!.isNotEmpty ? ' · ${item.flightNumber}' : ''}',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                ),
              ),
              _statusBadge(item.status),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '第${item.dayNumber}天 (${item.date}) · $timeStr · 共 ${item.peopleCount} 人'
            '${item.isFixed ? ' · 班次已锚定' : (item.estimated ? ' · 估算占位时段' : '')}',
            style: const TextStyle(fontSize: 12, color: AppColors.textSub),
          ),
          if (item.depHub.isNotEmpty || item.arrHub.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '站点：${item.depHub} → ${item.arrHub}'
                '${item.referenceTotal != null && item.manualCost == null ? ' · 参考票价合计 ¥${CostAggregator.fmtAmount(item.referenceTotal!)}' : ''}',
                style: const TextStyle(fontSize: 11.5, color: AppColors.textSub),
              ),
            ),
          _voucherStrip(item.voucherCode, item.voucherNote, item.manualCost),
          _linksRow(routeTitle, item.links, () => _editTransitDialog(item)),
        ],
      ),
    );
  }

  Widget _buildHotelCard(HotelBookingItem item) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.cardLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.name,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                ),
              ),
              if (item.isConsecutiveStay)
                Container(
                  margin: const EdgeInsets.only(right: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '连住${item.nights}晚合并',
                    style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: AppColors.primaryInk),
                  ),
                ),
              _statusBadge(item.status),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${item.checkIn} 入住 → ${item.checkOut} 离店（共 ${item.nights} 晚 · ${item.rooms} 间${item.roomType != null ? ' · ${item.roomType!.label}' : ''}）',
            style: const TextStyle(fontSize: 12, color: AppColors.textSub),
          ),
          if (item.city.isNotEmpty || item.address.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '${item.city}${item.address.isNotEmpty ? ' · ${item.address}' : ''}'
                '${item.rating != null && item.rating! > 0 ? ' · 口碑 ${item.rating}' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, color: AppColors.textSub),
              ),
            ),
          _voucherStrip(item.voucherCode, item.voucherNote, item.manualCost),
          _linksRow(item.name, item.links, () => _editHotelDialog(item)),
        ],
      ),
    );
  }

  Widget _buildTicketCard(TicketBookingItem item) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.cardLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.name,
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                ),
              ),
              _statusBadge(item.status),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '第${item.dayNumber}天 (${item.date})'
            '${item.arrivalTime != null ? ' · 预计 ${item.arrivalTime} 到达' : ''}'
            ' · ${item.peopleCount} 人'
            '${item.lastEntryTime != null ? ' · ${item.lastEntryTime} 停止入场' : ''}',
            style: const TextStyle(fontSize: 12, color: AppColors.textSub),
          ),
          if (item.closedOnDate == true)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                '⚠️ 所选日期当日闭馆，请先调整行程日期后再购票',
                style: TextStyle(fontSize: 11.5, color: Colors.red, fontWeight: FontWeight.w600),
              ),
            )
          else if (item.reservationHint != null)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                '💡 ${item.reservationHint!}',
                style: const TextStyle(fontSize: 11.5, color: Color(0xFFB26A00)),
              ),
            ),
          _voucherStrip(item.voucherCode, item.voucherNote, item.manualCost),
          _linksRow(item.name, item.links, () => _editTicketDialog(item)),
        ],
      ),
    );
  }

  Future<void> _openPlatformLink(String itemTitle, BookingPlatformLink link) async {
    if (link.needsConfirm) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('前往${link.label}'),
          content: Text('将打开外部平台查看「$itemTitle」，实时余票、房型库存与价格以该平台页面为准。\n预订完成后可回到本页登记凭证号与实付金额。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('继续前往')),
          ],
        ),
      );
      if (go != true) return;
    }
    final targetUrl = link.needsConfirm
        ? await ApiClient.recordAffiliateClick(
            platform: link.platform,
            kind: 'booking_hub',
            tripId: widget.trip.id,
            itemName: itemTitle,
            source: 'booking_hub',
            targetUrl: link.url,
          )
        : link.url;
    try {
      await launchUrl(Uri.parse(targetUrl), mode: LaunchMode.externalApplication);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('未能唤起外部链接，可复制「$itemTitle」到对应 App 搜索')),
      );
    }
  }

  Future<void> _editTransitDialog(TransitBookingItem item) async {
    final noCtrl = TextEditingController(text: item.flightNumber ?? '');
    final depCtrl = TextEditingController(text: item.departureTime ?? '');
    final arrCtrl = TextEditingController(text: item.arrivalTime ?? '');
    final codeCtrl = TextEditingController(text: item.voucherCode ?? '');
    final noteCtrl = TextEditingController(text: item.voucherNote ?? '');
    final costCtrl = TextEditingController(text: item.manualCost?.toString() ?? '');
    var status = item.status == BookingItemStatus.pending ? BookingItemStatus.booked : item.status;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('登记车次 / 航班与取票凭证', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: BookingItemStatus.booked, label: Text('已备齐')),
                    ButtonSegment(value: BookingItemStatus.pending, label: Text('待预订')),
                    ButtonSegment(value: BookingItemStatus.notNeeded, label: Text('无需')),
                  ],
                  selected: {status},
                  onSelectionChanged: (s) => setDlg(() => status = s.first),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: noCtrl,
                  decoration: const InputDecoration(labelText: '车次 / 航班号（如 G105 / CA1515）', isDense: true),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: depCtrl,
                        decoration: const InputDecoration(labelText: '出发 HH:mm', hintText: '08:30', isDense: true),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: arrCtrl,
                        decoration: const InputDecoration(labelText: '到达 HH:mm', hintText: '11:45', isDense: true),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: codeCtrl,
                  decoration: const InputDecoration(labelText: '订单号 / 取票码（行中可一键复制）', isDense: true),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(labelText: '检票口 / 车厢座位备注', isDense: true),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: costCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '实付总金额（元，全员合计）', prefixText: '¥ ', isDense: true),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );

    if (saved == true && mounted) {
      final parsedCost = costCtrl.text.trim().isEmpty ? null : int.tryParse(costCtrl.text.trim());
      final changed = BookingManifestBuilder.applyTransitVoucherAndSchedule(
        widget.trip,
        item.locationId,
        status: status,
        flightNumber: noCtrl.text,
        departureTime: depCtrl.text,
        arrivalTime: arrCtrl.text,
        totalManualCost: (parsedCost != null && parsedCost >= 0) ? parsedCost : item.manualCost,
        voucherCode: codeCtrl.text,
        voucherNote: noteCtrl.text,
      );
      await context.read<TripProvider>().updateTrip(widget.trip);
      if (!mounted) return;
      setState(() {});
      if (changed) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('已锚定真实班次时刻，可点右上角「校准时刻」顺推后续行程'),
            action: SnackBarAction(label: '立即重算', onPressed: _recalcAfterAnchor),
          ),
        );
      }
    }
    noCtrl.dispose();
    depCtrl.dispose();
    arrCtrl.dispose();
    codeCtrl.dispose();
    noteCtrl.dispose();
    costCtrl.dispose();
  }

  Future<void> _editHotelDialog(HotelBookingItem item) async {
    final codeCtrl = TextEditingController(text: item.voucherCode ?? '');
    final noteCtrl = TextEditingController(text: item.voucherNote ?? '');
    final costCtrl = TextEditingController(text: item.manualCost?.toString() ?? '');
    var status = item.status == BookingItemStatus.pending ? BookingItemStatus.booked : item.status;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(
            item.isConsecutiveStay ? '登记连住酒店（共${item.nights}晚）' : '登记酒店入住凭证',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: BookingItemStatus.booked, label: Text('已备齐')),
                    ButtonSegment(value: BookingItemStatus.pending, label: Text('待预订')),
                    ButtonSegment(value: BookingItemStatus.notNeeded, label: Text('无需')),
                  ],
                  selected: {status},
                  onSelectionChanged: (s) => setDlg(() => status = s.first),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: codeCtrl,
                  decoration: const InputDecoration(labelText: '入住确认号 / 订单号', isDense: true),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(labelText: '房型 / 含早 / 最晚取消时间备注', isDense: true),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: costCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: '实付房费总额（${item.nights}晚合计，不重复计入）',
                    prefixText: '¥ ',
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );

    if (saved == true && mounted) {
      final parsedCost = costCtrl.text.trim().isEmpty ? null : int.tryParse(costCtrl.text.trim());
      BookingManifestBuilder.applyHotelVoucher(
        widget.trip,
        item,
        status: status,
        voucherCode: codeCtrl.text,
        voucherNote: noteCtrl.text,
        totalManualCost: (parsedCost != null && parsedCost >= 0) ? parsedCost : null,
      );
      await context.read<TripProvider>().updateTrip(widget.trip);
      if (mounted) setState(() {});
    }
    codeCtrl.dispose();
    noteCtrl.dispose();
    costCtrl.dispose();
  }

  Future<void> _editTicketDialog(TicketBookingItem item) async {
    final codeCtrl = TextEditingController(text: item.voucherCode ?? '');
    final noteCtrl = TextEditingController(text: item.voucherNote ?? '');
    final costCtrl = TextEditingController(text: item.manualCost?.toString() ?? '');
    var status = item.status == BookingItemStatus.pending ? BookingItemStatus.booked : item.status;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('登记「${item.name}」门票/预约', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: BookingItemStatus.booked, label: Text('已备齐')),
                    ButtonSegment(value: BookingItemStatus.pending, label: Text('待预订')),
                    ButtonSegment(value: BookingItemStatus.notNeeded, label: Text('免票/无需')),
                  ],
                  selected: {status},
                  onSelectionChanged: (s) => setDlg(() => status = s.first),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: codeCtrl,
                  decoration: const InputDecoration(labelText: '预约码 / 入园凭证号', isDense: true),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(labelText: '预约入园时段 / 证件提示', isDense: true),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: costCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '实付门票总额（元）', prefixText: '¥ ', isDense: true),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );

    if (saved == true && mounted) {
      final parsedCost = costCtrl.text.trim().isEmpty ? null : int.tryParse(costCtrl.text.trim());
      BookingManifestBuilder.applyTicketVoucher(
        widget.trip,
        item.locationId,
        status: status,
        voucherCode: codeCtrl.text,
        voucherNote: noteCtrl.text,
        totalManualCost: (parsedCost != null && parsedCost >= 0) ? parsedCost : null,
      );
      await context.read<TripProvider>().updateTrip(widget.trip);
      if (mounted) setState(() {});
    }
    codeCtrl.dispose();
    noteCtrl.dispose();
    costCtrl.dispose();
  }

  Future<void> _recalcAfterAnchor() async {
    if (_recalculating) return;
    setState(() => _recalculating = true);
    try {
      final warnings = await context.read<TripProvider>().recalcTripSchedule(
            widget.trip,
            scope: 'trip',
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            warnings.isEmpty ? '已按固定班次与酒店跨天衔接重算全部时刻' : '已重算时刻：${warnings.first}',
          ),
        ),
      );
      setState(() {});
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('重算失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _recalculating = false);
    }
  }
}
