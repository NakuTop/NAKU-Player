import Cocoa
import FlutterMacOS
import window_manager
import CFNetwork
import SystemConfiguration
import Network
import IOKit.ps
import CryptoKit
import Sparkle
import Security
import LocalAuthentication

// Decoration must never become the target of a mouse event. Flutter handles
// activation clicks itself, including when the app has just regained focus.
private final class PassiveVisualEffectView: NSVisualEffectView {
  override func hitTest(_ point: NSPoint) -> NSView? {
    return nil
  }
}

// Own both views through public AppKit containment. Window style and fullscreen
// changes can rebuild AppKit's private frame view, so nothing is attached there.
private final class GlassContentViewController: NSViewController {
  let flutterViewController: FlutterViewController
  private let backdrop = PassiveVisualEffectView(frame: .zero)
  private var accessibilityObserver: NSObjectProtocol?
  var onAccessibilityChange: (([String: Bool]) -> Void)?

  var accessibilityState: [String: Bool] {
    [
      "reduceTransparency": NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
      "reduceMotion": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
    ]
  }

  deinit {
    if let observer = accessibilityObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
    }
  }

  private func updateAccessibilityAppearance() {
    let state = accessibilityState
    // Keep the material stable when another window becomes key, while honoring
    // the system accessibility override with a genuinely opaque fallback.
    backdrop.isHidden = state["reduceTransparency"] == true
    view.layer?.backgroundColor = state["reduceTransparency"] == true
      ? NSColor(srgbRed: 9.0 / 255.0, green: 9.0 / 255.0, blue: 11.0 / 255.0, alpha: 1).cgColor
      : NSColor.clear.cgColor
    onAccessibilityChange?(state)
  }

  init(flutterViewController: FlutterViewController) {
    self.flutterViewController = flutterViewController
    super.init(nibName: nil, bundle: nil)
    addChild(flutterViewController)
  }

  required init?(coder: NSCoder) {
    fatalError("GlassContentViewController is created programmatically")
  }

  override func loadView() {
    let container = NSView(frame: .zero)
    container.appearance = NSAppearance(named: .darkAqua)
    container.wantsLayer = true
    self.view = container

    backdrop.material = .hudWindow
    backdrop.blendingMode = .behindWindow
    backdrop.state = .active
    backdrop.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(backdrop)

    let flutterView = flutterViewController.view
    flutterView.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(flutterView, positioned: .above, relativeTo: backdrop)

    NSLayoutConstraint.activate([
      backdrop.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      backdrop.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      backdrop.topAnchor.constraint(equalTo: container.topAnchor),
      backdrop.bottomAnchor.constraint(equalTo: container.bottomAnchor),
      flutterView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      flutterView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      flutterView.topAnchor.constraint(equalTo: container.topAnchor),
      flutterView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
    updateAccessibilityAppearance()
    accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
      object: nil, queue: .main
    ) { [weak self] _ in
      self?.updateAccessibilityAppearance()
    }
  }
}

