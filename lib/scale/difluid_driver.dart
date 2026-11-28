import 'dart:typed_data';

import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';

import 'scale_driver.dart';

/// DiFluid Microbalance (firmware V300 on) and Microbalance Ti. Protocol
/// from DiFluid's own repository (github.com/DiFluid/difluid-sdk-demo,
/// docs/protocolMicrobalance.md, MIT, read 2026-11-28). The plain channel
/// is on by default; no DiFluid server or account is involved.
///
/// - Microbalance: service 00EE, one characteristic FF01 for both ways.
///   Ti: service 00DD, characteristic AA01. Same frames on both.
/// - Frame: `DF DF func cmd len data… checksum`, the checksum the low byte
///   of the sum of everything before it. The length is always read from
///   the len byte — the documented weight frame says 12 data bytes, the
///   example carries 13.
/// - After connecting: auto push on (`DF DF 01 00 01 01`), unit grams
///   (`DF DF 01 04 01 00`), then the battery (`DF DF 03 05 00`).
/// - Weight (func 3, cmd 0): data 0–3 weight (÷10 g, ÷1000 oz), 4–5 flow
///   (÷10 g/s), 6–7 time (unit not documented), 8–11 device timestamp,
///   12 unit (0 g, 1 oz, 2 not documented). Big-endian; read as signed
///   (two's complement), which the documentation does not say — to check
///   on a real scale.
/// - Battery (func 3, cmd 5): data 0 status, 1 level 0–100, 2 charging.
/// - Tare `DF DF 03 02 01 01`, timer start `… 03 02 01 00`, stop
///   `… 03 01 01 00`; no documented reset (the app's own timer resets).
///
/// One user of another app found the scale's flow about 3× too high, so
/// the app's own flow stays the default and BleScale logs both side by
/// side (see [reportsFlow]).
class DifluidDriver extends ScaleDriver {
  static const microbalanceService = '000000ee-0000-1000-8000-00805f9b34fb';
  static const microbalanceChar = '0000ff01-0000-1000-8000-00805f9b34fb';
  static const tiService = '000000dd-0000-1000-8000-00805f9b34fb';
  static const tiChar = '0000aa01-0000-1000-8000-00805f9b34fb';

  @override
  String get brand => 'DiFluid';

  @override
  bool matches(String name) {
    final n = name.toLowerCase();
    return n.contains('microbalance') || n.startsWith('difluid');
  }

  String? _model;

  @override
  String? get details => _model;

  @override
  ScaleChannels pick(Characteristic? Function(String uuid) find) {
    // The Ti's characteristic first: FF01 is a common vendor number.
    final ti = find(tiChar);
    if (ti != null) {
      _model = 'Microbalance Ti';
      return ScaleChannels(notify: ti, write: ti);
    }
    final mb = find(microbalanceChar);
    if (mb != null) {
      _model = 'Microbalance';
      return ScaleChannels(notify: mb, write: mb);
    }
    throw const ScaleSetupException(
      'This scale does not speak the DiFluid protocol. Microbalance needs '
      'firmware V300 or newer.',
    );
  }

  /// `DF DF func cmd len data…` plus the checksum.
  static Uint8List frame(int func, int cmd, [List<int> data = const []]) {
    final head = [0xDF, 0xDF, func, cmd, data.length, ...data];
    return Uint8List.fromList([...head, checksum(head)]);
  }

  /// Low byte of the sum of [bytes].
  static int checksum(List<int> bytes, [int from = 0, int? to]) {
    var sum = 0;
    for (var i = from; i < (to ?? bytes.length); i++) {
      sum += bytes[i];
    }
    return sum & 0xff;
  }

  static final autoPushOn = frame(0x01, 0x00, const [0x01]);
  static final query = frame(0x01, 0x00);
  static final unitGrams = frame(0x01, 0x04, const [0x00]);
  static final tareCommand = frame(0x03, 0x02, const [0x01]);
  static final timerStart = frame(0x03, 0x02, const [0x00]);
  static final timerStop = frame(0x03, 0x01, const [0x00]);
  static final batteryQuery = frame(0x03, 0x05);

  @override
  Future<void> start(Future<void> Function(Uint8List bytes) write) async {
    await write(autoPushOn);
    await Future<void>.delayed(repeatGap);
    await write(unitGrams);
    await Future<void>.delayed(repeatGap);
    await write(batteryQuery);
  }

  @override
  Uint8List get batteryRequest => batteryQuery;

  @override
  Duration get packetTimeout => const Duration(seconds: 5);

  @override
  bool get reportsFlow => true;

  @override
  List<Uint8List> get tare => [tareCommand];
  @override
  List<Uint8List> get startTimer => [timerStart];
  @override
  List<Uint8List> get stopTimer => [timerStop];

  /// A notification may hold several frames; each is checked on its own
  /// and anything that does not add up is dropped.
  @override
  ScalePacket parse(List<int> p) {
    final weights = <double>[];
    int? battery;
    double? flow;
    var i = 0;
    while (i + 6 <= p.length) {
      if (p[i] != 0xDF || p[i + 1] != 0xDF) {
        i++;
        continue;
      }
      final len = p[i + 4];
      final end = i + 5 + len; // index of the checksum
      if (end >= p.length) break;
      if (checksum(p, i, end) != p[end]) {
        i++;
        continue;
      }
      final func = p[i + 2];
      final cmd = p[i + 3];
      final data = p.sublist(i + 5, end);
      if (func == 0x03 && cmd == 0x00 && data.length >= 13) {
        final w = _weight(data);
        if (w != null) {
          weights.add(w);
          flow = _int16(data, 4) / 10;
        }
      } else if (func == 0x03 && cmd == 0x05 && data.length >= 2) {
        if (data[1] <= 100) battery = data[1];
      }
      i = end + 1;
    }
    return ScalePacket(weights: weights, battery: battery, flow: flow);
  }

  static double? _weight(List<int> d) {
    var raw = (d[0] << 24) | (d[1] << 16) | (d[2] << 8) | d[3];
    if (raw >= 0x80000000) raw -= 0x100000000;
    return switch (d[12]) {
      0 => raw / 10,
      1 => raw / 1000 * 28.349523125,
      // Undocumented unit: no weight rather than a wrong one.
      _ => null,
    };
  }

  static int _int16(List<int> d, int at) {
    var v = (d[at] << 8) | d[at + 1];
    if (v >= 0x8000) v -= 0x10000;
    return v;
  }
}
