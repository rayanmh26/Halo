// Halo — encoche enrichie (téléchargements, minuteur, calendrier, étagère + AirDrop, ChatGPT)
// et panneau de réglages en verre.

import SwiftUI
import AppKit
import EventKit
import UniformTypeIdentifiers
import ServiceManagement

/// Les captures de test ne savent pas dessiner le verre : on le remplace alors par un voile.
var haloNoGlass = false

extension View {
    @ViewBuilder func haloGlass<S: Shape>(_ shape: S, tint: Color? = nil) -> some View {
        if haloNoGlass {
            self.background(shape.fill((tint ?? .white).opacity(0.16))).overlay(shape.stroke(.white.opacity(0.25), lineWidth: 0.5))
        } else if let tint {
            self.glassEffect(.regular.tint(tint).interactive(), in: shape)
        } else {
            self.glassEffect(.regular, in: shape)
        }
    }
}

enum Pref {
    static func bool(_ key: String, _ def: Bool = true) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? def
    }
}

// MARK: - Téléchargements (dossier Téléchargements : .download de Safari, .crdownload de Chrome/Arc, .part de Firefox)

struct DownloadItem: Equatable {
    var name: String
    var progress: Double?
    var bytes: Int64
    var finished: Bool
}

@MainActor
final class DownloadMonitor: ObservableObject {
    static let shared = DownloadMonitor()
    @Published private(set) var item: DownloadItem?
    private var last: DownloadItem?
    private var finishedUntil: Date?
    private let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")

    func start() {
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { DownloadMonitor.shared.scan() }
        }
    }

    private func set(_ new: DownloadItem?) { if item != new { item = new } }

    private func scan() {
        guard Pref.bool("notchDownloads") else { set(nil); return }
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return }
        var best: (DownloadItem, Date)?
        for u in urls {
            let ext = u.pathExtension.lowercased()
            guard ["download", "crdownload", "part"].contains(ext) else { continue }
            let rv = try? u.resourceValues(forKeys: Set(keys))
            let mtime = rv?.contentModificationDate ?? .distantPast
            var name = u.deletingPathExtension().lastPathComponent
            var progress: Double?
            var bytes = Int64(rv?.fileSize ?? 0)
            if ext == "download", let d = NSDictionary(contentsOf: u.appendingPathComponent("Info.plist")) {
                let soFar = (d["DownloadEntryProgressBytesSoFar"] as? NSNumber)?.int64Value ?? 0
                let total = (d["DownloadEntryProgressTotalToLoad"] as? NSNumber)?.int64Value ?? 0
                bytes = soFar
                if total > 0 { progress = min(1, Double(soFar) / Double(total)) }
                if let p = d["DownloadEntryPath"] as? String { name = (p as NSString).lastPathComponent }
            }
            if best == nil || mtime > best!.1 {
                best = (DownloadItem(name: name, progress: progress, bytes: bytes, finished: false), mtime)
            }
        }
        if let b = best {
            last = b.0
            finishedUntil = nil
            set(b.0)
        } else if var l = last {
            last = nil
            l.finished = true
            l.progress = 1
            finishedUntil = Date().addingTimeInterval(4)
            set(l)
        } else if let f = finishedUntil, Date() > f {
            finishedUntil = nil
            set(nil)
        }
    }
}

// MARK: - Minuteur

@MainActor
final class TimerModel: ObservableObject {
    static let shared = TimerModel()
    @Published private(set) var endDate: Date?
    @Published private(set) var pausedRemaining: Double?
    @Published private(set) var total: Double = 0
    @Published private(set) var justFinished = false

    var isActive: Bool { endDate != nil || pausedRemaining != nil }
    var isPaused: Bool { pausedRemaining != nil }

    func remaining(_ now: Date = Date()) -> Double {
        if let p = pausedRemaining { return p }
        guard let e = endDate else { return 0 }
        return max(0, e.timeIntervalSince(now))
    }

    func start(minutes: Double) {
        total = minutes * 60
        endDate = Date().addingTimeInterval(total)
        pausedRemaining = nil
        justFinished = false
    }

    func togglePause() {
        if let p = pausedRemaining {
            endDate = Date().addingTimeInterval(p)
            pausedRemaining = nil
        } else if endDate != nil {
            pausedRemaining = remaining()
            endDate = nil
        }
    }

    func cancel() {
        endDate = nil
        pausedRemaining = nil
        justFinished = false
    }

    func startTicking() {
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { TimerModel.shared.check() }
        }
    }

    private func check() {
        guard let e = endDate, Date() >= e else { return }
        endDate = nil
        justFinished = true
        for i in 0..<3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 1.1) { NSSound(named: "Glass")?.play() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            MainActor.assumeIsolated { if !TimerModel.shared.isActive { TimerModel.shared.justFinished = false } }
        }
    }
}

func formatClock(_ s: Double) -> String {
    let v = Int(s.rounded(.up))
    if v >= 3600 { return String(format: "%d:%02d:%02d", v / 3600, (v % 3600) / 60, v % 60) }
    return String(format: "%d:%02d", v / 60, v % 60)
}

// MARK: - Calendrier

