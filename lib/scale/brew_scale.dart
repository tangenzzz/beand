import 'package:flutter/foundation.dart';

import 'eureka_driver.dart' show EurekaDriver;

enum ScaleConnection { disconnected, scanning, connecting, connected }

/// A scale reading.
@immutable
class ScaleReading {
  const ScaleReading(this.grams, this.at, {this.flow});
  final double grams;
  final DateTime at;

  /// The scale's own flow in g/s — only when the user chose it over the
  /// app's (see [BrewScale.flowFromScale]); null = work it out from the
  /// weights.
  final double? flow;
}

/// A scale that showed up during the scan.
@immutable
class ScaleCandidate {
  const ScaleCandidate({
    required this.id,
    required this.name,
    required this.rssi,
  });

  /// Android: MAC address, iOS: a UUID assigned by the system.
  final String id;
  final String name;

  /// Signal strength in dBm (closer to 0 = closer by).
  final int rssi;

  @override
  bool operator ==(Object other) => other is ScaleCandidate && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// A scale the app has been connected to; stays listed while it is off, like
/// the known devices in the phone's Bluetooth settings.
@immutable
class KnownScale {
  const KnownScale({required this.id, required this.name, this.customName});

  final String id;

  /// What the scale advertises; decides how the app talks to it, so renaming
  /// leaves it alone.
  final String name;

  /// Given by the user; null = none.
  final String? customName;

  String get displayName => customName ?? scaleModelName(name);

  KnownScale renamed(String? newName) =>
      KnownScale(id: id, name: name, customName: newName);

  Map<String, String> toJson() => {
    'id': id,
    'name': name,
    'customName': ?customName,
  };

  static KnownScale? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    final custom = json['customName'];
    return id is String && name is String
        ? KnownScale(
            id: id,
            name: name,
            customName: custom is String ? custom : null,
          )
        : null;
  }
}

/// A Bluetooth scale for Pour Over. Pour Over only runs with a connected
/// scale — the rest of the app only knows this interface, not the Acaia
/// protocol behind it.
abstract class BrewScale extends ChangeNotifier {
  ScaleConnection get connection;
  bool get isConnected => connection == ScaleConnection.connected;

  /// Name the scale advertises (e.g. "LUNAR-1A2B3C").
  String? get deviceName;

  /// The name to show: the one the user gave it, else [deviceName].
  String? get displayName => deviceName;

  /// For tight spots: the user's name as it is, else the short model name.
  String get shortName => scaleShortName(deviceName);

  /// Battery level in percent, null while unknown (or without battery service).
  int? get batteryPercent => null;

  /// Device the app last connected to (preferred).
  String? get rememberedId => null;

  /// Every scale the app has been connected to, in the order they were added.
  List<KnownScale> get knownScales => const [];

  /// Removes a scale from [knownScales]; disconnects if it is in use.
  Future<void> forgetScale(String id) async {}

  /// Gives a known scale a name of its own; empty goes back to its own name.
  Future<void> renameScale(String id, String name) async {}

  /// Whether Bluetooth is switched off on the phone.
  Future<bool> get bluetoothOff async => false;

  /// True when Bluetooth goes off, false when it comes on.
  Stream<bool> get bluetoothOffChanges => const Stream.empty();

  /// Asks to switch Bluetooth on: the system's dialog on Android. iOS has
  /// none for apps. Returns whether it is on now.
  Future<bool> requestBluetoothOn() async => !await bluetoothOff;

  /// Technical extra info for the settings (e.g. firmware generation).
  String? get details => null;

  /// The scale built into an espresso machine (Meticulous): mains powered,
  /// no Bluetooth, and Pour Over runs with the machine's own filter
  /// profiles plus the setup steps (server, brewer, coffee).
  bool get isMachineScale => false;

  /// Last reading in grams, null before the first packet.
  double? get grams;

  /// Every new reading (scales deliver ~5–10 per second).
  Stream<ScaleReading> get readings;

  /// Tares done on the device itself, not by the app (the Meticulous' dial
  /// in its own Pour Over mode): the weight that stood on the scale just
  /// before. Scales that can't tell stay silent.
  Stream<double> get deviceTares => const Stream.empty();

  /// Readable reason why the last connection failed.
  String? get error;

  /// The latest raw packets (hex, newest last) — for debugging in the
  /// settings.
  List<String> get recentPackets => const [];

  /// Whether raw packets go to the Diagnostics log (Bluetooth scales).
  bool get logRawFrames => false;
  Future<void> setLogRawFrames(bool on) async {}

  /// Whether the connected scale works out a flow of its own (DiFluid).
  bool get reportsFlow => false;

  /// Use that flow instead of the app's (off by default).
  bool get flowFromScale => false;

  /// The scale's latest own flow in g/s while [flowFromScale] is on and the
  /// scale reports one; null = the app works it out.
  double? get scaleFlow => null;
  Future<void> setFlowFromScale(bool on) async {}

  /// Scans for nearby scales; ends after [timeout].
  Stream<ScaleCandidate> scan({
    Duration timeout = const Duration(seconds: 10),
  }) => const Stream.empty();

  /// Scans and connects (preferring [rememberedId]); returns once connected
  /// or failed.
  Future<void> connect();

  /// Connects to a specific device from [scan] and remembers it.
  Future<void> connectTo(ScaleCandidate candidate) => connect();

  Future<void> disconnect();

  /// Disconnects and forgets the remembered device.
  Future<void> forget() => disconnect();

  Future<void> tare();

  /// The scale's own timer on its display, so it runs along with the app.
  /// Scales without one simply do nothing.
  Future<void> startTimer() async {}
  Future<void> stopTimer() async {}
  Future<void> resetTimer() async {}
}

/// Short model name for tight spots (command row). Decent advertises
/// "Decent Scale", Bookoo names starting with "BOOKOO". The Acaia advertises
/// device names like "PROCHBT001" (Pearl) or "ACAIAL13006" (Lunar), both
/// read off real scales. Unknown names stay as they are.
String scaleShortName(String? name) {
  if (name == null || name.isEmpty) return 'Scale';
  final n = name.toUpperCase();
  if (n.startsWith('PEARLS')) return 'Pearl S';
  if (n.startsWith('PROCH') || n.startsWith('PEARL')) return 'Pearl';
  if (n.startsWith('ACAIAL') || n.startsWith('LUNAR')) return 'Lunar';
  if (n.startsWith('PYXIS')) return 'Pyxis';
  if (n.startsWith('CINCO')) return 'Cinco';
  if (n.startsWith('UMBRA')) return 'Umbra';
  if (n.startsWith('DECENT')) return 'Decent';
  if (n.startsWith('BOOKOO')) return 'Bookoo';
  if (n.contains('MICROBALANCE')) {
    return n.contains(' TI') ? 'Microbalance Ti' : 'Microbalance';
  }
  if (n.contains('AKU')) return 'AKU';
  if (n == 'CFS-9002' || n == 'LSJ-001') return 'Precisa / Solo';
  if (n.startsWith('TIMEMORE')) return 'Timemore';
  return name;
}

/// The name to show for a scale's advertised [name] where that name says
/// little (a model number): the Eureka Precisa and, presumably, the
/// Solobarista advertise "CFS-9002" / "LSJ-001".
String scaleModelName(String name) =>
    EurekaDriver.names.contains(name.trim().toLowerCase())
    ? 'Eureka Precisa / Solobarista'
    : name;
