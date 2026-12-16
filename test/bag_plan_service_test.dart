import 'package:beand/database/database.dart';
import 'package:beand/models/bag_plan.dart';
import 'package:beand/screens/beans/bag_plan_section.dart';
import 'package:beand/screens/beans/bean_widgets.dart';
import 'package:beand/screens/live/plan_dose_hint.dart';
import 'package:beand/services/app_settings.dart';
import 'package:beand/services/bag_plan_service.dart';
import 'package:beand/theme/app_theme.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  late AppDatabase db;
  late BagPlanService service;
  late List<(String, List<String>)> told;
  final now = DateTime(2026, 12, 7, 9);

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<int> bag(double weight) async => (await db.insertBean(
    BeansCompanion.insert(
      openedAt: Value(DateTime(2026)),
      name: 'Gatomboya',
      weightGrams: Value(weight),
    ),
  )).id;

  Future<void> shot(
    int? bean,
    double dose, {
    DateTime? at,
    bool pourOver = false,
  }) => db
      .into(db.shots)
      .insert(
        ShotsCompanion.insert(
          timestamp: at ?? now,
          beanId: Value(bean),
          doseGrams: Value(dose),
          profileName: Value(pourOver ? 'V60' : 'Slow Bloom'),
          machine: Value(pourOver ? 'pourover' : 'meticulous'),
          finalWeight: Value(pourOver ? dose * 16 : 36),
        ),
      );

  Future<void> open({SharedPreferences? prefs}) async {
    service = BagPlanService(
      database: db,
      settings: AppSettings(),
      prefs: prefs,
      now: () => now,
      onReady: (bean, plans) async => told.add((
        bean.name,
        planNotificationText(
          plans,
          service.usualOf(bean.id),
          service.usualPourOver,
        ).split('\n'),
      )),
    )..start();
    await settle();
  }

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    told = [];
  });

  tearDown(() async {
    service.dispose();
    await db.close();
  });

  test('a shot into reach of the plans tells once, with A and B', () async {
    final id = await bag(130);
    final old = now.subtract(const Duration(days: 2));
    await shot(null, 15, at: old, pourOver: true); // the usual pour over
    for (var i = 0; i < 3; i++) {
      await shot(id, 18, at: old); // 76 g left
    }
    await open();
    expect(service.leftOf(id), 76);
    // 76 g is in reach already: nothing said at start.
    expect(told, isEmpty);
    expect(service.plansFor(id).first.shots, 4);
  });

  test('switched off: no plans, the chosen one is taken back, no '
      'notification when switched on again', () async {
    final id = await bag(130);
    for (var i = 0; i < 3; i++) {
      await shot(id, 18); // 76 g left, just made
    }
    await open();
    service.choose(id, service.plansFor(id).first);
    expect(service.activeFor(id), isNotNull);

    await service.settings.setFinishBags(false);
    expect(service.plansFor(id), isEmpty);
    expect(service.activeFor(id), isNull);
    expect(service.takeBack(id, pourOver: false), now);
    expect(service.takeBack(id, pourOver: true), isNull);

    await service.settings.setFinishBags(true);
    await settle();
    expect(service.plansFor(id), isNotEmpty);
    expect(service.activeFor(id), isNull);
    expect(told, isEmpty);
  });

  test('notification when a fresh shot brings the bag into reach', () async {
    final id = await bag(200);
    final old = now.subtract(const Duration(days: 2));
    await shot(null, 15, at: old, pourOver: true);
    for (var i = 0; i < 5; i++) {
      await shot(id, 18, at: old); // 110 g left: not yet
    }
    await open();
    expect(service.plansFor(id), isEmpty);
    service.toggleCollapsed(id); // folded earlier
    await shot(id, 18); // 92 g: still more than five
    await settle();
    expect(told, isEmpty);
    await shot(id, 18); // 74 g
    await settle();
    expect(told.single.$1, 'Gatomboya');
    expect(service.collapsed(id), isFalse, reason: 'new in reach: unfolded');
    // Folded once seen, it stays folded.
    service.toggleCollapsed(id);
    await shot(id, 18); // 56 g
    await settle();
    expect(service.collapsed(id), isTrue);
    expect(told.single.$2, [
      'A: 4 × 18.5 g · Meticulous · Slow Bloom',
      'B: 3 × 18 g + 20 g · Meticulous + pour over · V60 · 320 g water · 1:16',
    ]);
  });

  test('a chosen plan counts down and works the doses out anew', () async {
    final id = await bag(130);
    final old = now.subtract(const Duration(days: 2));
    await shot(null, 15, at: old, pourOver: true);
    for (var i = 0; i < 4; i++) {
      await shot(id, 18, at: old); // 58 g left
    }
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await open(prefs: prefs);
    final b = service.plansFor(id).last; // 2 × 19 g + 20 g
    expect(planLabel(b), '2 × 19 g + 20 g');
    service.choose(id, b);
    expect(service.chosenVariant(id), PlanVariant.b);
    await shot(id, 19, at: now.add(const Duration(minutes: 1)));
    await settle();
    final left = service.activeFor(id)!;
    expect((left.shots, left.brews), (1, 1));
    expect(left.shotDose + left.brewDose, closeTo(39, 0.001));

    // Kept over a restart.
    service.dispose();
    await open(prefs: prefs);
    expect(service.chosenVariant(id), PlanVariant.b);

    // Tapping it again takes it back.
    service.choose(id, b);
    expect(service.chosenVariant(id), isNull);
  });

  testWidgets('Beans tab section folds; the Pre card shows dose ×n', (
    tester,
  ) async {
    late int id;
    await tester.runAsync(() async {
      id = await bag(130);
      final old = now.subtract(const Duration(days: 2));
      await shot(null, 15, at: old, pourOver: true);
      for (var i = 0; i < 4; i++) {
        await shot(id, 18, at: old);
      }
      await open();
    });
    await tester.pumpWidget(
      ChangeNotifierProvider<BagPlanService>.value(
        value: service,
        child: MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  BagPlanPills(beanId: id),
                  BagPlanToggle(beanId: id),
                  PlanDoseHint.of(context, id, pourOver: false) ??
                      const Text('no hint'),
                  PlanDoseHint.of(context, id, pourOver: true) ??
                      const Text('no brew hint'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('2 × 19 g + 20 g'), findsOneWidget);
    // The machine as a badge, not a word.
    expect(find.textContaining('V60 · 320 g water · 1:16'), findsOneWidget);
    expect(find.textContaining('Slow Bloom · 1 g stay'), findsOneWidget);
    expect(find.textContaining('Meticulous'), findsNothing);
    expect(
      find.byKey(const ValueKey('bag-plan-badge-meticulous')),
      findsNWidgets(2),
    );
    expect(
      find.byKey(const ValueKey('bag-plan-badge-pourover')),
      findsOneWidget,
    );
    expect(find.text('no hint'), findsOneWidget);

    await tester.tap(find.text('2 × 19 g + 20 g'));
    await tester.pump();
    expect(find.text('× 2'), findsOneWidget);
    expect(find.text('× 1'), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('bag-plan-toggle-$id')));
    await tester.pump();
    expect(find.text('2 × 19 g + 20 g'), findsNothing);
    await tester.runAsync(() async {
      service.dispose();
      await db.close();
      db = AppDatabase(NativeDatabase.memory());
      service = BagPlanService(database: db, settings: AppSettings());
    });
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('folded, the arrow under the ring keeps the row as low', (
    tester,
  ) async {
    late Bean bean;
    service = BagPlanService(database: db, settings: AppSettings());
    await tester.runAsync(() async {
      bean = await db.insertBean(
        BeansCompanion.insert(
          openedAt: Value(DateTime(2026, 12)),
          name: 'Gatomboya',
        ),
      );
    });
    Future<double> height({Widget? footer, Widget? details}) async {
      await tester.pumpWidget(
        ChangeNotifierProvider<AppSettings>.value(
          value: AppSettings(),
          child: MaterialApp(
            theme: buildAppTheme(),
            home: Scaffold(
              body: Column(
                children: [
                  BeanRow(
                    bean: bean,
                    onTap: () {},
                    ringFooter: footer,
                    details: details,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      return tester.getSize(find.byType(BeanRow)).height;
    }

    // Ring and arrow together are the target that folds.
    var taps = 0;
    await tester.pumpWidget(
      ChangeNotifierProvider<AppSettings>.value(
        value: AppSettings(),
        child: MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: BeanRow(
              bean: bean,
              onTap: () {},
              ringFooter: const SizedBox(
                key: ValueKey('footer'),
                width: 40,
                height: 13,
              ),
              onRingFooterTap: () => taps++,
            ),
          ),
        ),
      ),
    );
    final footer = tester.getCenter(find.byKey(const ValueKey('footer')));
    await tester.tapAt(footer);
    // Above the arrow: on the ring (or the days in its place).
    await tester.tapAt(footer - const Offset(0, 14));
    expect(taps, 2);

    final plain = await height();
    expect(await height(footer: const SizedBox(width: 40, height: 13)), plain);
    expect(
      await height(
        footer: const SizedBox(width: 40, height: 13),
        details: const SizedBox(height: 60),
      ),
      greaterThan(plain),
    );
  });
}