// Observe Sparkle's verified feed and keep automatic update prompts visible.
// Archive/feed signature validation and installation remain owned by Sparkle.
private final class NakuUpdaterObserver: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
  // Adopt the requested default once, including existing installations. Later
  // explicit changes in Software Update remain owned by Sparkle preferences.
  static func adoptAutomaticDownloadDefault(defaults: UserDefaults = .standard,
      enable: () -> Void) {
    let key = "NakuAutomaticDownloadPromptPolicyV1"
    guard !defaults.bool(forKey: key) else { return }
    enable()
    defaults.set(true, forKey: key)
  }
  static let checkInterval: TimeInterval = 24 * 60 * 60
  static let checkGrace: TimeInterval = 30
  weak var controller: SPUStandardUpdaterController?
  private var checkTimer: Timer?
  private var checkObservers = [(NotificationCenter, NSObjectProtocol)]()

  deinit {
    checkTimer?.invalidate()
    for (center, token) in checkObservers { center.removeObserver(token) }
  }

  // Sparkle remains the primary scheduler. The one-shot fallback covers a
  // missed deadline and sleep/wake without a polling loop or a second download.
  func startAutomaticCheckFallback() {
    guard checkObservers.isEmpty else { return }
    for (center, name) in [
      (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
      (NotificationCenter.default, NSApplication.didBecomeActiveNotification)
    ] {
      let token = center.addObserver(forName: name, object: nil, queue: .main) {
        [weak self] _ in self?.refreshAutomaticCheckFallback()
      }
      checkObservers.append((center, token))
    }
    refreshAutomaticCheckFallback()
  }

  static func secondsUntilFallback(lastCheck: Date?, now: Date) -> TimeInterval {
    guard let lastCheck else { return checkGrace }
    let elapsed = now.timeIntervalSince(lastCheck)
    return max(0, checkInterval + checkGrace - max(0, elapsed))
  }

  func refreshAutomaticCheckFallback() {
    checkTimer?.invalidate()
    checkTimer = nil
    guard let updater = controller?.updater, updater.automaticallyChecksForUpdates else { return }
    let delay = Self.secondsUntilFallback(lastCheck: updater.lastUpdateCheckDate, now: Date())
    scheduleAutomaticCheckFallback(after: delay)
  }

  private func scheduleAutomaticCheckFallback(after delay: TimeInterval) {
    let timer = Timer(timeInterval: max(0.1, delay), repeats: false) { [weak self] _ in
      guard let self, let updater = self.controller?.updater,
            updater.automaticallyChecksForUpdates else { return }
      let now = Date()
      // Sparkle may have checked since this timer was armed.
      let remaining = updater.lastUpdateCheckDate.map {
        Self.secondsUntilFallback(lastCheck: $0, now: now)
      } ?? 0
      if remaining > 0 {
        self.scheduleAutomaticCheckFallback(after: remaining)
      } else if updater.sessionInProgress || !updater.canCheckForUpdates {
        // A visible offer, download or installer already owns this cycle.
        // Its completion callback will arm the next deadline.
        if !updater.canCheckForUpdates {
          self.scheduleAutomaticCheckFallback(after: Self.checkGrace)
        }
      } else {
        updater.checkForUpdatesInBackground()
        self.scheduleAutomaticCheckFallback(after: Self.checkInterval + Self.checkGrace)
      }
    }
    timer.tolerance = min(5, max(0, delay / 10))
    checkTimer = timer
    RunLoop.main.add(timer, forMode: .common)
  }
  private var installationPromptPending = false
  private var playbackSessions = Set<String>()
  private var deferredInstallation: (() -> Void)?
  private var installationGeneration = 0
  private var installationDeferred = false
  var isWatchingVideo: Bool { !playbackSessions.isEmpty }

  func setPlaybackSession(_ id: String, active: Bool) {
    if active { playbackSessions.insert(id) } else { playbackSessions.remove(id) }
    guard !isWatchingVideo, let resume = deferredInstallation else { return }
    deferredInstallation = nil
    let generation = installationGeneration
    // The user already confirmed installation. Resume only after every
    // playback route (including paused/buffering/PiP video) has been closed.
    DispatchQueue.main.async { [weak self] in
      guard let self, self.installationGeneration == generation else { return }
      if self.isWatchingVideo { self.deferredInstallation = resume }
      else {
        // Keep the deferred marker until Sparkle finishes/aborts: its resume
        // handler may itself enqueue work before the final relaunch gate.
        resume()
      }
    }
  }

  func cancelDeferredInstallation() {
    installationGeneration += 1
    installationDeferred = false
    deferredInstallation = nil
  }

  func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
    // Sparkle 2.10 checks this before sending any Stage 2/termination command.
    // Its postponement hook runs only once per driver: a second Install click
    // while watching must abort that attempt rather than bypass the hook.
    if isWatchingVideo && installationDeferred {
      cancelDeferredInstallation()
      status = "更新已保留；请退出播放页后再次确认安装"
      return false
    }
    return true
  }

  func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
      forUpdate item: SUAppcastItem, state: SPUUserUpdateState) {
    if choice != .install { cancelDeferredInstallation() }
  }
  func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
      untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
    guard isWatchingVideo else { return false }
    status = "更新已就绪；退出播放页后安装并重启"
    installationDeferred = true
    deferredInstallation = installHandler
    return true
  }
  var latestVersion = "", latestBuild = "", lastError = "", status = "等待检查"

  func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
    lastError = ""
    if let latest = appcast.items.max(by: {
      $0.versionString.compare($1.versionString, options: .numeric) == .orderedAscending
    }) {
      latestVersion = latest.displayVersionString
      latestBuild = latest.versionString
    }
    status = "检查完成"
  }
  func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
    status = "发现新版本 \(item.displayVersionString)"
    // Do not foreground a background check here: Sparkle must finish its
    // automatic download before we ask it to show the installation prompt.
  }
  func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem,
      with request: NSMutableURLRequest) {
    status = "正在自动下载 \(item.displayVersionString)"
  }
  func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
    status = "下载完成，正在验证更新"
  }
  func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
      immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
    status = "更新已准备好，请确认安装并重启"
    // The automatic driver is still active here. Let it finish before
    // asking Sparkle to resume the staged installation with its normal UI.
    installationPromptPending = true
    return false
  }
  func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
      error: Error?) {
    defer { refreshAutomaticCheckFallback() }
    if error != nil { cancelDeferredInstallation() }
    guard updateCheck == .updatesInBackground, installationPromptPending else { return }
    installationPromptPending = false
    guard error == nil, !updater.sessionInProgress,
      updater.automaticallyChecksForUpdates, updater.automaticallyDownloadsUpdates else { return }
    // Sparkle has released the driver here. Request the staged update before
    // returning, as the scheduler reserves another session to probe its state.
    controller?.checkForUpdates(nil)
  }

  func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
    cancelDeferredInstallation()
    let failure = error as NSError
    if failure.domain == SUSparkleErrorDomain && failure.code == 1001 {
      status = "当前没有可安装的新版本"
      return
    }
    lastError = "更新失败（\(failure.code)）：\(failure.localizedDescription)"
    status = "检查或安装失败"
  }
  var supportsGentleScheduledUpdateReminders: Bool { true }

  func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
      andInImmediateFocus immediateFocus: Bool) -> Bool {
    // Sparkle's default waits for another activation if the regular app has
    // been running for a while. Take ownership of the timing, not the UI.
    installationPromptPending = false
    return false
  }

  func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool,
      forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
    guard !handleShowingUpdate, !state.userInitiated, let controller,
          controller.updater.automaticallyChecksForUpdates else { return }
    // Sparkle defers this delegate callback until its existing alert can be
    // focused. This reuses the alert and does not fetch or install again.
    if NSApp?.isHidden == true { NSApp.unhide(nil) }
    controller.checkForUpdates(nil)
  }
}

