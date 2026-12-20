// Halo — lecteur Apple Music sur l'écran de verrouillage du Mac, façon iPhone :
// carte en verre sur ton fond d'écran, pochette en grand au clic, paroles synchronisées.

import SwiftUI
import AppKit
import CoreImage
import IOKit.pwr_mgt
import ServiceManagement
import AVFoundation

// MARK: - Journal (~/Library/Logs/Halo.log)

func haloLog(_ msg: String) {
    let line = "\(Date().formatted(date: .omitted, time: .standard)) \(msg)\n"
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Halo.log")
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
    else { try? line.write(to: url, atomically: true, encoding: .utf8) }
}

// MARK: - Modèle

struct TrackInfo: Equatable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var favorited: Bool
}

struct LyricLine: Identifiable, Equatable {
    let id: Int
    let time: Double
    let text: String
    var isGap: Bool { text.isEmpty }
}

enum MusicPermission { case unknown, granted, denied, musicClosed }

// MARK: - Lecture et contrôle d'Apple Music

/// Tous les AppleScript vers Musique passent par une file à part :
/// sur le fil principal, chaque échange figeait l'interface quelques dizaines de millisecondes.
final class MusicBridge: @unchecked Sendable {
    static let shared = MusicBridge()
    let queue = DispatchQueue(label: "halo.music", qos: .userInitiated)
    private var cache: [String: NSAppleScript] = [:]

    /// À appeler uniquement depuis `queue`.
    func run(_ source: String, cached: Bool = true) -> (NSAppleEventDescriptor?, NSDictionary?) {
        let script: NSAppleScript?
        if cached {
            if cache[source] == nil { cache[source] = NSAppleScript(source: source) }
            script = cache[source]
        } else {
            script = NSAppleScript(source: source)
        }
        var err: NSDictionary?
        let d = script?.executeAndReturnError(&err)
        return (d, err)
    }
}

struct Box<T>: @unchecked Sendable { let v: T }

/// Pochette prête à afficher, préparée hors du fil principal.
struct PreparedArt: @unchecked Sendable {
    let image: NSImage
    let blurred: NSImage?
    let palette: [Color]
}

/// Le temps écoulé change 5 fois par seconde : il vit à part pour que seules
/// les barres de lecture se redessinent, pas l'encoche ni l'écran verrouillé entiers.
@MainActor
final class PlaybackClock: ObservableObject {
    static let shared = PlaybackClock()
    @Published var elapsed: Double = 0
}

/// L'app d'où vient la musique.
enum MusicSource: String, Sendable {
    case music, spotify
    var bundleID: String { self == .music ? "com.apple.Music" : "com.spotify.client" }
    var appName: String { self == .music ? "Music" : "Spotify" }
    var label: String { self == .music ? "Musique" : "Spotify" }
    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
}

/// Résultat d'une lecture de l'état de Musique ou de Spotify.
struct PollResult: Sendable {
    var source: MusicSource = .music
    var artworkURL = ""
    var errNumber: Int?
    var errMessage = ""
    var state = "stopped"
    var complete = false
    var id = "", title = "", artist = "", album = ""
    var duration = 0.0, position = 0.0
    var favorited = false
    var at = Date()
}

@MainActor
final class Player: ObservableObject {
    static let shared = Player()
    nonisolated static let defaultPalette: [Color] = [
        Color(red: 0.20, green: 0.10, blue: 0.35), Color(red: 0.35, green: 0.12, blue: 0.40), Color(red: 0.10, green: 0.15, blue: 0.40),
        Color(red: 0.30, green: 0.08, blue: 0.30), Color(red: 0.15, green: 0.10, blue: 0.30), Color(red: 0.25, green: 0.15, blue: 0.45),
        Color(red: 0.10, green: 0.08, blue: 0.25), Color(red: 0.28, green: 0.10, blue: 0.35), Color(red: 0.12, green: 0.12, blue: 0.30),
    ]

    @Published private(set) var track: TrackInfo?
    @Published private(set) var isPlaying = false
    @Published private(set) var artwork: NSImage?
    @Published private(set) var blurredArtwork: NSImage?
    @Published private(set) var palette: [Color] = Player.defaultPalette
    @Published private(set) var lines: [LyricLine] = []
    @Published private(set) var synced = false
    private(set) var elapsed: Double = 0
    @Published private(set) var currentLine: Int = -1
    @Published private(set) var permission: MusicPermission = .unknown
    @Published private(set) var source: MusicSource = .music
    /// Vidéo de la pochette animée de l'album (Apple Music), quand il en a une.
    @Published private(set) var motionURL: URL?
    private var motionCache: [String: URL?] = [:]
    private var artworkURL = ""
    var canFavorite: Bool { source == .music }

    private var basePos = 0.0
    private var baseDate = Date()
    private var tick = 0
    private var ignorePollUntil = Date.distantPast
    private var polling = false

    nonisolated static let pollSource = """
    tell application "Music"
        set pState to (player state as string)
        if pState is "stopped" then return {pState}
        try
            set t to current track
            set trackID to persistent ID of t
            set nm to name of t
            set ar to artist of t
            set al to album of t
            set du to duration of t
        on error
            return {pState}
        end try
        set fav to false
        try
            set fav to favorited of t
        on error
            try
                set fav to loved of t
            end try
        end try
        set pp to 0
        try
            set pp to player position
        end try
        return {pState, trackID, nm, ar, al, du, pp, fav}
    end tell
    """

    nonisolated static let spotifySource = """
    tell application "Spotify"
        set pState to (player state as string)
        if pState is "stopped" then return {pState}
        try
            set t to current track
            set trackID to id of t
            set nm to name of t
            set ar to artist of t
            set al to album of t
            set du to (duration of t) / 1000
        on error
            return {pState}
        end try
        set aw to ""
        try
            set aw to artwork url of t
        end try
        set pp to 0
        try
            set pp to player position
        end try
        return {pState, trackID, nm, ar, al, du, pp, false, aw}
    end tell
    """

    nonisolated static let artworkSource = """
    tell application "Music"
        try
            return raw data of artwork 1 of current track
        end try
        try
            return data of artwork 1 of current track
        end try
        return ""
    end tell
    """

    nonisolated static let localLyricsSource = """
    tell application "Music"
        try
            return lyrics of current track
        end try
        return ""
    end tell
    """

