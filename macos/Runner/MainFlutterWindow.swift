import Cocoa
import FlutterMacOS
import window_manager
import LaunchAtLogin
import Security

/// Keeps the remembered password in the login keychain. Flutter only stores a marker.
/// Updates are signed ad hoc, so an older build's item may refuse to open. That must
/// never raise a system password prompt: the user simply types the password again.
enum CloudSecrets {
    private static let service = "跃连 VPN"
    private static let tag = "keychain1:"

    private static func item(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    private static func silently<T>(_ work: () -> T) -> T {
        var allowed: DarwinBoolean = true
        SecKeychainGetUserInteractionAllowed(&allowed)
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(allowed.boolValue) }
        return work()
    }

    static func forget() {
        silently {
            _ = SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                               kSecMatchLimit: kSecMatchLimitAll] as [CFString: Any] as CFDictionary)
        }
    }

    static func seal(_ value: String) -> String? {
        forget()
        let account = UUID().uuidString
        var query = item(account)
        query[kSecValueData] = Data(value.utf8)
        let status = silently { SecItemAdd(query as CFDictionary, nil) }
        return status == errSecSuccess ? tag + account : nil
    }

    static func open(_ sealed: String) -> String? {
        guard sealed.hasPrefix(tag) else { return nil }
        var query = item(String(sealed.dropFirst(tag.count)))
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = silently { SecItemCopyMatching(query as CFDictionary, &found) }
        guard status == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

class MainFlutterWindow: NSWindow {
    override func awakeFromNib() {
        let flutterViewController = FlutterViewController()
        let windowFrame = self.frame
        self.contentViewController = flutterViewController
        self.setFrame(windowFrame, display: true)
        
        FlutterMethodChannel(
            name: "launch_at_startup", binaryMessenger: flutterViewController.engine.binaryMessenger
        )
        .setMethodCallHandler { (_ call: FlutterMethodCall, result: @escaping FlutterResult) in
            switch call.method {
            case "launchAtStartupIsEnabled":
                result(LaunchAtLogin.isEnabled)
            case "launchAtStartupSetEnabled":
                if let arguments = call.arguments as? [String: Any] {
                    LaunchAtLogin.isEnabled = arguments["setEnabledValue"] as! Bool
                }
                result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        }
        
        FlutterMethodChannel(
            name: "cloud/secrets", binaryMessenger: flutterViewController.engine.binaryMessenger
        )
        .setMethodCallHandler { call, result in
            switch call.method {
            case "sealSecret":
                guard let value = call.arguments as? String, let sealed = CloudSecrets.seal(value) else {
                    result(FlutterError(code: "secret", message: nil, details: nil))
                    return
                }
                result(sealed)
            case "openSecret":
                result((call.arguments as? String).flatMap(CloudSecrets.open))
            case "forgetSecret":
                CloudSecrets.forget()
                result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        }

        RegisterGeneratedPlugins(registry: flutterViewController)
        CloudUpdater.shared.bind(to: flutterViewController.engine.binaryMessenger)
        super.awakeFromNib()
    }
    override public func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        super.order(place, relativeTo: otherWin)
        hiddenWindowAtLaunch()
    }
}
