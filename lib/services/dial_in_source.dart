import 'package:drift/drift.dart';

import '../database/database.dart';
import '../models/coffee.dart';
import '../models/dial_in.dart';

// Reads the dial-ins of a coffee from the shots table, again after every
// change to shots or beans (a rating, a moved shot, a new bag).

// Columns a dial-in never needs and that can be large (the machine's debug
// file, the AI analysis): read as NULL.
const _skipped = {'raw_debug_json', 'ai_analysis', 'stage_exits'};

Future<List<DialInSeries>> loadDialIns(AppDatabase db, String coffee) async {
  final all = await (db.select(
    db.beans,
  )..where((b) => b.deleted.equals(false))).get();
  final bags = [
    for (final b in all)
      if (coffeeKey(b) == coffee) b,
  ];
  if (bags.isEmpty) return const [];
  final columns = [
    for (final c in db.shots.$columns)
      _skipped.contains(c.name) ? 'NULL AS ${c.name}' : c.name,
  ].join(', ');
  final ids = [for (final b in bags) b.id];
  final rows = await db
      .customSelect(
        'SELECT $columns FROM shots '
        'WHERE deleted_at IS NULL AND machine != \'pourover\' '
        'AND bean_id IN (${List.filled(ids.length, '?').join(',')})',
        variables: [for (final id in ids) Variable.withInt(id)],
        readsFrom: {db.shots},
      )
      .get();
  final shots = [for (final r in rows) db.shots.map(r.data)];
  return dialInsOf(shots, bags);
}

Stream<List<DialInSeries>> watchDialIns(AppDatabase db, String coffee) async* {
  yield await loadDialIns(db, coffee);
  await for (final _ in db.tableUpdates(
    TableUpdateQuery.onAllTables([db.shots, db.beans]),
  )) {
    yield await loadDialIns(db, coffee);
  }
}

/// The dial-in [shot] belongs to: coffee key, profile key and coffee name;
/// null for a shot outside any dial-in (Pour Over, no bean, no profile).
Future<({String coffee, String profile, String name})?> dialInOfShot(
  AppDatabase db,
  Shot shot,
) async {
  if (!dialInMachine(shot.machine) || shot.beanId == null) return null;
  final profile = dialInProfileKey(shot);
  if (profile == null) return null;
  final bag = await (db.select(
    db.beans,
  )..where((b) => b.id.equals(shot.beanId!))).getSingleOrNull();
  if (bag == null) return null;
  return (coffee: coffeeKey(bag), profile: profile, name: bag.name);
}