    func start() {
        poll()
        checkPermission(ask: true)
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            MainActor.assumeIsolated { Player.shared.step() }
        }
    }

    /// Demande (une fois) l'autorisation de piloter Musique et mémorise la réponse.
    func checkPermission(ask: Bool) {
        guard musicRunning else { permission = .musicClosed; return }
        Task.detached {
            let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.Music")
            let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)
            await MainActor.run {
                haloLog("Autorisation Musique: \(status)")
                switch status {
                case noErr: Player.shared.permission = .granted
                case OSStatus(procNotFound): Player.shared.permission = .musicClosed
                default: Player.shared.permission = .denied
                }
            }
        }
    }

    private func step() {
        tick += 1
        if tick % 5 == 0 { poll() }
        if tick % 50 == 0, permission != .granted { checkPermission(ask: permission == .musicClosed) }
        updateTime()
    }

    private var musicRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty
    }

    func poll() {
        // On ne parle qu'aux apps ouvertes : un script vers une app absente ferait apparaître
        // une fenêtre « Où se trouve Spotify ? ».
        let sources = [MusicSource.music, .spotify].filter(\.isRunning)
        guard !sources.isEmpty else { setStopped(); return }
        guard Date() >= ignorePollUntil, !polling else { return }
        polling = true
        let current = source
        MusicBridge.shared.queue.async {
            let results = sources.map { Player.read($0) }
            let r = Player.choose(results, current: current)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { Player.shared.apply(r) }
            }
        }
    }

    /// Lit l'état d'une app (à appeler depuis la file de MusicBridge).
    nonisolated static func read(_ src: MusicSource) -> PollResult {
        let at = Date()
        let (d, err) = MusicBridge.shared.run(src == .music ? pollSource : spotifySource)
        var r = PollResult(source: src, at: at)
        if let err {
            r.errNumber = (err[NSAppleScript.errorNumber] as? Int) ?? -1
            r.errMessage = "\(err[NSAppleScript.errorMessage] ?? "")"
        } else if let d {
            r.state = d.atIndex(1)?.stringValue ?? "stopped"
            if d.numberOfItems >= 8 {
                r.complete = true
                r.id = d.atIndex(2)?.stringValue ?? ""
                r.title = d.atIndex(3)?.stringValue ?? ""
                r.artist = d.atIndex(4)?.stringValue ?? ""
                r.album = d.atIndex(5)?.stringValue ?? ""
                r.duration = d.atIndex(6)?.doubleValue ?? 0
                r.position = d.atIndex(7)?.doubleValue ?? 0
                r.favorited = d.atIndex(8)?.booleanValue ?? false
                if d.numberOfItems >= 9 { r.artworkURL = d.atIndex(9)?.stringValue ?? "" }
            }
        }
        return r
    }

    /// Si les deux apps sont ouvertes : celle qui joue gagne ; à égalité, on garde la source actuelle.
    nonisolated static func choose(_ results: [PollResult], current: MusicSource) -> PollResult {
        let ok = results.filter { $0.errNumber == nil && $0.complete && $0.state != "stopped" }
        let playing = ok.filter { $0.state == "playing" }
        if let r = playing.first(where: { $0.source == current }) ?? playing.first { return r }
        if let r = ok.first(where: { $0.source == current }) ?? ok.first { return r }
        return results.first(where: { $0.source == current }) ?? results[0]
    }

    private func apply(_ r: PollResult) {
        polling = false
        // Une commande (pause, avance…) est partie pendant la lecture : ce résultat est déjà périmé.
        guard r.at >= ignorePollUntil else { return }
        if let n = r.errNumber {
            haloLog("\(r.source.label): erreur AppleScript \(n) \(r.errMessage)")
            if n == -1743 { permission = .denied }
            return
        }
        if permission != .granted { permission = .granted }
        guard r.state != "stopped", r.complete else { setStopped(); return }

        let t = TrackInfo(id: r.id, title: r.title, artist: r.artist, album: r.album,
                          duration: r.duration, favorited: r.favorited)
        if source != r.source { source = r.source }
        artworkURL = r.artworkURL
        let playing = r.state == "playing"
        if isPlaying != playing { isPlaying = playing }
        basePos = r.position
        baseDate = r.at

        if track?.id != t.id {
            haloLog("\(r.source.label): morceau \(t.title) — \(t.artist) [\(r.state)]")
            track = t
            trackChanged(t)
        } else if track != t {
            track = t
        }
        updateTime()
    }

    private func setStopped() {
        if isPlaying { isPlaying = false }
        if track != nil {
            track = nil
            motionURL = nil
            lines = []
            artwork = nil
            blurredArtwork = nil
            palette = Player.defaultPalette
        }
    }

    private func updateTime() {
        guard let t = track else { return }
        let pos = isPlaying ? basePos + Date().timeIntervalSince(baseDate) : basePos
        elapsed = max(0, t.duration > 0 ? min(pos, t.duration) : pos)
        PlaybackClock.shared.elapsed = elapsed

        var idx = -1
        if synced {
            let target = elapsed + 0.25
            for (i, l) in lines.enumerated() where l.time <= target { idx = i }
        } else if !lines.isEmpty, t.duration > 0 {
            idx = min(lines.count - 1, Int(elapsed / t.duration * Double(lines.count)))
        }
        if idx != currentLine { currentLine = idx }
    }

    // MARK: Commandes

    private func run(_ command: String, cached: Bool = true) {
        let script = "tell application \"\(source.appName)\"\n\(command)\nend tell"
        MusicBridge.shared.queue.async { _ = MusicBridge.shared.run(script, cached: cached) }
    }

    func togglePlay() {
        basePos = elapsed
        baseDate = Date()
        isPlaying.toggle()
        ignorePollUntil = Date().addingTimeInterval(0.6)
        run("playpause")
    }

    func next() { run("next track"); polling = false; poll() }

    func previous() { run("previous track"); polling = false; poll() }

    func seek(to seconds: Double) {
        basePos = seconds
        baseDate = Date()
        ignorePollUntil = Date().addingTimeInterval(0.6)
        updateTime()
        run("set player position to \(String(format: "%.2f", seconds))", cached: false)
    }

    func toggleFavorite() {
        guard canFavorite, var t = track else { return }
        t.favorited.toggle()
        track = t
        ignorePollUntil = Date().addingTimeInterval(0.6)
        run("""
        try
            set favorited of current track to \(t.favorited)
        on error
            set loved of current track to \(t.favorited)
        end try
        """)
    }

    /// Pour l'aperçu de test (--render) : charge un morceau fictif.
    func debugLoad(track t: TrackInfo, art: NSImage, lrc: String, elapsed e: Double) {
        track = t; isPlaying = true
        setArtwork(art)
        lines = LyricsService.parseLRC(lrc); synced = true
        basePos = e; baseDate = Date(); updateTime()
    }

    // MARK: Pochette et paroles

    private func setArtwork(_ img: NSImage?) {
        if let img { applyArtwork(Self.prepare(img)) } else { clearArtwork() }
    }

    private func applyArtwork(_ a: PreparedArt) {
        artwork = a.image
        blurredArtwork = a.blurred
        palette = a.palette
    }

    private func clearArtwork() {
        artwork = nil
        blurredArtwork = nil
        palette = Player.defaultPalette
    }

    /// Cherche la pochette animée de l'album (une fois par album, gardée en mémoire).
    private func loadMotion(for t: TrackInfo) {
        motionURL = nil
        guard Pref.bool("motionArtwork"), !t.album.isEmpty else { return }
        let key = (t.artist + "|" + t.album).lowercased()
        if let cached = motionCache[key] { motionURL = cached; return }
        Task {
            let url = await MotionArtService.fetch(artist: t.artist, album: t.album)
            self.motionCache[key] = url
            if url != nil { haloLog("Pochette animée trouvée : \(t.album)") }
            guard self.track?.id == t.id else { return }
            self.motionURL = url
        }
    }

    nonisolated static func prepare(_ img: NSImage) -> PreparedArt {
        PreparedArt(image: img, blurred: blur(img), palette: palette(from: img))
    }

    private func trackChanged(_ t: TrackInfo) {
        lines = []
        synced = false
        currentLine = -1

        let tid = t.id
        loadMotion(for: t)
        if source == .spotify {
            clearArtwork()
            let url = URL(string: artworkURL)
            Task {
                var img: NSImage?
                if let url, let (data, _) = try? await URLSession.shared.data(from: url) { img = NSImage(data: data) }
                if img == nil { img = await ArtworkService.fetch(for: t) }
                guard let img else { return }
                let src = Box(v: img)
                let a = await Task.detached { Box(v: Player.prepare(src.v)) }.value
                guard Player.shared.track?.id == tid else { return }
                Player.shared.applyArtwork(a.v)
            }
        } else {
        MusicBridge.shared.queue.async {
            let (d, err) = MusicBridge.shared.run(Player.artworkSource)
            var prepared: PreparedArt?
            if err == nil, let data = d?.data, data.count > 100, let img = NSImage(data: data) {
                prepared = Player.prepare(img)
            }
            let box = Box(v: prepared)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let p = Player.shared
                    guard p.track?.id == tid else { return }
                    if let a = box.v { p.applyArtwork(a); return }
                    p.clearArtwork()
                    // Les morceaux Apple Music en streaming n'ont souvent pas de pochette accessible :
                    // on la récupère dans le catalogue iTunes.
                    Task {
                        guard let img = await ArtworkService.fetch(for: t) else { return }
                        let src = Box(v: img)
                        let a = await Task.detached { Box(v: Player.prepare(src.v)) }.value
                        guard Player.shared.track?.id == tid else { return }
                        Player.shared.applyArtwork(a.v)
                    }
                }
            }
        }
        }

        Task {
            let result = await LyricsService.fetch(for: t)
            guard self.track?.id == t.id else { return }
            if let result {
                self.lines = result.lines
                self.synced = result.synced
            } else if self.source == .music {
                let local: String = await withCheckedContinuation { c in
                    MusicBridge.shared.queue.async {
                        c.resume(returning: MusicBridge.shared.run(Player.localLyricsSource).0?.stringValue ?? "")
                    }
                }
                guard self.track?.id == t.id else { return }
                if !local.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.lines = LyricsService.plainLines(local)
                    self.synced = false
                }
            }
            self.updateTime()
        }
    }

    nonisolated private static func cgImage(_ img: NSImage) -> CGImage? {
        img.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    nonisolated static func blur(_ img: NSImage) -> NSImage? {
        guard let cg = cgImage(img) else { return nil }
        let ci = CIImage(cgImage: cg)
        let scale = 120.0 / max(ci.extent.width, 1)
        let small = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blurred = small.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 9])
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.4])
            .cropped(to: small.extent)
        guard let out = CIContext().createCGImage(blurred, from: small.extent) else { return nil }
        return NSImage(cgImage: out, size: NSSize(width: out.width, height: out.height))
    }

    nonisolated static func palette(from img: NSImage) -> [Color] {
        guard let cg = cgImage(img) else { return defaultPalette }
        let w = 3, h = 3
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = data.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return defaultPalette }
        return (0..<(w * h)).map { i in
            let c = NSColor(srgbRed: CGFloat(data[i * 4]) / 255, green: CGFloat(data[i * 4 + 1]) / 255,
                            blue: CGFloat(data[i * 4 + 2]) / 255, alpha: 1)
            var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, a: CGFloat = 0
            c.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &a)
            return Color(hue: hue, saturation: min(1, sat * 1.25), brightness: min(0.8, max(0.15, bri * 0.9)))
        }
    }
}