@MainActor
final class CalendarModel: ObservableObject {
    static let shared = CalendarModel()
    let store = EKEventStore()
    @Published private(set) var events: [EKEvent] = []
    @Published private(set) var status: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)

    func start() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { _ in
            MainActor.assumeIsolated { CalendarModel.shared.refresh() }
        }
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { CalendarModel.shared.refresh() }
        }
        if Pref.bool("notchCalendar") { request() }
    }

    func request() {
        status = EKEventStore.authorizationStatus(for: .event)
        if status == .notDetermined {
            store.requestFullAccessToEvents { _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { CalendarModel.shared.refresh() } }
            }
        } else if status == .denied || status == .restricted {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
        } else {
            refresh()
        }
    }

    func refresh() {
        status = EKEventStore.authorizationStatus(for: .event)
        guard status == .fullAccess else { events = []; return }
        let now = Date()
        let cal = Calendar.current
        let end = cal.date(byAdding: .day, value: 2, to: cal.startOfDay(for: now))!
        let pred = store.predicateForEvents(withStart: now, end: end, calendars: nil)
        events = Array(store.events(matching: pred)
            .filter { $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
            .prefix(3))
    }
}

// MARK: - ChatGPT (on repère son bouton « Arrêter » via l'accessibilité de macOS)

@MainActor
final class ChatGPTMonitor: ObservableObject {
    static let shared = ChatGPTMonitor()
    @Published private(set) var state: ClaudeState = .idle
    @Published private(set) var trusted = AXIsProcessTrusted()
    private var busy = false
    private var wasWorking = false
    private var doneUntil: Date?
    private var lastLabelLog = Date.distantPast
    private var loggedTrust = false
    static let bundleIDs = ["com.openai.codex", "com.openai.chat"]

    func start() {
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
            MainActor.assumeIsolated { ChatGPTMonitor.shared.scan() }
        }
    }

    func requestTrust() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        trusted = AXIsProcessTrustedWithOptions(opts)
        if !trusted {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
    }

    private func set(_ s: ClaudeState) { if state != s { state = s } }

    private func scan() {
        let t = AXIsProcessTrusted()
        if t != trusted || !loggedTrust { trusted = t; loggedTrust = true; haloLog("ChatGPT : accès Accessibilité = \(t)") }
        guard Pref.bool("notchChatGPT"), trusted, !busy,
              let app = NSWorkspace.shared.runningApplications.first(where: { Self.bundleIDs.contains($0.bundleIdentifier ?? "") })
        else {
            if !busy { apply(found: false, labels: []) }
            return
        }
        busy = true
        let pid = app.processIdentifier
        let collect = app.isActive && Date().timeIntervalSince(lastLabelLog) > 120
        if collect { lastLabelLog = Date() }
        Task.detached {
            let (found, labels) = ChatGPTMonitor.findStopButton(pid: pid, collect: collect)
            await MainActor.run { ChatGPTMonitor.shared.apply(found: found, labels: labels) }
        }
    }

    private func apply(found: Bool, labels: [String]) {
        busy = false
        if !labels.isEmpty { haloLog("ChatGPT, diagnostic : " + labels.prefix(120).joined(separator: " | ")) }
        if found {
            wasWorking = true
            doneUntil = nil
            set(.working)
        } else if wasWorking {
            wasWorking = false
            doneUntil = Date().addingTimeInterval(6)
            set(.done)
        } else if let d = doneUntil {
            if Date() > d { doneUntil = nil; set(.idle) }
        } else {
            set(.idle)
        }
    }

    nonisolated static func findStopButton(pid: pid_t, collect: Bool) -> (Bool, [String]) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        // Les apps « web » (Electron) n'exposent leur arbre qu'à la demande.
        let manual = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let enhanced = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        var wins: CFTypeRef?
        let winErr = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &wins)
        var queue = (wins as? [AXUIElement]) ?? []
        var roles: [String: Int] = [:]
        var i = 0
        var labels: [String] = []
        var found = false
        let keys = ["stop", "arrêter", "arreter", "interrompre"]
        while i < queue.count && i < 5000 {
            let e = queue[i]
            i += 1
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(e, kAXRoleAttribute as CFString, &role)
            if collect { roles[(role as? String) ?? "?", default: 0] += 1 }
            if (role as? String) == (kAXButtonRole as String) {
                var parts: [String] = []
                for a in [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute, kAXIdentifierAttribute] {
                    var v: CFTypeRef?
                    if AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success, let s = v as? String, !s.isEmpty {
                        parts.append(s)
                    }
                }
                let label = parts.joined(separator: " / ")
                if collect, !label.isEmpty { labels.append(label) }
                let l = label.lowercased()
                if keys.contains(where: { l.contains($0) }) {
                    found = true
                    if !collect { return (true, labels) }
                }
            }
            var kids: CFTypeRef?
            if AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &kids) == .success,
               let k = kids as? [AXUIElement] {
                queue.append(contentsOf: k)
            }
        }
        if collect {
            let summary = "fenêtres=\((wins as? [AXUIElement])?.count ?? 0) (err \(winErr.rawValue)) manual=\(manual.rawValue) enhanced=\(enhanced.rawValue) éléments=\(i) rôles=" +
                roles.sorted { $0.value > $1.value }.prefix(12).map { "\($0.key):\($0.value)" }.joined(separator: ",")
            labels.insert(summary, at: 0)
        }
        return (found, labels)
    }
}

