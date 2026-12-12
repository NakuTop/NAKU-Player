import AppKit
import AVFoundation
import CoreAudio
import Foundation
import Darwin
import Network
#if canImport(FlutterMacOS)
import FlutterMacOS
#endif

/// Opt-in system audio forwarding. Only an explicitly connected speaker is restored at launch.
final class NakuHomePodAudio: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
  static let shared = NakuHomePodAudio()
  var onEnabledChange: ((Bool) -> Void)?

  private struct Speaker {
    let id: String, name: String, address: String, model: String
    let port: Int
    var dictionary: [String: Any] {
      ["id": id, "name": name, "address": address, "port": port, "model": model]
    }
  }
  private let browser = NetServiceBrowser()
  private var services: [String: NetService] = [:]
  private var speakers: [String: Speaker] = [:]
  private var discoveryCompletions: [([String: Any]) -> Void] = []
  private var discoveryTimer: Timer?
  private let sessionQueue = DispatchQueue(label: "naku.homepod.session", qos: .userInitiated)
  private var sender: NakuAirPlaySender?
  private var capture: NakuVirtualAudioCapture?
  private var healthTimer: Timer?
  private var forwardingActivity: NSObjectProtocol?
  private var terminationObserver: NSObjectProtocol?
  private var workspaceObservers: [NSObjectProtocol] = []
  private var networkMonitor: NWConnection?
  private let networkQueue = DispatchQueue(label: "naku.homepod.network")
  private var networkLossTimer: Timer?
  private let captureGuard = NakuHomePodSessionGuard()
  // Accessed only on sessionQueue; start/stop ordering prevents old cleanup
  // from touching a newer session.
  private var pendingCapture: NakuVirtualAudioCapture?
  private var pendingStops = 0
  private var lastDiagnostics: [String: Any] = [:]
  private var interruptionReason: String?
  private var generation: UInt64 = 0
  private var status = "off"
  private var enabled = false
  private static let savedRouteKey = "naku.homepod.savedRoute"
  private var reconnectTimer: Timer?
  private var recovery = NakuHomePodRecovery()
  private var recoveryOutput: AudioDeviceID?

  private var savedRoute: [String: Any]? {
    UserDefaults.standard.dictionary(forKey: Self.savedRouteKey)
  }
  private var errorMessage: String?
  private var selected: Speaker?
  private var latencyMs = 120
  private var receiverVolume: Double = {
    let stored = UserDefaults.standard.object(forKey: "naku.homepod.receiverVolume") as? NSNumber
    let value = stored?.doubleValue ?? 40
    return value.isFinite ? min(100, max(0, value)) : 40
  }()
  private var capturedBytes: UInt64 = 0
  private var nonzeroSamples: UInt64 = 0
  private var peakSample = 0
  private var healthTicks = 0
  private let counterLock = NSLock()
  private var outputListener: AudioObjectPropertyListenerBlock?

  override init() {
    super.init()
    browser.delegate = self
    NakuVirtualAudioDriver.recoverInterruptedRoute()
    terminationObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.willTerminateNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.shutdown() }
    let workspace = NSWorkspace.shared.notificationCenter
    workspaceObservers.append(workspace.addObserver(
      forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
    ) { [weak self] _ in
      guard let self, self.enabled || self.capture != nil || self.pendingStops > 0 || self.recovery.wanted else { return }
      self.recovery.sleeping = true
      self.interrupt("sleep", restoreImmediately: true, message: "Mac 已进入睡眠，唤醒后自动连接 HomePod。")
    })
    workspaceObservers.append(workspace.addObserver(
      forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      guard let self else { return }
      self.recovery.sleeping = false
      guard self.interruptionReason == "sleep" else { return }
      self.scheduleReconnect()
    })
  }

  deinit {
    if let observer = terminationObserver { NotificationCenter.default.removeObserver(observer) }
    for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    networkMonitor?.cancel()
    reconnectTimer?.invalidate()
    networkLossTimer?.invalidate()
  }

  var state: [String: Any] {
    counterLock.lock()
    let bytes = capturedBytes, nonzero = nonzeroSamples
    let peak = peakSample
    counterLock.unlock()
    var result: [String: Any] = [
      "supported": Self.supported, "enabled": enabled, "status": status,
      "remembered": savedRoute != nil,
      "devices": speakers.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        .map { $0.dictionary },
      "source": "system", "latencyMs": latencyMs,
      "routeActive": enabled && status == "streaming" && capture != nil,
      "restoring": pendingStops > 0,
      "receiverVolume": receiverVolume,
      "capturedFrames": NSNumber(value: bytes / 4),
      "nonzeroSamples": NSNumber(value: nonzero), "peakSample": peak,
    ]
    result.merge(sender.map(diagnostics) ?? lastDiagnostics) { _, current in current }
    if let interruptionReason { result["interruptionReason"] = interruptionReason }
    if let selected { result["deviceId"] = selected.id; result["deviceName"] = selected.name }
    else if let savedRoute {
      result["deviceId"] = savedRoute["id"]; result["deviceName"] = savedRoute["name"]
    }
    if let errorMessage { result["error"] = errorMessage }
    return result.merging(NakuVirtualAudioDriver.state) { _, new in new }
  }

  private static var supported: Bool { true }

  private func diagnostics(_ sender: NakuAirPlaySender) -> [String: Any] {
    ["captureDroppedFrames": NSNumber(value: capture?.droppedFrames ?? 0),
     "packetsSent": NSNumber(value: sender.packetsSent),
     "senderBufferedFrames": sender.bufferedFrames,
     "senderUnderruns": NSNumber(value: sender.underruns),
     "senderDroppedFrames": NSNumber(value: sender.droppedFrames),
     "senderDriftPPM": sender.driftPPM,
     "senderLateSends": NSNumber(value: sender.lateSends),
     "senderIdleLateSends": NSNumber(value: sender.idleLateSends),
     "senderClockResets": NSNumber(value: sender.clockResets),
     "senderRetransmitRequests": NSNumber(value: sender.retransmitRequests)]
  }

  private func interrupt(_ reason: String, restoreImmediately: Bool = false, message: String) {
    reconnectTimer?.invalidate(); reconnectTimer = nil
    generation &+= 1
    stopSession(restoreImmediately: restoreImmediately)
    interruptionReason = reason
    status = "interrupted"; errorMessage = message
    // Resolved addresses belong to the old network. Late Bonjour callbacks
    // must not refill the list after an interrupted session.
    browser.stop()
    for service in services.values { service.delegate = nil; service.stop() }
    services.removeAll(); speakers.removeAll()
    finishDiscovery()
    scheduleReconnect()
  }

  private func monitorNetwork(address: String, port: Int, token: UInt64) {
    networkMonitor?.cancel()
    networkLossTimer?.invalidate(); networkLossTimer = nil
    // UDP supplies destination-specific route observation without sending any
    // application payload or creating a second AirPlay/control/audio stream.
    // The global Internet route can change under a VPN while LAN audio works.
    guard let endpointPort = NWEndpoint.Port(rawValue: UInt16(port)) else { return }
    let monitor = NWConnection(host: NWEndpoint.Host(address), port: endpointPort, using: .udp)
    networkMonitor = monitor
    monitor.pathUpdateHandler = { [weak self] path in
      let action = NakuHomePodNetworkAction(available: path.status == .satisfied)
      DispatchQueue.main.async {
        guard let self, self.generation == token, self.enabled else { return }
        switch action {
        case .cancelLoss:
          self.networkLossTimer?.invalidate(); self.networkLossTimer = nil
        case .confirmLoss:
          guard self.networkLossTimer == nil else { return }
          self.networkLossTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            guard let self, self.generation == token, self.enabled else { return }
            NakuAudioLog.write("NAKUHomePod destination unavailable for 3 seconds")
            self.interrupt("network", message: "HomePod 网络暂时不可达，已恢复本机声音。")
          }
        }
      }
    }
    monitor.start(queue: networkQueue)
  }

  private func startCapture(_ tap: NakuVirtualAudioCapture, token: UInt64) throws {
    guard captureGuard.isCurrent(token) else { throw NakuAirPlayError.invalid("连接已取消。") }
    pendingCapture = tap
    try tap.start(shouldContinue: { [captureGuard] in captureGuard.isCurrent(token) })
    guard captureGuard.isCurrent(token) else {
      tap.stop()
      pendingCapture = nil
      throw NakuAirPlayError.invalid("连接已取消。")
    }
  }

  func discover(completion: @escaping ([String: Any]) -> Void) {
    guard Self.supported else { completion(state); return }
    discoveryCompletions.append(completion)
    guard discoveryTimer == nil else { return }
    if !enabled { status = "discovering" }
    errorMessage = nil
    browser.stop()
    for service in services.values { service.stop() }
    services.removeAll(); speakers.removeAll()
    browser.searchForServices(ofType: "_airplay._tcp.", inDomain: "local.")
    discoveryTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in
      self?.finishDiscovery()
    }
  }

  private func finishDiscovery() {
    discoveryTimer?.invalidate(); discoveryTimer = nil
    browser.stop()
    if status == "discovering" { status = "off" }
    let callbacks = discoveryCompletions; discoveryCompletions.removeAll()
    let value = state
    callbacks.forEach { $0(value) }
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
    let key = service.domain + service.type + service.name
    services[key] = service
    service.delegate = self
    service.resolve(withTimeout: 3)
  }

  func netServiceDidResolveAddress(_ service: NetService) {
    let txt = service.txtRecordData().map(NetService.dictionary(fromTXTRecord:)) ?? [:]
    func text(_ key: String) -> String? { txt[key].flatMap { String(data: $0, encoding: .utf8) } }
    let model = text("model") ?? ""
    // This sender is qualified against HomePod's realtime PCM profile. Other
    // AirPlay receiver formats must be qualified before exposing them here.
    guard model.hasPrefix("AudioAccessory") || model.lowercased().contains("homepod") else { return }
    guard let address = service.addresses?.compactMap(Self.ipv4).first,
          service.port > 0, service.port <= 65535 else { return }
    let id = text("deviceid") ?? service.domain + service.type + service.name
    speakers[id] = Speaker(id: id, name: service.name, address: address, model: model, port: service.port)
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
    errorMessage = "无法查找 HomePod。请在系统设置中允许 NAKU 访问本地网络。"
    finishDiscovery()
  }

  private static func ipv4(_ data: Data) -> String? {
    guard data.count >= MemoryLayout<sockaddr_in>.size else { return nil }
    return data.withUnsafeBytes { raw -> String? in
      guard let base = raw.baseAddress else { return nil }
      let sa = base.assumingMemoryBound(to: sockaddr.self)
      guard sa.pointee.sa_family == sa_family_t(AF_INET) else { return nil }
      var address = base.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
      var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
      guard inet_ntop(AF_INET, &address, &buffer, socklen_t(buffer.count)) != nil else { return nil }
      return String(cString: buffer)
    }
  }

  func restoreSavedRoute() {
    guard !enabled, let route = savedRoute, route["id"] is String,
          let latency = route["latencyMs"] as? Int,
          NakuVirtualAudioDriver.installed, NakuVirtualAudioDriver.authorized else { return }
    latencyMs = latency
    recovery.request()
    scheduleReconnect()
  }

  // Each retry resolves the saved identity again: an address from the previous
  // Wi-Fi lease must never be reused after a network interruption.
  private func scheduleReconnect() {
    guard !enabled, reconnectTimer == nil,
          let id = selected?.id ?? savedRoute?["id"] as? String,
          let delay = recovery.nextDelay() else { return }
    let token = generation
    status = "reconnecting"
    errorMessage = nil
    NakuAudioLog.write("NAKUHomePod reconnect scheduled in %.0f seconds", delay)
    reconnectTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
      guard let self else { return }
      self.reconnectTimer = nil
      guard self.generation == token, self.recovery.wanted, !self.recovery.sleeping, !self.enabled else { return }
      guard self.pendingStops == 0 else { self.scheduleReconnect(); return }
      if let output = self.recoveryOutput,
         NakuVirtualAudioDriver.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice) != output {
        self.cancelReconnect(); self.status = "off"
        NakuAudioLog.write("NAKUHomePod reconnect cancelled: output changed")
        return
      }
      guard NakuVirtualAudioDriver.ready else { self.scheduleReconnect(); return }
      guard NakuVirtualAudioDriver.installed, NakuVirtualAudioDriver.authorized else {
        self.cancelReconnect()
        self.status = "error"; self.errorMessage = "虚拟声卡尚未授权。"
        return
      }
      self.discover { [weak self] _ in
        guard let self, self.generation == token, self.recovery.wanted,
              !self.recovery.sleeping, !self.enabled else { return }
        guard self.speakers[id] != nil else { self.scheduleReconnect(); return }
        self.enable(id: id, requestedLatency: self.latencyMs) { [weak self] error in
          guard let self, error != nil, self.recovery.wanted, !self.enabled else { return }
          self.scheduleReconnect()
        }
      }
    }
  }

  private func cancelReconnect() {
    reconnectTimer?.invalidate(); reconnectTimer = nil
    recovery.cancel()
    recoveryOutput = nil
  }

  func enable(id: String, requestedLatency: Int, completion: @escaping (Error?) -> Void) {
    guard pendingStops == 0 else { completion(NakuVirtualAudioError.unavailable("正在关闭上一次音频连接，请稍后重新开启。")); return }
    guard NakuVirtualAudioDriver.installed else { completion(NakuVirtualAudioError.driverRequired); return }
    guard NakuVirtualAudioDriver.authorized else { completion(NakuVirtualAudioError.authorizationRequired); return }
    guard NakuVirtualAudioDriver.ready else { completion(NakuVirtualAudioError.unavailable("NAKU 虚拟声卡正在启动，请稍后重新开启。")); return }
    guard let speaker = speakers[id] else {
      completion(NakuAirPlayError.invalid("请先刷新并选择当前网络中的 HomePod。")); return
    }
    guard [120, 200, 300].contains(requestedLatency) else {
      completion(NakuAirPlayError.invalid("发送缓冲目标无效。")); return
    }
    reconnectTimer?.invalidate(); reconnectTimer = nil
    recovery.request()
    recoveryOutput = nil
    stopSession()
    generation &+= 1
    let token = generation
    captureGuard.begin(token)
    monitorNetwork(address: speaker.address, port: speaker.port, token: token)
    lastDiagnostics = [:]; interruptionReason = nil
    selected = speaker; latencyMs = requestedLatency
    enabled = true; status = "connecting"; errorMessage = nil
    // A user-enabled forwarding session must remain scheduled when its window
    // is covered or hidden. Allow ordinary system sleep; release on every stop.
    forwardingActivity = ProcessInfo.processInfo.beginActivity(
      options: .userInitiatedAllowingIdleSystemSleep,
      reason: "NAKU HomePod system audio")
    onEnabledChange?(true)
    counterLock.lock()
    capturedBytes = 0; nonzeroSamples = 0; peakSample = 0
    counterLock.unlock()
    let newSender = NakuAirPlaySender(address: speaker.address, port: UInt16(speaker.port), latencyMs: requestedLatency, systemCapture: true)
    let fallbackVolume = receiverVolume / 100
    newSender.onDiagnostic = { phase in NakuAudioLog.write("NAKUHomePod connection: %@", phase) }
    sessionQueue.async { [weak self] in
      do {
        try newSender.connect()
        let initialVolume = newSender.initialReceiverVolume ?? fallbackVolume
        if newSender.initialReceiverVolume == nil { try newSender.setReceiverVolume(initialVolume) }
        let wanted = DispatchQueue.main.sync {
          self.map { $0.generation == token && $0.enabled } ?? false
        }
        guard wanted else { throw NakuAirPlayError.invalid("连接已取消。") }
        let recordPCM: (Data) -> Void = { [weak self] pcm in
          guard !pcm.isEmpty else { return }
          // Statistics are computed on the conversion queue, never in the HAL callback.
          var nonzero: UInt64 = 0
          var peak = 0
          pcm.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for offset in stride(from: 0, to: raw.count - 1, by: 2) {
              let sample = Int(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: Int16.self)))
              if sample != 0 { nonzero &+= 1 }
              peak = max(peak, abs(sample))
            }
          }
          if let self {
            self.counterLock.lock()
            self.capturedBytes &+= UInt64(pcm.count)
            self.nonzeroSamples &+= nonzero
            self.peakSample = max(self.peakSample, peak)
            self.counterLock.unlock()
          }
        }
        let tap = NakuVirtualAudioCapture { [weak newSender] pcm in
          newSender?.writePCM(pcm)
          recordPCM(pcm)
        }
        tap.onInputEnded = { [weak newSender] tail in
          newSender?.finishPCM(tail)
          recordPCM(tail)
        }
        tap.onError = { [weak self] error in
          DispatchQueue.main.async {
            guard let self, self.generation == token else { return }
            self.fail(error.localizedDescription)
          }
        }
        // Driver IPC and output-device changes stay off the UI thread.
        try self?.startCapture(tap, token: token)
        let accepted = DispatchQueue.main.sync { () -> Bool in
          guard let self, self.generation == token, self.enabled else { return false }
          self.sender = newSender
          self.capture = tap
          self.receiverVolume = initialVolume * 100
          self.status = "streaming"
          self.recovery.connected()
          UserDefaults.standard.set(["id": speaker.id, "name": speaker.name,
                                     "latencyMs": requestedLatency], forKey: Self.savedRouteKey)
          NakuAudioLog.write("NAKUHomePod system capture started; target=%d ms", self.latencyMs)
          self.monitorSession(token: token)
          completion(nil)
          return true
        }
        if !accepted {
          tap.stop()
          throw NakuAirPlayError.invalid("连接已取消。")
        }
      } catch {
        newSender.close()
        DispatchQueue.main.async {
          guard let self, self.generation == token else {
            completion(NakuAirPlayError.invalid("连接已取消。")); return
          }
          self.fail(error.localizedDescription, reconnect: true)
          completion(error)
        }
      }
    }
  }

  private func monitorSession(token: UInt64) {
    healthTicks = 0
    healthTimer?.invalidate()
    healthTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      guard let self, self.generation == token else { return }
      self.healthTicks += 1
      if self.healthTicks <= 3 || self.healthTicks % 10 == 0 {
        self.counterLock.lock()
        let frames = self.capturedBytes / 4, nonzero = self.nonzeroSamples
        let peak = self.peakSample
        self.counterLock.unlock()
        NakuAudioLog.write("NAKUHomePod audio: frames=%llu captureDrops=%llu nonzero=%llu peak=%d packets=%llu queue=%d underruns=%llu dropped=%llu drift=%.1fppm late=%llu resets=%llu retransmits=%llu idleLate=%llu",
              frames, self.capture?.droppedFrames ?? 0, nonzero, peak, self.sender?.packetsSent ?? 0,
              self.sender?.bufferedFrames ?? 0, self.sender?.underruns ?? 0,
              self.sender?.droppedFrames ?? 0, self.sender?.driftPPM ?? 0,
              self.sender?.lateSends ?? 0, self.sender?.clockResets ?? 0,
              self.sender?.retransmitRequests ?? 0, self.sender?.idleLateSends ?? 0)
      }
      if let sender = self.sender, !sender.isConnected || sender.lastError != nil {
        self.fail(sender.lastError ?? "HomePod 连接已断开，已恢复本机声音。", reconnect: true)
      }
    }
    var property = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
      guard let self, self.generation == token, self.enabled,
            NakuVirtualAudioDriver.deviceUID(NakuVirtualAudioDriver.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)) != NakuVirtualAudioDriver.uid else { return }
      self.fail("系统音频输出已更改，已停止 HomePod 转发。需要时可重新开启。")
    }
    if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &property, .main, listener) == noErr {
      outputListener = listener
    }
  }

  func disable(forget: Bool = true) {
    cancelReconnect()
    if forget { UserDefaults.standard.removeObject(forKey: Self.savedRouteKey) }
    generation &+= 1
    stopSession()
    status = "off"; errorMessage = nil; interruptionReason = nil
  }

  func setReceiverVolume(_ percent: Double, completion: @escaping (Error?) -> Void) {
    guard percent.isFinite, (0...100).contains(percent) else {
      completion(NakuVirtualAudioError.unavailable("HomePod 音量必须在 0 到 100 之间。")); return
    }
    guard enabled, status == "streaming", let current = sender else {
      completion(NakuVirtualAudioError.unavailable("请先连接 HomePod，再调整音量。")); return
    }
    let token = generation
    sessionQueue.async { [weak self] in
      do {
        let wanted = DispatchQueue.main.sync { self.map { $0.enabled && $0.generation == token } ?? false }
        guard wanted else { throw NakuVirtualAudioError.unavailable("音量调整已取消。") }
        try current.setReceiverVolume(percent / 100)
        DispatchQueue.main.async {
          guard let self, self.generation == token else {
            completion(NakuVirtualAudioError.unavailable("音量调整已取消。")); return
          }
          self.receiverVolume = percent
          UserDefaults.standard.set(percent, forKey: "naku.homepod.receiverVolume")
          NakuAudioLog.write("NAKUHomePod receiver volume: %.0f%%", percent)
          completion(nil)
        }
      } catch { DispatchQueue.main.async { completion(error) } }
    }
  }

  func testDriver(completion: @escaping ([String: Any]?, Error?) -> Void) {
    guard !enabled, capture == nil, pendingStops == 0 else {
      completion(nil, NakuVirtualAudioError.unavailable("请先关闭 HomePod 输出，再检查声卡。")); return
    }
    guard NakuVirtualAudioDriver.installed else { completion(nil, NakuVirtualAudioError.driverRequired); return }
    guard NakuVirtualAudioDriver.authorized else { completion(nil, NakuVirtualAudioError.authorizationRequired); return }
    guard NakuVirtualAudioDriver.ready else { completion(nil, NakuVirtualAudioError.unavailable("NAKU 虚拟声卡尚未就绪，请稍后检查。")); return }
    cancelReconnect()
    generation &+= 1
    let token = generation
    captureGuard.begin(token)
    interruptionReason = nil
    let original = NakuVirtualAudioDriver.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
    let originalSystem = NakuVirtualAudioDriver.defaultDevice(kAudioHardwarePropertyDefaultSystemOutputDevice)
    let lock = NSLock()
    var frames: UInt64 = 0, nonzero: UInt64 = 0
    var streamError: Error?
    let tap = NakuVirtualAudioCapture { data in
      var count: UInt64 = 0
      data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
        for offset in stride(from: 0, to: raw.count - 1, by: 2) {
          if raw.loadUnaligned(fromByteOffset: offset, as: Int16.self) != 0 { count += 1 }
        }
      }
      lock.lock(); frames += UInt64(data.count / 4); nonzero += count; lock.unlock()
    }
    tap.onError = { error in lock.lock(); streamError = error; lock.unlock() }
    capture = tap; onEnabledChange?(true)
    sessionQueue.async { [weak self] in
      var result: [String: Any]?, failure: Error?
      do {
        try self?.startCapture(tap, token: token)
        let wanted = DispatchQueue.main.sync { self.map { $0.generation == token } ?? false }
        guard wanted else { throw NakuVirtualAudioError.unavailable("声卡检查已取消。") }
        let player = try AVAudioPlayer(data: Self.testSignal())
        guard player.play() else { throw NakuVirtualAudioError.unavailable("无法播放声卡测试信号。") }
        Thread.sleep(forTimeInterval: 0.85)
        player.stop(); tap.stop()
        lock.lock(); let values = (frames, nonzero, streamError); lock.unlock()
        if let error = values.2 { throw error }
        guard values.0 > 0, values.1 > 0 else { throw NakuVirtualAudioError.unavailable("声卡未收到有效声音，请重新安装驱动后再检查。") }
        let restored = NakuVirtualAudioDriver.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice) == original &&
          NakuVirtualAudioDriver.defaultDevice(kAudioHardwarePropertyDefaultSystemOutputDevice) == originalSystem
        guard restored else { throw NakuVirtualAudioError.unavailable("声卡已收到声音，请确认系统声音输出已恢复为原设备。") }
        NakuAudioLog.write("NAKUHomePod driver test PASS: frames=%llu nonzero=%llu restored=1", values.0, values.1)
        result = ["success": true, "frames": NSNumber(value: values.0), "nonzeroSamples": NSNumber(value: values.1), "restored": true]
      } catch { tap.stop(); failure = error; NakuAudioLog.write("NAKUHomePod driver test failed: %@", error.localizedDescription) }
      DispatchQueue.main.async {
        guard let self else { return }
        if self.generation == token { self.capture = nil; self.onEnabledChange?(false) }
        completion(result, failure)
      }
    }
  }

  private static func testSignal() -> Data {
    let frames = 24000, byteCount = frames * 4
    var data = Data("RIFF".utf8)
    func append<T: FixedWidthInteger>(_ value: T) {
      var little = value.littleEndian
      withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }
    append(UInt32(36 + byteCount)); data.append(Data("WAVEfmt ".utf8))
    append(UInt32(16)); append(UInt16(1)); append(UInt16(2)); append(UInt32(48000))
    append(UInt32(192000)); append(UInt16(4)); append(UInt16(16))
    data.append(Data("data".utf8)); append(UInt32(byteCount))
    for frame in 0..<frames {
      let envelope = min(1, Double(frame) / 480, Double(frames - frame) / 480)
      let value = Int16(700 * envelope * sin(Double(frame) * 2 * .pi * 523.25 / 48000))
      append(value); append(value)
    }
    return data
  }

  private func fail(_ message: String, reconnect: Bool = false) {
    if !reconnect { cancelReconnect() }
    NakuAudioLog.write("NAKUHomePod stopped: %@", message)
    generation &+= 1
    stopSession()
    status = "error"; errorMessage = message; interruptionReason = nil
    if reconnect { scheduleReconnect() }
  }

  private func stopSession(restoreImmediately: Bool = false) {
    networkMonitor?.cancel(); networkMonitor = nil
    networkLossTimer?.invalidate(); networkLossTimer = nil
    // Never wait on capture startup's two bounded XPC requests on the UI thread.
    captureGuard.invalidate()
    if restoreImmediately { NakuVirtualAudioDriver.recoverInterruptedRoute() }
    if let sender { lastDiagnostics = diagnostics(sender) }
    healthTimer?.invalidate(); healthTimer = nil
    if let activity = forwardingActivity {
      ProcessInfo.processInfo.endActivity(activity)
      forwardingActivity = nil
    }
    if let listener = outputListener {
      var property = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
      AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &property, .main, listener)
      outputListener = nil
    }
    let previousCapture = capture; capture = nil
    let previous = sender; sender = nil
    enabled = false
    pendingStops += 1
    sessionQueue.async { [self] in
      // Queued after any start already in flight and before any later start.
      pendingCapture?.stop(); pendingCapture = nil
      previousCapture?.stop()
      NakuAudioLog.write("NAKUHomePod capture released")
      DispatchQueue.main.async { [self] in
        pendingStops -= 1
        if pendingStops == 0 && !enabled {
          if recovery.wanted {
            recoveryOutput = NakuVirtualAudioDriver.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
          }
          onEnabledChange?(false)
        }
      }
      previous?.close()
    }
  }

  func shutdown() {
    cancelReconnect()
    generation &+= 1
    stopSession(restoreImmediately: true)
    status = "off"; errorMessage = nil; interruptionReason = nil
    browser.stop(); services.values.forEach { $0.stop() }
    discoveryTimer?.invalidate(); discoveryTimer = nil
  }

