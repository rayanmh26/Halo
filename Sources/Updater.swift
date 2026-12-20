// Halo — mise à jour automatique depuis les Releases GitHub.
//
// Au démarrage puis toutes les 6 heures, Halo lit la dernière Release du dépôt.
// Si elle est plus récente, le panneau de réglages propose « Mettre à jour » :
// Halo télécharge Halo.dmg, vérifie l'app qu'il contient, la met à la place
// de l'ancienne et redémarre.

import SwiftUI
import AppKit

@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()
    nonisolated static let repo = "rayanmh26/Halo"
    nonisolated static let bundleID = "local.halo.nowplaying"

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String, notes: String)
        case installing(String)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    private var download: URL?

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    func start() {
        check()
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in
            MainActor.assumeIsolated { Updater.shared.check() }
        }
    }

    // MARK: Vérification

    private struct Release: Decodable {
        let tag_name: String
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
        let assets: [Asset]
    }
    private struct Asset: Decodable {
        let name: String
        let browser_download_url: String
    }

    func check(manual: Bool = false) {
        if case .installing = state { return }
        if manual { state = .checking }
        Task {
            var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.timeoutInterval = 20
            req.cachePolicy = .reloadIgnoringLocalCacheData
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let r = try? JSONDecoder().decode(Release.self, from: data) else {
                if manual { state = .failed("Impossible de joindre GitHub.") }
                return
            }
            let version = r.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            guard r.draft != true, r.prerelease != true,
                  Self.isNewer(version, than: Self.currentVersion),
                  let asset = r.assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") }),
                  let url = URL(string: asset.browser_download_url) else {
                if case .available = state {} else { state = manual ? .upToDate : .idle }
                return
            }
            download = url
            if case .available(let v, _) = state, v == version {} else {
                haloLog("Mise à jour disponible : \(version) (installée : \(Self.currentVersion))")
                state = .available(version: version, notes: Self.shortNotes(r.body ?? ""))
            }
        }
    }

    /// « 1.10 » est plus récent que « 1.9 » : on compare nombre par nombre.
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// Les premières lignes des notes de version, sans la mise en forme Markdown.
    private static func shortNotes(_ body: String) -> String {
        let lines = body.components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "") }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return lines.prefix(3).joined(separator: "\n")
    }

    // MARK: Installation

    func install() {
        guard let url = download else { return }
        state = .installing("Téléchargement…")
        Task {
            guard let (tmp, resp) = try? await URLSession.shared.download(from: url),
                  (resp as? HTTPURLResponse)?.statusCode == 200 else {
                state = .failed("Le téléchargement a échoué.")
                return
            }
            let dmg = FileManager.default.temporaryDirectory.appendingPathComponent("Halo-update-\(UUID().uuidString).dmg")
            try? FileManager.default.moveItem(at: tmp, to: dmg)
            installFromDMG(dmg)
        }
    }

    /// Installe l'app contenue dans un .dmg (utilisé par la mise à jour et par `--install-dmg` pour les tests).
    func installFromDMG(_ dmg: URL) {
        state = .installing("Installation…")
        let target = URL(fileURLWithPath: Bundle.main.bundlePath)
        Task.detached {
            let result = Updater.prepare(dmg: dmg)
            try? FileManager.default.removeItem(at: dmg)
            await MainActor.run {
                switch result {
                case .failure(let msg):
                    haloLog("Mise à jour : échec — \(msg)")
                    Updater.shared.state = .failed(msg)
                case .success(let staged):
                    haloLog("Mise à jour : nouvelle version prête, redémarrage")
                    Updater.relaunch(replacing: target, with: staged)
                }
            }
        }
    }

    enum Prepared { case success(URL), failure(String) }

    /// Monte le .dmg, vérifie l'app et la copie dans un dossier temporaire.
    nonisolated static func prepare(dmg: URL) -> Prepared {
        let mount = FileManager.default.temporaryDirectory.appendingPathComponent("halo-mnt-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        guard run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen",
                                        "-mountpoint", mount.path]) == 0 else {
            return .failure("Impossible d'ouvrir le fichier téléchargé.")
        }
        defer {
            _ = run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
            try? FileManager.default.removeItem(at: mount)
        }
        let app = mount.appendingPathComponent("Halo.app")
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == bundleID else {
            return .failure("Le fichier téléchargé ne contient pas Halo.")
        }
        // La signature doit être intacte (fichier complet, non modifié en route).
        guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) == 0 else {
            return .failure("La signature de la nouvelle version est invalide.")
        }
        let staged = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-new-\(UUID().uuidString)").appendingPathComponent("Halo.app")
        try? FileManager.default.createDirectory(at: staged.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard run("/usr/bin/ditto", [app.path, staged.path]) == 0 else {
            return .failure("Impossible de copier la nouvelle version.")
        }
        _ = run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", staged.path])
        return .success(staged)
    }

    /// Un petit script attend que Halo se ferme, remplace l'app puis la relance.
    static func relaunch(replacing target: URL, with staged: URL) {
        guard FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            Updater.shared.state = .failed("Pas le droit d'écrire dans \(target.deletingLastPathComponent().path).")
            return
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done
        /bin/rm -rf "$1.old"
        /bin/mv "$1" "$1.old" && /bin/mv "$2" "$1" && /bin/rm -rf "$1.old" || /bin/mv "$1.old" "$1"
        /bin/rm -rf "$(/usr/bin/dirname "$2")"
        /usr/bin/open "$1"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "halo-update", target.path, staged.path]
        do {
            try p.run()
        } catch {
            Updater.shared.state = .failed("Impossible de lancer l'installation.")
            return
        }
        NSApp.terminate(nil)
    }

    @discardableResult
    nonisolated static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}

// MARK: - Carte « mise à jour » du panneau de réglages

struct UpdateCard: View {
    @ObservedObject var updater = Updater.shared

    var body: some View {
        switch updater.state {
        case .available(let version, let notes):
            GlassCard {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Halo \(version) est disponible").font(.system(size: 15, weight: .semibold))
                        if !notes.isEmpty {
                            Text(notes).font(.system(size: 12)).opacity(0.75).lineLimit(3)
                        }
                    }
                    Spacer(minLength: 0)
                }
                Button {
                    updater.install()
                } label: {
                    Label("Mettre à jour", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(.green)
            }
        case .installing(let step):
            GlassCard {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(step).font(.system(size: 13, weight: .medium))
                    Spacer()
                }
            }
        case .failed(let msg):
            GlassCard {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text(msg).font(.system(size: 12))
                    Spacer()
                    Button("Réessayer") { updater.check(manual: true) }.buttonStyle(.glass)
                }
            }
        default:
            EmptyView()
        }
    }
}

/// Ligne « version » de la section Général, avec la vérification à la demande.
struct VersionRow: View {
    @ObservedObject var updater = Updater.shared

    var body: some View {
        HStack(spacing: 8) {
            Text("Halo \(Updater.currentVersion)").font(.system(size: 12)).opacity(0.6)
            switch updater.state {
            case .checking: ProgressView().controlSize(.mini)
            case .upToDate: Text("· à jour").font(.system(size: 12)).opacity(0.6)
            default: EmptyView()
            }
            Spacer()
            Button("Rechercher") { updater.check(manual: true) }
                .buttonStyle(.glass)
                .disabled(updater.state == .checking)
        }
    }
}
