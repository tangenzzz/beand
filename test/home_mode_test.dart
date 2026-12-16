import 'dart:io';

import 'package:beand/machines/espresso_machine.dart';
import 'package:beand/machines/gaggimate/gaggimate_service.dart';
import 'package:beand/scale/brew_scale.dart';
import 'package:beand/scale/simulated_scale.dart';
import 'package:beand/sensors/pressure_sensor.dart';
import 'package:beand/screens/live/home_mode_bar.dart';
import 'package:beand/screens/settings/connections_screen.dart';
import 'package:beand/screens/settings/home_settings_screen.dart';
import 'package:beand/services/app_settings.dart';
import 'package:beand/services/brew_recipe_store.dart';
import 'package:beand/services/meticulous_socket_service.dart';
import 'package:beand/theme/app_theme.dart';
import 'package:beand/widgets/value_select_row.dart';
import 'package:beand/widgets/gaggimate_icons.dart';
import 'package:beand/widgets/machine_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'support/offline_gaggimate.dart';

import 'package:shared_preferences/shared_preferences.dart';

/// Known sensors without Bluetooth: [select] only remembers the choice.
class FakeSensor extends PressureSensor {
  FakeSensor({this.known = const [], this.selected});

  final List<KnownScale> known;
  String? selected;

  @override
  List<KnownScale> get knownSensors => known;
  @override
  String? get rememberedId => selected;
  @override
  ScaleConnection get connection => ScaleConnection.disconnected;
  @override
  String? get deviceName =>
      known.where((k) => k.id == selected).firstOrNull?.name;
  @override
  double? get bar => null;
  @override
  Stream<PressureReading> get readings => const Stream.empty();
  @override
  String? get error => null;
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
  @override
  Future<void> select(String? id) async {
    selected = id;
    notifyListeners();
  }
}

