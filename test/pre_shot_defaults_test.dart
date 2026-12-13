import 'package:beand/machines/espresso_machine.dart';
import 'package:beand/machines/gaggimate/gaggimate_service.dart';
import 'package:beand/database/database.dart';
import 'package:beand/models/gear.dart';
import 'package:beand/models/grind_scale.dart';
import 'package:beand/models/machine_profile.dart';
import 'package:beand/models/machine_status.dart';
import 'package:beand/screens/live/pre_shot_card.dart';
import 'package:beand/services/app_settings.dart';
import 'package:beand/services/bag_plan_service.dart';
import 'package:beand/services/gear_store.dart';
import 'package:beand/services/grinder_store.dart';
import 'package:beand/services/live_shot_service.dart';
import 'package:beand/services/meticulous_socket_service.dart';
import 'package:beand/services/shot_setup.dart';
import 'package:beand/theme/app_theme.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'support/offline_gaggimate.dart';

// Profiles of the test machine (two, as in pre_shot_pickers_test).
class FakeService extends MeticulousSocketService {
  FakeService() : super(hostname: 'unreachable.local');

  static const soup = MachineProfile(
    id: 'p1',
    name: 'Soup',
    temperature: 82,
    finalWeight: 36,
    accentColor: Colors.orange,
  );
  static const classic = MachineProfile(
    id: 'p2',
    name: 'Classic',
    temperature: 93,
    finalWeight: 40,
    accentColor: Colors.blue,
  );

  @override
  Future<List<MachineProfile>> fetchProfiles() async => const [soup, classic];

  @override
  void hoverProfile(String id, String name) {}

  void setIdle() => setPhase('idle');

  void setPhase(String phase, {String? profileId, String? profileName}) {
    latestStatus = MachineStatus.fromJson({
      'name': phase,
      'id': ?profileId,
      'loaded_profile': ?profileName,
    });
    notifyListeners();
  }
}

Future<int> insertShot(
  AppDatabase db, {
  required DateTime at,
  String? profile,
  int? beanId,
  double? dose,
  String? grind,
  String? marker,
}) => db
    .into(db.shots)
    .insert(
      ShotsCompanion.insert(
        timestamp: at,
        profileName: Value(profile),
        beanId: Value(beanId),
        doseGrams: Value(dose),
        grindSize: Value(grind),
        grindMarker: Value(marker),
      ),
    );

