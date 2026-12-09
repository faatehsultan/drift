import Foundation
import IOBluetooth

/// Talks one brand's protocol to one pair of earbuds. Events are always delivered on the main queue.
/// The earbuds must already be connected to this Mac as an audio device; Drift never pairs or connects them.
protocol EarbudsDriver: AnyObject {
    var onEvent: ((EarbudsEvent) -> Void)? { get set }
    func connect(to device: IOBluetoothDevice)
    func disconnect()
    func refresh()
    @discardableResult func set(mode: ListeningMode) -> Bool
}

func makeDriver(for kind: EarbudsDriverKind) -> EarbudsDriver {
    switch kind {
    case .airPods: return AirPodsDriver()
    case .soundcoreD1202: return SoundcoreDriver()
    }
}

// MARK: - Soundcore (RFCOMM)

final class SoundcoreDriver: NSObject, EarbudsDriver, IOBluetoothRFCOMMChannelDelegate {
    var onEvent: ((EarbudsEvent) -> Void)?

    private var channel: IOBluetoothRFCOMMChannel?
    private var parser = SoundcoreStreamParser()
    private var modes: SoundcoreModes?
    private var snapshot = EarbudsSnapshot()
    private var openTimeout: DispatchWorkItem?
    private var isOpen = false

    // MARK: connect

    /// Starts an SDP lookup; the channel opens from `sdpQueryComplete`.
    func connect(to device: IOBluetoothDevice) {
        disconnect()
        guard device.isConnected() else { emit(.failed("Not connected to this Mac")); return }
        let r = device.performSDPQuery(self)
        if r != kIOReturnSuccess { emit(.failed("Bluetooth lookup failed (\(r))")) }
    }

    func disconnect() {
        openTimeout?.cancel()
        openTimeout = nil
        let old = channel
        channel = nil // set first, so the close callback for `old` is ignored
        old?.close()
        isOpen = false
        parser = SoundcoreStreamParser()
        modes = nil
        snapshot = EarbudsSnapshot()
    }

    @objc func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        DispatchQueue.main.async { [self] in
            guard status == kIOReturnSuccess else { emit(.failed("Bluetooth lookup failed (\(status))")); return }
            guard let id = Self.findChannelID(in: device) else { emit(.failed("No Soundcore control service on this device")); return }
            var ch: IOBluetoothRFCOMMChannel?
            let r = device.openRFCOMMChannelAsync(&ch, withChannelID: id, delegate: self)
            guard r == kIOReturnSuccess, let ch else { emit(.failed("Couldn't open the control channel (\(r))")); return }
            channel = ch
            // macOS sometimes never calls back, so don't wait forever.
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.isOpen else { return }
                self.disconnect()
                self.emit(.failed("Timed out opening the control channel"))
            }
            openTimeout = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
        }
    }

    private static func findChannelID(in device: IOBluetoothDevice) -> BluetoothRFCOMMChannelID? {
        guard let records = device.services as? [IOBluetoothSDPServiceRecord] else { return nil }
        var spp: BluetoothRFCOMMChannelID?
        for record in records {
            var id: BluetoothRFCOMMChannelID = 0
            guard record.getRFCOMMChannelID(&id) == kIOReturnSuccess else { continue }
            if isVendorService(record) { return id }
            if record.hasService(from: [IOBluetoothSDPUUID(uuid16: 0x1101) as Any]) { spp = spp ?? id }
        }
        return spp
    }

    /// ServiceClassIDList (attribute 0x0001) holds the 128-bit vendor UUID.
    private static func isVendorService(_ record: IOBluetoothSDPServiceRecord) -> Bool {
        guard let element = record.getAttributeDataElement(0x0001),
              let list = element.getArrayValue() as? [IOBluetoothSDPDataElement] else { return false }
        for item in list {
            guard let uuid = item.getUUIDValue() else { continue }
            if SoundcoreProtocol.isVendorRFCOMMUUID([UInt8](Data(referencing: uuid))) { return true }
        }
        return false
    }

    // MARK: RFCOMM callbacks

    @objc func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        DispatchQueue.main.async { [self] in
            guard rfcommChannel === channel else { return }
            openTimeout?.cancel()
            if error == kIOReturnSuccess {
                isOpen = true
                emit(.ready)
                refresh()
            } else {
                isOpen = false
                emit(.failed("Couldn't open the control channel (\(error))"))
            }
        }
    }

    @objc func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!,
                                 data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        let bytes = [UInt8](UnsafeBufferPointer(start: dataPointer.assumingMemoryBound(to: UInt8.self), count: dataLength))
        DispatchQueue.main.async { [self] in
            guard rfcommChannel === channel else { return }
            for p in parser.feed(bytes) { handle(p) }
        }
    }

    @objc func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        DispatchQueue.main.async { [self] in
            guard rfcommChannel === channel else { return }
            channel = nil
            isOpen = false
            emit(.closed)
        }
    }

    private func handle(_ p: SoundcorePacket) {
        switch p.command {
        case SoundcoreProtocol.cmdStateUpdate:
            if let s = SoundcoreState(body: p.body) {
                modes = s.modes
                snapshot = s.snapshot
                emit(.update(snapshot))
            }
        case SoundcoreProtocol.cmdSoundModesUpdate:
            // The buds push this when you change mode on them.
            if let m = SoundcoreModes(bytes: p.body) {
                modes = m
                snapshot.mode = m.mode
                snapshot.soundcore = m
                emit(.update(snapshot))
            } else { refresh() }
        default: break
        }
    }

    // MARK: commands

    func refresh() { _ = send(SoundcorePacket.requestState.encoded()) }

    @discardableResult
    func set(mode: ListeningMode) -> Bool { edit { $0.mode = mode } }

    /// Changes some of the sound-mode bytes and writes all 8 back, so nothing else is clobbered.
    @discardableResult
    func edit(_ change: (inout SoundcoreModes) -> Void) -> Bool {
        guard var m = modes else { refresh(); return false }
        change(&m)
        guard send(m.setPacket().encoded()) else { return false }
        modes = m
        snapshot.mode = m.mode
        snapshot.soundcore = m
        emit(.update(snapshot)) // optimistic; the re-read confirms it
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.refresh() }
        return true
    }

    private func send(_ bytes: [UInt8]) -> Bool {
        guard isOpen, let channel else { return false }
        var copy = bytes
        let count = UInt16(copy.count)
        return copy.withUnsafeMutableBytes { channel.writeSync($0.baseAddress, length: count) } == kIOReturnSuccess
    }

    private func emit(_ e: EarbudsEvent) { onEvent?(e) }
}

