import AppKit
import Combine
import CryptoKit

/// Pulls new versions from GitHub releases: checks on launch and once a day,
/// and when asked, downloads the new build, swaps it in place and relaunches.
@MainActor
final class Updater: ObservableObject {
    /// One updater however many bags are out.
    static let shared = Updater()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String)
        case installing
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    private static let repo = "isabellereks/birkin-widget"
    /// Releases are signed offline with the matching private key
    /// (scripts/sign.swift); anything else is refused.
    nonisolated private static let publicKey = try! Curve25519.Signing.PublicKey(
        rawRepresentation: Data(base64Encoded: "2FQtiLo77K0sPxoQUq2Vnx6yAuGEgoKSzIMveycnGgQ=")!)
    private var downloadURL: URL?
    private var signatureURL: URL?
    private var latestVersion = ""
    private var timer: Timer?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.check() }
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    func check() {
        if case .installing = state { return }
        state = .checking
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Birkin", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, _, error in
            let release = data.flatMap { try? JSONDecoder().decode(Release.self, from: $0) }
            DispatchQueue.main.async {
                guard let release else {
                    self.state = .failed(error?.localizedDescription ?? "Couldn’t reach GitHub")
                    return
                }
                let latest = release.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "v"))
                guard let asset = release.assets.first(where: { $0.name.hasSuffix(".zip") }),
                      let signature = release.assets.first(where: { $0.name == asset.name + ".sig" }),
                      Self.isNewer(latest, than: self.currentVersion) else {
                    self.state = .upToDate
                    return
                }
                self.downloadURL = asset.url
                self.signatureURL = signature.url
                self.latestVersion = latest
                self.state = .available(version: latest)
            }
        }.resume()
    }

    func install() {
        guard let url = downloadURL, let sigURL = signatureURL else { return }
        state = .installing
        let expected = latestVersion
        Task.detached {
            do {
                let (sigData, _) = try await URLSession.shared.data(from: sigURL)
                let (file, _) = try await URLSession.shared.download(from: url)
                let newApp = try Self.verifyAndUnpack(zipAt: file, signature: sigData, version: expected)
                await MainActor.run { self.swapAndRelaunch(with: newApp) }
            } catch {
                await MainActor.run { self.state = .failed(error.localizedDescription) }
            }
        }
    }

    /// Checks the download was signed by us before anything in it is opened,
    /// then unpacks it and checks it really is the expected Birkin.
    nonisolated private static func verifyAndUnpack(zipAt file: URL, signature: Data, version: String) throws -> URL {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("birkin-update-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let zip = work.appendingPathComponent("Birkin.zip")
        try fm.moveItem(at: file, to: zip)
        guard let sig = Data(base64Encoded: String(decoding: signature, as: UTF8.self)
                                .trimmingCharacters(in: .whitespacesAndNewlines)),
              publicKey.isValidSignature(sig, for: try Data(contentsOf: zip)) else {
            throw UpdateError.badSignature
        }
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        let newApp = work.appendingPathComponent("Birkin.app")
        let values = try? newApp.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard values?.isDirectory == true, values?.isSymbolicLink == false,
              let bundle = Bundle(url: newApp),
              bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version else {
            throw UpdateError.badArchive
        }
        // Only a verified build gets past Gatekeeper's quarantine.
        try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])
        return newApp
    }

    /// Replaces the running app with the new one, then relaunches it.
    private func swapAndRelaunch(with newApp: URL) {
        let current = Bundle.main.bundleURL
        let fm = FileManager.default
        let old = fm.temporaryDirectory.appendingPathComponent("Birkin-old-\(UUID().uuidString).app")
        do {
            try fm.moveItem(at: current, to: old)
            do {
                try fm.moveItem(at: newApp, to: current)
            } catch {
                try? fm.moveItem(at: old, to: current)  // put the old one back
                throw error
            }
        } catch {
            state = .failed("Couldn’t replace the app: \(error.localizedDescription)")
            return
        }
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The old copy is deleted once the new one is up.
        relaunch.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"; /bin/rm -rf \"$1\"", current.path, old.path]
        try? relaunch.run()
        NSApp.terminate(nil)
    }

    // MARK: - Helpers

    private struct Release: Decodable {
        let tagName: String
        let assets: [Asset]
        enum CodingKeys: String, CodingKey { case tagName = "tag_name", assets }
    }

    private struct Asset: Decodable {
        let name: String
        let url: URL
        enum CodingKeys: String, CodingKey { case name, url = "browser_download_url" }
    }

    private enum UpdateError: LocalizedError {
        case badArchive, badSignature
        var errorDescription: String? {
            switch self {
            case .badArchive: "The download didn’t contain the expected Birkin.app"
            case .badSignature: "The download isn’t signed by Birkin, so it wasn’t installed"
            }
        }
    }

    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    nonisolated private static func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            throw NSError(domain: "Birkin", code: Int(p.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "\(tool) failed"])
        }
    }
}
