import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../design_craft/craft_sfx.dart';
import '../models/photo_entry.dart';
import '../models/trip_models.dart';
import '../providers/trip_provider.dart';
import '../services/photo_source.dart';
import '../services/storage_service.dart';
import '../utils/photo_selection.dart';
import '../widgets/gallery/photo_grid.dart';
import '../widgets/gallery/photo_viewer.dart';
import 'trip_photo_album_page.dart';

const Color _kPrimary = Color(0xFF7C6DF7);
const Color _kInk = Color(0xFF1F2430);
const Color _kSub = Color(0xFF6B7280);
const Color _kLine = Color(0xFFE7E9EF);
const Color _kBg = Color(0xFFF7F8FC);
const Color _kChipOff = Color(0xFFF1F2F7);

/// 旅行相册页（HomePage 的第 3 个 Tab）。
///
/// 三模式互斥：浏览 / 多选 / 信息列表；勾选集合跨模式保留并实时计数；
/// 「完成」把选中的真实 assetId 通过 [StorageService] 持久化。
/// 数据源可注入（测试用 FakePhotoSource），绝不编造照片 / 时间 / 地点 / 张数。
class GalleryPage extends StatefulWidget {
  const GalleryPage({
    super.key,
    this.photoSource = const DevicePhotoSource(),
    this.storage,
  });

