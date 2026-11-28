import 'dart:typed_data';

import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';

import 'scale_driver.dart';

/// Eureka Precisa ("CFS-9002") and, presumably, the Solobarista scale
/// ("LSJ-001"): other apps (Beanconqueror, GPL-3.0 — only the facts, no
/// code) list the Solobarista but have no protocol of its own for it, so it
/// is taken to be the Precisa's. Shown as "Eureka Precisa / Solobarista"
/// until that is settled.
///
/// - Service FFF0: weight notified on FFF1, commands to FFF2 (write without
///   response). Nothing to send after connecting, no heartbeat.
/// - Weight packet, 11 bytes: byte 6 ≠ 0 = negative, bytes 7–8 the weight
///   (little-endian, tenths of a gram). Header and packet types are not
///   known — shorter packets are dropped, and the raw log shows bytes 0–5
///   to find them.
/// - Commands `AA 02 cmd cmd`: tare 31, timer start 33, stop 34, reset 35.
///   Unit (03 36 + 00 g / 01 oz / 02 ml) not used: its frame is unclear.
/// - No battery, no flow from the scale.
class EurekaDriver extends ScaleDriver {
  static const notifyUuid = '0000fff1-0000-1000-8000-00805f9b34fb';
  static const writeUuid = '0000fff2-0000-1000-8000-00805f9b34fb';

  @override
  String get brand => 'Eureka Precisa / Solobarista';

  static const names = {'cfs-9002', 'lsj-001'};

  @override
  bool matches(String name) => names.contains(name.trim().toLowerCase());

  @override
  ScaleChannels pick(Characteristic? Function(String uuid) find) {
    final notify = find(notifyUuid);
    final write = find(writeUuid);
    if (notify == null || write == null) {
      throw const ScaleSetupException(
        'This scale does not speak the Eureka Precisa protocol.',
      );
    }
    return ScaleChannels(notify: notify, write: write);
  }

  static Uint8List command(int cmd) =>
      Uint8List.fromList([0xAA, 0x02, cmd, cmd]);

  static final tareCommand = command(0x31);
  static final timerStart = command(0x33);
  static final timerStop = command(0x34);
  static final timerReset = command(0x35);

  @override
  Duration get packetTimeout => const Duration(seconds: 8);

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
    if (p.length < 11) return ScalePacket.empty;
    final raw = p[7] | (p[8] << 8);
    return ScalePacket(weights: [p[6] != 0 ? -raw / 10 : raw / 10]);
  }
}
