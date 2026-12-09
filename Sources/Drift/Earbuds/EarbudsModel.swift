import SwiftUI
import IOBluetooth

/// Owns the connection to the user's earbuds and everything the UI shows about them.
/// Nothing touches Bluetooth until the user picks a product in Settings, so there is no permission
/// prompt for people who don't use this.
@MainActor
final class EarbudsModel: ObservableObject {
    enum Phase: Equatable {
        case noProduct
        case waiting            // the buds aren't connected to this Mac
        case connecting
        case ready
        case failed(String)
    }

    @Published private(set) var phase: Phase = .noProduct
    @Published private(set) var snapshot = EarbudsSnapshot()
    @Published private(set) var paired: [PairedDevice] = []
    @Published private(set) var deviceName = ""
    /// Strength shown while dragging the Soundcore bars, committed on release.
    @Published var dragStrength: Int?
    @Published var requestText = ""
    @Published var productQuery = ""

    /// Brief message in the notch, for hotkeys.
    var onFlash: (Flash) -> Void = { _ in }
    /// The set of hotkeys that should be registered changed.
    var onHotkeysChanged: () -> Void = {}

    private let settings: AppSettings
    private var driver: EarbudsDriver?
    private var retry: Timer?

    init(settings: AppSettings) { self.settings = settings }

    var product: EarbudsProduct? { EarbudsProduct.find(settings.earbudsProductID) }
    var isReady: Bool { phase == .ready }
    var hotkeyModes: [ListeningMode] { product?.modes ?? [] }

    // MARK: Lifecycle

    /// Call at launch and whenever the product or device changes.
    func start() {
        objectWillChange.send() // the product itself lives in AppSettings
        stop()
        refreshPaired()
        onHotkeysChanged()
        guard let product else { phase = .noProduct; return }
        phase = .connecting
        let d = makeDriver(for: product.driver)
        d.onEvent = { [weak self] e in Task { @MainActor in self?.handle(e) } }
        driver = d
        // The buds come and go (case, phone, another Mac), so keep looking while we aren't connected.
        retry = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.phase != .ready, self.phase != .connecting else { return }
                self.connect()
            }
        }
        connect()
    }

    func stop() {
        retry?.invalidate()
        retry = nil
        driver?.onEvent = nil
        driver?.disconnect()
        driver = nil
        snapshot = EarbudsSnapshot()
        deviceName = ""
    }

    func select(product id: String?) {
        settings.earbudsProductID = id
        settings.earbudsDeviceAddress = nil
        start()
    }

    func select(deviceAddress: String?) {
        settings.earbudsDeviceAddress = deviceAddress
        start()
    }

    /// Reconnect now, instead of waiting for the next retry.
    func reconnect() { if driver == nil { start() } else { connect() } }

    private func connect() {
        guard let driver, let device = chosenDevice() else {
            phase = .waiting
            deviceName = ""
            return
        }
        deviceName = device.name ?? product?.name ?? ""
        guard device.isConnected() else { phase = .waiting; return }
        if phase != .connecting { phase = .connecting }
        driver.connect(to: device)
    }

    private func handle(_ e: EarbudsEvent) {
        guard driver != nil else { return }
        switch e {
        case .ready:
            phase = .ready
            if snapshot == EarbudsSnapshot() { driver?.refresh() }
        case .closed:
            phase = .waiting
            snapshot = EarbudsSnapshot()
        case .failed(let m):
            // "Not connected" is normal (buds in the case); anything else is worth showing.
            phase = m == "Not connected to this Mac" ? .waiting : .failed(m)
        case .update(let s):
            snapshot = s
        }
    }

    // MARK: Devices

    func refreshPaired() {
        paired = Self.pairedDevices().compactMap {
            guard let a = $0.addressString else { return nil }
            return PairedDevice(name: $0.name ?? a, address: a)
        }
    }

    private static func pairedDevices() -> [IOBluetoothDevice] {
        (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
    }

    /// The device the user picked, else the first paired one whose name fits the product.
    private func chosenDevice() -> IOBluetoothDevice? {
        let all = Self.pairedDevices()
        if let saved = settings.earbudsDeviceAddress, let d = all.first(where: { $0.addressString == saved }) { return d }
        guard let hints = product?.hints else { return nil }
        let matches = all.filter { d in
            let n = (d.name ?? "").lowercased()
            return hints.contains { n.contains($0) }
        }
        return matches.first { $0.isConnected() } ?? matches.first // prefer the one that's on right now
    }

    // MARK: Commands

    @discardableResult
    func set(_ mode: ListeningMode) -> Bool {
        guard isReady, product?.modes.contains(mode) == true else { return false }
        return driver?.set(mode: mode) ?? false
    }

    func setNC(type: SoundcoreNCType) { (driver as? SoundcoreDriver)?.edit { $0.ncType = type } }
    func setTransparency(_ t: SoundcoreTransparency) { (driver as? SoundcoreDriver)?.edit { $0.transparency = t } }
    func setManual(strength: Int) { (driver as? SoundcoreDriver)?.edit { $0.manualStrength = strength } }

    // MARK: Hotkeys

    func perform(_ key: EarbudsHotkey) {
        guard let product, product.canSwitchModes else { return }
        guard isReady else {
            onFlash(Flash(left: "Earbuds", right: phase == .waiting ? "Not connected" : "Unavailable",
                          ok: false, symbol: product.symbol))
            return
        }
        let target: ListeningMode?
        switch key {
        case .cycle: target = (snapshot.mode ?? .off).next(in: product.modes)
        case .mode(let m): target = m
        }
        guard let target, set(target) else {
            onFlash(Flash(left: "Earbuds", right: "Couldn't switch", ok: false, symbol: product.symbol))
            return
        }
        onFlash(Flash(left: target.title, right: snapshot.soundcore?.detail ?? snapshot.lowestBud.map { "\($0)%" } ?? "",
                      ok: true, symbol: target.symbol, tint: target.accent))
    }

    // MARK: Requesting a product

    /// A pre-filled GitHub issue. Nothing is sent from here: the user reviews and submits it in the browser.
    var requestURL: URL? {
        let name = requestText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let body = """
        **Product**
        \(name)

        **What I'd like to control**
        Noise cancelling / transparency modes, battery, hotkeys

        **Notes**
        (Anything else: a link to the manufacturer's app, whether it has an official protocol doc…)

        ---
        Drift \(version) · macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
        """
        var c = URLComponents(string: "https://github.com/faatehsultan/drift/issues/new")
        c?.queryItems = [
            URLQueryItem(name: "title", value: "Earbuds request: \(name)"),
            URLQueryItem(name: "labels", value: "device-request"),
            URLQueryItem(name: "body", value: body),
        ]
        return c?.url
    }

    func sendRequest() {
        guard let url = requestURL else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Status text

    var statusText: String {
        switch phase {
        case .noProduct: return "No earbuds selected"
        case .waiting: return "Not connected to this Mac"
        case .connecting: return "Connecting…"
        case .ready: return "Connected"
        case .failed(let m): return m
        }
    }
}
