/**
 * This file is a part of media_kit (https://github.com/media-kit/media-kit).
 * <p>
 * Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
 * All rights reserved.
 * Use of this source code is governed by MIT license that can be found in the LICENSE file.
 */
package com.alexmercerind.media_kit_video;

import android.content.Context;
import android.graphics.Point;
import android.hardware.display.DisplayManager;
import android.view.Display;
import androidx.annotation.NonNull;
import androidx.core.view.DisplayCompat;

import java.util.Arrays;
import java.util.HashMap;
import java.util.List;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.MethodChannel.MethodCallHandler;
import io.flutter.plugin.common.MethodChannel.Result;

/**
 * MediaKitVideoPlugin
 */
public class MediaKitVideoPlugin implements FlutterPlugin, MethodCallHandler {
    private MethodChannel channel;
    private VideoOutputManager videoOutputManager;
    private Context applicationContext;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding flutterPluginBinding) {
        channel = new MethodChannel(flutterPluginBinding.getBinaryMessenger(), "com.alexmercerind/media_kit_video");
        channel.setMethodCallHandler(this);

        videoOutputManager = new VideoOutputManager(flutterPluginBinding.getTextureRegistry());
        applicationContext = flutterPluginBinding.getApplicationContext();
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull Result result) {
        switch (call.method) {
            case "VideoOutputManager.Create": {
                final long handle = Long.parseLong(call.argument("handle"));
                final Boolean enableSurfaceProducer = call.argument("enableSurfaceProducer");
                videoOutputManager.create(
                        handle,
                        enableSurfaceProducer == null || enableSurfaceProducer,
                        (id, wid, width, height) -> channel.invokeMethod("VideoOutput.Resize", new HashMap<String, Object>() {{
                            put("handle", handle);
                            put("id", id);
                            put("wid", wid);
                            put("rect", new HashMap<String, Object>() {{
                                put("left", 0);
                                put("top", 0);
                                put("width", width);
                                put("height", height);
                            }});
                        }})
                );
                result.success(null);
                break;
            }
            case "VideoOutputManager.SetSurfaceSize": {
                final long handle = Long.parseLong(call.argument("handle"));
                final int width = Integer.parseInt(call.argument("width"));
                final int height = Integer.parseInt(call.argument("height"));
                videoOutputManager.setSurfaceSize(handle, width, height);
                result.success(null);
                break;
            }
            case "VideoOutputManager.Dispose": {
                final long handle = Long.parseLong(call.argument("handle"));
                videoOutputManager.dispose(handle);
                result.success(null);
                break;
            }
            case "Utils.IsEmulator": {
                result.success(Utils.isEmulator());
                break;
            }
            case "Utils.GetDisplayPixels": {
                Number displayId = call.argument("displayId");
                result.success(displayPixels(displayId));
                break;
            }
            default: {
                result.notImplemented();
                break;
            }
        }
    }

    private List<Integer> displayPixels(Number displayId) {
        DisplayManager displayManager = (DisplayManager) applicationContext.getSystemService(Context.DISPLAY_SERVICE);
        if (displayManager == null) return null;
        Display display = displayManager.getDisplay(
                displayId == null ? Display.DEFAULT_DISPLAY : displayId.intValue());
        if (display == null || !display.isValid()) return null;
        Point size = new Point();
        display.getRealSize(size);
        if (size.x <= 0 || size.y <= 0) return null;
        // AndroidX also handles old TVs whose system UI reports 1080p on a 4K panel.
        DisplayCompat.ModeCompat mode = DisplayCompat.getMode(applicationContext, display);
        int longer = Math.max(mode.getPhysicalWidth(), mode.getPhysicalHeight());
        int shorter = Math.min(mode.getPhysicalWidth(), mode.getPhysicalHeight());
        if (longer > Math.max(size.x, size.y) && shorter >= Math.min(size.x, size.y)) {
            return size.x >= size.y ? Arrays.asList(longer, shorter) : Arrays.asList(shorter, longer);
        }
        return Arrays.asList(size.x, size.y);
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
    }
}