// MARK: - AirPods (L2CAP)

final class AirPodsDriver: NSObject, EarbudsDriver, IOBluetoothL2CAPChannelDelegate {
    var onEvent: ((EarbudsEvent) -> Void)?

    private var channel: IOBluetoothL2CAPChannel?
    private var snapshot = EarbudsSnapshot()
    private var openTimeout: DispatchWorkItem?
    private var isOpen = false

    func connect(to device: IOBluetoothDevice) {
        disconnect()
        guard device.isConnected() else { emit(.failed("Not connected to this Mac")); return }
        var ch: IOBluetoothL2CAPChannel?
        let r = device.openL2CAPChannelAsync(&ch, withPSM: AirPodsProtocol.psm, delegate: self)
        guard r == kIOReturnSuccess, let ch else { emit(.failed("Couldn't open the control channel (\(r))")); return }
        channel = ch
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isOpen else { return }
            self.disconnect()
            self.emit(.failed("Timed out opening the control channel"))
        }
        openTimeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    func disconnect() {
        openTimeout?.cancel()
        openTimeout = nil
        let old = channel
        channel = nil
        old?.close()
        isOpen = false
        snapshot = EarbudsSnapshot()
    }

    func l2capChannelOpenComplete(_ l2capChannel: IOBluetoothL2CAPChannel!, status error: IOReturn) {
        DispatchQueue.main.async { [self] in
            guard l2capChannel === channel else { return }
            openTimeout?.cancel()
            guard error == kIOReturnSuccess else {
                isOpen = false
                emit(.failed("Couldn't open the control channel (\(error))"))
                return
            }
            isOpen = true
            emit(.ready)
            // The pods ignore everything until the handshake, then push state once we subscribe.
            _ = send(AirPodsProtocol.handshake)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                _ = self?.send(AirPodsProtocol.subscribe)
            }
        }
    }

    func l2capChannelData(_ l2capChannel: IOBluetoothL2CAPChannel!,
                          data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        let bytes = [UInt8](UnsafeBufferPointer(start: dataPointer.assumingMemoryBound(to: UInt8.self), count: dataLength))
        DispatchQueue.main.async { [self] in
            guard l2capChannel === channel else { return }
            if AirPodsProtocol.apply(bytes, to: &snapshot) { emit(.update(snapshot)) }
        }
    }

    func l2capChannelClosed(_ l2capChannel: IOBluetoothL2CAPChannel!) {
        DispatchQueue.main.async { [self] in
            guard l2capChannel === channel else { return }
            channel = nil
            isOpen = false
            emit(.closed)
        }
    }

    /// The pods push their own state, so a refresh is just asking again.
    func refresh() { _ = send(AirPodsProtocol.subscribe) }

    @discardableResult
    func set(mode: ListeningMode) -> Bool {
        guard send(AirPodsProtocol.setMode(mode)) else { return false }
        snapshot.mode = mode // optimistic; the pods confirm with a push
        emit(.update(snapshot))
        return true
    }

    private func send(_ bytes: [UInt8]) -> Bool {
        guard isOpen, let channel else { return false }
        var copy = bytes
        let count = UInt16(copy.count)
        return copy.withUnsafeMutableBytes { channel.writeSync($0.baseAddress, length: count) } == kIOReturnSuccess
    }

    private func emit(_ e: EarbudsEvent) { onEvent?(e) }
}