// MARK: - Pochette de secours (catalogue iTunes)

enum ArtworkService {
    private struct Response: Decodable { let results: [Item] }
    private struct Item: Decodable { let artworkUrl100: String? }

    static func fetch(for t: TrackInfo) async -> NSImage? {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [.init(name: "term", value: "\(t.artist) \(t.title)"),
                        .init(name: "entity", value: "song"), .init(name: "limit", value: "1")]
        guard let (data, _) = try? await URLSession.shared.data(from: c.url!),
              let r = try? JSONDecoder().decode(Response.self, from: data),
              let small = r.results.first?.artworkUrl100,
              let url = URL(string: small.replacingOccurrences(of: "100x100bb", with: "1000x1000bb")),
              let (img, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return NSImage(data: img)
    }
}

// MARK: - Pochettes animées (page publique de l'album sur music.apple.com)

enum MotionArtService {
    private struct Response: Decodable { let results: [Item] }
    private struct Item: Decodable {
        let collectionName: String?
        let artistName: String?
        let collectionViewUrl: String?
    }

    static func fetch(artist: String, album: String) async -> URL? {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        let country = Locale.current.region?.identifier.lowercased() ?? "us"
        c.queryItems = [.init(name: "term", value: "\(artist) \(clean(album))"),
                        .init(name: "entity", value: "album"), .init(name: "limit", value: "8"),
                        .init(name: "country", value: country)]
        guard let (data, _) = try? await URLSession.shared.data(from: c.url!),
              let r = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        let want = norm(clean(album))
        guard let item = r.results.first(where: { norm(clean($0.collectionName ?? "")) == want })
                ?? r.results.first(where: { norm($0.collectionName ?? "").contains(want) }),
              let page = item.collectionViewUrl.flatMap({ URL(string: $0.components(separatedBy: "?")[0]) })
        else { return nil }

        var req = URLRequest(url: page)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        guard let (html, _) = try? await URLSession.shared.data(for: req),
              let text = String(data: html, encoding: .utf8)?.replacingOccurrences(of: "\\u002F", with: "/"),
              let start = text.range(of: "\"motionDetailSquare\"") else { return nil }
        let tail = text[start.upperBound...].prefix(4000)
        guard let m = tail.range(of: #"https://mvod\.itunes\.apple\.com/[^"\\ ]+?\.m3u8"#, options: .regularExpression)
        else { return nil }
        return URL(string: String(tail[m]))
    }

    /// « Album - Single », « Album (Deluxe) »… → « Album ».
    private static func clean(_ s: String) -> String {
        var r = s
        for suffix in [" - Single", " - EP"] where r.hasSuffix(suffix) { r.removeLast(suffix.count) }
        return r
    }

    private static func norm(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }
}

/// Vidéo de pochette animée : muette, en boucle, apparaît en fondu quand la première image est prête.
struct MotionArt: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> MotionArtView { let v = MotionArtView(); v.load(url); return v }
    func updateNSView(_ v: MotionArtView, context: Context) { v.load(url) }
    static func dismantleNSView(_ v: MotionArtView, coordinator: ()) { v.stop() }
}

final class MotionArtView: NSView {
    private let playerLayer = AVPlayerLayer()
    private var player: AVPlayer?
    private var url: URL?
    private var endObserver: Any?
    private var readyObserver: NSKeyValueObservation?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.opacity = 0
        layer?.addSublayer(playerLayer)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    func load(_ u: URL) {
        guard u != url else { return }
        stop()
        url = u
        let item = AVPlayerItem(url: u)
        item.preferredPeakBitRate = 4_000_000
        let p = AVPlayer(playerItem: item)
        p.isMuted = true
        p.actionAtItemEnd = .none
        p.preventsDisplaySleepDuringVideoPlayback = false
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak p] _ in
            p?.seek(to: .zero)
            p?.play()
        }
        let layer = playerLayer
        readyObserver = playerLayer.observe(\.isReadyForDisplay, options: [.new]) { l, _ in
            guard l.isReadyForDisplay else { return }
            DispatchQueue.main.async {
                let a = CABasicAnimation(keyPath: "opacity")
                a.fromValue = 0
                a.toValue = 1
                a.duration = 0.6
                layer.add(a, forKey: "fade")
                layer.opacity = 1
            }
        }
        playerLayer.player = p
        player = p
        p.play()
    }

    func stop() {
        player?.pause()
        playerLayer.player = nil
        player = nil
        if let e = endObserver { NotificationCenter.default.removeObserver(e) }
        endObserver = nil
        readyObserver = nil
        playerLayer.opacity = 0
        url = nil
    }
}

