import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 语义化 UI 微音效目录（零外部 mp3 资源，全内存程序化波形合成）
///
/// 对齐开源微音效体系（uisfx / soundcn）的交互分类，每条时长 7~240ms。
enum CraftSoundCue {
  /// 7ms 温润哑光微击声（普通点击）
  tap,

  /// 28ms 清脆双音拨片声（分段器 / 开关切换）
  toggle,

  /// 42ms 水滴分离扫频声（液态融合展开/收起）
  pop,

  /// 110ms 柔和空气泛音膨胀声（灵动岛变形 / 空间折叠 / 径向转场）
  morph,

  /// 70ms 丝滑卡片拨动声（层叠卡片滑动）
  swipe,

  /// 135ms 晶尘消散高频泛音（粒子消散移除）
  dissolve,

  /// 240ms 五声音阶玻璃马林巴三和弦（打卡完成 / AI 规划成功）
  success,

  /// 170ms Flighty 式克制双低音脉冲（延误 / 赶车预警）
  warning,
}

extension CraftSoundCueMeta on CraftSoundCue {
  String get label => switch (this) {
        CraftSoundCue.tap => '微击',
        CraftSoundCue.toggle => '拨片',
        CraftSoundCue.pop => '水滴',
        CraftSoundCue.morph => '膨胀',
        CraftSoundCue.swipe => '掠卡',
        CraftSoundCue.dissolve => '消散',
        CraftSoundCue.success => '和弦',
        CraftSoundCue.warning => '警示',
      };

  String get spec => switch (this) {
        CraftSoundCue.tap => '7ms · 哑光脉冲',
        CraftSoundCue.toggle => '28ms · 双音拨片',
        CraftSoundCue.pop => '42ms · 420→115Hz',
        CraftSoundCue.morph => '110ms · 空气泛音',
        CraftSoundCue.swipe => '70ms · 带通掠声',
        CraftSoundCue.dissolve => '135ms · 晶尘衰减',
        CraftSoundCue.success => '240ms · C5-E5-A5',
        CraftSoundCue.warning => '170ms · G4→D4',
      };
}

/// 纯 Dart 内存 PCM/WAV 程序化波形合成器（零资源文件、零第三方依赖）
class CraftWaveSynthesizer {
  CraftWaveSynthesizer._();

  static const int sampleRate = 44100;
  static final Map<CraftSoundCue, Uint8List> _cache = {};

  /// 获取（并缓存）指定语义音效的标准 16-bit 单声道 WAV 字节流
  static Uint8List wavFor(CraftSoundCue cue) {
    return _cache.putIfAbsent(cue, () => _encodeWav(_synthesizeSamples(cue)));
  }

  static Float64List _synthesizeSamples(CraftSoundCue cue) {
    switch (cue) {
      case CraftSoundCue.tap:
        return _synthTap();
      case CraftSoundCue.toggle:
        return _synthToggle();
      case CraftSoundCue.pop:
        return _synthPop();
      case CraftSoundCue.morph:
        return _synthMorph();
      case CraftSoundCue.swipe:
        return _synthSwipe();
      case CraftSoundCue.dissolve:
        return _synthDissolve();
      case CraftSoundCue.success:
        return _synthSuccess();
      case CraftSoundCue.warning:
        return _synthWarning();
    }
  }

  static Float64List _buffer(double seconds) {
    final len = math.max(1, (sampleRate * seconds).round());
    return Float64List(len);
  }

  static Float64List _synthTap() {
    final out = _buffer(0.012);
    for (var i = 0; i < out.length; i++) {
      final t = i / sampleRate;
      final env = math.exp(-t * 480.0);
      final body = math.sin(2 * math.pi * (920.0 - 460.0 * (t / 0.012)) * t);
      out[i] = body * env * 0.45;
    }
    return _applyTailFade(out, 24);
  }

  static Float64List _synthToggle() {
    final out = _buffer(0.036);
    for (var i = 0; i < out.length; i++) {
      final t = i / sampleRate;
      if (t < 0.016) {
        final env = math.exp(-t * 220.0);
        out[i] = math.sin(2 * math.pi * 660.0 * t) * env * 0.36;
      } else {
        final dt = t - 0.016;
        final env = math.exp(-dt * 200.0);
        out[i] = math.sin(2 * math.pi * 990.0 * dt) * env * 0.42;
      }
    }
    return _applyTailFade(out, 40);
  }

