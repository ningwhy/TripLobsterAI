import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/trip_models.dart';
import '../models/trip_photo.dart';
import '../providers/trip_provider.dart';
import '../services/api_client.dart';
import '../services/photo_source.dart';
import '../theme/app_colors.dart';
import '../utils/element_timeline_engine.dart';
import '../utils/photo_matcher.dart';

/// 小队行程相册页：按「地点/线路 × 人物（同行成员）」自动匹配、多维检索与跨设备同步管理
class TripPhotoAlbumPage extends StatefulWidget {
  final Trip trip;
  final PhotoSource photoSource;
  final String? initialLocationId;
  final String? initialTransportId;

  const TripPhotoAlbumPage({
    super.key,
    required this.trip,
    this.photoSource = const DevicePhotoSource(),
    this.initialLocationId,
    this.initialTransportId,
  });

  @override
  State<TripPhotoAlbumPage> createState() => _TripPhotoAlbumPageState();
}

enum _AlbumDimension { byLocation, byPerson, timeline }

class _TripPhotoAlbumPageState extends State<TripPhotoAlbumPage> {
  _AlbumDimension _dimension = _AlbumDimension.byLocation;
  List<TripPhoto> _photos = <TripPhoto>[];
  String? _activeMemberId;
  String? _personFilterId; // null = 全部成员
  String? _locationFilterId;
  String? _transportFilterId;
  bool _loading = true;
  bool _scanning = false;
  bool _syncing = false;
  String _statusMessage = '';

  @override
  void initState() {
    super.initState();
    _locationFilterId = widget.initialLocationId;
    _transportFilterId = widget.initialTransportId;
    _initAlbum();
  }

  Future<void> _initAlbum() async {
    final provider = context.read<TripProvider>();
    final savedPhotos = await provider.getTripPhotos(widget.trip.id);
    var activeMid = await provider.getActiveMemberId(widget.trip.id);
    if ((activeMid == null || !widget.trip.members.any((m) => m.id == activeMid)) &&
        widget.trip.members.isNotEmpty) {
      activeMid = widget.trip.members.first.id;
    }
    if (!mounted) return;
    setState(() {
      _photos = savedPhotos;
      _activeMemberId = activeMid;
      _loading = false;
    });
  }

  Member? get _activeMember {
    if (_activeMemberId == null) return null;
    for (final m in widget.trip.members) {
      if (m.id == _activeMemberId) return m;
    }
    return null;
  }

  List<TripPhoto> get _activePhotos =>
      _photos.where((p) => !p.deleted).toList()
        ..sort((a, b) => a.takenAt.compareTo(b.takenAt));

