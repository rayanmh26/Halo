// Dessine l'icône de Halo (1024 × 1024) : fond violet-rose, anneau blanc doux avec un petit point lumineux.
// Utilisation : swift MakeIcon.swift <sortie.png>

import SwiftUI
import AppKit

struct HaloIcon: View {
    var body: some View {
        ZStack {
            // Fond : carré arrondi façon macOS, dégradé violet → rose
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.55, green: 0.36, blue: 1.00),
                                              Color(red: 0.86, green: 0.34, blue: 0.86),
                                              Color(red: 1.00, green: 0.45, blue: 0.62)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(
                    // léger éclat en haut à gauche
                    RoundedRectangle(cornerRadius: 185, style: .continuous)
                        .fill(RadialGradient(colors: [.white.opacity(0.28), .clear],
                                             center: UnitPoint(x: 0.25, y: 0.15), startRadius: 0, endRadius: 600)))
                .frame(width: 824, height: 824)
                .shadow(color: .black.opacity(0.28), radius: 22, y: 12)

            // L'anneau blanc, doux et légèrement dégradé
            Circle()
                .trim(from: 0.085, to: 0.915)
                .stroke(LinearGradient(colors: [.white, Color(red: 0.93, green: 0.90, blue: 1.0)],
                                       startPoint: .top, endPoint: .bottom),
                        style: StrokeStyle(lineWidth: 78, lineCap: .round))
                .rotationEffect(.degrees(-45))
                .frame(width: 400, height: 400)
                .shadow(color: Color(red: 0.35, green: 0.10, blue: 0.55).opacity(0.35), radius: 26, y: 14)

            // Petit point lumineux posé sur l'anneau, en haut à droite
            Circle()
                .fill(.white)
                .frame(width: 78, height: 78)
                .shadow(color: .white.opacity(0.8), radius: 18)
                .offset(x: 200 * cos(-.pi / 4), y: 200 * sin(-.pi / 4))
        }
        .frame(width: 1024, height: 1024)
    }
}

@MainActor
func render() {
    let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
    let r = ImageRenderer(content: HaloIcon())
    r.scale = 1
    guard let cg = r.cgImage else { print("échec du rendu"); exit(1) }
    let rep = NSBitmapImageRep(cgImage: cg)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
    print("OK", out)
}

MainActor.assumeIsolated { render() }
