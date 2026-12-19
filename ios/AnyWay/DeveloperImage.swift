#if !targetEnvironment(simulator)
import CryptoKit
import Foundation
import IDevice

enum DeveloperImage {
    private static let revision = "dcec53989fa57695c2b3d3e11c2585f4735b2fef"
    private static let source = URL(string: "https://raw.githubusercontent.com/doronz88/DeveloperDiskImage/")!
        .appending(path: revision)
        .appending(path: "PersonalizedImages/Xcode_iOS_DDI_Cryptex")
    private static let files = [
        "BuildManifest.plist": "537391eb2f37e604fc693f422c1568af97220067853e663391ba3e8258569d6e",
        "Image.dmg": "500d4139f7963650e6c796d950267ed38909e7d183ad26bba073257529bfe173",
        "Image.dmg.cryptex_info": "0180ee20ce5daa7978fe38f24c742361726789ea6af82c3c1d2afc480734a531",
        "Image.dmg.root_hash": "5f3281961396be5fe008e11641ffc25c7db24c11d3789ff0c4ff0fa6d47b94ca",
        "Image.dmg.trustcache": "2719aa3f1c99245432512116fb8a56d55ec224c706e545772d4c17c1233ac475",
    ]
    private static let directory = URL.cachesDirectory.appending(path: revision, directoryHint: .isDirectory)

    struct DownloadRequired: Error {}

    static func fetch() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, digest) in files.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            let destination = directory.appending(path: name)
            if valid(destination, digest: digest) { continue }
            let (temporary, response) = try await URLSession.shared.download(from: source.appending(path: name))
            guard (response as? HTTPURLResponse)?.statusCode == 200, valid(temporary, digest: digest) else {
                throw DeviceError.download
            }
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: destination)
            }
        }
    }

    static func install(using connection: OpaquePointer, services: OpaquePointer) throws {
        var installed: UnsafeMutablePointer<InstalledCryptexC>?
        try checkDevice(cryptexd_installed_ddi(connection, services, &installed), L("检查开发者组件失败"))
        if let installed {
            cryptexd_free_installed_cryptex(installed)
            return
        }

        guard files.allSatisfy({ valid(directory.appending(path: $0.key), digest: $0.value) }) else {
            throw DownloadRequired()
        }
        var assets: OpaquePointer?
        try checkDevice(cryptex1_assets_load(directory.path, &assets), L("读取开发者组件失败"))
        let image = try requireHandle(assets, L("读取开发者组件失败"))
        defer { cryptex1_assets_free(image) }
        try checkDevice(cryptexd_install_ddi(connection, services, image, nil), L("安装 Apple 开发者组件失败"))
    }

    private static func valid(_ url: URL, digest: String) -> Bool {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == digest
    }
}
#endif
