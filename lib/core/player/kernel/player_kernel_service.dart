import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:media_core/media_core.dart';
import 'package:pure_live/core/player/kernel/player_consts.dart';
import 'package:pure_live/core/player/presentation/fullscreen_window.dart';
import 'package:pure_live/core/player/presentation/kernel_floating_window_presenter.dart';
import 'package:pure_live/domains/live/domain/global_player_service.dart';
import 'package:media_core_floating/media_core_floating.dart';
import 'package:media_core_media_kit/media_core_media_kit.dart' hide PlayerConsts;
import 'package:pure_live/core/player/presentation/windows_pip_driver.dart';
import 'package:pure_live/core/player/kernel/owned_input_opener.dart';
import 'package:pure_live/core/player/kernel/mpv_log_forwarder.dart';
import 'package:media_core_ijk_player/media_core_ijk_player.dart';
import 'package:media_core_logging/media_core_logging.dart' as mlog;
import 'package:media_core_mediasession/media_core_mediasession.dart';
import 'package:pure_live/core/player/kernel/media_kit_live_properties.dart';
import 'package:pure_live/core/player/kernel/open_volume.dart';
import 'package:media_core_better_player/media_core_better_player.dart';
import 'package:pure_live/core/config/player_settings_controller.dart';

class PlayerKernelService {
  PlayerKernelService._();

  static final PlayerKernelService instance = PlayerKernelService._();

  static final FloatingDriver floatingDriver = FloatingDriver();

  static mlog.MemoryLogSink? logRing;

  PlayerKernel? _kernel;

  PlayerKernel get kernel {
    _kernel ??= _buildKernel();
    return _kernel!;
  }

  PlayerKernel _buildKernel() {
    final kernel = PlayerKernel()
      ..registerBackend(
        MediaKitAdapterFactory(
          playerConfiguration: MediaKitLiveProperties.playerConfiguration(),
          customInputOpener: openOwnedInputOnKernelPlayer,
          beforeOpen: (player, source) async {
            attachMpvLogForwarder(player);
            final initialVolume = OpenVolume.resolve(source);
            if (initialVolume != null) {
              try {
                await player.setVolume(initialVolume * 100.0);
              } catch (_) {}
            }
            await MediaKitLiveProperties.applyToSource(player, source);
          },
          videoControllerConfigurationBuilder: MediaKitLiveProperties.buildVideoControllerConfiguration,
          // The app declares every tuning value it wants; the adapter applies
          // only what it is told.
          configure: MediaKitLiveProperties.applyTo,
        ).registration(),
      );

    if (PlayerConsts.mobileOnlyEnginesAvailable(defaultTargetPlatform)) {
      kernel
        ..registerBackend(const FlvLzcPlayerAdapterFactory().registration())
        ..registerBackend(const BetterPlayerAdapterFactory().registration());
    }

    kernel.attachPresentation(
      PresentationDriverChain(
        bindings: [
          PresentationDriverBinding(
            modes: {PresentationMode.fullscreen, PresentationMode.windowFullscreen},
            driver: fullscreenDriver,
          ),
          PresentationDriverBinding(modes: {PresentationMode.pip}, driver: windowsPipDriver),
          PresentationDriverBinding(modes: {PresentationMode.floating}, driver: floatingDriver),
        ],
      ),
    );
    // The driver ships with a null presenter, so a `floating` request was
    // silently dropped. Install the host surface so any host that calls
    // kernel.enterFloating (the local video player) actually opens a window for
    // that handle. The live room's own floating path never reaches the driver,
    // so this only enables the kernel-driven path.
    floatingDriver.updatePresenter(KernelFloatingWindowPresenter(kernel: kernel, driver: floatingDriver));
    return kernel;
  }

  static Future<void> ensureInitialized() async {
    MediaKitPlayerAdapter.ensureInitialized();

    // The desktop chrome asks the window, not a player, whether the picture is
    // compact, and the driver is what makes it compact. Start mirroring it
    // before any player can ask for the mode.
    observeWindowsPipState();

    // Output settings ride two rails: mpv-property changes (hwdec, tuning
    // table, shaders, ao, ...) apply to the live engine through engine
    // options; a render-context change (vo / custom-output switch) needs a
    // same-backend engine rebuild, which preserves source, position and
    // play intent.
    PlayerSettingsController.outputSettingsDispatcher = ({required bool rebuild}) {
      final handle = GlobalPlayerService.instance.player.handle;
      if (handle == null) return;
      if (rebuild) {
        unawaited(handle.rebuildEngine(reason: 'video output settings changed'));
        return;
      }
      unawaited(MediaKitLiveProperties.engineOptions().then((options) => handle.applyEngineOptions(options)));
    };
    logRing = mlog.MediaCoreLog.attachMemorySink(capacity: 500);
    if (!const bool.fromEnvironment('dart.vm.product')) {
      mlog.MediaCoreLog.level = mlog.LogLevel.debug;
    }
    await MediaSessionBootstrap.attachTo(
      instance.kernel,
      config: const MediaSessionConfig.video(
        // 退桌面/切系统画中画时，Android 会发音频焦点 pause 中断；媒体会话默认会
        // 因此主动 pause 播放器并撤掉前台服务，导致直播"退桌面就停"。后台是否续播
        // 统一由 BackgroundPlaybackPolicy 裁决，这里不再因焦点变化而暂停。
        processInterruptions: false,
        // 暂停时保留前台服务，避免退桌面后服务被撤掉、进程被冻结无法续播。
        androidNotificationOngoing: true,
        // 真机（小米 Android 13）发现：audio_service 构建通知控制按钮时对
        // MediaControl 的 androidIcon 处理有兼容问题，会每 30ms 抛
        // "must specify an icon resource id" 疯狂刷屏。直播不需要系统通知控制
        // 按钮，关闭控件即可消除报错，通知本身仍在、前台服务照常保活。
        showControls: false,
      ),
    );
  }
}
