import 'dart:async';
import 'dart:typed_data';

import 'package:beand/scale/bookoo_driver.dart';
import 'package:beand/scale/brew_scale.dart';
import 'package:beand/sensors/pressure_sensor.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A radio whose connections succeed at once; records the writes and lets
/// the test send readings.
class _Radio implements FlutterReactiveBle {
  final writes = <(Uuid, List<int>, bool)>[];
  final subscribed = <Uuid>[];
  final batteryReads = <Uuid>[];
  final notify = StreamController<List<int>>.broadcast();

  @override
  Stream<BleStatus> get statusStream => Stream.value(BleStatus.ready);

  @override
  Stream<ConnectionStateUpdate> connectToDevice({
    required String id,
    Map<Uuid, List<Uuid>>? servicesWithCharacteristicsToDiscover,
    Duration? connectionTimeout,
  }) {
    final c = StreamController<ConnectionStateUpdate>();
    c.add(
      ConnectionStateUpdate(
        deviceId: id,
        connectionState: DeviceConnectionState.connected,
        failure: null,
      ),
    );
    return c.stream;
  }

  @override
  Stream<List<int>> subscribeToCharacteristic(QualifiedCharacteristic c) {
    subscribed.add(c.characteristicId);
    return notify.stream;
  }

  @override
  Future<void> writeCharacteristicWithResponse(
    QualifiedCharacteristic c, {
    required List<int> value,
  }) async => writes.add((c.characteristicId, value, true));

  @override
  Future<void> writeCharacteristicWithoutResponse(
    QualifiedCharacteristic c, {
    required List<int> value,
  }) async => writes.add((c.characteristicId, value, false));

  @override
  Future<List<int>> readCharacteristic(QualifiedCharacteristic c) async {
    batteryReads.add(c.characteristicId);
    return [50];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _tick() => Future<void>.delayed(const Duration(milliseconds: 20));

List<int> _packet(int centibar, int battery) => [
  0x02, 0x1B, 0x00, 0x00, //
  centibar >> 8, centibar & 0xFF, battery, 0x00, 0x00, 0x00,
];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Bookoo Espresso Monitor driver', () {
    const d = BookooMonitorDriver();

    test('reading: pressure × 100 big-endian, battery in byte 7', () {
      final p = d.parse(_packet(912, 76))!;
      expect(p.bar, 9.12);
      expect(p.battery, 76);
      expect(d.parse(_packet(0, 100))!.bar, 0);
      // Not a reading.
      expect(d.parse([0x02, 0x1B, 0x00]), isNull);
      // No battery value above 100 %.
      expect(d.parse(_packet(100, 0xFF))!.battery, isNull);
    });

    test('start/stop commands as in the maker\'s table, XOR checksum', () {
      int xor(List<int> b) => b.take(6).fold(0, (a, v) => a ^ v);
      expect(BookooMonitorDriver.start, [2, 0x0C, 1, 0, 0, 0, 0x0F]);
      expect(BookooMonitorDriver.stop, [2, 0x0C, 0, 0, 0, 0, 0x0E]);
      expect(BookooMonitorDriver.start.last, xor(BookooMonitorDriver.start));
      expect(BookooMonitorDriver.stop.last, xor(BookooMonitorDriver.stop));
      expect(d.zeroCommand, isNull);
    });

    test('names: the monitor is a sensor, never a scale', () {
      expect(
        BlePressureSensor.driverFor('BOOKOO_EM 1A2B'),
        isA<BookooMonitorDriver>(),
      );
      expect(
        BlePressureSensor.driverFor('bookoo_em'),
        isA<BookooMonitorDriver>(),
      );
      expect(BlePressureSensor.driverFor('PRS-1'), isA<PressensorDriver>());
      expect(BlePressureSensor.matches('BOOKOO_SC 1'), isFalse);
      expect(BookooDriver().matches('BOOKOO_EM 1A2B'), isFalse);
      expect(BookooDriver().matches('BOOKOO_SC 1'), isTrue);
    });
  });

  test('connecting a monitor: subscribes FF02, starts it, reads come in, '
      'stop on disconnect, no zero', () async {
    final radio = _Radio();
    final sensor = BlePressureSensor(ble: radio);
    await _tick();
    await sensor.connectTo(
      const ScaleCandidate(id: 'em', name: 'BOOKOO_EM 1A2B', rssi: -50),
    );
    expect(sensor.connection, ScaleConnection.connected);
    expect(sensor.shortName, 'Bookoo');
    expect(sensor.logoAsset, 'assets/bookoo/logo.png');
    expect(sensor.logoAssetOnDark, 'assets/bookoo/logo_white.png');
    expect(sensor.canZero, isFalse);
    expect(radio.subscribed, [BookooMonitorDriver.data]);
    expect(radio.writes, [
      (BookooMonitorDriver.command, BookooMonitorDriver.start, true),
    ]);

    final readings = <double>[];
    final sub = sensor.readings.listen((r) => readings.add(r.bar));
    radio.notify.add(_packet(850, 64));
    await _tick();
    expect(readings, [8.5]);
    expect(sensor.bar, 8.5);
    expect(sensor.batteryPercent, 64);

    await sensor.zero();
    expect(radio.writes, hasLength(1));

    await sensor.disconnect();
    expect(radio.writes.last, (
      BookooMonitorDriver.command,
      BookooMonitorDriver.stop,
      true,
    ));
    expect(radio.batteryReads, isEmpty);
    await sub.cancel();
  });

  test('the Pressensor keeps its own way: zero, logo', () async {
    final radio = _Radio();
    final sensor = BlePressureSensor(ble: radio);
    await _tick();
    await sensor.connectTo(
      const ScaleCandidate(id: 'p', name: 'PRS-1234', rssi: -50),
    );
    expect(sensor.shortName, 'Pressensor');
    expect(sensor.logoAsset, 'assets/pressensor/logo.png');
    expect(sensor.canZero, isTrue);
    expect(radio.subscribed, [PressensorDriver.pressure]);
    expect(radio.writes, isEmpty);
    await sensor.zero();
    expect(radio.writes, [
      (PressensorDriver.zeroChar, const [0], false),
    ]);
    radio.notify.add(Uint8List.fromList([0x23, 0x28]));
    await _tick();
    expect(sensor.bar, 9.0);
    await sensor.disconnect();
    expect(radio.writes, hasLength(1));
  });
}
