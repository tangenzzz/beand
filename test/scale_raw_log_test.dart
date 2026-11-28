import 'dart:io';

import 'package:beand/scale/scale_raw_log.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('scale_raw_log');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
  });

  tearDown(() async {
    await ScaleRawLog.clear();
    ScaleRawLog.maxBytes = 512 * 1024;
    dir.deleteSync(recursive: true);
  });

  test('lines wait in memory and are all there when read', () async {
    ScaleRawLog.write('scale-rx', '03 CE 00 00');
    ScaleRawLog.write('scale-tx', 'FA 82 01 01 82');
    // Nothing written yet: one write every few seconds.
    expect(File('${dir.path}/${ScaleRawLog.fileName}').existsSync(), isFalse);
    final lines = await ScaleRawLog.read();
    expect(lines, hasLength(2));
    expect(lines.first, endsWith('scale-rx 03 CE 00 00'));
  });

  test('a full file becomes the older one, at most two are kept', () async {
    ScaleRawLog.maxBytes = 100;
    for (var round = 0; round < 3; round++) {
      for (var i = 0; i < 4; i++) {
        ScaleRawLog.write('scale-rx', 'round $round line $i');
      }
      await ScaleRawLog.flush();
    }
    final lines = await ScaleRawLog.read();
    // Round 0 was dropped, rounds 1 and 2 are left, oldest first.
    expect(lines.first, contains('round 1 line 0'));
    expect(lines.last, contains('round 2 line 3'));
    expect(lines, hasLength(8));
  });

  test('clear removes both files and what was waiting', () async {
    ScaleRawLog.write('scale-rx', 'a');
    await ScaleRawLog.flush();
    ScaleRawLog.write('scale-rx', 'b');
    await ScaleRawLog.clear();
    expect(await ScaleRawLog.read(), isEmpty);
  });
}
