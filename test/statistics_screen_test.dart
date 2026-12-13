import 'dart:convert';

import 'package:beand/database/database.dart';
import 'package:beand/screens/beans/bean_form_screen.dart';
import 'package:beand/screens/settings/statistics_screen.dart';
import 'package:beand/models/gear.dart';
import 'package:beand/services/app_settings.dart';
import 'package:beand/services/gear_store.dart';
import 'package:beand/theme/app_theme.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('shows the three tabs with real numbers', (tester) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.runAsync(() async {
      final bean = await db.insertBean(
        BeansCompanion.insert(
          name: 'Kiambu AA',
          roaster: const Value('Square Mile'),
          country: const Value('Kenya'),
          variety: const Value('SL28'),
          processing: const Value('Washed'),
        ),
      );
      final now = DateTime.now();
      for (var i = 0; i < 3; i++) {
        await db.insertShotWithReadings(
          ShotsCompanion.insert(
            timestamp: now.subtract(Duration(days: i, hours: 1)),
            machine: const Value('meticulous'),
            beanId: Value(bean.id),
            profileName: Value(i == 0 ? 'Turbo' : 'Classic'),
            doseGrams: const Value(18),
            finalWeight: const Value(36),
            durationMs: Value(25000 + i * 5000),
          ),
          [],
        );
      }
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppDatabase>.value(value: db),
          ChangeNotifierProvider<AppSettings>.value(value: AppSettings()),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const StatisticsScreen(),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();

    expect(find.text('OVERVIEW'), findsOneWidget);
    expect(find.text('3'), findsWidgets); // shots
    expect(find.text('RECORDS'), findsOneWidget);
    expect(find.text('25.0 s'), findsOneWidget);
    // Earliest and latest coffee are records now.
    expect(find.text('Earliest coffee'), findsOneWidget);
    expect(find.text('Latest coffee'), findsOneWidget);

    // The stacked bar really has height (it once rendered only the legend).
    final bar = find.descendant(
      of: find.byType(ClipRRect),
      matching: find.byType(ColoredBox),
    );
    expect(tester.getSize(bar.first).height, 10);
    expect(find.byIcon(Icons.info_outline), findsNothing);
    // Averages carry a ⌀; the bag numbers live in the overview.
    expect(find.text('BAG LASTS'), findsOneWidget);
    expect(find.text('PER DAY'), findsOneWidget);
    expect(find.textContaining('⌀', findRichText: true), findsOneWidget);

    await tester.tap(find.text('Beans').first);
    await tester.pump();
    expect(find.text('Square Mile'), findsOneWidget);
    // Countries and varieties lead the Beans tab.
    expect(find.text('COFFEE COUNTRIES'), findsOneWidget);
    expect(find.textContaining('profiles unlocked'), findsNothing);
    expect(find.textContaining('Next to try'), findsNothing);
    expect(find.text('BAGS'), findsNothing);
    expect(find.text('VARIETIES'), findsOneWidget);

    // The counter says what it counts.
    expect(find.textContaining('unlocked', findRichText: true), findsOneWidget);
    expect(
      find.text('Drink more coffee to unlock more countries'),
      findsOneWidget,
    );
    // No beans listed under the countries (user 2026-12-13).
    expect(
      find.byWidgetPredicate((w) => '${w.key}'.contains('country-bean-')),
      findsNothing,
    );

    // Countries and varieties carry the same small arrow as the bags.
    expect(find.byKey(const ValueKey('country-arrow-KE')), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) => '${w.key}'.contains('variety-arrow-')),
      findsWidgets,
    );

    // A country opens its sheet with the unlocked profile.
    await tester.tap(find.text('Kenya').first);
    await tester.pumpAndSettle();
    expect(find.text('PROFILE'), findsOneWidget);
    // Overline in the accent above the title, roaster above the bean.
    expect(find.text('AFRICA'), findsOneWidget);
    expect(find.text('SQUARE MILE'), findsOneWidget);
    expect(find.textContaining('UNLOCKED'), findsOneWidget);
    expect(find.textContaining('blackcurrant'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Profiles').first);
    await tester.pump();
    expect(find.text('Classic'), findsOneWidget);
    expect(find.text('Turbo'), findsOneWidget);
  });

  testWidgets('a bag in a country sheet opens the bean, back returns', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    late int bagId;
    await tester.runAsync(() async {
      final bean = await db.insertBean(
        BeansCompanion.insert(
          name: 'Kiambu AA',
          roaster: const Value('Square Mile'),
          country: const Value('Kenya'),
        ),
      );
      bagId = bean.id;
      await db.insertShotWithReadings(
        ShotsCompanion.insert(
          timestamp: DateTime.now().subtract(const Duration(hours: 1)),
          machine: const Value('meticulous'),
          beanId: Value(bean.id),
          doseGrams: const Value(18),
        ),
        [],
      );
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppDatabase>.value(value: db),
          ChangeNotifierProvider<AppSettings>.value(value: AppSettings()),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const StatisticsScreen(),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
    await tester.tap(find.text('Beans').first);
    await tester.pump();
    await tester.tap(find.text('Kenya').first);
    await tester.pumpAndSettle();

    expect(find.byKey(ValueKey('stat-bag-arrow-$bagId')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('stat-bag-$bagId')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BeanFormScreen), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(BeanFormScreen), findsNothing);
    expect(find.text('SQUARE MILE'), findsOneWidget, reason: 'sheet again');
    expect(find.byType(StatisticsScreen), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  });

  testWidgets('bags not brewed yet show grey in the countries and sheets', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    late int frozenId;
    await tester.runAsync(() async {
      final kiambu = await db.insertBean(
        BeansCompanion.insert(name: 'Kiambu AA', country: const Value('Kenya')),
      );
      await db.insertBean(
        BeansCompanion.insert(
          name: 'Esmeralda',
          country: const Value('Panama'),
          openedAt: Value(DateTime.now()),
        ),
      );
      frozenId = (await db.insertBean(
        BeansCompanion.insert(
          name: 'Janson',
          country: const Value('Panama'),
          frozenDate: Value(DateTime.now()),
        ),
      )).id;
      // Closed and not frozen: stays out.
      await db.insertBean(
        BeansCompanion.insert(name: 'Shelf', country: const Value('Panama')),
      );
      await db.insertShotWithReadings(
        ShotsCompanion.insert(
          timestamp: DateTime.now().subtract(const Duration(hours: 1)),
          machine: const Value('meticulous'),
          beanId: Value(kiambu.id),
          doseGrams: const Value(18),
        ),
        [],
      );
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppDatabase>.value(value: db),
          ChangeNotifierProvider<AppSettings>.value(value: AppSettings()),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const StatisticsScreen(),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
    await tester.tap(find.text('Beans').first);
    await tester.pump();

    // Panama is listed under "Mine", grey, but not unlocked.
    expect(find.text('not brewed yet'), findsOneWidget);
    await tester.tap(find.text('Panama').first);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('first cup unlocks', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Esmeralda'), findsOneWidget);
    expect(find.text('Janson'), findsOneWidget);
    expect(find.text('Shelf'), findsNothing);

    // A waiting bag opens too.
    expect(find.byKey(ValueKey('stat-bag-arrow-$frozenId')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('stat-bag-$frozenId')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BeanFormScreen), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  });

  testWidgets('the chosen period survives an app restart', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final settings = AppSettings();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppDatabase>.value(value: db),
          ChangeNotifierProvider<AppSettings>.value(value: settings),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const StatisticsScreen(),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();

    await tester.tap(find.text('Year'));
    await tester.pump();
    expect(settings.statisticsPeriod, 'year');
    expect(find.text('last 12 months'), findsOneWidget);

    // A fresh start reads it back.
    final reloaded = await tester.runAsync(AppSettings.load);
    expect(reloaded!.statisticsPeriod, 'year');
  });

  testWidgets('a new shot shows up while the page stays open', (tester) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    late Bean bean;
    await tester.runAsync(() async {
      bean = await db.insertBean(
        BeansCompanion.insert(
          name: 'Priced',
          cost: const Value(20),
          weightGrams: const Value(250),
        ),
      );
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppDatabase>.value(value: db),
          ChangeNotifierProvider<AppSettings>.value(
            value: AppSettings(statisticsPeriod: 'all'),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const StatisticsScreen(),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(find.text('–'), findsWidgets); // no value brewed yet

    // 50 g × 20 € / 250 g = 4 €.
    await tester.runAsync(
      () => db.insertShotWithReadings(
        ShotsCompanion.insert(
          timestamp: DateTime.now(),
          machine: const Value('meticulous'),
          beanId: Value(bean.id),
          doseGrams: const Value(50),
        ),
        [],
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(find.textContaining('4'), findsWidgets);
    expect(find.text('€ 4'), findsOneWidget);
  });

  testWidgets('changes in the background reload once the app is back', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    late Bean bean;
    await tester.runAsync(() async {
      bean = await db.insertBean(
        BeansCompanion.insert(
          name: 'Priced',
          cost: const Value(20),
          weightGrams: const Value(250),
        ),
      );
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppDatabase>.value(value: db),
          ChangeNotifierProvider<AppSettings>.value(
            value: AppSettings(statisticsPeriod: 'all'),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const StatisticsScreen(),
        ),
      ),
    );
    Future<void> settle() async {
      await tester.pump(const Duration(milliseconds: 500));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }

    await settle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.runAsync(
      () => db.insertShotWithReadings(
        ShotsCompanion.insert(
          timestamp: DateTime.now(),
          machine: const Value('meticulous'),
          beanId: Value(bean.id),
          doseGrams: const Value(50),
        ),
        [],
      ),
    );
    await settle();
    expect(find.text('€ 4'), findsNothing); // not reloaded in the background

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle();
    expect(find.text('€ 4'), findsOneWidget);
  });

  testWidgets('Gear: grinders by coffee ground, filters with stock', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const grinder = Gear(
      id: 'g1',
      type: GearType.grinder,
      brand: 'Zerno',
      model: 'Z1',
      specs: {'activeBurr': 'SSP HU'},
    );
    const filter = Gear(
      id: 'f1',
      type: GearType.filter,
      brand: 'Sibarist',
      model: 'Fast',
      stock: 77,
    );
    SharedPreferences.setMockInitialValues({
      GearStore.gearPrefKey: jsonEncode([
        grinder.toJson(),
        filter.toJson(),
        const Gear(
          id: 'm1',
          type: GearType.machine,
          brand: 'Meticulous',
          model: 'Espresso',
        ).toJson(),
        const Gear(
          id: 'g2',
          type: GearType.grinder,
          brand: 'Niche',
          model: 'Zero',
        ).toJson(),
      ]),
      GearStore.chainsPrefKey: jsonEncode([
        const BrewChain(
          id: 'c1',
          name: 'Light roast',
          gearIds: ['g1', 'f1'],
        ).toJson(),
      ]),
    });
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    late GearStore store;
    final settings = AppSettings(statisticsPeriod: 'all');
    await tester.runAsync(() async {
      store = await GearStore.load();
      final bean = await db.insertBean(
        BeansCompanion.insert(
          name: 'Guji Hambela',
          roaster: const Value('April'),
        ),
      );
      for (var i = 0; i < 2; i++) {
        await db.insertShotWithReadings(
          ShotsCompanion.insert(
            timestamp: DateTime.now().subtract(Duration(days: i)),
            machine: const Value('meticulous'),
            doseGrams: const Value(18),
            grinder: const Value('Z1'),
            burrs: const Value('SSP HU'),
            gearIds: const Value('m1,g1,f1'),
            brewChainId: const Value('c1'),
            beanId: Value(bean.id),
            grindSize: const Value('2.5'),
            durationMs: const Value(28000),
          ),
          [],
        );
      }
      // The same bean on the other grinder.
      await db.insertShotWithReadings(
        ShotsCompanion.insert(
          timestamp: DateTime.now(),
          machine: const Value('meticulous'),
          doseGrams: const Value(18),
          gearIds: const Value('g2'),
          beanId: Value(bean.id),
          grindSize: const Value('14'),
          durationMs: const Value(32000),
        ),
        [],
      );
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppDatabase>.value(value: db),
          ChangeNotifierProvider<AppSettings>.value(value: settings),
          ChangeNotifierProvider<GearStore>.value(value: store),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const StatisticsScreen(),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    await tester.tap(find.text('Gear'));
    await tester.pump();

    expect(find.text('GRINDERS'), findsOneWidget);
    expect(find.text('36 g'), findsOneWidget);
    // Machines get their own block, at the very top.
    expect(find.text('MACHINES'), findsOneWidget);
    expect(find.text('OTHER GEAR'), findsNothing);
    expect(
      tester.getTopLeft(find.text('MACHINES')).dy,
      lessThan(tester.getTopLeft(find.text('GRINDERS')).dy),
    );
    expect(find.text('FILTERS'), findsOneWidget);
    expect(find.text('used 2 · 77 left in stock'), findsOneWidget);
    expect(find.text('LIGHT ROAST'), findsNothing);
    expect(find.text('Light roast'), findsOneWidget);
    // No ratings on gear.
    expect(find.textContaining('★'), findsNothing);

    expect(find.text('NEW'), findsNothing);
    expect(find.text('coffee through'), findsNothing);
    expect(find.text('GRINDER VS. GRINDER'), findsOneWidget);
    // The rules sit behind the ⓘ at the heading.
    await tester.tap(
      find.descendant(
        of: find
            .ancestor(
              of: find.text('GRINDER VS. GRINDER'),
              matching: find.byType(Row),
            )
            .first,
        matching: find.byIcon(Icons.info_outline),
      ),
    );
    await tester.pump();
    expect(find.textContaining('same profile'), findsOneWidget);
    await tester.tap(find.text('GRINDER VS. GRINDER'));
    await tester.pump();
    expect(find.text('28 s'), findsOneWidget);
    expect(find.text('32 s'), findsOneWidget);

    await tester.tap(find.text('Z1').first);
    await tester.pumpAndSettle();
    expect(find.text('BURRS'), findsOneWidget);
    expect(find.text('SSP HU'), findsOneWidget);

    // Beans ground folds, and stays folded for the next sheet.
    // (The bean also stands in the grinder comparison behind the sheet.)
    Finder inSheet(String text) => find.descendant(
      of: find.byType(DraggableScrollableSheet),
      matching: find.text(text),
    );
    expect(inSheet('Guji Hambela'), findsOneWidget);
    await tester.tap(find.text('BEANS GROUND'));
    await tester.pumpAndSettle();
    expect(inSheet('Guji Hambela'), findsNothing);
    expect(settings.gearBeansOpen, isFalse);
  });
}