// MARK: - Paroles (LRCLIB, base de paroles libre et gratuite)

enum LyricsService {
    struct Result { let lines: [LyricLine]; let synced: Bool }

    private struct Entry: Decodable {
        let syncedLyrics: String?
        let plainLyrics: String?
        let duration: Double?
    }

    static func fetch(for t: TrackInfo) async -> Result? {
        var c = URLComponents(string: "https://lrclib.net/api/get")!
        c.queryItems = [
            .init(name: "track_name", value: t.title),
            .init(name: "artist_name", value: t.artist),
            .init(name: "album_name", value: t.album),
            .init(name: "duration", value: String(Int(t.duration.rounded()))),
        ]
        if let e: Entry = await get(c.url!), let r = result(from: e) { return r }

        var s = URLComponents(string: "https://lrclib.net/api/search")!
        s.queryItems = [
            .init(name: "track_name", value: cleanTitle(t.title)),
            .init(name: "artist_name", value: mainArtist(t.artist)),
        ]
        guard let list: [Entry] = await get(s.url!), !list.isEmpty else { return nil }
        let sorted = list.sorted { a, b in
            let da = abs((a.duration ?? 0) - t.duration), db = abs((b.duration ?? 0) - t.duration)
            let sa = a.syncedLyrics != nil, sb = b.syncedLyrics != nil
            if sa != sb && min(da, db) < 8 { return sa }
            return da < db
        }
        for e in sorted where abs((e.duration ?? t.duration) - t.duration) < 15 {
            if let r = result(from: e) { return r }
        }
        return nil
    }

    private static func result(from e: Entry) -> Result? {
        if let s = e.syncedLyrics, !s.isEmpty {
            let l = parseLRC(s)
            if !l.isEmpty { return Result(lines: l, synced: true) }
        }
        if let p = e.plainLyrics, !p.isEmpty { return Result(lines: plainLines(p), synced: false) }
        return nil
    }

    private static func get<T: Decodable>(_ url: URL) async -> T? {
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("Halo/2.0 (macOS lock screen player)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func parseLRC(_ s: String) -> [LyricLine] {
        let re = try! NSRegularExpression(pattern: #"\[(\d+):(\d+(?:[.:]\d+)?)\]"#)
        var out: [(Double, String)] = []
        for raw in s.components(separatedBy: .newlines) {
            let ns = raw as NSString
            let ms = re.matches(in: raw, range: NSRange(location: 0, length: ns.length))
            guard let last = ms.last else { continue }
            let text = ns.substring(from: last.range.upperBound).trimmingCharacters(in: .whitespaces)
            for m in ms {
                let mm = Double(ns.substring(with: m.range(at: 1))) ?? 0
                let ss = Double(ns.substring(with: m.range(at: 2)).replacingOccurrences(of: ":", with: ".")) ?? 0
                out.append((mm * 60 + ss, text))
            }
        }
        out.sort { $0.0 < $1.0 }
        var cleaned: [(Double, String)] = []
        for item in out {
            if item.1.isEmpty, cleaned.last?.1.isEmpty ?? true { continue }
            cleaned.append(item)
        }
        while cleaned.last?.1.isEmpty == true { cleaned.removeLast() }
        return cleaned.enumerated().map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1) }
    }

    static func plainLines(_ s: String) -> [LyricLine] {
        s.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .enumerated()
            .map { LyricLine(id: $0.offset, time: 0, text: $0.element) }
    }

    private static func cleanTitle(_ t: String) -> String {
        var s = t
        for p in [#"\s*[\(\[](feat|ft|with|avec)\.?[^\)\]]*[\)\]]"#, #"\s*-\s*.*(remaster|version|edit|live|mix).*$"#,
                  #"\s*[\(\[].*(remaster|version|edit).*[\)\]]"#] {
            s = s.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return s.trimmingCharacters(in: .whitespaces)
    }

    private static func mainArtist(_ a: String) -> String {
        var s = a
        for sep in [" & ", ", ", " feat. ", " feat ", " ft. ", " x ", " X "] {
            if let r = s.range(of: sep) { s = String(s[..<r.lowerBound]) }
        }
        return s
    }
}

// MARK: - Fond animé aux couleurs de la pochette

struct AnimatedBackground: View {
    let blurred: NSImage?
    let palette: [Color]
    var paused = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            GeometryReader { g in
                let side = hypot(g.size.width, g.size.height) * 1.45
                ZStack {
                    MeshGradient(width: 3, height: 3, points: Self.points(t), colors: palette)
                    if let art = blurred {
                        Image(nsImage: art)
                            .resizable().interpolation(.high)
                            .frame(width: side, height: side)
                            .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 3600) * 5))
                            .offset(x: side * 0.05 * sin(t * 0.13), y: side * 0.04 * cos(t * 0.11))
                            .opacity(0.6)
                        Image(nsImage: art)
                            .resizable().interpolation(.high)
                            .frame(width: side, height: side)
                            .rotationEffect(.degrees(-t.truncatingRemainder(dividingBy: 3600) * 7 + 90))
                            .offset(x: side * 0.06 * cos(t * 0.09), y: side * 0.05 * sin(t * 0.07))
                            .blendMode(.softLight)
                            .opacity(0.8)
                    }
                    Color.black.opacity(0.12)
                }
                .frame(width: g.size.width, height: g.size.height)
                .clipped()
            }
        }
        .animation(.easeInOut(duration: 1.5), value: palette)
    }

    static func points(_ t: Double) -> [SIMD2<Float>] {
        func f(_ v: Double) -> Float { Float(v) }
        return [
            [0, 0], [f(0.5 + 0.2 * sin(t * 0.31)), 0], [1, 0],
            [0, f(0.5 + 0.2 * sin(t * 0.27))], [f(0.5 + 0.22 * sin(t * 0.37)), f(0.5 + 0.22 * cos(t * 0.29))], [1, f(0.5 + 0.2 * cos(t * 0.33))],
            [0, 1], [f(0.5 + 0.2 * cos(t * 0.23)), 1], [1, 1],
        ]
    }
}

