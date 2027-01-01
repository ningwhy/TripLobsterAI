import 'package:flutter/material.dart';

import '../../design_craft/craft_sfx.dart';
import '../../design_craft/craft_tokens.dart';
import '../../theme/octopus_theme.dart';

/// iOS 原生质感圆角底部抽屉工具（统一替代生硬的居中 AlertDialog）
class OctopusBottomSheet {
  OctopusBottomSheet._();

  static Widget _dragHandle() => Center(
        child: Container(
          width: 36,
          height: 4,
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            color: OctopusColors.cardLine,
            borderRadius: BorderRadius.circular(999),
          ),
        ),
      );

  static InputDecoration _inputDecoration({
    String? labelText,
    String? hintText,
    String? prefixText,
  }) =>
      InputDecoration(
        labelText: labelText,
        hintText: hintText,
        prefixText: prefixText,
        filled: true,
        fillColor: OctopusColors.cardPlain,
        contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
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
          borderSide: const BorderSide(color: OctopusColors.primary, width: 1.5),
        ),
      );

  static Widget _actionRow({
    required BuildContext ctx,
    required String cancelLabel,
    required String confirmLabel,
    required VoidCallback onCancel,
    required VoidCallback onConfirm,
    bool isDestructive = false,
  }) {
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 48,
            child: TextButton(
              onPressed: onCancel,
              style: TextButton.styleFrom(
                backgroundColor: OctopusColors.cardPlain,
                foregroundColor: OctopusColors.ink,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
              ),
              child: Text(
                cancelLabel,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 2,
          child: SizedBox(
            height: 48,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: isDestructive ? CraftPalette.danger : null,
                gradient: isDestructive
                    ? null
                    : const LinearGradient(
                        colors: [OctopusColors.primary, OctopusColors.primaryDeep],
                      ),
                borderRadius: BorderRadius.circular(999),
                boxShadow: [
                  BoxShadow(
                    color: (isDestructive ? CraftPalette.danger : OctopusColors.primary)
                        .withValues(alpha: 0.28),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: ElevatedButton(
                onPressed: onConfirm,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.transparent,
                  shadowColor: Colors.transparent,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                ),
                child: Text(
                  confirmLabel,
                  style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 确认操作底部抽屉（支持普通/危险语义；取消或点遮罩返回 false）
  static Future<bool> showConfirm(
    BuildContext context, {
    required String title,
    required String message,
    String confirmLabel = '确定',
    String cancelLabel = '取消',
    bool isDestructive = false,
    IconData? icon,
  }) async {
    final res = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _dragHandle(),
              Row(
                children: [
                  if (icon != null) ...[
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: isDestructive
                            ? CraftPalette.danger.withValues(alpha: 0.12)
                            : OctopusColors.primarySoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        icon,
                        size: 21,
                        color: isDestructive ? CraftPalette.danger : OctopusColors.primaryInk,
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 17.5,
                        fontWeight: FontWeight.w800,
                        color: OctopusColors.ink,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                message,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: OctopusColors.sub,
                ),
              ),
              const SizedBox(height: 20),
              _actionRow(
                ctx: ctx,
                cancelLabel: cancelLabel,
                confirmLabel: confirmLabel,
                isDestructive: isDestructive,
                onCancel: () {
                  CraftHaptics.selection();
                  Navigator.pop(ctx, false);
                },
                onConfirm: () {
                  if (isDestructive) {
                    CraftHaptics.destructive();
                  } else {
                    CraftHaptics.light();
                  }
                  Navigator.pop(ctx, true);
                },
              ),
            ],
          ),
        ),
      ),
    );
    return res == true;
  }

  /// 单行/多行文本输入底部抽屉（取消返回 null；清空返回 ''；确认返回输入文本）
  static Future<String?> showTextInput(
    BuildContext context, {
    required String title,
    String? subtitle,
    String initialValue = '',
    String? hintText,
    String? prefixText,
    int maxLines = 1,
    TextInputType? keyboardType,
    TextCapitalization textCapitalization = TextCapitalization.none,
    String confirmLabel = '保存',
    String cancelLabel = '取消',
    String? clearLabel,
  }) async {
    final controller = TextEditingController(text: initialValue);
    final res = await showModalBottomSheet<String?>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            MediaQuery.viewInsetsOf(ctx).bottom + 18,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _dragHandle(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 17.5,
                        fontWeight: FontWeight.w800,
                        color: OctopusColors.ink,
                      ),
                    ),
                  ),
                  if (clearLabel != null)
                    TextButton(
                      onPressed: () {
                        CraftHaptics.selection();
                        Navigator.pop(ctx, '');
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: CraftPalette.danger,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        clearLabel,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                ],
              ),
              if (subtitle != null && subtitle.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: OctopusColors.sub,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: controller,
                autofocus: true,
                maxLines: maxLines,
                keyboardType: keyboardType,
                textCapitalization: textCapitalization,
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                  color: OctopusColors.ink,
                ),
                decoration: _inputDecoration(
                  hintText: hintText,
                  prefixText: prefixText,
                ),
                onSubmitted: maxLines == 1
                    ? (v) {
                        CraftHaptics.light();
                        Navigator.pop(ctx, v);
                      }
                    : null,
              ),
              const SizedBox(height: 18),
              _actionRow(
                ctx: ctx,
                cancelLabel: cancelLabel,
                confirmLabel: confirmLabel,
                onCancel: () {
                  CraftHaptics.selection();
                  Navigator.pop(ctx, null);
                },
                onConfirm: () {
                  CraftHaptics.light();
                  Navigator.pop(ctx, controller.text);
                },
              ),
            ],
          ),
        ),
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    return res;
  }

  /// 双输入字段底部抽屉（如真实出发/抵达时刻、邀请码+昵称）
  static Future<({String first, String second})?> showDualTextInput(
    BuildContext context, {
    required String title,
    String? subtitle,
    required String firstLabel,
    required String secondLabel,
    String firstInitial = '',
    String secondInitial = '',
    String? firstHint,
    String? secondHint,
    TextCapitalization firstCapitalization = TextCapitalization.none,
    String confirmLabel = '保存',
    String cancelLabel = '取消',
  }) async {
    final firstCtrl = TextEditingController(text: firstInitial);
    final secondCtrl = TextEditingController(text: secondInitial);
    final res = await showModalBottomSheet<({String first, String second})?>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            MediaQuery.viewInsetsOf(ctx).bottom + 18,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _dragHandle(),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w800,
                  color: OctopusColors.ink,
                ),
              ),
              if (subtitle != null && subtitle.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: OctopusColors.sub,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: firstCtrl,
                autofocus: true,
                textCapitalization: firstCapitalization,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: OctopusColors.ink),
                decoration: _inputDecoration(labelText: firstLabel, hintText: firstHint),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: secondCtrl,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: OctopusColors.ink),
                decoration: _inputDecoration(labelText: secondLabel, hintText: secondHint),
              ),
              const SizedBox(height: 18),
              _actionRow(
                ctx: ctx,
                cancelLabel: cancelLabel,
                confirmLabel: confirmLabel,
                onCancel: () {
                  CraftHaptics.selection();
                  Navigator.pop(ctx, null);
                },
                onConfirm: () {
                  CraftHaptics.light();
                  Navigator.pop(ctx, (first: firstCtrl.text, second: secondCtrl.text));
                },
              ),
            ],
          ),
        ),
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      firstCtrl.dispose();
      secondCtrl.dispose();
    });
    return res;
  }
}
