import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/app_config.dart';
import '../design_craft/craft_motion_primitives.dart';
import '../design_craft/craft_sfx.dart';
import '../providers/trip_provider.dart';
import '../services/api_client.dart';
import '../theme/octopus_theme.dart';

/// 云端同步与账号设置页（现代 iOS 分组卡片版）
class CloudSettingsPage extends StatefulWidget {
  const CloudSettingsPage({super.key});

  @override
  State<CloudSettingsPage> createState() => _CloudSettingsPageState();
}

class _CloudSettingsPageState extends State<CloudSettingsPage> {
  final _serverController = TextEditingController();
  final _userController = TextEditingController();
  final _passController = TextEditingController();
  bool _isRegister = false;
  bool _busy = false;
  String? _message;
  bool _messageIsError = false;

  @override
  void initState() {
    super.initState();
    _serverController.text = AppConfig.serverBaseUrl;
  }

  @override
  void dispose() {
    _serverController.dispose();
    _userController.dispose();
    _passController.dispose();
    super.dispose();
  }

  void _showMsg(String msg, {bool isError = false}) {
    setState(() {
      _message = msg;
      _messageIsError = isError;
    });
  }

  Future<void> _saveServer() async {
    CraftSfx.play(CraftSoundCue.tap);
    await AppConfig.setServerBaseUrl(_serverController.text);
    final ok = await ApiClient.health();
    if (!mounted) return;
    if (ok) CraftSfx.play(CraftSoundCue.success);
    _showMsg(ok ? '服务器连接成功' : '无法连接该服务器，请检查地址和网络', isError: !ok);
  }