// MARK: - Écran verrouillé : vues

enum LockMode { case compact, art, lyrics }

@MainActor
final class LockUI: ObservableObject {
    static let shared = LockUI()
    @Published var mode: LockMode = .compact
    /// Cadre de la carte dans la fenêtre (origine en haut à gauche), pour laisser passer les clics ailleurs.
    var cardRect: CGRect = .zero
}

struct LockRootView: View {
    @ObservedObject var player = Player.shared
    @ObservedObject var ui = LockUI.shared
    @AppStorage("cardOffset") private var cardOffset = 0.0
    @State private var cardH: CGFloat = 150

    private var mode: LockMode {
        if ui.mode == .lyrics && player.lines.isEmpty { return .art }
        return ui.mode
    }

    // Toutes les vues restent en place : seules la position, la taille et l'opacité s'animent.
    // Rien n'est recréé au clic, d'où des transitions sans à-coup.
    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width, H = geo.size.height
            let m = mode
            let expanded = m != .compact
            let big = min(H * 0.38, W * 0.3)
            let top = H * 0.31
            let colX = m == .lyrics ? W * 0.285 : W / 2
            let cardC = expanded
                ? CGPoint(x: colX, y: top + big + H * 0.045 + cardH / 2)
                : CGPoint(x: W / 2, y: H * (0.655 + cardOffset))
            let artSize: CGFloat = expanded ? big : 54
            let artC = expanded
                ? CGPoint(x: colX, y: top + big / 2)
                : CGPoint(x: cardC.x - 170 + 16 + 27, y: cardC.y - cardH / 2 + 15 + 27)

            ZStack {
                AnimatedBackground(blurred: player.blurredArtwork, palette: player.palette, paused: !expanded)
                    .opacity(expanded ? 1 : 0)
                    .allowsHitTesting(expanded)
                    .onTapGesture { ui.mode = .compact }

                LockClock(height: H, palette: player.palette)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, H * 0.075)
                    .opacity(expanded ? 1 : 0)
                    .scaleEffect(expanded ? 1 : 0.96)
                    .allowsHitTesting(false)

                TopPill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 22).padding(.leading, 26)
                    .opacity(expanded ? 1 : 0)
                    .allowsHitTesting(expanded)

                if let t = player.track {
                    if !player.lines.isEmpty {
                        LyricsView(lines: player.lines, current: player.currentLine, synced: player.synced,
                                   fontSize: max(26, H * 0.036))
                            .frame(width: W * 0.36, height: H * 0.56)
                            .position(x: W * 0.68 + (m == .lyrics ? 0 : 60), y: H * 0.6)
                            .opacity(m == .lyrics ? 1 : 0)
                            .allowsHitTesting(false)
                    }

                    ControlsCard(track: t, compact: !expanded)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { r in
                            ui.cardRect = r
                            if abs(r.height - cardH) > 1 { cardH = r.height }
                        }
                        .position(cardC)

                    ArtView(image: player.artwork, size: artSize, expanded: expanded, playing: player.isPlaying, motion: player.motionURL)
                        .position(artC)
                        .onTapGesture { ui.mode = expanded ? .compact : .art }
                }
            }
            .frame(width: W, height: H)
            .animation(.spring(response: 0.38, dampingFraction: 0.86), value: m)
            .animation(.easeInOut(duration: 0.35), value: player.track == nil)
        }
        .ignoresSafeArea()
    }
}

struct LockClock: View {
    let height: CGFloat
    let palette: [Color]

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            VStack(spacing: 0) {
                Text(ctx.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                    .font(.system(size: height * 0.03, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Text(ctx.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute())
                    .font(.system(size: height * 0.15, weight: .heavy, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(colors: [.white.opacity(0.97), .white.opacity(0.72)],
                                       startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
            }
            .environment(\.locale, Locale(identifier: "fr_FR"))
        }
    }
}

struct TopPill: View {
    @ObservedObject var player = Player.shared
    @ObservedObject var ui = LockUI.shared

    var body: some View {
        HStack(spacing: 4) {
            IconButton(name: "xmark", size: 13) { ui.mode = .compact }
            if !player.lines.isEmpty {
                IconButton(name: "quote.bubble", size: 13, active: ui.mode == .lyrics) {
                    ui.mode = ui.mode == .lyrics ? .art : .lyrics
                }
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .glassEffect(.regular, in: .capsule)
    }
}

struct ArtView: View {
    let image: NSImage?
    let size: CGFloat
    let expanded: Bool
    let playing: Bool
    var motion: URL? = nil

    var body: some View {
        ArtImage(image: image)
            .frame(width: size, height: size)
            .overlay {
                // La pochette animée ne tourne que sur la pochette en grand.
                if expanded, let motion { MotionArt(url: motion).transition(.opacity) }
            }
            .clipShape(RoundedRectangle(cornerRadius: expanded ? size * 0.04 : 9, style: .continuous))
            .shadow(color: .black.opacity(expanded ? 0.3 : 0.2), radius: expanded ? 30 : 4, y: expanded ? 16 : 2)
            .scaleEffect(expanded && !playing ? 0.9 : 1)
            .animation(.spring(response: 0.45, dampingFraction: 0.75), value: playing)
            .contentShape(Rectangle())
    }
}

struct ArtImage: View {
    let image: NSImage?
    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.white.opacity(0.2))
                Image(systemName: "music.note").font(.system(size: 22)).foregroundStyle(.white.opacity(0.7))
            }
        }
    }
}

struct ControlsCard: View {
    @ObservedObject var player = Player.shared
    @ObservedObject var ui = LockUI.shared
    let track: TrackInfo
    let compact: Bool

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                if compact {
                    HStack(spacing: 12) {
                        Color.clear.frame(width: 54, height: 54)   // place de la pochette (dessinée au-dessus)
                        titles(alignment: .leading)
                        Spacer(minLength: 4)
                        Equalizer(playing: player.isPlaying)
                    }
                    .transition(.opacity)
                } else {
                    ZStack {
                        titles(alignment: .center).padding(.horizontal, 30)
                        HStack { Spacer(); Equalizer(playing: player.isPlaying) }
                    }
                    .transition(.opacity)
                }
            }
            .frame(height: 54)

            LiveScrubber(duration: track.duration) { player.seek(to: $0) }

            HStack(spacing: 0) {
                IconButton(name: track.favorited ? "star.fill" : "star", size: 17) { player.toggleFavorite() }
                    .opacity(player.canFavorite ? 1 : 0).allowsHitTesting(player.canFavorite)
                Spacer()
                IconButton(name: "backward.fill", size: 19) { player.previous() }
                Spacer()
                IconButton(name: player.isPlaying ? "pause.fill" : "play.fill", size: 25) { player.togglePlay() }
                Spacer()
                IconButton(name: "forward.fill", size: 19) { player.next() }
                Spacer()
                IconButton(name: "quote.bubble", size: 17, active: ui.mode == .lyrics) {
                    ui.mode = ui.mode == .lyrics ? .art : .lyrics
                }
                .opacity(player.lines.isEmpty ? 0.35 : 1)
                .disabled(player.lines.isEmpty)
            }
        }
        .padding(.horizontal, 16).padding(.top, 15).padding(.bottom, 8)
        .frame(width: 340)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .shadow(color: .black.opacity(0.12), radius: 20, y: 8)
    }

    private func titles(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(track.title).font(.system(size: 14, weight: .semibold))
            Text(track.artist).font(.system(size: 13)).opacity(0.75)
        }
        .lineLimit(1)
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.25), radius: 3)
        .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : .leading)
    }
}

