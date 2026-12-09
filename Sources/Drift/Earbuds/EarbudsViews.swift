import SwiftUI

// The Earbuds tool in the notch. No @State anywhere (see Components.swift): drag state lives in the model.

struct EarbudsTool: View {
    @ObservedObject var earbuds: EarbudsModel
    let openSettings: () -> Void

    var body: some View {
        Group {
            if let product = earbuds.product {
                if earbuds.isReady {
                    connected(product)
                } else {
                    offline(product)
                }
            } else {
                MessageView(icon: "airpodspro", title: "Control your earbuds",
                            subtitle: "Switch noise cancelling and see battery for AirPods and Soundcore, from the notch or a hotkey.",
                            actionTitle: "Choose earbuds", action: openSettings)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: Connected

    private func connected(_ product: EarbudsProduct) -> some View {
        let s = earbuds.snapshot
        let mode = s.mode
        return VStack(spacing: 10) {
            header(product)
            if product.canSwitchModes {
                ModePicker(modes: product.modes, selected: mode) { earbuds.set($0) }
                options(product, mode: mode, snapshot: s)
            } else {
                Text("This model has no noise control, so Drift shows its battery only.")
                    .font(.system(size: 11)).foregroundColor(.dim)
                    .frame(maxWidth: .infinity, minHeight: 62)
            }
            if s.hasBattery { batteries(s) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private func header(_ product: EarbudsProduct) -> some View {
        HStack(spacing: 10) {
            Image(systemName: product.symbol)
                .font(.system(size: 14, weight: .medium)).foregroundColor(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.white.opacity(0.1)))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(earbuds.deviceName.isEmpty ? product.name : earbuds.deviceName)
                        .font(.system(size: 13, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                    if product.beta { BetaTag() }
                }
                HStack(spacing: 5) {
                    Circle().fill(Color.green).frame(width: 6, height: 6)
                    Text(earbuds.snapshot.firmware.map { "Connected · firmware \($0)" } ?? "Connected")
                        .font(.system(size: 10.5)).foregroundColor(.dim)
                }
            }
            Spacer(minLength: 0)
            IconButton(systemName: "arrow.clockwise", size: 12, color: .white.opacity(0.7), help: "Refresh") {
                earbuds.reconnect()
            }
        }
    }

    /// Fixed height for Soundcore (its extra controls come and go) so the panel doesn't jump between modes.
    @ViewBuilder
    private func options(_ product: EarbudsProduct, mode: ListeningMode?, snapshot s: EarbudsSnapshot) -> some View {
        if let m = s.soundcore, mode == .noiseCancelling {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(SoundcoreNCType.allCases) { t in
                        Chip(title: t.title, on: m.ncType == t) { earbuds.setNC(type: t) }
                    }
                    Spacer(minLength: 0)
                }
                if m.ncType == .manual { strength(m, accent: ListeningMode.noiseCancelling.accent) }
            }
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
        } else if let m = s.soundcore, mode == .transparency {
            HStack(spacing: 6) {
                ForEach(SoundcoreTransparency.allCases) { t in
                    Chip(title: t.title, on: m.transparency == t) { earbuds.setTransparency(t) }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
        } else {
            Text(mode?.blurb ?? "Reading your earbuds…")
                .font(.system(size: 11.5)).foregroundColor(.dim)
                .frame(maxWidth: .infinity, minHeight: s.soundcore == nil ? 22 : 76, alignment: .topLeading)
        }
    }

    private func strength(_ m: SoundcoreModes, accent: Color) -> some View {
        let shown = earbuds.dragStrength ?? m.manualStrength
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Strength").font(.system(size: 11, weight: .medium)).foregroundColor(.dim)
                Spacer()
                Text("\(shown) of 5").font(.system(size: 11, weight: .semibold)).foregroundColor(accent)
            }
            LevelBar(level: shown, accent: accent,
                     onDrag: { earbuds.dragStrength = $0 },
                     onCommit: { l in
                         earbuds.dragStrength = nil
                         if l != m.manualStrength { earbuds.setManual(strength: l) }
                     })
        }
    }

    private func batteries(_ s: EarbudsSnapshot) -> some View {
        HStack(spacing: 14) {
            if let l = s.left { BatteryGauge(label: s.right == nil ? "Battery" : "Left", percent: l, charging: s.leftCharging) }
            if let r = s.right { BatteryGauge(label: "Right", percent: r, charging: s.rightCharging) }
            if let c = s.caseLevel { BatteryGauge(label: "Case", percent: c, charging: s.caseCharging) }
        }
        .padding(.horizontal, 4)
    }

    // MARK: Not connected

    private func offline(_ product: EarbudsProduct) -> some View {
        VStack(spacing: 6) {
            Image(systemName: product.symbol).font(.system(size: 26, weight: .light)).foregroundColor(.white.opacity(0.35))
            Text(headline(product)).font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
            Text(hint).font(.system(size: 11)).foregroundColor(.dim).multilineTextAlignment(.center)
            if earbuds.phase == .connecting {
                ProgressView().controlSize(.small).padding(.top, 8)
            } else {
                HStack(spacing: 8) {
                    PillButton(title: "Try again", icon: "arrow.clockwise") { earbuds.reconnect() }
                    Button(action: openSettings) {
                        Text("Settings").font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                    }
                    .buttonStyle(PressStyle())
                }
                .padding(.top, 8)
            }
        }
        .padding(.horizontal, 30)
        .padding(.top, 14)
    }

    private func headline(_ product: EarbudsProduct) -> String {
        switch earbuds.phase {
        case .connecting: return "Connecting to \(product.name)…"
        case .failed: return "Couldn't reach \(product.name)"
        default: return "\(product.name) isn't connected"
        }
    }

    private var hint: String {
        switch earbuds.phase {
        case .failed(let m): return m
        case .connecting: return "Opening the control channel."
        default: return "Take them out of the case and connect them to this Mac in Bluetooth settings. Drift picks them up on its own."
        }
    }
}

struct BetaTag: View {
    var body: some View {
        Text("BETA")
            .font(.system(size: 8, weight: .bold)).foregroundColor(.white.opacity(0.7))
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(Capsule().stroke(Color.white.opacity(0.35), lineWidth: 0.8))
            .help("Built from the published protocol and not yet confirmed on every device. Tell us if something's off.")
    }
}

// MARK: - Mode picker

/// One tile per mode. A single coloured highlight slides between them, so there is no namespace or @State.
struct ModePicker: View {
    let modes: [ListeningMode]
    let selected: ListeningMode?
    let onSelect: (ListeningMode) -> Void
    private let gap: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let n = CGFloat(max(modes.count, 1))
            let w = (geo.size.width - gap * (n - 1)) / n
            ZStack(alignment: .topLeading) {
                HStack(spacing: gap) {
                    ForEach(modes) { _ in
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.08))
                    }
                }
                if let sel = selected, let i = modes.firstIndex(of: sel) {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(sel.accent.gradient)
                        .shadow(color: sel.accent.opacity(0.45), radius: 8, y: 3)
                        .frame(width: w)
                        .offset(x: CGFloat(i) * (w + gap))
                }
                HStack(spacing: gap) {
                    ForEach(modes) { m in
                        Button { onSelect(m) } label: {
                            VStack(spacing: 6) {
                                Image(systemName: m.symbol).font(.system(size: 18, weight: .medium))
                                Text(m.title).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .foregroundColor(m == selected ? .white : .white.opacity(0.7))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle())
                    }
                }
            }
            .animation(Anim.tab, value: selected)
        }
        .frame(height: 62)
    }
}

