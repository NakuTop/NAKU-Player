package com.example.kazumi

import android.content.Context
import android.os.Handler
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.RendererCapabilities
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.video.MediaCodecVideoRenderer
import androidx.media3.exoplayer.video.VideoRendererEventListener

/** Reject impossible color output before decoding the first frame, including adaptive switches. */
@UnstableApi
internal class NakuTVVideoRenderer(
    context: Context, selector: MediaCodecSelector, fallback: Boolean,
    eventHandler: Handler, listener: VideoRendererEventListener, joiningMs: Long,
) : MediaCodecVideoRenderer(Builder(context).setMediaCodecSelector(selector)
    .setEnableDecoderFallback(fallback).setEventHandler(eventHandler)
    .setEventListener(listener).setAllowedJoiningTimeMs(joiningMs)
    .setMaxDroppedFramesToNotify(50)) {
    private val output = NakuTVCapabilities.display(context)

    override fun supportsFormat(selector: MediaCodecSelector, format: Format): Int =
        if (output.supports(format)) super.supportsFormat(selector, format)
        else RendererCapabilities.create(C.FORMAT_UNSUPPORTED_SUBTYPE)

    override fun getDecoderInfos(selector: MediaCodecSelector, format: Format,
        requiresSecureDecoder: Boolean): List<MediaCodecInfo> =
        if (output.supports(format)) super.getDecoderInfos(selector, format, requiresSecureDecoder)
        else emptyList()
}