// An original, quiet synthesized chord, not an Apple recording or system sound.
// This owner lives with its window and never requests capture/audio permissions.
private final class NakuCinemaStartupSound {
  private weak var window: NSWindow?
  private var sound: NSSound?
  private var activeGeneration: Int64?
  private var highestGeneration: Int64?
  private var observers = [NSObjectProtocol]()

  init(window: NSWindow) {
    self.window = window
    let center = NotificationCenter.default
    for name in [NSApplication.didResignActiveNotification,
                 NSApplication.didHideNotification,
                 NSApplication.willTerminateNotification] {
      observers.append(center.addObserver(forName: name, object: nil, queue: .main) {
        [weak self] _ in self?.stop()
      })
    }
    for name in [NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification] {
      observers.append(center.addObserver(forName: name, object: window, queue: .main) {
        [weak self] _ in self?.stop()
      })
    }
  }

  deinit {
    stop()
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
  }

  func stop(generation: Int64? = nil) {
    if let generation, activeGeneration != generation { return }
    sound?.stop()
    sound = nil
    activeGeneration = nil
  }

  func play(generation: Int64, volume: Double) throws -> Bool {
    // Tokens are globally increasing across Dart player instances. Neither a
    // duplicate ready notification nor an old route may replay a completed cue.
    if let highestGeneration, generation <= highestGeneration { return false }
    stop()
    guard NSApp.isActive, !NSApp.isHidden,
          let window, window.isVisible, !window.isMiniaturized else { return false }
    highestGeneration = generation
    let quietVolume = min(0.6, max(0, volume))
    guard quietVolume > 0 else { return false }
    let url = try Self.cachedWaveURL()
    guard let prepared = NSSound(contentsOf: url, byReference: false) else {
      throw NSError(domain: "naku.cinema-startup-sound", code: 1,
        userInfo: [NSLocalizedDescriptionKey: "无法准备影院提示音。"])
    }
    prepared.loops = false
    prepared.volume = Float(quietVolume)
    guard prepared.play() else {
      throw NSError(domain: "naku.cinema-startup-sound", code: 2,
        userInfo: [NSLocalizedDescriptionKey: "当前音频输出暂不可用。"])
    }
    sound = prepared
    activeGeneration = generation
    return true
  }

  private static func cachedWaveURL() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      Bundle.main.bundleIdentifier ?? "naku-player", isDirectory: true)
      .appendingPathComponent("cinema-audio", isDirectory: true)
    try FileManager.default.createDirectory(at: directory,
      withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let url = directory.appendingPathComponent("original-startup-chord-v2.wav")
    if !FileManager.default.fileExists(atPath: url.path) {
      try waveData().write(to: url, options: .atomic)
    }
    return url
  }

  private static func waveData() -> Data {
    let sampleRate = 22_050
    let duration = 1.18
    let samples = Int(Double(sampleRate) * duration)
    let pcmBytes = samples * 2
    var data = Data(capacity: 44 + pcmBytes)
    func word(_ value: UInt16) {
      var little = value.littleEndian
      withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }
    func dword(_ value: UInt32) {
      var little = value.littleEndian
      withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }
    data.append(contentsOf: "RIFF".utf8)
    dword(UInt32(36 + pcmBytes))
    data.append(contentsOf: "WAVEfmt ".utf8)
    dword(16)
    word(1) // Linear PCM.
    word(1) // Mono; no synthetic spatial movement over the video soundtrack.
    dword(UInt32(sampleRate))
    dword(UInt32(sampleRate * 2))
    word(2)
    word(16)
    data.append(contentsOf: "data".utf8)
    dword(UInt32(pcmBytes))

    let frequencies = [164.8138, 329.6276, 415.3047, 493.8833, 739.9888]
    let weights = [0.20, 0.28, 0.18, 0.22, 0.12]
    for index in 0..<samples {
      let time = Double(index) / Double(sampleRate)
      let attack = pow(sin(min(1, time / 0.065) * .pi / 2), 2)
      let release = pow(max(0, 1 - time / duration), 1.8)
      var signal = 0.0
      for voice in frequencies.indices {
        let localTime = max(0, time - Double(voice) * 0.006)
        let phase = 2 * Double.pi * frequencies[voice] * localTime
        signal += weights[voice] * (sin(phase) + 0.08 * sin(phase * 2))
      }
      let value = Int16((min(1, max(-1, signal * attack * release * 0.82))
        * Double(Int16.max)).rounded())
      word(UInt16(bitPattern: value))
    }
    return data
  }
}