// MARK: - Étagère (fichiers glissés sur l'encoche) + AirDrop

@MainActor
final class ShelfModel: ObservableObject {
    static let shared = ShelfModel()
    @Published private(set) var files: [URL] = []

    func add(_ urls: [URL]) { for u in urls where !files.contains(u) { files.append(u) } }
    func remove(_ u: URL) { files.removeAll { $0 == u } }
    func clear() { files.removeAll() }

    func airDrop(_ urls: [URL]? = nil) {
        let items = urls ?? files
        guard !items.isEmpty, let s = NSSharingService(named: .sendViaAirDrop) else { return }
        NSApp.activate(ignoringOtherApps: true)
        s.perform(withItems: items)
    }
}

// MARK: - Encoche : vue

enum NotchTab { case home, shelf }

struct NotchRootView: View {
    @ObservedObject var player = Player.shared
    @ObservedObject var claude = ClaudeMonitor.shared
    @ObservedObject var gpt = ChatGPTMonitor.shared
    @ObservedObject var dl = DownloadMonitor.shared
    @ObservedObject var timer = TimerModel.shared
    @ObservedObject var shelf = ShelfModel.shared
    @ObservedObject var ui = NotchUI.shared
    @ObservedObject var hud = NotchHUD.shared
    @State private var contentSize = CGSize(width: 620, height: 200)
    @State private var dropTargeted = false
    @AppStorage("notchMusic") private var showMusic = true
    @AppStorage("notchClaude") private var showClaude = true
    @AppStorage("notchCalendar") private var showCalendar = true
    @AppStorage("notchTimer") private var showTimer = true
    @AppStorage("notchShelf") private var showShelf = true

    static let claudeOrange = Color(red: 0.85, green: 0.47, blue: 0.34)
    static let width: CGFloat = 620
    static let wingW: CGFloat = 50

    private var music: TrackInfo? { showMusic ? player.track : nil }
    private var claudeOn: Bool { showClaude && claude.state != .idle }
    private var gptOn: Bool { gpt.state != .idle }
    private var timerOn: Bool { showTimer && (timer.isActive || timer.justFinished) }
    private var dlOn: Bool { dl.item != nil }

    enum Wing { case none, claude, gpt, art, spinArt, eq, timer, download, hudLeft, hudRight }

    private var leftWing: Wing {
        if hud.current != nil { return .hudLeft }
        return claudeOn ? .claude : gptOn ? .gpt : dlOn ? .download : music != nil ? .art : .none
    }
    private var rightWing: Wing {
        if hud.current != nil { return .hudRight }
        if timerOn { return .timer }
        if dlOn && leftWing != .download { return .download }
        if music != nil { return leftWing == .art ? .eq : .spinArt }
        return .none
    }
    private var hasWings: Bool { leftWing != .none || rightWing != .none }
    private var compactSize: CGSize {
        CGSize(width: ui.notchW + (hasWings ? 2 * wingWidth : 0), height: ui.notchH)
    }
    /// Les bulles (volume, Concentration) élargissent les ailes, comme la Dynamic Island.
    private var wingWidth: CGFloat { hud.current != nil ? 112 : Self.wingW
    }