  /// 扫描本机相册：提取行程日期范围内的照片 → 按 GPS / 日程时段自动归入地点 → 绑定当前拍摄成员
  Future<void> _scanAndMatchLocalPhotos() async {
    if (_scanning) return;
    setState(() {
      _scanning = true;
      _statusMessage = '';
    });

    try {
      final perm = await widget.photoSource.permission();
      if (perm != PhotoPermissionState.granted && perm != PhotoPermissionState.limited) {
        if (!mounted) return;
        setState(() {
          _scanning = false;
          _statusMessage = '未获得相册权限，请在系统设置中允许访问照片后再试';
        });
        return;
      }

      final entries = await widget.photoSource.load();
      final existingMap = <String, TripPhoto>{
        for (final p in _photos) p.photoId: p,
      };

      // 两阶段协同匹配：
      // 1) 首轮匹配：GPS 定位的照片精准钉入站点
      var matched = PhotoMatcher.matchEntriesToTrip(
        trip: widget.trip,
        entries: entries,
        uploader: _activeMember,
        existingByPhotoId: existingMap,
      );
      // 2) 无定位权限辅助：用已匹配照片的 EXIF 时间反推站点真实到达/离开时间，并闭合相邻线
      final backfill = ElementTimelineEngine.backfillActualTimesFromPhotos(widget.trip, matched);
      if (backfill.hasUpdates) {
        // 3) 用新补全的真实时间窗重跑第二轮匹配，让无 GPS 照片与沿途线照片精准归位
        matched = PhotoMatcher.matchEntriesToTrip(
          trip: widget.trip,
          entries: entries,
          uploader: _activeMember,
          existingByPhotoId: existingMap,
        );
      }

      // 生成轻量缩略图（≤64KB）供小队成员跨设备同步预览
      final enriched = <TripPhoto>[];
      for (final p in matched) {
        if (p.thumbBase64 != null && p.thumbBase64!.isNotEmpty) {
          enriched.add(p);
          continue;
        }
        String? b64;
        if (p.localAssetId != null) {
          try {
            final bytes = await widget.photoSource.thumbnail(p.localAssetId!, size: 180);
            if (bytes != null && bytes.length <= 62000) {
              b64 = base64Encode(bytes);
            }
          } catch (_) {}
        }
        enriched.add(b64 == null ? p : p.copyWith(thumbBase64: b64));
      }

      // 合并保留其他小队成员已同步过来的远端照片
      final mergedById = <String, TripPhoto>{for (final p in _photos) p.photoId: p};
      for (final p in enriched) {
        mergedById[p.photoId] = p;
      }
      final finalPhotos = mergedById.values.toList()
        ..sort((a, b) => a.takenAt.compareTo(b.takenAt));

      if (!mounted) return;
      await context.read<TripProvider>().saveTripPhotosAndSyncCounts(widget.trip, finalPhotos);
      if (!mounted) return;

      final matchedSpotCount = enriched.where((p) => p.hasMatchedElement).length;
      final backfillHint = backfill.hasUpdates ? '，并辅助反推了 ${backfill.updatedPoints} 个站点的真实时间' : '';
      setState(() {
        _photos = finalPhotos;
        _statusMessage = enriched.isEmpty
            ? '本机相册在行程日期（${DateFormat('M/d').format(widget.trip.startDate)}-${DateFormat('M/d').format(widget.trip.endDate)}）内没有找到照片'
            : '已扫描匹配本机 ${enriched.length} 张行程照片（$matchedSpotCount 张命中点/线元素$backfillHint）';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusMessage = '扫描相册失败：$e');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _syncWithGroup() async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _statusMessage = '';
    });
    final provider = context.read<TripProvider>();
    try {
      final err = await provider.syncTripPhotos(widget.trip);
      final latest = await provider.getTripPhotos(widget.trip.id);
      if (!mounted) return;
      setState(() {
        _photos = latest;
        _statusMessage = err ?? '小队相册已与云端同步（共 ${_activePhotos.length} 张）';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusMessage = '同步失败：$e');
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _activePhotos;

    return Scaffold(
      backgroundColor: AppColors.cardPlain,
      appBar: AppBar(
        title: const Text('小队相册 · 地点×人物'),
        actions: [
          TextButton.icon(
            onPressed: _syncing ? null : _syncWithGroup,
            icon: _syncing
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.cloud_sync_outlined, size: 17, color: AppColors.primary),
            label: const Text('小队同步', style: TextStyle(fontSize: 12.5, color: AppColors.primary)),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                _buildControlHeader(active.length),
                if (_statusMessage.isNotEmpty)
                  Container(
                    width: double.infinity,
                    color: AppColors.primarySoft,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                    child: Text(
                      _statusMessage,
                      style: const TextStyle(fontSize: 11.5, color: AppColors.primaryInk),
                    ),
                  ),
                _buildDimensionSwitch(),
                if (_dimension == _AlbumDimension.byPerson) _buildPersonFilterBar(active),
                if (_dimension == _AlbumDimension.byLocation && (_locationFilterId != null || _transportFilterId != null))
                  _buildLocationFilterChip(),
                Expanded(
                  child: active.isEmpty ? _buildEmptyState() : _buildAlbumBody(active),
                ),
              ],
            ),
    );
  }

  Widget _buildControlHeader(int totalCount) {
    final member = _activeMember;
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Row(
        children: [
          InkWell(
            onTap: _pickActiveMemberIdentity,
            borderRadius: BorderRadius.circular(20),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.cardPlain,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.cardLine),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.person_pin_circle_outlined, size: 16, color: AppColors.primary),
                  const SizedBox(width: 4),
                  Text(
                    member != null ? '我是：${member.name}' : '设置我的成员身份',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                  ),
                  const Icon(Icons.arrow_drop_down, size: 16, color: AppColors.textSub),
                ],
              ),
            ),
          ),
          const Spacer(),
          ElevatedButton.icon(
            onPressed: _scanning ? null : _scanAndMatchLocalPhotos,
            icon: _scanning
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.auto_awesome_motion_rounded, size: 16),
            label: Text(_scanning ? '匹配中…' : '扫描匹配本机 ($totalCount)', style: const TextStyle(fontSize: 12)),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDimensionSwitch() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: SegmentedButton<_AlbumDimension>(
        segments: const [
          ButtonSegment(
            value: _AlbumDimension.byLocation,
            label: Text('按地点', style: TextStyle(fontSize: 12.5)),
            icon: Icon(Icons.place_outlined, size: 16),
          ),
          ButtonSegment(
            value: _AlbumDimension.byPerson,
            label: Text('按人物', style: TextStyle(fontSize: 12.5)),
            icon: Icon(Icons.people_outline, size: 16),
          ),
          ButtonSegment(
            value: _AlbumDimension.timeline,
            label: Text('时间流', style: TextStyle(fontSize: 12.5)),
            icon: Icon(Icons.schedule_rounded, size: 16),
          ),
        ],
        selected: {_dimension},
        onSelectionChanged: (s) => setState(() => _dimension = s.first),
      ),
    );
  }

  Widget _buildPersonFilterBar(List<TripPhoto> active) {
    final buckets = PhotoMatcher.groupByPerson(widget.trip, active);
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text('全部 (${active.length})', style: const TextStyle(fontSize: 12)),
              selected: _personFilterId == null,
              selectedColor: AppColors.primarySoft,
              onSelected: (_) => setState(() => _personFilterId = null),
            ),
          ),
          for (final b in buckets)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text('${b.memberName} (${b.photos.length})', style: const TextStyle(fontSize: 12)),
                selected: _personFilterId == (b.memberId ?? '__untagged__'),
                selectedColor: AppColors.primarySoft,
                onSelected: (_) => setState(() {
                  _personFilterId = b.memberId ?? '__untagged__';
                }),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildLocationFilterChip() {
    String? label;
    if (_transportFilterId != null) {
      for (final l in widget.trip.allLocations) {
        if (l.transport?.id == _transportFilterId) {
          label = '${l.transport!.displayName} → ${l.name}';
          break;
        }
      }
    } else if (_locationFilterId != null) {
      for (final l in widget.trip.allLocations) {
        if (l.id == _locationFilterId) {
          label = l.name;
          break;
        }
      }
    }
    if (label == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: InputChip(
          label: Text('当前仅看：$label', style: const TextStyle(fontSize: 12)),
          backgroundColor: AppColors.primarySoft,
          onDeleted: () => setState(() {
            _locationFilterId = null;
            _transportFilterId = null;
          }),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.cardLine),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.collections_bookmark_outlined, size: 42, color: AppColors.primary),
              const SizedBox(height: 12),
              const Text(
                '按「地点 × 同行人物」智能整理小队照片',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                '点击上方「扫描匹配本机」，系统会自动按拍摄 GPS 与行程时刻表把照片归入各个景点/餐厅/酒店，'
                '你还可以标记照片中的同行人并与小队成员一键同步。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: AppColors.textSub, height: 1.5),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _scanAndMatchLocalPhotos,
                icon: const Icon(Icons.photo_library_outlined, size: 18),
                label: const Text('扫描本机行程照片'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAlbumBody(List<TripPhoto> active) {
    if (_dimension == _AlbumDimension.byLocation) {
      var buckets = PhotoMatcher.groupByLocation(widget.trip, active);
      if (_transportFilterId != null) {
        buckets = buckets.where((b) => b.transportId == _transportFilterId).toList();
      } else if (_locationFilterId != null) {
        buckets = buckets.where((b) => b.locationId == _locationFilterId).toList();
      }
      if (buckets.isEmpty) {
        return const Center(child: Text('该元素暂未关联照片', style: TextStyle(color: AppColors.textSub)));
      }
      return ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
        itemCount: buckets.length,
        itemBuilder: (_, i) {
          final b = buckets[i];
          return _buildBucketCard(
            icon: b.isLineElement
                ? Icons.route_rounded
                : (b.isUnassigned ? Icons.explore_outlined : Icons.place_rounded),
            title: '${b.title} (${b.photos.length}张)',
            subtitle: b.subtitle,
            photos: b.photos,
          );
        },
      );
    }

    if (_dimension == _AlbumDimension.byPerson) {
      var buckets = PhotoMatcher.groupByPerson(widget.trip, active);
      if (_personFilterId != null) {
        buckets = buckets
            .where((b) => (b.memberId ?? '__untagged__') == _personFilterId)
            .toList();
      }
      buckets = buckets.where((b) => b.photos.isNotEmpty).toList();
      if (buckets.isEmpty) {
        return const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text('该成员名下暂无关联照片，点击任意照片即可标记出镜人物', textAlign: TextAlign.center, style: TextStyle(color: AppColors.textSub)),
          ),
        );
      }
      return ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
        itemCount: buckets.length,
        itemBuilder: (_, i) {
          final b = buckets[i];
          final sub = b.isUntagged
              ? '点击照片可标记出镜成员'
              : '出镜 ${b.taggedCount} 张 · 拍摄上传 ${b.shotCount} 张';
          return _buildBucketCard(
            icon: Icons.person_outline_rounded,
            title: '${b.memberName} (${b.photos.length}张)',
            subtitle: sub,
            photos: b.photos,
          );
        },
      );
    }

    // 时间流视图
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
      ),
      itemCount: active.length,
      itemBuilder: (_, i) => _buildPhotoTile(active[i]),
    );
  }

  Widget _buildBucketCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required List<TripPhoto> photos,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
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
              Icon(icon, size: 18, color: AppColors.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(subtitle, style: const TextStyle(fontSize: 11.5, color: AppColors.textSub)),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
            ),
            itemCount: photos.length,
            itemBuilder: (_, i) => _buildPhotoTile(photos[i]),
          ),
        ],
      ),
    );
  }

  Widget _buildPhotoTile(TripPhoto photo) {
    final memberNames = widget.trip.members
        .where((m) => photo.peopleMemberIds.contains(m.id))
        .map((m) => m.name)
        .toList();

    return GestureDetector(
      onTap: () => _openPhotoTagSheet(photo),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _TripPhotoImage(photo: photo, photoSource: widget.photoSource),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(5, 8, 5, 4),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Color(0xAA000000), Colors.transparent],
                  ),
                ),
                child: Text(
                  [
                    if (photo.locationName != null && photo.locationName!.isNotEmpty) photo.locationName!,
                    if (memberNames.isNotEmpty) memberNames.join('·'),
                  ].isEmpty
                      ? DateFormat('MM-dd HH:mm').format(photo.takenAt)
                      : [
                          if (photo.locationName != null && photo.locationName!.isNotEmpty) photo.locationName!,
                          if (memberNames.isNotEmpty) memberNames.join('·'),
                        ].join(' | '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w500),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickActiveMemberIdentity() async {
    String newName = '';
    final chosen = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).viewInsets.bottom + 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('选择本机代表的同行成员', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            const Text('本机扫描上传的照片将默认归入该成员拍摄', style: TextStyle(fontSize: 12, color: AppColors.textSub)),
            const SizedBox(height: 10),
            for (final m in widget.trip.members)
              ListTile(
                dense: true,
                leading: CircleAvatar(
                  radius: 15,
                  backgroundColor: AppColors.primary,
                  child: Text(m.name.isNotEmpty ? m.name[0] : '?', style: const TextStyle(color: Colors.white, fontSize: 12)),
                ),
                title: Text(m.name),
                trailing: m.id == _activeMemberId ? const Icon(Icons.check, color: AppColors.primary) : null,
                onTap: () => Navigator.pop(ctx, m.id),
              ),
            const Divider(),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    decoration: const InputDecoration(hintText: '快速新增同行人昵称（如：爸爸 / 小明）', isDense: true),
                    onChanged: (v) => newName = v,
                  ),
                ),
                TextButton(
                  onPressed: () async {
                    final t = newName.trim();
                    if (t.isEmpty) return;
                    final m = Member(
                      name: t,
                      role: widget.trip.members.isEmpty ? MemberRole.admin : MemberRole.member,
                    );
                    widget.trip.members = [...widget.trip.members, m];
                    await context.read<TripProvider>().updateTrip(widget.trip);
                    if (ctx.mounted) Navigator.pop(ctx, m.id);
                  },
                  child: const Text('新增并选定'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    await context.read<TripProvider>().setActiveMemberId(widget.trip.id, chosen);
    if (mounted) setState(() => _activeMemberId = chosen);
  }

  Future<void> _openPhotoTagSheet(TripPhoto photo) async {
    String? selLocId = photo.locationId;
    String? selLocName = photo.locationName;
    int? selDayNum = photo.dayNumber;
    String matchSrc = photo.matchSource ?? PhotoMatchSource.dayOnly;
    final peopleSet = Set<String>.from(photo.peopleMemberIds);
    final captionCtrl = TextEditingController(text: photo.caption);

    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          return Padding(
            padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).viewInsets.bottom + 16),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SizedBox(
                        width: 68,
                        height: 68,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: _TripPhotoImage(photo: photo, photoSource: widget.photoSource),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              DateFormat('yyyy-MM-dd HH:mm').format(photo.takenAt),
                              style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '匹配方式：${PhotoMatchSource.labelOf(matchSrc)}'
                              '${photo.uploaderName != null ? ' · 拍摄：${photo.uploaderName}' : ''}',
                              style: const TextStyle(fontSize: 11.5, color: AppColors.textSub),
                            ),
                            if (photo.hasGps)
                              Text(
                                'GPS: ${photo.latitude!.toStringAsFixed(4)}, ${photo.longitude!.toStringAsFixed(4)}',
                                style: const TextStyle(fontSize: 11, color: AppColors.textSub),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text('📍 归属行程地点', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String?>(
                    value: widget.trip.allLocations.any((l) => l.id == selLocId) ? selLocId : null,
                    isExpanded: true,
                    decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('旅途随拍（不绑定具体站点）', style: TextStyle(fontSize: 13)),
                      ),
                      for (final d in widget.trip.days)
                        for (final l in d.locations)
                          DropdownMenuItem<String?>(
                            value: l.id,
                            child: Text('Day ${d.dayNumber} · ${l.name}', style: const TextStyle(fontSize: 13)),
                          ),
                    ],
                    onChanged: (val) => setSheet(() {
                      selLocId = val;
                      matchSrc = PhotoMatchSource.manual;
                      if (val == null) {
                        selLocName = null;
                      } else {
                        for (final d in widget.trip.days) {
                          for (final l in d.locations) {
                            if (l.id == val) {
                              selLocName = l.name;
                              selDayNum = d.dayNumber;
                            }
                          }
                        }
                      }
                    }),
                  ),
                  const SizedBox(height: 14),
                  const Text('👥 照片中的同行人物（可多选）', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  if (widget.trip.members.isEmpty)
                    const Text('当前行程还没有添加同行成员，可在上方「设置我的成员身份」或成员管理页添加', style: TextStyle(fontSize: 12, color: AppColors.textSub))
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final m in widget.trip.members)
                          FilterChip(
                            label: Text(m.name, style: const TextStyle(fontSize: 12)),
                            selected: peopleSet.contains(m.id),
                            selectedColor: AppColors.primarySoft,
                            checkmarkColor: AppColors.primary,
                            onSelected: (v) => setSheet(() {
                              if (v) {
                                peopleSet.add(m.id);
                              } else {
                                peopleSet.remove(m.id);
                              }
                            }),
                          ),
                      ],
                    ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: captionCtrl,
                    decoration: const InputDecoration(
                      labelText: '照片说明 / 故事备注',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      TextButton.icon(
                        onPressed: () => Navigator.pop(ctx, 'delete'),
                        icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                        label: const Text('移出相册', style: TextStyle(color: Colors.red)),
                      ),
                      const Spacer(),
                      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: () => Navigator.pop(ctx, 'save'),
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
                        child: const Text('保存归类'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    final nextCaption = captionCtrl.text.trim();
    captionCtrl.dispose();
    if (action == null || !mounted) return;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final provider = context.read<TripProvider>();

    if (action == 'delete') {
      final updatedList = _photos
          .map((p) => p.photoId == photo.photoId ? p.copyWith(deleted: true, updatedAt: nowMs) : p)
          .toList();
      await provider.saveTripPhotosAndSyncCounts(widget.trip, updatedList);
      try {
        if (await ApiClient.token != null) {
          await ApiClient.deleteTripPhotoRemote(widget.trip.id, photo.photoId);
        }
      } catch (_) {}
      if (mounted) setState(() => _photos = updatedList);
      return;
    }

    if (action == 'save') {
      final updatedPhoto = photo.copyWith(
        locationId: selLocId,
        clearLocation: selLocId == null,
        locationName: selLocName,
        dayNumber: selDayNum,
        matchSource: matchSrc,
        peopleMemberIds: peopleSet.toList(),
        caption: nextCaption,
        updatedAt: nowMs,
      );
      final updatedList = _photos
          .map((p) => p.photoId == photo.photoId ? updatedPhoto : p)
          .toList();
      await provider.saveTripPhotosAndSyncCounts(widget.trip, updatedList);
      try {
        if (await ApiClient.token != null) {
          await ApiClient.patchTripPhoto(widget.trip.id, photo.photoId, {
            'locationId': updatedPhoto.locationId,
            'locationName': updatedPhoto.locationName,
            'dayNumber': updatedPhoto.dayNumber,
            'matchSource': updatedPhoto.matchSource,
            'peopleMemberIds': updatedPhoto.peopleMemberIds,
            'caption': updatedPhoto.caption,
          });
        }
      } catch (_) {}
      if (mounted) setState(() => _photos = updatedList);
    }
  }
}