class MainFlutterWindow: NakuFullscreenWindow {
  // Keep the engine owner explicit; the window's root controller is the glass
  // container, while all plugin registrars still belong to this Flutter child.
  private(set) var flutterViewController: FlutterViewController?
  private var updaterController: SPUStandardUpdaterController?
  private let updaterObserver = NakuUpdaterObserver()
  func setNativePlaybackSession(_ id: String, active: Bool) {
    updaterObserver.setPlaybackSession("native-" + id, active: active)
  }
  private var downloadActivity: NSObjectProtocol?
  private let nasMovies = NakuNASMovies()
  private var miniDiscovery: NakuMiniDiscovery?
  private var desktopControls: NakuDesktopWindowController?
  private var cinemaStartupSound: NakuCinemaStartupSound?
  private var routeStore: SCDynamicStore?
  private let routePath = NWPathMonitor()
  private var powerSource: CFRunLoopSource?
  private var playbackPowerObservers: [NSObjectProtocol] = []

  deinit {
    miniDiscovery?.stop()
    if let store = routeStore { SCDynamicStoreSetDispatchQueue(store, nil) }
    if let source = powerSource { CFRunLoopSourceInvalidate(source) }
    routePath.cancel()
    for token in playbackPowerObservers { NotificationCenter.default.removeObserver(token) }
    cinemaStartupSound?.stop()
    if let activity = downloadActivity { ProcessInfo.processInfo.endActivity(activity) }
  }