    var body: some View {
        let open = ui.expanded
        let size = open ? contentSize : compactSize
        let topR: CGFloat = open ? 14 : (hasWings ? 7 : 0)

        let shape = NotchShape(topR: topR, bottomR: open ? 28 : 11)

        // Une seule forme noire qui grandit ; le contenu vit dedans et se dévoile avec elle
        // (avant, il rétrécissait à part et débordait pendant l'animation).
        ZStack(alignment: .top) {
            Color.black

            HStack(spacing: 0) {
                wing(leftWing).frame(width: wingWidth, height: ui.notchH)
                Spacer(minLength: 0)
                wing(rightWing).frame(width: wingWidth, height: ui.notchH)
            }
            .frame(width: compactSize.width)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { ui.compactW = $0 }
            .opacity(open ? 0 : 1)
            .blur(radius: open ? 4 : 0)
            .animation(.easeOut(duration: open ? 0.12 : 0.25).delay(open ? 0 : 0.12), value: open)

            expandedContent
                .frame(width: Self.width)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { contentSize = $0; ui.contentSize = $0 }
                .opacity(open ? 1 : 0)
                .blur(radius: open ? 0 : 6)
                .animation(.easeOut(duration: open ? 0.28 : 0.12).delay(open ? 0.07 : 0), value: open)
                .allowsHitTesting(open)
                .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { handleDrop($0) }
        }
        .frame(width: size.width + 2 * topR, height: size.height, alignment: .top)
        .clipShape(shape)
        .contentShape(shape)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: open)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: contentSize)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: hasWings)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: hud.current != nil)
    }

    // MARK: Ailes (encoche réduite)

    @ViewBuilder private func wing(_ w: Wing) -> some View {
        switch w {
        case .none: Color.clear
        case .claude: ClaudeBadge(state: claude.state, size: 15)
        case .gpt: GPTBadge(state: gpt.state, size: 15)
        case .art:
            ArtImage(image: player.artwork)
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        case .spinArt:
            SpinningArt(image: player.artwork, playing: player.isPlaying).frame(width: 22, height: 22)
        case .eq:
            Equalizer(playing: player.isPlaying).scaleEffect(0.85)
        case .timer:
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                Text(formatClock(timer.remaining()))
                    .font(.system(size: 12, weight: .bold).monospacedDigit())
                    .foregroundStyle(timer.justFinished ? .orange : .white)
            }
        case .download:
            DownloadRing(progress: dl.item?.progress, finished: dl.item?.finished ?? false)
                .frame(width: 18, height: 18)
        case .hudLeft:
            if let k = hud.current { HUDLeft(kind: k) }
        case .hudRight:
            if let k = hud.current { HUDRight(kind: k) }
        }
    }

    // MARK: Encoche ouverte

    private var expandedContent: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                NotchIconButton(icon: "house.fill", selected: ui.tab == .home) { ui.tab = .home }
                if showShelf {
                    NotchIconButton(icon: "tray.full.fill", selected: ui.tab == .shelf, badge: shelf.files.count) { ui.tab = .shelf }
                }
                Spacer(minLength: ui.notchW + 24)
                if showTimer {
                    NotchIconButton(icon: "timer", selected: ui.showTimerPicker) { ui.showTimerPicker.toggle() }
                }
                NotchIconButton(icon: "gearshape.fill", selected: false) { SettingsWindow.shared.show() }
            }
            .frame(height: ui.notchH)

            if ui.showTimerPicker && showTimer { timerPicker }

            switch ui.tab {
            case .home: homeTab
            case .shelf: shelfTab
            }

            activityRows
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 16)
    }

    private var homeTab: some View {
        HStack(alignment: .top, spacing: 18) {
            Group {
                if let t = music { musicBlock(t) } else { idleBlock }
            }
            .frame(maxWidth: .infinity)
            if showCalendar {
                Rectangle().fill(.white.opacity(0.12)).frame(width: 1, height: 110)
                CalendarBlock().frame(width: 190)
            }
        }
    }

    private func musicBlock(_ t: TrackInfo) -> some View {
        VStack(spacing: 9) {
            HStack(spacing: 12) {
                ArtImage(image: player.artwork)
                    .frame(width: 54, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .onTapGesture { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Music.app")) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    Text(t.artist).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                }
                .lineLimit(1)
                Spacer(minLength: 6)
                Equalizer(playing: player.isPlaying)
            }
            LiveScrubber(duration: t.duration) { player.seek(to: $0) }
            HStack(spacing: 20) {
                IconButton(name: t.favorited ? "star.fill" : "star", size: 14) { player.toggleFavorite() }
                    .opacity(player.canFavorite ? 1 : 0).allowsHitTesting(player.canFavorite)
                IconButton(name: "backward.fill", size: 17) { player.previous() }
                IconButton(name: player.isPlaying ? "pause.fill" : "play.fill", size: 22) { player.togglePlay() }
                IconButton(name: "forward.fill", size: 17) { player.next() }
                IconButton(name: "lock.fill", size: 13) { PowerManager.lockNow() }
            }
            .padding(.top, -6)
        }
    }

    private var idleBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Date(), format: .dateTime.weekday(.wide).day().month(.wide))
                .font(.system(size: 20, weight: .bold))
                .environment(\.locale, Locale(identifier: "fr_FR"))
            Text("Rien en lecture").font(.system(size: 13)).opacity(0.6)
            NotchPillButton(icon: "music.note", text: "Ouvrir Musique") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Music.app"))
            }
            .padding(.top, 4)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var shelfTab: some View {
        VStack(spacing: 10) {
            if shelf.files.isEmpty {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(.white.opacity(dropTargeted ? 0.85 : 0.3))
                    .frame(height: 96)
                    .overlay(
                        VStack(spacing: 6) {
                            Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 22))
                            Text("Glisse des fichiers ici pour les garder sous la main ou les envoyer par AirDrop")
                                .font(.system(size: 12, weight: .medium))
                                .multilineTextAlignment(.center)
                        }
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, 30))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(shelf.files, id: \.self) { FileTile(url: $0) }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: 88)
                .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(dropTargeted ? 0.1 : 0)))
                HStack(spacing: 8) {
                    NotchPillButton(icon: "dot.radiowaves.left.and.right", text: "AirDrop") { shelf.airDrop() }
                    NotchPillButton(icon: "folder", text: "Afficher") {
                        NSWorkspace.shared.activateFileViewerSelecting(shelf.files)
                    }
                    Spacer()
                    NotchPillButton(icon: "trash", text: "Vider") { shelf.clear() }
                }
            }
        }
    }

    private var timerPicker: some View {
        HStack(spacing: 6) {
            Image(systemName: "timer").foregroundStyle(.orange)
            ForEach([1.0, 3, 5, 10, 15, 25, 45, 60], id: \.self) { m in
                Button {
                    timer.start(minutes: m)
                    ui.showTimerPicker = false
                } label: {
                    Text(m >= 60 ? "1 h" : "\(Int(m)) min")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Capsule().fill(.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var activityRows: some View {
        VStack(spacing: 8) {
            if claudeOn {
                ActivityRow { ClaudeBadge(state: claude.state, size: 13) } text: {
                    Text(Self.aiText("Claude", claude.state))
                }
            }
            if gptOn {
                ActivityRow { GPTBadge(state: gpt.state, size: 13) } text: {
                    Text(Self.aiText("ChatGPT", gpt.state))
                }
            }
            if let d = dl.item {
                ActivityRow {
                    Image(systemName: d.finished ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                        .foregroundStyle(d.finished ? .green : .blue)
                } text: {
                    HStack(spacing: 10) {
                        Text(d.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 6)
                        if let p = d.progress, !d.finished {
                            LinearBar(fraction: p).frame(width: 150)
                            Text("\(Int(p * 100)) %").monospacedDigit().frame(width: 40, alignment: .trailing)
                        } else {
                            Text(d.finished ? "Terminé" : ByteCountFormatter.string(fromByteCount: d.bytes, countStyle: .file))
                                .opacity(0.7)
                        }
                        Button {
                            NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads"))
                        } label: { Image(systemName: "folder").opacity(0.7) }
                        .buttonStyle(.plain)
                    }
                }
            }
            if timerOn {
                ActivityRow {
                    Image(systemName: "timer").foregroundStyle(.orange)
                } text: {
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        HStack(spacing: 10) {
                            Text(timer.justFinished ? "Minuteur terminé !" : formatClock(timer.remaining()))
                                .font(.system(size: 15, weight: .bold).monospacedDigit())
                            LinearBar(fraction: timer.total > 0 ? 1 - timer.remaining() / timer.total : 1, color: .orange)
                            if !timer.justFinished {
                                Button { timer.togglePause() } label: {
                                    Image(systemName: timer.isPaused ? "play.fill" : "pause.fill")
                                }.buttonStyle(.plain)
                            }
                            Button { timer.cancel() } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    static func aiText(_ name: String, _ s: ClaudeState) -> String {
        switch s {
        case .working: return "\(name) travaille…"
        case .waiting: return "\(name) attend ta réponse"
        case .done: return "\(name) a terminé"
        case .idle: return ""
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        for p in providers {
            _ = p.loadObject(ofClass: NSURL.self) { obj, _ in
                guard let url = obj as? URL else { return }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        ShelfModel.shared.add([url])
                        NotchUI.shared.tab = .shelf
                    }
                }
            }
        }
        return true
    }
}

// MARK: - Encoche : petits composants

struct GPTBadge: View {
    let state: ClaudeState
    let size: CGFloat
    var body: some View {
        switch state {
        case .working, .waiting:
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                Image(systemName: "sparkle")
                    .font(.system(size: size, weight: .bold))
                    .foregroundStyle(.white)
                    .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 360) * 90))
                    .scaleEffect(0.8 + 0.2 * abs(sin(t * 2.4)))
            }
        case .done:
            Image(systemName: "checkmark.circle.fill").font(.system(size: size, weight: .semibold)).foregroundStyle(.green)
        case .idle:
            EmptyView()
        }
    }
}

struct DownloadRing: View {
    let progress: Double?
    let finished: Bool
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.2), lineWidth: 2.5)
            if finished {
                Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.green)
                Circle().stroke(.green, lineWidth: 2.5)
            } else if let p = progress {
                Circle().trim(from: 0, to: p).stroke(.blue, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.5), value: p)
                Image(systemName: "arrow.down").font(.system(size: 7, weight: .heavy)).foregroundStyle(.white)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                    Circle().trim(from: 0, to: 0.3).stroke(.blue, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 360) * 300))
                }
                Image(systemName: "arrow.down").font(.system(size: 7, weight: .heavy)).foregroundStyle(.white)
            }
        }
    }
}

