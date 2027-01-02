package com.example.kazumi

import android.app.Activity
import android.app.Application
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.os.Looper
import android.os.Bundle
import android.util.Log
import android.view.PixelCopy
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.CaptioningManager
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.datasource.HttpDataSource
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.text.Cue
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.LoadControl
import androidx.media3.exoplayer.upstream.DefaultAllocator
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.video.VideoRendererEventListener
import androidx.media3.common.MimeTypes
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioOffloadSupport
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.ForwardingAudioSink
import androidx.media3.exoplayer.hls.HlsManifest
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.hls.playlist.DefaultHlsPlaylistTracker
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.LoadEventInfo
import androidx.media3.exoplayer.source.MediaLoadData
import androidx.media3.exoplayer.source.ConcatenatingMediaSource2
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.SampleQueue
import androidx.media3.exoplayer.upstream.Loader
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.extractor.mkv.MatroskaExtractor
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.PlayerView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import okhttp3.OkHttpClient
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.ProxySelector
import java.net.SocketAddress
import java.net.URI
import java.util.concurrent.TimeUnit

/** Native TV-only output: MediaCodec -> SurfaceView and AudioTrack passthrough.
 * No video pixels pass through Flutter textures or software color filters.
 */
@UnstableApi
class NakuTVPlayer(private val activity: Activity, engine: FlutterEngine) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler, Application.ActivityLifecycleCallbacks {
    private val messenger = engine.dartExecutor.binaryMessenger
    private val channel = MethodChannel(messenger, "naku/tv-player")
    private val miniRanges = MethodChannel(messenger, "naku/mini-ranges")
    private val events = EventChannel(messenger, "naku/tv-player/events")
    private val handler = Handler(Looper.getMainLooper())
    private val sessions = mutableMapOf<Int, Session>()
    private val surfaces = mutableMapOf<Int, MutableSet<TVView>>()
    private var sink: EventChannel.EventSink? = null
    private var disposed = false
    private var foreground = true
    // Direct by default. Public upstreams may explicitly opt into the selected
    // app/system proxy; NAS/loopback and redirect targets always bypass it.
    private val http = OkHttpClient.Builder()
        .proxy(Proxy.NO_PROXY)
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .followRedirects(true)
        .followSslRedirects(true)
        .build()

