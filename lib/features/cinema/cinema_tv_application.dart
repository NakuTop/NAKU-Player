import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'cinema_home_display_page.dart';
import 'cinema_nas_media.dart';
import 'cinema_tv_idle.dart';
import 'cinema_tv_home_display.dart';
import 'cinema_tv_session.dart';
import 'cinema_tv_motion.dart';

/// The existing cinema pages keep their artwork, caches and transitions inside
/// one TV navigator. Idle observation also covers players and nested dialogs.
class CinemaTVApplication extends StatefulWidget {
  const CinemaTVApplication({
    super.key,
    required this.home,
    this.client,
    this.screensaverBuilder,
    this.idleTimeout = const Duration(minutes: 10),
    this.now,
  });
  final Widget home;
  final CinemaNASClient? client;
  final Widget Function(VoidCallback onWake)? screensaverBuilder;
  final Duration idleTimeout;
  final Duration Function()? now;

  static CinemaTVApplicationState? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<CinemaTVApplicationState>();

  @override
  State<CinemaTVApplication> createState() => CinemaTVApplicationState();
}

class CinemaTVApplicationState extends State<CinemaTVApplication>
    with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();
  final _clock = Stopwatch()..start();
  final _wakeKeys = <PhysicalKeyboardKey>{};
  late final _idle = CinemaTVIdleController(timeout: widget.idleTimeout);
  late final _observer = _TVRouteActivity(activity, _queueFocusRepair);
  late final FocusHighlightStrategy _previousHighlight;
  bool _focusRepairQueued = false;
  final _playback = CinemaTVPlaybackActivity.instance;
  Timer? _timer;
  Route<void>? _saverRoute;
  Completer<void>? _saverClosed;
  FocusNode? _savedFocus;
  bool _foreground = true, _restorePending = false;
  Duration get _now => widget.now?.call() ?? _clock.elapsed;
  bool get screensaverVisible => _saverRoute != null;

  @override
  void initState() {
    super.initState();
    // Android starts in touch mode and some remotes send pointer events.
    // Waiting for a keyboard event hides the only cue to what OK will do.
    _previousHighlight = FocusManager.instance.highlightStrategy;
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_focusChanged);
    FocusManager.instance.addEarlyKeyEventHandler(_key);
    _playback.addListener(checkIdle);
    _scheduleIdle();
  }

  void activity() => _idle.activity(_now);

  void _focusChanged() {
    if (FocusManager.instance.primaryFocus is FocusScopeNode) {
      _queueFocusRepair();
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  void _queueFocusRepair() {
    if (!mounted || _focusRepairQueued || !_foreground || screensaverVisible) {
      return;
    }
    _focusRepairQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusRepairQueued = false;
      if (!mounted || !_foreground || screensaverVisible || _restorePending) {
        return;
      }
      final top = _observer.top;
      if (top is! ModalRoute || !top.isCurrent) return;
      final subtree = top.subtreeContext;
      if (subtree == null || !subtree.mounted) return;
      final scope = FocusScope.of(subtree, createDependency: false);
      // Existing controls, text editing and the player's own transport scope
      // own focus. Never pull focus from a covered or nested route.
      if (!scope.hasPrimaryFocus) return;
      // Let Flutter commit autofocus and restored route history first.
      scheduleMicrotask(() {
        if (!mounted ||
            !_foreground ||
            screensaverVisible ||
            !top.isCurrent ||
            !scope.hasPrimaryFocus) {
          return;
        }
        for (final node in scope.traversalDescendants) {
          final owner = node.context;
          if (node is FocusScopeNode ||
              owner == null ||
              !owner.mounted ||
              !TickerMode.getValuesNotifier(owner).value.enabled) {
            continue;
          }
          final box = owner.findRenderObject();
          if (box is! RenderBox ||
              !box.attached ||
              !box.hasSize ||
              box.size.isEmpty) {
            continue;
          }
          node.requestFocus();
          return;
        }
        // A loading route may have no actions yet. Observe the next natural
        // frame without polling or requesting a redraw on an idle television.
        _queueFocusRepair();
      });
    });
  }

  void _scheduleIdle() {
    _timer?.cancel();
    if (!mounted || !_foreground || screensaverVisible || _playback.isWatching) {
      return;
    }
    final delay = _idle.remaining(_now);
    if (delay != null) _timer = Timer(delay, checkIdle);
  }

  void checkIdle() {
    if (_idle.poll(
      _now,
      watching: _playback.isWatching,
      foreground: _foreground,
    )) {
      unawaited(showScreensaver(manual: false));
    } else {
      _scheduleIdle();
    }
  }

  KeyEventResult _key(KeyEvent event) {
    if (event is KeyUpEvent && _wakeKeys.remove(event.physicalKey)) {
      return KeyEventResult.handled;
    }
    if (_wakeKeys.contains(event.physicalKey)) return KeyEventResult.handled;
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      if (screensaverVisible) {
        _wakeKeys.add(event.physicalKey);
        unawaited(dismissScreensaver());
        return KeyEventResult.handled;
      }
      activity();
    }
    return KeyEventResult.ignored;
  }

  void _pageWake() {
    _wakeKeys.addAll(HardwareKeyboard.instance.physicalKeysPressed);
    _idle.wake(_now);
  }

  Future<void> showScreensaver({bool manual = true}) async {
    if (!mounted || !_foreground || screensaverVisible) return;
    if (_playback.isWatching) {
      _idle.wake(_now);
      return;
    }
    _timer?.cancel();
    if (manual) _idle.manual();
    _savedFocus = FocusManager.instance.primaryFocus;
    final closed = Completer<void>();
    _saverClosed = closed;
    final route = PageRouteBuilder<void>(
      settings: const RouteSettings(name: '/tv/screensaver'),
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) =>
          widget.screensaverBuilder?.call(_pageWake) ??
          (Platform.isAndroid
              ? CinemaTVHomeDisplay(client: widget.client, onWake: _pageWake)
              : CinemaHomeDisplayPage(
                  client: widget.client,
                  screensaver: true,
                  onWake: _pageWake,
                )),
    );
    _saverRoute = route;
    try {
      await _navigator.currentState!.push(route);
    } finally {
      if (identical(_saverRoute, route)) _saverRoute = null;
      _idle.wake(_now);
      if (!closed.isCompleted) closed.complete();
      if (mounted) {
        _restorePending = true;
        _scheduleIdle();
        if (_foreground) _restoreFocus();
      }
    }
  }

  Future<void> dismissScreensaver() async {
    final route = _saverRoute;
    if (route == null) return;
    _pageWake();
    final finished = _saverClosed?.future;
    // No exit animation or PopScope side effect should turn a wake key into a
    // second navigation command. Disposal still closes the embedded WebView.
    _navigator.currentState?.removeRoute(route);
    if (finished != null) await finished;
  }

  void _restoreFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_foreground || !_restorePending) return;
      _restorePending = false;
      final node = _savedFocus;
      if (node?.context != null && node!.canRequestFocus) node.requestFocus();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _wakeKeys.clear();
    if (!_foreground && screensaverVisible) unawaited(dismissScreensaver());
    _idle.poll(_now, watching: _playback.isWatching, foreground: _foreground);
    _scheduleIdle();
    if (_foreground && _restorePending) _restoreFocus();
    if (_foreground) _queueFocusRepair();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _clock.stop();
    _playback.removeListener(checkIdle);
    FocusManager.instance.removeListener(_focusChanged);
    FocusManager.instance.highlightStrategy = _previousHighlight;
    FocusManager.instance.removeEarlyKeyEventHandler(_key);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => activity(),
    onPointerSignal: (_) => activity(),
    child: MediaQuery(
      data: MediaQuery.of(context),
      child: Theme(
        data: Theme.of(context).copyWith(
          splashFactory: NoSplash.splashFactory,
          pageTransitionsTheme: const PageTransitionsTheme(
            builders: {
              TargetPlatform.android: CinemaTVPageTransitions(),
              TargetPlatform.linux: CinemaTVPageTransitions(),
              TargetPlatform.macOS: CinemaTVPageTransitions(),
              TargetPlatform.windows: CinemaTVPageTransitions(),
              TargetPlatform.iOS: CinemaTVPageTransitions(),
              TargetPlatform.fuchsia: CinemaTVPageTransitions(),
            },
          ),
        ),
        child: NavigatorPopHandler<void>(
          onPopWithResult: (_) {
            if (screensaverVisible) {
              unawaited(dismissScreensaver());
            } else {
              _navigator.currentState?.maybePop();
            }
          },
          child: Navigator(
            key: _navigator,
            observers: [_observer],
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              settings: const RouteSettings(name: '/tv/home'),
              builder: (_) => widget.home,
            ),
          ),
        ),
      ),
    ),
  );
}

class _TVRouteActivity extends NavigatorObserver {
  _TVRouteActivity(this.onActivity, this.recover);
  final VoidCallback onActivity;
  final VoidCallback recover;
  Route<dynamic>? top;
  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    top = topRoute;
    recover();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      onActivity();
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      onActivity();
}