struct LinearBar: View {
    let fraction: Double
    var color: Color = .white
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18))
                Capsule().fill(color).frame(width: g.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: 5)
        .animation(.linear(duration: 0.5), value: fraction)
    }
}

struct ActivityRow<Icon: View, Content: View>: View {
    @ViewBuilder var icon: Icon
    @ViewBuilder var text: Content
    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 18)
            text
            Spacer(minLength: 0)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white.opacity(0.9))
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.08)))
    }
}

struct NotchIconButton: View {
    let icon: String
    let selected: Bool
    var badge = 0
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(selected || hover ? 1 : 0.6))
                .frame(width: 28, height: 24)
                .background(Capsule().fill(.white.opacity(selected ? 0.18 : (hover ? 0.1 : 0))))
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text("\(badge)").font(.system(size: 8, weight: .bold)).foregroundStyle(.black)
                            .padding(.horizontal, 3).background(Capsule().fill(.white)).offset(x: 3, y: -2)
                    }
                }
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct NotchPillButton: View {
    let icon: String
    let text: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Label(text, systemImage: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Capsule().fill(.white.opacity(hover ? 0.2 : 0.12)))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct FileTile: View {
    let url: URL
    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable().frame(width: 44, height: 44)
            Text(url.lastPathComponent)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(2).multilineTextAlignment(.center)
                .frame(width: 72)
        }
        .padding(4)
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .contextMenu {
            Button("Ouvrir") { NSWorkspace.shared.open(url) }
            Button("Envoyer par AirDrop") { ShelfModel.shared.airDrop([url]) }
            Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Divider()
            Button("Retirer de l'étagère") { ShelfModel.shared.remove(url) }
        }
    }
}