#if canImport(FlutterMacOS)
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "naku/homepod-audio", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let controls = Self.shared
      switch call.method {
      case "state": result(controls.state)
      case "discover": controls.discover { result($0) }
      case "installDriver":
        NakuVirtualAudioDriver.openInstaller { error in
          if let error { result(FlutterError(code: "driver_install", message: error.localizedDescription, details: nil)) }
          else { result(controls.state) }
        }
      case "testDriver":
        controls.testDriver { value, error in
          if let error { result(FlutterError(code: "driver_test", message: error.localizedDescription, details: nil)) }
          else { result(value) }
        }
      case "setVolume":
        guard let args = call.arguments as? [String: Any], let value = args["volume"] as? NSNumber else {
          result(FlutterError(code: "invalid", message: "请指定 HomePod 音量。", details: nil)); return
        }
        controls.setReceiverVolume(value.doubleValue) { error in
          if let error { result(FlutterError(code: "homepod_volume", message: error.localizedDescription, details: nil)) }
          else { result(controls.state) }
        }
      case "enable":
        guard let args = call.arguments as? [String: Any], let id = args["id"] as? String else {
          result(FlutterError(code: "invalid", message: "请选择 HomePod。", details: nil)); return
        }
        let latency = (args["latencyMs"] as? NSNumber)?.intValue ?? 120
        controls.enable(id: id, requestedLatency: latency) { error in
          if let error {
            let code: String
            switch error {
            case NakuVirtualAudioError.driverRequired: code = "driver_required"
            case NakuVirtualAudioError.authorizationRequired: code = "driver_update_required"
            default: code = "homepod_audio"
            }
            result(FlutterError(code: code, message: error.localizedDescription, details: nil))
          } else { result(controls.state) }
        }
      case "disable":
        let forget = (call.arguments as? [String: Any])?["forget"] as? Bool ?? true
        controls.disable(forget: forget); result(controls.state)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }
#endif
}
