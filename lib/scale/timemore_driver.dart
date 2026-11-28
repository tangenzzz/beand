import 'dart:typed_data';

import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';

import 'scale_driver.dart';

/// Which of Timemore's protocols a scale speaks (decided by its services).
enum TimemoreVariant {
  /// Black Mirror Dot / new Basic: service FFF0, `A5 5A` frames.
  frames,

  /// Service 181A, weight on 2A6D as 32-bit little-endian milligrams (named
  /// in the README of the same bridge project, unconfirmed).
  milligrams,

  /// Older models: the Bluetooth SIG Weight Scale service (181D / 2A9D).
  weightScale,
}

/// Timemore scales with Bluetooth: Black Mirror Dot, Basic with BLE, older
/// "TIMEMORE scale" models; the Black Mirror 2 only gets looked at (see
/// [probesUnknown]). The Basic 2 has no Bluetooth at all. No official
/// documentation; sources (facts only, no code taken over): the ESP32
/// bridge jcallano/BLE-_Scale_Translator_Bridge__Wendougee_E-Bar
/// (docs/PROTOCOLS.md) and Beanconqueror (GPL-3.0).
///
/// - Services are tried in this order: FFF0 (FFF1 notify, FFF2 write),
///   181A (2A6D), 181D (2A9D). Anything else (an FFE0 scale, the Black
///   Mirror 2): logged for a later driver.
/// - Pairing: only in pairing mode does the scale advertise "TIMEMORE…";
///   switched on normally it advertises without a name and takes bonded
///   phones only. Android bonds by itself (Just Works) on the first
///   connect; BleScale finds a known scale by its id (Android: address,
///   iOS: the system's peripheral id) even without a name.
/// - Frames: `A5 5A type …`, type 01 weight, 02 answer, 03 ack. A weight
///   frame has at least 10 bytes, bytes 8–9 signed 16 bit big-endian in
///   tenths of a gram, 10× a second.
/// - After connecting the six init frames, twice (150 ms apart, 300 ms
///   between the rounds). Every 10 s a keep-alive of two frames 100 ms
///   apart — without it the scale switches itself off during an espresso.
/// - Tare: keep-alive first, then the tare frame; the app shows 0 at once
///   (offset) until the scale itself reads ~0. Timer frames are sent but
///   another source says the scale ignores them: the app's own timer
///   counts either way.
/// - The answer with the battery carries no usable level: no battery shown.
class TimemoreDriver extends ScaleDriver {
  static const framesNotify = '0000fff1-0000-1000-8000-00805f9b34fb';
  static const framesWrite = '0000fff2-0000-1000-8000-00805f9b34fb';
  static const milligramsChar = '00002a6d-0000-1000-8000-00805f9b34fb';
  static const weightMeasurement = '00002a9d-0000-1000-8000-00805f9b34fb';

  @override
  String get brand => 'Timemore';

  @override
  bool matches(String name) => name.toLowerCase().startsWith('timemore');

  TimemoreVariant? _variant;
  TimemoreVariant? get variant => _variant;

  @override
  String? get details => switch (_variant) {
    TimemoreVariant.frames => 'Dot / Basic protocol',
    TimemoreVariant.milligrams => 'weight service 181A',
    TimemoreVariant.weightScale => 'weight scale service 181D',
    null => null,
  };

  @override
  bool get probesUnknown => true;

  @override
  ScaleChannels pick(Characteristic? Function(String uuid) find) {
    final notify = find(framesNotify);
    final write = find(framesWrite);
    if (notify != null && write != null) {
      _variant = TimemoreVariant.frames;
      return ScaleChannels(notify: notify, write: write);
    }
    // Notify only: tare stays in the app (offset), nothing is written.
    for (final (uuid, v) in const [
      (milligramsChar, TimemoreVariant.milligrams),
      (weightMeasurement, TimemoreVariant.weightScale),
    ]) {
      final c = find(uuid);
      if (c != null) {
        _variant = v;
        return ScaleChannels(notify: c, write: c);
      }
    }
    _variant = null;
    throw const ScaleSetupException(
      'This Timemore speaks a protocol bean\'d does not know yet (Black '
      'Mirror 2?). Its services are in the Diagnostics log.',
    );
  }

