import 'dart:async';
import 'dart:io';

import 'package:beand/screens/settings/meticulous_settings_screen.dart';
import 'package:beand/services/connection_log.dart';
import 'package:beand/services/machine_discovery.dart';
import 'package:beand/services/meticulous_auth.dart';
import 'package:beand/services/meticulous_socket_service.dart';
import 'package:beand/theme/app_theme.dart';
import 'package:beand/widgets/meticulous_pairing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_meticulous.dart';

// Device authorization of the Meticulous, against a local stand-in with the
// real HTTP and Socket.IO handshake.
Future<void> until(bool Function() done, String what) async {
  for (var i = 0; i < 500; i++) {
    if (done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('Timed out waiting for: $what');
}

class _NoDiscovery extends MachineDiscovery {
  @override
  Stream<DiscoveredMachine> browse(
    String serviceType, {
    Duration timeout = const Duration(seconds: 4),
  }) => const Stream.empty();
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

  Future<FakeMeticulous> machine({String serial = 'S1'}) async {
    final m = await FakeMeticulous.start(serial: serial);
    addTearDown(m.close);
    return m;
  }

  Future<MeticulousSocketService> app(
    FakeMeticulous m,
    MeticulousTokenStore store,
  ) async {
    final auth = MeticulousAuth(
      store: store,
      deviceName: () async => "bean'd (Test)",
      pollInterval: const Duration(milliseconds: 20),
      pollGrace: const Duration(milliseconds: 100),
    );
    await auth.load();
    final s = MeticulousSocketService(hostname: m.host, auth: auth);
    addTearDown(s.dispose);
    return s;
  }

  bool connected(MeticulousSocketService s) =>
      s.connectionState == MachineConnectionState.connected;

  test('a machine without the requirement: no pairing, no header', () async {
    final m = await machine()
      ..required = false;
    final s = await app(m, InMemoryMeticulousTokenStore());
    s.connect();
    await until(() => connected(s), 'connection');
    await s.fetchProfiles();
    expect(s.auth.needsPairing, isFalse);
    expect(m.handshakes.single, isEmpty);
    expect(m.requests, contains(('/api/v1/profile/list', null)));
    expect(m.requests.where((r) => r.$2 != null), isEmpty);
  });

  test(
    'refused, paired, connected, and still paired after a restart',
    () async {
      final m = await machine();
      final store = InMemoryMeticulousTokenStore();
      final s = await app(m, store);
      s.connect();
      await until(() => s.auth.needsPairing, 'the refusal');
      expect(s.connectionState, MachineConnectionState.error);

      await s.auth.pair();
      await until(() => connected(s), 'connection after pairing');
      expect(m.names, ["bean'd (Test)"]);
      expect(s.auth.needsPairing, isFalse);
      expect(m.handshakes.last, {'token': 'S1-token1'});

      // Both kinds of request carry the token.
      await s.fetchProfiles();
      expect(await s.triggerAction('tare'), isTrue);
      expect(await s.triggerAction('purge'), isTrue);
      for (final path in ['profile/list', 'action/tare', 'action/purge']) {
        expect(m.requests, contains(('/api/v1/$path', 'Bearer S1-token1')));
      }
      expect(log.join('\n'), isNot(contains('S1-token1')));
      expect(log.join('\n'), isNot(contains('CODE')));

      // By its other address: the library shares one socket per address, and
      // the token belongs to the machine anyway.
      final again = await app(m, store);
      again.updateHostname(m.host.replaceFirst('127.0.0.1', 'localhost'));
      again.connect();
      await until(() => connected(again), 'connection after a restart');
      expect(again.auth.needsPairing, isFalse);
      expect(m.names, hasLength(1));
    },
  );

  test('signed out on the machine: asks for pairing again', () async {
    final m = await machine();
    final s = await app(m, InMemoryMeticulousTokenStore());
    s.connect();
    await until(() => s.auth.needsPairing, 'the refusal');
    await s.auth.pair();
    await until(() => connected(s), 'connection');

    m.signOutAll();
    await until(() => s.auth.needsPairing, 'the second refusal');
    await s.auth.pair();
    await until(() => connected(s), 'connection with the new token');
    expect(m.handshakes.last, {'token': 'S1-token2'});
  });

  test('two machines keep their own tokens', () async {
    final a = await machine(serial: 'A');
    final b = await machine(serial: 'B');
    final s = await app(a, InMemoryMeticulousTokenStore());
    s.connect();
    for (final m in [a, b]) {
      s.updateHostname(m.host);
      await until(() => s.auth.needsPairing, 'refusal by ${m.serial}');
      await s.auth.pair();
      await until(() => connected(s), 'connection to ${m.serial}');
    }
    s.updateHostname(a.host);
    await until(() => connected(s), 'back on A without pairing');
    expect(a.names, hasLength(1));
    expect(s.auth.token, 'A-token1');
  });

  test('a refused request is noticed while the socket stands', () async {
    final m = await machine()
      ..required = false;
    final s = await app(m, InMemoryMeticulousTokenStore());
    s.connect();
    await until(() => connected(s), 'connection');
    m.required = true;
    await expectLater(s.fetchProfiles(), throwsException);
    await until(() => s.auth.needsPairing, 'the refusal');
  });

  test('back in front: tries again by itself', () async {
    final m = await machine();
    final s = await app(m, InMemoryMeticulousTokenStore());
    s.connect();
    await until(() => s.auth.needsPairing, 'the refusal');
    m.required = false;
    final now = DateTime.now();
    s.checkStaleAt(now, foreground: false);
    s.checkStaleAt(now, foreground: true);
    await until(() => connected(s), 'connection');
    expect(s.auth.needsPairing, isFalse);
  });

  test('denied, unanswered, busy and locked out', () async {
    final m = await machine();
    final s = await app(m, InMemoryMeticulousTokenStore());
    final auth = s.auth;

    m.answer = 'denied';
    await auth.pair();
    expect(auth.phase, PairingPhase.denied);

    m.answer = 'expired';
    await auth.pair();
    expect(auth.phase, PairingPhase.expired);

    // The machine never says so itself.
    m.answer = 'pending';
    await auth.pair();
    expect(auth.phase, PairingPhase.expired);

    m.requestStatus = 409;
    await auth.pair();
    expect(auth.failure, 'The machine is already asking');

    m.requestStatus = 429;
    await auth.pair();
    expect(auth.failure, 'Too many attempts, wait 30 s');
    expect(auth.token, isNull);
  });

  test('cancelled: a later Allow changes nothing', () async {
    final m = await machine()
      ..answer = 'pending';
    final s = await app(m, InMemoryMeticulousTokenStore());
    final pairing = s.auth.pair();
    await until(() => m.names.isNotEmpty, 'the question');
    s.auth.cancel();
    m.answer = 'approved';
    await pairing;
    expect(s.auth.phase, PairingPhase.idle);
    expect(s.auth.token, isNull);
  });

  test('the token goes to the machine only', () async {
    final auth = MeticulousAuth(
      store: InMemoryMeticulousTokenStore(
        '{"last":"S1","tokens":{"S1":"secret"}}',
      ),
    )..host = () => 'machine.invalid';
    addTearDown(auth.dispose);
    await auth.load();
    final seen = <String, String?>{};
    final client = MeticulousHttpClient(
      auth,
      MockClient((r) async {
        seen[r.url.host] = r.headers['Authorization'];
        return http.Response('', 200);
      }),
    );
    await client.get(Uri.parse('http://machine.invalid/api/v1/history'));
    await client.get(Uri.parse('http://elsewhere.invalid/api/v1/history'));
    expect(seen, {
      'machine.invalid': 'Bearer secret',
      'elsewhere.invalid': null,
    });
  });

  testWidgets('the pairing row says what to do and can be cancelled', (
    tester,
  ) async {
    final asked = Completer<http.Response>();
    final auth = MeticulousAuth(
      deviceName: () async => 'x',
      client: MockClient((_) => asked.future),
    )..host = () => 'machine.invalid';
    addTearDown(auth.dispose);
    // A narrow phone: nothing may overflow.
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(width: 296, child: MeticulousPairing(auth: auth)),
          ),
        ),
      ),
    );
    expect(find.text("Allow bean'd once on the machine"), findsOneWidget);
    await tester.tap(find.text('Pair'));
    await tester.pump();
    expect(find.text('Choose Allow on the machine…'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(find.text('Pair'), findsOneWidget);
    asked.complete(http.Response('', 409));
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('Pair'), findsOneWidget);
  });

  testWidgets('Home and Settings show the pairing while refused', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final auth = MeticulousAuth(
      client: MockClient((_) async => http.Response('{"serial":"S1"}', 200)),
    );
    final service = MeticulousSocketService(
      hostname: 'machine.invalid',
      auth: auth,
    );
    addTearDown(service.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<MeticulousSocketService>.value(
        value: service,
        child: MaterialApp(
          theme: buildAppTheme(),
          home: Column(
            children: [
              const MeticulousPairingBanner(),
              Expanded(
                child: MeticulousSettingsScreen(discovery: _NoDiscovery()),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(MeticulousPairing), findsNothing);

    service.connectionState = MachineConnectionState.error;
    await auth.refused(null);
    await tester.pump();
    // On Home and in Settings.
    expect(find.byType(MeticulousPairing), findsNWidgets(2));
    expect(find.textContaining('Not paired'), findsOneWidget);

    auth.accepted();
    await tester.pump();
    expect(find.byType(MeticulousPairing), findsNothing);
  });
}