  static Float64List _synthPop() {
    final out = _buffer(0.048);
    var phase = 0.0;
    for (var i = 0; i < out.length; i++) {
      final t = i / sampleRate;
      final u = t / 0.048;
      // 指数下滑模拟水滴分离气泡音
      final freq = 420.0 * math.pow(115.0 / 420.0, u).toDouble();
      phase += 2 * math.pi * freq / sampleRate;
      final env = math.sin(math.min(1.0, u * 6.0) * math.pi * 0.5) * math.exp(-t * 78.0);
      out[i] = math.sin(phase) * env * 0.52;
    }
    return _applyTailFade(out, 48);
  }

  static Float64List _synthMorph() {
    final out = _buffer(0.118);
    var phase = 0.0;
    final rng = math.Random(17);
    var lp = 0.0;
    for (var i = 0; i < out.length; i++) {
      final t = i / sampleRate;
      final u = t / 0.118;
      final freq = 260.0 + 280.0 * u;
      phase += 2 * math.pi * freq / sampleRate;
      final env = math.sin(u * math.pi);
      final noise = rng.nextDouble() * 2 - 1;
      lp += 0.08 * (noise - lp);
      out[i] = (math.sin(phase) * 0.24 + lp * 0.16) * env;
    }
    return _applyTailFade(out, 64);
  }

  static Float64List _synthSwipe() {
    final out = _buffer(0.075);
    final rng = math.Random(42);
    var lp1 = 0.0;
    var lp2 = 0.0;
    for (var i = 0; i < out.length; i++) {
      final t = i / sampleRate;
      final u = t / 0.075;
      final white = rng.nextDouble() * 2 - 1;
      final cutoff = 0.06 + 0.28 * u;
      lp1 += cutoff * (white - lp1);
      lp2 += 0.03 * (lp1 - lp2);
      final band = lp1 - lp2;
      final env = math.sin(u * math.pi);
      out[i] = band * env * 0.72;
    }
    return _applyTailFade(out, 64);
  }

  static Float64List _synthDissolve() {
    final out = _buffer(0.140);
    final rng = math.Random(88);
    const freqs = [1180.0, 1520.0, 1980.0, 2460.0];
    for (var i = 0; i < out.length; i++) {
      final t = i / sampleRate;
      final u = t / 0.140;
      var shimmer = 0.0;
      for (var k = 0; k < freqs.length; k++) {
        final f = freqs[k] * (1.0 + 0.12 * u);
        shimmer += math.sin(2 * math.pi * f * t + k * 0.9) * math.exp(-t * (22.0 + k * 5.0));
      }
      final air = (rng.nextDouble() * 2 - 1) * math.exp(-t * 32.0) * 0.09;
      final attack = math.min(1.0, t / 0.008);
      out[i] = (shimmer * 0.095 + air) * attack;
    }
    return _applyTailFade(out, 96);
  }

  static Float64List _synthSuccess() {
    // 五声音阶柔和玻璃马林巴三和弦：C5(523.25) -> E5(659.25) -> A5(880.0)
    final out = _buffer(0.280);
    const notes = [
      (freq: 523.25, start: 0.0),
      (freq: 659.25, start: 0.055),
      (freq: 880.0, start: 0.11),
    ];
    for (var i = 0; i < out.length; i++) {
      final t = i / sampleRate;
      var s = 0.0;
      for (final n in notes) {
        final dt = t - n.start;
        if (dt < 0) continue;
        final env = math.min(1.0, dt / 0.008) * math.exp(-dt * 12.5);
        // 基波 + 微量二次泛音营造温润玻璃质感
        final tone = math.sin(2 * math.pi * n.freq * dt) +
            0.18 * math.sin(2 * math.pi * n.freq * 2.0 * dt) * math.exp(-dt * 20.0);
        s += tone * env * 0.22;
      }
      out[i] = s;
    }
    return _applyTailFade(out, 128);
  }

  static Float64List _synthWarning() {
    // 克制双低音脉冲：G4(392) -> D4(293.66)
    final out = _buffer(0.180);
    const notes = [
      (freq: 392.0, start: 0.0),
      (freq: 293.66, start: 0.085),
    ];
    for (var i = 0; i < out.length; i++) {
      final t = i / sampleRate;
      var s = 0.0;
      for (final n in notes) {
        final dt = t - n.start;
        if (dt < 0 || dt > 0.082) continue;
        final env = math.min(1.0, dt / 0.005) * math.exp(-dt * 28.0);
        s += math.sin(2 * math.pi * n.freq * dt) * env * 0.36;
      }
      out[i] = s;
    }
    return _applyTailFade(out, 96);
  }

  /// 尾端微淡出，彻底消除 DAC 截止爆音
  static Float64List _applyTailFade(Float64List samples, int fadeSamples) {
    final n = math.min(fadeSamples, samples.length);
    final start = samples.length - n;
    for (var i = 0; i < n; i++) {
      samples[start + i] *= 1.0 - (i / n);
    }
    return samples;
  }

