// One-time bridge for the signed-feed-less Mini 1.1.12 distribution.
// The patch, the delta utility, and both identities travel in one signed app.
import AppKit
import CryptoKit

private let serverID = "com.nakutop.naku.mini-server"
private let fm = FileManager.default
private enum Failure: Error { case wrongBase, damaged, busy, permissions }

private func run(_ exe: URL, _ arguments: [String]) throws -> String {
    let process = Process(), output = Pipe()
    process.executableURL = exe
    process.arguments = arguments
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw Failure.damaged }
    return String(decoding: data, as: UTF8.self)
}

private func check(_ app: URL, build: String, identity: String) throws {
    let info = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
    guard let p = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String:Any],
          p["CFBundleIdentifier"] as? String == serverID,
          p["CFBundleVersion"] as? String == build else { throw Failure.wrongBase }
    let verifier = URL(fileURLWithPath: "/usr/bin/codesign")
    _ = try run(verifier, ["--verify", "--deep", "--strict", app.path])
    let report = try run(verifier, ["-dv", "--verbose=4", app.path])
    guard report.components(separatedBy:"\n").contains("CandidateCDHashFull sha256=" + identity)
    else { throw Failure.damaged }
}

private func upgrade(_ app: URL) throws {
    let resources = Bundle.main.resourceURL!
    let delta = resources.appendingPathComponent("mini.delta")
    let exe = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/BinaryDelta")
    guard try app.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
          fm.isWritableFile(atPath: app.deletingLastPathComponent().path) else { throw Failure.permissions }
    try check(app, build: "23", identity: previousIdentity)
    let actual = SHA256.hash(data: try Data(contentsOf: delta)).map { String(format: "%02x", $0) }.joined()
    guard actual == patchSHA else { throw Failure.damaged }
    let folder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                            appropriateFor: app, create: true)
    let result = folder.appendingPathComponent(app.lastPathComponent)
    var cleanup = true
    defer { if cleanup { try? fm.removeItem(at: folder) } }
    _ = try run(exe, ["apply", app.path, result.path, delta.path])
    try check(result, build: "24", identity: releaseIdentity)
    try check(app, build: "23", identity: previousIdentity)
    guard NSRunningApplication.runningApplications(withBundleIdentifier: serverID).isEmpty
    else { throw Failure.busy }
    guard renamex_np(app.path, result.path, UInt32(RENAME_SWAP)) == 0 else { throw Failure.permissions }
    do {
        try check(app, build: "24", identity: releaseIdentity)
    } catch {
        // If rollback itself fails, never discard the last good copy.
        cleanup = renamex_np(app.path, result.path, UInt32(RENAME_SWAP)) == 0
        throw error
    }
}

#if NAKU_FIXTURE
try upgrade(URL(fileURLWithPath: CommandLine.arguments[1]))
#else
private func notify(_ title: String, _ body: String, confirm: String? = nil) -> Bool {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = body
    alert.addButton(withTitle: confirm ?? "好")
    if confirm != nil { alert.addButton(withTitle:"取消") }
    return alert.runModal() == .alertFirstButtonReturn
}

private func display() {
    NSApplication.shared.setActivationPolicy(.regular)
    NSApplication.shared.activate(ignoringOtherApps: true)
    var target = URL(fileURLWithPath: "/Applications/NAKU 影音服务器.app")
    if !fm.fileExists(atPath: target.path) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.message = "选择已安装的 NAKU 影音服务器 1.1.12"
        guard panel.runModal() == .OK, let chosen = panel.url else { return }
        target = chosen
    }
    if !NSRunningApplication.runningApplications(withBundleIdentifier: serverID).isEmpty {
        _ = notify("请先退出影音服务器", "退出服务器后再打开差分升级。")
        return
    }
    guard notify("将影音服务器升级到 5.0.0？", target.path + "\n保留配对、网盘登录和个人设置。", confirm:"升级") else { return }
    do {
        try upgrade(target)
        NSWorkspace.shared.open(target)
    } catch Failure.busy {
        _ = notify("请先退出影音服务器", "退出服务器后再打开差分升级。")
    } catch Failure.permissions {
        _ = notify("无法替换应用", "请将服务器移到可写的应用程序文件夹，或使用 5.0.0 完整包。")
    } catch {
        _ = notify("未能完成差分升级", "请确认服务器为原版 1.1.12，或用 5.0.0 完整包覆盖安装。")
    }
}
display()
#endif
