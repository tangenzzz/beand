import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../database/database.dart';
import '../../models/gear.dart';
import '../../scale/brew_scale.dart';
import '../../services/filter_stock_watcher.dart';
import '../../services/gear_store.dart';
import '../../services/pourover_brew_service.dart';
import '../../services/grinder_store.dart';
import '../../services/water_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/underline_select.dart';
import '../../widgets/value_select_row.dart';
import 'coffee_desk_data.dart';
import 'my_coffee_desk_screen.dart' show GearIcon;
import 'my_setup_dialogs.dart';
import 'settings_widgets.dart' show SettingsInfo;

// Add/edit dialogs of My Coffee Desk for everything that is not a grinder
// or a water (those keep their own dialogs), and for brew chains. Same look
// as the My Setup dialogs: neutral fields, earlier entries as suggestions.

/// Add ([gear] null) or edit a piece of [type]. [onPhoto] gets the piece's
/// ID; a new piece is saved first, so its photo has somewhere to go.
Future<void> showGearDialog(
  BuildContext context, {
  required GearType type,
  Gear? gear,
  void Function(String id)? onPhoto,
}) => showSetupSheet<void>(
  context,
  (_) => ChangeNotifierProvider<GearStore>.value(
    value: context.read<GearStore>(),
    child: _GearDialog(type: type, gear: gear, onPhoto: onPhoto),
  ),
);

/// Add ([chain] null) or edit a brew chain. Returns the saved chain, null on
/// cancel or delete. [onCopy]: "Copy brew chain" at the bottom — the sheet
/// closes, then the desk makes the copy and opens it.
Future<BrewChain?> showChainDialog(
  BuildContext context, {
  BrewChain? chain,
  VoidCallback? onCopy,
}) => showSetupSheet<BrewChain>(
  context,
  (_) => ChangeNotifierProvider<GearStore>.value(
    value: context.read<GearStore>(),
    child: _ChainDialog(chain: chain, onCopy: onCopy),
  ),
);

/// The desk's one "+": first what to add, gear or a brew chain, then — for
/// gear — which kind, then the form that belongs to it. [chain] is the
/// choice to start with (the tab it was opened from).
Future<void> showAddToDeskSheet(
  BuildContext context, {
  required bool chain,
  void Function(String id)? onPhoto,
}) => showSetupSheet<Object?>(
  context,
  (_) => MultiProvider(
    providers: [
      ChangeNotifierProvider<GearStore>.value(value: context.read<GearStore>()),
      ChangeNotifierProvider<GrinderStore>.value(
        value: context.read<GrinderStore>(),
      ),
      ChangeNotifierProvider<WaterStore>.value(
        value: context.read<WaterStore>(),
      ),
    ],
    child: _AddToDeskSheet(chain: chain, onPhoto: onPhoto),
  ),
);

class _AddToDeskSheet extends StatefulWidget {
  const _AddToDeskSheet({required this.chain, this.onPhoto});

  final bool chain;
  final void Function(String id)? onPhoto;

  @override
  State<_AddToDeskSheet> createState() => _AddToDeskSheetState();
}

class _AddToDeskSheetState extends State<_AddToDeskSheet> {
  late bool _chain = widget.chain;
  GearType? _type;

