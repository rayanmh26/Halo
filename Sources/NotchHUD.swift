// Halo — bulles éphémères de l'encoche, comme sur iPhone :
// volume / silence (CoreAudio) et mode Concentration (icône de la barre des menus, via Accessibilité).

import SwiftUI
import AppKit
import CoreAudio
import AudioToolbox

// MARK: - Ce que l'encoche affiche un instant

@MainActor
final class NotchHUD: ObservableObject {
    static let shared = NotchHUD()

    enum Kind: Equatable {
        case volume(level: Float, muted: Bool)
        case focus(name: String, on: Bool)
    }

    @Published private(set) var current: Kind?
    private var hideTask: Task<Void, Never>?

    func show(_ k: Kind, seconds: Double = 1.8) {
        current = k
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            NotchHUD.shared.current = nil
        }
    }
}

// MARK: - Volume et silence

@MainActor
final class VolumeMonitor {
    static let shared = VolumeMonitor()
    private var watched = Set<AudioObjectID>()
    private var lastLevel: Float?
    private var lastMuted: Bool?
    private let startedAt = Date()

    func start() {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) { _, _ in
            MainActor.assumeIsolated { VolumeMonitor.shared.watchDefault(announce: false) }
        }
        watchDefault(announce: false)
    }

    private var defaultDevice: AudioObjectID {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return id
    }

    private func watchDefault(announce: Bool) {
        let dev = defaultDevice
        guard dev != kAudioObjectUnknown else { return }
        if !watched.contains(dev) {
            watched.insert(dev)
            for sel in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
                var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioDevicePropertyScopeOutput,
                                                      mElement: kAudioObjectPropertyElementMain)
                AudioObjectAddPropertyListenerBlock(dev, &addr, .main) { _, _ in
                    MainActor.assumeIsolated { VolumeMonitor.shared.changed(on: dev) }
                }
            }
        }
        // Changer de sortie (casque, AirPods…) ne doit pas afficher la bulle : on note juste le niveau.
        lastLevel = read(dev).level
        lastMuted = read(dev).muted
    }

    private func read(_ dev: AudioObjectID) -> (level: Float?, muted: Bool) {
        var level: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                              mScope: kAudioDevicePropertyScopeOutput,
                                              mElement: kAudioObjectPropertyElementMain)
        let okLevel = AudioObjectHasProperty(dev, &addr) &&
            AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &level) == noErr
        var mute: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        addr.mSelector = kAudioDevicePropertyMute
        let okMute = AudioObjectHasProperty(dev, &addr) &&
            AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &mute) == noErr
        return (okLevel ? level : nil, okMute && mute != 0)
    }

    private func changed(on dev: AudioObjectID) {
        guard dev == defaultDevice else { return }
        let (level, muted) = read(dev)
        defer { lastLevel = level; lastMuted = muted }
        guard Date().timeIntervalSince(startedAt) > 2, Pref.bool("notchVolume") else { return }
        guard level != lastLevel || muted != lastMuted else { return }
        NotchHUD.shared.show(.volume(level: level ?? 0, muted: muted))
    }
}

// MARK: - Mode Concentration

/// macOS ne donne pas l'état de Concentration aux apps ordinaires. Mais quand un mode est actif,
/// son icône apparaît dans la barre des menus (réglage par défaut « Quand actif ») : on la lit
/// avec l'accès Accessibilité, celui déjà demandé pour l'indicateur ChatGPT.
@MainActor
final class FocusMonitor {
    static let shared = FocusMonitor()
    private var lastName: String??          // nil = pas encore lu
    private var busy = false
    private var loggedExtras = false

