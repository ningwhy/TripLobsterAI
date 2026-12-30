import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../design_craft/craft_sfx.dart';
import '../../design_craft/craft_tokens.dart';
import '../../services/api_client.dart';
import '../../theme/octopus_theme.dart';
import '../../utils/ota_affiliate_center.dart';

/// 4 平台 OTA 联盟比价与购后一键入账弹层（携程 · 去哪儿 · 美团 · 飞猪）
///
/// 交互闭环：
/// 1. 顶部清晰展示本次预订的上下文（日期/人数/起止城市），避免去外部平台二次手填；
/// 2. 2x2 品牌网格展示四大 OTA 直达按钮，点击即复制关键词 + 异步记录联盟归因 + 唤起外跳；
/// 3. 跳出后底部自动高亮「已去 XX 看价，回来一键登记金额与确认号」，顺畅衔接行程记账与凭证管理。
class OtaCompareSheet extends StatefulWidget {
  final String title;
  final String contextLine;
  final List<OtaOfferLink> offers;
  final String? tripId;
  final String? locationId;
  final String city;
  final String depCity;
  final String arrCity;
  final String date;
  final String source;
  final int? initialCost;
  final String? initialVoucher;
  final bool showPostBookingBar;
  final void Function(int? actualCost, String? voucherCode, String? platformName)? onBookedConfirmed;

  const OtaCompareSheet({
    super.key,
    required this.title,
    required this.contextLine,
    required this.offers,
    this.tripId,
    this.locationId,
    this.city = '',
    this.depCity = '',
    this.arrCity = '',
    this.date = '',
    this.source = 'compare_sheet',
    this.initialCost,
    this.initialVoucher,
    this.showPostBookingBar = true,
    this.onBookedConfirmed,
  });

  static Future<void> show(
    BuildContext context, {
    required String title,
    required String contextLine,
    required List<OtaOfferLink> offers,
    String? tripId,
    String? locationId,
    String city = '',
    String depCity = '',
    String arrCity = '',
    String date = '',
    String source = 'compare_sheet',
    int? initialCost,
    String? initialVoucher,
    bool showPostBookingBar = true,
    void Function(int? actualCost, String? voucherCode, String? platformName)? onBookedConfirmed,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: CraftPalette.canvas,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => OtaCompareSheet(
        title: title,
        contextLine: contextLine,
        offers: offers,
        tripId: tripId,
        locationId: locationId,
        city: city,
        depCity: depCity,
        arrCity: arrCity,
        date: date,
        source: source,
        initialCost: initialCost,
        initialVoucher: initialVoucher,
        showPostBookingBar: showPostBookingBar,
        onBookedConfirmed: onBookedConfirmed,
      ),
    );
  }

  @override
  State<OtaCompareSheet> createState() => _OtaCompareSheetState();
}

class _OtaCompareSheetState extends State<OtaCompareSheet> {
  OtaPlatformId? _lastClickedPlatform;
  bool _showBookForm = false;
  late final TextEditingController _costCtrl;
  late final TextEditingController _voucherCtrl;

  @override
  void initState() {
    super.initState();
    _costCtrl = TextEditingController(text: widget.initialCost?.toString() ?? '');
    _voucherCtrl = TextEditingController(text: widget.initialVoucher ?? '');
  }

  @override
  void dispose() {
    _costCtrl.dispose();
    _voucherCtrl.dispose();
    super.dispose();
  }