struct CalendarBlock: View {
    @ObservedObject var cal = CalendarModel.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Date(), format: .dateTime.weekday(.wide).day())
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.red.opacity(0.9))
                .environment(\.locale, Locale(identifier: "fr_FR"))
            if cal.status != .fullAccess {
                Text("Autorise le calendrier pour voir tes prochains rendez-vous.")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                NotchPillButton(icon: "calendar", text: "Autoriser") { cal.request() }
            } else if cal.events.isEmpty {
                Text("Rien de prévu aujourd'hui ni demain")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
            } else {
                ForEach(cal.events, id: \.eventIdentifier) { e in
                    HStack(alignment: .top, spacing: 7) {
                        RoundedRectangle(cornerRadius: 1.5).fill(Color(nsColor: e.calendar.color)).frame(width: 3, height: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.title ?? "").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                            Text(Self.when(e)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { cal.refresh() }
    }

    static func when(_ e: EKEvent) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "HH:mm"
        let day = Calendar.current.isDateInToday(e.startDate) ? "" : "Demain "
        if e.isAllDay { return day.isEmpty ? "Toute la journée" : "Demain, toute la journée" }
        return "\(day)\(f.string(from: e.startDate)) – \(f.string(from: e.endDate))"
    }
}

// MARK: - Encoche : fenêtre, survol et glisser-déposer

@MainActor
final class NotchController {
    static let shared = NotchController()
    private var panel: LockPanel?
    private var leftAt: Date?
    private var enteredAt: Date?
    private var lastPressed = false
    private var dragCountAtPress = 0
    private let winSize = CGSize(width: 760, height: 480)

    var enabled: Bool { Pref.bool("notchEnabled") }

    func start() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NotchController.shared.layout() }
        }
        layout()
        Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { _ in
            MainActor.assumeIsolated { NotchController.shared.tick() }
        }
    }

    func layout() {
        guard enabled, !LockController.shared.locked else { panel?.orderOut(nil); return }
        guard let s = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        let ui = NotchUI.shared
        var centerX = s.frame.midX
        if s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            ui.notchW = s.frame.width - l.width - r.width
            ui.notchH = s.safeAreaInsets.top
            centerX = s.frame.minX + l.width + ui.notchW / 2
        } else {
            ui.notchW = 185
            ui.notchH = NSStatusBar.system.thickness + 2
        }
        let frame = NSRect(x: centerX - winSize.width / 2, y: s.frame.maxY - winSize.height,
                           width: winSize.width, height: winSize.height)
        if panel == nil {
            let p = LockPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false
            p.ignoresMouseEvents = true
            p.animationBehavior = .none
            p.contentView = FirstMouseHostingView(rootView: NotchRootView())
            panel = p
        }
        panel?.setFrame(frame, display: true)
        panel?.orderFrontRegardless()
    }

    func setHidden(_ hidden: Bool) {
        if hidden { NotchUI.shared.expanded = false; panel?.orderOut(nil) } else { layout() }
    }

    private func activeRect(margin: CGFloat) -> CGRect? {
        guard let p = panel else { return nil }
        let ui = NotchUI.shared
        let w = ui.expanded ? ui.contentSize.width : max(ui.compactW, ui.notchW)
        let h = ui.expanded ? ui.contentSize.height : ui.notchH
        let f = p.frame
        return CGRect(x: f.midX - w / 2 - margin, y: f.maxY - h - margin, width: w + 2 * margin, height: h + margin)
    }

    private func tick() {
        guard let p = panel, p.isVisible else { return }
        let ui = NotchUI.shared
        let pressed = NSEvent.pressedMouseButtons & 1 != 0
        let dragCount = NSPasteboard(name: .drag).changeCount
        if pressed && !lastPressed { dragCountAtPress = dragCount }
        lastPressed = pressed
        let dragging = pressed && dragCount != dragCountAtPress

        let margin: CGFloat = dragging ? 40 : (ui.expanded ? 14 : 4)
        guard let r = activeRect(margin: margin) else { return }
        let inside = r.contains(NSEvent.mouseLocation)

        if inside {
            leftAt = nil
            if enteredAt == nil { enteredAt = Date() }
            if !ui.expanded, dragging || Date().timeIntervalSince(enteredAt!) > 0.12 {
                if dragging && Pref.bool("notchShelf") { ui.tab = .shelf }
                ui.expanded = true
            }
        } else {
            enteredAt = nil
            if ui.expanded {
                if leftAt == nil { leftAt = Date() }
                if let l = leftAt, Date().timeIntervalSince(l) > 0.3 {
                    ui.expanded = false
                    ui.showTimerPicker = false
                    leftAt = nil
                }
            }
        }
        if p.ignoresMouseEvents == inside { p.ignoresMouseEvents = !inside }
    }
}

