package com.liwo.purelive

import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.graphics.drawable.Icon
import android.hardware.display.DisplayManager
import android.media.AudioManager
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.util.Rational
import android.view.Display
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.window.BackEvent
import android.window.OnBackAnimationCallback
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

class MainActivity : AudioServiceActivity() {
    companion object {
        private const val DISPLAY_MODE_CHANNEL = "pure_live/display_mode"
        private const val BACKGROUND_PLAYBACK_CHANNEL = "pure_live/background_playback"
        private const val PREDICTIVE_BACK_CHANNEL = "pure_live/predictive_back"
        // 系统画中画关闭按钮的广播动作：点关闭时发此广播通知 App 关直播间
        private const val PIP_CLOSE_ACTION = "com.liwo.purelive.PIP_CLOSE"
        private var playbackWakeLock: PowerManager.WakeLock? = null
        private var playbackWifiLock: WifiManager.WifiLock? = null
        private var activeActivity: WeakReference<MainActivity>? = null

        internal fun debugFinishActiveActivity(): Boolean {
            check(Looper.myLooper() == Looper.getMainLooper())
            if (!BuildConfig.DEBUG) return false
            val activity = activeActivity?.get()
            if (activity == null || activity.isFinishing || activity.isDestroyed) {
                activeActivity = null
                return false
            }
            activity.finish()
            return true
        }
    }

    // Start in Android's dynamic policy. Dart raises the request only around
    // active touch/scroll/transition bursts when the user setting is enabled.
    private var highRefreshRateEnabled = false
    private var isLivePlaybackActive = false
    private var displayModeChannel: MethodChannel? = null
    private var backgroundPlaybackChannel: MethodChannel? = null
    private var predictiveBackChannel: MethodChannel? = null
    private var predictiveBackEnabled = false
    private var predictiveBackRegistered = false
    private var displayListenerRegistered = false
    private var pipCloseReceiver: BroadcastReceiver? = null
    private var lastPublishedDisplayModeInfo: Map<String, Any>? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    // 桌面小窗(系统画中画)退出判定：区分"展开回App继续看"与"关闭小窗"。
    private var inPictureInPicture = false
    private var pipExitPending = false
    private var pipResumedAfterExit = false
    private val pipExitResolve = Runnable {
        if (pipExitPending && !inPictureInPicture && !pipResumedAfterExit) {
            // 关闭桌面小窗(上滑划掉/拖走)：与点✕同一语义，关直播间并停播。
            backgroundPlaybackChannel?.invokeMethod("onPipCloseRequested", null)
        }
        pipExitPending = false
    }
    private val displayModeRefresh = Runnable {
        val info = applyPreferredDisplayMode(highRefreshRateEnabled)
        if (info != lastPublishedDisplayModeInfo) {
            lastPublishedDisplayModeInfo = info
            displayModeChannel?.invokeMethod("displayModeChanged", info)
        }
    }

    private val displayListener = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(displayId: Int) = scheduleDisplayModeRefresh()

        override fun onDisplayRemoved(displayId: Int) = scheduleDisplayModeRefresh()