  final PhotoSource photoSource;
  final StorageService? storage;

  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage> {
  late final StorageService _storage = widget.storage ?? StorageService();

  GalleryMode _mode = GalleryMode.browse;
  bool _loading = true;
  PhotoPermissionState _permission = PhotoPermissionState.unavailable;
  String _loadError = '';
  String _notice = '';
  List<PhotoEntry> _entries = const <PhotoEntry>[];
  Map<DateTime, List<PhotoEntry>> _groups =
      const <DateTime, List<PhotoEntry>>{};
  Set<String> _selected = <String>{};
  int _archivedCount = 0;
  int? _viewerIndex;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 首帧由 `_loading = true` 呈现加载态；本方法只负责异步计算 + 收尾 setState。
  Future<void> _load() async {
    final StorageService storage = _storage;
    PhotoPermissionState state = PhotoPermissionState.unavailable;
    String loadError = '';
    List<String> saved = const <String>[];
    List<PhotoEntry> loaded = const <PhotoEntry>[];
    try {
      await storage.init();
      saved = await storage.getSelectedPhotoIds();
      state = await widget.photoSource.permission();
      if (state == PhotoPermissionState.granted ||
          state == PhotoPermissionState.limited) {
        loaded = await widget.photoSource.load();
      }
    } catch (error) {
      // 不吞异常：把真实错误原文带到空态里，绝不降级成「没有照片」。
      loadError = error.toString();
    }

    final Map<DateTime, List<PhotoEntry>> groups = groupByDay(loaded);
    final List<PhotoEntry> flat = <PhotoEntry>[
      for (final List<PhotoEntry> day in groups.values) ...day,
    ];
    // 读回上次归档的 id；只保留当前设备相册里仍存在的，避免幽灵勾选。
    final Set<String> restored = <String>{
      for (final String id in saved)
        if (flat.any((PhotoEntry e) => e.assetId == id)) id,
    };

    if (!mounted) {
      return;
    }
    setState(() {
      _loading = false;
      _permission = state;
      _loadError = loadError;
      _groups = groups;
      _entries = flat;
      _archivedCount = saved.length;
      _selected = restored;
      _viewerIndex = null;
    });
  }

  /// 空态 / 错误态里的「重新请求授权」「重新读取」都是真实动作。
  Future<void> _retry() async {
    setState(() {
      _loading = true;
      _notice = '';
    });
    await _load();
  }

  void _setMode(GalleryMode mode) {
    CraftSfx.play(CraftSoundCue.toggle);
    setState(() {
      _mode = mode;
      _viewerIndex = null;
      _notice = '';
    });
  }

  void _toggle(String id) {
    setState(() {
      _selected = toggle(_selected, id);
      _notice = '';
    });
  }

  void _openViewer(String id) {
    final int index =
        _entries.indexWhere((PhotoEntry entry) => entry.assetId == id);
    if (index < 0) {
      return;
    }
    setState(() => _viewerIndex = index);
  }

  void _closeViewer() {
    setState(() => _viewerIndex = null);
  }

  /// 上一张 / 下一张循环（取模），索引始终落在真实 [entries] 范围内。
  VoidCallback _stepViewer(int delta) {
    return () {
      final int total = _entries.length;
      if (total == 0 || _viewerIndex == null) {
        return;
      }
      setState(() => _viewerIndex = (_viewerIndex! + delta + total) % total);
    };
  }

  /// 「完成」做真实的事：把选中 assetId 列表持久化，并回到浏览模式。
  /// 不假装已关联到任何行程地点。
  Future<void> _finish() async {
    final List<String> ids = _selected.toList()..sort();
    try {
      await _storage.init();
      await _storage.saveSelectedPhotoIds(ids);
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _notice = '归档失败：$error');
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _archivedCount = ids.length;
      _mode = GalleryMode.browse;
      _viewerIndex = null;
      _notice = ids.isEmpty
          ? '未选择照片，未归档任何内容'
          : '已归档 ${ids.length} 张照片（已保存到本地）';
    });
  }

  void _onManage() {
    switch (_mode) {
      case GalleryMode.browse:
        _setMode(GalleryMode.select);
        break;
      case GalleryMode.select:
        _setMode(GalleryMode.list);
        break;
      case GalleryMode.list:
        _finish();
        break;
    }
  }

  void _onCameraTap() {
    setState(() => _notice = '拍照入口为原型示意，暂未接入真实相机，未拍摄任何照片');
  }

  String _modeLabel(GalleryMode mode) {
    switch (mode) {
      case GalleryMode.browse:
        return '浏览';
      case GalleryMode.select:
        return '多选';
      case GalleryMode.list:
        return '信息列表';
    }
  }

  String _manageLabel() {
    switch (_mode) {
      case GalleryMode.browse:
        return '管理';
      case GalleryMode.select:
        return '信息列表';
      case GalleryMode.list:
        return '完成';
    }
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.of(context).padding.top;
    final bottomInset = _mode == GalleryMode.select ? 0.0 : 94.0;
    return ColoredBox(
      color: _kBg,
      child: Stack(
        children: <Widget>[
          Column(
            children: <Widget>[
              _buildHeader(topInset),
              _buildTripAlbumEntryBanner(),
              _buildModeBar(),
              if (_mode == GalleryMode.browse) _buildPrototypeActions(),
              if (_notice.isNotEmpty) _buildNotice(),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(bottom: _entries.isEmpty ? bottomInset : 0),
                  child: _buildBody(),
                ),
              ),
              if (_mode == GalleryMode.select) _buildTray(),
            ],
          ),
          if (_viewerIndex != null && _entries.isNotEmpty)
            Positioned.fill(
              child: PhotoViewer(
                key: const Key('photo-viewer'),
                entry: _entries[_viewerIndex!],
                index: _viewerIndex!,
                total: _entries.length,
                source: widget.photoSource,
                onClose: _closeViewer,
                onPrevious: _stepViewer(-1),
                onNext: _stepViewer(1),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTripAlbumEntryBanner() {
    // 兼容独立挂载的 widget 单测（无 TripProvider 时安全跳过，零副作用）
    final TripProvider? provider = Provider.of<TripProvider?>(context);
    if (provider == null || provider.trips.isEmpty) {
      return const SizedBox.shrink();
    }
    final Trip activeTrip = provider.currentTrip ?? provider.trips.first;
    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: InkWell(
        onTap: () {
          CraftSfx.play(CraftSoundCue.tap);
          Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => TripPhotoAlbumPage(
                trip: activeTrip,
                photoSource: widget.photoSource,
              ),
            ),
          );
        },
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFFEEECFF), Color(0xFFE6F3FF)],
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFDAD5FA)),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: _kPrimary,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.collections_bookmark_rounded, size: 15, color: Colors.white),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '小队相册 · 「${activeTrip.name}」按地点归档',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _kInk),
                ),
              ),
              const Icon(Icons.chevron_right_rounded, size: 20, color: _kPrimary),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(double topInset) {
    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: EdgeInsets.fromLTRB(18, topInset + 12, 14, 10),
      child: Row(
        children: <Widget>[
          const Expanded(
            child: Text(
              '旅行相册',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w800,
                color: _kInk,
                letterSpacing: -0.2,
              ),
            ),
          ),
          if (_archivedCount > 0)
            Container(
              margin: const EdgeInsets.only(right: 8),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFEEECFF),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                archiveLabel(_archivedCount),
                key: const Key('archive-count'),
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _kPrimary),
              ),
            ),
          TextButton(
            key: const Key('manage-button'),
            onPressed: _onManage,
            style: TextButton.styleFrom(
              foregroundColor: _kPrimary,
              backgroundColor: const Color(0xFFF3F1FF),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
            ),
            child: Text(
              _manageLabel(),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModeBar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: _kLine, width: 0.8)),
      ),
      child: Row(
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: _kChipOff,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (final GalleryMode mode in GalleryMode.values)
                  GestureDetector(
                    key: Key('mode-${mode.name}'),
                    onTap: () => _setMode(mode),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                      decoration: BoxDecoration(
                        color: _mode == mode ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(999),
                        boxShadow: _mode == mode
                            ? [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.06),
                                  blurRadius: 6,
                                  offset: const Offset(0, 2),
                                ),
                              ]
                            : null,
                      ),
                      child: Text(
                        _modeLabel(mode),
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: _mode == mode ? FontWeight.w800 : FontWeight.w600,
                          color: _mode == mode ? _kInk : _kSub,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const Spacer(),
          if (_mode != GalleryMode.browse)
            Text(
              countLabel(_selected.length),
              key: const Key('selection-count'),
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: _kPrimary),
            )
          else if (_entries.isNotEmpty)
            Text(
              '共 ${_entries.length} 张',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: _kSub),
            ),
        ],
      ),
    );
  }

  /// 拍照入口没有真实相机实现 → 明确标注「原型示意」并给诚实反馈。
  Widget _buildPrototypeActions() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
      child: Row(
        children: <Widget>[
          InkWell(
            key: const Key('camera-prototype'),
            onTap: _onCameraTap,
            borderRadius: BorderRadius.circular(999),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: _kLine),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.photo_camera_outlined, size: 14, color: _kSub),
                  SizedBox(width: 5),
                  Text(
                    '拍照（原型示意）',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: _kSub),
                  ),
                ],
              ),
            ),
          ),
          const Spacer(),
        ],
      ),
    );
  }

  Widget _buildNotice() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: const Color(0xFFF0EEFF),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        _notice,
        key: const Key('gallery-notice'),
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _kInk),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return _stateCard(
        icon: Icons.hourglass_top,
        title: '正在读取设备相册…',
        detail: '正在请求相册权限并读取照片的真实拍摄时间与尺寸。',
        spinner: true,
      );
    }
    switch (_permission) {
      case PhotoPermissionState.denied:
        return _stateCard(
          icon: Icons.lock_outline,
          title: '未获得相册访问权限',
          detail: '无法读取设备相册。请在系统设置中允许访问照片后重试。'
              '这与「设备里没有照片」是两回事。',
          actionLabel: '重新请求授权',
          onAction: _retry,
        );
      case PhotoPermissionState.unavailable:
        return _stateCard(
          icon: Icons.error_outline,
          title: '无法访问设备相册',
          detail: _loadError.isEmpty
              ? '当前环境无法调用设备相册能力。'
              : '当前环境无法调用设备相册能力：$_loadError',
          actionLabel: '重新请求授权',
          onAction: _retry,
        );
      case PhotoPermissionState.granted:
      case PhotoPermissionState.limited:
        break;
    }
    if (_loadError.isNotEmpty) {
      return _stateCard(
        icon: Icons.error_outline,
        title: '读取设备相册失败',
        detail: _loadError,
        actionLabel: '重新读取',
        onAction: _retry,
      );
    }
    if (_entries.isEmpty) {
      return _stateCard(
        icon: Icons.photo_library_outlined,
        title: '设备相册中没有可显示的照片',
        detail: '仅显示带有真实拍摄时间的照片；没有拍摄时间的资源不会被展示，'
            '也不会用占位图代替。',
        actionLabel: '重新读取',
        onAction: _retry,
      );
    }
    return PhotoGrid(
      groups: _groups,
      mode: _mode,
      selected: _selected,
      source: widget.photoSource,
      onOpen: _openViewer,
      onToggle: _toggle,
    );
  }

  Widget _stateCard({
    required IconData icon,
    required String title,
    required String detail,
    bool spinner = false,
    String? actionLabel,
    Future<void> Function()? onAction,
  }) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 26),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _kLine),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (spinner)
                const SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(icon, size: 38, color: _kPrimary),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: _kInk,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                detail,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12,
                  color: _kSub,
                  height: 1.5,
                ),
              ),
              if (actionLabel != null && onAction != null) ...<Widget>[
                const SizedBox(height: 16),
                ElevatedButton(
                  key: const Key('state-action'),
                  onPressed: onAction,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kPrimary,
                    foregroundColor: Colors.white,
                  ),
                  child: Text(actionLabel),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTray() {
    final List<PhotoEntry> selectedPhotos = _entries
        .where((PhotoEntry entry) => _selected.contains(entry.assetId))
        .toList();
    return Container(
      key: const Key('select-tray'),
      width: double.infinity,
      margin: EdgeInsets.fromLTRB(12, 4, 12, MediaQuery.of(context).padding.bottom + 88),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: _kLine),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: SizedBox(
              height: 46,
              child: selectedPhotos.isEmpty
                  ? const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '未选择照片',
                        style: TextStyle(fontSize: 11, color: _kSub),
                      ),
                    )
                  : ListView(
                      scrollDirection: Axis.horizontal,
                      children: <Widget>[
                        for (final PhotoEntry entry in selectedPhotos)
                          GestureDetector(
                            key: Key('tray-thumb-${entry.assetId}'),
                            onTap: () => _openViewer(entry.assetId),
                            child: Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: SizedBox(
                                width: 44,
                                height: 44,
                                child: PhotoThumb(
                                  source: widget.photoSource,
                                  assetId: entry.assetId,
                                  size: 120,
                                  failureLabel: '照片读取失败',
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            countLabel(_selected.length),
            key: const Key('tray-count'),
            style: const TextStyle(fontSize: 11, color: _kPrimary),
          ),
          const SizedBox(width: 6),
          ElevatedButton(
            key: const Key('tray-done'),
            onPressed: _finish,
            style: ElevatedButton.styleFrom(
              backgroundColor: _kPrimary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 14),
            ),
            child: const Text('完成', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}
