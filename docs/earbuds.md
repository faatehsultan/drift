# Earbuds control

Drift can switch listening modes and show battery for supported earbuds, from the notch (Tools → Earbuds)
and from hotkeys. Pick your product in Settings → Earbuds. Nothing Bluetooth runs until you do.

Hotkeys (only registered while the selected earbuds support them): ⌃⌥N next mode, ⌃⌥1 Noise Cancelling,
⌃⌥2 Transparency, ⌃⌥3 Off, ⌃⌥4 Adaptive.

The earbuds must be connected to the Mac as an audio device. Drift never pairs or connects them.

## Adding a product
Products that speak an existing protocol are one entry in `EarbudsProduct.catalog`
(`Sources/Drift/Earbuds/EarbudsTypes.swift`). A new protocol is a driver in `EarbudsDrivers.swift` that
fills an `EarbudsSnapshot` and implements `set(mode:)`, plus a pure packet file next to it so it can be tested.
Requests from users arrive as GitHub issues labelled `device-request`.

## Soundcore R60i NC / P31i (D1202) — RFCOMM
From OpenSCQ30 (github.com/Oppzippy/OpenSCQ30). Service UUID `0cf12d31-fac3-4553-bd80-d6832e7xxxxx`, SPP fallback.

    frame: header(5) | cmd(2) | length u16 LE (whole packet) | body | checksum (sum of prior bytes, mod 256)
    out header 08 EE 00 00 00   in header 09 FF 00 00 01
    01 01 request state / full state    06 81 set sound modes    06 01 modes pushed by the buds

Sound modes body (8 bytes): [0] ambient 0 NC / 1 transparency / 2 normal, [1] manual NC strength 1-5 << 4 | adaptive,
[2] transparency 0 full / 1 voice, [3] NC type 0 manual / 1 adaptive / 2 scenes, [4] wind, [5] unknown (sent as 0),
[6] multi-scene, [7] real-time adaptive. All 8 bytes are written back with only the changed field edited.
State body offsets: [2] L battery [3] R battery [4] L charging [5] R charging [6..11] firmware [37] case battery
[119..127] sound modes. Battery raw 0-9 means (raw+1)*10 %.

## AirPods — L2CAP PSM 0x1001 (Apple Accessory Protocol)
From LibrePods (github.com/kavishdevar/librepods).

    handshake  00 00 04 00 01 00 02 00 00 00 00 00 00 00 00 00
    subscribe  04 00 04 00 0F 00 FF FF FF FF
    set mode   04 00 04 00 09 00 0D <m> 00 00 00     m: 1 off, 2 noise cancelling, 3 transparency, 4 adaptive
    battery    04 00 04 00 04 00 <n> then n x [component, 01, level 0-100, status, 01]
               component 04 left, 02 right, 08 case, 01 single unit; status 01 charging, 02 not, 04 disconnected

## Status
Both drivers are marked BETA. The Soundcore protocol was checked against OpenSCQ30's test vectors but not on
the hardware. The AirPods one has not been run against real AirPods from macOS: macOS may already hold the
control channel, and the battery component and status values are from the LibrePods notes.