    init {
        activity.application.registerActivityLifecycleCallbacks(this)
        channel.setMethodCallHandler(this)
        events.setStreamHandler(this)
        engine.platformViewsController.registry.registerViewFactory(
            "naku/tv-video", object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
                override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
                    val id = ((args as? Map<*, *>)?.get("playerId") as? Number)?.toInt() ?: -1
                    return TVView(context, id)
                }
            }
        )
    }

    override fun onListen(arguments: Any?, eventSink: EventChannel.EventSink?) {
        sink = eventSink
        sessions.values.forEach { it.emit(full = true); it.refreshTicker() }
    }
    override fun onCancel(arguments: Any?) {
        sink = null
        sessions.values.forEach { it.refreshTicker() }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<Number>("id")?.toInt()
        if (disposed || id == null) {
            result.error("TV_PLAYER_CLOSED", "电视播放器已关闭", null)
            return
        }
        try {
            if (call.method == "create") {
                val session = sessions.getOrPut(id) {
                    Session(id, call.argument<Number>("miniDirectMbps")?.toDouble() ?: 0.0)
                }
                surfaces[id]?.forEach { it.attach() }
                session.emit(full = true)
                session.refreshTicker()
                result.success(null)
                return
            }
            val session = sessions[id]
            if (session == null) {
                result.error("TV_PLAYER_MISSING", "电视播放器尚未准备好", null)
                return
            }
            when (call.method) {
                "captionMask" -> {
                    if (call.argument<Number>("mediaEpoch")?.toInt() == session.mediaEpoch) {
                        session.maskCaptions(call.argument<Boolean>("hidden") == true)
                    }
                    result.success(null)
                    return
                }
                "captionProbe" -> {
                    probeCaption(session, call.argument<Number>("mediaEpoch")?.toInt(), result)
                    return
                }
                "screenshot" -> {
                    screenshot(id, call.argument<String>("format"), result)
                    return
                }
                "open" -> session.open(call)
                "play" -> session.player.play()
                "pause" -> session.player.pause()
                "stop" -> session.stop()
                "seek" -> session.seek((call.argument<Number>("positionMs")?.toLong() ?: 0L).coerceAtLeast(0))
                "deferBlockedIndex" -> session.deferBlockedIndex(call.argument<Number>("mediaEpoch")?.toInt())
                "volume" -> session.player.volume = (call.argument<Number>("value")?.toFloat() ?: 1f).coerceIn(0f, 1f)
                "rate" -> session.player.setPlaybackSpeed((call.argument<Number>("value")?.toFloat() ?: 1f).coerceIn(.25f, 3f))
                "audioPreference" -> session.setAudioPreference(call.argument<String>("language"))
                "captionInset" -> {
                    val fraction = call.argument<Number>("fraction")?.toFloat() ?: .08f
                    val size = call.argument<Number>("textSizeFraction")?.toFloat()
                    session.captionBottomFraction = if (fraction.isFinite()) fraction.coerceIn(.08f, .45f) else .08f
                    if (size != null && size.isFinite()) {
                        session.captionTextFraction = size.coerceIn(.027f, .096f)
                    }
                    val right = call.argument<Number>("rightInsetFraction")?.toFloat()
                    if (right != null && right.isFinite()) {
                        session.captionRightFraction = right.coerceIn(0f, .9f)
                    }
                    surfaces[id]?.forEach { it.updateCaptions() }
                }
                "track" -> session.selectTrack(call.argument<String>("type") ?: "", call.argument<String>("track") ?: "auto")
                "dispose" -> {
                    surfaces[id]?.forEach { it.view.player = null }
                    sessions.remove(id)?.close()
                }
                else -> { result.notImplemented(); return }
            }
            session.emit()
            session.refreshTicker()
            result.success(null)
        } catch (_: Exception) {
            // Never forward exception text, media URL, headers or NAS paths.
            result.error("TV_PLAYER_COMMAND", "电视播放器操作失败，请重试", null)
        }
    }

    private var captionThread: HandlerThread? = null
    private var captionProbeBusy = false

    // Read only the decoder's Surface, never the window. Media3's SubtitleView,
    // the Flutter SRT and comments are composited separately. A single sampled
    // frame is transient and only geometry, evidence and a cue ID cross the bridge.
    private fun probeCaption(session: Session, epoch: Int?, result: MethodChannel.Result) {
        val view = surfaces[session.id]?.firstOrNull { it.visible() && it.hasOutput(session.player) }
        val source = view?.view?.videoSurfaceView as? SurfaceView
        val media = session.mediaEpoch
        if (Build.VERSION.SDK_INT < 24 || captionProbeBusy || !foreground ||
            (epoch != null && epoch != media) || !session.canProbeCaption() ||
            view == null || source == null || source.width < 320 || source.height < 160) {
            result.success(null)
            return
        }
        val surface = source.holder.surface
        val generation = view.surfaceGeneration
        val scale = minOf(1f, 960f / source.width, 540f / source.height)
        val width = (source.width * scale).toInt()
        val height = (source.height * scale).toInt()
        val thread = captionThread ?: HandlerThread("NAKU-caption", android.os.Process.THREAD_PRIORITY_BACKGROUND)
            .also { it.start(); captionThread = it }
        val worker = Handler(thread.looper)
        captionProbeBusy = true
        fun finish(evidence: Map<String, Any>?) {
            handler.post {
                captionProbeBusy = false
                val current = !disposed && foreground && sessions[session.id] === session &&
                    session.mediaEpoch == media && session.canProbeCaption() &&
                    view.visible() && view.hasOutput(session.player, surface) &&
                    view.surfaceGeneration == generation
                result.success(if (current) evidence else null)
            }
        }
        worker.post {
            var frame: Bitmap? = null
            try {
                val image = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                frame = image
                PixelCopy.request(surface, image, { status ->
                    val evidence = try {
                        if (status != PixelCopy.SUCCESS) null else {
                            val rows = height * 2 / 5
                            val pixels = IntArray(rows * width)
                            image.getPixels(pixels, 0, width, 0, height - rows, width, rows)
                            NakuTVBurnedCaption.detect(pixels, width, height)
                        }
                    } catch (_: OutOfMemoryError) { null }
                      catch (_: RuntimeException) { null }
                    finally { image.recycle() }
                    finish(evidence)
                }, worker)
            } catch (_: OutOfMemoryError) {
                frame?.recycle()
                finish(null)
            } catch (_: RuntimeException) {
                frame?.recycle()
                finish(null)
            }
        }
    }

    private fun screenshot(id: Int, format: String?, result: MethodChannel.Result) {
        val surface = surfaces[id]?.firstOrNull { it.visible() }?.view?.videoSurfaceView as? SurfaceView
        if (Build.VERSION.SDK_INT < 24 || surface == null || !surface.holder.surface.isValid ||
            surface.width <= 0 || surface.height <= 0) {
            result.success(null)
            return
        }
        val preview = format == "image/jpeg-preview"
        val scale = if (preview) minOf(1f, 224f / surface.width, 126f / surface.height) else 1f
        val bitmap = try {
            Bitmap.createBitmap(maxOf(1, (surface.width * scale).toInt()),
                maxOf(1, (surface.height * scale).toInt()), Bitmap.Config.ARGB_8888)
        } catch (_: OutOfMemoryError) {
            result.success(null)
            return
        }
        val output = if (format == "image/png") Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG
        try {
            PixelCopy.request(surface, bitmap, { status ->
                if (status != PixelCopy.SUCCESS) {
                    bitmap.recycle()
                    result.success(null)
                } else {
                    Thread({
                        val bytes = try {
                            java.io.ByteArrayOutputStream().use { stream ->
                                if (bitmap.compress(output, if (preview) 72 else 92, stream)) stream.toByteArray() else null
                            }
                        } catch (_: RuntimeException) {
                            null
                        } finally {
                            bitmap.recycle()
                        }
                        handler.post { result.success(bytes) }
                    }, "NAKU-frame-export").start()
                }
            }, handler)
        } catch (_: IllegalArgumentException) {
            bitmap.recycle()
            result.success(null)
        }
    }

    private class TVProxySelector(private val upstream: Proxy) : ProxySelector() {
        override fun select(uri: URI?): List<Proxy> = listOf(
            if (uri == null || isLocalTarget(uri.host.orEmpty())) Proxy.NO_PROXY else upstream
        )
        override fun connectFailed(uri: URI?, sa: SocketAddress?, ioe: IOException?) {
            // Do not log URLs or credentials and never silently retry direct.
        }
        private fun isLocalTarget(host: String): Boolean {
            if (isLocalHost(host)) return true
            // OkHttp calls ProxySelector from its network worker, not UI. A
            // public-looking NAS hostname may resolve entirely to LAN. Mixed
            // or failed DNS remains on the explicitly selected upstream proxy.
            return try {
                val addresses = InetAddress.getAllByName(host)
                addresses.isNotEmpty() && addresses.all {
                    it.isLoopbackAddress || it.isLinkLocalAddress ||
                        it.isSiteLocalAddress || isLocalHost(it.hostAddress.orEmpty())
                }
            } catch (_: Exception) { false }
        }
        private fun isLocalHost(raw: String): Boolean {
            var host = raw.lowercase().removePrefix("[").removeSuffix("]")
            if (host.startsWith("::ffff:")) host = host.substring(7)
            if (host.isBlank() || (!host.contains('.') && !host.contains(':')) ||
                host == "localhost" || host.endsWith(".localhost") ||
                host.endsWith(".local") || host.endsWith(".lan") ||
                host == "::1" || host == "::" ||
                (host.contains(':') && (host.startsWith("fc") || host.startsWith("fd") ||
                    Regex("^fe[89ab]").containsMatchIn(host)))) return true
            val bytes = host.split('.').map { it.toIntOrNull() }
            if (bytes.size != 4 || bytes.any { it == null || it !in 0..255 }) return false
            val first = bytes[0]!!
            val second = bytes[1]!!
            return first == 0 || first == 10 || first == 127 ||
                (first == 169 && second == 254) ||
                (first == 172 && second in 16..31) ||
                (first == 192 && second == 168) ||
                (first == 100 && second in 64..127)
        }
    }

    private inner class Session(val id: Int, private val mediaMbps: Double) : Player.Listener, AnalyticsListener {
        private val backBufferMs = NakuTVPlayerEvents.backBufferMs(mediaMbps)
        private var backStartMs = 0L
        var captionBottomFraction = .08f
        var captionTextFraction = .048f
        var captionRightFraction = 0f
        var captionsMasked = false
            private set
        // Keep the selected track and cues alive. A manual choice can reveal
        // the current text immediately without a decoder restart or seek.
        fun maskCaptions(hidden: Boolean) {
            if (captionsMasked == hidden) return
            captionsMasked = hidden
            surfaces[id]?.forEach { it.applyCaptionMask() }
        }
        var firstFrame = false
        private var openedAtMs = 0L
        private var clockReported = false
        private var audioReported = false
        private var stableReported = false
        private var firstRolling = 0L
        private var firstPosition = 0L
        @Volatile private var seekStartedMs = 0L
        private var rebufferAtMs = 0L
        private var rebufferTotalMs = 0L
        private var routeMetrics = NakuTVPlayerEvents.RouteMetrics()
        private var seekTrialMs = 0L
        private var stableFromMs = 0L
        private var stablePosition = 0L
        private var seekStops = 0
        private var seekRebufferBaseline = 0L
        var closed = false
        var mediaEpoch = 0
            private set
        fun canProbeCaption() = !closed && gate.active(mediaEpoch) &&
            firstFrame && player.playbackState == Player.STATE_READY
        private var triedAudioFallback = false
        private val gate = NakuTVPlayerEvents.OutputGate()
        private var pendingFrameOutput: Any? = null
        private var retryWithoutCues: (() -> Unit)? = null
        private var resumeWithCues: ((Long) -> Unit)? = null
        private var startPositionMs = 0L
        private var loggedCue = false
        @Volatile private var indexedMini = false
        @Volatile private var miniRemux = false
        private val remuxLead = NakuTVPlayerEvents.RemuxLead()
        private var directOriginal = false
        private val originalResume = NakuTVPlayerEvents.OriginalResume()
        private var recoveringError: PlaybackException? = null
        private var compatibilityCheck: Runnable? = null
        private var compatibilityError: String? = null
        private var droppedFrames = 0
        private var diagnosticSegment = 0
        private var diagnosticPhase = ""
        private var diagnosticTime = -1000L
        private var nextPeerSample = 0L
        private var seekPosition: Long? = null
        fun resetDiagnostics() {
            diagnosticSegment++
            diagnosticPhase = ""
        }
        var trackRows: List<Map<String, Any?>> = emptyList()
        private var cues: List<String> = emptyList()
        private val packets = NakuTVPlayerEvents()
        private var scheduledInterval = 0L
        private val output = NakuTVCapabilities.display(activity)
        private val guardedAudio = NakuTVColorPolicy.legacyHuaweiAudio(
            Build.MODEL, Build.DEVICE, Build.PRODUCT, Build.BOARD, Build.HARDWARE,
            if (Build.VERSION.SDK_INT >= 31) Build.SOC_MODEL else null)
        private val rendererFactory = object : DefaultRenderersFactory(activity) {
            override fun buildAudioSink(context: Context, enableFloatOutput: Boolean,
                enableAudioOutputPlaybackParameters: Boolean): AudioSink? {
                val sink = super.buildAudioSink(context, enableFloatOutput,
                    enableAudioOutputPlaybackParameters) ?: return null
                if (!guardedAudio) return sink
                // Media3 checks direct AudioTrack support before asking the
                // codec selector. Keep risky inputs on the software -> PCM path.
                return object : ForwardingAudioSink(sink) {
                    private fun requiresPcm(format: Format) =
                        NakuTVColorPolicy.needsSoftwareAudio(guardedAudio, format.sampleMimeType)
                    override fun supportsFormat(format: Format): Boolean =
                        !requiresPcm(format) && super.supportsFormat(format)
                    override fun getFormatSupport(format: Format): Int =
                        if (requiresPcm(format)) AudioSink.SINK_FORMAT_UNSUPPORTED
                        else super.getFormatSupport(format)
                    override fun getFormatOffloadSupport(format: Format): AudioOffloadSupport =
                        if (requiresPcm(format)) AudioOffloadSupport.DEFAULT_UNSUPPORTED
                        else super.getFormatOffloadSupport(format)
                }
            }
            override fun buildVideoRenderers(context: Context, extensionRendererMode: Int,
                mediaCodecSelector: MediaCodecSelector, enableDecoderFallback: Boolean,
                eventHandler: Handler, eventListener: VideoRendererEventListener,
                allowedVideoJoiningTimeMs: Long, out: java.util.ArrayList<Renderer>) {
                out.add(NakuTVVideoRenderer(context, mediaCodecSelector, enableDecoderFallback,
                    eventHandler, eventListener, allowedVideoJoiningTimeMs, getCodecAdapterFactory()))
            }
        }
            .apply {
                if (NakuTVColorPolicy.preferFfmpegAudio(guardedAudio, Build.VERSION.SDK_INT)) {
                    // Media3 inserts FfmpegAudioRenderer first. Video still uses
                    // the single SurfaceView hardware renderer built above.
                    setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_PREFER)
                }
                if (NakuTVColorPolicy.legacyHuawei(Build.MODEL)) {
                    forceDisableMediaCodecAsynchronousQueueing()
                }
            }
            .setEnableDecoderFallback(true)
            .setMediaCodecSelector { mimeType, secure, tunneling ->
                val decoders = MediaCodecSelector.DEFAULT.getDecoderInfos(mimeType, secure, tunneling)
                if (guardedAudio && mimeType.startsWith("audio/")) {
                    val safe = decoders.filter { NakuTVColorPolicy.safeAudioDecoder(
                        guardedAudio, mimeType, it.name, it.softwareOnly) }
                    if (safe.size != decoders.size) {
                        Log.i("NAKU-TV", "id=$id guardedAudio=$mimeType softwareCandidates=${safe.size}")
                    }
                    return@setMediaCodecSelector safe.sortedByDescending { it.softwareOnly }
                }
                // Keep the default video list hardware-only. Only the renderer
                // sees the exact format and can append a bounded AVC fallback.
                decoders.filter { NakuTVColorPolicy.allowDecoder(mimeType,
                    it.hardwareAccelerated, it.softwareOnly, output.dolbyVision) }
            }
        private val trackSelector = DefaultTrackSelector(activity).apply {
            val audioFormats = if (guardedAudio) {
                // Prefer a TV-decodable mix to bitstream-only surround on the
                // same language. Explicit track overrides still take priority.
                arrayOf(MimeTypes.AUDIO_AAC, MimeTypes.AUDIO_MPEG, MimeTypes.AUDIO_OPUS,
                    MimeTypes.AUDIO_FLAC, MimeTypes.AUDIO_AC3, MimeTypes.AUDIO_E_AC3,
                    MimeTypes.AUDIO_E_AC3_JOC, MimeTypes.AUDIO_DTS, MimeTypes.AUDIO_DTS_HD,
                    MimeTypes.AUDIO_TRUEHD)
            } else arrayOf(MimeTypes.AUDIO_E_AC3_JOC, MimeTypes.AUDIO_TRUEHD,
                MimeTypes.AUDIO_E_AC3, MimeTypes.AUDIO_AC3, MimeTypes.AUDIO_DTS_HD,
                MimeTypes.AUDIO_DTS, MimeTypes.AUDIO_AAC)
            parameters = buildUponParameters()
                .setExceedRendererCapabilitiesIfNecessary(false)
                .setPreferredAudioMimeTypes(*audioFormats)
                .build()
        }
        private val peerReserve = NakuTVPlayerEvents.PeerReserve()
        @Volatile private var peerPlayback = false
        @Volatile private var networkHls = false
        // Keep Media3 in charge of loading, memory pressure and player
        // lifecycle. HLS goes through loopback (local), so keep both pairs
        // aligned. Refill before the 30s speculative-prefetch gate closes.
        // The allocator target still limits how much high-bitrate video fits.
        private val loadControl = object : DefaultLoadControl(
            DefaultAllocator(true, C.DEFAULT_BUFFER_SEGMENT_SIZE),
            36_000, 36_000, 75_000, 75_000, 1_000, 1_000, 2_500, 2_500,
            NakuTVPlayerEvents.TARGET_BUFFER_BYTES, false, false, backBufferMs, backBufferMs >= 12_000
        ) {
            override fun shouldStartPlayback(parameters: LoadControl.Parameters): Boolean {
                if (!super.shouldStartPlayback(parameters)) return false
                if ((!peerPlayback && !networkHls) || !parameters.playWhenReady) return true
                val last = parameters.lastRebufferRealtimeMs
                val recoveringMs = if (last < 0) 0L else SystemClock.elapsedRealtime() - last
                if (!peerPlayback && seekStartedMs != 0L && !parameters.rebuffering) return true
                if (!peerPlayback) return NakuTVPlayerEvents.regularBufferReady(
                    parameters.bufferedDurationUs, parameters.playbackSpeed,
                    parameters.rebuffering, recoveringMs,
                    getAllocator(parameters.playerId).totalBytesAllocated)
                if (miniRemux && remuxLead.ready(
                    parameters.bufferedDurationUs, parameters.playbackSpeed,
                    parameters.rebuffering, SystemClock.elapsedRealtime())) return true
                if (indexedMini && peerReserve.indexedReady(
                    parameters.bufferedDurationUs, parameters.playbackSpeed,
                    parameters.rebuffering, SystemClock.elapsedRealtime())) return true
                return peerReserve.ready(
                    parameters.bufferedDurationUs, parameters.playbackSpeed,
                    parameters.rebuffering, last, recoveringMs,
                    getAllocator(parameters.playerId).totalBytesAllocated)
            }
        }
        val player: ExoPlayer = ExoPlayer.Builder(activity, rendererFactory)
            .setLoadControl(loadControl)
            .setTrackSelector(trackSelector)
            .build().apply {
                setAudioAttributes(AudioAttributes.DEFAULT, true)
                setHandleAudioBecomingNoisy(true)
                setWakeMode(C.WAKE_MODE_NETWORK)
                setVideoChangeFrameRateStrategy(C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_ONLY_IF_SEAMLESS)
                addListener(this@Session)
                addAnalyticsListener(this@Session)
            }
        private val ticker: Runnable = object : Runnable {
            override fun run() {
                scheduledInterval = 0L
                if (closed) return
                recoverOriginalStart()
                emit()
                refreshTicker()
            }
        }
        fun refreshTicker() {
            if (closed || disposed) {
                handler.removeCallbacks(ticker)
                scheduledInterval = 0L
                return
            }
            val visible = surfaces[id]?.any { it.visible() } == true
            val interval = NakuTVPlayerEvents.pollIntervalMs(player.isPlaying,
                player.playWhenReady, player.playbackState == Player.STATE_BUFFERING,
                foreground, visible, sink != null, closed)
            if (interval == scheduledInterval) return
            handler.removeCallbacks(ticker)
            scheduledInterval = interval
            if (interval > 0L) handler.postDelayed(ticker, interval)
        }

        private fun cancelCompatibilityCheck() {
            compatibilityCheck?.let { handler.removeCallbacks(it) }
            compatibilityCheck = null
        }

        fun stop() {
            originalResume.cancel()
            gate.cancel()
            retryWithoutCues = null
            resumeWithCues = null
            recoveringError = null
            pendingFrameOutput = null
            cancelCompatibilityCheck()
            player.stop()
        }

        fun deferBlockedIndex(epoch: Int?) {
            val retry = retryWithoutCues ?: return
            if (epoch != mediaEpoch || disposed || closed || !foreground ||
                player.playerError != null || !NakuTVPlayerEvents.canDeferIndex(
                    peerPlayback, gate.active(mediaEpoch), firstFrame,
                    pendingFrameOutput != null || player.videoFormat != null,
                    player.playWhenReady, maxOf(startPositionMs, player.currentPosition))) return
            retryWithoutCues = null
            Log.i("NAKU-TV", "id=$id session=$mediaEpoch retry=delayed-index")
            retry()
        }

        private val seekWindow = NakuTVPlayerEvents.SeekWindow()
        fun seek(positionMs: Long) {
            if (!seekWindow.accept(mediaEpoch, positionMs, SystemClock.elapsedRealtime())) {
                Log.i("NAKU-TV", "session=$mediaEpoch seekCoalesced=true")
                return
            }
            suspendRouteMetrics()
            if (!indexedMini) peerReserve.reset()
            originalResume.cancel()
            startPositionMs = positionMs
            if (directOriginal && !player.isCurrentMediaItemSeekable) {
                originalResume.arm(mediaEpoch, positionMs)
            }
            val indexed = resumeWithCues
            if (indexed != null && positionMs > 0 && !player.isCurrentMediaItemSeekable) {
                resumeWithCues = null
                indexed(positionMs)
            } else {
                if (indexedMini) {
                    val delta = positionMs - player.currentPosition
                    val prior = player.totalBufferedDuration
                    val retained = peerReserve.beginSeek(prior, delta, backBufferMs.toLong(), SystemClock.elapsedRealtime())
                    Log.i("NAKU-TV", "session=$mediaEpoch jumpMs=$delta backMs=$backBufferMs priorMs=$prior retained=$retained")
                }
                if ((networkHls || peerPlayback) && firstFrame) {
                    seekStartedMs = SystemClock.elapsedRealtime()
                    if (indexedMini) {
                        seekTrialMs = seekStartedMs
                        stableFromMs = 0L
                        seekStops = 0
                        seekRebufferBaseline = rebufferTotalMs
                    }
                    rebufferAtMs = 0L
                }
                player.seekTo(positionMs)
                if (player.playbackState == Player.STATE_READY) reportSeekReady()
            }
        }

        fun prepareIfReady() {
            if (closed || disposed || !gate.prepare(mediaEpoch, foreground,
                    surfaces[id]?.any { it.hasOutput(player) } == true)) return
            Log.i("NAKU-TV", "id=$id session=$mediaEpoch surfaceReadyMs=${SystemClock.elapsedRealtime() - openedAtMs}")
            player.prepare()
        }

        fun open(call: MethodCall) {
            val url = call.argument<String>("url") ?: throw IllegalArgumentException()
            val uri = Uri.parse(url)
            require(uri.scheme in setOf("http", "https", "file", "content"))
            val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
            val proxyArgs = call.argument<Map<String, Any?>>("proxy")
            val fastPath = call.argument<Boolean>("indexedMini") == true &&
                call.argument<Boolean>("originalPlayback") == true &&
                uri.scheme == "http" && uri.host == "127.0.0.1" &&
                uri.port > 0 && uri.pathSegments.size == 2 &&
                uri.lastPathSegment in setOf("video.mp4", "video.mkv")
            val client = if (fastPath) {
                http.newBuilder().proxy(Proxy.NO_PROXY)
                    .followRedirects(false).followSslRedirects(false)
                    .retryOnConnectionFailure(false)
                    .addInterceptor(NakuMiniRange(miniRanges, handler, url)).build()
            } else if (proxyArgs == null) http else {
                val scheme = proxyArgs["scheme"] as? String ?: throw IllegalArgumentException()
                val host = proxyArgs["host"] as? String ?: throw IllegalArgumentException()
                val port = (proxyArgs["port"] as? Number)?.toInt() ?: 0
                require(scheme in setOf("http", "socks", "socks5"))
                require(host.isNotBlank() && host.length <= 253 && !host.any { it.isWhitespace() || it in "/@" } && port in 1..65535)
                val type = if (scheme == "http") Proxy.Type.HTTP else Proxy.Type.SOCKS
                val proxy = Proxy(type, InetSocketAddress.createUnresolved(host, port))
                http.newBuilder().proxy(null).proxySelector(TVProxySelector(proxy)).build()
            }
            val dataSource = DefaultDataSource.Factory(activity,
                OkHttpDataSource.Factory(client).setDefaultRequestProperties(headers))
            val factory = DefaultMediaSourceFactory(dataSource)
            // Keep teardown events on the old generation, including during a
            // retry on the same PlayerView. A detached output must not prepare.
            stop()
            player.clearMediaItems()
            peerReserve.reset()
            peerPlayback = call.argument<Boolean>("originalPlayback") == true &&
                uri.scheme == "http" && uri.host == "127.0.0.1"
            directOriginal = NakuTVPlayerEvents.isDirectOriginal(
                peerPlayback, call.argument<String>("mimeType"), uri.lastPathSegment)
            networkHls = !peerPlayback && uri.scheme in setOf("http", "https") &&
                call.argument<String>("mimeType") == "application/x-mpegURL"
            remuxLead.reset()
            miniRemux = peerPlayback && !directOriginal && call.argument<Boolean>("miniRemux") == true
            indexedMini = directOriginal && call.argument<Boolean>("indexedMini") == true
            if (indexedMini) peerReserve.enableMiniRecovery()
            if (indexedMini && call.argument<Boolean>("measuredSlowMini") == true) {
                peerReserve.beginPacedStart(mediaMbps)
            }
            startPositionMs = (call.argument<Number>("positionMs")?.toLong() ?: 0L).coerceAtLeast(0)
            backStartMs = startPositionMs
            mediaEpoch = call.argument<Number>("mediaEpoch")?.toInt() ?: (mediaEpoch + 1)
            firstFrame = false
            maskCaptions(false)
            clockReported = false
            audioReported = false
            stableReported = false
            firstRolling = 0L
            openedAtMs = SystemClock.elapsedRealtime()
            seekStartedMs = 0L
            rebufferAtMs = 0L
            rebufferTotalMs = 0L
            routeMetrics = NakuTVPlayerEvents.RouteMetrics()
            seekTrialMs = 0L
            stableFromMs = 0L
            nextPeerSample = openedAtMs + 15_000L
            droppedFrames = 0
            resetDiagnostics()
            seekPosition = null
            compatibilityError = null
            loggedCue = false
            trackRows = emptyList()
            if (indexedMini) Log.i("NAKU-TV", "id=$id session=$mediaEpoch indexed=true mediaKbps=${(mediaMbps * 1000).toInt()} backMs=$backBufferMs")
            triedAudioFallback = false
            cues = emptyList()
            packets.invalidate()
            setAudioPreference(call.argument<String>("audioLanguage"), resetSelection = true)
            // Reset the previous item's text disable flag and override before
            // preparing the new one. Flutter restores explicit choices by
            // language/role once the final groups have been published.
            player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                .setPreferredTextLanguage(if (peerPlayback) "zh" else null)
                .build()
            val item = MediaItem.Builder().setUri(uri).setMediaId("$id:$mediaEpoch")
            call.argument<String>("mimeType")?.let { item.setMimeType(it) }
            val media = item.build()
            if (uri.scheme == "http" && uri.host == "127.0.0.1" &&
                uri.lastPathSegment?.endsWith(".mkv", ignoreCase = true) == true) {
                retryWithoutCues = {
                    val linear = DefaultExtractorsFactory().setMatroskaExtractorFlags(
                        MatroskaExtractor.FLAG_DISABLE_SEEK_FOR_CUES)
                    val source = DefaultMediaSourceFactory(dataSource, linear).createMediaSource(media)
                    // Linear startup does not expose a seek map. On a later
                    // explicit scrub, retry the index with the same warm file.
                    resumeWithCues = { target ->
                        pendingFrameOutput = null
                        resetDiagnostics()
                        player.setMediaSource(factory.createMediaSource(media), target)
                        gate.arm(mediaEpoch)
                        prepareIfReady()
                    }
                    pendingFrameOutput = null
                    openedAtMs = SystemClock.elapsedRealtime()
                    resetDiagnostics()
                    player.setMediaSource(source)
                    gate.arm(mediaEpoch)
                    prepareIfReady()
                }
            }
            val parts = call.argument<List<Map<String, Any>>>("biliParts")
            if (parts != null) {
                require(parts.size in 1..128 && parts.first()["video"] == url)
                fun stream(raw: Any?): MediaSource {
                    val track = Uri.parse(raw as String)
                    require(track.scheme == "https" && track.userInfo == null &&
                        track.port in listOf(-1,443) && track.host?.endsWith(".bilivideo.com") == true)
                    // The analytics listener rejects frames belonging to a stale
                    // window. Both tracks and the joined timeline must carry the
                    // current epoch, otherwise a visible movie times out at 30 s.
                    return factory.createMediaSource(MediaItem.Builder()
                        .setMediaId(media.mediaId).setUri(track).build())
                }
                fun compose(part: Map<String, Any>): MediaSource {
                    val video = stream(part["video"])
                    val audio = part["audio"] ?: return video
                    return MergingMediaSource(true, true, video, stream(audio))
                }
                val source = if (parts.size == 1) compose(parts.first()) else {
                    val builder = ConcatenatingMediaSource2.Builder().setMediaItem(media)
                    for (part in parts) builder.add(compose(part), (part["duration"] as Number).toLong())
                    builder.build()
                }
                player.setMediaSource(source, startPositionMs)
            } else if (peerPlayback && uri.port > 0 && uri.pathSegments.size == 2 &&
                uri.lastPathSegment == "index.m3u8") {
                // Mini freezes its EVENT playlist when the TV has enough buffered.
                // Keep HTTP failures and the player's stall monitor, but don't
                // treat a paused encoder as a stalled live broadcast after 3.5 segments.
                val source = HlsMediaSource.Factory(dataSource)
                    .setPlaylistTrackerFactory { upstream, policy, parser, cmcd, executor ->
                        DefaultHlsPlaylistTracker(upstream, policy, parser, cmcd,
                            Double.POSITIVE_INFINITY, executor)
                    }
                    .createMediaSource(media)
                player.setMediaSource(source, startPositionMs)
            } else if (peerPlayback) {
                // Bind the requested offset to this file before prepare, not a
                // separate seek against Media3's temporary placeholder timeline.
                if (directOriginal) originalResume.arm(mediaEpoch, startPositionMs)
                player.setMediaSource(factory.createMediaSource(media), startPositionMs)
            } else {
                player.setMediaSource(factory.createMediaSource(media))
                player.seekTo(startPositionMs)
            }
            player.playWhenReady = call.argument<Boolean>("play") ?: true
            gate.arm(mediaEpoch)
            prepareIfReady()
            emit(full = true)
            refreshTicker()
        }

        // Runs on the existing foreground ticker. Sample codec counters at most
        // once per second during steady playback, without per-frame callbacks.
        @Suppress("DEPRECATION")
        private fun sampleDiagnostics(full: Boolean): Map<String, Any?>? {
            val now = SystemClock.elapsedRealtime()
            if (player.isPlaying && seekPosition?.let { player.currentPosition >= it + 250L } == true) seekPosition = null
            val phase = when {
                player.playbackState == Player.STATE_ENDED -> "ended"
                player.playbackState == Player.STATE_IDLE -> "idle"
                !player.playWhenReady -> "paused"
                player.playbackSuppressionReason != Player.PLAYBACK_SUPPRESSION_REASON_NONE -> "waiting"
                seekPosition != null -> "seeking"
                !firstFrame -> "starting"
                player.playbackState == Player.STATE_BUFFERING -> "buffering"
                player.isPlaying -> "playing"
                else -> "waiting"
            }
            if (!foreground || (!full && phase == diagnosticPhase && now - diagnosticTime < 1000)) return null
            routeMetrics.phase(now, phase == "playing", phase == "buffering")
            diagnosticPhase = phase
            diagnosticTime = now
            val counters = player.videoDecoderCounters
            counters?.ensureUpdated()
            if (!stableReported && firstFrame) {
                if (phase != "playing") {
                    firstRolling = 0L
                } else if (firstRolling == 0L) {
                    firstRolling = now
                    firstPosition = player.currentPosition
                } else if (now - firstRolling >= 1000L && player.currentPosition > firstPosition + 300L) {
                    stableReported = true
                    Log.i("NAKU-TV", "session=$mediaEpoch rollingMs=${now - openedAtMs} audio=$audioReported aheadMs=${player.totalBufferedDuration}")
                }
            }
            if (indexedMini && seekTrialMs != 0L) {
                if (phase != "playing") {
                    stableFromMs = 0L
                } else if (stableFromMs == 0L) {
                    stableFromMs = now
                    stablePosition = player.currentPosition
                } else if (now - stableFromMs >= 15000L && player.currentPosition - stablePosition >= 5000L) {
                    Log.i("NAKU-TV", "session=$mediaEpoch seekStableMs=${now-seekTrialMs} " +
                        "stops=$seekStops refillMs=${rebufferTotalMs-seekRebufferBaseline} aheadMs=${player.totalBufferedDuration}")
                    seekTrialMs = 0L
                }
            }
            val route = if (networkHls) routeMetrics.snapshot() else null
            if (route != null && firstFrame && now >= nextPeerSample) {
                nextPeerSample = now + 15_000L
                Log.i("NAKU-TV", "id=$id session=$mediaEpoch playbackRoute playedMs=${route["playedMs"]} " +
                    "mediaBps=${route["mediaBitrateBps"]} networkBytes=${route["networkBytes"]} " +
                    "networkMbps=${route["networkMbps"]} stalls=${route["rebufferCount"]} stallMs=${route["rebufferMs"]}")
            }
            if (peerPlayback && firstFrame && now >= nextPeerSample) {
                nextPeerSample = now + 15_000L
                // Reuse the HUD counters. No extra timer, frame listener, titles or URLs.
                Log.i("NAKU-TV", "id=$id session=$mediaEpoch phase=$phase " +
                    "elapsedMs=${now - openedAtMs} aheadMs=${player.totalBufferedDuration} " +
                    "rendered=${counters?.renderedOutputBufferCount} dropped=${counters?.droppedBufferCount} " +
                    "rebufferTotalMs=$rebufferTotalMs")
            }
            return mapOf("segment" to diagnosticSegment, "time" to now, "phase" to phase,
                "route" to route,
                "ahead" to player.totalBufferedDuration.coerceAtLeast(0L),
                "refillMs" to if (indexedMini && phase == "buffering")
                    peerReserve.refillRemaining(rebufferAtMs, now) else 0L,
                "refillTargetMs" to if (indexedMini && phase == "buffering")
                    peerReserve.targetMs() else 0L,
                "decoder" to counters?.let { System.identityHashCode(it) },
                "decoderActive" to counters?.let { it.decoderInitCount > it.decoderReleaseCount },
                "queuedVideoInputs" to counters?.queuedInputBufferCount,
                "dropped" to counters?.droppedBufferCount, "rendered" to counters?.renderedOutputBufferCount,
                "fps" to player.videoFormat?.frameRate?.toDouble(),
                "rate" to player.playbackParameters.speed.toDouble(),
                "hz" to runCatching { activity.windowManager.defaultDisplay.refreshRate.toDouble() }.getOrNull())
        }

        fun emit(extra: Map<String, Any?> = emptyMap(), full: Boolean = false) {
            if (closed || disposed || sink == null) return
            val state = player.playbackState
            val size = player.videoSize
            val snapshot = NakuTVPlayerEvents.Snapshot(
                player.currentPosition.coerceAtLeast(0L),
                player.duration.coerceAtLeast(0L),
                player.bufferedPosition.coerceAtLeast(0L),
                // Requested play remains true during buffering; idle is stopped.
                player.playWhenReady && (state == Player.STATE_READY || state == Player.STATE_BUFFERING),
                state == Player.STATE_BUFFERING, state == Player.STATE_ENDED,
                firstFrame,
                if (firstFrame && size.width <= 0) player.videoFormat?.width ?: 0 else size.width,
                if (firstFrame && size.height <= 0) player.videoFormat?.height ?: 0 else size.height)
            val replayError = if (full) (compatibilityError ?: player.playerError?.takeUnless {
                it === recoveringError
            }?.let {
                playbackError(it)
            })?.let { mapOf("error" to it) } ?: emptyMap() else emptyMap()
            val metadata = if (full) mapOf("tracks" to trackRows, "cues" to cues) + replayError + extra else extra
            val diagnostics = sampleDiagnostics(full)
            val packet = packets.packet(id, snapshot, if (diagnostics == null) metadata else
                metadata + ("tvDiagnostics" to diagnostics), full) ?: return
            // Duration of a growing EVENT is not the original film duration.
            if (peerPlayback && (player.currentManifest as? HlsManifest)?.mediaPlaylist?.hasEndTag == true &&
                player.duration > 0L) {
                packet["finalWindowMs"] = player.duration
            }
            if (peerPlayback && !directOriginal && backBufferMs > 0 && firstFrame) {
                packet["miniBehindMs"] = NakuTVPlayerEvents.retainedBehind(
                    backStartMs, player.currentPosition, backBufferMs)
            }
            if (indexedMini) packet["indexedOriginal"] = player.isCurrentMediaItemSeekable
            packet["mediaEpoch"] = mediaEpoch
            sink?.success(packet)
        }

        private fun fact(value: String): String = value.replace(Regex("[^A-Za-z0-9_./+\\-]"), "_").take(128)
        fun suspendRouteMetrics() = routeMetrics.phase(SystemClock.elapsedRealtime(), false, false)

        override fun onLoadCompleted(eventTime: AnalyticsListener.EventTime,
            loadEventInfo: LoadEventInfo, mediaLoadData: MediaLoadData) {
            if (closed || !foreground || !networkHls || !gate.active(mediaEpoch) ||
                mediaLoadData.dataType != C.DATA_TYPE_MEDIA ||
                mediaLoadData.trackType == C.TRACK_TYPE_AUDIO ||
                mediaLoadData.trackType == C.TRACK_TYPE_TEXT ||
                mediaLoadData.mediaStartTimeMs < 0 ||
                mediaLoadData.mediaEndTimeMs <= mediaLoadData.mediaStartTimeMs ||
                eventTime.windowIndex !in 0 until eventTime.timeline.windowCount) return
            val item = eventTime.timeline.getWindow(eventTime.windowIndex,
                androidx.media3.common.Timeline.Window()).mediaItem
            if (item.mediaId != "$id:$mediaEpoch") return
            val uri = loadEventInfo.uri
            // Disk and warm probe hits are real media but not network samples.
            // Only the app's own loopback relay can mark a fresh upstream GET.
            val upstream = when {
                uri.scheme !in setOf("http", "https") -> false
                uri.host == "127.0.0.1" -> item.localConfiguration?.uri?.authority == uri.authority &&
                    loadEventInfo.responseHeaders.entries.any {
                        it.key.equals("X-Naku-Origin", ignoreCase = true) && it.value.singleOrNull() == "fresh"
                    }
                uri.host == "localhost" || uri.host == "[::1]" || uri.host == "::1" ||
                    uri.host?.startsWith("127.") == true -> false
                else -> true
            }
            routeMetrics.segment(loadEventInfo.elapsedRealtimeMs, loadEventInfo.loadDurationMs,
                loadEventInfo.bytesLoaded, mediaLoadData.mediaEndTimeMs - mediaLoadData.mediaStartTimeMs,
                upstream)
        }

        override fun onVideoDecoderInitialized(eventTime: AnalyticsListener.EventTime,
            decoderName: String, initializedTimestampMs: Long, initializationDurationMs: Long) {
            val name = fact(decoderName)
            Log.i("NAKU-TV", "video-decoder=$name output=SurfaceView initMs=$initializationDurationMs")
            emit(mapOf("videoDecoder" to name))
        }
        override fun onVideoInputFormatChanged(eventTime: AnalyticsListener.EventTime,
            format: Format, decoderReuseEvaluation: DecoderReuseEvaluation?) {
            val color = format.colorInfo
            Log.i("NAKU-TV", "video-format=${fact(format.sampleMimeType.orEmpty())} size=${format.width}x${format.height} colorSpace=${color?.colorSpace} colorRange=${color?.colorRange} transfer=${color?.colorTransfer} dvProfile=${NakuTVColorPolicy.dolbyProfile(format.codecs)} panelDV=${output.dolbyVision}")
            emit(mapOf("videoCodec" to fact(format.sampleMimeType.orEmpty()),
                "dolbyProfile" to NakuTVColorPolicy.dolbyProfile(format.codecs),
                "colorMode" to NakuTVColorPolicy.mode(format.sampleMimeType, format.codecs,
                    color?.colorTransfer ?: -1, color?.colorRange ?: -1,
                    output.known, output.dolbyVision, output.hdr10, output.hlg)))
        }
        override fun onDroppedVideoFrames(eventTime: AnalyticsListener.EventTime,
            droppedFrames: Int, elapsedMs: Long) {
            this.droppedFrames += droppedFrames
            Log.i("NAKU-TV", "droppedFrames=$droppedFrames elapsedMs=$elapsedMs total=${this.droppedFrames}")
            emit(mapOf("droppedFrames" to this.droppedFrames))
        }
        override fun onAudioPositionAdvancing(eventTime: AnalyticsListener.EventTime, playoutStartSystemTimeMs: Long) {
            if (!audioReported && !closed && eventTime.realtimeMs >= openedAtMs && gate.active(mediaEpoch)) {
                audioReported = true
                Log.i("NAKU-TV", "session=$mediaEpoch audioClockMs=${eventTime.realtimeMs - openedAtMs}")
            }
        }

        override fun onAudioTrackInitialized(eventTime: AnalyticsListener.EventTime,
            audioTrackConfig: AudioSink.AudioTrackConfig) {
            Log.i("NAKU-TV", "audio-encoding=${audioTrackConfig.encoding} sampleRate=${audioTrackConfig.sampleRate} channels=${audioTrackConfig.channelConfig} offload=${audioTrackConfig.offload} tunneling=${audioTrackConfig.tunneling}")
            emit(mapOf("audioEncoding" to audioTrackConfig.encoding))
        }
        override fun onAudioDecoderInitialized(eventTime: AnalyticsListener.EventTime,
            decoderName: String, initializedTimestampMs: Long, initializationDurationMs: Long) {
            Log.i("NAKU-TV", "id=$id session=$mediaEpoch audio-decoder=${fact(decoderName)} initMs=$initializationDurationMs")
        }
        private fun failOriginalPosition(reason: String) {
            if (closed || !gate.active(mediaEpoch) || compatibilityError != null) return
            Log.i("NAKU-TV", "id=$id session=$mediaEpoch positionFailure=$reason")
            // The existing format recovery path can request a Mini remux at
            // the original movie time instead of playing this file from zero.
            compatibilityError = "原画无法定位到指定进度（3901）"
            stop()
            emit(mapOf("error" to compatibilityError))
        }

        private fun recoverOriginalStart() {
            if (!directOriginal || !foreground || !gate.active(mediaEpoch) ||
                player.playbackState != Player.STATE_READY) return
            val target = originalResume.recover(mediaEpoch, SystemClock.elapsedRealtime(),
                player.isCurrentMediaItemSeekable, player.currentPosition, player.duration,
                firstFrame && player.isPlaying)
            if (target == NakuTVPlayerEvents.OriginalResume.UNSEEKABLE) {
                failOriginalPosition("unseekable")
                return
            }
            if (target < 0L) return
            Log.i("NAKU-TV", "session=$mediaEpoch retry=original-start-position")
            player.seekTo(target)
        }

        private fun reportSeekReady() {
            val start = seekStartedMs
            if (start == 0L) return
            seekStartedMs = 0L
            Log.i("NAKU-TV", "session=$mediaEpoch seekReadyMs=${SystemClock.elapsedRealtime() - start} aheadMs=${player.totalBufferedDuration}")
        }

        override fun onPlaybackStateChanged(playbackState: Int) {
            if (playbackState == Player.STATE_READY) reportSeekReady()
            if (playbackState == Player.STATE_ENDED || playbackState == Player.STATE_IDLE) seekStartedMs = 0L
            val now = SystemClock.elapsedRealtime()
            if (peerPlayback && playbackState == Player.STATE_READY) {
                recoverOriginalStart()
                if (indexedMini) peerReserve.resume()
                Log.i("NAKU-TV", "session=$mediaEpoch peerReadyMs=${now - openedAtMs} aheadMs=${player.totalBufferedDuration} dropped=$droppedFrames")
            }
            if (playbackState == Player.STATE_BUFFERING && firstFrame && seekStartedMs == 0L && rebufferAtMs == 0L && player.playWhenReady) {
                rebufferAtMs = now
                if (seekTrialMs != 0L) {
                    stableFromMs = 0L
                    seekStops++
                }
            } else if (playbackState != Player.STATE_BUFFERING && rebufferAtMs != 0L) {
                rebufferTotalMs += now - rebufferAtMs
                Log.i("NAKU-TV", "session=$mediaEpoch rebufferMs=${now - rebufferAtMs} totalMs=$rebufferTotalMs aheadMs=${player.totalBufferedDuration}")
                rebufferAtMs = 0L
            }
            emit()
            refreshTicker()
        }
        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) { emit(); refreshTicker() }
        override fun onIsPlayingChanged(isPlaying: Boolean) {
            if (isPlaying && !clockReported && !closed && gate.active(mediaEpoch)) {
                clockReported = true
                Log.i("NAKU-TV", "session=$mediaEpoch playingMs=${SystemClock.elapsedRealtime() - openedAtMs}")
            }
            if (!isPlaying) firstRolling = 0L
            emit()
            refreshTicker()
        }
        override fun onIsLoadingChanged(isLoading: Boolean) { emit() }
        override fun onPositionDiscontinuity(oldPosition: Player.PositionInfo,
            newPosition: Player.PositionInfo, reason: Int) {
            backStartMs = newPosition.positionMs.coerceAtLeast(0L)
            remuxLead.reset()
            if (reason == Player.DISCONTINUITY_REASON_SEEK || reason == Player.DISCONTINUITY_REASON_SEEK_ADJUSTMENT) {
                loggedCue = false
                seekPosition = newPosition.positionMs
                resetDiagnostics()
            }
            emit(); refreshTicker()
        }
        override fun onVideoSizeChanged(videoSize: VideoSize) { emit() }
        override fun onRenderedFirstFrame(eventTime: AnalyticsListener.EventTime,
            output: Any, renderTimeMs: Long) {
            if (closed || firstFrame || renderTimeMs < openedAtMs) return
            if (!eventTime.timeline.isEmpty) {
                if (eventTime.windowIndex !in 0 until eventTime.timeline.windowCount) return
                val item = eventTime.timeline.getWindow(eventTime.windowIndex,
                    androidx.media3.common.Timeline.Window()).mediaItem
                if (item.mediaId != "$id:$mediaEpoch") return
            }
            pendingFrameOutput = output
            publishFirstFrame()
        }
        private fun publishFirstFrame() {
            val output = pendingFrameOutput ?: return
            // The video renderer may beat an unsupported audio decision. Do
            // not expose a silent frame then immediately jump back to loading.
            if (player.currentTracks.unsupported(C.TRACK_TYPE_AUDIO)) return
            pendingFrameOutput = null
            if (!gate.acceptsFrame(mediaEpoch, surfaces[id]?.any {
                    it.hasOutput(player, output) } == true)) return
            Log.i("NAKU-TV",
                "session=$mediaEpoch firstFrameMs=${SystemClock.elapsedRealtime() - openedAtMs} size=${player.videoSize.width}x${player.videoSize.height}")
            firstFrame = true
            retryWithoutCues = null
            emit()
        }
        private fun playbackError(error: PlaybackException): String {
            val status = generateSequence(error.cause) { it.cause }.take(8)
                .filterIsInstance<HttpDataSource.InvalidResponseCodeException>()
                .firstOrNull()?.responseCode
            val message = if (audioFailure(error)) "音频输出失败（${error.errorCode}）"
                else "Android TV 播放错误（${error.errorCode}）"
            return if (status == null) message else "$message HTTP $status"
        }

        private fun audioFailure(error: PlaybackException): Boolean =
            error.errorCode in 5001..5004 ||
                (error as? androidx.media3.exoplayer.ExoPlaybackException)
                    ?.rendererFormat?.sampleMimeType?.startsWith("audio/") == true

        // Media3 may be left in STATE_IDLE after an audio sink failure.
        // Give a supported track in the SAME language one chance first.
        private fun tryOtherAudio(error: PlaybackException): Boolean {
            if (triedAudioFallback || !audioFailure(error)) return false
            val tracks = player.currentTracks.groups.filter { it.type == C.TRACK_TYPE_AUDIO }
            val selected = tracks.firstOrNull { it.isSelected } ?: return false
            val index = (0 until selected.length).firstOrNull { selected.isTrackSelected(it) }
                ?: return false
            val source = selected.getTrackFormat(index)
            val language = source.language?.substringBefore('-') ?: return false
            if (language.isBlank() || language == "und") return false
            for (group in tracks) for (i in 0 until group.length) {
                if (group.isTrackSelected(i) || !group.isTrackSupported(i)) continue
                val target = group.getTrackFormat(i)
                if (language != target.language?.substringBefore('-') ||
                    target.roleFlags != source.roleFlags) continue
                val epoch = mediaEpoch
                triedAudioFallback = true
                handler.post {
                    if (closed || !gate.active(epoch) || player.playerError !== error) return@post
                    try {
                        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                            .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
                            .setOverrideForType(TrackSelectionOverride(group.mediaTrackGroup, i)).build()
                        player.prepare()
                    } catch (_: RuntimeException) {
                        emit(mapOf("error" to playbackError(error)))
                    }
                }
                return true
            }
            return false
        }

        override fun onPlayerError(error: PlaybackException) {
            if (!gate.active(mediaEpoch) || player.playerError !== error) return
            if (tryOtherAudio(error)) return
            cancelCompatibilityCheck()
            if (error === recoveringError) return
            val retry = retryWithoutCues
            val loader = generateSequence(error.cause) { it.cause }.take(8)
                .filterIsInstance<Loader.UnexpectedLoaderException>().firstOrNull()
            if (!firstFrame && retry != null && NakuTVPlayerEvents.missingMkvFormat(
                    loader?.cause, SampleQueue::class.java.name, MatroskaExtractor::class.java.name)) {
                // Only local Matroska with this exact pre-frame failure loses
                // index seeking. Healthy files retain normal seeking and Cues.
                retryWithoutCues = null
                recoveringError = error
                val epoch = mediaEpoch
                handler.post {
                    if (closed || !gate.active(epoch) || recoveringError !== error || firstFrame) return@post
                    // Check at execution time too: a seek may have overtaken
                    // this queued retry. Linear Matroska always starts at zero.
                    if (!NakuTVPlayerEvents.canStartLinear(startPositionMs)) {
                        failOriginalPosition("matroska-index")
                        return@post
                    }
                    Log.i("NAKU-TV", "id=$id session=$epoch retry=matroska-linear")
                    try {
                        retry()
                    } catch (_: RuntimeException) {
                        recoveringError = null
                        emit(mapOf("error" to playbackError(error)))
                    }
                }
                return
            }
            emit(mapOf("error" to playbackError(error)))
        }
        override fun onCues(cueGroup: CueGroup) {
            surfaces[id]?.forEach { it.positionCaptions(cueGroup) }
            // PlayerView also receives the raw group. Apply the correction
            // after its listener, and only if this is still the current cue.
            if (cueGroup.cues.any { cue ->
                    cue.text?.let { it.contains('{') && NakuTVPlayerEvents.TEXT_OVERRIDE.matcher(it).find() } == true
                }) {
                handler.post {
                    if (!closed && sessions[id] === this && player.currentCues === cueGroup) {
                        surfaces[id]?.forEach { it.refreshCaptions() }
                    }
                }
            }
            if (peerPlayback && !loggedCue && cueGroup.cues.isNotEmpty()) {
                val bitmap = cueGroup.cues.any { it.bitmap != null }
                val han = cueGroup.cues.any { it.text?.any { ch -> ch.code in 0x3400..0x9fff } == true }
                if (bitmap || han) {
                    loggedCue = true
                    val attached = surfaces[id]?.any { it.view.subtitleView?.isShown == true } == true
                    Log.i("NAKU-TV", "id=$id session=$mediaEpoch activeCue=true han=$han bitmap=$bitmap attached=$attached")
                }
            }
            cues = cueGroup.cues.mapNotNull { it.text?.toString() }
            emit(mapOf("cues" to cues))
        }
        private fun Tracks.unsupported(type: Int) = containsType(type) && !isTypeSupported(type)

        override fun onTracksChanged(tracks: Tracks) {
            // With strict track support, Media3 can otherwise continue an
            // unsupported video as audio-only instead of raising an error.
            // A provisional HLS track group can be replaced while the decoder
            // starts. Re-read the active selection before retiring the route.
            val epoch = mediaEpoch
            if (!gate.shouldFail(epoch, tracks.unsupported(C.TRACK_TYPE_VIDEO),
                    tracks.unsupported(C.TRACK_TYPE_AUDIO), firstFrame)) {
                cancelCompatibilityCheck()
                publishFirstFrame()
            } else if (compatibilityError == null && compatibilityCheck == null) {
                val check = Runnable {
                    compatibilityCheck = null
                    if (closed || !gate.active(epoch) || player.playerError != null) return@Runnable
                    val current = player.currentTracks
                    val video = current.unsupported(C.TRACK_TYPE_VIDEO)
                    val audio = current.unsupported(C.TRACK_TYPE_AUDIO)
                    if (!gate.shouldFail(epoch, video, audio, firstFrame)) return@Runnable
                    compatibilityError = if (video && !firstFrame)
                        "电视不支持此原片的编码或色彩格式，正在检查兼容播放（4005）"
                    else "电视及当前音响不支持此音轨，正在检查兼容播放（4005）"
                    stop()
                    emit(mapOf("error" to compatibilityError))
                }
                compatibilityCheck = check
                handler.postDelayed(check, 750L)
            }
            val rows = mutableListOf<Map<String, Any?>>()
            tracks.groups.forEachIndexed { groupIndex, group ->
                val type = when (group.type) {
                    C.TRACK_TYPE_VIDEO -> "video"
                    C.TRACK_TYPE_AUDIO -> "audio"
                    C.TRACK_TYPE_TEXT -> "subtitle"
                    else -> return@forEachIndexed
                }
                for (i in 0 until group.length) {
                    val format = group.getTrackFormat(i)
                    rows.add(mapOf("id" to "$groupIndex:$i", "type" to type,
                        "label" to format.label, "language" to format.language,
                        "role" to when {
                            (format.roleFlags and C.ROLE_FLAG_COMMENTARY) != 0 -> "commentary"
                            (format.roleFlags and C.ROLE_FLAG_DESCRIBES_VIDEO) != 0 -> "description"
                            (format.selectionFlags and C.SELECTION_FLAG_FORCED) != 0 -> "forced"
                            (format.roleFlags and (C.ROLE_FLAG_CAPTION or C.ROLE_FLAG_TRANSCRIBES_DIALOG)) != 0 -> "sdh"
                            else -> null
                        },
                        "codec" to format.sampleMimeType, "width" to format.width,
                        "height" to format.height, "channels" to format.channelCount,
                        "supported" to group.isTrackSupported(i),
                        "selected" to group.isTrackSelected(i)))
                }
            }
            if (peerPlayback && trackRows != rows) {
                val text = rows.filter { it["type"] == "subtitle" }
                val zh = text.filter { it["language"] in setOf("zh", "chi", "zho", "zh-Hans", "zh-Hant") }
                val chosen = text.firstOrNull { it["selected"] == true }
                if (chosen != trackRows.firstOrNull { it["type"] == "subtitle" && it["selected"] == true }) {
                    loggedCue = false
                }
                Log.i("NAKU-TV", "id=$id session=$mediaEpoch direct=$directOriginal tracks=${text.size} " +
                    "chinese=${zh.size} selectedZh=${zh.any { it["selected"] == true }} " +
                    "caption=${fact(chosen?.get("codec")?.toString() ?: "none")} idx=${chosen?.get("id") ?: "-"}")
            }
            trackRows = rows
            emit(mapOf("tracks" to rows))
        }
        fun setAudioPreference(language: String?, resetSelection: Boolean = false) {
            val builder = player.trackSelectionParameters.buildUpon()
                .setPreferredAudioLanguage(language?.takeIf { it.matches(Regex("[a-z]{2}")) })
            if (resetSelection) {
                builder.clearOverridesOfType(C.TRACK_TYPE_AUDIO)
                    .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, false)
            }
            player.trackSelectionParameters = builder.build()
        }

        fun selectTrack(type: String, id: String) {
            val trackType = when(type) {
                "video" -> C.TRACK_TYPE_VIDEO
                "audio" -> C.TRACK_TYPE_AUDIO
                else -> C.TRACK_TYPE_TEXT
            }
            val builder = player.trackSelectionParameters.buildUpon()
                .clearOverridesOfType(trackType)
                .setTrackTypeDisabled(trackType, id == "no")
            if (id != "no" && id != "auto") {
                val pair = id.split(':')
                require(pair.size == 2)
                val group = player.currentTracks.groups.getOrNull(pair[0].toInt())
                    ?: throw IllegalArgumentException()
                require(group.type == trackType)
                val index = pair[1].toInt()
                require(index in 0 until group.length)
                if (trackType != C.TRACK_TYPE_VIDEO) require(group.isTrackSupported(index))
                builder.setOverrideForType(TrackSelectionOverride(group.mediaTrackGroup, index))
            }
            player.trackSelectionParameters = builder.build()
        }
        fun close() {
            if (closed) return
            closed = true
            gate.cancel()
            pendingFrameOutput = null
            cancelCompatibilityCheck()
            handler.removeCallbacks(ticker)
            scheduledInterval = 0L
            player.removeListener(this)
            player.removeAnalyticsListener(this)
            player.release()
        }
    }

    private inner class TVView(context: Context, val id: Int) : PlatformView, SurfaceHolder.Callback {
        private var ready = false
        private var attached = false
        val view: PlayerView = object : PlayerView(context) {
            override fun onAttachedToWindow() {
                super.onAttachedToWindow()
                attached = true
                if (ready) {
                    sessions[id]?.prepareIfReady()
                    refreshCaptions()
                    sessions[id]?.emit(full = true)
                    sessions[id]?.refreshTicker()
                }
            }
            override fun onDetachedFromWindow() {
                attached = false
                super.onDetachedFromWindow()
                if (ready) sessions[id]?.refreshTicker()
            }
            override fun onVisibilityChanged(changedView: View, visibility: Int) {
                super.onVisibilityChanged(changedView, visibility)
                if (ready) {
                    if (visible()) {
                        refreshCaptions()
                        sessions[id]?.emit(full = true)
                    }
                    sessions[id]?.refreshTicker()
                }
            }
            override fun onWindowVisibilityChanged(visibility: Int) {
                super.onWindowVisibilityChanged(visibility)
                if (ready) {
                    if (visible()) {
                        refreshCaptions()
                        sessions[id]?.emit(full = true)
                    }
                    sessions[id]?.refreshTicker()
                }
            }
        }.apply {
            useController = false
            isFocusable = false
            isFocusableInTouchMode = false
            descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
            resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
            setKeepContentOnPlayerReset(false)
        }
        init {
            check(view.videoSurfaceView is SurfaceView)
            view.subtitleView?.apply {
                val system = context.getSystemService(CaptioningManager::class.java)
                if (system?.isEnabled == true) {
                    setUserDefaultStyle()
                } else {
                    setStyle(CaptionStyleCompat(
                        0xfffaf8f3.toInt(), Color.TRANSPARENT, Color.TRANSPARENT,
                        CaptionStyleCompat.EDGE_TYPE_OUTLINE, 0xe6000000.toInt(),
                        Typeface.create("sans-serif-medium", Typeface.NORMAL)
                    ))
                }
                // Respect authored colors, emphasis and positioned/bitmap
                // cues. The TV size applies uniformly to text captions.
                setApplyEmbeddedFontSizes(false)
                setBottomPaddingFraction(.08f)
                addOnLayoutChangeListener { _, l, t, r, b, oldL, oldT, oldR, oldB ->
                    if (r - l != oldR - oldL || b - t != oldB - oldT) updateCaptions()
                }
            }
            surfaces.getOrPut(id) { mutableSetOf() }.add(this)
            ready = true
            attach()
            (view.videoSurfaceView as SurfaceView).holder.addCallback(this)
        }
        // Let PlayerView bind the Surface first, regardless of the order in
        // which Flutter creates the platform view and the native session.
        var surfaceGeneration = 0
            private set
        override fun surfaceCreated(holder: SurfaceHolder) {
            surfaceGeneration++
            handler.post { if (ready) sessions[id]?.prepareIfReady() }
        }
        override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit
        override fun surfaceDestroyed(holder: SurfaceHolder) { surfaceGeneration++ }
        fun hasOutput(player: Player, output: Any? = null): Boolean {
            if (!ready || !attached || view.player !== player) return false
            val surface = (view.videoSurfaceView as SurfaceView).holder.surface
            return surface.isValid && (output == null || output === surface)
        }
        fun visible(): Boolean = ready && attached && view.isAttachedToWindow && view.isShown && view.windowVisibility == View.VISIBLE
        fun applyCaptionMask() {
            view.subtitleView?.visibility = if (sessions[id]?.captionsMasked == true)
                View.INVISIBLE else View.VISIBLE
        }
        fun updateCaptions() {
            val subtitle = view.subtitleView ?: return
            val session = sessions[id]
            val screenHeight = view.height
            val cueHeight = subtitle.height
            val fontScale = view.context.getSystemService(CaptioningManager::class.java)
                ?.takeIf { it.isEnabled }?.fontScale ?: 1f
            val textSize = (session?.captionTextFraction ?: .048f) * fontScale
            if (screenHeight > 0 && cueHeight > 0) {
                subtitle.setFractionalTextSize((textSize * screenHeight / cueHeight).coerceAtMost(.15f))
            } else {
                subtitle.setFractionalTextSize(textSize)
            }
            val cueWidth = subtitle.width
            val side = (cueWidth * .045f).toInt()
            val pillarbox = (view.width - cueWidth).coerceAtLeast(0) / 2f
            val overlay = ((session?.captionRightFraction ?: 0f) * view.width - pillarbox)
                .coerceAtLeast(0f).toInt()
            val paddingRight = (side + overlay).coerceAtMost((cueWidth * .96f).toInt())
            if (subtitle.paddingLeft != side || subtitle.paddingRight != paddingRight) {
                subtitle.setPadding(side, 0, paddingRight, 0)
            }
            positionCaptions(view.player?.currentCues)
        }
        // Apply a single lift to the overlay, never the Surface. ASS/SSA
        // often supplies an explicit bottom anchor, even on plain dialogue.
        // Media3 ignores the text inset in that case. Treat a default cue
        // as ending at 92%, matching the fixed 8% padding above.
        fun positionCaptions(group: CueGroup?) {
            val subtitle = view.subtitleView ?: return
            val inset = sessions[id]?.captionBottomFraction ?: .08f
            var bottom = 0f
            if (inset > .08f && group != null) {
                for (cue in group.cues) {
                    val edge = when {
                        cue.line == Cue.DIMEN_UNSET -> if (cue.bitmap == null) .92f else 1f
                        cue.lineType == Cue.LINE_TYPE_NUMBER -> if (cue.line < 0f) 1f else 0f
                        cue.bitmap == null && cue.lineAnchor == Cue.ANCHOR_TYPE_END -> cue.line
                        cue.bitmap == null -> if (cue.line >= .5f) 1f else 0f
                        cue.bitmapHeight !in 0f..1f -> 1f
                        else -> cue.line + cue.bitmapHeight * when (cue.lineAnchor) {
                            Cue.ANCHOR_TYPE_END -> 0f
                            Cue.ANCHOR_TYPE_MIDDLE -> .5f
                            else -> 1f
                        }
                    }
                    bottom = maxOf(bottom, edge)
                }
            }
            val lift = NakuTVPlayerEvents.captionLiftPx(view.height, subtitle.height, inset, bottom)
            if (subtitle.translationY != -lift.toFloat()) subtitle.translationY = -lift.toFloat()
        }
        // Redraw the current Media3 group, including bitmap cues, when a
        // SurfaceView is shown again between two subtitle events. Never
        // replay text from an earlier position or a detached session.
        fun refreshCaptions() {
            val current = sessions[id]?.player ?: return
            if (view.player !== current) return
            val cues = current.currentCues.cues.mapNotNull { cue ->
                val text = cue.text ?: return@mapNotNull cue
                if (!text.contains('{')) return@mapNotNull cue
                val match = NakuTVPlayerEvents.TEXT_OVERRIDE.matcher(text)
                if (!match.find()) return@mapNotNull cue
                val clean = android.text.SpannableStringBuilder()
                var start = 0
                do {
                    clean.append(text, start, match.start())
                    start = match.end()
                } while (match.find())
                clean.append(text, start, text.length)
                if (clean.isBlank()) null else cue.buildUpon().setText(clean).build()
            }
            view.subtitleView?.setCues(cues)
        }
        fun attach() {
            view.player = sessions[id]?.player
            applyCaptionMask()
            sessions[id]?.prepareIfReady()
            updateCaptions()
            refreshCaptions()
            sessions[id]?.emit(full = true)
            sessions[id]?.refreshTicker()
        }
        override fun getView(): View = view
        override fun dispose() {
            ready = false
            attached = false
            (view.videoSurfaceView as SurfaceView).holder.removeCallback(this)
            view.player = null
            surfaces[id]?.remove(this)
            if (surfaces[id]?.isEmpty() == true) surfaces.remove(id)
            sessions[id]?.refreshTicker()
        }
    }

    override fun onActivityResumed(value: Activity) {
        if (value !== activity) return
        foreground = true
        sessions.values.forEach { it.resetDiagnostics(); it.prepareIfReady() }
        sessions.values.forEach { it.emit(full = true); it.refreshTicker() }
    }
    override fun onActivityPaused(value: Activity) {
        if (value !== activity) return
        foreground = false
        sessions.values.forEach { it.suspendRouteMetrics(); it.refreshTicker() }
    }
    override fun onActivityStopped(value: Activity) {
        if (value !== activity) return
        foreground = false
        sessions.values.forEach { it.suspendRouteMetrics(); it.refreshTicker() }
    }
    override fun onActivityCreated(value: Activity, state: Bundle?) {}
    override fun onActivityStarted(value: Activity) {}
    override fun onActivitySaveInstanceState(value: Activity, state: Bundle) {}
    override fun onActivityDestroyed(value: Activity) { if (value === activity) dispose() }

    fun dispose() {
        if (disposed) return
        disposed = true
        captionThread?.quitSafely()
        captionThread = null
        surfaces.values.flatten().forEach { it.view.player = null }
        surfaces.clear()
        sessions.values.forEach { it.close() }
        sessions.clear()
        sink = null
        channel.setMethodCallHandler(null)
        events.setStreamHandler(null)
        activity.application.unregisterActivityLifecycleCallbacks(this)
        http.dispatcher.cancelAll()
        http.connectionPool.evictAll()
    }
}