struct IconButton: View {
    let name: String
    let size: CGFloat
    var active = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white.opacity(active || hover ? 1 : 0.88))
                .shadow(color: .black.opacity(0.25), radius: 3)
                .frame(width: size + 22, height: size + 18)
                .contentShape(Rectangle())
                .scaleEffect(hover ? 1.1 : 1)
                .animation(.easeOut(duration: 0.15), value: hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct Equalizer: View {
    let playing: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !playing)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2.5) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule().fill(.white.opacity(0.85))
                        .frame(width: 2.5, height: playing ? 4 + 10 * abs(sin(t * 3.1 + Double(i) * 1.4)) : 3)
                }
            }
            .frame(width: 20, height: 16)
        }
    }
}

/// Barre de lecture branchée sur l'horloge : elle seule se redessine quand le temps avance.
struct LiveScrubber: View {
    @ObservedObject private var clock = PlaybackClock.shared
    let duration: Double
    let onSeek: (Double) -> Void

    var body: some View {
        Scrubber(elapsed: clock.elapsed, duration: duration, onSeek: onSeek)
    }
}

struct Scrubber: View {
    let elapsed: Double
    let duration: Double
    let onSeek: (Double) -> Void
    @State private var drag: Double?

    var body: some View {
        let frac = drag ?? (duration > 0 ? min(1, max(0, elapsed / duration)) : 0)
        HStack(spacing: 8) {
            Text(fmt(frac * duration)).frame(width: 34, alignment: .trailing)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.28))
                    Capsule().fill(.white.opacity(0.92)).frame(width: max(0, g.size.width * frac))
                }
                .frame(height: drag == nil ? 5 : 8)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in drag = min(1, max(0, v.location.x / g.size.width)) }
                        .onEnded { v in
                            onSeek(min(1, max(0, v.location.x / g.size.width)) * duration)
                            drag = nil
                        })
                .animation(.easeOut(duration: 0.15), value: drag == nil)
            }
            .frame(height: 16)
            Text("-" + fmt(duration * (1 - frac))).frame(width: 38, alignment: .leading)
        }
        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
        .foregroundStyle(.white.opacity(0.8))
        .shadow(color: .black.opacity(0.2), radius: 2)
    }

    private func fmt(_ s: Double) -> String {
        let v = Int(max(0, s).rounded(.down))
        return String(format: "%d:%02d", v / 60, v % 60)
    }
}

struct LyricsView: View {
    let lines: [LyricLine]
    let current: Int
    let synced: Bool
    let fontSize: CGFloat

    var body: some View {
        GeometryReader { g in
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: fontSize * 0.75) {
                        Color.clear.frame(height: g.size.height * 0.4)
                        ForEach(lines) { line in row(line).id(line.id) }
                        Color.clear.frame(height: g.size.height * 0.6)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDisabled(true)
                .mask(
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                        .init(color: .black, location: 0.78), .init(color: .clear, location: 1),
                    ], startPoint: .top, endPoint: .bottom))
                .onAppear { proxy.scrollTo(max(current, 0), anchor: UnitPoint(x: 0, y: 0.4)) }
                .onChange(of: current) { _, new in
                    withAnimation(.spring(response: 0.7, dampingFraction: 0.85)) {
                        proxy.scrollTo(max(new, 0), anchor: UnitPoint(x: 0, y: 0.4))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ line: LyricLine) -> some View {
        let active = line.id == current
        let distance = Double(abs(line.id - current))
        Group {
            if line.isGap {
                Text("•  •  •").font(.system(size: fontSize * 0.8, weight: .heavy))
            } else {
                Text(line.text).font(.system(size: fontSize, weight: .bold))
            }
        }
        .foregroundStyle(.white.opacity(active ? 1 : (synced ? 0.4 : 0.6)))
        .blur(radius: synced && !active ? min(distance, 4) * 0.45 : 0)
        .shadow(color: .black.opacity(active ? 0.15 : 0), radius: 6)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeInOut(duration: 0.45), value: current)
    }
}

// MARK: - Fenêtre au-dessus de l'écran de verrouillage (SkyLight, API privée de macOS)

/// Place une fenêtre dans un « espace » au niveau 400, juste au-dessus de l'écran de verrouillage (300).
@MainActor
final class LockScreenSpace {
    static let shared = LockScreenSpace()

    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SetAbsoluteLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindows = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32

    private var connection: Int32 = 0
    private var space: UInt64 = 0
    private var addWindows: AddWindows?

    private init() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_LAZY),
              let mc = dlsym(h, "SLSMainConnectionID"), let sc = dlsym(h, "SLSSpaceCreate"),
              let sl = dlsym(h, "SLSSpaceSetAbsoluteLevel"), let ss = dlsym(h, "SLSShowSpaces"),
              let aw = dlsym(h, "SLSSpaceAddWindowsAndRemoveFromSpaces") else {
            haloLog("SkyLight indisponible")
            return
        }
        connection = unsafeBitCast(mc, to: MainConnection.self)()
        space = unsafeBitCast(sc, to: SpaceCreate.self)(connection, 1, nil)
        _ = unsafeBitCast(sl, to: SetAbsoluteLevel.self)(connection, space, 400)
        _ = unsafeBitCast(ss, to: ShowSpaces.self)(connection, [NSNumber(value: space)] as CFArray)
        addWindows = unsafeBitCast(aw, to: AddWindows.self)
    }

    func adopt(_ window: NSWindow) {
        guard let addWindows, space != 0 else { return }
        let status = addWindows(connection, space, [NSNumber(value: window.windowNumber)] as CFArray, 7)
        haloLog("SkyLight: espace \(space), ajout fenêtre -> \(status)")
    }
}

final class LockPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class FirstMouseHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class LockController {
    static let shared = LockController()
    private(set) var locked = false
    private var panel: LockPanel?
    private var mouseTimer: Timer?

