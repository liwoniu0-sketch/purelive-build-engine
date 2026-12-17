import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:pure_live/core/utils/latest_async_value_queue.dart';
import 'package:pure_live/domains/live/domain/global_player_service.dart';

/// Holds Android CPU/Wi-Fi resources only while user-initiated background
/// playback is active. The foreground media service remains the primary
/// process-lifetime mechanism.
class BackgroundPlaybackService {
  static const _channel = MethodChannel('pure_live/background_playback');
  static bool sleepSessionActive = false;
  static bool audioOnlySessionActive = false;
  static bool? _appliedKeepAlive;
  static bool _initializedChannel = false;
  static final LatestAsyncValueQueue<bool> _keepAliveTransitions = LatestAsyncValueQueue<bool>(_applyKeepAlive);

  static void ensureInitialized() {
    if (_initializedChannel || !Platform.isAndroid) return;
    _initializedChannel = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onPipModeChanged') {
        final inPip = (call.arguments is Map) ? (call.arguments['inPip'] as bool? ?? false) : false;
        GlobalPlayerService.instance.player.isInPip.value = inPip;
      } else if (call.method == 'onPipCloseRequested') {
        // 系统画中画关闭按钮被点：与 App 内悬浮窗关闭走同一套语义，
        // 真正关掉直播间并停止后台播放，不再需要进 App 手动关。
        unawaited(_closeLiveFromPip());
      }
    });
  }

  static Future<void> setKeepAlive(bool enabled) async {
    ensureInitialized();
    if (!Platform.isAndroid) return;
    if (!_keepAliveTransitions.isRunning && _appliedKeepAlive == enabled) return;
    await _keepAliveTransitions.submit(enabled);
  }

  static Future<void> setPipAutoEnter(bool enabled) async {
    ensureInitialized();
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('setPipAutoEnter', {'enabled': enabled});
    } catch (_) {}
  }

  /// 系统画中画关闭按钮被点时调用：真正关掉直播间并停止后台播放，
  /// 与 App 内悬浮窗关闭（stopFloatingPlayback）走同一套 facade.close() 语义。
  static Future<void> _closeLiveFromPip() async {
    try {
      final player = GlobalPlayerService.instance.player;
      await player.close();
    } catch (_) {}
    // 复位系统画中画权限，避免下次在主页误触发。
    await setPipAutoEnter(false);
  }

  static Future<void> _applyKeepAlive(bool enabled) async {
    if (_appliedKeepAlive == enabled) return;
    try {
      await _channel.invokeMethod<void>('setKeepAlive', {'enabled': enabled});
      _appliedKeepAlive = enabled;
    } on PlatformException {
      // Older installations do not expose this channel yet.
      _appliedKeepAlive = enabled;
    }
  }
}
