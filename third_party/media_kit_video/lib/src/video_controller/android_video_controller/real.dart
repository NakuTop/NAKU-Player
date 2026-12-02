// This file is a part of media_kit (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the LICENSE file.
import 'dart:io';
import 'dart:async';
import 'dart:collection';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart'
    show WidgetsBinding, WidgetsBindingObserver;
import 'package:synchronized/synchronized.dart';

import 'package:media_kit/media_kit.dart';

import 'package:media_kit_video/src/utils/query_decoders.dart';
import 'package:media_kit_video/src/video_controller/android_video_controller/output_size.dart';
import 'package:media_kit_video/src/video_controller/platform_video_controller.dart';

/// {@template android_video_controller}
///
/// AndroidVideoController
/// ----------------------
///
/// The [PlatformVideoController] implementation based on native JNI & C/C++ used on Android.
///
/// {@endtemplate}
class AndroidVideoController extends PlatformVideoController
    with WidgetsBindingObserver {
  /// Whether [AndroidVideoController] is supported on the current platform or not.
  static bool get supported => Platform.isAndroid;

  /// Pointer address to the global object reference of `android.view.Surface` i.e. `(intptr_t)(*android.view.Surface)`.
  final ValueNotifier<int?> wid = ValueNotifier<int?>(null);

  /// [Lock] used to synchronize [onLoadHooks], [onUnloadHooks] & [subscription].
  final lock = Lock();

  NativePlayer get platform => player.platform as NativePlayer;
  bool get _closing => _disposing || platform.disposed;

  Future<void> setProperty(String key, String value) async {
    if (_closing) return;
    await platform.setProperty(key, value, waitForInitialization: false);
  }

  Future<void> setProperties(Map<String, String> properties) async {
    for (final entry in properties.entries) {
      await setProperty(entry.key, entry.value);
    }
  }

  bool _hasBoundOutput = false;
  final _firstOutputBound = Completer<void>();

  /// Listener for updating the --wid property.
  Future<void> widListener() {
    return lock.synchronized(() async {
      if (_closing) return;
      final width = rect.value?.width.toInt() ?? 1;
      final height = rect.value?.height.toInt() ?? 1;
      final androidSurfaceSizeValue = [width, height].join('x');
      final widValue = wid.value?.toString() ?? '0';
      // When --wid is 0, vo=null is required to avoid SIGSEGV.
      final voValue = widValue == '0' ? 'null' : configuration.vo!;
      final vidValue = widValue == '0' ? 'no' : 'auto';
      // It is important to re-initialize --vo after --android-surface-size.
      await setProperty('vo', 'null');
      await setProperties(
        {
          // ORDER IS IMPORTANT.
          'android-surface-size': androidSurfaceSizeValue,
          'wid': widValue,
          'vo': voValue,
          // It is important to re-initialize --vid in-case of --vo=mediacodec_embed.
          // Not doing so causes error "Could not open codec." & video never gets rendered.
          if (configuration.vo == 'mediacodec_embed') 'vid': vidValue,
        },
      );
      // A fresh or resized output must not issue a seek into an opening HLS
      // segment or a partially cached original. Repaint a paused replacement.
      if (widValue != '0' && !_closing) {
        if (_hasBoundOutput && !player.state.playing &&
            player.state.position > Duration.zero) {
          try {
            await player.seek(player.state.position);
          } on AssertionError {
            if (!_closing) rethrow;
          }
        }
        _hasBoundOutput = true;
        if (!_firstOutputBound.isCompleted) _firstOutputBound.complete();
      }
    });
  }

  /// [StreamSubscription] for listening to video [Rect].
  StreamSubscription<VideoParams>? videoParamsSubscription;
  bool get _fitDisplay =>
      configuration.vo == 'gpu' &&
      configuration.androidAttachSurfaceAfterVideoParameters == false;
  (int, int)? _displayPixels;
  bool _readDisplay = true;
  bool _disposing = false;

  @override
  void didChangeMetrics() {
    _readDisplay = true;
    unawaited(_updateOutput(player.state.videoParams));
  }

  /// {@macro android_video_controller}
  AndroidVideoController._(super.player, super.configuration) {
    wid.addListener(widListener);
    if (_fitDisplay) WidgetsBinding.instance.addObserver(this);
    videoParamsSubscription = player.stream.videoParams.listen(_updateOutput);
  }

  Future<void> _updateOutput(VideoParams event) => lock.synchronized(() async {
    if (_closing) return;
    final swap = event.rotate == 90 || event.rotate == 270;
    final sourceWidth = (swap ? event.dh : event.dw) ?? 0;
    final sourceHeight = (swap ? event.dw : event.dh) ?? 0;
    if (sourceWidth <= 0 || sourceHeight <= 0) return;
    if (_fitDisplay && _readDisplay) {
      _readDisplay = false;
      final view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
      try {
        final size = await _channel.invokeListMethod<int>(
          'Utils.GetDisplayPixels',
          {'displayId': view?.display.id},
        );
        _displayPixels = size != null && size.length == 2
            ? (size[0], size[1])
            : null;
      } on PlatformException {
        // A display can be disconnected while its mode is being queried.
        _displayPixels = null;
      }
    }
    if (_closing) return;
    final (width, height) = androidOutputSize(
      sourceWidth,
      sourceHeight,
      _displayPixels,
    );
    final isSame =
        width == rect.value?.width.toInt() &&
        height == rect.value?.height.toInt();
    if (isSame) {
      return;
    }

    final handle = await player.handle;
    if (_closing) return;
    final previousWindow = wid.value;
    await _channel.invokeMethod('VideoOutputManager.SetSurfaceSize', {
      'handle': handle.toString(),
      'width': width.toString(),
      'height': height.toString(),
    });

    if (_closing) return;
    rect.value = Rect.fromLTWH(0.0, 0.0, width.toDouble(), height.toDouble());
    if (previousWindow != null &&
        previousWindow != 0 &&
        previousWindow == wid.value) {
      await setProperty('android-surface-size', '${width}x$height');
    }

    if (!waitUntilFirstFrameRenderedCompleter.isCompleted) {
      waitUntilFirstFrameRenderedCompleter.complete();
    }
  });

  /// {@macro android_video_controller}
  static Future<PlatformVideoController> create(
    Player player,
    VideoControllerConfiguration configuration,
  ) async {
    Future<String> selectHwdec() async {
      if (!configuration.enableHardwareAcceleration || configuration.hwdec == 'no') {
        return 'no';
      }
      final bool isEmulator = await _channel.invokeMethod('Utils.IsEmulator');
      if (isEmulator) {
        // Emulated MediaCodec can hang in dequeueOutputBuffer even after
        // advertising 4K. An explicit "auto-safe" still requests auto mode.
        return 'no';
      }
      return configuration.hwdec ?? 'auto-safe';
    }

    // Update [configuration] to have default values.
    configuration = configuration.copyWith(
      vo: configuration.vo ?? 'gpu',
      hwdec: await selectHwdec(),
    );

    // Retrieve the native handle of the [Player].
    final handle = await player.handle;
    // Return the existing [VideoController] if it's already created.
    if (_controllers.containsKey(handle)) {
      return _controllers[handle]!;
    }

    final decoders = await queryDecoders(handle);
    if (!decoders.contains('h264')) {
      throw UnsupportedError(
        '[VideoController] requires a libmpv build with video decoders.',
      );
    }

    // Creation:
    final controller = AndroidVideoController._(
      player,
      configuration,
    );

    // Register [_dispose] for execution upon [Player.dispose].
    player.platform?.release.add(controller._dispose);

    // Store the [VideoController] in the [_controllers].
    _controllers[handle] = controller;

    await _channel.invokeMethod(
      'VideoOutputManager.Create',
      {
        'handle': handle.toString(),
        'enableSurfaceProducer': configuration.enableAndroidSurfaceProducer,
      },
    );

    await controller.setProperties(
      {
        // It is necessary to set vo=null here to avoid SIGSEGV, --wid must be assigned before vo=gpu is set.
        'vo': 'null',
        'hwdec': configuration.hwdec!,
        'vid': 'auto',
        'force-window': 'yes',
        'gpu-api': configuration.vo == 'gpu-next' ? 'vulkan,opengl' : 'auto',
        'sub-use-margins': 'no',
        'sub-font-provider': 'none',
        'sub-scale-with-window': 'yes',
        'hwdec-codecs': 'h264,hevc,mpeg4,mpeg2video,vp8,vp9,av1',
      },
    );

    if (configuration.androidAttachSurfaceAfterVideoParameters == false) {
      // Register a real output before mpv opens media. The first decoded frame
      // can arrive before the stream publishes its full presentation size.
      await _channel.invokeMethod('VideoOutputManager.SetSurfaceSize', {
        'handle': handle.toString(),
        'width': '16',
        'height': '16',
      });
      await controller._firstOutputBound.future.timeout(const Duration(seconds: 5));
    }

    // Return the [PlatformVideoController].
    return controller;
  }

  /// Sets the required size of the video output.
  /// This may yield substantial performance improvements if a small [width] & [height] is specified.
  ///
  /// Remember:
  /// * “Premature optimization is the root of all evil”
  /// * “With great power comes great responsibility”
  @override
  Future<void> setSize({
    int? width,
    int? height,
  }) {
    throw UnsupportedError(
      '[AndroidVideoController.setSize] is not available on Android',
    );
  }

  /// Disposes the instance. Releases allocated resources back to the system.
  Future<void> _dispose() async {
    _disposing = true;
    if (_fitDisplay) WidgetsBinding.instance.removeObserver(this);
    wid.removeListener(widListener);
    final handle = await player.handle;
    _controllers.remove(handle);
    await videoParamsSubscription?.cancel();
    super.dispose();
    wid.dispose();
    await _channel.invokeMethod('VideoOutputManager.Dispose', {
      'handle': handle.toString(),
    });
  }

  /// Currently created [AndroidVideoController]s.
  static final _controllers = HashMap<int, AndroidVideoController>();

  /// [MethodChannel] for invoking platform specific native implementation.
  static final _channel =
      const MethodChannel('com.alexmercerind/media_kit_video')
        ..setMethodCallHandler(
          (MethodCall call) async {
            try {
              debugPrint(call.method.toString());
              debugPrint(call.arguments.toString());
              switch (call.method) {
                case 'VideoOutput.Resize':
                  {
                    // Notify about updated texture ID & [Rect].
                    final int handle = call.arguments['handle'];
                    final Rect rect = Rect.fromLTWH(
                      call.arguments['rect']['left'] * 1.0,
                      call.arguments['rect']['top'] * 1.0,
                      call.arguments['rect']['width'] * 1.0,
                      call.arguments['rect']['height'] * 1.0,
                    );
                    final int id = call.arguments['id'];
                    final int wid = call.arguments['wid'];
                    _controllers[handle]?.rect.value = rect;
                    _controllers[handle]?.id.value = id;
                    _controllers[handle]?.wid.value = wid;
                    break;
                  }
                case 'VideoOutput.WaitUntilFirstFrameRenderedNotify':
                  {
                    // Notify about updated texture ID & [Rect].
                    final int handle = call.arguments['handle'];
                    debugPrint(handle.toString());
                    // Notify about the first frame being rendered.
                    final completer = _controllers[handle]
                        ?.waitUntilFirstFrameRenderedCompleter;
                    if (!(completer?.isCompleted ?? true)) {
                      completer?.complete();
                    }
                    break;
                  }
                default:
                  {
                    break;
                  }
              }
            } catch (exception, stacktrace) {
              debugPrint(exception.toString());
              debugPrint(stacktrace.toString());
            }
          },
        );
}