  Widget _choice() {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SetupRow(
          label: 'Add',
          child: UnderlineSelect<bool>(
            key: const ValueKey('add-kind'),
            options: const [
              UnderlineOption(false, 'Gear'),
              UnderlineOption(true, 'Brew chain'),
            ],
            value: _chain,
            onChanged: (v) => setState(() => _chain = v!),
          ),
        ),
        if (!_chain)
          ValueSelectRow<GearType>(
            key: const ValueKey('add-gear-type'),
            label: 'Gear',
            labelSize: 14,
            labelWidth: 112,
            placeholder: 'Select gear',
            value: _type,
            options: [
              for (final t in GearType.values)
                ValueOption(
                  value: t,
                  title: t.single,
                  leading: GearIcon(
                    asset: t.iconAsset(const {}),
                    size: 22,
                    color: colors.textSecondary,
                  ),
                ),
            ],
            onChanged: (t) => setState(() => _type = t),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final top = _choice();
    if (_chain) return _ChainDialog(top: top);
    return switch (_type) {
      // Nothing to fill in until the kind is chosen.
      null => SetupDialog(
        title: 'New gear',
        top: top,
        canSave: false,
        onSave: () {},
        onDelete: null,
        deleteLabel: '',
        children: const [],
      ),
      GearType.grinder => newGrinderForm(top: top, onPhoto: widget.onPhoto),
      GearType.water => newWaterForm(top: top, onPhoto: widget.onPhoto),
      final type => _GearDialog(
        // Each kind has its own fields.
        key: ValueKey(type),
        type: type,
        top: top,
        onPhoto: widget.onPhoto,
      ),
    };
  }
}

class _GearDialog extends StatefulWidget {
  const _GearDialog({
    super.key,
    required this.type,
    this.gear,
    this.onPhoto,
    this.top,
  });

  final GearType type;
  final Gear? gear;
  final void Function(String id)? onPhoto;
  final Widget? top;

  @override
  State<_GearDialog> createState() => _GearDialogState();
}

class _GearDialogState extends State<_GearDialog> {
  late final _brand = TextEditingController(text: widget.gear?.brand)
    ..addListener(() => setState(() {}));
  late final _model = TextEditingController(text: widget.gear?.model)
    ..addListener(() => setState(() {}));
  late final _stock = TextEditingController(
    text: widget.gear?.stock?.toString(),
  );
  late final Map<String, TextEditingController> _specs = {
    for (final f in specFields[widget.type] ?? const <SpecField>[])
      f.key: TextEditingController(
        text: switch (widget.gear?.specs[f.key]) {
          null => '',
          num v => v % 1 == 0 ? v.toStringAsFixed(0) : '$v',
          final v => '$v',
        },
      ),
  };
  late String? _shape = widget.gear?.specs['shape'] as String?;

  // Brewer only: a distributor on the coffee and its weight.
  late bool _distributor = widget.gear?.specs[Gear.distributorKey] == true;
  late final _distributorWeight = TextEditingController(
    text: switch (widget.gear?.specs[Gear.distributorWeightKey]) {
      num v => v % 1 == 0 ? v.toStringAsFixed(0) : '$v',
      _ => '',
    },
  );

  /// The piece's ID — for a new one set once the photo saved it early.
  late String? _id = widget.gear?.id;

  /// The stock as shown: what is left after the shots and brews since it
  /// was entered. Saved unchanged, the count goes on; a new number starts
  /// it anew (FilterStockWatcher).
  late int? _stockShown = widget.gear?.stock;

  // Also opened outside My Coffee Desk: weighing here keeps Pour Over's
  // Auto off the scale too.
  PourOverBrewService? _brew;

  @override
  void initState() {
    super.initState();
    _brew = context.read<PourOverBrewService?>()?..holdScale(this);
    final gear = widget.gear;
    if (gear?.stock == null) return;
    final AppDatabase database;
    try {
      database = context.read<AppDatabase>();
    } on ProviderNotFoundException {
      return; // Tests without a database: the stock as entered.
    }
    database.watchGearShots().first.then((shots) {
      if (!mounted || _stock.text.trim() != '${gear!.stock}') return;
      final left = stockLeftOf(gear, shots);
      _stockShown = left;
      _stock.text = '$left';
    });
  }

