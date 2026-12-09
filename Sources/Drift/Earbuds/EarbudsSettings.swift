import SwiftUI

/// Settings → Earbuds: pick a product, pick the Bluetooth device, see the hotkeys, or ask for a new product.
struct EarbudsSettings: View {
    @ObservedObject var earbuds: EarbudsModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            current
            Section("Choose your product") {
                NativeSettingsField(text: earbuds.productQuery, placeholder: "Search: AirPods Pro, Soundcore…", search: true,
                                    onChange: { earbuds.productQuery = $0 })
                    .frame(height: 24)
                catalog
            }
            if let p = earbuds.product {
                device(p)
                if p.canSwitchModes { shortcuts(p) }
            }
            request
        }
        .formStyle(.grouped)
    }

    // MARK: Current

    @ViewBuilder
    private var current: some View {
        Section {
            if let p = earbuds.product {
                HStack(spacing: 12) {
                    Image(systemName: p.symbol).font(.system(size: 22)).foregroundColor(.accentColor).frame(width: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name).font(.headline)
                        HStack(spacing: 5) {
                            Circle().fill(earbuds.isReady ? Color.green : Color.orange).frame(width: 7, height: 7)
                            Text(earbuds.statusText).font(.caption).foregroundColor(.secondary)
                        }
                    }
                    Spacer()
                    Button("Reconnect") { earbuds.reconnect() }
                    Button("Remove") { earbuds.select(product: nil) }
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "airpodspro").font(.system(size: 26)).foregroundColor(.accentColor)
                    Text("No earbuds yet").font(.headline)
                    Text("Pick yours below. Drift will switch noise cancelling and show battery from the notch and from hotkeys.")
                        .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
            }
        } header: {
            Text("Your earbuds")
        }
    }

    // MARK: Catalog

    @ViewBuilder
    private var catalog: some View {
        let results = EarbudsProduct.search(earbuds.productQuery)
        if results.isEmpty {
            VStack(spacing: 6) {
                Text("No match for “\(earbuds.productQuery)”").font(.callout)
                Button("Request it") { earbuds.requestText = earbuds.productQuery }
                    .buttonStyle(.borderless)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 8)
        } else {
            ForEach(EarbudsBrand.allCases) { brand in
                let items = results.filter { $0.brand == brand }
                if !items.isEmpty {
                    Text(brand.rawValue).font(.caption).foregroundColor(.secondary).padding(.top, 4)
                    ForEach(items) { row($0) }
                }
            }
        }
    }

    private func row(_ p: EarbudsProduct) -> some View {
        let on = p.id == settings.earbudsProductID
        return Button { earbuds.select(product: p.id) } label: {
            HStack(spacing: 10) {
                Image(systemName: p.symbol).font(.system(size: 15)).frame(width: 24)
                    .foregroundColor(on ? .accentColor : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(p.name)
                        if p.beta {
                            Text("BETA").font(.system(size: 8, weight: .bold)).foregroundColor(.secondary)
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .overlay(Capsule().stroke(Color.secondary.opacity(0.5), lineWidth: 0.8))
                        }
                    }
                    Text(p.summary).font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer()
                if on { Image(systemName: "checkmark.circle.fill").foregroundColor(.accentColor) }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(on ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Device and shortcuts

    private func device(_ p: EarbudsProduct) -> some View {
        Section("Bluetooth device") {
            Picker("Use", selection: Binding(
                get: { settings.earbudsDeviceAddress ?? "" },
                set: { earbuds.select(deviceAddress: $0.isEmpty ? nil : $0) }
            )) {
                Text("Automatic").tag("")
                ForEach(earbuds.paired) { Text($0.name).tag($0.address) }
            }
            HStack {
                Text("Automatic picks the paired device named like your product.")
                    .font(.caption).foregroundColor(.secondary)
                Spacer()
                Button("Refresh list") { earbuds.refreshPaired() }.buttonStyle(.borderless)
            }
            Text("The earbuds need to be connected to this Mac, not only paired. Drift never connects or pairs them itself. The first time, macOS asks to allow Bluetooth.")
                .font(.caption).foregroundColor(.secondary)
        }
    }

    private func shortcuts(_ p: EarbudsProduct) -> some View {
        Section("Shortcuts") {
            ForEach(EarbudsHotkey.all, id: \.self) { k in
                if case .mode(let m) = k, !p.modes.contains(m) { EmptyView() } else {
                    LabeledContent(k.title, value: k.label)
                }
            }
            Text("They only work while earbuds that support them are selected, so the keys stay free for other apps otherwise.")
                .font(.caption).foregroundColor(.secondary)
        }
    }

    // MARK: Request

    private var request: some View {
        Section("Not in the list?") {
            NativeSettingsField(text: earbuds.requestText, placeholder: "Brand and model, e.g. Sony WF-1000XM5",
                                onChange: { earbuds.requestText = $0 },
                                onSubmit: { earbuds.sendRequest() })
                .frame(height: 22)
            HStack {
                Text("Opens a pre-filled GitHub issue in your browser. You read it and press Submit, so nothing is sent without you.")
                    .font(.caption).foregroundColor(.secondary)
                Spacer(minLength: 8)
                Button("Request on GitHub…") { earbuds.sendRequest() }
                    .disabled(earbuds.requestURL == nil)
            }
        }
    }
}
