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
import android.os.SystemClock
import android.os.Looper
import android.os.Bundle
import android.util.Log
import android.view.PixelCopy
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
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.video.VideoRendererEventListener
import androidx.media3.common.MimeTypes
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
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
                val session = sessions.getOrPut(id) { Session(id) }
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
                "screenshot" -> {
                    screenshot(id, call.argument<String>("format"), result)
                    return
                }
                "open" -> session.open(call)
                "play" -> session.player.play()
                "pause" -> session.player.pause()
                "stop" -> session.player.stop()
                "seek" -> session.player.seekTo((call.argument<Number>("positionMs")?.toLong() ?: 0L).coerceAtLeast(0))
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

    private fun screenshot(id: Int, format: String?, result: MethodChannel.Result) {
        val surface = surfaces[id]?.firstOrNull { it.visible() }?.view?.videoSurfaceView as? SurfaceView
        if (Build.VERSION.SDK_INT < 24 || surface == null || !surface.holder.surface.isValid ||
            surface.width <= 0 || surface.height <= 0) {
            result.success(null)
            return
        }
        val bitmap = Bitmap.createBitmap(surface.width, surface.height, Bitmap.Config.ARGB_8888)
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
                                if (bitmap.compress(output, 92, stream)) stream.toByteArray() else null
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

    private inner class Session(val id: Int) : Player.Listener, AnalyticsListener {
        var captionBottomFraction = .08f
        var captionTextFraction = .048f
        var captionRightFraction = 0f
        var firstFrame = false
        private var openedAtMs = 0L
        private var rebufferAtMs = 0L
        private var rebufferTotalMs = 0L
        var closed = false
        private var mediaEpoch = 0
        private var compatibilityError: String? = null
        private var droppedFrames = 0
        private var diagnosticSegment = 0
        private var diagnosticPhase = ""
        private var diagnosticTime = -1000L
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
        private val rendererFactory = object : DefaultRenderersFactory(activity) {
            override fun buildVideoRenderers(context: Context, extensionRendererMode: Int,
                mediaCodecSelector: MediaCodecSelector, enableDecoderFallback: Boolean,
                eventHandler: Handler, eventListener: VideoRendererEventListener,
                allowedVideoJoiningTimeMs: Long, out: java.util.ArrayList<Renderer>) {
                out.add(NakuTVVideoRenderer(context, mediaCodecSelector, enableDecoderFallback,
                    eventHandler, eventListener, allowedVideoJoiningTimeMs))
            }
        }
            .setEnableDecoderFallback(true)
            .setMediaCodecSelector { mimeType, secure, tunneling ->
                val decoders = MediaCodecSelector.DEFAULT.getDecoderInfos(mimeType, secure, tunneling)
                // Older TV CPUs cannot replace video silicon without stalls.
                // Reject unsupported software video so the page can choose a
                // compatible NAS profile/source; audio PCM fallback stays valid.
                decoders.filter { NakuTVColorPolicy.allowDecoder(mimeType,
                    it.hardwareAccelerated, it.softwareOnly, output.dolbyVision) }
            }
        private val trackSelector = DefaultTrackSelector(activity).apply {
            parameters = buildUponParameters()
                .setExceedRendererCapabilitiesIfNecessary(false)
                .setPreferredAudioMimeTypes(MimeTypes.AUDIO_E_AC3_JOC, MimeTypes.AUDIO_TRUEHD,
                    MimeTypes.AUDIO_E_AC3, MimeTypes.AUDIO_AC3, MimeTypes.AUDIO_DTS_HD,
                    MimeTypes.AUDIO_DTS, MimeTypes.AUDIO_AAC)
                .build()
        }
        private val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(15_000, 50_000, 1_000, 2_500)
            .setTargetBufferBytes(64 * 1024 * 1024)
            .setPrioritizeTimeOverSizeThresholds(false)
            .build()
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

        fun open(call: MethodCall) {
            val url = call.argument<String>("url") ?: throw IllegalArgumentException()
            val uri = Uri.parse(url)
            require(uri.scheme in setOf("http", "https", "file", "content"))
            val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
            val proxyArgs = call.argument<Map<String, Any?>>("proxy")
            val client = if (proxyArgs == null) http else {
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
            firstFrame = false
            openedAtMs = SystemClock.elapsedRealtime()
            rebufferAtMs = 0L
            rebufferTotalMs = 0L
            mediaEpoch++
            droppedFrames = 0
            resetDiagnostics()
            seekPosition = null
            compatibilityError = null
            trackRows = emptyList()
            cues = emptyList()
            packets.invalidate()
            player.stop()
            player.clearMediaItems()
            setAudioPreference(call.argument<String>("audioLanguage"), resetSelection = true)
            val item = MediaItem.Builder().setUri(uri)
            call.argument<String>("mimeType")?.let { item.setMimeType(it) }
            player.setMediaSource(factory.createMediaSource(item.build()))
            player.seekTo((call.argument<Number>("positionMs")?.toLong() ?: 0L).coerceAtLeast(0))
            player.playWhenReady = call.argument<Boolean>("play") ?: true
            player.prepare()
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
            diagnosticPhase = phase
            diagnosticTime = now
            val counters = player.videoDecoderCounters
            counters?.ensureUpdated()
            return mapOf("segment" to diagnosticSegment, "time" to now, "phase" to phase,
                "ahead" to player.totalBufferedDuration.coerceAtLeast(0L),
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
                firstFrame, size.width, size.height)
            val replayError = if (full) (compatibilityError ?: player.playerError?.let {
                playbackError(it)
            })?.let { mapOf("error" to it) } ?: emptyMap() else emptyMap()
            val metadata = if (full) mapOf("tracks" to trackRows, "cues" to cues) + replayError + extra else extra
            val diagnostics = sampleDiagnostics(full)
            val packet = packets.packet(id, snapshot, if (diagnostics == null) metadata else
                metadata + ("tvDiagnostics" to diagnostics), full) ?: return
            sink?.success(packet)
        }

        private fun fact(value: String): String = value.replace(Regex("[^A-Za-z0-9_./+\\-]"), "_").take(128)
        override fun onVideoDecoderInitialized(eventTime: AnalyticsListener.EventTime,
            decoderName: String, initializedTimestampMs: Long, initializationDurationMs: Long) {
            val name = fact(decoderName)
            Log.i("NAKU-TV", "video-decoder=$name output=SurfaceView initMs=$initializationDurationMs")
            emit(mapOf("videoDecoder" to name))
        }
        override fun onVideoInputFormatChanged(eventTime: AnalyticsListener.EventTime,
            format: Format, decoderReuseEvaluation: DecoderReuseEvaluation?) {
            val color = format.colorInfo
            Log.i("NAKU-TV", "video-format=${fact(format.sampleMimeType.orEmpty())} size=${format.width}x${format.height} colorSpace=${color?.colorSpace} colorRange=${color?.colorRange} transfer=${color?.colorTransfer}")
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
        override fun onAudioTrackInitialized(eventTime: AnalyticsListener.EventTime,
            audioTrackConfig: AudioSink.AudioTrackConfig) {
            Log.i("NAKU-TV", "audio-encoding=${audioTrackConfig.encoding} sampleRate=${audioTrackConfig.sampleRate} channels=${audioTrackConfig.channelConfig} offload=${audioTrackConfig.offload} tunneling=${audioTrackConfig.tunneling}")
            emit(mapOf("audioEncoding" to audioTrackConfig.encoding))
        }
        override fun onPlaybackStateChanged(playbackState: Int) {
            val now = SystemClock.elapsedRealtime()
            if (playbackState == Player.STATE_BUFFERING && firstFrame && rebufferAtMs == 0L && player.playWhenReady) {
                rebufferAtMs = now
            } else if (playbackState != Player.STATE_BUFFERING && rebufferAtMs != 0L) {
                rebufferTotalMs += now - rebufferAtMs
                Log.i("NAKU-TV", "session=$mediaEpoch rebufferMs=${now - rebufferAtMs} totalMs=$rebufferTotalMs aheadMs=${player.totalBufferedDuration}")
                rebufferAtMs = 0L
            }
            emit()
            refreshTicker()
        }
        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) { emit(); refreshTicker() }
        override fun onIsPlayingChanged(isPlaying: Boolean) { emit(); refreshTicker() }
        override fun onIsLoadingChanged(isLoading: Boolean) { emit() }
        override fun onPositionDiscontinuity(oldPosition: Player.PositionInfo,
            newPosition: Player.PositionInfo, reason: Int) {
            if (reason == Player.DISCONTINUITY_REASON_SEEK || reason == Player.DISCONTINUITY_REASON_SEEK_ADJUSTMENT) {
                seekPosition = newPosition.positionMs
                resetDiagnostics()
            }
            emit(); refreshTicker()
        }
        override fun onVideoSizeChanged(videoSize: VideoSize) { emit() }
        override fun onRenderedFirstFrame() {
            if (!firstFrame && openedAtMs > 0L) Log.i("NAKU-TV",
                "session=$mediaEpoch firstFrameMs=${SystemClock.elapsedRealtime() - openedAtMs} size=${player.videoSize.width}x${player.videoSize.height}")
            firstFrame = true
            emit()
        }
        private fun playbackError(error: PlaybackException): String {
            val status = generateSequence(error.cause) { it.cause }.take(8)
                .filterIsInstance<HttpDataSource.InvalidResponseCodeException>()
                .firstOrNull()?.responseCode
            val message = "Android TV 播放错误（${error.errorCode}）"
            return if (status == null) message else "$message HTTP $status"
        }

        override fun onPlayerError(error: PlaybackException) {
            emit(mapOf("error" to playbackError(error)))
        }
        override fun onCues(cueGroup: CueGroup) {
            cues = cueGroup.cues.mapNotNull { it.text?.toString() }
            emit(mapOf("cues" to cues))
        }
        override fun onTracksChanged(tracks: Tracks) {
            // With strict track support, Media3 can otherwise continue an
            // unsupported video as audio-only instead of raising an error.
            val videos = tracks.groups.filter { it.type == C.TRACK_TYPE_VIDEO }
            val audios = tracks.groups.filter { it.type == C.TRACK_TYPE_AUDIO }
            val unsupportedVideo = videos.isNotEmpty() && videos.none { group ->
                (0 until group.length).any { group.isTrackSupported(it) }
            }
            val unsupportedAudio = audios.isNotEmpty() && audios.none { group ->
                (0 until group.length).any { group.isTrackSupported(it) }
            }
            if ((unsupportedVideo || unsupportedAudio) && compatibilityError == null) {
                val epoch = mediaEpoch
                handler.post {
                    if (!closed && epoch == mediaEpoch && compatibilityError == null) {
                        compatibilityError = if (unsupportedVideo)
                            "电视不支持此原片的编码或色彩格式，正在检查兼容播放（4005）"
                        else "电视及当前音响不支持此音轨，正在检查兼容播放（4005）"
                        player.stop()
                        emit(mapOf("error" to compatibilityError))
                    }
                }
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
            handler.removeCallbacks(ticker)
            scheduledInterval = 0L
            player.removeListener(this)
            player.removeAnalyticsListener(this)
            player.release()
        }
    }

    private inner class TVView(context: Context, val id: Int) : PlatformView {
        private var ready = false
        private var attached = false
        val view: PlayerView = object : PlayerView(context) {
            override fun onAttachedToWindow() {
                super.onAttachedToWindow()
                attached = true
                if (ready) { sessions[id]?.emit(full = true); sessions[id]?.refreshTicker() }
            }
            override fun onDetachedFromWindow() {
                attached = false
                super.onDetachedFromWindow()
                if (ready) sessions[id]?.refreshTicker()
            }
            override fun onVisibilityChanged(changedView: View, visibility: Int) {
                super.onVisibilityChanged(changedView, visibility)
                if (ready) {
                    if (visible()) sessions[id]?.emit(full = true)
                    sessions[id]?.refreshTicker()
                }
            }
            override fun onWindowVisibilityChanged(visibility: Int) {
                super.onWindowVisibilityChanged(visibility)
                if (ready) {
                    if (visible()) sessions[id]?.emit(full = true)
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
                addOnLayoutChangeListener { _, l, t, r, b, oldL, oldT, oldR, oldB ->
                    if (r - l != oldR - oldL || b - t != oldB - oldT) updateCaptions()
                }
            }
            surfaces.getOrPut(id) { mutableSetOf() }.add(this)
            ready = true
            attach()
        }
        fun visible(): Boolean = ready && attached && view.isAttachedToWindow && view.isShown && view.windowVisibility == View.VISIBLE
        fun updateCaptions() {
            val subtitle = view.subtitleView ?: return
            val session = sessions[id]
            val screenHeight = view.height
            val cueHeight = subtitle.height
            val requested = session?.captionBottomFraction ?: .08f
            val fontScale = view.context.getSystemService(CaptioningManager::class.java)
                ?.takeIf { it.isEnabled }?.fontScale ?: 1f
            val textSize = (session?.captionTextFraction ?: .048f) * fontScale
            if (screenHeight > 0 && cueHeight > 0) {
                // The Media3 subtitle view is inside the fitted video frame.
                // Only the bottom clearance beyond the letterbox overlaps it.
                val letterbox = (screenHeight - cueHeight).coerceAtLeast(0) / 2f
                subtitle.setBottomPaddingFraction(
                    ((requested * screenHeight - letterbox) / cueHeight).coerceIn(.08f, .45f)
                )
                subtitle.setFractionalTextSize((textSize * screenHeight / cueHeight).coerceAtMost(.15f))
            } else {
                subtitle.setBottomPaddingFraction(requested)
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
        }
        fun attach() {
            view.player = sessions[id]?.player
            updateCaptions()
            sessions[id]?.emit(full = true)
            sessions[id]?.refreshTicker()
        }
        override fun getView(): View = view
        override fun dispose() {
            ready = false
            attached = false
            view.player = null
            surfaces[id]?.remove(this)
            if (surfaces[id]?.isEmpty() == true) surfaces.remove(id)
            sessions[id]?.refreshTicker()
        }
    }

    override fun onActivityResumed(value: Activity) {
        if (value !== activity) return
        foreground = true
        sessions.values.forEach { it.resetDiagnostics() }
        sessions.values.forEach { it.emit(full = true); it.refreshTicker() }
    }
    override fun onActivityPaused(value: Activity) {
        if (value !== activity) return
        foreground = false
        sessions.values.forEach { it.refreshTicker() }
    }
    override fun onActivityStopped(value: Activity) {
        if (value !== activity) return
        foreground = false
        sessions.values.forEach { it.refreshTicker() }
    }
    override fun onActivityCreated(value: Activity, state: Bundle?) {}
    override fun onActivityStarted(value: Activity) {}
    override fun onActivitySaveInstanceState(value: Activity, state: Bundle) {}
    override fun onActivityDestroyed(value: Activity) { if (value === activity) dispose() }

    fun dispose() {
        if (disposed) return
        disposed = true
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
