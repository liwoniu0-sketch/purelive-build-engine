import 'dart:async';
import 'dart:developer';

import 'package:flutter/scheduler.dart';
import 'package:pure_live/core/index.dart';
import 'package:pure_live/core/platform/platform_utils.dart';
import 'package:pure_live/domains/live/domain/live_player_facade.dart';
import 'package:pure_live/core/player/kernel/floating_handle_keeper.dart';
import 'package:pure_live/core/player/kernel/player_kernel_service.dart';
import 'package:pure_live/core/player/core/background_playback_service.dart';
import 'package:pure_live/core/player/presentation/fullscreen_window.dart' show WindowService;
import 'package:pure_live/domains/live/presentation/playback/controllers/live_play_controller.dart';
import 'package:pure_live/domains/live/presentation/playback/widgets/layout/live_play_video.dart' show shouldFloatAfterLivePlayExit;
import 'package:pure_live/domains/live/domain/global_player_service.dart';

class LiveRouteObserver extends RouteObserver<PageRoute<dynamic>> {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    switch (route.settings.name) {
      case RoutePath.kLivePlay:
        _onLivePlayEnter();
        break;
      case RoutePath.kMultiview:
        _onMultiviewEnter();
      case RoutePath.kLocalVideoPlayer:
        _onLocalVideoPlayerEnter();
      case RoutePath.kRecordPage:
        _setVideoLayerVisible(false);
        break;
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    switch (route.settings.name) {
      case RoutePath.kLivePlay:
        _onLivePlayExit(route);
        break;
      case RoutePath.kRecordPage:
        _restoreVideoLayerAfterRouteExit(route);
        break;
    }
  }

  void _onLivePlayEnter() {
    final playerManager = GlobalPlayerService.instance.player;
    playerManager.setVideoPresentationVisible(true);
    unawaited(playerManager.closeAppFloating());
    // 关键门禁：只有进入直播间观看直播时，才允许切桌面进入系统小窗！
    unawaited(BackgroundPlaybackService.setPipAutoEnter(true));
    // A recording handed to the small window is taken back: two videos cannot
    // share the surface (or the audio). Reclaiming also closes the window
    // itself, not just the player behind it.
    unawaited(FloatingHandleKeeper.reclaimCurrent(PlayerKernelService.instance.kernel));
  }

  /// Watching a recording on its own page.
  ///
  /// The live small window would otherwise keep playing over it while both hold
  /// audio, and a recording that was floating is taken back by the page that
  /// owns it — the window included, so the new page is not covered by a window
  /// whose player was just disposed.
  void _onLocalVideoPlayerEnter() {
    unawaited(BackgroundPlaybackService.setPipAutoEnter(false));
    unawaited(GlobalPlayerService.instance.player.closeAppFloating());
    unawaited(FloatingHandleKeeper.reclaimCurrent(PlayerKernelService.instance.kernel));
  }

  void _onMultiviewEnter() {
    unawaited(BackgroundPlaybackService.setPipAutoEnter(false));
    final playerManager = GlobalPlayerService.instance.player;
    unawaited(playerManager.closeAppFloating());
    unawaited(playerManager.close());
    final controller = _findLivePlayController();
    if (controller == null) return;
    final state = controller.state.value;
    state.player.videoController?.clearListener();
  }

  void _onLivePlayExit(Route<dynamic> route) {
    // 系统画中画权限跟随"直播是否继续播放"，而不是"是否还在直播间路由"：
    // 退出直播间后若转入 App 内悬浮窗，直播仍在播，此时按 Home 必须能切到桌面小窗，
    // 所以这里不提前关闭权限，而是放到下面 canFloat=false（确定停播）的分支里关。
    final playerManager = GlobalPlayerService.instance.player;
    final controller = _findLivePlayController();

    // 房间 controller 由 Bind.lazyPut 提供，路由 pop 时可能已被 GetX 提前回收。
    // 出应用内小窗真正依赖的是全局 playerManager（始终存在），绝不能因为拿不到
    // controller 就直接 return——那正是"点返回没小窗、按 Home 系统小窗却正常"的根因。
    final preventFloating = controller?.takeSuppressAppFloatingOnNextPop() ?? false;
    if (controller != null) {
      controller.updateRoom(success: false);
    }
    final state = controller?.state.value;

    // 稳健判断：优先以"全局播放器是否还有会话句柄"为准。它比 isPlayingNow（依赖
    // stream listener，回前台/重建后可能丢失）和 videoController（生命周期内可能被
    // 摘除）可靠得多。只要还有播放会话/房间在播/有视频，退出就出小窗。
    final hasPlaybackSession = playerManager.currentPlayer != null;
    final canFloat = hasPlaybackSession ||
        (state?.room.isLiving ?? false) ||
        playerManager.isPlayingNow ||
        (state?.player.videoController != null ?? false);
    if (canFloat && _shouldShowFloating(preventFloating)) {
      // 直播转入 App 内悬浮窗继续播：保留系统画中画权限，
      // 这样用户在悬浮窗状态按 Home 能无缝切到桌面小窗继续观看。
      _showFloatingAfterExit(route: route, controller: controller, playerManager: playerManager);
    } else {
      // 确定停播（不出小窗）才关闭系统画中画权限，防止在主页/设置误触发。
      unawaited(BackgroundPlaybackService.setPipAutoEnter(false));
      state?.player.videoController?.clearListener();
      unawaited(playerManager.close());
    }

    if (PlatformUtils.isMobile) {
      WindowService().doExitFullScreen();
    }
  }

