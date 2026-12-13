import 'package:beand/services/origin_stats.dart';
import 'package:beand/services/statistics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 11, 20, 12);

  StatShot shot(int beanId, int daysAgo, {int? rating}) => StatShot(
    time: now.subtract(Duration(days: daysAgo)),
    machine: 'meticulous',
    beanId: beanId,
    rating: rating,
  );

  final beans = {
    1: const StatBean(
      id: 1,
      name: 'Guji Hambela',
      country: 'Ethiopia',
      region: 'Guji',
      variety: 'Heirloom',
    ),
    2: const StatBean(
      id: 2,
      name: 'Kiambu AA',
      country: 'Kenia',
      variety: 'SL28, SL34',
    ),
    3: const StatBean(id: 3, name: 'House blend', country: 'Brazil, Ethiopia'),
    4: const StatBean(id: 4, name: 'Mystery', country: 'Atlantis'),
    5: const StatBean(id: 5, name: 'Never brewed', country: 'Panama'),
  };

  final data = StatisticsData([
    shot(1, 2, rating: 5),
    shot(1, 40, rating: 3),
    shot(2, 60, rating: 4),
    shot(3, 1),
    shot(4, 3),
  ], beans);

  test('countries count brewed beans only, blends count for each', () {
    final o = OriginStats.compute(data);
    expect(o.countries.keys, unorderedEquals(['ET', 'KE', 'BR']));
    expect(o.countries['ET']!.beans.map((b) => b.name), [
      'Guji Hambela',
      'House blend',
    ]);
    expect(o.countries['ET']!.shots, 3);
    expect(o.countries['ET']!.bestRating, 5);
    expect(o.countries['ET']!.regionBeans, {'et-guji': 1});
    expect([for (final b in o.unknownOrigin) b.name], ['Mystery']);
  });

  test('two beans of unknown origin sort by name', () {
    final o = OriginStats.compute(
      StatisticsData(
        [shot(4, 3), shot(6, 4)],
        {
          4: const StatBean(id: 4, name: 'Mystery', country: 'Atlantis'),
          6: const StatBean(id: 6, name: 'Enigma', country: ''),
        },
      ),
    );
    expect([for (final b in o.unknownOrigin) b.name], ['Enigma', 'Mystery']);
  });

  test('bags not brewed yet: open or frozen ones wait in the sheets, '
      'unlocking nothing; closed or emptied ones stay out', () {
    final o = OriginStats.compute(
      StatisticsData(
        [shot(1, 2)],
        {
          1: const StatBean(id: 1, name: 'Kiambu', country: 'Kenya'),
          7: StatBean(
            id: 7,
            name: 'Open Kenya',
            country: 'Kenya',
            variety: 'SL28',
            openedAt: now,
          ),
          8: StatBean(
            id: 8,
            name: 'Frozen Panama',
            country: 'Panama',
            frozenDate: now,
          ),
          9: const StatBean(id: 9, name: 'Closed Panama', country: 'Panama'),
          10: StatBean(
            id: 10,
            name: 'Empty Panama',
            country: 'Panama',
            openedAt: now,
            emptiedAt: now,
          ),
        },
      ),
    );
    expect(o.countries.keys, ['KE'], reason: 'waiting bags unlock nothing');
    expect(o.countries['KE']!.beans.map((b) => b.name), ['Kiambu']);
    expect(o.waitingByCountry['KE']!.map((b) => b.name), ['Open Kenya']);
    expect(o.waitingByCountry['KE']!.single.id, 7);
    expect(o.waitingByCountry['PA']!.map((b) => b.name), ['Frozen Panama']);
    expect(o.waitingByVariety.values.expand((l) => l).map((b) => b.name), [
      'Open Kenya',
    ]);
  });

  test('latest beans of a country: newest brewed first, at most five', () {
    final beans = {
      for (var i = 1; i <= 7; i++)
        i: StatBean(id: i, name: 'Bean $i', country: 'Kenya'),
    };
    // Bean i last brewed i days ago; bean 7 also long ago, then again today.
    final o = OriginStats.compute(
      StatisticsData([
        for (var i = 1; i <= 7; i++) shot(i, i),
        shot(7, 0),
      ], beans),
    );
    expect(o.countries['KE']!.latestBeans().map((b) => b.name), [
      'Bean 7',
      'Bean 1',
      'Bean 2',
      'Bean 3',
      'Bean 4',
    ]);
  });

  test('the period only highlights, it never removes', () {
    final o = OriginStats.compute(
      data,
      periodStart: now.subtract(const Duration(days: 30)),
    );
    expect(o.countries.length, 3);
    expect(o.countries['ET']!.inPeriod, isTrue);
    expect(o.countries['KE']!.inPeriod, isFalse);
    expect(o.varieties['sl28']!.inPeriod, isFalse);
  });

  test('varieties from the bean field, with the best rating', () {
    final o = OriginStats.compute(data);
    expect(
      o.varieties.keys,
      unorderedEquals(['ethiopian-landrace', 'sl28', 'sl34']),
    );
    expect(o.varieties['sl28']!.bestRating, 4);
    expect(o.countries['KE']!.varieties.map((v) => v.id), ['sl28', 'sl34']);
  });
}
