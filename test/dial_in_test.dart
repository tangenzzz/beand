import 'package:beand/database/database.dart';
import 'package:beand/models/coffee.dart';
import 'package:beand/models/dial_in.dart';
import 'package:beand/screens/beans/bean_form_screen.dart';
import 'package:beand/screens/dial_in/dial_in_screen.dart';
import 'package:beand/services/ai/ai_key_store.dart';
import 'package:beand/services/ai/ai_settings.dart';
import 'package:beand/services/app_settings.dart';
import 'package:beand/services/dial_in_source.dart';
import 'package:beand/theme/app_theme.dart';
import 'package:beand/widgets/machine_badge.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late AppDatabase db;
  final day = DateTime(2026, 12, 9, 9);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase(NativeDatabase.memory());
  });
  tearDown(() => db.close());

  Future<Bean> bag({String name = 'Kiambu', DateTime? roast}) => db.insertBean(
    BeansCompanion.insert(
      name: name,
      roaster: const Value('Friedhats'),
      roastDate: Value(roast),
    ),
  );

  Future<Shot> shot(
    int beanId, {
    DateTime? at,
    String? profile = 'Slow Bloom',
    String machine = 'meticulous',
    double? dose = 18,
    double? weight = 36,
    String? grind = '11',
    double? temp = 93,
    int? ms = 28000,
    int? stars,
    int? extraction,
    String? profileJson,
  }) async {
    final id = await db
        .into(db.shots)
        .insert(
          ShotsCompanion.insert(
            timestamp: at ?? day,
            beanId: Value(beanId),
            machine: Value(machine),
            profileName: Value(profile),
            doseGrams: Value(dose),
            finalWeight: Value(weight),
            grindSize: Value(grind),
            profileTemp: Value(temp),
            durationMs: Value(ms),
            rating: Value(stars),
            rateExtraction: Value(extraction),
            profileJson: Value(profileJson),
          ),
        );
    return (db.select(db.shots)..where((s) => s.id.equals(id))).getSingle();
  }

  group('changes', () {
    late Bean b;
    setUp(() async => b = await bag());

    Future<List<DialInChange>> between(
      Future<Shot> a,
      Future<Shot> c, {
      Bean? other,
    }) async {
      final x = DialInShot.of(await a, b);
      final y = DialInShot.of(await c, other ?? b);
      return diff(x, y);
    }

    test('small differences are measuring noise', () async {
      expect(
        await between(
          shot(b.id, dose: 18, weight: 36, temp: 93),
          shot(b.id, dose: 18.05, weight: 36.8, temp: 93.4),
        ),
        isEmpty,
      );
    });

    test('each setting from its threshold on', () async {
      final c = await between(
        shot(b.id, grind: '11', dose: 18, weight: 36, temp: 93),
        shot(b.id, grind: '10.5', dose: 18.1, weight: 37, temp: 93.5),
      );
      expect(c, const [
        SettingChange(DialInMetric.grind, 11, 10.5),
        SettingChange(DialInMetric.dose, 18, 18.1),
        SettingChange(DialInMetric.yieldG, 36, 37),
        SettingChange(DialInMetric.temperature, 93, 93.5),
      ]);
      expect((c.last as SettingChange).text, 'Temperature 93 → 93.5 °C');
    });

    test('a target yield from the profile counts at any difference', () async {
      final c = await between(
        shot(b.id, profileJson: '{"id":"p1","final_weight":36}'),
        shot(b.id, profileJson: '{"id":"p1","final_weight":36.5}'),
      );
      expect(c, const [SettingChange(DialInMetric.yieldG, 36, 36.5)]);
    });

    test('a new bag of the same coffee', () async {
      final second = await bag();
      final c = await between(shot(b.id), shot(second.id), other: second);
      expect(c, const [BagChange()]);
    });

    test('a missing value is no change', () async {
      expect(await between(shot(b.id, dose: null), shot(b.id)), isEmpty);
    });
  });

  group('match', () {
    late Bean b;
    setUp(() async => b = await bag());

    test('from the rating, else the stars, else nothing', () async {
      expect(matchScore(await shot(b.id, extraction: 5)), 100);
      expect(matchScore(await shot(b.id, extraction: 10)), 0);
      expect(matchScore(await shot(b.id, stars: 4)), 80);
      expect(matchScore(await shot(b.id)), isNull);
    });

    test('dialed in after three shots of at least 80', () async {
      Future<DialInSeries> of(List<int?> stars) async {
        final shots = [
          for (var i = 0; i < stars.length; i++)
            await shot(
              b.id,
              stars: stars[i],
              at: day.add(Duration(minutes: i)),
            ),
        ];
        await db.delete(db.shots).go();
        return DialInSeries.of('k', shots, {b.id: b});
      }

      expect(isDialedIn(await of([2, 4, 4, 5])), isTrue);
      expect(isDialedIn(await of([4, 4])), isFalse);
      expect(isDialedIn(await of([4, 3, 5, 5])), isFalse);
      expect(isDialedIn(await of([4, 5, 5, null])), isFalse);
    });
  });

  group('series', () {
    test('a chart shows once a single shot has the value', () async {
      final b = await bag();
      final none = DialInSeries.of(
        'k',
        [await shot(b.id, temp: null)],
        {b.id: b},
      );
      expect(none.metrics, isNot(contains(DialInMetric.temperature)));
      final one = DialInSeries.of(
        'k',
        [await shot(b.id, temp: null), await shot(b.id, temp: 94)],
        {b.id: b},
      );
      expect(one.metrics, contains(DialInMetric.temperature));
      expect(one.metrics, contains(DialInMetric.ratio));
      expect(one.metrics, isNot(contains(DialInMetric.match)));
      expect(one.metrics, isNot(contains(DialInMetric.ey)));
      expect(one.shots.first[DialInMetric.ratio], 2);
    });

    test('the rating comes last, under the ratio', () async {
      final b = await bag();
      final s = DialInSeries.of('k', [await shot(b.id, stars: 4)], {b.id: b});
      expect(s.metrics.last, DialInMetric.match);
      expect(
        s.metrics.indexOf(DialInMetric.match),
        greaterThan(s.metrics.indexOf(DialInMetric.ratio)),
      );
    });

    test('under three ratings the rating is a row of numbers', () async {
      final b = await bag();
      final two = DialInSeries.of(
        'k',
        [
          await shot(b.id, stars: 4),
          await shot(b.id),
          await shot(b.id, stars: 3),
        ],
        {b.id: b},
      );
      expect(two.ratedCount, 2);
      expect(two.fewRatings, isTrue);
      final three = DialInSeries.of(
        'k',
        [...two.shots.map((x) => x.shot), await shot(b.id, stars: 5)],
        {b.id: b},
      );
      expect(three.fewRatings, isFalse);
    });

    test('days split at midnight, local time', () async {
      final b = await bag(roast: DateTime(2026, 12, 1));
      final s = DialInSeries.of(
        'k',
        [
          await shot(b.id, at: DateTime(2026, 12, 8, 23, 30)),
          await shot(b.id, at: DateTime(2026, 12, 9, 0, 30)),
          await shot(b.id, at: DateTime(2026, 12, 9, 8)),
        ],
        {b.id: b},
      );
      final days = s.days;
      expect(days, hasLength(2));
      expect((days[0].first, days[0].last, days[0].roastAge), (0, 0, 7));
      expect((days[1].first, days[1].last, days[1].roastAge), (1, 2, 8));
      expect(dialInDayLabel(days[1].day, days[1].roastAge), '9 Dec · +8 d');
    });

    test('grouped per coffee and profile, every machine', () async {
      final a = await bag();
      final a2 = await bag();
      final other = await bag(name: 'Guji');
      await shot(a.id, profileJson: '{"id":"p1"}', at: day);
      // Renamed on the machine: same ID, same dial-in.
      await shot(
        a2.id,
        profile: 'Slow Bloom 2',
        profileJson: '{"id":"p1"}',
        at: day.add(const Duration(hours: 1)),
      );
      await shot(a.id, profile: 'Turbo', at: day);
      await shot(
        a.id,
        machine: 'pourover',
        profile: '4:6',
        at: day.add(const Duration(minutes: 30)),
      );
      await shot(other.id);
      final all = await loadDialIns(db, coffeeKey(a));
      expect(
        [for (final s in all) s.profileName],
        ['Slow Bloom 2', '4:6', 'Turbo'],
      );
      expect(all.first.shots, hasLength(2));
      expect(all.first.changes[1], const [BagChange()]);
    });
  });

  test(
    'Pour Over: water is set, the yield in the server is a result',
    () async {
      final b = await bag();
      Future<Shot> brew(double water, double out, {int min = 0}) async {
        final s = await shot(
          b.id,
          machine: 'pourover',
          profile: '4:6',
          dose: 15,
          weight: water,
          at: day.add(Duration(minutes: min)),
        );
        await (db.update(db.shots)..where((x) => x.id.equals(s.id))).write(
          ShotsCompanion(beverageGrams: Value(out)),
        );
        return (db.select(
          db.shots,
        )..where((x) => x.id.equals(s.id))).getSingle();
      }

      final s = DialInSeries.of(
        'k',
        [await brew(240, 205), await brew(250, 214, min: 5)],
        {b.id: b},
      );
      final last = s.shots.last;
      expect(last[DialInMetric.water], 250);
      expect(last[DialInMetric.beverage], 214);
      expect(last[DialInMetric.yieldG], isNull);
      expect(last[DialInMetric.ratio], closeTo(250 / 15, 1e-9));
      expect(s.changes[1], const [SettingChange(DialInMetric.water, 240, 250)]);
      expect(DialInMetric.shotTime.labelOn(s.machine), 'Brew time');
      expect(dialInEffect(s.shots.first, last), contains('Yield +9 g'));
    },
  );

  test('without a profile: one entry per machine', () async {
    final b = await bag();
    await shot(b.id, machine: 'pourover', profile: null, at: day);
    await shot(
      b.id,
      machine: 'pourover',
      profile: '',
      at: day.add(const Duration(minutes: 5)),
    );
    await shot(
      b.id,
      machine: 'espresso',
      profile: null,
      at: day.add(const Duration(minutes: 10)),
    );
    final all = await loadDialIns(db, coffeeKey(b));
    expect(
      [for (final s in all) dialInTitle(s)],
      ['No profile · Espresso', 'No profile · Pour Over'],
    );
    expect(all.last.shots, hasLength(2));
    final link = await dialInOfShot(db, all.last.shots.first.shot);
    expect(link?.profile, all.last.profileKey);
  });

  group('screen', () {
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Widget app(Widget home) => MultiProvider(
      providers: [
        Provider<AppDatabase>.value(value: db),
        ChangeNotifierProvider<AppSettings>.value(value: AppSettings()),
        ChangeNotifierProvider<AiSettings>.value(
          value: AiSettings(keyStore: InMemoryAiKeyStore()),
        ),
      ],
      child: MaterialApp(theme: buildAppTheme(), home: home),
    );

    testWidgets('a tap on the "+" of an unrated shot asks to rate it', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(420, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late DialInSeries series;
      await tester.runAsync(() async {
        final b = await bag();
        series = DialInSeries.of(
          'k',
          [
            await shot(b.id, stars: 4),
            await shot(b.id, at: day.add(const Duration(minutes: 5))),
          ],
          {b.id: b},
        );
      });
      int? rated, picked;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: DialInChartStack(
              series: series,
              selected: 0,
              onSelect: (i) => picked = i,
              onRate: (i) => rated = i,
            ),
          ),
        ),
      );
      final chart = tester.getRect(
        find.byKey(const ValueKey('dial-in-chart-match')),
      );
      final columns = tester.getRect(
        find.byKey(const ValueKey('dial-in-columns')),
      );
      final col = columns.width / 2;
      final y = chart.top + dialInRatePlusY(series);
      // The rated shot has no "+": a tap there picks it.
      await tester.tapAt(Offset(columns.left + col * 0.5, y));
      expect((picked, rated), (0, null));
      await tester.tapAt(Offset(columns.left + col * 1.5, y));
      expect(rated, 1);
      // Far from the "+" the column is just picked.
      await tester.tapAt(Offset(columns.left + col * 1.5, columns.top + 40));
      expect(picked, 1);
    });

    testWidgets('a tap on a column picks the shot in every chart', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(420, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late Bean b;
      await tester.runAsync(() async {
        b = await bag();
        await shot(b.id, grind: '12', ms: 24000, stars: 3);
        await shot(
          b.id,
          grind: '11',
          ms: 28000,
          stars: 4,
          at: day.add(const Duration(minutes: 5)),
        );
        await shot(
          b.id,
          grind: '11',
          ms: 27000,
          stars: 4,
          at: day.add(const Duration(minutes: 10)),
        );
        await shot(
          b.id,
          grind: '10',
          temp: 94,
          ms: 30000,
          stars: 5,
          at: day.add(const Duration(minutes: 15)),
        );
      });
      final key = (await tester.runAsync(() => loadDialIns(db, coffeeKey(b))))!
          .single
          .profileKey;
      await tester.pumpWidget(
        app(
          DialInScreen(
            coffeeKey: coffeeKey(b),
            profileKey: key,
            coffeeName: 'Kiambu',
          ),
        ),
      );
      await settle(tester);

      // The newest shot first: two settings at once.
      expect(find.text('Shot 4'), findsOneWidget);
      expect(find.text('Grind 11 → 10'), findsOneWidget);
      expect(find.text('Temperature 93 → 94 °C'), findsOneWidget);
      expect(find.textContaining('Several settings changed'), findsOneWidget);
      expect(find.text('Rating +20 · Shot time +3 s'), findsOneWidget);
      expect(find.byKey(const ValueKey('dial-in-chart-ey')), findsNothing);

      final columns = find.byKey(const ValueKey('dial-in-columns'));
      final box = tester.getRect(columns);
      Future<void> pick(int i) async {
        final col = box.width / 4;
        await tester.tapAt(Offset(box.left + col * (i + 0.5), box.center.dy));
        await settle(tester);
      }

      await pick(0);
      expect(find.text('Shot 1'), findsOneWidget);
      expect(find.text('Starting point'), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('dial-in-value-grind')))
            .data,
        '12',
      );

      await pick(1);
      expect(find.text('Grind 12 → 11'), findsOneWidget);
      expect(find.textContaining('Several settings'), findsNothing);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('dial-in-value-grind')))
            .data,
        '11',
      );

      await pick(2);
      expect(find.text('No changes'), findsOneWidget);
      expect(find.textContaining('Same settings repeated'), findsOneWidget);
      expect(find.text('Rating ±0 · Shot time −1 s'), findsOneWidget);

      // The floating panel folds to its first line and opens again.
      final handle = find.byKey(const ValueKey('dial-in-shot-handle'));
      await tester.tap(handle);
      await settle(tester);
      expect(find.text('Shot 3'), findsOneWidget);
      expect(find.text('No changes'), findsNothing);
      await tester.tap(handle);
      await settle(tester);
      expect(find.text('No changes'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('without a profile photo the head shows the profile\'s color', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(420, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late Bean b;
      await tester.runAsync(() async {
        b = await bag();
        await db
            .into(db.storedProfiles)
            .insert(
              StoredProfilesCompanion.insert(
                id: 'p-1',
                name: 'Slow Bloom',
                json:
                    '{"id": "p-1", "name": "Slow Bloom", '
                    '"display": {"accentColor": "#3D7A6B"}}',
                fetchedAt: day,
              ),
            );
        await shot(b.id);
        await shot(b.id, at: day.add(const Duration(minutes: 5)));
      });
      final key = (await tester.runAsync(() => loadDialIns(db, coffeeKey(b))))!
          .single
          .profileKey;
      await tester.pumpWidget(
        app(
          DialInScreen(
            coffeeKey: coffeeKey(b),
            profileKey: key,
            coffeeName: 'Kiambu',
          ),
        ),
      );
      await settle(tester);
      expect(
        find.byWidgetPredicate(
          (w) => w is ColoredBox && w.color == const Color(0xFF3D7A6B),
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the coffee screen shows Dial-in under the bags with shots', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(420, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late Bean b, empty;
      await tester.runAsync(() async {
        b = await bag();
        empty = await bag(name: 'Guji');
        await shot(b.id, stars: 4);
        await shot(
          b.id,
          profile: 'Turbo',
          at: day.add(const Duration(hours: 1)),
        );
      });
      Future<void> open(Bean bean) async {
        await tester.pumpWidget(
          app(
            Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<Bean>(
                      builder: (_) => BeanFormScreen(bean: bean),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await settle(tester);
      }

      await open(empty);
      expect(find.byKey(const ValueKey('dial-in-card')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await settle(tester);

      await open(b);
      expect(find.byKey(const ValueKey('dial-in-card')), findsOneWidget);
      expect(find.text('Dial-in'), findsOneWidget);
      final turbo = tester.getTopLeft(find.text('Turbo'));
      final bloom = tester.getTopLeft(find.text('Slow Bloom'));
      expect(turbo.dy, lessThan(bloom.dy), reason: 'newest first');
      expect(find.text('1 shot'), findsNWidgets(2));
      // Each row starts with its machine's badge.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('dial-in-card')),
          matching: find.byType(MachineBadge),
        ),
        findsNWidgets(2),
      );

      await tester.tap(find.text('Turbo'));
      await settle(tester);
      expect(find.text('TURBO'), findsOneWidget);
      expect(find.text('Kiambu'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    });
  });
}