    func start() {
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { FocusMonitor.shared.tick() }
        }
    }

    private func tick() {
        guard Pref.bool("notchFocus"), AXIsProcessTrusted(), !busy,
              let cc = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter").first
        else { return }
        busy = true
        let pid = cc.processIdentifier
        let log = !loggedExtras
        loggedExtras = true
        Task.detached {
            let (name, extras) = FocusMonitor.read(pid: pid)
            await MainActor.run {
                if log { haloLog("Concentration, éléments de la barre des menus : " + extras.joined(separator: " | ")) }
                FocusMonitor.shared.apply(name)
            }
        }
    }

    private func apply(_ name: String?) {
        busy = false
        defer { lastName = .some(name) }
        guard let previous = lastName else { return }   // premier passage : pas de bulle au démarrage
        guard previous != name else { return }
        if let name {
            haloLog("Concentration activée : \(name)")
            NotchHUD.shared.show(.focus(name: name, on: true), seconds: 2.4)
        } else {
            haloLog("Concentration désactivée")
            NotchHUD.shared.show(.focus(name: previous ?? "Concentration", on: false), seconds: 2.4)
        }
    }

    /// Nom du mode actif (ou nil), et la liste des icônes vues, pour le diagnostic.
    nonisolated static func read(pid: pid_t) -> (String?, [String]) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.4)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &bar) == .success,
              let bar else { return (nil, []) }
        var kids: CFTypeRef?
        AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids)
        var seen: [String] = []
        var found: String?
        for item in (kids as? [AXUIElement]) ?? [] {
            func str(_ a: String) -> String {
                var v: CFTypeRef?
                AXUIElementCopyAttributeValue(item, a as CFString, &v)
                return (v as? String) ?? ""
            }
            let ident = str(kAXIdentifierAttribute)
            let desc = str(kAXDescriptionAttribute)
            let title = str(kAXTitleAttribute)
            seen.append("\(ident) « \(desc.isEmpty ? title : desc) »")
            if ident.lowercased().contains("focus") {
                let label = [desc, title].first { !$0.isEmpty } ?? "Concentration"
                found = label
            }
        }
        return (found, seen)
    }

    /// Une icône par mode courant, comme sur iPhone.
    static func symbol(for name: String) -> String {
        let n = name.lowercased()
        let map: [([String], String)] = [
            (["sommeil", "dormir", "sleep"], "bed.double.fill"),
            (["travail", "work"], "briefcase.fill"),
            (["personnel", "personal"], "person.fill"),
            (["conduite", "driving"], "car.fill"),
            (["lecture", "reading"], "book.fill"),
            (["sport", "fitness", "forme"], "figure.run"),
            (["jeu", "gaming"], "gamecontroller.fill"),
            (["pleine conscience", "mindfulness"], "wind"),
        ]
        return map.first { keys, _ in keys.contains { n.contains($0) } }?.1 ?? "moon.fill"
    }
}

// MARK: - Vues des bulles (dans les « ailes » de l'encoche)

struct HUDLeft: View {
    let kind: NotchHUD.Kind
    var body: some View {
        switch kind {
        case .volume(let level, let muted):
            Image(systemName: VolumeSymbol.name(level: level, muted: muted))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 14)
        case .focus(let name, let on):
            HStack(spacing: 6) {
                Image(systemName: FocusMonitor.symbol(for: name))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(on ? Color(red: 0.55, green: 0.45, blue: 1) : .white.opacity(0.5))
                Text(name)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)
        }
    }
}

struct HUDRight: View {
    let kind: NotchHUD.Kind
    var body: some View {
        switch kind {
        case .volume(let level, let muted):
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22))
                    Capsule().fill(muted ? .white.opacity(0.45) : .white)
                        .frame(width: g.size.width * CGFloat(muted ? 0 : max(0, min(1, level))))
                }
            }
            .frame(height: 5)
            .padding(.horizontal, 14)
            .animation(.spring(response: 0.25, dampingFraction: 0.9), value: level)
            .animation(.easeOut(duration: 0.2), value: muted)
        case .focus(_, let on):
            Text(on ? "Activé" : "Désactivé")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(on ? Color(red: 0.55, green: 0.45, blue: 1) : .white.opacity(0.6))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 14)
        }
    }
}

enum VolumeSymbol {
    static func name(level: Float, muted: Bool) -> String {
        if muted || level <= 0.001 { return "speaker.slash.fill" }
        if level < 0.34 { return "speaker.wave.1.fill" }
        if level < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }
}
