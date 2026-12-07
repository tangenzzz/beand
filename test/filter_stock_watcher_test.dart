import 'package:beand/database/database.dart';
import 'package:beand/models/gear.dart';
import 'package:beand/services/filter_stock_watcher.dart';
import 'package:beand/services/gear_store.dart';
import 'package:beand/services/machine_notifications.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late GearStore store;
  FilterStockWatcher? watcher;
  late List<(String, int, bool)> told;
  final now = DateTime(2026, 12, 7, 9);
  final since = DateTime(2026, 12, 1);

  Gear filter({int stock = 12, DateTime? stockSince}) => Gear(
    id: 'f1',
    type: GearType.filter,
    brand: 'Sibarist',
    model: 'Fast',
    stock: stock,
    specs: {Gear.stockSinceKey: (stockSince ?? since).toIso8601String()},
  );

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await watcher?.idle;
    }
  }

  Future<void> shot({
    DateTime? at,
    String gear = 'f1',
    String machine = 'meticulous',
  }) => db
      .into(db.shots)
      .insert(
        ShotsCompanion.insert(
          timestamp: at ?? now,
          gearIds: Value(gear),
          machine: Value(machine),
        ),
      );

  void startWith(Gear g) {
    store = GearStore.inMemory(gear: [g]);
    watcher = FilterStockWatcher(
      database: db,
      gear: store,
      now: () => now,
      onLow: (g, left, {required pourOver}) async =>
          told.add((g.label, left, pourOver)),
    )..start();
  }

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    told = [];
  });

  tearDown(() async {
    await watcher?.dispose();
    watcher = null;
    await db.close();
  });

  test('stock left counts shots after the entry only', () {
    final g = filter(stock: 12);
    final shots = [
      GearShot(gearIds: {'f1'}, time: DateTime(2026, 11, 30)),
      GearShot(gearIds: {'f1'}, time: DateTime(2026, 12, 2)),
      GearShot(gearIds: {'x'}, time: DateTime(2026, 12, 3)),
      GearShot(gearIds: {'f1', 'x'}, time: DateTime(2026, 12, 4)),
    ];
    expect(stockLeftOf(g, shots), 10);
    expect(filter(stock: 1).stockLeft(5), 0);
  });

  test('says so once when a shot brings it down to ten', () async {
    startWith(filter(stock: 12));
    await settle();
    await shot(); // 11
    await settle();
    expect(told, isEmpty);
    await shot(); // 10
    await settle();
    expect(told, [('Sibarist Fast', 10, false)]);
    await shot(); // 9: already told
    await settle();
    expect(told, hasLength(1));
  });

  test('a pour-over brew counts in brews', () async {
    startWith(filter(stock: 11));
    await settle();
    await shot(machine: 'pourover');
    await settle();
    expect(told, [('Sibarist Fast', 10, true)]);
  });

  test('already low at start, old synced shots: nothing', () async {
    startWith(filter(stock: 12));
    await settle();
    await shot(at: now.subtract(const Duration(days: 1)));
    await shot(at: now.subtract(const Duration(days: 1)));
    await settle();
    expect(told, isEmpty);
  });

  test('a new stock entry starts anew without a notification', () async {
    startWith(filter(stock: 11));
    await settle();
    store.save(filter(stock: 5, stockSince: now));
    await settle();
    expect(told, isEmpty);
    await expectLater(watcher!.idle, completes);
  });

  test('stock from before counting gets stamped', () async {
    store = GearStore.inMemory(
      gear: [
        const Gear(id: 'f1', type: GearType.filter, model: 'Fast', stock: 50),
      ],
    );
    watcher = FilterStockWatcher(database: db, gear: store, now: () => now)
      ..start();
    expect(store.byId('f1')!.stockSince, now);
  });

  test('notification text', () {
    expect(
      MachineNotifications.filtersLowText(10, pourOver: false),
      'Only 10 left · enough for 10 shots',
    );
    expect(
      MachineNotifications.filtersLowText(1, pourOver: true),
      'Only 1 left · enough for 1 brew',
    );
    expect(
      MachineNotifications.filtersLowText(0, pourOver: true),
      'None left · time to restock',
    );
  });
}
