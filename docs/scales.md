# Bluetooth scales

Every scale is a `ScaleDriver` (`lib/scale/`). `BleScale` handles the shared
Bluetooth work: scan, connect, reconnect, heartbeat and battery. The driver
only knows its own protocol. A scale is matched by the name it advertises.
A paired scale that advertises without a name (Timemore) is matched by the id
the app stored when it first connected.

Where a scale has no timer of its own, the app's own timer does the work. The
same goes for flow: the app works it out from the weight (`FlowEstimator`).
Only DiFluid reports a flow of its own, and the app uses it only when
**Flow from the scale** is on.

## Checking a scale on real hardware

What the scales send and get is always written to a file of its own
(`ScaleRawLog`, at most ~1 MB, oldest dropped first), so it never pushes out
the lines of the Diagnostics log.

1. Connect the scale, put a known weight on it, then tare, start, stop and
   reset the timer.
2. Settings → About → Diagnostics log → Share log. The scale packets go along
   as a second file, `beand-scale-packets.txt`.

That file holds:

- `scale-gatt`: the GATT layout on connecting (services and characteristics;
  N = notify, I = indicate, W = write, w = write without response).
- `scale-rx` / `scale-tx`: the raw packets in hex. The first 50 of each
  connection and everything that carries no weight are always kept. After
  that a weight packet is kept only when the weight moved by 0.1 g or more,
  or every 5 s while it stands.
- `scale-flow` (DiFluid): the scale's flow against the app's, every 2 s.
- `scale-probe`: for a Timemore whose protocol the app does not know (Black
  Mirror 2), every notifying characteristic is logged for 15 s.

Clear log empties both files.

## Sources

Built from protocol descriptions only. No code was copied.

- DiFluid: official `DiFluid/difluid-sdk-demo`, `docs/protocolMicrobalance.md`
  (MIT).
- Varia AKU, Eureka Precisa / Solobarista, Timemore: descriptions derived from
  Beanconqueror (GPL-3.0) and the ESP32 bridge
  `jcallano/BLE-_Scale_Translator_Bridge__Wendougee_E-Bar` (`docs/PROTOCOLS.md`).

## Status

None of the scales below has run against real hardware yet. Each section
lists what is still open.

### DiFluid Microbalance / Microbalance Ti (`difluid_driver.dart`)

- Name match: contains `microbalance`, or starts with `difluid`. The real
  advertised names are still to be confirmed.
- Microbalance uses characteristic FF01, Ti uses AA01 (service 00EE / 00DD).
  The driver finds them by characteristic UUID only and checks AA01 first.
- To check:
  - Is the weight signed (two's complement) when negative?
  - Unit of data 6–7 ("time").
  - What unit 2 is (such frames are dropped for now).
  - The flow against the app's: one user of another app found it about 3×
    too high. Compare the `scale-flow` lines in the packet file.
  - How often the scale pushes. The watchdog reconnects after 5 s of silence.
- Battery: asked on connect and once a minute (func 3, cmd 5).

### Varia AKU (`varia_driver.dart`)

- Names: `Varia AKU…`, `AKU MINI`, `AKU MICRO`, `AKU SCALE`, `Varia-AKU-Micro`.
- To check:
  - Timer reset `FA 8A 01 01 8A`: other apps compute 89 as its checksum but
    send 01. Watch how the scale reacts.
  - Whether it pushes while the weight is steady. The watchdog allows 8 s.
  - Battery: read from the standard battery service if the scale has one.
    None is known otherwise.
- Older firmware sends nothing to other apps. If not a single packet arrives,
  the app says to update the firmware (Varia's website, nRF Connect).

### Eureka Precisa / Solobarista (`eureka_driver.dart`)

- Exact names: `CFS-9002` (Precisa) and `LSJ-001` (presumably the
  Solobarista). Both are shown as "Eureka Precisa / Solobarista" until this is
  settled.
- To check:
  - Is `LSJ-001` really the Solobarista?
  - Header and packet types (bytes 0–5 are in the raw log).
  - Whether every packet of 11 bytes or more is a weight. Shorter ones are
    dropped.
  - The unit command (not used).
- No battery, no flow.

### Timemore Dot / Basic with Bluetooth (`timemore_driver.dart`)

- The Basic 2 has no Bluetooth.
- Variants are tried in this order: FFF0 (`A5 5A` frames), 181A/2A6D
  (milligrams), 181D/2A9D (SIG weight measurement). If none is found, the
  scale is probed (see above). An FFE0 scale also ends up in the probe.
- Pairing:
  - The first connect has to happen in pairing mode ("TIMEMORE…"). Android
    should bond by itself (Just Works).
  - Later the scale advertises without a name, and `BleScale.scan` finds it
    by its stored id (Android: address, iOS: the system's peripheral id).
  - To check: does Android really bond without asking? Does the id stay the
    same after bonding (private address)? Does iOS reconnect to the
    anonymous scale?
- To check:
  - The init sequence and the keep-alive (does the scale stay on through an
    espresso?).
  - Whether the tare frame tares. Until the scale reads ~0 g, the app shows
    0 g on its own.
  - Whether the timer frames do anything.
- The milligram and weight-scale variants cannot be written to, so tare stays
  in the app.
- No battery: the answer to `A5 5A 02 05…` carries no usable level.

### Timemore Black Mirror 2

- Frame format unknown. Its services and packets end up in the
  Diagnostics log (`scale-probe`). A driver can follow once an HCI snoop
  log exists.