  static final init = [
    for (final h in const [
      'A55A021300000000',
      'A55A020800000000',
      'A55A020500000000',
      'A55A020200000000',
      'A55A020600000000',
      'A55A020C00000000',
    ])
      bytesOfHex(h),
  ];
  static final keepAliveFrames = [
    bytesOfHex('A55A020800000000'),
    bytesOfHex('A55A030800020100000025'),
  ];
  static final tareFrame = bytesOfHex('A55A030D000200000071');
  static final timerStart = bytesOfHex('A55A03020001010020');
  static final timerStop = bytesOfHex('A55A030200010200FFD0');
  static final timerReset = bytesOfHex('A55A030200010300FF81');

  bool get _writes => _variant == TimemoreVariant.frames;

  @override
  Future<void> start(Future<void> Function(Uint8List bytes) write) async {
    if (!_writes) return;
    for (var round = 0; round < 2; round++) {
      if (round > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      for (var i = 0; i < init.length; i++) {
        if (i > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
        await write(init[i]);
      }
    }
  }

  @override
  List<Uint8List> get keepAlive => _writes ? keepAliveFrames : const [];

  @override
  Duration get heartbeatPeriod => const Duration(seconds: 10);

  @override
  Duration get repeatGap => const Duration(milliseconds: 100);

  @override
  Duration get packetTimeout => const Duration(seconds: 5);

  @override
  List<Uint8List> get tare =>
      _writes ? [...keepAliveFrames, tareFrame] : const [];
  @override
  List<Uint8List> get startTimer => _writes ? [timerStart] : const [];
  @override
  List<Uint8List> get stopTimer => _writes ? [timerStop] : const [];
  @override
  List<Uint8List> get resetTimer => _writes ? [timerReset] : const [];

  // Software tare: what stood on the scale when tare was pressed, until the
  // scale itself reads about 0 (or for good where nothing can be written).
  double _offset = 0;
  double? _lastRaw;

  @override
  void reset() {
    _offset = 0;
    _lastRaw = null;
  }

  @override
  void onTare(double? shownGrams) {
    final raw = _lastRaw;
    if (raw != null) _offset = raw;
  }

  @override
  ScalePacket parse(List<int> p) {
    final raw = switch (_variant) {
      TimemoreVariant.frames => parseFrame(p),
      TimemoreVariant.milligrams => parseMilligrams(p),
      TimemoreVariant.weightScale => parseWeightMeasurement(p),
      null => null,
    };
    if (raw == null) return ScalePacket.empty;
    _lastRaw = raw;
    // The scale did the tare itself.
    if (_writes && _offset != 0 && raw.abs() < 0.5) _offset = 0;
    final grams = ((raw - _offset) * 10).roundToDouble() / 10;
    return ScalePacket(weights: [grams]);
  }

  /// Grams from an `A5 5A 01 …` weight frame; null for anything else.
  static double? parseFrame(List<int> p) {
    if (p.length < 10 || p[0] != 0xA5 || p[1] != 0x5A || p[2] != 0x01) {
      return null;
    }
    var raw = (p[8] << 8) | p[9];
    if (raw >= 0x8000) raw -= 0x10000;
    return raw / 10;
  }

  /// 32-bit little-endian milligrams (2A6D on these scales).
  static double? parseMilligrams(List<int> p) {
    if (p.length < 4) return null;
    var raw = p[0] | (p[1] << 8) | (p[2] << 16) | (p[3] << 24);
    if (raw >= 0x80000000) raw -= 0x100000000;
    return raw / 1000;
  }

  /// Bluetooth SIG Weight Measurement (2A9D): flags, then uint16 LE —
  /// 0.005 kg steps (flag bit 0 clear) or 0.01 lb steps (set).
  static double? parseWeightMeasurement(List<int> p) {
    if (p.length < 3) return null;
    final raw = p[1] | (p[2] << 8);
    // 0xFFFF = measurement unsuccessful.
    if (raw == 0xFFFF) return null;
    return (p[0] & 0x01) == 0 ? raw * 5.0 : raw * 0.01 * 453.59237;
  }
}