  @override
  void dispose() {
    _brew?.releaseScale(this);
    for (final c in [
      _brand,
      _model,
      _stock,
      _distributorWeight,
      ..._specs.values,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  static double? _parse(String s) =>
      double.tryParse(s.trim().replaceAll(',', '.'));

  void _save() {
    _persist();
    Navigator.of(context).pop();
  }

  // A photo for a piece that isn't saved yet: save it now, then choose.
  void _photo() {
    final id = _persist();
    setState(() => _id = id);
    widget.onPhoto?.call(id);
  }

  String _persist() {
    // Brand and model are optional (user 2026-10-19): a piece without them
    // shows as its kind, e.g. "Machine".
    final model = _model.text.trim();
    final id = _id;
    final current = id == null ? null : context.read<GearStore>().byId(id);
    final existing = current ?? widget.gear;
    final brand = _brand.text.trim();
    final fields = specFields[widget.type] ?? const <SpecField>[];
    // Keys this form doesn't know (e.g. from a newer app version) stay.
    final specs = <String, Object?>{
      for (final e in (existing?.specs ?? const {}).entries)
        if (!fields.any((f) => f.key == e.key) &&
            e.key != 'shape' &&
            !(widget.type == GearType.brewer &&
                (e.key == Gear.distributorKey ||
                    e.key == Gear.distributorWeightKey)))
          e.key: e.value,
      for (final f in fields)
        if (_specs[f.key]!.text.trim() case final text when text.isNotEmpty)
          f.key: f.numeric ? (_parse(text) ?? text) : text,
      'shape': ?_shape,
      if (widget.type == GearType.brewer) ...{
        if (_distributor) Gear.distributorKey: true,
        // Kept when unticked, so ticking it again needs no new weighing.
        Gear.distributorWeightKey: ?_parse(_distributorWeight.text),
      },
    };
    final entered = int.tryParse(_stock.text.trim());
    // Unchanged: keep the count running from the old entry.
    final keep = entered != null && entered == _stockShown;
    final stock = keep ? existing?.stock ?? entered : entered;
    if (entered == null) {
      specs.remove(Gear.stockSinceKey);
    } else if (!keep || existing?.stockSince == null) {
      specs[Gear.stockSinceKey] = DateTime.now().toIso8601String();
    }
    return context
        .read<GearStore>()
        .save(
          Gear(
            id: existing?.id ?? '',
            type: widget.type,
            brand: brand.isEmpty ? null : brand,
            model: model,
            // What it serves follows the kind (the form no longer asks).
            brewModes: existing?.brewModes ?? defaultBrewModes(widget.type),
            // The photo may have changed while the dialog was open.
            photoPath: current?.photoPath,
            photoOriginalPath: current?.photoOriginalPath,
            photoBlob: current?.photoBlob,
            photoOriginalBlob: current?.photoOriginalBlob,
            specs: specs,
            stock: hasStock(widget.type) ? stock : null,
          ),
        )
        .id;
  }

  Future<void> _delete() async {
    final gear = widget.gear!;
    if (!await confirmSetupDelete(context, gear.displayName, null) ||
        !mounted) {
      return;
    }
    context.read<GearStore>().remove(gear.id);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<GearStore>();
    final type = widget.type;
    final editing = widget.gear != null;
    final single = type.single.toLowerCase();
    final shapes = gearShapes[type];
    return SetupDialog(
      title: type.single,
      top: widget.top,
      heading: _model.text,
      subheading: _brand.text,
      photo: widget.onPhoto == null
          ? null
          : GearThumb(
              gearId: _id ?? '',
              icon: type.iconAsset({'shape': ?_shape}),
            ),
      onPhoto: _photo,
      canSave: true,
      onSave: _save,
      onDelete: editing ? _delete : null,
      deleteLabel: 'Delete $single',
      children: [
        SetupField(
          key: const ValueKey('gear-brand'),
          controller: _brand,
          label: 'Brand',
          suggestions: store.brandSuggestions(type),
        ),
        SetupField(
          key: const ValueKey('gear-model'),
          controller: _model,
          label: 'Model',
          autofocus: !editing && widget.top == null,
        ),
        for (final f in specFields[type] ?? const <SpecField>[])
          SetupField(
            key: ValueKey('gear-${f.key}'),
            controller: _specs[f.key]!,
            label: f.label,
            suffix: f.unit,
            numeric: f.numeric,
            suggestions: f.numeric
                ? const []
                : store.specSuggestions(type, f.key),
          ),
        // Brewer: weigh it on the connected scale (for Auto in Pour Over).
        if (type == GearType.brewer && _specs['weight'] != null) ...[
          _WeighRow(
            controller: _specs['weight']!,
            hint: 'Weigh it as you brew: with the paper filter, wet or dry.',
          ),
          // A distributor on the coffee (Melodrip): Auto waits for it after
          // the coffee and counts its weight to the setup (user 2026-12-11).
          _DistributorCheck(
            value: _distributor,
            onChanged: (v) => setState(() => _distributor = v),
            weight: _distributorWeight,
          ),
          if (_distributor)
            _WeighRow(
              controller: _distributorWeight,
              compact: true,
              useKey: const ValueKey('weigh-distributor'),
              // Two rows of the same buttons: this one says where it goes.
              useFor: 'Melodrip',
            ),
        ],
        if (hasStock(type))
          SetupField(
            key: const ValueKey('gear-stock'),
            controller: _stock,
            label: 'Stock',
            numeric: true,
          ),
        if (shapes != null)
          SetupRow(
            label: 'Shape',
            child: UnderlineSelect<String?>(
              options: [for (final (v, l) in shapes) UnderlineOption(v, l)],
              value: _shape,
              onChanged: (v) => setState(() => _shape = v),
            ),
          ),
      ],
    );
  }
}

class _ChainDialog extends StatefulWidget {
  const _ChainDialog({this.chain, this.onCopy, this.top});

  final BrewChain? chain;
  final VoidCallback? onCopy;
  final Widget? top;

  @override
  State<_ChainDialog> createState() => _ChainDialogState();
}

class _ChainDialogState extends State<_ChainDialog> {
  late final _name = TextEditingController(text: widget.chain?.name)
    ..addListener(() => setState(() {}));
  late final _gearIds = <String>{...?widget.chain?.gearIds};

  @override
  void initState() {
    super.initState();
    // A chain from before 2026-10-19 may hold two pieces of one kind: keep
    // the first of each, as the choice shows it.
    final store = context.read<GearStore>();
    for (final type in GearType.values) {
      final ids = [
        for (final g in store.ofType(type))
          if (_gearIds.contains(g.id)) g.id,
      ];
      _gearIds.removeAll(ids.skip(1));
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    final store = context.read<GearStore>();
    // Keep the desk's order: by type, then as listed.
    final ids = [
      for (final g in store.gear)
        if (_gearIds.contains(g.id)) g.id,
    ];
    final saved = store.saveChain(
      BrewChain(id: widget.chain?.id ?? '', name: name, gearIds: ids),
    );
    Navigator.of(context).pop(saved);
  }

  Future<void> _delete() async {
    final chain = widget.chain!;
    if (!await confirmSetupDelete(
          context,
          chain.name,
          'The gear stays on the desk.',
        ) ||
        !mounted) {
      return;
    }
    context.read<GearStore>().removeChain(chain.id);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final store = context.watch<GearStore>();
    final editing = widget.chain != null;
    return SetupDialog(
      title: 'Brew chain',
      top: widget.top,
      heading: _name.text,
      canSave: _name.text.trim().isNotEmpty,
      onSave: _save,
      onDelete: editing ? _delete : null,
      deleteLabel: 'Delete brew chain',
      extraAction: editing && widget.onCopy != null
          ? (
              label: 'Copy brew chain',
              icon: Icons.copy_outlined,
              onTap: () {
                Navigator.of(context).pop();
                widget.onCopy!();
              },
            )
          : null,
      children: [
        SetupField(
          key: const ValueKey('chain-name'),
          controller: _name,
          label: 'Name',
          autofocus: !editing && widget.top == null,
        ),
        if (store.gear.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Text(
              'No gear on the desk yet.',
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
            ),
          ),
        for (final type in GearType.values)
          if (store.ofType(type).toList() case final items
              when items.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 2),
              child: Text(
                type.label.toUpperCase(),
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: 11,
                  letterSpacing: 0.8,
                ),
              ),
            ),
            // One piece per category: picking another one replaces it,
            // tapping the chosen one again leaves the category out.
            UnderlineSelect<String>(
              key: ValueKey('chain-${type.name}'),
              options: [
                for (final g in items) UnderlineOption(g.id, g.displayName),
              ],
              value: items
                  .where((g) => _gearIds.contains(g.id))
                  .firstOrNull
                  ?.id,
              allowDeselect: true,
              onChanged: (id) => setState(() {
                _gearIds.removeAll([for (final g in items) g.id]);
                if (id != null) _gearIds.add(id);
              }),
            ),
          ],
      ],
    );
  }
}

// Below the brewer's weight: what to put on the scale, and taking the
// weight from the connected Pour Over scale (Tare first, then put it on).
class _WeighRow extends StatelessWidget {
  const _WeighRow({
    required this.controller,
    this.hint,
    this.compact = false,
    this.useKey,
    this.useFor,
  });