Widget wrap(
  AppSettings settings,
  Widget child, {
  BrewScale? scale,
  PressureSensor? sensor,
}) => MultiProvider(
  providers: [
    ChangeNotifierProvider<PressureSensor>.value(value: sensor ?? FakeSensor()),
    ChangeNotifierProvider<AppSettings>.value(value: settings),
    ChangeNotifierProvider<MeticulousSocketService>.value(
      value: MeticulousSocketService(hostname: 'unreachable.local'),
    ),
    // The same machine once more under the shared interface: the Pre-Shot
    // card addresses it through that.
    ChangeNotifierProvider<EspressoMachine>.value(
      value: MeticulousSocketService(hostname: 'unreachable.local'),
    ),
    ChangeNotifierProvider<GaggiMateService>.value(value: offlineGaggiMate()),
    ChangeNotifierProvider<BrewScale>.value(value: scale ?? SimulatedScale()),
    ChangeNotifierProvider<BrewRecipeStore>.value(
      value: BrewRecipeStore(
        cacheFile: File('${Directory.systemTemp.path}/no-such-cache.json'),
      ),
    ),
  ],
  child: MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(body: child),
  ),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('activeHomeMode falls back to the first visible mode', () async {
    final settings = AppSettings(homeMode: HomeMode.pourOver);
    expect(settings.activeHomeMode, HomeMode.pourOver);

    await settings.setHomeModeEnabled(HomeMode.pourOver, false);
    expect(settings.activeHomeMode, HomeMode.meticulous);

    await settings.setHomeModeEnabled(HomeMode.meticulous, false);
    expect(settings.enabledHomeModes, isEmpty);
    expect(settings.activeHomeMode, HomeMode.meticulous);
  });

  test('settings persist after load()', () async {
    final settings = await AppSettings.load();
    expect(settings.enabledHomeModes, [HomeMode.meticulous, HomeMode.pourOver]);

    await settings.setHomeModeEnabled(HomeMode.gaggimate, true);
    await settings.setHomeMode(HomeMode.gaggimate);

    final reloaded = await AppSettings.load();
    expect(reloaded.enabledHomeModes, [
      HomeMode.meticulous,
      HomeMode.pourOver,
      HomeMode.gaggimate,
    ]);
    expect(reloaded.activeHomeMode, HomeMode.gaggimate);
  });

  testWidgets('Settings switches show and hide pills in the bar', (
    tester,
  ) async {
    final settings = AppSettings();
    await tester.pumpWidget(wrap(settings, const HomeModeBar()));
    expect(find.text('Meticulous'), findsOneWidget);
    expect(find.text('Pour Over'), findsOneWidget);
    expect(find.byType(GaggiMateWordmark), findsNothing);
    expect(find.byIcon(Icons.bluetooth), findsOneWidget);

    await tester.pumpWidget(wrap(settings, const HomeSettingsScreen()));
    // Pour Over has its own page instead of a switch.
    final switches = find.byType(Switch);
    // Meticulous, GaggiMate (Espresso has its own page too).
    expect(switches, findsNWidgets(2));
    await tester.tap(switches.at(1)); // GaggiMate an
    await tester.tap(find.text('Pour Over'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch)); // Pour Over off
    await tester.pump();
    expect(settings.enabledHomeModes, [
      HomeMode.meticulous,
      HomeMode.gaggimate,
    ]);

    // Fresh tree: otherwise the opened Pour Over page would still be on top.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(wrap(settings, const HomeModeBar()));
    // GaggiMate shows its wordmark instead of the text.
    expect(find.byType(GaggiMateWordmark), findsOneWidget);
    expect(find.text('Pour Over'), findsNothing);
  });

  testWidgets('every Home view carries its History badge', (tester) async {
    final settings = AppSettings();
    await tester.pumpWidget(wrap(settings, const HomeSettingsScreen()));
    final badges = tester
        .widgetList<MachineBadge>(find.byType(MachineBadge))
        .map((b) => b.glyph)
        .toList();
    expect(badges, [
      MachineGlyph.letterM,
      MachineGlyph.gaggiMate,
      MachineGlyph.v60,
      MachineGlyph.portafilter,
    ]);
  });

  testWidgets('Espresso: display name, empty resets', (tester) async {
    final settings = AppSettings();
    await tester.pumpWidget(wrap(settings, const HomeSettingsScreen()));
    await tester.tap(find.text('Espresso'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('espresso-display-name')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('espresso-name-field')),
      '  Lelit Bianca ',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(settings.homeModeName(HomeMode.espresso), 'Lelit Bianca');
    // Page title and the row's subtitle follow.
    expect(find.text('Lelit Bianca'), findsNWidgets(2));

    // Survives a restart.
    final loaded = await AppSettings.load();
    expect(loaded.homeModeName(HomeMode.espresso), 'Lelit Bianca');
    loaded.dispose();

    // Empty goes back to the view's own name.
    await settings.setHomeModeName(HomeMode.espresso, '');
    await tester.pump();
    expect(find.text('Espresso'), findsNWidgets(2));
    final reset = await AppSettings.load();
    expect(reset.homeModeName(HomeMode.espresso), 'Espresso');
    reset.dispose();
  });

  testWidgets('Espresso: the sensor in use is picked from the known ones', (
    tester,
  ) async {
    final settings = AppSettings();
    final sensor = FakeSensor(
      known: const [
        KnownScale(id: 'a', name: 'PRS-0001'),
        KnownScale(id: 'b', name: 'PRS-0002', customName: 'Group head'),
      ],
      selected: 'a',
    );
    await tester.pumpWidget(
      wrap(settings, const HomeSettingsScreen(), sensor: sensor),
    );
    await tester.tap(find.text('Espresso'));
    await tester.pumpAndSettle();
    expect(find.text('PRS-0001'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('espresso-sensor')));
    await tester.pumpAndSettle();
    // None plus every known sensor, the renamed one by its own name.
    expect(find.text('None'), findsOneWidget);
    expect(find.text('Group head'), findsOneWidget);
    // The list sits below the value, not at the card's left edge.
    final valueLeft = tester.getTopLeft(find.text('PRS-0001').first).dx;
    final listLeft = tester.getTopLeft(find.byType(ValueSelectList<String>)).dx;
    expect(listLeft, moreOrLessEquals(valueLeft, epsilon: 1));
    await tester.tap(find.text('Group head'));
    await tester.pumpAndSettle();
    expect(sensor.selected, 'b');

    await tester.tap(find.byKey(const ValueKey('espresso-sensor')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('None').last);
    await tester.pumpAndSettle();
    expect(sensor.selected, isNull);

    // A tap outside closes the list and keeps the choice.
    await tester.tap(find.byKey(const ValueKey('espresso-sensor')));
    await tester.pumpAndSettle();
    expect(find.byType(ValueSelectList<String>), findsOneWidget);
    await tester.tapAt(const Offset(400, 580));
    await tester.pumpAndSettle();
    expect(find.byType(ValueSelectList<String>), findsNothing);
    expect(sensor.selected, isNull);
  });

  testWidgets('Connections → Sensors lists the known sensors', (tester) async {
    final sensor = FakeSensor(
      known: const [
        KnownScale(id: 'a', name: 'PRS-0001'),
        KnownScale(id: 'b', name: 'PRS-0002', customName: 'Group head'),
      ],
      selected: 'a',
    );
    await tester.pumpWidget(
      wrap(AppSettings(), const ConnectionsScreen(), sensor: sensor),
    );
    await tester.tap(find.text('Sensors'));
    await tester.pumpAndSettle();
    expect(find.text('MY SENSORS'), findsOneWidget);
    expect(find.byKey(const ValueKey('known-sensor-a')), findsOneWidget);
    expect(find.text('Group head'), findsOneWidget);
    expect(find.textContaining('In use'), findsOneWidget);
  });

  testWidgets('all pills have the same height, also with the wordmark', (
    tester,
  ) async {
    final settings = AppSettings();
    await settings.setHomeModeEnabled(HomeMode.gaggimate, true);
    await tester.pumpWidget(wrap(settings, const HomeModeBar()));

    double pillHeight(Finder content) => tester
        .getSize(find.ancestor(of: content, matching: find.byType(InkWell)))
        .height;

    final meticulous = pillHeight(find.text('Meticulous'));
    expect(pillHeight(find.text('Pour Over')), meticulous);
    expect(pillHeight(find.byType(GaggiMateWordmark)), meticulous);
  });

  // Only the switch itself toggles; tapping the row label must not.
  testWidgets('Settings → Home: tapping the label does not toggle', (
    tester,
  ) async {
    final settings = AppSettings();
    await tester.pumpWidget(wrap(settings, const HomeSettingsScreen()));
    final before = settings.isHomeModeEnabled(HomeMode.meticulous);

    await tester.tap(find.text('Meticulous'));
    await tester.pump();
    expect(settings.isHomeModeEnabled(HomeMode.meticulous), before);

    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    expect(settings.isHomeModeEnabled(HomeMode.meticulous), !before);
  });

  testWidgets('tapping a pill switches the active mode', (tester) async {
    final settings = AppSettings();
    await tester.pumpWidget(wrap(settings, const HomeModeBar()));
    await tester.tap(find.text('Pour Over'));
    await tester.pump();
    expect(settings.activeHomeMode, HomeMode.pourOver);
  });

  group('tapping the Pour Over pill again', () {
    Future<_CountingScale> tapTwice(
      WidgetTester tester, {
      required bool machine,
      ScaleConnection connection = ScaleConnection.disconnected,
    }) async {
      final scale = _CountingScale(machine: machine, state: connection);
      final settings = AppSettings();
      await tester.pumpWidget(
        wrap(settings, const HomeModeBar(), scale: scale),
      );
      await tester.tap(find.text('Pour Over'));
      await tester.pump();
      expect(scale.connects, 0, reason: 'the first tap only switches');
      await tester.tap(find.text('Pour Over'));
      await tester.pump();
      return scale;
    }

    testWidgets('searches for the Bluetooth scale', (tester) async {
      final scale = await tapTwice(tester, machine: false);
      expect(scale.connects, 1);
    });

    testWidgets('nothing to search with the machine scale', (tester) async {
      final scale = await tapTwice(tester, machine: true);
      expect(scale.connects, 0);
    });

    testWidgets('nothing while connected or already searching', (tester) async {
      for (final state in [
        ScaleConnection.connected,
        ScaleConnection.scanning,
        ScaleConnection.connecting,
      ]) {
        final scale = await tapTwice(tester, machine: false, connection: state);
        expect(scale.connects, 0, reason: '$state');
      }
    });

    testWidgets('another active pill does not search', (tester) async {
      final scale = _CountingScale(
        machine: false,
        state: ScaleConnection.disconnected,
      );
      await tester.pumpWidget(
        wrap(AppSettings(), const HomeModeBar(), scale: scale),
      );
      await tester.tap(find.text('Meticulous'));
      await tester.pump();
      expect(scale.connects, 0);
    });
  });

  group('pill order', () {
    test('moving swaps the visible modes', () async {
      final settings = AppSettings();
      expect(settings.enabledHomeModes, [
        HomeMode.meticulous,
        HomeMode.pourOver,
      ]);

      await settings.reorderEnabledHomeModes(1, 0);
      expect(settings.enabledHomeModes, [
        HomeMode.pourOver,
        HomeMode.meticulous,
      ]);
    });

    // Otherwise hidden modes would jump to the start when shown again.
    test('a hidden mode keeps its place', () async {
      final settings = AppSettings(
        enabledHomeModes: {HomeMode.meticulous, HomeMode.gaggimate},
      );
      expect(settings.enabledHomeModes, [
        HomeMode.meticulous,
        HomeMode.gaggimate,
      ]);

      await settings.reorderEnabledHomeModes(1, 0);
      expect(settings.enabledHomeModes, [
        HomeMode.gaggimate,
        HomeMode.meticulous,
      ]);

      // Pour Over was between the two and still is.
      await settings.setHomeModeEnabled(HomeMode.pourOver, true);
      expect(settings.enabledHomeModes, [
        HomeMode.gaggimate,
        HomeMode.pourOver,
        HomeMode.meticulous,
      ]);
    });

    test('order survives a restart', () async {
      final settings = await AppSettings.load();
      await settings.reorderEnabledHomeModes(1, 0);

      final reloaded = await AppSettings.load();
      expect(reloaded.enabledHomeModes, [
        HomeMode.pourOver,
        HomeMode.meticulous,
      ]);
    });

    // A mode added later must not invalidate a saved order.
    test('unknown and missing modes are cleaned up', () {
      final order = AppSettings.normalizeHomeModeOrder([
        HomeMode.gaggimate,
        HomeMode.gaggimate,
      ]);
      expect(order, hasLength(HomeMode.values.length));
      expect(order.first, HomeMode.gaggimate);
      expect(order.toSet(), HomeMode.values.toSet());
    });

    testWidgets('the bar shows the saved order', (tester) async {
      final settings = AppSettings();
      await settings.reorderEnabledHomeModes(1, 0);

      await tester.pumpWidget(wrap(settings, const HomeModeBar()));
      await tester.pump();

      final pourOver = tester.getRect(find.text('Pour Over'));
      final meticulous = tester.getRect(find.text('Meticulous'));
      expect(
        pourOver.left,
        lessThan(meticulous.left),
        reason: 'Pour Over is now first',
      );
    });
  });
}

class _CountingScale extends SimulatedScale {
  _CountingScale({required this.machine, required this.state});

  final bool machine;
  final ScaleConnection state;
  int connects = 0;

  @override
  bool get isMachineScale => machine;

  @override
  ScaleConnection get connection => state;

  @override
  Future<void> connect() async => connects++;
}
