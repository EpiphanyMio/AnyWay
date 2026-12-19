import Foundation
import CoreLocation
import UIKit

enum DeviceError: LocalizedError {
    case unsupported
    case unpaired
    case developerService(String)
    case download

    var errorDescription: String? {
        switch self {
        case .unsupported: L("本机定位模拟需要 iOS 27 或更新版本的实体 iPhone。")
        case .unpaired: L("请先完成本机配对。")
        case .developerService(let message): message
        case .download: L("开发者组件下载失败，请检查网络后重试。")
        }
    }
}

enum PairingRecord {
    static var url: URL {
        URL.applicationSupportDirectory.appending(path: "Pairing/This-iPhone.plist")
    }

    static var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    static func save(_ data: Data) throws {
        var directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

#if !targetEnvironment(simulator)
import IDevice

func checkDevice(_ error: UnsafeMutablePointer<IdeviceFfiError>?, _ operation: String) throws {
    guard let error else { return }
    defer { idevice_error_free(error) }
    // Keep raw transport details out of the UI; they may contain device identifiers.
    throw DeviceError.developerService("\(operation)（\(error.pointee.code)）。")
}

func requireHandle(_ pointer: OpaquePointer?, _ operation: String) throws -> OpaquePointer {
    guard let pointer else { throw DeviceError.developerService(L("{0}：服务未返回连接。", "\(operation)")) }
    return pointer
}
#endif

@MainActor
final class DeviceActivity {
    private var task = UIBackgroundTaskIdentifier.invalid
    private let manager = CLLocationManager()
    private var keepsScreenOn = false

    var hasLocationAuthorization: Bool {
        manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways
    }

    func begin(_ name: String, expires: @escaping @MainActor () -> Void) {
        end()
        task = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            Task { @MainActor in
                expires()
                self?.endBackgroundTask()
            }
        }
    }

    func enableBackgroundLocation(keepScreenOn: Bool = false) {
        if keepScreenOn {
            keepsScreenOn = true
            UIApplication.shared.isIdleTimerDisabled = true
        }
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
    }

    func releaseScreen() {
        if keepsScreenOn {
            UIApplication.shared.isIdleTimerDisabled = false
            keepsScreenOn = false
        }
        endBackgroundTask()
    }

    func end() {
        manager.stopUpdatingLocation()
        releaseScreen()
    }

    private func endBackgroundTask() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