  override func awakeFromNib() {
    enableNativeFullscreen()
    let flutterViewController = FlutterViewController()
    // Match native titlebar/sheets to the cinema surface, not the light desktop.
    self.appearance = NSAppearance(named: .darkAqua)
    self.backgroundColor = NSColor.clear
    self.isOpaque = false
    flutterViewController.backgroundColor = NSColor.clear
    self.flutterViewController = flutterViewController
    let windowFrame = self.frame
    let glassController = GlassContentViewController(
      flutterViewController: flutterViewController)
    self.contentViewController = glassController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let playbackPowerChannel = FlutterMethodChannel(name: "naku/playback-power",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    let pathMonitor = routePath
    let readPower: () -> [String: Any] = { [weak self, weak pathMonitor] in
      let info = ProcessInfo.processInfo
      let thermal = info.thermalState
      let battery = IOPSGetProvidingPowerSourceType(nil)?.takeUnretainedValue() as String?
      let path = pathMonitor?.currentPath
      return ["maxRefreshHz": self?.screen?.maximumFramesPerSecond ?? 0,
              "onBattery": battery == "Battery Power",
              "metered": path?.isExpensive == true || path?.isConstrained == true,
              "lowPowerMode": info.isLowPowerModeEnabled,
              "thermalPressure": thermal == .serious || thermal == .critical]
    }
    playbackPowerChannel.setMethodCallHandler { call, result in
      if call.method == "reserveSpace" {
        DispatchQueue.global(qos: .utility).async {
          let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSTemporaryDirectory())
          let bytes = (attrs?[.systemFreeSize] as? NSNumber)?.int64Value ?? -1
          DispatchQueue.main.async { result(bytes) }
        }
      } else if call.method == "state" {
        result(readPower())
      } else { result(FlutterMethodNotImplemented) }
    }
    powerSource = IOPSNotificationCreateRunLoopSource({ _ in
      NotificationCenter.default.post(name: Notification.Name("NAKU.PowerSource"), object: nil)
    }, nil)?.takeRetainedValue()
    if let source = powerSource { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    let powerEvents: [Notification.Name] = [Notification.Name("NAKU.PowerSource"),
      .NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification,
      NSWindow.didChangeScreenNotification, NSApplication.didChangeScreenParametersNotification
    ]
    playbackPowerObservers = powerEvents.map { name in
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
        playbackPowerChannel.invokeMethod("changed", arguments: readPower())
      }
    }
    NakuSubtitleTools.register(with: flutterViewController.engine.binaryMessenger)
    if !NakuMiniBundle.isServer {
      NakuHomePodAudio.register(with: flutterViewController.engine.binaryMessenger)
      NakuHomePodAudio.shared.onEnabledChange = { [weak self] active in
        self?.setNativePlaybackSession("homepod-system-audio", active: active)
      }
      DispatchQueue.main.async { NakuHomePodAudio.shared.restoreSavedRoute() }
    }
    let nasChannel = FlutterMethodChannel(name: "naku/nas-movies", binaryMessenger: flutterViewController.engine.binaryMessenger)
    nasChannel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(nil); return }
      self.nasMovies.handle(call, result: result)
    }

    let miniChannel = FlutterMethodChannel(name: "naku/mini-discovery",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    let discovery = NakuMiniDiscovery { event, data in
      miniChannel.invokeMethod(event, arguments: data)
    }
    miniDiscovery = discovery
    miniChannel.setMethodCallHandler { [weak discovery] call, result in
      switch call.method {
      case "start": discovery?.start(); result(nil)
      case "stop": discovery?.stop(); result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }

    let desktopControls = NakuDesktopWindowController(window: self)
    self.desktopControls = desktopControls
    cinemaStartupSound = NakuCinemaStartupSound(window: self)
    let desktopChannel = FlutterMethodChannel(name: "naku/desktop-controls",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    desktopControls.onVisibilityChange = { [weak self] hidden in
      if hidden { self?.cinemaStartupSound?.stop() }
      desktopChannel.invokeMethod("visibilityChanged", arguments: ["hidden": hidden])
    }
    desktopControls.onStateChange = { state in
      desktopChannel.invokeMethod("stateChanged", arguments: state)
    }
    desktopChannel.setMethodCallHandler { [weak self, weak desktopControls] call, result in
      guard let controls = desktopControls else { result(nil); return }
      switch call.method {
      case "state": result(controls.state)
      case "configure":
        guard let args = call.arguments as? [String: Any],
              let enabled = args["hotkeyEnabled"] as? Bool,
              let shortcut = args["shortcut"] as? String,
              let translucent = args["translucent"] as? Bool,
              let opacity = args["opacity"] as? Double else {
          result(FlutterError(code: "invalid", message: "窗口设置无效。", details: nil)); return
        }
        do {
          try controls.configure(hotkeyEnabled: enabled, shortcut: shortcut,
            translucent: translucent, opacity: opacity)
          result(controls.state)
        } catch {
          result(FlutterError(code: "window_configuration", message: error.localizedDescription, details: nil))
        }
      case "previewOpacity":
        guard let opacity = call.arguments as? Double else {
          result(FlutterError(code: "invalid", message: "透明度无效。", details: nil)); return
        }
        controls.previewOpacity(opacity)
        result(nil)
      case "hide": controls.hide(); result(nil)
      case "show": controls.show(); result(nil)
      case "playCinemaStartupSound":
        guard let args = call.arguments as? [String: Any],
              let generation = args["generation"] as? Int64, generation >= 0,
              let volume = (args["volume"] as? NSNumber)?.doubleValue,
              volume.isFinite else {
          result(FlutterError(code: "invalid", message: "影院提示音参数无效。", details: nil)); return
        }
        do {
          result(try self?.cinemaStartupSound?.play(generation: generation, volume: volume) ?? false)
        } catch {
          result(FlutterError(code: "cinema_sound", message: error.localizedDescription, details: nil))
        }
      case "stopCinemaStartupSound":
        if let arguments = call.arguments, !(arguments is NSNull) {
          guard let args = arguments as? [String: Any],
                let generation = args["generation"] as? Int64 else {
            result(FlutterError(code: "invalid", message: "影院提示音代次无效。", details: nil)); return
          }
          self?.cinemaStartupSound?.stop(generation: generation)
        } else {
          self?.cinemaStartupSound?.stop()
        }
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
    if let appMenu = NSApp.mainMenu?.items.first?.submenu {
      let toggle = NSMenuItem(title: "隐藏/显示窗口", action: #selector(NakuDesktopWindowController.toggleWindow(_:)), keyEquivalent: "")
      toggle.target = desktopControls
      appMenu.insertItem(toggle, at: min(3, appMenu.items.count))
    }

    for (channelName, service) in [
      ("naku/bili-credentials", "com.shenminghao.yingchuan.bilibili.playback"),
      ("naku/danmaku-credentials", "com.shenminghao.yingchuan.dandanplay"),
      ("naku/logvar-credentials", "com.shenminghao.yingchuan.logvar"),
    ] {
    let danmakuChannel = FlutterMethodChannel(
      name: channelName, binaryMessenger: flutterViewController.engine.binaryMessenger)
    let credentialQueue = DispatchQueue(label: "naku.credentials.\(service)", qos: .userInitiated)
    danmakuChannel.setMethodCallHandler { call, result in
      let respond: FlutterResult = { value in
        DispatchQueue.main.async { result(value) }
      }
      let handle = {
      var query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: channelName == "naku/logvar-credentials" ? "nas-v1" : "client",
        kSecAttrSynchronizable as String: false,
      ]
      if channelName == "naku/logvar-credentials",
         let args = call.arguments as? [String: String], args["nonInteractive"] == "true" {
        let authentication = LAContext()
        authentication.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = authentication
      }
      func failure(_ status: OSStatus) {
        respond(FlutterError(code: "keychain", message: "无法访问本机钥匙串 (\(status))", details: nil))
      }
      switch call.method {
      case "read":
        var request = query
        if channelName != "naku/danmaku-credentials" {
          let authentication = LAContext()
          authentication.interactionNotAllowed = true
          request[kSecUseAuthenticationContext as String] = authentication
        }
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { respond(nil); return }
        guard status == errSecSuccess else { failure(status); return }
        guard let data = value as? Data,
              let credentials = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
          respond(FlutterError(code: "keychain_data", message: "本机凭据无法读取，请重新登录", details: nil))
          return
        }
        respond(credentials)
      case "save":
        guard let args = call.arguments as? [String: String],
              let id = args["id"], let secret = args["secret"],
              !id.isEmpty, !secret.isEmpty, id.count <= (channelName == "naku/logvar-credentials" ? 1024 : 256), secret.count <= 1024,
              !id.contains("\n"), !id.contains("\r"),
              !secret.contains("\n"), !secret.contains("\r"),
              let data = try? JSONSerialization.data(withJSONObject: ["id": id, "secret": secret]) else {
          respond(FlutterError(code: "invalid", message: "本机凭据无效", details: nil)); return
        }
        let updates = [kSecValueData as String: data] as CFDictionary
        var status = SecItemUpdate(query as CFDictionary, updates)
        if status == errSecItemNotFound {
          var item = query
          item[kSecValueData as String] = data
          item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
          status = SecItemAdd(item as CFDictionary, nil)
        }
        if status == errSecSuccess { respond(nil) } else { failure(status) }
      case "clear":
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound { respond(nil) } else { failure(status) }
      default: respond(FlutterMethodNotImplemented)
      }
      }
      if channelName != "naku/danmaku-credentials" {
        credentialQueue.async(execute: handle)
      } else { handle() }
    }

    }

    let appearanceChannel = FlutterMethodChannel(
      name: "naku/appearance", binaryMessenger: flutterViewController.engine.binaryMessenger)
    var appearanceListenerReady = false
    appearanceChannel.setMethodCallHandler { [weak glassController] call, result in
      guard call.method == "state" else {
        result(FlutterMethodNotImplemented)
        return
      }
      appearanceListenerReady = true
      result(glassController?.accessibilityState ?? [:])
    }
    glassController.onAccessibilityChange = { [weak self] state in
      let reduced = state["reduceTransparency"] == true
      self?.isOpaque = reduced
      self?.backgroundColor = reduced
        ? NSColor(srgbRed: 9.0 / 255.0, green: 9.0 / 255.0, blue: 11.0 / 255.0, alpha: 1)
        : NSColor.clear
      if appearanceListenerReady {
        appearanceChannel.invokeMethod("accessibilityChanged", arguments: state)
      }
    }
    glassController.onAccessibilityChange?(glassController.accessibilityState)

    let networkChannel = FlutterMethodChannel(
      name: "yingchuan/network",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    // Subscribe to changes, including VPN, proxy and DNS changes that keep
    // the same Wi-Fi interface. Only re-read the full snapshot on demand.
    let patterns = ["State:/Network/Global/IPv[46]", "State:/Network/Global/DNS",
                    "State:/Network/Service/.*/IPv[46]", "State:/Network/Service/.*/DHCP"]
    let routeChanged = Notification.Name("NAKU.RouteChanged")
    let center = NotificationCenter.default
    playbackPowerObservers.append(center.addObserver(forName: routeChanged, object: nil, queue: .main) { _ in
      networkChannel.invokeMethod("changed", arguments: nil)
    })
    if let store = SCDynamicStoreCreate(nil, "NAKU.NetworkEvents" as CFString, { _, _, _ in
      NotificationCenter.default.post(name: Notification.Name("NAKU.RouteChanged"), object: nil)
    }, nil), SCDynamicStoreSetNotificationKeys(store, nil,
      (patterns + ["State:/Network/Global/Proxies", "Setup:/Network/.*/Proxies"]) as CFArray),
      SCDynamicStoreSetDispatchQueue(store, DispatchQueue.main) {
      routeStore = store
    }
    pathMonitor.pathUpdateHandler = { [weak pathMonitor] _ in
      guard pathMonitor != nil else { return }
      playbackPowerChannel.invokeMethod("changed", arguments: readPower())
      networkChannel.invokeMethod("changed", arguments: nil)
    }
    pathMonitor.start(queue: .main)
    let eventsAvailable = routeStore != nil
    let routeQueue = DispatchQueue(label: "NAKU.NetworkSnapshot", qos: .utility)
    networkChannel.setMethodCallHandler { call, result in
      if call.method == "eventsAvailable" { result(eventsAvailable); return }
      guard call.method == "systemProxy" else {
        result(FlutterMethodNotImplemented)
        return
      }
      routeQueue.async {
        let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] ?? [:]
        let keys = ["HTTPEnable", "HTTPProxy", "HTTPPort", "HTTPSEnable", "HTTPSProxy", "HTTPSPort",
                    "ExceptionsList", "ExcludeSimpleHostnames", "ProxyAutoConfigEnable"]
        var snapshot: [String: Any] = [:]
        for key in keys { if let value = settings[key] { snapshot[key] = value } }
        // Include a local-only network signature even when a hotel's HTTP proxy
        // configuration is identical to the home network. No Wi-Fi location
        // permission, network name, or address is sent to a remote service.
        if let store = SCDynamicStoreCreate(nil, "NAKU.RouteIdentity" as CFString, nil, nil) {
          var state: [String: Any] = [:]
          func jsonValue(_ value: Any) -> Any {
            if let data = value as? Data { return data.base64EncodedString() }
            if let date = value as? Date { return date.timeIntervalSince1970 }
            if let values = value as? [String: Any] { return values.mapValues { jsonValue($0) } }
            if let values = value as? [Any] { return values.map { jsonValue($0) } }
            if value is String || value is NSNumber { return value }
            return String(describing: value)
          }
          for pattern in patterns {
            let keys = SCDynamicStoreCopyKeyList(store, pattern as CFString) as? [String] ?? []
            for key in keys {
              if let value = SCDynamicStoreCopyValue(store, key as CFString) {
                state[key] = jsonValue(value)
              }
            }
          }
          if let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]) {
            snapshot["NAKUNetworkSignature"] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
          }
        }
        let value = snapshot
        DispatchQueue.main.async { result(value) }
      }
    }

    let downloadPowerChannel = FlutterMethodChannel(
      name: "naku/download-power", binaryMessenger: flutterViewController.engine.binaryMessenger)
    downloadPowerChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "setActive", let active = call.arguments as? Bool else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self = self else { result(nil); return }
      if active && self.downloadActivity == nil {
        // userInitiated prevents App Nap and idle system sleep, not display
        // sleep. macOS still honours lid close, explicit sleep and low battery.
        self.downloadActivity = ProcessInfo.processInfo.beginActivity(
          options: [.userInitiated], reason: "NAKU video downloads")
      } else if !active, let activity = self.downloadActivity {
        ProcessInfo.processInfo.endActivity(activity)
        self.downloadActivity = nil
      }
      result(nil)
    }

    // The player appcast must never replace the independent server bundle.
    if NakuMiniBundle.isServer {
      super.awakeFromNib()
      return
    }

    // Keep one native controller alive for the window lifetime. Sparkle owns its
    // persisted preferences, signature validation, scheduler, and installer UI.
    let updater = SPUStandardUpdaterController(
      startingUpdater: false, updaterDelegate: updaterObserver, userDriverDelegate: updaterObserver)
    // Set the persisted value as well as Info.plist's fresh-install default:
    // existing installations must adopt the daily schedule too.
    updater.updater.updateCheckInterval = NakuUpdaterObserver.checkInterval
    updaterController = updater
    updaterObserver.controller = updater
    NakuUpdaterObserver.adoptAutomaticDownloadDefault {
      updater.updater.automaticallyChecksForUpdates = true
      updater.updater.automaticallyDownloadsUpdates = true
    }
    updater.startUpdater()
    updaterObserver.startAutomaticCheckFallback()
    let updateChannel = FlutterMethodChannel(
      name: "naku/updater", binaryMessenger: flutterViewController.engine.binaryMessenger)
    updateChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "playbackSession":
        guard let args = call.arguments as? [String: Any],
          let id = args["id"] as? String, !id.isEmpty,
          let active = args["active"] as? Bool else {
          result(FlutterError(code: "arguments", message: "无效的播放状态", details: nil))
          return
        }
        self.updaterObserver.setPlaybackSession(id, active: active)
        result(nil)
      case "state":
        result([
          "checkIntervalSeconds": updater.updater.updateCheckInterval,
          "playbackProtected": self.updaterObserver.isWatchingVideo,
          "automaticChecks": updater.updater.automaticallyChecksForUpdates,
          "automaticDownloads": updater.updater.automaticallyDownloadsUpdates,
          "canCheck": updater.updater.canCheckForUpdates,
          "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
          "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
          "latestPublishedVersion": self.updaterObserver.latestVersion,
          "latestPublishedBuild": self.updaterObserver.latestBuild,
          "lastCheck": updater.updater.lastUpdateCheckDate?.timeIntervalSince1970 ?? 0,
          "status": self.updaterObserver.status,
          "lastError": self.updaterObserver.lastError
        ])
      case "check":
        self.updaterObserver.lastError = ""
        self.updaterObserver.status = "正在检查更新"
        updater.checkForUpdates(nil)
        result(nil)
      case "configure":
        guard let args = call.arguments as? [String: Bool] else {
          result(FlutterError(code: "arguments", message: "无效的更新设置", details: nil))
          return
        }
        if let enabled = args["automaticChecks"] {
          updater.updater.automaticallyChecksForUpdates = enabled
        }
        if let enabled = args["automaticDownloads"] {
          updater.updater.automaticallyDownloadsUpdates = enabled
          if enabled && args["automaticChecks"] != false {
            updater.updater.automaticallyChecksForUpdates = true
          }
        }
        if args["automaticChecks"] == false {
          updater.updater.automaticallyDownloadsUpdates = false
        }
        // Let Sparkle reset its scheduler after preference changes. A
        // foreground check here would turn automatic downloads into a manual
        // update offer. Every subsequent app launch also checks immediately.
        updater.updater.resetUpdateCycleAfterShortDelay()
        self.updaterObserver.refreshAutomaticCheckFallback()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    if let appMenu = NSApp.mainMenu?.items.first?.submenu {
      let item = NSMenuItem(title: "检查更新…",
        action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
      item.target = updater
      appMenu.insertItem(item, at: min(2, appMenu.items.count))
    }

    super.awakeFromNib()
  }

  override public func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
    super.order(place, relativeTo: otherWin)
    // Only the player runs windowManager.show() after Dart initialization.
    // Mini owns its window in AppKit and must stay visible from its first order.
    if !NakuMiniBundle.isServer { hiddenWindowAtLaunch() }
  }
}