void main() {
  test(
    'restoreFromLastShot: profile, bean, dose, grind size from the last shot',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.upsertStoredProfile(
        StoredProfilesCompanion.insert(
          id: 'p2',
          name: 'Classic',
          json: '{"id":"p2","name":"Classic"}',
          fetchedAt: DateTime(2026, 9, 25),
        ),
      );
      final bean = await db.insertBean(BeansCompanion.insert(name: 'Guji'));
      await insertShot(
        db,
        at: DateTime(2026, 9, 24),
        profile: 'Soup',
        dose: 17,
      );
      await insertShot(
        db,
        at: DateTime(2026, 9, 25),
        profile: 'Classic',
        beanId: bean.id,
        dose: 19.5,
        grind: '4.4',
      );

      final setup = ShotSetup.inMemory();
      await setup.restoreFromLastShot(db);

      expect(setup.profileId, 'p2');
      expect(setup.profileName, 'Classic');
      expect(setup.beanId, bean.id);
      expect(setup.doseGrams, 19.5);
      expect(setup.grindSize, 4.4);
    },
  );

  test(
    'restoreFromLastShot: unknown profile and missing values stay as they are',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      // Profile not stored locally -> no ID available, so don't set it.
      await insertShot(
        db,
        at: DateTime(2026, 9, 25),
        profile: 'Von der Maschine gelöscht',
      );

      final setup = ShotSetup.inMemory(doseGrams: 18, grindSize: 3.2);
      await setup.restoreFromLastShot(db);

      expect(setup.profileId, isNull);
      expect(setup.profileName, isNull);
      expect(setup.doseGrams, 18);
      expect(setup.grindSize, 3.2);
    },
  );

  test(
    'restoreFromLastShot: deleted shots (tombstones) do not count',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await insertShot(
        db,
        at: DateTime(2026, 9, 24),
        profile: 'Soup',
        dose: 17,
      );
      await db
          .into(db.shots)
          .insert(
            ShotsCompanion.insert(
              timestamp: DateTime(2026, 9, 25),
              deletedAt: Value(DateTime(2026, 9, 25)),
            ),
          );

      final setup = ShotSetup.inMemory();
      await setup.restoreFromLastShot(db);
      expect(setup.doseGrams, 17);
    },
  );

  test(
    'lastShotWithSetup: shots without dose AND without grind size are skipped',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await insertShot(
        db,
        at: DateTime(2026, 9, 20),
        profile: 'Soup',
        dose: 16,
        grind: '2.0',
      );
      await insertShot(db, at: DateTime(2026, 9, 21), profile: 'Soup');

      final shot = await db.lastShotWithSetup(profileName: 'Soup');
      expect(shot?.doseGrams, 16);
      expect(shot?.grindSize, '2.0');
    },
  );

  testWidgets(
    'Pre Shot: profile on top, choosing a profile carries dose/grind over, '
    'choosing a bean overrides them with the profile+bean combination',
    (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final db = AppDatabase(NativeDatabase.memory());
      late Bean guji;
      late Bean kiambu;
      await tester.runAsync(() async {
        guji = await db.insertBean(BeansCompanion.insert(name: 'Guji'));
        kiambu = await db.insertBean(BeansCompanion.insert(name: 'Kiambu'));
        // Last shot with "Classic" in general: 20.0 g / 5.5.
        await insertShot(
          db,
          at: DateTime(2026, 9, 22),
          profile: 'Classic',
          beanId: kiambu.id,
          dose: 20,
          grind: '5.5',
        );
        // Older shot with "Classic" + Guji: 17.4 g / 2.8.
        await insertShot(
          db,
          at: DateTime(2026, 9, 20),
          profile: 'Classic',
          beanId: guji.id,
          dose: 17.4,
          grind: '2.8',
        );
      });
      final service = FakeService()..setIdle();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<AppDatabase>.value(value: db),
            ChangeNotifierProvider<AppSettings>.value(value: AppSettings()),
            ChangeNotifierProvider<ShotSetup>.value(
              value: ShotSetup.inMemory(),
            ),
            ChangeNotifierProvider<MeticulousSocketService>.value(
              value: service,
            ),
            // The same machine again under the common interface: the
            // pre-shot card talks to it through that.
            ChangeNotifierProvider<EspressoMachine>.value(value: service),
            ChangeNotifierProvider<GaggiMateService>.value(
              value: offlineGaggiMate(),
            ),
            ChangeNotifierProvider<LiveShotService>.value(
              value: MeticulousLiveShotService(service)..start(),
            ),
          ],
          child: MaterialApp(
            theme: buildAppTheme(),
            home: const Scaffold(
              body: SingleChildScrollView(child: PreShotCard()),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();

      // Order: profiles, bean, dose, grind.
      double y(String label) => tester.getTopLeft(find.text(label)).dy;
      expect(y('Profile'), lessThan(y('Bean')));
      expect(y('Bean'), lessThan(y('Dose')));
      expect(y('Dose'), lessThan(y('Grind')));

      // Priority 1: choose profile -> values from the last shot with it.
      await tester.tap(find.text('Select profile'));
      // Let the list fold out before tapping into it.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.textContaining('Classic'));
      // Let the list fold away.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(find.text('20 g'), findsOneWidget);
      expect(find.text('5.5'), findsOneWidget);

      // The profile brought back its last coffee as well.
      expect(find.text('Kiambu'), findsOneWidget);

      // Priority 2: choose a bean already brewed with this profile.
      await tester.tap(find.text('Kiambu'));
      // Let the list fold out before tapping into it.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.tap(find.textContaining('Guji'));
      // Let the list fold away.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(find.text('17.4 g'), findsOneWidget);
      expect(find.text('2.8'), findsOneWidget);

      // Bean without a shot with this profile: values stay.
      await tester.runAsync(() async {
        await db.insertBean(BeansCompanion.insert(name: 'Neu'));
      });
      await tester.pump();
      await tester.tap(find.text('Guji'));
      // Let the list fold away.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.tap(find.textContaining('Neu'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(find.text('17.4 g'), findsOneWidget);
      expect(find.text('2.8'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(Duration.zero);
      await db.close();
    },
  );

  testWidgets('Pre Shot: the grind mark comes along with the grind size '
      '(profile, then profile+bean)', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // A grinder with several index marks in the chain (Monolith).
    final grinders = GrinderStore.inMemory();
    final mono = grinders.add('Monolith', const []);
    grinders.update(
      grinders
          .byId(mono.id)!
          .copyWith(
            scale: const GrindScale(
              step: 0.1,
              max: 9,
              markers: [
                GrindMarker(name: 'Espresso', color: 0xFF4CAF50),
                GrindMarker(name: 'Soup', color: 0xFFE53935, offset: 6.8),
              ],
            ),
          ),
    );
    final gear = grinders.gear
      ..saveChain(BrewChain(id: '', name: 'Bar', gearIds: [mono.id]));
    final setup = ShotSetup.inMemory()..gear = gear;

    final db = AppDatabase(NativeDatabase.memory());
    late Bean guji;
    await tester.runAsync(() async {
      guji = await db.insertBean(BeansCompanion.insert(name: 'Guji'));
      final kiambu = await db.insertBean(BeansCompanion.insert(name: 'Kiambu'));
      // Last "Classic" shot: 5.5 at the green mark.
      await insertShot(
        db,
        at: DateTime(2026, 10, 20),
        profile: 'Classic',
        beanId: kiambu.id,
        dose: 18,
        grind: '5.5',
        marker: 'Espresso',
      );
      // "Classic" + Guji before: 2.8 at the red mark.
      await insertShot(
        db,
        at: DateTime(2026, 10, 19),
        profile: 'Classic',
        beanId: guji.id,
        dose: 18,
        grind: '2.8',
        marker: 'Soup',
      );
    });
    // Set to the other mark before, as after an earlier shot.
    setup.setGrindMarker('Soup');
    final service = FakeService()..setIdle();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppDatabase>.value(value: db),
          ChangeNotifierProvider<AppSettings>.value(value: AppSettings()),
          ChangeNotifierProvider<GearStore>.value(value: gear),
          ChangeNotifierProvider<ShotSetup>.value(value: setup),
          ChangeNotifierProvider<MeticulousSocketService>.value(value: service),
          ChangeNotifierProvider<EspressoMachine>.value(value: service),
          ChangeNotifierProvider<GaggiMateService>.value(
            value: offlineGaggiMate(),
          ),
          ChangeNotifierProvider<LiveShotService>.value(
            value: MeticulousLiveShotService(service)..start(),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const Scaffold(
            body: SingleChildScrollView(child: PreShotCard()),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();

    Future<void> pick(String opener, String item) async {
      await tester.tap(find.text(opener));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.textContaining(item).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }

    await pick('Select profile', 'Classic');
    expect(setup.grindSize, 5.5);
    expect(setup.grindMarker, 'Espresso');

    await pick('Kiambu', 'Guji');
    expect(setup.grindSize, 2.8);
    expect(setup.grindMarker, 'Soup', reason: 'the mark of that shot');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
    await db.close();
  });

  testWidgets(
    'a profile started on the machine replaces the one last chosen in the '
    'app, including dose/grind',
    (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final db = AppDatabase(NativeDatabase.memory());
      await tester.runAsync(() async {
        await insertShot(
          db,
          at: DateTime(2026, 10, 7),
          profile: 'Classic',
          dose: 20,
          grind: '5.5',
        );
      });
      // Soup was last chosen in the app.
      final setup = ShotSetup.inMemory(profileId: 'p1', profileName: 'Soup');
      final service = FakeService()
        ..setPhase('idle', profileId: 'p1', profileName: 'Soup');
      final live = MeticulousLiveShotService(service)..start();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<AppDatabase>.value(value: db),
            ChangeNotifierProvider<AppSettings>.value(value: AppSettings()),
            ChangeNotifierProvider<ShotSetup>.value(value: setup),
            ChangeNotifierProvider<MeticulousSocketService>.value(
              value: service,
            ),
            ChangeNotifierProvider<EspressoMachine>.value(value: service),
            ChangeNotifierProvider<GaggiMateService>.value(
              value: offlineGaggiMate(),
            ),
            ChangeNotifierProvider<LiveShotService>.value(value: live),
          ],
          child: MaterialApp(
            theme: buildAppTheme(),
            home: const Scaffold(
              body: SingleChildScrollView(child: PreShotCard()),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Soup'), findsOneWidget);

      // Only loaded, not started: the choice in the app stays.
      service.setPhase('idle', profileId: 'p2', profileName: 'Classic');
      await tester.pump();
      await tester.pump();
      expect(find.text('Soup'), findsOneWidget);
      expect(setup.profileName, 'Soup');

      // Started on the machine: Classic is heating, so Classic applies.
      service.setPhase('heating', profileId: 'p2', profileName: 'Classic');
      await tester.pump();
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(find.text('Classic'), findsOneWidget);
      expect(find.text('Soup'), findsNothing);
      expect(setup.profileId, 'p2');
      expect(setup.profileName, 'Classic');
      expect(find.text('20 g'), findsOneWidget);
      expect(find.text('5.5'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(Duration.zero);
      live.dispose();
      await db.close();
    },
  );

  testWidgets('a profile started on the machine also brings its bean when the '
      'carousel moves on to another card right away', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    late int kiambuId;
    await tester.runAsync(() async {
      final kiambu = await db.insertBean(BeansCompanion.insert(name: 'Kiambu'));
      kiambuId = kiambu.id;
      await insertShot(
        db,
        at: DateTime(2026, 10, 7),
        profile: 'Classic',
        beanId: kiambu.id,
        dose: 20,
        grind: '5.5',
      );
    });
    final setup = ShotSetup.inMemory(profileId: 'p1', profileName: 'Soup');
    final service = FakeService()
      ..setPhase('idle', profileId: 'p1', profileName: 'Soup');
    final live = MeticulousLiveShotService(service)..start();
    final pages = PageController();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppDatabase>.value(value: db),
          ChangeNotifierProvider<AppSettings>.value(value: AppSettings()),
          ChangeNotifierProvider<ShotSetup>.value(value: setup),
          ChangeNotifierProvider<MeticulousSocketService>.value(value: service),
          ChangeNotifierProvider<EspressoMachine>.value(value: service),
          ChangeNotifierProvider<GaggiMateService>.value(
            value: offlineGaggiMate(),
          ),
          ChangeNotifierProvider<LiveShotService>.value(value: live),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: PageView(
              controller: pages,
              children: const [
                SingleChildScrollView(child: PreShotCard()),
                Text('live'),
                Text('post'),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // Wait for the bean list to arrive.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();

    // Started on the machine; the carousel jumps away at once.
    service.setPhase('heating', profileId: 'p2', profileName: 'Classic');
    pages.jumpToPage(2);
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();

    expect(setup.profileName, 'Classic');
    expect(setup.beanId, kiambuId);
    expect(setup.doseGrams, 20);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
    live.dispose();
    pages.dispose();
    await db.close();
  });

  testWidgets('Pre Shot: with no profile picked in the app, the one loaded '
      'on the machine brings its coffee and dose, also for a bean picked by '
      'hand', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    await tester.runAsync(() async {
      final kiambu = await db.insertBean(BeansCompanion.insert(name: 'Kiambu'));
      final guji = await db.insertBean(BeansCompanion.insert(name: 'Guji'));
      await insertShot(
        db,
        at: DateTime(2026, 12, 10),
        profile: 'Classic',
        beanId: guji.id,
        dose: 17.5,
        grind: '3.0',
      );
      await insertShot(
        db,
        at: DateTime(2026, 12, 12),
        profile: 'Classic',
        beanId: kiambu.id,
        dose: 20,
        grind: '5.5',
      );
    });
    // Nothing picked in the app; the machine has Classic loaded (idle).
    final setup = ShotSetup.inMemory();
    final service = FakeService()
      ..setPhase('idle', profileId: 'p2', profileName: 'Classic');

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppDatabase>.value(value: db),
          ChangeNotifierProvider<AppSettings>.value(value: AppSettings()),
          ChangeNotifierProvider<ShotSetup>.value(value: setup),
          ChangeNotifierProvider<MeticulousSocketService>.value(value: service),
          ChangeNotifierProvider<EspressoMachine>.value(value: service),
          ChangeNotifierProvider<GaggiMateService>.value(
            value: offlineGaggiMate(),
          ),
          ChangeNotifierProvider<LiveShotService>.value(
            value: MeticulousLiveShotService(service)..start(),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const Scaffold(
            body: SingleChildScrollView(child: PreShotCard()),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();

    expect(setup.profileName, 'Classic');
    expect(find.text('Kiambu'), findsOneWidget);
    expect(find.text('20 g'), findsOneWidget);

    // Another coffee by hand: its own last dose with Classic.
    await tester.tap(find.text('Kiambu'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Guji').last);
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(find.text('17.5 g'), findsOneWidget);
    expect(find.text('3.0'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
    await db.close();
  });

  testWidgets('Pre Shot: a profile change brings back its last coffee with '
      'that combination\'s dose/grind; an empty bag still gives its values', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    await tester.runAsync(() async {
      // Guji: the first bag is used up, a new pack of it is there.
      final gujiOld = await db.insertBean(
        BeansCompanion.insert(
          name: 'Guji',
          emptiedAt: Value(DateTime(2026, 9, 25)),
        ),
      );
      await db.insertBean(BeansCompanion.insert(name: 'Guji'));
      final kiambu = await db.insertBean(BeansCompanion.insert(name: 'Kiambu'));
      // A coffee whose only bag is used up.
      final gone = await db.insertBean(
        BeansCompanion.insert(
          name: 'Gone',
          emptiedAt: Value(DateTime(2026, 9, 25)),
        ),
      );
      await insertShot(
        db,
        at: DateTime(2026, 9, 22),
        profile: 'Classic',
        beanId: gujiOld.id,
        dose: 17.4,
        grind: '2.8',
      );
      await insertShot(
        db,
        at: DateTime(2026, 9, 20),
        profile: 'Classic',
        beanId: kiambu.id,
        dose: 20,
        grind: '5.5',
      );
      await insertShot(
        db,
        at: DateTime(2026, 9, 23),
        profile: 'Soup',
        beanId: gone.id,
        dose: 15,
        grind: '4.0',
      );
      // Older Soup shot with Guji: must not win over the last coffee.
      await insertShot(
        db,
        at: DateTime(2026, 9, 10),
        profile: 'Soup',
        beanId: gujiOld.id,
        dose: 19,
        grind: '6.0',
      );
    });
    final service = FakeService()..setIdle();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppDatabase>.value(value: db),
          ChangeNotifierProvider<AppSettings>.value(value: AppSettings()),
          ChangeNotifierProvider<ShotSetup>.value(value: ShotSetup.inMemory()),
          ChangeNotifierProvider<MeticulousSocketService>.value(value: service),
          ChangeNotifierProvider<EspressoMachine>.value(value: service),
          ChangeNotifierProvider<GaggiMateService>.value(
            value: offlineGaggiMate(),
          ),
          ChangeNotifierProvider<LiveShotService>.value(
            value: MeticulousLiveShotService(service)..start(),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const Scaffold(
            body: SingleChildScrollView(child: PreShotCard()),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();

    Future<void> pick(String opener, String profile) async {
      await tester.tap(find.text(opener));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.textContaining(profile).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }

    // Classic: Guji came last; its bag is empty, so the new pack is chosen.
    await pick('Select profile', 'Classic');
    expect(find.text('Guji'), findsOneWidget);
    expect(find.text('17.4 g'), findsOneWidget);
    expect(find.text('2.8'), findsOneWidget);

    // Soup: its last coffee has no brewable bag left — Guji stays, but the
    // values are that shot's.
    await pick('Classic', 'Soup');
    expect(find.text('Guji'), findsOneWidget);
    expect(find.text('15 g'), findsOneWidget);
    expect(find.text('4.0'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
    await db.close();
  });

  testWidgets('Pre Shot: a chosen plan to finish the bag sets the dose, ×n '
      'beside it; taken back off screen, the usual dose and grind return', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    final settings = AppSettings();
    late int beanId;
    late BagPlanService plans;
    Future<void> shot(DateTime at, double dose, String grind) => db
        .into(db.shots)
        .insert(
          ShotsCompanion.insert(
            timestamp: at,
            profileName: const Value('Soup'),
            beanId: Value(beanId),
            doseGrams: Value(dose),
            grindSize: Value(grind),
            machine: const Value('meticulous'),
          ),
        );
    await tester.runAsync(() async {
      final bean = await db.insertBean(
        BeansCompanion.insert(name: 'Gatomboya', weightGrams: const Value(130)),
      );
      beanId = bean.id;
      for (var i = 0; i < 4; i++) {
        await shot(DateTime(2026, 12, 1, i), 18, '2.5');
      }
      plans = BagPlanService(
        database: db,
        settings: settings,
        now: () => DateTime(2026, 12, 7),
      )..start();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    // 58 g left: plan A is 3 × 19 g (1 g stays).
    plans.choose(beanId, plans.plansFor(beanId).first);
    final service = FakeService();
    final setup = ShotSetup.inMemory(
      beanId: beanId,
      doseGrams: 18,
      grindSize: 2.5,
      profileName: 'Soup',
    );
    Future<void> show(bool card) async {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<AppDatabase>.value(value: db),
            ChangeNotifierProvider<AppSettings>.value(value: settings),
            ChangeNotifierProvider<ShotSetup>.value(value: setup),
            ChangeNotifierProvider<BagPlanService>.value(value: plans),
            ChangeNotifierProvider<MeticulousSocketService>.value(
              value: service,
            ),
            ChangeNotifierProvider<EspressoMachine>.value(value: service),
            ChangeNotifierProvider<GaggiMateService>.value(
              value: offlineGaggiMate(),
            ),
            ChangeNotifierProvider<LiveShotService>.value(
              value: MeticulousLiveShotService(service)..start(),
            ),
          ],
          child: MaterialApp(
            theme: buildAppTheme(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: card ? const PreShotCard() : const Text('Beans'),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      await tester.pump();
    }

    await show(true);
    expect(setup.doseGrams, 19);
    expect(find.text('19 g'), findsOneWidget);
    expect(find.text('× 3'), findsOneWidget);

    // A shot by the plan (other grind), then on another tab the plan is
    // taken back: back on the card, the values from before the plan.
    await tester.runAsync(() async {
      await shot(DateTime(2026, 12, 7, 1), 19, '3.0');
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    setup.setGrind(3.0);
    await show(false);
    plans.choose(beanId, plans.plansFor(beanId).first);
    await show(true);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
    expect(setup.doseGrams, 18);
    expect(setup.grindSize, 2.5);
    expect(find.text('18 g'), findsOneWidget);
    expect(find.text('× 3'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
    await tester.runAsync(() async {
      plans.dispose();
      await db.close();
    });
  });
}
