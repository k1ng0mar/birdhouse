package com.thatonebird.birdhouse

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // lib/feel.dart: one method per Buzz. Predefined effects are tuned
        // per device by the maker; older phones get a short one-shot pulse.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "birdhouse/haptics")
            .setMethodCallHandler { call, result ->
                val vibrator = vibrator()
                if (vibrator == null || !vibrator.hasVibrator()) {
                    result.success(null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "tick" -> buzz(vibrator, VibrationEffect.EFFECT_TICK, 8)
                    "click" -> buzz(vibrator, VibrationEffect.EFFECT_CLICK, 14)
                    "heavy" -> buzz(vibrator, VibrationEffect.EFFECT_HEAVY_CLICK, 24)
                    "double" -> buzz(vibrator, VibrationEffect.EFFECT_DOUBLE_CLICK, 18)
                    "error" -> pattern(vibrator, longArrayOf(0, 30, 60, 30))
                    else -> {
                        result.notImplemented()
                        return@setMethodCallHandler
                    }
                }
                result.success(null)
            }
    }

    private fun vibrator(): Vibrator? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }

    private fun buzz(vibrator: Vibrator, effect: Int, fallbackMs: Long) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            legacy(vibrator, longArrayOf(0, fallbackMs))
            return
        }
        when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ->
                vibrator.vibrate(VibrationEffect.createPredefined(effect))
            else ->
                vibrator.vibrate(VibrationEffect.createOneShot(fallbackMs, VibrationEffect.DEFAULT_AMPLITUDE))
        }
    }

    private fun pattern(vibrator: Vibrator, timings: LongArray) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            legacy(vibrator, timings)
            return
        }
        vibrator.vibrate(VibrationEffect.createWaveform(timings, -1))
    }

    private fun legacy(vibrator: Vibrator, timings: LongArray) {
        @Suppress("DEPRECATION")
        vibrator.vibrate(timings, -1)
    }
}