// The Flutter caller starts browsing after login. Bonjour supplies an address
// only. Pairing still requires the TV's private, expiring NAS document.
final class NakuMiniDiscovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
  private let emit: (String, [String: Any]) -> Void
  private let makeBrowser: () -> NetServiceBrowser
  private var browser: NetServiceBrowser?
  private var services = [String: NetService]()
  private var endpoints = [String: (host: String, port: Int)]()
  private var retries = [String: DispatchWorkItem]()
  private var restart: DispatchWorkItem?

  init(makeBrowser: @escaping () -> NetServiceBrowser = { NetServiceBrowser() },
       emit: @escaping (String, [String: Any]) -> Void) {
    self.makeBrowser = makeBrowser
    self.emit = emit
  }

  func start() {
    guard browser == nil, restart == nil else { return }
    let browser = makeBrowser()
    self.browser = browser
    browser.delegate = self
    browser.searchForServices(ofType: "_nakuplay._tcp.", inDomain: "local.")
  }

  func stop() {
    restart?.cancel()
    restart = nil
    browser?.delegate = nil
    browser?.stop()
    browser = nil
    for id in Array(services.keys) { remove(id, notify: false) }
  }

  private func retryBrowse(_ sender: NetServiceBrowser) {
    guard browser === sender else { return }
    for id in Array(services.keys) { remove(id, notify: true) }
    stop()
    let retry = DispatchWorkItem { [weak self] in
      self?.restart = nil
      self?.start()
    }
    restart = retry
    DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: retry)
  }

  func netServiceBrowser(_ sender: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
    retryBrowse(sender)
  }

  func netServiceBrowserDidStopSearch(_ sender: NetServiceBrowser) {
    retryBrowse(sender)
  }

  private func identifier(_ service: NetService) -> String? {
    guard service.name.hasPrefix("Naku-") else { return nil }
    let id = String(service.name.dropFirst(5))
    return NASMovieSession.validCastID(id) ? id : nil
  }

  private func remove(_ id: String, notify: Bool) {
    retries.removeValue(forKey: id)?.cancel()
    let service = services.removeValue(forKey: id)
    service?.delegate = nil
    service?.stop()
    if endpoints.removeValue(forKey: id) != nil && notify { emit("lost", ["id": id]) }
  }

  func netServiceBrowser(_ sender: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
    guard browser === sender, let id = identifier(service),
          services[id] !== service, services.count < 64 || services[id] != nil else { return }
    remove(id, notify: true)
    services[id] = service
    service.delegate = self
    service.resolve(withTimeout: 6)
  }

  func netServiceBrowser(_ sender: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
    guard browser === sender, let id = identifier(service) else { return }
    remove(id, notify: true)
  }

  // A TV may announce before DHCP completes. Only retry while still advertised.
  private func retryResolution(_ service: NetService, id: String) {
    guard retries[id] == nil else { return }
    let retry = DispatchWorkItem { [weak self, weak service] in
      guard let self, let service, self.services[id] === service else { return }
      self.retries[id] = nil
      service.resolve(withTimeout: 6)
    }
    retries[id] = retry
    DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: retry)
  }

  func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
    guard let id = identifier(sender), services[id] === sender else { return }
    retryResolution(sender, id: id)
  }

  func netServiceDidResolveAddress(_ sender: NetService) {
    guard let id = identifier(sender), services[id] === sender else { return }
    guard (1...65535).contains(sender.port),
          let host = sender.addresses?.lazy.compactMap(Self.privateIPv4).first else {
      retryResolution(sender, id: id)
      return
    }
    retries.removeValue(forKey: id)?.cancel()
    if let prior = endpoints[id], prior.host == host, prior.port == sender.port { return }
    endpoints[id] = (host, sender.port)
    emit("found", ["id": id, "host": host, "port": sender.port])
  }

  private static func privateIPv4(_ data: Data) -> String? {
    var address = sockaddr_in()
    guard data.count >= MemoryLayout<sockaddr_in>.size else { return nil }
    _ = withUnsafeMutableBytes(of: &address) { data.copyBytes(to: $0) }
    guard address.sin_family == AF_INET else { return nil }
    var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
    guard inet_ntop(AF_INET, &address.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
    let host = String(cString: buffer)
    return NASMovieSession.isPrivateIPv4(host) ? host : nil
  }
}