/// 智能缩略图渲染器：本机存在原图时走 `PhotoSource` 读取高清缩略图；否则解码队友同步的 `thumbBase64`
class _TripPhotoImage extends StatelessWidget {
  final TripPhoto photo;
  final PhotoSource photoSource;

  const _TripPhotoImage({
    required this.photo,
    required this.photoSource,
  });

  @override
  Widget build(BuildContext context) {
    final remoteBytes = photo.decodeThumbBytes();
    if (photo.localAssetId == null || photo.localAssetId!.isEmpty) {
      if (remoteBytes != null) {
        return Image.memory(remoteBytes, fit: BoxFit.cover);
      }
      return _fallbackBox('队友照片');
    }

    return FutureBuilder<Uint8List?>(
      future: photoSource.thumbnail(photo.localAssetId!, size: 260),
      builder: (context, snap) {
        if (snap.hasData && snap.data != null) {
          return Image.memory(snap.data!, fit: BoxFit.cover);
        }
        if (remoteBytes != null) {
          return Image.memory(remoteBytes, fit: BoxFit.cover);
        }
        if (snap.connectionState == ConnectionState.waiting) {
          return const ColoredBox(
            color: Color(0xFFEDEFF5),
            child: Center(child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.5))),
          );
        }
        return _fallbackBox('无法读取');
      },
    );
  }

  Widget _fallbackBox(String label) {
    return ColoredBox(
      color: const Color(0xFFEDEFF5),
      child: Center(
        child: Text(label, style: const TextStyle(fontSize: 10.5, color: AppColors.textSub)),
      ),
    );
  }
}