  void _setVideoLayerVisible(bool visible) {
    final controller = _findLivePlayController();
    if (controller == null) return;
    // Windows removes the Texture subtree while this opaque route is visible.
    // Stop presentation-only stall supervision before that intentional
    // teardown so a long stay in recorder centre does not reopen a healthy
    // Huya transport in the background.
    GlobalPlayerService.instance.player.setVideoPresentationVisible(visible);
  }

  /// A popped route remains in the overlay during its reverse transition.
  /// Reattaching media_kit's Windows texture in didPop used to overlap that
  /// transition and produced a reproducible flutter_windows.dll access
  /// violation when returning from the recorder centre.  Wait for the route
  /// to be fully removed, then cross one more frame boundary before restoring
  /// the live surface.
  void _restoreVideoLayerAfterRouteExit(Route<dynamic> route) {
    unawaited(
      _waitForRouteExit(route).then((_) async {
        await SchedulerBinding.instance.endOfFrame;
        final controller = _findLivePlayController();
        if (controller != null && !controller.isClosed) {
          // Let the rebuilt Texture publish its viewport before presentation
          // supervision resumes. The first mounted layout force-reasserts the
          // Windows native size even when it equals the previous viewport.
          await SchedulerBinding.instance.endOfFrame;
          GlobalPlayerService.instance.player.setVideoPresentationVisible(true);
        }
      }),
    );
  }

  bool _shouldShowFloating(bool preventFloating) {
    return SettingsService.to.player.floatPlay.v && !preventFloating;
  }

  void _showFloatingAfterExit({
    required Route<dynamic> route,
    LivePlayController? controller,
    required LivePlayerFacade playerManager,
  }) {
    final routeExitCompleted = _waitForRouteExit(route);
    if (controller != null) {
      controller.prepareAppFloating(routeUnmounted: routeExitCompleted);
    } else {
      // 房间 controller 已被 GetX 回收时，仍必须准备全局播放器，
      // 否则 floating 的 _prepared 保持 false，showAppFloating 会被静默跳过。
      playerManager.prepareAppFloating();
    }
    // 立即通过下一帧调度展示应用内悬浮小窗，杜绝转场动画阻塞导致小窗漏出。
    // 这里不再检查 Get.currentRoute：能走到本方法就已确认是从直播间退出，
    // 而 pop 后的第一帧 currentRoute 可能仍是旧直播间，旧判断会把小窗误杀。
    // 若用户紧接着打开了另一个播放页，下方 routeExitCompleted 的第二道会负责收口关闭。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      playerManager.showAppFloating();
    });
    unawaited(
      routeExitCompleted.then((_) {
        // Race guard: opening another live room or the multiview grid right
        // after leaving this one closes the floating window synchronously in
        // their enter hooks — but this delayed callback then runs afterwards
        // and pops the window back up over the new page. If we are already
        // back in a player surface, the user moved on; stay closed.
        final current = Get.currentRoute;
        if (current == RoutePath.kLivePlay || current == RoutePath.kMultiview) return;
        // The recording player is the same statement for the other player: a
        // room that returned to the small window after the viewer already
        // opened a recording would run its audio over the recording's.
        if (current == RoutePath.kLocalVideoPlayer) return;

        // The small window's danmaku is the facade's business: it resolves the
        // controller that still owns playback when the overlay builds, while a
        // controller read here is gone as soon as the room's route is disposed.
        playerManager.showAppFloating();
      }),
    );
  }

  Future<void> _waitForRouteExit(Route<dynamic> route) {
    if (route is TransitionRoute<dynamic>) {
      return route.completed;
    }
    return SchedulerBinding.instance.endOfFrame;
  }

  LivePlayController? _findLivePlayController() {
    try {
      if (!Get.isRegistered<LivePlayController>()) return null;
      return Get.find<LivePlayController>();
    } catch (e, stackTrace) {
      log('Failed to find LivePlayController', error: e, stackTrace: stackTrace);
      return null;
    }
  }
}

