import 'package:flutter/material.dart';

import '../../theme/preview_theme.dart';

/// navy 顶栏：左返回 / 中「行程预览」/ 右依次 编辑·海报·保存（PRD Q5 推荐排布）
class PreviewTopBar extends StatelessWidget implements PreferredSizeWidget {
  final VoidCallback onBack;
  final VoidCallback? onEdit;
  final VoidCallback? onPoster;
  final VoidCallback? onSave;
  final VoidCallback? onRecalc;
  final VoidCallback? onMore;
  final bool recalculating;

  /// 标题下方的副行（如「10/1 · 3天」）。
  final String? subtitle;

  /// 顶栏标题（默认「行程预览」；建议传入真实行程名）
  final String title;

  const PreviewTopBar({
    super.key,
    required this.onBack,
    this.onEdit,
    this.onPoster,
    this.onSave,
    this.onRecalc,
    this.onMore,
    this.recalculating = false,
    this.subtitle,
    this.title = '行程预览',
  });

  @override
  Size get preferredSize =>
      Size.fromHeight(subtitle == null || subtitle!.isEmpty ? 52 : 62);

  @override
  Widget build(BuildContext context) {
    return Container(
      color: PreviewColors.navy,
      padding: EdgeInsets.only(top: MediaQuery.of(context).padding.top),
      height: preferredSize.height + MediaQuery.of(context).padding.top,
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: Colors.white),
            tooltip: '返回',
            onPressed: onBack,
          ),
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: PreviewText.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Text(
                        subtitle!,
                        style: PreviewText.statusLine.copyWith(
                          color: Colors.white70,
                          fontSize: 12.5,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (onMore != null)
            IconButton(
              icon: recalculating
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.more_horiz_rounded, size: 24, color: Colors.white),
              tooltip: '更多操作',
              onPressed: onMore,
            )
          else ...[
            if (onRecalc != null)
              IconButton(
                icon: recalculating
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.auto_fix_high_rounded, size: 18, color: Colors.white),
                tooltip: '重算交通与时刻链',
                onPressed: recalculating ? null : onRecalc,
              ),
            if (onEdit != null)
              IconButton(
                icon: const Icon(Icons.edit_outlined, size: 18, color: Colors.white),
                tooltip: '编辑行程',
                onPressed: onEdit,
              ),
            if (onPoster != null)
              IconButton(
                icon: const Icon(Icons.ios_share, size: 18, color: Colors.white),
                tooltip: '行程海报',
                onPressed: onPoster,
              ),
            if (onSave != null)
              IconButton(
                icon: const Icon(Icons.bookmark_border_rounded, size: 18, color: Colors.white),
                tooltip: '保存行程',
                onPressed: onSave,
              ),
          ],
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}
