import 'dart:typed_data';

import 'package:beand/scale/brew_scale.dart';
import 'package:beand/scale/difluid_driver.dart';
import 'package:beand/scale/eureka_driver.dart';
import 'package:beand/scale/scale_driver.dart';
import 'package:beand/scale/timemore_driver.dart';
import 'package:beand/scale/varia_driver.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:flutter_test/flutter_test.dart';

String hex(Uint8List b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join(' ').toUpperCase();

List<int> h(String s) => bytesOfHex(s);

/// A characteristic stand-in for [ScaleDriver.pick] (never touched there).
class _FakeChar implements Characteristic {
  _FakeChar(this.uuid);
  final String uuid;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Characteristic? Function(String) only(Set<String> uuids) =>
    (u) => uuids.contains(u) ? _FakeChar(u) : null;

void main() {
  group('DiFluid', () {
    test('commands match the documentation byte for byte', () {
      expect(hex(DifluidDriver.autoPushOn), 'DF DF 01 00 01 01 C1');
      expect(hex(DifluidDriver.query), 'DF DF 01 00 00 BF');
      expect(hex(DifluidDriver.tareCommand), 'DF DF 03 02 01 01 C5');
      expect(hex(DifluidDriver.timerStart), 'DF DF 03 02 01 00 C4');
      expect(hex(DifluidDriver.timerStop), 'DF DF 03 01 01 00 C3');
      expect(hex(DifluidDriver.batteryQuery), 'DF DF 03 05 00 C6');
      expect(hex(DifluidDriver.frame(0x01, 0x04)), 'DF DF 01 04 00 C3');
      expect(hex(DifluidDriver.unitGrams), 'DF DF 01 04 01 00 C4');
      // No documented reset: the app's own timer resets.
      expect(DifluidDriver().resetTimer, isEmpty);
    });

    test('weight frame from the documentation: 76.0 g, flow 0', () {
      final p = DifluidDriver().parse(
        h('DF DF 03 00 0D 00 00 02 F8 00 00 00 00 00 0A 27 B0 00 A9'),
      );
      expect(p.weights, [76.0]);
      expect(p.flow, 0);
    });

    test('flow, negative weight, ounces', () {
      final d = DifluidDriver();
      List<int> weight(List<int> data) => DifluidDriver.frame(3, 0, data);
      // 0x0019 = 25 → 2.5 g/s; 0xFFFFFF9C = −100 → −10.0 g.
      final neg = d.parse(
        weight([0xFF, 0xFF, 0xFF, 0x9C, 0x00, 0x19, 0, 0, 0, 0, 0, 0, 0]),
      );
      expect(neg.weights, [-10.0]);
      expect(neg.flow, 2.5);
      // 1000 thousandths of an ounce = 28.35 g.
      final oz = d.parse(weight([0, 0, 0x03, 0xE8, 0, 0, 0, 0, 0, 0, 0, 0, 1]));
      expect(oz.weights.single, closeTo(28.35, 0.01));
      // Unit 2 is not documented: no weight rather than a wrong one.
      expect(
        d.parse(weight([0, 0, 0x03, 0xE8, 0, 0, 0, 0, 0, 0, 0, 0, 2])).weights,
        isEmpty,
      );
    });

    test('battery frame from the documentation: 100 %', () {
      final p = DifluidDriver().parse(
        h('DF DF 03 05 08 05 64 01 00 00 00 00 00 38'),
      );
      expect(p.battery, 100);
      expect(p.weights, isEmpty);
    });

    test('bad checksum, short or foreign frames are dropped', () {
      final d = DifluidDriver();
      // Last byte off by one.
      expect(
        d
            .parse(
              h('DF DF 03 00 0D 00 00 02 F8 00 00 00 00 00 0A 27 B0 00 AA'),
            )
            .weights,
        isEmpty,
      );
      // Length says more than arrived.
      expect(d.parse(h('DFDF03000D000002F8')).weights, isEmpty);
      expect(d.parse(h('A55A0100000000000000')).weights, isEmpty);
    });

    test('two frames in one notification', () {
      final a = DifluidDriver.frame(3, 0, [
        0,
        0,
        0,
        10,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
      ]);
      final b = DifluidDriver.frame(3, 0, [
        0,
        0,
        0,
        20,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
      ]);
      expect(DifluidDriver().parse([...a, ...b]).weights, [1.0, 2.0]);
    });

    test('Microbalance and Ti by their characteristic', () {
      final d = DifluidDriver();
      d.pick(only({DifluidDriver.microbalanceChar}));
      expect(d.details, 'Microbalance');
      d.pick(only({DifluidDriver.tiChar}));
      expect(d.details, 'Microbalance Ti');
      expect(() => d.pick(only({})), throwsA(isA<ScaleSetupException>()));
      expect(d.matches('Microbalance Ti'), isTrue);
      expect(d.matches('DiFluid MB'), isTrue);
      expect(d.reportsFlow, isTrue);
    });
  });

  group('Varia AKU', () {
    final d = VariaDriver();

    test('names', () {
      for (final n in [
        'Varia AKU',
        'VARIA AKU PRO',
        'AKU MINI',
        'AKU SCALE',
        'Varia-AKU-Micro',
      ]) {
        expect(d.matches(n), isTrue, reason: n);
      }
      expect(d.matches('Decent Scale'), isFalse);
    });

    test('commands: FA cmd 01 01 xor', () {
      expect(hex(VariaDriver.tareCommand), 'FA 82 01 01 82');
      expect(hex(VariaDriver.timerStart), 'FA 88 01 01 88');
      expect(hex(VariaDriver.timerStop), 'FA 89 01 01 89');
      expect(hex(VariaDriver.timerReset), 'FA 8A 01 01 8A');
    });

    test('weight in hundredths, sign in byte 3 bit 4', () {
      // 0x00 0x30 0x39 = 12345 → 123.45 g.
      expect(d.parse([0xFA, 0x01, 0x03, 0x00, 0x30, 0x39]).weights, [123.45]);
      expect(d.parse([0xFA, 0x01, 0x03, 0x10, 0x01, 0xF4]).weights, [-5.0]);
      // Bits above the value (0x0F) don't leak in: 0x2F → 0x0F.
      expect(d.parse([0xFA, 0x01, 0x03, 0x2F, 0xFF, 0xFF]).weights, [
        0xFFFFF / 100,
      ]);
    });

    test('other packets and short ones are no weight', () {
      expect(d.parse([0xFA, 0x02, 0x03, 0x00, 0x30, 0x39]).weights, isEmpty);
      expect(d.parse([0xFA, 0x01, 0x03, 0x00, 0x30]).weights, isEmpty);
    });

    test('a silent scale gets the firmware hint', () {
      expect(d.silentHint, contains('firmware'));
    });
  });

  group('Eureka Precisa / Solobarista', () {
    final d = EurekaDriver();

    test('exact names only', () {
      expect(d.matches('CFS-9002'), isTrue);
      expect(d.matches('LSJ-001'), isTrue);
      expect(d.matches('lsj-001 '), isTrue);
      expect(d.matches('CFS-9002X'), isFalse);
      expect(scaleModelName('LSJ-001'), 'Eureka Precisa / Solobarista');
      expect(scaleModelName('Decent Scale'), 'Decent Scale');
    });

    test('commands: AA 02 cmd cmd', () {
      expect(hex(EurekaDriver.tareCommand), 'AA 02 31 31');
      expect(hex(EurekaDriver.timerStart), 'AA 02 33 33');
      expect(hex(EurekaDriver.timerStop), 'AA 02 34 34');
      expect(hex(EurekaDriver.timerReset), 'AA 02 35 35');
    });

    test('weight: bytes 7–8 little-endian tenths, byte 6 the sign', () {
      // 0x01F4 = 500 → 50.0 g.
      expect(d.parse([0, 0, 0, 0, 0, 0, 0, 0xF4, 0x01, 0, 0]).weights, [50.0]);
      expect(d.parse([0, 0, 0, 0, 0, 0, 1, 0x0A, 0x00, 0, 0]).weights, [-1.0]);
    });

    test('shorter than 11 bytes is no weight', () {
      expect(d.parse([0, 0, 0, 0, 0, 0, 0, 0xF4, 0x01, 0]).weights, isEmpty);
    });
  });

  group('Timemore', () {
    test('frames: type 01, bytes 8–9 signed big-endian tenths', () {
      expect(TimemoreDriver.parseFrame(h('A55A010000000000 01F4')), 50.0);
      expect(TimemoreDriver.parseFrame(h('A55A010000000000 FF9C')), -10.0);
      // Answer / ack frames, short frames, foreign header.
      expect(TimemoreDriver.parseFrame(h('A55A020000000000 01F4')), isNull);
      expect(TimemoreDriver.parseFrame(h('A55A030000000000 01F4')), isNull);
      expect(TimemoreDriver.parseFrame(h('A55A0100000000 01')), isNull);
      expect(TimemoreDriver.parseFrame(h('5AA5010000000000 01F4')), isNull);
    });

    test('milligrams and the SIG weight measurement', () {
      // 18 500 mg little-endian.
      expect(TimemoreDriver.parseMilligrams([0x44, 0x48, 0x00, 0x00]), 18.5);
      // SI, 0x0004 × 5 g.
      expect(TimemoreDriver.parseWeightMeasurement([0x00, 0x04, 0x00]), 20.0);
      // Imperial, 100 × 0.01 lb = 1 lb.
      expect(
        TimemoreDriver.parseWeightMeasurement([0x01, 0x64, 0x00]),
        closeTo(453.59, 0.01),
      );
      expect(TimemoreDriver.parseWeightMeasurement([0x00, 0xFF, 0xFF]), isNull);
    });

    test('variants in order FFF0, 181A, 181D; unknown throws', () {
      final d = TimemoreDriver();
      d.pick(
        only({
          TimemoreDriver.framesNotify,
          TimemoreDriver.framesWrite,
          TimemoreDriver.weightMeasurement,
        }),
      );
      expect(d.variant, TimemoreVariant.frames);
      d.pick(only({TimemoreDriver.milligramsChar}));
      expect(d.variant, TimemoreVariant.milligrams);
      expect(d.tare, isEmpty);
      d.pick(only({TimemoreDriver.weightMeasurement}));
      expect(d.variant, TimemoreVariant.weightScale);
      expect(() => d.pick(only({})), throwsA(isA<ScaleSetupException>()));
      expect(d.probesUnknown, isTrue);
    });

    test('commands, init and keep-alive as documented', () {
      final d = TimemoreDriver()
        ..pick(only({TimemoreDriver.framesNotify, TimemoreDriver.framesWrite}));
      expect(TimemoreDriver.init.map(hex), [
        'A5 5A 02 13 00 00 00 00',
        'A5 5A 02 08 00 00 00 00',
        'A5 5A 02 05 00 00 00 00',
        'A5 5A 02 02 00 00 00 00',
        'A5 5A 02 06 00 00 00 00',
        'A5 5A 02 0C 00 00 00 00',
      ]);
      expect(d.keepAlive.map(hex), [
        'A5 5A 02 08 00 00 00 00',
        'A5 5A 03 08 00 02 01 00 00 00 25',
      ]);
      expect(d.heartbeatPeriod, const Duration(seconds: 10));
      // Keep-alive first, then the tare frame.
      expect(d.tare.map(hex).last, 'A5 5A 03 0D 00 02 00 00 00 71');
      expect(d.tare, hasLength(3));
      expect(hex(d.startTimer.single), 'A5 5A 03 02 00 01 01 00 20');
      expect(hex(d.stopTimer.single), 'A5 5A 03 02 00 01 02 00 FF D0');
      expect(hex(d.resetTimer.single), 'A5 5A 03 02 00 01 03 00 FF 81');
    });

    test('tare shows 0 at once, until the scale reads ~0 itself', () {
      final d = TimemoreDriver()
        ..pick(only({TimemoreDriver.framesNotify, TimemoreDriver.framesWrite}))
        ..reset();
      List<int> w(int tenths) => [
        0xA5,
        0x5A,
        0x01,
        0,
        0,
        0,
        0,
        0,
        (tenths >> 8) & 0xff,
        tenths & 0xff,
      ];
      expect(d.parse(w(1200)).weights, [120.0]);
      d.onTare(120);
      expect(d.parse(w(1200)).weights, [0.0]);
      expect(d.parse(w(1215)).weights, [1.5]);
      // The scale tared: its own reading counts again.
      expect(d.parse(w(1)).weights, [0.1]);
      expect(d.parse(w(50)).weights, [5.0]);
    });

    test('notify-only variants tare in the app for good', () {
      final d = TimemoreDriver()
        ..pick(only({TimemoreDriver.milligramsChar}))
        ..reset();
      expect(d.parse([0x10, 0x27, 0, 0]).weights, [10.0]);
      d.onTare(10);
      expect(d.parse([0x10, 0x27, 0, 0]).weights, [0.0]);
      expect(d.parse([0x20, 0x4E, 0, 0]).weights, [10.0]);
    });

    test('names; the Basic 2 has no Bluetooth', () {
      final d = TimemoreDriver();
      expect(d.matches('TIMEMORE-DOT'), isTrue);
      expect(d.matches('Timemore Scale'), isTrue);
      expect(d.matches(''), isFalse);
      expect(scaleShortName('TIMEMORE-DOT'), 'Timemore');
    });
  });
}
