import Cocoa
import FlutterMacOS
import Sparkle

/// One updater owns scheduling and UI. The Flutter switch is the user's preference.
@MainActor
final class CloudUpdater: NSObject, SPUUpdaterDelegate {
    static let shared = CloudUpdater()
    private var channel: FlutterMethodChannel?
    private var controller: SPUStandardUpdaterController?
    private var waitingForFlutter = false
    private var installing = false
    private var target: [String: String]?
    private(set) var handlesTermination = false

    func bind(to messenger: FlutterBinaryMessenger) {
        let bridge = FlutterMethodChannel(name: "cloud/macos_updates", binaryMessenger: messenger)
        channel = bridge
        bridge.setMethodCallHandler { [weak self] call, reply in
            guard let self = self else { reply(FlutterMethodNotImplemented); return }
            switch call.method {
            case "configure":
                guard let enabled = call.arguments as? Bool else {
                    reply(FlutterError(code: "invalid", message: nil, details: nil))
                    return
                }
                self.handlesTermination = true
                self.configure(enabled)
                reply(self.controller != nil)
            case "quit":
                reply(self.handlesTermination)
                if self.handlesTermination && !self.waitingForFlutter {
                    DispatchQueue.main.async { NSApp.terminate(nil) }
                }
            case "check":
                self.check()
                reply(nil)
            default:
                reply(FlutterMethodNotImplemented)
            }
        }
    }

    // The Flutter executable may be universal even when the bundled Go core is not.
    // Verify the actual thin Mach-O header rather than the running CPU (Rosetta).
    private static func coreArchitecture() -> String? {
        guard let exe = Bundle.main.executableURL,
              let file = try? FileHandle(forReadingFrom: exe.deletingLastPathComponent()
                  .appendingPathComponent("FlClashCore")) else { return nil }
        defer { try? file.close() }
        let bytes = Array(file.readData(ofLength: 8))
        guard bytes.count == 8, Array(bytes.prefix(4)) == [0xcf, 0xfa, 0xed, 0xfe] else { return nil }
        switch Array(bytes.suffix(4)) {
        case [0x0c, 0, 0, 1]: return "arm64"
        case [0x07, 0, 0, 1]: return "amd64"
        default: return nil
        }
    }

    private static var validFeed: String? {
        let info = Bundle.main.infoDictionary
        guard let arch = coreArchitecture(),
              let key = info?["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32,
              let value = info?["SUFeedURL"] as? String,
              let url = URL(string: value), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.hasSuffix("/\(arch)/appcast.xml") else { return nil }
        return value
    }

    func feedURLString(for updater: SPUUpdater) -> String? { Self.validFeed }

    private func configure(_ enabled: Bool) {
        if controller == nil {
            guard Self.validFeed != nil else { return }
            let instance = SPUStandardUpdaterController(
                startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
            do {
                try instance.updater.start()
                controller = instance
            } catch {
                NSLog("Cloud update configuration rejected by Sparkle")
                return
            }
        }
        guard let updater = controller?.updater else { return }
        if updater.automaticallyChecksForUpdates != enabled {
            updater.automaticallyChecksForUpdates = enabled
        }
    }

    private func check() {
        guard let updater = controller?.updater else {
            notify("此版本未启用在线更新", "请使用带有更新签名和匹配架构的 Cloud. 安装包。")
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        if updater.canCheckForUpdates { updater.checkForUpdates() }
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        target = ["version": item.displayVersionString, "build": item.versionString]
        installing = true
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        installing = true
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        if !waitingForFlutter { installing = false; target = nil }
    }

    // Sparkle uses NSApplication.terminate. Never use the regular 300 ms exit
    // fallback for a replacement; reply only after Flutter has safely stopped.
    func prepareTermination(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard !waitingForFlutter else { return .terminateLater }
        guard let bridge = channel else { return .terminateCancel }
        waitingForFlutter = true
        let replacing = installing
        DispatchQueue.main.async {
            bridge.invokeMethod(replacing ? "prepareInstall" : "prepareQuit", arguments: replacing ? self.target : nil) { [weak self] response in
                guard let self = self, self.waitingForFlutter else { return }
                self.waitingForFlutter = false
                let status = response as? String
                if status == "ready" {
                    app.reply(toApplicationShouldTerminate: true)
                } else {
                    self.installing = false
                    app.reply(toApplicationShouldTerminate: false)
                    self.notify(replacing ? "暂缓安装更新" : "暂时无法退出", status == "connected"
                        ? "请先断开代理，等待系统网络设置恢复后再安装。"
                        : status == "review" ? "无法保存升级前的线路信息，请核对订阅及独享出口后重试。"
                        : "未能确认网络设置和代理内核已安全关闭，请稍后重试。")
                }
            }
        }
        return .terminateLater
    }

    private func notify(_ title: String, _ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}