  /// 编码标准 44 字节 RIFF/WAVE 头 + 16-bit signed PCM little-endian
  static Uint8List _encodeWav(Float64List samples) {
    final dataSize = samples.length * 2;
    final bytes = ByteData(44 + dataSize);

    void writeAscii(int offset, String s) {
      for (var i = 0; i < s.length; i++) {
        bytes.setUint8(offset + i, s.codeUnitAt(i));
      }
    }

    writeAscii(0, 'RIFF');
    bytes.setUint32(4, 36 + dataSize, Endian.little);
    writeAscii(8, 'WAVE');
    writeAscii(12, 'fmt ');
    bytes.setUint32(16, 16, Endian.little); // PCM chunk size
    bytes.setUint16(20, 1, Endian.little); // PCM format
    bytes.setUint16(22, 1, Endian.little); // Mono
    bytes.setUint32(24, sampleRate, Endian.little);
    bytes.setUint32(28, sampleRate * 2, Endian.little); // Byte rate
    bytes.setUint16(32, 2, Endian.little); // Block align
    bytes.setUint16(34, 16, Endian.little); // Bits per sample
    writeAscii(36, 'data');
    bytes.setUint32(40, dataSize, Endian.little);

    for (var i = 0; i < samples.length; i++) {
      final clamped = samples[i].clamp(-0.98, 0.98);
      bytes.setInt16(44 + i * 2, (clamped * 32767.0).round(), Endian.little);
    }
    return bytes.buffer.asUint8List();
  }
}

/// 全局微音效 + 触觉反馈控制器（尊重系统静音键、支持持久化开关、测试环境零报错）
class CraftSfx {
  CraftSfx._();

  static const String _prefKey = 'craft_sfx_enabled';
  static const MethodChannel _channel = MethodChannel('com.example.trip/sfx');

  static final ValueNotifier<bool> enabledNotifier = ValueNotifier<bool>(true);
  static bool _loaded = false;

  static bool get enabled => enabledNotifier.value;

  static Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(_prefKey)) {
        enabledNotifier.value = prefs.getBool(_prefKey) ?? true;
      }
    } catch (_) {
      // Non-fatal in headless tests
    }
  }

  static Future<void> setEnabled(bool value) async {
    enabledNotifier.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKey, value);
    } catch (_) {
      // Non-fatal in headless tests
    }
  }

  static Future<void> toggleEnabled() async {
    final next = !enabled;
    await setEnabled(next);
    if (next) {
      await play(CraftSoundCue.toggle);
    } else {
      HapticFeedback.selectionClick();
    }
  }

  /// 触发触觉反馈 + 原生低延迟内存 WAV 微音效
  static Future<void> play(CraftSoundCue cue, {double volume = 0.55}) async {
    _playHaptic(cue);
    if (!enabled) return;
    try {
      final wav = CraftWaveSynthesizer.wavFor(cue);
      await _channel.invokeMethod<bool>('playWav', <String, dynamic>{
        'wavBytes': wav,
        'volume': volume,
      });
    } on MissingPluginException {
      // 测试或未注册原生通道环境静默跳过
    } on PlatformException {
      // 非致命
    } catch (_) {
      // 非致命
    }
  }

  static void _playHaptic(CraftSoundCue cue) {
    try {
      switch (cue) {
        case CraftSoundCue.tap:
        case CraftSoundCue.toggle:
        case CraftSoundCue.swipe:
          HapticFeedback.selectionClick();
          break;
        case CraftSoundCue.pop:
        case CraftSoundCue.morph:
          HapticFeedback.lightImpact();
          break;
        case CraftSoundCue.dissolve:
        case CraftSoundCue.success:
          HapticFeedback.mediumImpact();
          break;
        case CraftSoundCue.warning:
          HapticFeedback.heavyImpact();
          break;
      }
    } catch (_) {}
  }
}

/// 轻量触觉反馈助手（独立于音效开关，确保静音状态下仍保留物理阻尼质感；测试环境零报错）
class CraftHaptics {
  CraftHaptics._();

  static void selection() {
    try {
      HapticFeedback.selectionClick();
    } catch (_) {}
  }

  static void light() {
    try {
      HapticFeedback.lightImpact();
    } catch (_) {}
  }

  static void medium() {
    try {
      HapticFeedback.mediumImpact();
    } catch (_) {}
  }

  static void destructive() {
    try {
      HapticFeedback.heavyImpact();
    } catch (_) {}
  }
}