  final TextEditingController controller;
  final Key? useKey;

  /// Named on the button ("Use 42.5 g for Melodrip").
  final String? useFor;
  final String? hint;

  /// Only the scale's buttons, and nothing without a scale (the
  /// distributor's line stays one line then).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // Not every place that opens the dialog has a scale (tests).
    final scale = context.watch<BrewScale?>();
    final grams = scale != null && scale.isConnected ? scale.grams : null;
    if (compact && grams == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hint case final String hint)
            Text(
              hint,
              style: TextStyle(color: colors.textTertiary, fontSize: 12),
            ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (grams == null)
                Text(
                  'Connect a scale to weigh it here',
                  style: TextStyle(color: colors.textTertiary, fontSize: 12),
                )
              else ...[
                TextButton(
                  onPressed: () => scale!.tare().catchError((Object _) {}),
                  child: Text(
                    'Tare',
                    style: TextStyle(color: colors.accent, fontSize: 13),
                  ),
                ),
                TextButton(
                  key: useKey,
                  onPressed: () {
                    final g = (grams * 10).roundToDouble() / 10;
                    final text = g % 1 == 0
                        ? g.toStringAsFixed(0)
                        : g.toStringAsFixed(1);
                    controller.value = TextEditingValue(
                      text: text,
                      selection: TextSelection.collapsed(offset: text.length),
                    );
                  },
                  child: Text(
                    useFor == null
                        ? 'Use ${grams.toStringAsFixed(1)} g'
                        : 'Use ${grams.toStringAsFixed(1)} g for $useFor',
                    style: TextStyle(color: colors.accent, fontSize: 13),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

// One line under the brewer's weight: "Distributor" tick box, "Melodrip ⓘ"
// and the distributor's weight (user 2026-12-11).
class _DistributorCheck extends StatelessWidget {
  const _DistributorCheck({
    required this.value,
    required this.onChanged,
    required this.weight,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final TextEditingController weight;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 2),
      child: Row(
        children: [
          Semantics(
            label: 'Distributor',
            checked: value,
            child: InkWell(
              key: const ValueKey('gear-distributor'),
              borderRadius: BorderRadius.circular(10),
              onTap: () => onChanged(!value),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: colors.textTertiary,
                          width: 1.4,
                        ),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: value
                          ? Icon(
                              Icons.check,
                              size: 11,
                              color: colors.textSecondary,
                            )
                          : null,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Distributor',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          // Gives way first with a large font: the line stays one line.
          Flexible(
            child: Text(
              'Melodrip',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: colors.textTertiary, fontSize: 14),
            ),
          ),
          const SizedBox(width: 4),
          const SettingsInfo(
            'Weight of the Melodrip for Z1 and Z1 MK2. '
            'Auto will wait for it before the first pour.',
          ),
          const Spacer(),
          Text(
            'Weight',
            style: TextStyle(color: colors.textSecondary, fontSize: 14),
          ),
          const SizedBox(width: 8),
          // Narrow: SetupField shows its label as the hint, here the dash
          // of an empty value.
          SizedBox(
            width: 64,
            child: SetupField(
              key: const ValueKey('gear-distributorWeight'),
              controller: weight,
              label: '—',
              suffix: 'g',
              numeric: true,
            ),
          ),
        ],
      ),
    );
  }
}