  Future<void> _launchOffer(OtaOfferLink offer) async {
    CraftSfx.play(CraftSoundCue.tap);
    setState(() {
      _lastClickedPlatform = offer.platform;
      _showBookForm = widget.showPostBookingBar && widget.onBookedConfirmed != null;
    });

    // 复制关键词，方便跳转 App 后若未命中深链直接粘贴
    await Clipboard.setData(ClipboardData(text: offer.searchKeyword));

    // 异步记录联盟点击并获取归因装饰链接
    final finalUrl = await ApiClient.recordAffiliateClick(
      platform: offer.platform.wireName,
      kind: offer.kind,
      tripId: widget.tripId,
      locationId: widget.locationId,
      itemName: widget.title,
      city: widget.city,
      depCity: widget.depCity,
      arrCity: widget.arrCity,
      date: widget.date,
      source: widget.source,
      targetUrl: offer.url,
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已复制关键词，正在打开${offer.platform.displayName}比价'),
        duration: const Duration(seconds: 2),
      ),
    );
    try {
      await launchUrl(Uri.parse(finalUrl), mode: LaunchMode.externalApplication);
    } catch (_) {
      // 在模拟器或测试环境下静默降级，不打断已记录点击和购后登记流
    }
  }

  void _confirmBooked() {
    final rawCost = _costCtrl.text.trim();
    final parsedCost = rawCost.isEmpty ? null : int.tryParse(rawCost);
    final rawVoucher = _voucherCtrl.text.trim();
    final voucher = rawVoucher.isEmpty ? null : rawVoucher;
    final platformName = _lastClickedPlatform?.displayName;
    CraftSfx.play(CraftSoundCue.success);
    widget.onBookedConfirmed?.call(parsedCost, voucher, platformName);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final mainOffers = widget.offers.take(4).toList();
    final extraOffers = widget.offers.skip(4).toList();

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 10, 18, MediaQuery.of(context).viewInsets.bottom + 16),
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
              Row(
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
                                color: OctopusColors.primarySoft,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text(
                                '4 平台实时比价',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: OctopusColors.primaryInk,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          widget.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 18.5,
                            fontWeight: FontWeight.w800,
                            color: CraftPalette.ink,
                            height: 1.25,
                          ),
                        ),
                        if (widget.contextLine.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            widget.contextLine,
                            style: const TextStyle(
                              fontSize: 13,
                              color: CraftPalette.inkSub,
                              fontWeight: FontWeight.w500,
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
              ),
              const SizedBox(height: 14),
              // 2×2 品牌网格（携程 · 去哪儿 · 美团 · 飞猪）
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: mainOffers.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 1.85,
                ),
                itemBuilder: (_, idx) {
                  final offer = mainOffers[idx];
                  final selected = _lastClickedPlatform == offer.platform;
                  return Material(
                    color: offer.platform.softBgColor,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      onTap: () => _launchOffer(offer),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: selected
                                ? offer.platform.brandColor
                                : offer.platform.brandColor.withValues(alpha: 0.25),
                            width: selected ? 1.8 : 1.0,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 24,
                                  height: 24,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: offer.platform.brandColor,
                                    borderRadius: BorderRadius.circular(7),
                                  ),
                                  child: Text(
                                    offer.platform.badgeShort,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    offer.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w800,
                                      color: offer.platform.textColor,
                                    ),
                                  ),
                                ),
                                Icon(
                                  Icons.north_east_rounded,
                                  size: 14,
                                  color: offer.platform.textColor,
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              offer.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: offer.platform.textColor.withValues(alpha: 0.8),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
              if (extraOffers.isNotEmpty) ...[
                const SizedBox(height: 10),
                for (final extra in extraOffers)
                  Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      onTap: () => _launchOffer(extra),
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: CraftPalette.hairline),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 24,
                              height: 24,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: extra.platform.brandColor,
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Text(
                                extra.platform.badgeShort,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                '${extra.title} · ${extra.subtitle}',
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: CraftPalette.ink,
                                ),
                              ),
                            ),
                            const Icon(Icons.north_east_rounded, size: 15, color: CraftPalette.inkSub),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
              if (widget.showPostBookingBar && widget.onBookedConfirmed != null) ...[
                const SizedBox(height: 14),
                if (!_showBookForm)
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _showBookForm = true),
                    icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
                    label: const Text(
                      '已在平台订妥？登记金额与取票码',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF1B8F5E),
                      backgroundColor: Colors.white,
                      side: const BorderSide(color: Color(0xFFB7E4CD)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.all(13),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0FAF5),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFB7E4CD)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _lastClickedPlatform != null
                              ? '从${_lastClickedPlatform!.displayName}订妥了？一键同步到行程'
                              : '登记实付金额与取票码，统一收纳在行程中',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF145C3C),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: TextField(
                                controller: _costCtrl,
                                keyboardType: TextInputType.number,
                                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                                decoration: InputDecoration(
                                  labelText: '实付总金额 ¥',
                                  filled: true,
                                  fillColor: Colors.white,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(11)),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 3,
                              child: TextField(
                                controller: _voucherCtrl,
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                                decoration: InputDecoration(
                                  labelText: '确认号 / 取票码（选填）',
                                  filled: true,
                                  fillColor: Colors.white,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(11)),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ElevatedButton.icon(
                          onPressed: _confirmBooked,
                          icon: const Icon(Icons.check_rounded, size: 18),
                          label: Text(
                            _lastClickedPlatform != null
                                ? '标记已在${_lastClickedPlatform!.displayName}订妥'
                                : '标记已订妥并保存',
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1B8F5E),
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              const SizedBox(height: 10),
              const Text(
                '实时价格与库存以对应平台下单页为准 · 本应用免费提供规划与记录工具',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, color: CraftPalette.inkSub),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
