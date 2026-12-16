import 'dart:io';

import 'package:beand/models/meticulous_info.dart';
import 'package:beand/services/connection_log.dart';
import 'package:beand/services/meticulous_socket_service.dart';
import 'package:beand/theme/app_theme.dart';
import 'package:beand/widgets/meticulous_details.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_meticulous.dart';

Future<void> until(bool Function() done, String what) async {
  for (var i = 0; i < 500; i++) {
    if (done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('Timed out waiting for: $what');
}

void main() {
  final log = <String>[];
  setUp(() {
    // The widget test binding answers every request with 400 otherwise.
    HttpOverrides.global = null;
    log.clear();
    ConnectionLog.sink = log.add;
  });
  tearDown(() => ConnectionLog.sink = null);

  test('versions on connect, update progress live, both in the log', () async {
    final m = await FakeMeticulous.start(serial: 'SERIAL42')
      ..required = false;
    addTearDown(m.close);
    final s = MeticulousSocketService(hostname: m.host);
    addTearDown(s.dispose);
    s.connect();
    await until(() => s.machineInfo != null, 'the versions');
    expect(s.machineInfo!.software, '2026M1602-beta');
    expect(s.machineInfo!.firmware, '0.2.24-494-g26937e98');
    expect(s.machineUpdate, isNull);
    await until(
      () => m.requests.any((r) => r.$1.endsWith('OS_update_status')),
      'the question for a running update',
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));

    for (final p in [10, 43]) {
      m.emit('OSUpdate', {'progress': p, 'status': 'DOWNLOADING', 'info': ''});
    }
    await until(() => s.machineUpdate?.progress == 43, 'the progress');
    expect(s.machineUpdate!.phase, MachineUpdatePhase.downloading);

    // Restarted with the new image.
    m.version = '2026M1700-beta';
    s.connect();
    await until(
      () => s.machineInfo?.software == '2026M1700-beta',
      'the new version',
    );
    await until(() => s.machineUpdate == null, 'the update being over');

    final text = log.join('\n');
    expect(
      text,
      contains('software 2026M1602-beta, firmware 0.2.24-494-g26937e98'),
    );
    expect(text, contains('software 2026M1700-beta'));
    // One line per step, not per percent.
    expect('downloading update'.allMatches(text), hasLength(1));
    expect(text, isNot(contains('SERIAL42')));
  });

  test('odd answers', () {
    expect(MachineUpdate.fromJson({'status': 'IDLE', 'progress': 0}), isNull);
    expect(MachineUpdate.fromJson({'status': 'NEW'}), isNull);
    expect(MachineUpdate.fromJson('x'), isNull);
    expect(
      MachineUpdate.fromJson({'status': 'INSTALLING', 'progress': 140})!
          .progress,
      100,
    );
    // Older images have no version, only a build date.
    final old = MeticulousInfo.fromJson({
      'image_version': null,
      'software_version': '2026-01-02 03:04:05',
    });
    expect(old.software, '2026-01-02 03:04:05');
    expect(old.firmware, isNull);
  });

  testWidgets('the rows of the settings card', (tester) async {
    Future<void> show(MachineUpdate? update) => tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 296,
            child: MeticulousDetails(
              info: const MeticulousInfo(
                software: '2026M1602-beta',
                firmware: '0.2.24-494-g26937e98',
              ),
              update: update,
            ),
          ),
        ),
      ),
    );
    await show(null);
    expect(find.text('2026M1602-beta'), findsOneWidget);
    expect(find.text('0.2.24-494-g26937e98'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    await show(const MachineUpdate(MachineUpdatePhase.installing, 43));
    expect(find.text('Installing update'), findsOneWidget);
    expect(find.text('43 %'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    await show(const MachineUpdate(MachineUpdatePhase.failed, 43));
    expect(find.text('Update failed'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });
}