  Future<void> _auth() async {
    final user = _userController.text.trim();
    final pass = _passController.text;
    if (user.isEmpty || pass.isEmpty) {
      _showMsg('请输入用户名和密码', isError: true);
      return;
    }
    // 必须在第一个 await 之前捕获 TripProvider，防止页面提前 pop 时 context 失效
    final provider = context.read<TripProvider>();
    setState(() => _busy = true);
    try {
      if (_isRegister) {
        await ApiClient.register(user, pass);
      } else {
        await ApiClient.login(user, pass);
      }
      if (!mounted) return;
      _showMsg(_isRegister ? '注册成功，正在同步…' : '登录成功，正在同步…');
      final err = await provider.syncNow();
      if (!mounted) return;
      if (err == null) CraftSfx.play(CraftSoundCue.success);
      _showMsg(err ?? '已同步完成', isError: err != null);
    } on ApiException catch (e) {
      if (!mounted) return;
      _showMsg(e.message, isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sync() async {
    CraftSfx.play(CraftSoundCue.tap);
    final provider = context.read<TripProvider>();
    final err = await provider.syncNow();
    if (!mounted) return;
    if (err == null) CraftSfx.play(CraftSoundCue.success);
    _showMsg(err ?? '同步完成', isError: err != null);
  }

  Future<void> _logout() async {
    CraftSfx.play(CraftSoundCue.toggle);
    await ApiClient.clearSession();
    if (!mounted) return;
    _showMsg('已退出登录（本地数据已保留）');
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OctopusColors.cardPlain,
      appBar: AppBar(
        title: const Text(
          '云端同步与账号',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        actions: [
          FutureBuilder<String?>(
            future: ApiClient.token,
            builder: (context, snap) {
              if (snap.data == null) return const SizedBox.shrink();
              return TextButton(
                onPressed: _logout,
                child: const Text(
                  '退出',
                  style: TextStyle(color: OctopusColors.cardRed, fontWeight: FontWeight.w700),
                ),
              );
            },
          ),
        ],
      ),
      body: Consumer<TripProvider>(
        builder: (context, provider, _) {
          return ListView(
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
            children: [
              FutureBuilder<String?>(
                future: ApiClient.username,
                builder: (context, snap) {
                  final loggedIn = snap.data != null && snap.connectionState == ConnectionState.done;
                  if (loggedIn) {
                    return _buildLoggedInCard(snap.data!, provider);
                  }
                  return _buildAuthCard();
                },
              ),
              if (_message != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  decoration: BoxDecoration(
                    color: _messageIsError ? const Color(0xFFFFEFF1) : const Color(0xFFE8F8F0),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _messageIsError
                          ? OctopusColors.cardRed.withValues(alpha: 0.3)
                          : OctopusColors.cardGreen.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _messageIsError ? Icons.error_outline_rounded : Icons.check_circle_rounded,
                        size: 18,
                        color: _messageIsError ? OctopusColors.cardRed : const Color(0xFF1B8F5E),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _message!,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: _messageIsError ? const Color(0xFFB42336) : const Color(0xFF145C3C),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              // 高级：自定义服务器地址（默认收起，保持界面清爽）
              Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: OctopusColors.cardLine),
                ),
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(20),
                  clipBehavior: Clip.antiAlias,
                  child: ExpansionTile(
                    shape: const Border(),
                    collapsedShape: const Border(),
                    leading: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: OctopusColors.primarySoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.dns_outlined, size: 18, color: OctopusColors.primary),
                    ),
                    title: const Text(
                      '高级：自定义服务器地址',
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: OctopusColors.ink),
                    ),
                    subtitle: Text(
                      AppConfig.serverBaseUrl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: OctopusColors.sub),
                    ),
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: Row(
                          children: [
                            Expanded(
                              child: _softTextField(
                                controller: _serverController,
                                hintText: 'https://trip.yan.pub',
                                keyboardType: TextInputType.url,
                              ),
                            ),
                            const SizedBox(width: 10),
                            ElevatedButton(
                              onPressed: _saveServer,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: OctopusColors.primary,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                              child: const Text('测试保存', style: TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildLoggedInCard(String username, TripProvider provider) {
    final syncLabel = provider.lastSyncAt > 0
        ? '上次同步 ${DateFormat('MM/dd HH:mm').format(DateTime.fromMillisecondsSinceEpoch(provider.lastSyncAt))}'
        : '尚未同步';
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1A1640), Color(0xFF4B3ED4)],
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: OctopusColors.primary.withValues(alpha: 0.25),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 54,
                height: 54,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
                ),
                child: const Text('🐙', style: TextStyle(fontSize: 28)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      username,
                      style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      syncLabel,
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.72), fontSize: 12.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          JellyTap(
            onTap: provider.isSyncing ? null : _sync,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 13),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
              ),
              child: provider.isSyncing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2.2, color: OctopusColors.primary),
                    )
                  : const Text(
                      '立即同步云端行程',
                      style: TextStyle(
                        color: OctopusColors.primaryInk,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAuthCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: OctopusColors.cardLine),
        boxShadow: [
          BoxShadow(
            color: OctopusColors.ink.withValues(alpha: 0.04),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '开启跨设备云同步',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: OctopusColors.ink),
          ),
          const SizedBox(height: 4),
          const Text(
            '登录后自动备份行程，并支持小队邀请共享与协同相册。',
            style: TextStyle(fontSize: 13, color: OctopusColors.sub, height: 1.4),
          ),
          const SizedBox(height: 16),
          // 分段切换器
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F5FA),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                _authTab('登录账号', !_isRegister, () => setState(() => _isRegister = false)),
                _authTab('注册新账号', _isRegister, () => setState(() => _isRegister = true)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _softTextField(
            controller: _userController,
            hintText: '用户名',
            prefixIcon: Icons.person_outline_rounded,
          ),
          const SizedBox(height: 12),
          _softTextField(
            controller: _passController,
            hintText: '密码（至少 6 位）',
            prefixIcon: Icons.lock_outline_rounded,
            obscureText: true,
          ),
          const SizedBox(height: 18),
          JellyTap(
            onTap: _busy ? null : _auth,
            child: Container(
              height: 50,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [OctopusColors.primary, OctopusColors.primaryDeep],
                ),
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: OctopusColors.primary.withValues(alpha: 0.3),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                    )
                  : Text(
                      _isRegister ? '注册并同步' : '登录并同步',
                      style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w800),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _authTab(String label, bool active, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: () {
          CraftSfx.play(CraftSoundCue.toggle);
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 9),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
            boxShadow: active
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
            label,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: active ? FontWeight.w800 : FontWeight.w600,
              color: active ? OctopusColors.ink : OctopusColors.sub,
            ),
          ),
        ),
      ),
    );
  }

  Widget _softTextField({
    required TextEditingController controller,
    required String hintText,
    IconData? prefixIcon,
    bool obscureText = false,
    TextInputType? keyboardType,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscureText,
      keyboardType: keyboardType,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: OctopusColors.ink),
      decoration: InputDecoration(
        hintText: hintText,
        hintStyle: const TextStyle(color: OctopusColors.dim, fontWeight: FontWeight.w500),
        prefixIcon: prefixIcon != null ? Icon(prefixIcon, size: 20, color: OctopusColors.sub) : null,
        filled: true,
        fillColor: const Color(0xFFF3F5FA),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: OctopusColors.primary, width: 1.6),
        ),
      ),
    );
  }
}
