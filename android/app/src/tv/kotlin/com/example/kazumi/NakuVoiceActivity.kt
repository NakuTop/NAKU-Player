package com.example.kazumi

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** This superclass is compiled only into the TV application. */
abstract class NakuVoiceActivity : AudioServiceActivity() {
    private companion object {
        const val MICROPHONE = 0x4E56
    }

    private val timer = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var current: Search? = null
    private var resumed = false
    private var awaitingPermission = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        current?.finish()
        channel?.setMethodCallHandler(null)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "naku/tv_voice").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "listen" -> listen(result)
                    "similarTitle" -> {
                        val title = call.argument<String>("title").orEmpty()
                        val choices = call.argument<List<String>>("choices").orEmpty()
                        if (android.os.Build.VERSION.SDK_INT < 29 || choices.isEmpty()) {
                            result.success(null)
                        } else {
                            // Never block delivery of a speech result or the UI on ICU setup.
                            OfflineVoice.similarTitle(title, choices) { match ->
                                if (channel != null) result.success(match)
                            }
                        }
                    }
                    "cancel" -> {
                        current?.finish()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun listen(result: MethodChannel.Result) {
        if (current != null || awaitingPermission) return result.error("busy", null, null)
        if (!resumed || isFinishing || isDestroyed) return result.success("")
        val search = Search(result)
        current = search
        channel?.invokeMethod("state", "preparing")
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            search.start()
        } else {
            awaitingPermission = true
            try {
                requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), MICROPHONE)
            } catch (_: Exception) {
                awaitingPermission = false
                search.finish(error = "permission")
            }
        }
    }

    override fun onRequestPermissionsResult(code: Int, names: Array<out String>, grants: IntArray) {
        if (code != MICROPHONE) return super.onRequestPermissionsResult(code, names, grants)
        if (!awaitingPermission) return
        awaitingPermission = false
        if (grants.firstOrNull() != PackageManager.PERMISSION_GRANTED) {
            current?.finish(error = "permission")
        } else if (resumed) {
            current?.start()
        }
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        if (!awaitingPermission) current?.start()
    }

    override fun onPause() {
        resumed = false
        // A TV permission screen may pause or fully cover the activity. Only a
        // pending grant can survive this, and start() still requires onResume.
        if (!awaitingPermission) current?.finish()
        super.onPause()
    }

    override fun onDestroy() {
        current?.finish()
        channel?.setMethodCallHandler(null)
        channel = null
        super.onDestroy()
    }

    // Android recognition and MethodChannel calls stay on the main thread. Each callback
    // retains its own Search, so a cancelled request cannot complete a newer one.
    private inner class Search(private val result: MethodChannel.Result) : RecognitionListener {
        private var system: SpeechRecognizer? = null
        private var offline: OfflineVoice? = null
        private val usingSystem get() = current === this && system != null

        fun start() {
            if (system != null || offline != null || current !== this) return
            try {
                if (!SpeechRecognizer.isRecognitionAvailable(this@NakuVoiceActivity)) {
                    return startOffline()
                }
                val recognizer = SpeechRecognizer.createSpeechRecognizer(this@NakuVoiceActivity)
                system = recognizer
                recognizer.setRecognitionListener(this)
                deadline(3_500) { startOffline() }
                recognizer.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, "zh-CN")
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                    putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                    putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
                })
            } catch (_: Exception) {
                startOffline()
            }
        }

        private fun deadline(ms: Long, action: () -> Unit) {
            timer.removeCallbacksAndMessages(null)
            timer.postDelayed({ if (current === this) action() }, ms)
        }

        private fun releaseSystem() {
            val recognizer = system ?: return
            system = null
            runCatching { recognizer.cancel() }
            runCatching { recognizer.destroy() }
        }

        private fun startOffline() {
            if (current !== this || offline != null) return
            releaseSystem()
            channel?.invokeMethod("state", "preparing")
            deadline(45_000) { finish(error = "unavailable") }
            offline = OfflineVoice(applicationContext) { event, value ->
                if (current === this) {
                    when (event) {
                        "error" -> finish(error = value)
                        "result" -> complete(value)
                        else -> {
                            if (event == "state" && value == "listening") {
                                deadline(20_000) { finish(error = "failed") }
                            }
                            channel?.invokeMethod(event, value)
                        }
                    }
                }
            }.also { it.listen() }
        }

        fun finish(text: String = "", error: String? = null) {
            if (current !== this) return
            current = null
            timer.removeCallbacksAndMessages(null)
            releaseSystem()
            offline?.cancel()
            offline = null
            if (error != null) result.error(error, null, null) else result.success(text)
        }

        private fun complete(text: String) {
            if (text.isBlank()) finish(error = "silence") else finish(text.trim())
        }

        override fun onReadyForSpeech(params: Bundle?) {
            if (!usingSystem) return
            channel?.invokeMethod("state", "listening")
            deadline(8_000) {
                onEndOfSpeech()
                runCatching { system?.stopListening() }
            }
        }

        override fun onEndOfSpeech() {
            if (!usingSystem) return
            channel?.invokeMethod("state", "recognizing")
            deadline(4_000) { finish(error = "silence") }
        }

        private fun transcript(bundle: Bundle?) =
            bundle?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()

        override fun onPartialResults(partialResults: Bundle?) {
            if (usingSystem) channel?.invokeMethod("partial", transcript(partialResults))
        }

        override fun onResults(results: Bundle?) {
            if (usingSystem) complete(transcript(results))
        }

        override fun onError(error: Int) {
            if (!usingSystem) return
            when (error) {
                SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT ->
                    finish(error = "silence")
                SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> finish(error = "permission")
                SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> finish(error = "busy")
                else -> startOffline()
            }
        }

        override fun onBeginningOfSpeech() = Unit
        override fun onRmsChanged(rmsdB: Float) = Unit
        override fun onBufferReceived(buffer: ByteArray?) = Unit
        override fun onEvent(eventType: Int, params: Bundle?) = Unit
    }
}
