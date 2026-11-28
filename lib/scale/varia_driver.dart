import 'dart:typed_data';

import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';

import 'scale_driver.dart';

/// Varia AKU (Pro, Micro, Mini). No official documentation; the protocol is
/// the one other apps use (Beanconqueror, GPL-3.0 — only the facts, no code
/// taken over):
///
/// - Advertises "Varia AKU…", "AKU MINI", "AKU SCALE" or "Varia-AKU-Micro".
///   Service FFF0: weight notified on FFF1, commands to FFF2 (write without
///   response). No bonding, nothing to send after connecting.
/// - Weight only when byte 1 is 01: byte 3 bit 4 = negative, value
///   `(b3 & 0x0F) << 16 | b4 << 8 | b5` in hundredths of a gram.
/// - Commands `FA cmd 01 01 xor`, the xor over cmd, 01, 01 (so = cmd):
///   tare 82, timer start 88, stop 89, reset 8A. Other apps send reset with
///   that same last byte although their own sum gives 89 — sent as 8A, to
///   check on a real scale.
/// - No flow from the scale (the app works it out). Battery only if the
///   scale has the standard battery service.
/// - Older firmware talks to Varia's own app only: connected but silent
///   means a firmware update (Varia's website and nRF Connect).
class VariaDriver extends ScaleDriver {
  static const notifyUuid = '0000fff1-0000-1000-8000-00805f9b34fb';
  static const writeUuid = '0000fff2-0000-1000-8000-00805f9b34fb';

  @override
  String get brand => 'Varia';

  @override
  bool matches(String name) {
    final n = name.toLowerCase().replaceAll(RegExp(r'[-_]'), ' ');
    return n.contains('varia aku') ||
        n.contains('aku mini') ||
        n.contains('aku micro') ||
        n.contains('aku scale');
  }

  @override
  ScaleChannels pick(Characteristic? Function(String uuid) find) {
    final notify = find(notifyUuid);
    final write = find(writeUuid);
    if (notify == null || write == null) {
      throw const ScaleSetupException(
        'This scale does not speak the Varia AKU protocol.',
      );
    }
    return ScaleChannels(notify: notify, write: write);
  }

  /// `FA cmd 01 01` plus the XOR of cmd, 01, 01.
  static Uint8List command(int cmd) =>
      Uint8List.fromList([0xFA, cmd, 0x01, 0x01, cmd ^ 0x01 ^ 0x01]);

  static final tareCommand = command(0x82);
  static final timerStart = command(0x88);
  static final timerStop = command(0x89);
  static final timerReset = command(0x8A);

  @override
  Duration get packetTimeout => const Duration(seconds: 8);

  @override
  bool get readsBatteryService => true;

  @override
  String get silentHint =>
      'The AKU connected but sends no weight. Its firmware may be too old '
      'for other apps: update it (Varia\'s website, with nRF Connect).';

  @override
  List<Uint8List> get tare => [tareCommand];
  @override
  List<Uint8List> get startTimer => [timerStart];
  @override
  List<Uint8List> get stopTimer => [timerStop];
  @override
  List<Uint8List> get resetTimer => [timerReset];

  @override
  ScalePacket parse(List<int> p) {
    if (p.length < 6 || p[1] != 0x01) return ScalePacket.empty;
    final raw = ((p[3] & 0x0F) << 16) | (p[4] << 8) | p[5];
    final grams = (p[3] & 0x10) != 0 ? -raw / 100 : raw / 100;
    return ScalePacket(weights: [grams]);
  }
}