// MARK: - Panneau de réglages en verre

@MainActor
final class SettingsWindow {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 740),
                             styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.title = "Halo"
            w.contentView = NSHostingView(rootView: SettingsView())
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    var popover = false
    @ObservedObject var player = Player.shared
    @ObservedObject var cal = CalendarModel.shared
    @ObservedObject var gpt = ChatGPTMonitor.shared
    @AppStorage("autoLock") private var autoLock = true
    @AppStorage("keepAwake") private var keepAwake = true
    @AppStorage("motionArtwork") private var motionArtwork = true
    @AppStorage("notchVolume") private var notchVolume = true
    @AppStorage("notchFocus") private var notchFocus = true
    @AppStorage("delayMinutes") private var delay = 2.0
    @AppStorage("cardOffset") private var cardOffset = 0.0
    @AppStorage("notchEnabled") private var notchEnabled = true
    @AppStorage("notchMusic") private var notchMusic = true
    @AppStorage("notchClaude") private var notchClaude = true
    @AppStorage("notchChatGPT") private var notchChatGPT = true
    @AppStorage("notchDownloads") private var notchDownloads = true
    @AppStorage("notchCalendar") private var notchCalendar = true
    @AppStorage("notchTimer") private var notchTimer = true
    @AppStorage("notchShelf") private var notchShelf = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        ZStack {
            AnimatedBackground(blurred: player.blurredArtwork, palette: player.palette)
            Color.black.opacity(0.12)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    header
                    UpdateCard()
                    nowPlaying
                    lockSection
                    notchSection
                    permissionsSection
                    generalSection
                }
                .padding(.horizontal, popover ? 14 : 22)
                .padding(.top, popover ? 14 : 38)
                .padding(.bottom, 20)
            }
        }
        .frame(width: popover ? 380 : 520, height: popover ? 620 : 740)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "music.note.tv")
                .font(.system(size: 24, weight: .semibold))
                .frame(width: 52, height: 52)
                .haloGlass(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("Halo").font(.system(size: 28, weight: .bold, design: .rounded))
                Text("Ton écran verrouillé et ton encoche").font(.system(size: 13)).opacity(0.75)
            }
            Spacer()
        }
    }

    @ViewBuilder private var nowPlaying: some View {
        GlassCard {
            if let t = player.track {
                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        ArtImage(image: player.artwork)
                            .frame(width: 60, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title).font(.system(size: 15, weight: .semibold))
                            Text(t.artist).font(.system(size: 13)).opacity(0.7)
                        }
                        .lineLimit(1)
                        Spacer()
                        Equalizer(playing: player.isPlaying)
                    }
                    LiveScrubber(duration: t.duration) { player.seek(to: $0) }
                    HStack {
                        IconButton(name: t.favorited ? "star.fill" : "star", size: 15) { player.toggleFavorite() }
                    .opacity(player.canFavorite ? 1 : 0).allowsHitTesting(player.canFavorite)
                        Spacer()
                        IconButton(name: "backward.fill", size: 18) { player.previous() }
                        Spacer()
                        IconButton(name: player.isPlaying ? "pause.fill" : "play.fill", size: 24) { player.togglePlay() }
                        Spacer()
                        IconButton(name: "forward.fill", size: 18) { player.next() }
                        Spacer()
                        IconButton(name: "lock.fill", size: 15) { PowerManager.lockNow() }
                    }
                }
            } else {
                HStack {
                    Image(systemName: "music.note").font(.system(size: 20))
                    Text("Rien en lecture dans Musique ou Spotify").font(.system(size: 14, weight: .medium))
                    Spacer()
                    Button("Ouvrir Musique") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Music.app")) }
                        .buttonStyle(.glass)
                }
            }
        }
    }

    private var lockSection: some View {
        GlassCard(title: "Écran verrouillé", icon: "lock.fill") {
            SettingRow(icon: "lock.rotation", color: .blue, title: "Verrouiller tout seul pendant la musique",
                       subtitle: "Le Mac se verrouille quand tu ne le touches plus", isOn: $autoLock)
            ChipPicker(selection: $delay, options: [(0.5, "30 s"), (1, "1 min"), (2, "2 min"), (5, "5 min"), (10, "10 min")])
                .disabled(!autoLock).opacity(autoLock ? 1 : 0.45)
            SettingRow(icon: "sun.max.fill", color: .orange, title: "Écran allumé pendant la musique", isOn: $keepAwake)
            SettingRow(icon: "play.square.stack.fill", color: .purple, title: "Pochettes animées", isOn: $motionArtwork)
            HStack {
                Text("Position de la carte").font(.system(size: 13, weight: .medium))
                Spacer()
                ChipPicker(selection: $cardOffset, options: [(-0.08, "Haut"), (0, "Milieu"), (0.05, "Bas")])
            }
            Button {
                PowerManager.lockNow()
            } label: {
                Label("Verrouiller maintenant", systemImage: "lock.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
        }
    }

    private var notchSection: some View {
        GlassCard(title: "Encoche", icon: "rectangle.topthird.inset.filled") {
            SettingRow(icon: "power", color: .gray, title: "Afficher l'encoche Halo", isOn: $notchEnabled)
                .onChange(of: notchEnabled) { _, _ in NotchController.shared.layout() }
            Group {
                SettingRow(icon: "music.note", color: .pink, title: "Musique", isOn: $notchMusic)
                SettingRow(icon: "speaker.wave.2.fill", color: .gray, title: "Volume et silence", isOn: $notchVolume)
                SettingRow(icon: "moon.fill", color: .indigo, title: "Mode Concentration", subtitle: "Quand un mode est activé (accès Accessibilité)", isOn: $notchFocus)
                SettingRow(icon: "asterisk", color: NotchRootView.claudeOrange, title: "Claude", subtitle: "Quand Claude travaille ou a fini", isOn: $notchClaude)
                SettingRow(icon: "sparkle", color: .teal, title: "ChatGPT", subtitle: "Quand ChatGPT répond (accès Accessibilité)", isOn: $notchChatGPT)
                    .onChange(of: notchChatGPT) { _, on in if on && !gpt.trusted { gpt.requestTrust() } }
                SettingRow(icon: "arrow.down.circle.fill", color: .blue, title: "Téléchargements", subtitle: "Progression des fichiers en cours", isOn: $notchDownloads)
                SettingRow(icon: "calendar", color: .red, title: "Calendrier", subtitle: "Tes prochains rendez-vous", isOn: $notchCalendar)
                    .onChange(of: notchCalendar) { _, on in if on { cal.request() } }
                SettingRow(icon: "timer", color: .orange, title: "Minuteur", isOn: $notchTimer)
                SettingRow(icon: "tray.full.fill", color: .indigo, title: "Étagère et AirDrop", subtitle: "Glisse un fichier sur l'encoche", isOn: $notchShelf)
            }
            .disabled(!notchEnabled).opacity(notchEnabled ? 1 : 0.45)
        }
    }

    private var permissionsSection: some View {
        GlassCard(title: "Autorisations", icon: "checkmark.shield.fill") {
            PermissionRow(icon: "music.note", title: "Contrôler Musique", granted: player.permission == .granted) {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            }
            PermissionRow(icon: "calendar", title: "Calendrier", granted: cal.status == .fullAccess) { cal.request() }
            PermissionRow(icon: "accessibility", title: "Accessibilité (pour ChatGPT)", granted: gpt.trusted) { gpt.requestTrust() }
        }
    }

    private var generalSection: some View {
        GlassCard(title: "Général", icon: "gearshape.fill") {
            SettingRow(icon: "power.circle.fill", color: .green, title: "Ouvrir au démarrage du Mac", isOn: Binding(
                get: { launchAtLogin },
                set: { on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch { haloLog("Démarrage auto : \(error)") }
                    launchAtLogin = SMAppService.mainApp.status == .enabled
                }))
            VersionRow()
            HStack(spacing: 8) {
                Button {
                    NSWorkspace.shared.open(URL(string: "https://rayanmh26.github.io/Halo/#don")!)
                } label: {
                    Label("Faire un don", systemImage: "heart.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(.pink)
                Button {
                    NSWorkspace.shared.open(URL(string: "https://rayanmh26.github.io/Halo/#avis")!)
                } label: {
                    Label("Donner mon avis", systemImage: "bubble.left.and.text.bubble.right.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
            }
            HStack {
                Spacer()
                Button("Quitter Halo") { NSApp.terminate(nil) }.buttonStyle(.glass)
            }
        }
    }
}

struct GlassCard<Content: View>: View {
    var title: String? = nil
    var icon: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Label(title, systemImage: icon ?? "circle")
                    .font(.system(size: 12, weight: .bold))
                    .textCase(.uppercase)
                    .opacity(0.75)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .haloGlass(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct SettingRow: View {
    let icon: String
    let color: Color
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color.gradient))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let subtitle { Text(subtitle).font(.system(size: 11)).opacity(0.6) }
            }
            Spacer()
            Toggle("", isOn: $isOn).toggleStyle(.switch).labelsHidden().tint(color)
        }
    }
}

struct PermissionRow: View {
    let icon: String
    let title: String
    let granted: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 22)
            Text(title).font(.system(size: 13, weight: .medium))
            Spacer()
            if granted {
                Label("Autorisé", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.green)
            } else {
                Button("Autoriser", action: action).buttonStyle(.glass)
            }
        }
    }
}

struct ChipPicker: View {
    @Binding var selection: Double
    let options: [(Double, String)]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.0) { value, label in
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { selection = value }
                } label: {
                    Text(label).font(.system(size: 12, weight: .semibold)).padding(.horizontal, 4)
                }
                .buttonStyle(GlassChipStyle(selected: abs(selection - value) < 0.001))
            }
        }
    }
}

struct GlassChipStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 10).padding(.vertical, 6)
            .foregroundStyle(.white.opacity(selected ? 1 : 0.7))
            .background(Capsule().fill(.white.opacity(selected ? 0.32 : 0)))
            .haloGlass(Capsule(), tint: selected ? .white.opacity(0.3) : .white.opacity(0.02))
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
    }
}