// MARK: - Strength bars and battery

/// Five rising bars, like a signal meter. Tap or drag; commits once on release.
struct LevelBar: View {
    let level: Int
    let accent: Color
    let onDrag: (Int) -> Void
    let onCommit: (Int) -> Void

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(1...5, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(i <= level ? accent : Color.white.opacity(0.14))
                        .frame(height: 8 + CGFloat(i) * 4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { onDrag(Self.level(at: $0.location.x, width: geo.size.width)) }
                    .onEnded { onCommit(Self.level(at: $0.location.x, width: geo.size.width)) }
            )
        }
        .frame(height: 28)
        .animation(.easeOut(duration: 0.12), value: level)
    }

    static func level(at x: CGFloat, width: CGFloat) -> Int {
        min(max(Int((x / max(width, 1)) * 5) + 1, 1), 5)
    }
}

/// Label and percent over a thin capsule. Red when low, green while charging.
struct BatteryGauge: View {
    let label: String
    let percent: Int
    let charging: Bool

    private var fill: Color { charging ? .green : (percent <= 20 ? .red : Color.white.opacity(0.85)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                Text(label).font(.system(size: 11, weight: .medium)).foregroundColor(.dim)
                Spacer(minLength: 2)
                if charging { Image(systemName: "bolt.fill").font(.system(size: 9)).foregroundColor(.green) }
                Text("\(percent)%").font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundColor(.white)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.14))
                    Capsule().fill(fill).frame(width: geo.size.width * CGFloat(min(max(percent, 0), 100)) / 100)
                }
            }
            .frame(height: 4)
        }
        .frame(maxWidth: .infinity)
    }
}