    func start() {
        let c = DistributedNotificationCenter.default()
        c.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LockController.shared.screenLocked() }
        }
        c.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LockController.shared.screenUnlocked() }
        }
    }

    private func screenLocked() {
        haloLog("Verrouillé — morceau: \(Player.shared.track?.title ?? "aucun")")
        locked = true
        NotchController.shared.setHidden(true)
        LockUI.shared.mode = .compact
        Player.shared.poll()
        present()
    }

    private func screenUnlocked() {
        haloLog("Déverrouillé")
        locked = false
        dismiss()
        NotchController.shared.setHidden(false)
        LockUI.shared.mode = .compact
    }

    private func present() {
        guard panel == nil, let screen = NSScreen.screens.first else { return }
        let p = LockPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        p.setFrame(screen.frame, display: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .screenSaver
        p.collectionBehavior = [.stationary, .ignoresCycle, .fullScreenAuxiliary]
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.ignoresMouseEvents = true
        p.animationBehavior = .none
        p.contentView = FirstMouseHostingView(rootView: LockRootView())
        p.orderFrontRegardless()
        LockScreenSpace.shared.adopt(p)
        haloLog("Fenêtre affichée n°\(p.windowNumber) visible=\(p.isVisible) cadre=\(p.frame)")
        panel = p

        mouseTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated { LockController.shared.updateMouse() }
        }
    }

    private func dismiss() {
        mouseTimer?.invalidate()
        mouseTimer = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    /// La fenêtre ne capte la souris que sur la carte (ou partout en mode plein écran),
    /// pour ne pas gêner la photo de profil ni le champ du mot de passe.
    private func updateMouse() {
        guard let p = panel, let screen = p.screen ?? NSScreen.screens.first else { return }
        let interactive: Bool
        if Player.shared.track == nil {
            interactive = false
        } else if LockUI.shared.mode != .compact {
            interactive = true
        } else {
            let m = NSEvent.mouseLocation
            let local = CGPoint(x: m.x - screen.frame.minX, y: screen.frame.maxY - m.y)
            interactive = LockUI.shared.cardRect.insetBy(dx: -4, dy: -4).contains(local)
        }
        if p.ignoresMouseEvents == interactive { p.ignoresMouseEvents = !interactive }
        if Player.shared.track == nil, LockUI.shared.mode != .compact { LockUI.shared.mode = .compact }
    }
}

// MARK: - Verrouillage auto et écran allumé pendant la musique

@MainActor
final class PowerManager {
    static let shared = PowerManager()
    private var assertion: IOPMAssertionID = 0
    private var hasAssertion = false
    private var lastLock = Date.distantPast

    func start() {
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { PowerManager.shared.check() }
        }
    }

    private func pref(_ key: String, _ def: Bool) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? def }

    private func check() {
        let playing = Player.shared.isPlaying
        let wantAwake = playing && pref("keepAwake", true)
        if wantAwake && !hasAssertion {
            hasAssertion = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Halo : musique en cours" as CFString, &assertion) == kIOReturnSuccess
        } else if !wantAwake && hasAssertion {
            IOPMAssertionRelease(assertion)
            hasAssertion = false
        }

        let delay = (UserDefaults.standard.object(forKey: "delayMinutes") as? Double ?? 2) * 60
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        if pref("autoLock", true), playing, !LockController.shared.locked, idle >= delay,
           Date().timeIntervalSince(lastLock) > 60 {
            lastLock = Date()
            Self.lockNow()
        }
    }

    static func lockNow() {
        typealias Lock = @convention(c) () -> Int32
        if let h = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
           let f = dlsym(h, "SACLockScreenImmediate") {
            _ = unsafeBitCast(f, to: Lock.self)()
        }
    }
}

// MARK: - Encoche : état de Claude (lu dans ~/.halo/claude, écrit par un petit script appelé par Claude Code)

enum ClaudeState: Equatable { case idle, working, waiting, done }

@MainActor
final class ClaudeMonitor: ObservableObject {
    static let shared = ClaudeMonitor()
    @Published private(set) var state: ClaudeState = .idle

    static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".halo")
    private var dir: URL { Self.home.appendingPathComponent("claude") }

    /// Script appelé par les « hooks » de Claude Code : il note l'état de chaque session dans un fichier.
    static let hookScript = """
    #!/bin/sh
    # Appelé par Claude Code : hook.sh working|waiting|done|end
    state="$1"
    dir="$HOME/.halo/claude"
    mkdir -p "$dir"
    input=$(cat)
    case "$input" in *"waiting for your input"*) exit 0 ;; esac
    sid=$(printf '%s' "$input" | sed -n 's/.*"session_id" *: *"\\([^"]*\\)".*/\\1/p' | head -1)
    [ -z "$sid" ] && sid=default
    if [ "$state" = "end" ]; then rm -f -- "${dir:?}/${sid:?}"; else printf '%s' "$state" > "$dir/$sid"; fi
    exit 0
    """

    func debugSet(_ s: ClaudeState) { state = s }

    func start() {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = Self.home.appendingPathComponent("hook.sh")
        try? Self.hookScript.write(to: script, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { ClaudeMonitor.shared.scan() }
        }
    }

    private func scan() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let now = Date()
        var working = false, waiting = false
        var lastDone: Date?
        for f in files {
            guard let mtime = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { continue }
            let age = now.timeIntervalSince(mtime)
            if age > 86_400 { try? fm.removeItem(at: f); continue }
            let s = (try? String(contentsOf: f, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            switch s {
            case "working" where age < 1800: working = true
            case "waiting" where age < 3600: waiting = true
            case "done": lastDone = max(lastDone ?? mtime, mtime)
            default: break
            }
        }
        let new: ClaudeState = working ? .working : waiting ? .waiting
            : (lastDone.map { now.timeIntervalSince($0) < 6 } == true ? .done : .idle)
        if new != state { state = new }
    }
}

// MARK: - Encoche : vues

@MainActor
final class NotchUI: ObservableObject {
    static let shared = NotchUI()
    @Published var expanded = false
    @Published var tab: NotchTab = .home
    @Published var showTimerPicker = false
    var notchW: CGFloat = 180
    var notchH: CGFloat = 32
    var compactW: CGFloat = 180
    var contentSize = CGSize(width: 620, height: 200)
}

/// Forme de l'encoche : petits arrondis « évasés » en haut, coins arrondis en bas.
struct NotchShape: Shape {
    var topR: CGFloat
    var bottomR: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topR, bottomR) }
        set { topR = newValue.first; bottomR = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        let w = r.width, h = r.height
        let br = max(0, min(bottomR, h / 2, (w - 2 * topR) / 2))
        p.move(to: CGPoint(x: 0, y: 0))
        p.addQuadCurve(to: CGPoint(x: topR, y: topR), control: CGPoint(x: topR, y: 0))
        p.addLine(to: CGPoint(x: topR, y: h - br))
        p.addQuadCurve(to: CGPoint(x: topR + br, y: h), control: CGPoint(x: topR, y: h))
        p.addLine(to: CGPoint(x: w - topR - br, y: h))
        p.addQuadCurve(to: CGPoint(x: w - topR, y: h - br), control: CGPoint(x: w - topR, y: h))
        p.addLine(to: CGPoint(x: w - topR, y: topR))
        p.addQuadCurve(to: CGPoint(x: w, y: 0), control: CGPoint(x: w - topR, y: 0))
        p.closeSubpath()
        return p
    }
}

