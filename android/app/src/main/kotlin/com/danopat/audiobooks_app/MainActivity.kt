package com.danopat.audiobooks_app

import android.content.Context
import android.graphics.Rect
import android.os.Build
import android.os.PowerManager
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    /** Held while a book is open: the screen goes dark when the phone is covered. */
    private var pocketLock: PowerManager.WakeLock? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.danopat.audiobooks_app/pocket",
        ).setMethodCallHandler { call, result ->
            if (call.method == "guard") {
                guard(call.arguments == true)
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.danopat.audiobooks_app/gestures",
        ).setMethodCallHandler { call, result ->
            if (call.method == "keepFromBack") {
                keepFromBack(call.arguments<List<Int>?>())
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }

    /** An area where a drag from the edge of the screen must not mean Back. */
    private fun keepFromBack(area: List<Int>?) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        window.decorView.systemGestureExclusionRects =
            if (area == null) emptyList()
            else listOf(Rect(area[0], area[1], area[2], area[3]))
    }

    override fun onDestroy() {
        guard(false)
        super.onDestroy()
    }

    private fun guard(on: Boolean) {
        val level = PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK
        if (on && pocketLock == null) {
            val power = getSystemService(Context.POWER_SERVICE) as PowerManager
            if (!power.isWakeLockLevelSupported(level)) return
            pocketLock = power.newWakeLock(level, "audiobooks:pocket")
                .apply { setReferenceCounted(false) }
        }
        val lock = pocketLock ?: return
        if (on) {
            lock.acquire()
        } else if (lock.isHeld) {
            // Still covered: stay dark until it is taken out.
            lock.release(PowerManager.RELEASE_FLAG_WAIT_FOR_NO_PROXIMITY)
        }
    }
}