        override fun onDisplayChanged(displayId: Int) {
            val currentDisplayId = activeDisplay()?.displayId
            if (currentDisplayId == null || currentDisplayId == displayId) {
                scheduleDisplayModeRefresh()
            }
        }
    }

    private val predictiveBackCallback =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            @Suppress("NewApi")
            OnBackInvokedCallback { dispatchPresentationBack() }
        } else {
            null
        }

    @Suppress("NewApi")
    private val predictiveBackAnimationCallback =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            object : OnBackAnimationCallback {
                override fun onBackStarted(backEvent: BackEvent) {
                    predictiveBackChannel?.invokeMethod("backStarted", null)
                }

                override fun onBackProgressed(backEvent: BackEvent) {
                    predictiveBackChannel?.invokeMethod(
                        "backProgress",
                        mapOf("progress" to backEvent.progress.toDouble()),
                    )
                }

                override fun onBackCancelled() {
                    predictiveBackChannel?.invokeMethod("backCancelled", null)
                }

                override fun onBackInvoked() {
                    dispatchPresentationBack()
                }
            }
        } else {
            null
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        activeActivity = WeakReference(this)

        // Enable edge-to-edge so the Flutter surface can extend into the
        // display cutout area. Flutter's MediaQuery/SafeArea will still
        // expose the physical safe insets to the Dart side.
        setupEdgeToEdge()
    }

    /**
     * Configures Android edge-to-edge and display-cutout behavior.
     *
     * This allows the Flutter surface to occupy the full physical display,
     * including the area around notches / punch-hole / "cat-ear" displays.
     *
     * The actual UI content should use MediaQuery.viewPaddingOf(context)
     * or SafeArea when it must avoid the cutout and system gesture areas.
     */
    private fun setupEdgeToEdge() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // Android 11+
            window.setDecorFitsSystemWindows(false)

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                @Suppress("NewApi")
                window.attributes.layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }

            window.statusBarColor = Color.TRANSPARENT
            window.navigationBarColor = Color.TRANSPARENT

            window.insetsController?.let { controller ->
                controller.systemBarsBehavior =
                    WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            }
        } else {
            // Android 9/10
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility =
                View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                    View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
                    View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                @Suppress("DEPRECATION")
                window.attributes = window.attributes.apply {
                    layoutInDisplayCutoutMode =
                        WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                }
            }

            @Suppress("DEPRECATION")
            window.statusBarColor = Color.TRANSPARENT

            @Suppress("DEPRECATION")
            window.navigationBarColor = Color.TRANSPARENT
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        if (!flutterEngine.plugins.has(RecorderBackgroundPlugin::class.java)) {
            flutterEngine.plugins.add(RecorderBackgroundPlugin())
        }

        if (!flutterEngine.plugins.has(NativeHttpPlugin::class.java)) {
            flutterEngine.plugins.add(NativeHttpPlugin())
        }

        displayModeChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DISPLAY_MODE_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setHighRefreshRate" -> {
                        highRefreshRateEnabled =
                            call.argument<Boolean>("enabled") ?: true

                        val info = applyPreferredDisplayMode(highRefreshRateEnabled)
                        lastPublishedDisplayModeInfo = info
                        result.success(info)
                    }

                    "getDisplayModeInfo" -> result.success(displayModeInfo())

                    else -> result.notImplemented()
                }
            }
        }

        backgroundPlaybackChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            BACKGROUND_PLAYBACK_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setKeepAlive" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        setPlaybackKeepAlive(enabled)
                        result.success(null)
                    }

                    "setPipAutoEnter" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        isLivePlaybackActive = enabled
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            try {
                                setPictureInPictureParams(buildPipParams(enabled))
                            } catch (_: Exception) {}
                        }
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }
        }

        // 注册系统画中画关闭按钮广播：点关闭时通知 Dart 关掉直播间并停止播放。
        if (pipCloseReceiver == null && Build.VERSION.SDK_INT >= 33) {
            val receiver = object : BroadcastReceiver() {
                override fun onReceive(context: Context, intent: Intent) {
                    if (intent.action == PIP_CLOSE_ACTION) {
                        backgroundPlaybackChannel?.invokeMethod("onPipCloseRequested", null)
                    }
                }
            }
            registerReceiver(receiver, IntentFilter(PIP_CLOSE_ACTION), Context.RECEIVER_NOT_EXPORTED)
            pipCloseReceiver = receiver
        }

        predictiveBackChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PREDICTIVE_BACK_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setEnabled" -> {
                        setPredictiveBackEnabled(
                            call.argument<Boolean>("enabled") ?: false,
                        )
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }
        }

        applyPreferredDisplayMode(highRefreshRateEnabled)
    }

    private fun dispatchPresentationBack() {
        if (predictiveBackEnabled) {
            predictiveBackChannel?.invokeMethod("backInvoked", null)
        }
    }

    private fun setPredictiveBackEnabled(enabled: Boolean) {
        if (predictiveBackEnabled == enabled) return

        predictiveBackEnabled = enabled

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (enabled) {
                registerPredictiveBack()
            } else {
                unregisterPredictiveBack()
            }
        }
    }

    @Suppress("NewApi")
    private fun registerPredictiveBack() {
        if (
            Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            predictiveBackRegistered
        ) {
            return
        }

        val callback =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                predictiveBackAnimationCallback
            } else {
                predictiveBackCallback
            } ?: return

        onBackInvokedDispatcher.registerOnBackInvokedCallback(
            // Flutter registers its Activity callback at DEFAULT. The live
            // route must run first so fullscreen Back restores the normal
            // room instead of popping the route and starting the app float.
            OnBackInvokedDispatcher.PRIORITY_OVERLAY,
            callback,
        )

        predictiveBackRegistered = true
    }

    @Suppress("NewApi")
    private fun unregisterPredictiveBack() {
        if (
            Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            !predictiveBackRegistered
        ) {
            return
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            predictiveBackAnimationCallback?.let(
                onBackInvokedDispatcher::unregisterOnBackInvokedCallback,
            )
        } else {
            predictiveBackCallback?.let(
                onBackInvokedDispatcher::unregisterOnBackInvokedCallback,
            )
        }

        predictiveBackRegistered = false
    }

    @Suppress("DEPRECATION")
    override fun onBackPressed() {
        // Hardware Back and `adb input keyevent BACK` may still arrive through
        // this legacy entry point on Android 13+ vendor builds. Keep the same
        // live-route arbitration as the predictive gesture callback.
        if (predictiveBackEnabled) {
            dispatchPresentationBack()
            return
        }

        super.onBackPressed()
    }

    override fun onStart() {
        super.onStart()
        registerDisplayListener()
        scheduleDisplayModeRefresh(delayMillis = 0)
    }

    @Suppress("DEPRECATION")
    private fun setPlaybackKeepAlive(enabled: Boolean) {
        if (enabled) {
            if (playbackWakeLock == null) {
                val powerManager =
                    getSystemService(Context.POWER_SERVICE) as PowerManager

                playbackWakeLock = powerManager.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "$packageName:backgroundPlayback",
                ).apply {
                    setReferenceCounted(false)
                }
            }

            if (playbackWakeLock?.isHeld != true) {
                playbackWakeLock?.acquire()
            }

            if (playbackWifiLock == null) {
                val wifiManager =
                    applicationContext.getSystemService(
                        Context.WIFI_SERVICE,
                    ) as WifiManager

                val mode =
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                    } else {
                        WifiManager.WIFI_MODE_FULL_HIGH_PERF
                    }

                playbackWifiLock = wifiManager.createWifiLock(
                    mode,
                    "$packageName:backgroundPlayback",
                ).apply {
                    setReferenceCounted(false)
                }
            }

            if (playbackWifiLock?.isHeld != true) {
                playbackWifiLock?.acquire()
            }
        } else {
            if (playbackWifiLock?.isHeld == true) {
                playbackWifiLock?.release()
            }

            if (playbackWakeLock?.isHeld == true) {
                playbackWakeLock?.release()
            }
        }
    }

    override fun onResume() {
        super.onResume()

        // PiP 退出后 App 回到前台 = 用户点小窗展开继续看，不是关闭。
        if (pipExitPending) pipResumedAfterExit = true

        // Keep physical volume controls attached to media whenever this
        // window is foreground, including before a player acquires focus and
        // after returning from a dialog, browser, PiP, or another activity.
        setVolumeControlStream(AudioManager.STREAM_MUSIC)

        scheduleDisplayModeRefresh(delayMillis = 0)

        // Android 12+ (API 31+): 只有在播放直播时才开启手势上滑回桌面自动进画中画
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                setPictureInPictureParams(buildPipParams(isLivePlaybackActive))
            } catch (_: Exception) {}
        }

        if (
            predictiveBackEnabled &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
        ) {
            registerPredictiveBack()
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        // 关键门禁：只有当前真正处于直播播放中时，才允许进入系统画中画小窗！
        // 如果用户在主页、分类或设置闲逛，绝对不进入小窗，直接退到桌面！
        if (!isLivePlaybackActive) return

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                enterPictureInPictureMode(buildPipParams(isLivePlaybackActive))
            } catch (_: Exception) {
                try {
                    enterPictureInPictureMode()
                } catch (_: Exception) {}
            }
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: android.content.res.Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        val wasInPip = inPictureInPicture
        inPictureInPicture = isInPictureInPictureMode
        // 实时通知 Flutter 侧画中画状态变化，隐藏顶部标题栏与多余设置控件！
        backgroundPlaybackChannel?.invokeMethod("onPipModeChanged", mapOf("inPip" to isInPictureInPictureMode))
        if (isInPictureInPictureMode) {
            pipExitPending = false
            pipResumedAfterExit = false
            mainHandler.removeCallbacks(pipExitResolve)
            return
        }
        if (wasInPip) {
            // 退出画中画：展开回 App 会触发 onResume，关闭小窗不会。延迟据此判定。
            pipExitPending = true
            pipResumedAfterExit = false
            mainHandler.removeCallbacks(pipExitResolve)
            mainHandler.postDelayed(pipExitResolve, 700)
        }
    }

    // 统一构造画中画参数：API 33+ 给关闭按钮挂上广播，点关闭即通知 Dart 关直播间；
    // 低版本没有 setCloseAction，保持原样（关闭只退出 PiP，靠通知栏关闭播放）。
    private fun buildPipParams(autoEnter: Boolean): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(Rational(16, 9))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(autoEnter)
        }
        if (Build.VERSION.SDK_INT >= 33) {
            try {
                val closeIntent = PendingIntent.getBroadcast(
                    this,
                    1001,
                    Intent(PIP_CLOSE_ACTION).setPackage(packageName),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                val closeIcon = Icon.createWithResource(this, android.R.drawable.ic_menu_close_clear_cancel)
                builder.setCloseAction(
                    RemoteAction(closeIcon, "关闭直播间", "关闭直播间并停止播放", closeIntent),
                )
            } catch (_: Exception) {}
        }
        return builder.build()
    }

    override fun onStop() {
        unregisterDisplayListener()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            unregisterPredictiveBack()
        }

        super.onStop()
    }

    override fun onDestroy() {
        if (activeActivity?.get() === this) {
            activeActivity = null
        }

        mainHandler.removeCallbacks(displayModeRefresh)
        mainHandler.removeCallbacks(pipExitResolve)
        displayModeChannel = null

        // 注销画中画关闭广播接收器
        pipCloseReceiver?.let {
            try {
                unregisterReceiver(it)
            } catch (_: Exception) {}
            pipCloseReceiver = null
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            unregisterPredictiveBack()
        }

        predictiveBackChannel = null
        // 不在此处置空 backgroundPlaybackChannel：划掉桌面小窗后，延迟停播判定
        // 仍需通过该通道通知 Dart 关直播间。通道引用随 Activity 回收自然释放。

        super.onDestroy()
    }

    private fun registerDisplayListener() {
        if (displayListenerRegistered) return

        val displayManager =
            getSystemService(Context.DISPLAY_SERVICE) as DisplayManager

        displayManager.registerDisplayListener(
            displayListener,
            mainHandler,
        )

        displayListenerRegistered = true
    }

    private fun unregisterDisplayListener() {
        if (!displayListenerRegistered) return

        val displayManager =
            getSystemService(Context.DISPLAY_SERVICE) as DisplayManager

        displayManager.unregisterDisplayListener(displayListener)

        displayListenerRegistered = false
        mainHandler.removeCallbacks(displayModeRefresh)
    }

    private fun scheduleDisplayModeRefresh(delayMillis: Long = 160) {
        mainHandler.removeCallbacks(displayModeRefresh)
        mainHandler.postDelayed(displayModeRefresh, delayMillis)
    }

    @Suppress("DEPRECATION")
    private fun activeDisplay(): Display? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display
        } else {
            windowManager.defaultDisplay
        }

    private fun applyPreferredDisplayMode(enabled: Boolean): Map<String, Any> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return displayModeInfo()
        }

        val activeDisplay = activeDisplay() ?: return displayModeInfo()
        val currentMode = activeDisplay.mode

        val compatibleModes = activeDisplay.supportedModes.filter {
            it.physicalWidth == currentMode.physicalWidth &&
                it.physicalHeight == currentMode.physicalHeight
        }

        val preferredMode = compatibleModes.maxWithOrNull(
            compareBy<Display.Mode> { it.refreshRate }
                .thenBy { it.modeId },
        ) ?: currentMode

        val attributes = window.attributes

        // Android recommends preferredRefreshRate when only the refresh rate
        // should change. Pinning preferredDisplayModeId as well can force a
        // heavy vendor mode transition and leaves less room for the scheduler
        // to reconcile Flutter, video and PiP surfaces.
        val targetModeId = 0
        val targetRefreshRate =
            if (enabled) preferredMode.refreshRate else 0f

        if (
            attributes.preferredDisplayModeId != targetModeId ||
            kotlin.math.abs(
                attributes.preferredRefreshRate - targetRefreshRate,
            ) > 0.01f
        ) {
            attributes.preferredDisplayModeId = targetModeId
            attributes.preferredRefreshRate = targetRefreshRate
            window.attributes = attributes
        }

        return displayModeInfo(
            if (enabled) preferredMode else currentMode,
        )
    }

    private fun displayModeInfo(
        preferredMode: Display.Mode? = null,
    ): Map<String, Any> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return mapOf(
                "enabled" to highRefreshRateEnabled,
                "currentRefreshRate" to 60.0,
                "maxRefreshRate" to 60.0,
                "preferredRefreshRate" to 60.0,
                "supportedRefreshRates" to listOf(60.0),
            )
        }

        val activeDisplay = activeDisplay()
            ?: return mapOf("enabled" to highRefreshRateEnabled)

        val currentMode = activeDisplay.mode

        val compatibleModes = activeDisplay.supportedModes.filter {
            it.physicalWidth == currentMode.physicalWidth &&
                it.physicalHeight == currentMode.physicalHeight
        }

        val rates = compatibleModes
            .map { it.refreshRate.toDouble() }
            .distinctBy {
                kotlin.math.round(it * 100).toInt()
            }
            .sorted()

        val bestMode =
            preferredMode ?: compatibleModes.maxByOrNull {
                it.refreshRate
            } ?: currentMode

        return mapOf(
            "enabled" to highRefreshRateEnabled,
            "currentRefreshRate" to currentMode.refreshRate.toDouble(),
            "maxRefreshRate" to (
                rates.maxOrNull()
                    ?: currentMode.refreshRate.toDouble()
                ),
            "preferredRefreshRate" to bestMode.refreshRate.toDouble(),
            "supportedRefreshRates" to rates,
            "width" to currentMode.physicalWidth,
            "height" to currentMode.physicalHeight,
            "displayId" to activeDisplay.displayId,
            "preferredDisplayModeId" to window.attributes.preferredDisplayModeId,
            "requestedRefreshRate" to window.attributes.preferredRefreshRate.toDouble(),
        )
    }
}
