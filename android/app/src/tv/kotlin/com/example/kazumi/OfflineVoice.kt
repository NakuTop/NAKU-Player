package com.example.kazumi

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.util.Log
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import org.json.JSONObject
import org.vosk.Model
import org.vosk.Recognizer
import java.io.File
import java.io.IOException
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.zip.ZipInputStream

/** One short, in-memory utterance. Calls to Vosk, including disposal, are serialized. */
internal class OfflineVoice(
    private val context: Context,
    private val event: (String, String) -> Unit,
) {
    companion object {
        // This work is queued behind the utterance, not on the Android UI thread.
        fun similarTitle(title: String, choices: List<String>, deliver: (String?) -> Unit) {
            worker.execute {
                val value = runCatching {
                    NakuTVTitleSounds.match(title, choices)
                }.getOrNull()
                main.post { deliver(value) }
            }
        }

        private const val MODEL = "vosk-model-small-cn-0.22"
        private const val RATE = 16_000
        private const val TAG = "NakuVoice"
        private var lastSource: Int? = null
        private val main = Handler(Looper.getMainLooper())
        private val worker = ScheduledThreadPoolExecutor(1).apply {
            removeOnCancelPolicy = true
            setKeepAliveTime(60, TimeUnit.SECONDS)
            allowCoreThreadTimeOut(true)
        }
        private var model: Model? = null
        private var release: ScheduledFuture<*>? = null
        private val chineseBoundary = Regex("""(?<=[\u3400-\u9fff])\s+|\s+(?=[\u3400-\u9fff])""")
    }

    @Volatile private var cancelled = false
    @Volatile private var microphone: AudioRecord? = null

    private fun emit(name: String, value: String) {
        main.post { if (!cancelled) event(name, value) }
    }

    fun listen() {
        worker.execute {
            if (cancelled) return@execute
            release?.cancel(false)
            try {
                val loaded = model ?: loadModel()?.also { model = it } ?: return@execute
                if (cancelled) return@execute
                Recognizer(loaded, RATE.toFloat()).use { recognizer ->
                    if (!cancelled) emit("result", capture(recognizer))
                }
            } catch (_: SecurityException) {
                emit("error", "permission")
            } catch (e: InputFailure) {
                emit("error", e.code)
            } catch (_: LinkageError) {
                emit("error", "model")
            } catch (_: IOException) {
                emit("error", "model")
            } catch (_: Exception) {
                emit("error", "failed")
            } finally {
                release = worker.schedule({
                    model?.close()
                    model = null
                }, 45, TimeUnit.SECONDS)
            }
        }
    }

    @Synchronized fun cancel() {
        cancelled = true
        // Silence the mic immediately, even if the decoder is still processing a chunk.
        stopCapture()
    }

    @Synchronized private fun stopCapture() {
        val record = microphone ?: return
        microphone = null
        runCatching { record.stop() }
    }

    @Synchronized private fun startCapture(record: AudioRecord) {
        if (cancelled) return
        if (record.state != AudioRecord.STATE_INITIALIZED) throw IOException("No microphone")
        record.startRecording()
        if (record.recordingState != AudioRecord.RECORDSTATE_RECORDING) throw IOException("Audio unavailable")
        microphone = record
    }

    private class InputFailure(val code: String) : IOException()

    // Some TV audio policies advertise the recognition source but the HAL
    // refuses to open it. Probe ordinary capture sources one at a time. Do not
    // request privileged hotword/remote inputs or touch the system mic switch.
    @SuppressLint("MissingPermission")
    private fun readFrames(frames: java.util.concurrent.ArrayBlockingQueue<ShortArray>) {
        val manager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        if (manager.isMicrophoneMute) throw InputFailure("muted")
        val channel = AudioFormat.CHANNEL_IN_MONO
        val format = AudioFormat.ENCODING_PCM_16BIT
        val minimum = AudioRecord.getMinBufferSize(RATE, channel, format)
        if (minimum <= 0) throw InputFailure("input")
        val sources = listOfNotNull(lastSource, MediaRecorder.AudioSource.MIC,
            MediaRecorder.AudioSource.VOICE_RECOGNITION, MediaRecorder.AudioSource.DEFAULT).distinct()
        var silent = false
        val samples = ShortArray(RATE / 10)
        for (source in sources) {
            if (cancelled) return
            if (manager.isMicrophoneMute) throw InputFailure("muted")
            var record: AudioRecord? = null
            var announced = false
            try {
                val input = AudioRecord(source, RATE, channel, format, maxOf(minimum, RATE * 2))
                record = input
                startCapture(input)
                val began = SystemClock.elapsedRealtime()
                var before: ShortArray? = null
                var speech = false
                var quiet = 0
                var count = 0
                var buffered = 0
                while (!cancelled && microphone === input && count < RATE * 8) {
                    val elapsed = SystemClock.elapsedRealtime() - began
                    if (elapsed >= 8500 || !announced && elapsed >= 1200) break
                    // A nonblocking read lets cancellation and a stalled vendor
                    // driver release this source before testing the next one.
                    val n = input.read(samples, buffered, samples.size - buffered, AudioRecord.READ_NON_BLOCKING)
                    if (n < 0) throw IOException("Audio unavailable")
                    if (n == 0) {
                        SystemClock.sleep(20)
                        continue
                    }
                    buffered += n
                    if (buffered < samples.size) continue
                    buffered = 0
                    val frame = samples.copyOf()
                    val peak = frame.maxOf { kotlin.math.abs(it.toInt()) }
                    if (!announced) {
                        if (peak == 0) {
                            silent = true
                            continue
                        }
                        announced = true
                        lastSource = source
                        Log.i(TAG, "input=ready source=$source rate=$RATE")
                        emit("state", "listening")
                    }
                    count += frame.size
                    // Only trim very quiet edges. Keep pre-roll for soft consonants.
                    val audible = peak > 70
                    if (!speech && !audible) {
                        before = frame
                        continue
                    }
                    if (!speech) before?.let { frames.offer(it) }
                    speech = true
                    if (!frames.offer(frame)) throw InputFailure("busy")
                    quiet = if (audible) 0 else quiet + frame.size
                    if (quiet >= RATE * 9 / 10) break
                }
                if (cancelled || announced) return
            } catch (e: SecurityException) {
                throw e
            } catch (e: InputFailure) {
                throw e
            } catch (e: Exception) {
                if (announced) throw InputFailure("input")
                Log.i(TAG, "input=refused source=$source kind=${e.javaClass.simpleName}")
            } finally {
                stopCapture()
                record?.release()
            }
        }
        if (!cancelled) throw InputFailure(if (silent) "muted" else "input")
    }

    private fun capture(recognizer: Recognizer): String {
        // No audio leaves this in-memory queue. Keep one slot for the sentinel.
        val frames = java.util.concurrent.ArrayBlockingQueue<ShortArray>(82)
        val failure = java.util.concurrent.atomic.AtomicReference<Exception?>()
        val reader = Thread({
            try {
                readFrames(frames)
            } catch (e: Exception) {
                if (!cancelled) failure.set(e)
            } finally {
                frames.offer(ShortArray(0))
            }
        }, "NakuTVMic")
        reader.start()
        try {
            var previous = ""
            var nextPartial = 0L
            while (!cancelled) {
                val frame = frames.poll(9, TimeUnit.SECONDS) ?: throw InputFailure("input")
                if (frame.isEmpty()) break
                if (recognizer.acceptWaveForm(frame, frame.size)) {
                    val text = decode(recognizer.result)
                    if (text.isNotBlank()) {
                        stopCapture()
                        emit("state", "recognizing")
                        return text
                    }
                } else if (SystemClock.elapsedRealtime() >= nextPartial) {
                    val partial = decode(recognizer.partialResult, "partial")
                    if (partial != previous) emit("partial", partial)
                    previous = partial
                    nextPartial = SystemClock.elapsedRealtime() + 220
                }
            }
            if (cancelled) return ""
            failure.get()?.let { throw it }
            emit("state", "recognizing")
            return decode(recognizer.finalResult).ifBlank { previous }
        } finally {
            stopCapture()
            reader.join(300)
        }
    }

    private fun decode(json: String, key: String = "text") =
        JSONObject(json).optString(key).trim().replace(chineseBoundary, "")

    // Publish only a complete extraction. Interrupted installs are rebuilt on the next request.
    private fun loadModel(): Model? {
        val directory = File(context.noBackupFilesDir, "$MODEL-tv1")
        if (!directory.isDirectory) {
            val temp = File(context.noBackupFilesDir, "$MODEL.tmp")
            temp.deleteRecursively()
            if (!temp.mkdirs()) throw IOException("Model directory unavailable")
            try {
                val root = temp.canonicalPath + File.separator
                ZipInputStream(context.assets.open("$MODEL.zip").buffered()).use { zip ->
                    while (!cancelled) {
                        val entry = zip.nextEntry ?: break
                        if (entry.isDirectory || !entry.name.startsWith("$MODEL/")) continue
                        val target = File(temp, entry.name.removePrefix("$MODEL/"))
                        if (!target.canonicalPath.startsWith(root)) throw IOException("Invalid model path")
                        target.parentFile?.mkdirs()
                        target.outputStream().buffered().use { zip.copyTo(it, 64 * 1024) }
                    }
                }
                if (cancelled) return null
                // Use a bounded decoder for short TV commands. The full dictation
                // beam cannot keep up with the Honghu 818's little cores.
                val config = File(temp, "conf/model.conf")
                val limits = mapOf("--min-active" to "8", "--max-active" to "100",
                    "--beam" to "6.0", "--lattice-beam" to "1.2")
                val tuned = config.readLines().map { line ->
                    val key = line.substringBefore('=')
                    limits[key]?.let { "$key=$it" } ?: line
                }
                config.writeText(tuned.joinToString("\n", postfix = "\n"))
                if (!File(temp, "am/final.mdl").isFile || !File(temp, "conf/model.conf").isFile ||
                    !temp.renameTo(directory)) throw IOException("Incomplete voice model")
            } finally {
                temp.deleteRecursively()
            }
        }
        if (cancelled) return null
        return Model(directory.absolutePath)
    }
}
