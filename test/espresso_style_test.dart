import 'dart:convert';
import 'dart:io';

import 'package:beand/machines/gaggimate/gaggimate_profile_detail.dart';
import 'package:beand/models/espresso_style.dart';
import 'package:beand/models/profile_detail.dart';
import 'package:flutter_test/flutter_test.dart';

// Shapes of real community profiles, cut down to what the style depends on.
Map<String, dynamic> stage(
  String name,
  String type,
  List<List<num>> points, {
  List<Map<String, dynamic>> exits = const [],
  List<Map<String, dynamic>> limits = const [],
}) => {
  'name': name,
  'type': type,
  'dynamics': {'points': points, 'over': 'time'},
  'exit_triggers': exits,
  'limits': limits,
};

Map<String, dynamic> time(num s) => {
  'type': 'time',
  'value': s,
  'relative': true,
};
Map<String, dynamic> pressureExit(num v) => {'type': 'pressure', 'value': v};
Map<String, dynamic> limit(String type, num v) => {'type': type, 'value': v};

ProfileDetail profile(
  String name,
  num finalWeight,
  List<Map<String, dynamic>> stages,
) => ProfileDetail.fromJson({
  'name': name,
  'final_weight': finalWeight,
  'stages': stages,
});

void main() {
  test('pressure peak that falls off is a lever', () {
    final p = profile('80s Espresso', 22.5, [
      stage(
        'PreFill',
        'power',
        [
          [0, 100],
        ],
        exits: [pressureExit(1)],
      ),
      stage(
        'preinfusion',
        'flow',
        [
          [0, 7.5],
        ],
        exits: [time(8), pressureExit(3.8)],
      ),
      stage(
        'rise and hold',
        'pressure',
        [
          [0, 7.6],
        ],
        exits: [time(4)],
      ),
      stage(
        'decline',
        'pressure',
        [
          [0, 7.6],
          [50, 5],
        ],
        exits: [time(50)],
      ),
    ]);
    expect(espressoStyleOf(p), EspressoStyle.lever);
  });

  test('a resting stage with no flow is a bloom', () {
    final p = profile('High Contact', 31.5, [
      stage(
        'Fill',
        'power',
        [
          [0, 100],
        ],
        exits: [pressureExit(5)],
      ),
      stage(
        'Dynamic Rest',
        'flow',
        [
          [0, 0],
        ],
        exits: [time(6), pressureExit(3)],
      ),
      stage(
        'Extraction',
        'pressure',
        [
          [0, 8],
        ],
        limits: [limit('flow', 2.5)],
      ),
    ]);
    expect(espressoStyleOf(p), EspressoStyle.blooming);
  });

  test('a short pump-off at the very start is no bloom', () {
    final p = profile('Saturation', 36, [
      stage(
        'Initial',
        'power',
        [
          [0, 0],
          [1, 0],
        ],
        exits: [time(1)],
      ),
      stage('Main', 'pressure', [
        [0, 9],
      ]),
    ]);
    expect(espressoStyleOf(p), EspressoStyle.standard);
  });

  test('fast flow under a low pressure ceiling is a turbo', () {
    final p = profile('Apfel', 50, [
      stage(
        'Pi',
        'pressure',
        [
          [0, 0],
          [5, 3],
        ],
        exits: [time(8)],
        limits: [limit('flow', 5)],
      ),
      stage(
        'Flow',
        'flow',
        [
          [0, 2],
          [5, 6],
        ],
        exits: [time(30)],
        limits: [limit('pressure', 4)],
      ),
    ]);
    expect(espressoStyleOf(p), EspressoStyle.turbo);
  });

  test('a fast fill that ends on pressure is not a turbo', () {
    final p = profile('Simple', 36, [
      stage(
        'Start',
        'flow',
        [
          [0, 10],
          [3, 10],
        ],
        exits: [pressureExit(6.5), time(3)],
        limits: [limit('pressure', 9)],
      ),
      stage(
        'Constant Flow',
        'flow',
        [
          [0, 1.8],
          [45, 1.8],
        ],
        exits: [time(45)],
        limits: [limit('pressure', 6)],
      ),
    ]);
    expect(espressoStyleOf(p), EspressoStyle.standard);
  });

  test('a long ratio is an allongé', () {
    final p = profile('Soup', 100, [
      stage(
        'Percolation',
        'flow',
        [
          [0, 6],
        ],
        limits: [limit('pressure', 6)],
      ),
    ]);
    expect(espressoStyleOf(p), EspressoStyle.allonge);
    // The real dose decides: 100 g from 30 g is no allongé.
    expect(espressoStyleOf(p, dose: 30), EspressoStyle.turbo);
  });

  test('a shot that ran long becomes an allongé', () {
    final p = profile('Classic', 36, [
      stage('Main', 'pressure', [
        [0, 9],
      ]),
    ]);
    expect(espressoStyleOf(p), EspressoStyle.standard);
    expect(espressoStyleOf(p, dose: 18, yieldGrams: 80), EspressoStyle.allonge);
  });

  test('the name wins over the numbers', () {
    final p = profile('My Lever', 36, [
      stage('Main', 'pressure', [
        [0, 9],
      ]),
    ]);
    expect(espressoStyleOf(p), EspressoStyle.lever);
  });

  test('sample profiles', () {
    final list = jsonDecode(
      File('test/fixtures/profiles_sample.json').readAsStringSync(),
    ) as List;
    final styles = {
      for (final j in list)
        (j as Map)['name']: espressoStyleOf(
          ProfileDetail.fromJson(Map<String, dynamic>.from(j)),
        ),
    };
    expect(styles["Damian's LRv2"], EspressoStyle.lever);
    expect(styles['Bailey - PSPH / Soup'], EspressoStyle.turbo);
    expect(styles['Turbo'], EspressoStyle.turbo);
  });

  test('GaggiMate: pump off between two phases is a bloom', () {
    final p = gaggiMateProfileDetail({
      'label': 'Bloomer',
      'temperature': 93,
      'phases': [
        {'name': 'Fill', 'pump': 100, 'duration': 5},
        {'name': 'Wait', 'pump': 0, 'duration': 10},
        {
          'name': 'Brew',
          'pump': {'target': 'pressure', 'pressure': 9, 'flow': 0},
          'duration': 25,
        },
      ],
    });
    expect(espressoStyleOf(p), EspressoStyle.blooming);
  });

  // The four blueprints of meticulous-mcp (server.py, "Espresso Profile
  // Blueprints"), with neutral names so the numbers decide.
  group('meticulous-mcp blueprints', () {
    Map<String, dynamic> weight(num g) => {'type': 'weight', 'value': g};

    test('Classic Lever is a lever', () {
      final p = profile('Blueprint 1', 36, [
        stage(
          'Pre-infusion',
          'flow',
          [
            [0, 3],
          ],
          exits: [pressureExit(2)],
        ),
        stage(
          'Infusion',
          'pressure',
          [
            [0, 9],
          ],
          exits: [weight(25)],
        ),
        stage(
          'Tapering',
          'pressure',
          [
            [0, 9],
            [10, 5],
          ],
          exits: [weight(36)],
        ),
      ]);
      expect(espressoStyleOf(p), EspressoStyle.lever);
    });

    test('Turbo Shot (6 bar, no flow target) is a turbo', () {
      final p = profile('Blueprint 2', 54, [
        stage(
          'Pre-infusion',
          'flow',
          [
            [0, 6],
          ],
          exits: [pressureExit(1.5)],
        ),
        stage(
          'Infusion',
          'pressure',
          [
            [0, 6],
          ],
          exits: [time(15)],
        ),
        stage(
          'Tapering',
          'pressure',
          [
            [0, 6],
            [10, 3],
          ],
          exits: [weight(54)],
        ),
      ]);
      expect(espressoStyleOf(p), EspressoStyle.turbo);
    });

    test('Soup Shot is an allongé', () {
      final p = profile('Blueprint 3', 72, [
        stage(
          'Pre-wet',
          'flow',
          [
            [0, 4],
          ],
          exits: [weight(10)],
        ),
        stage(
          'Infusion',
          'flow',
          [
            [0, 8],
          ],
          exits: [weight(72)],
        ),
      ]);
      expect(espressoStyleOf(p), EspressoStyle.allonge);
    });

    test('Bloom & Extract is blooming', () {
      final p = profile('Blueprint 4', 38, [
        stage(
          'Pre-infusion',
          'flow',
          [
            [0, 3],
          ],
          exits: [pressureExit(2)],
        ),
        stage(
          'Hold',
          'flow',
          [
            [0, 0],
          ],
          exits: [time(20)],
        ),
        stage(
          'Infusion',
          'pressure',
          [
            [0, 8],
          ],
          exits: [weight(30)],
        ),
        stage(
          'Tapering',
          'pressure',
          [
            [0, 8],
            [10, 4],
          ],
          exits: [weight(38)],
        ),
      ]);
      expect(espressoStyleOf(p), EspressoStyle.blooming);
    });

    test('6 bar at a short ratio stays standard', () {
      final p = profile('Gentle', 36, [
        stage(
          'Infusion',
          'pressure',
          [
            [0, 6],
          ],
          exits: [weight(36)],
        ),
      ]);
      expect(espressoStyleOf(p), EspressoStyle.standard);
      // The same profile pulled long by a real shot: 1:2.8 → turbo.
      expect(espressoStyleOf(p, dose: 18, yieldGrams: 50), EspressoStyle.turbo);
    });
  });
}