struct ClaudeBadge: View {
    let state: ClaudeState
    let size: CGFloat

    var body: some View {
        switch state {
        case .working:
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                Image(systemName: "asterisk")
                    .font(.system(size: size, weight: .heavy))
                    .foregroundStyle(NotchRootView.claudeOrange)
                    .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 360) * 120))
                    .scaleEffect(0.85 + 0.15 * abs(sin(t * 2.2)))
            }
        case .waiting:
            TimelineView(.animation(minimumInterval: 1.0 / 20)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                Image(systemName: "exclamationmark.bubble.fill")
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(NotchRootView.claudeOrange)
                    .opacity(0.55 + 0.45 * abs(sin(t * 2.5)))
            }
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.green)
                .transition(.scale.combined(with: .opacity))
        case .idle:
            EmptyView()
        }
    }
}

struct SpinningArt: View {
    let image: NSImage?
    let playing: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !playing)) { ctx in
            ArtImage(image: image)
                .clipShape(Circle())
                .rotationEffect(.degrees(ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 360) * 40))
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            if let i = CommandLine.arguments.firstIndex(of: "--render"), i + 2 < CommandLine.arguments.count {
                DebugRender.run(output: CommandLine.arguments[i + 1], mode: CommandLine.arguments[i + 2])
                return
            }
            // Tests de la mise à jour : installer un .dmg local, ou vérifier GitHub et installer tout de suite.
            if let i = CommandLine.arguments.firstIndex(of: "--install-dmg"), i + 1 < CommandLine.arguments.count {
                Updater.shared.installFromDMG(URL(fileURLWithPath: CommandLine.arguments[i + 1]))
                return
            }
            if CommandLine.arguments.contains("--self-update") {
                Updater.shared.check(manual: true)
                Task {
                    for _ in 0..<40 {
                        try? await Task.sleep(for: .milliseconds(500))
                        switch Updater.shared.state {
                        case .available: Updater.shared.install(); return
                        case .upToDate, .failed: print("\(Updater.shared.state)"); exit(0)
                        default: continue
                        }
                    }
                    exit(1)
                }
                return
            }
            if let i = CommandLine.arguments.firstIndex(of: "--motion"), i + 2 < CommandLine.arguments.count {
                let artist = CommandLine.arguments[i + 1], album = CommandLine.arguments[i + 2]
                Task {
                    let url = await MotionArtService.fetch(artist: artist, album: album)
                    print(url?.absoluteString ?? "aucune")
                    exit(0)
                }
                return
            }
            haloLog("--- Halo démarre")
            Player.shared.start()
            LockController.shared.start()
            PowerManager.shared.start()
            ClaudeMonitor.shared.start()
            ChatGPTMonitor.shared.start()
            Updater.shared.start()
            VolumeMonitor.shared.start()
            FocusMonitor.shared.start()
            DownloadMonitor.shared.start()
            TimerModel.shared.startTicking()
            CalendarModel.shared.start()
            NotchController.shared.start()
            if !UserDefaults.standard.bool(forKey: "loginItemDefaulted") {
                UserDefaults.standard.set(true, forKey: "loginItemDefaulted")
                do { try SMAppService.mainApp.register() } catch { haloLog("Démarrage auto : \(error)") }
            }
            SettingsWindow.shared.show()
        }
    }
}

@main
struct HaloApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        MenuBarExtra("Halo", systemImage: "music.note.tv") {
            SettingsView(popover: true)
        }
        .menuBarExtraStyle(.window)
    }
}

// MARK: - Aperçu de test (--render <fichier.png> <compact|art|lyrics>)

@MainActor
enum DebugRender {
    static func run(output: String, mode: String) {
        let size = NSSize(width: 1470, height: 956)
        let art = NSImage(size: NSSize(width: 600, height: 600), flipped: false) { r in
            NSGradient(colors: [.systemMint, .systemPink, .systemPurple])!.draw(in: r, angle: -90)
            NSColor(white: 1, alpha: 0.8).setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 170, dy: 170)).fill()
            return true
        }
        let lrc = "[00:10.00]Première ligne des paroles\n[00:14.00]Deuxième ligne, celle qu'on chante\n[00:18.00]Troisième ligne un peu plus longue pour voir le retour à la ligne\n[00:22.00]\n[00:27.00]Quatrième ligne\n[00:31.00]Cinquième ligne"
        Player.shared.debugLoad(track: TrackInfo(id: "x", title: "Titre du morceau", artist: "Artiste", album: "Album",
                                                 duration: 200, favorited: false),
                                art: art, lrc: lrc, elapsed: 15)
        if mode.hasPrefix("notch") {
            NotchUI.shared.notchW = 179; NotchUI.shared.notchH = 32
            NotchUI.shared.expanded = mode.contains("open")
            if mode.contains("claude") { ClaudeMonitor.shared.debugSet(.working) }
            if mode.contains("timer") { TimerModel.shared.start(minutes: 5) }
            if mode.contains("volume") { NotchHUD.shared.show(.volume(level: 0.62, muted: false), seconds: 60) }
            if mode.contains("mute") { NotchHUD.shared.show(.volume(level: 0.62, muted: true), seconds: 60) }
            if mode.contains("focus") { NotchHUD.shared.show(.focus(name: "Ne pas déranger", on: true), seconds: 60) }
            let v = NSHostingView(rootView: ZStack(alignment: .top) {
                LinearGradient(colors: [.gray, .white], startPoint: .top, endPoint: .bottom)
                NotchRootView()
            })
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 320), styleMask: [.borderless], backing: .buffered, defer: false)
            w.contentView = v
            w.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            w.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { exit(1) }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output))
                exit(0)
            }
            return
        }
        if mode == "settings" {
            haloNoGlass = true
            let v = NSHostingView(rootView: SettingsView())
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 740), styleMask: [.borderless], backing: .buffered, defer: false)
            w.contentView = v
            w.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            w.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { exit(1) }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output))
                exit(0)
            }
            return
        }
        LockUI.shared.mode = mode == "lyrics" ? .lyrics : mode == "art" ? .art : .compact
        let wallpaper = LinearGradient(colors: [Color(red: 0.35, green: 0.42, blue: 0.5), Color(red: 0.55, green: 0.45, blue: 0.35),
                                                Color(red: 0.2, green: 0.3, blue: 0.15)], startPoint: .top, endPoint: .bottom)
        let view = NSHostingView(rootView: ZStack { wallpaper; LockRootView() })
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = view
        win.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        win.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output))
            exit(0)
        }
    }
}
