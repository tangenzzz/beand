import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../database/database.dart';
import '../../services/ai/ai_settings.dart';
import '../../services/dial_in_source.dart';
import '../../services/live_shot_service.dart';
import '../../services/setup_suggestion.dart';
import '../../services/shot_setup.dart';
import '../history/setup_suggestion_widgets.dart';
import '../../theme/app_theme.dart';
import '../../models/shot_rating.dart';
import '../../widgets/taste_rater.dart';
import '../history/history_logic.dart';
import '../history/history_widgets.dart';
import '../history/shot_detail_screen.dart';
import '../../widgets/app_button.dart';
import '../dial_in/dial_in_screen.dart';
import 'tile_title.dart';

// Post-shot card: the most recently saved shot with rating (stars and taste
// flower) and note — the same data as in the history shot detail. At the
// bottom the Save button: it completes the cycle and releases the pre-shot
// card again (see LiveShotService.activeCard), and empties the card until
// the next shot of this machine arrives.

/// Pref key: time (ms since epoch) of the last shot confirmed with Save on
/// this machine. Shots up to that time no longer show in the card. Local
/// per device on purpose (not in syncedSettingKeys): a Save on another
/// device must not empty this card.
String postConfirmedPrefKey(String machine) => 'post_card_confirmed_$machine';

class PostShotCard extends StatefulWidget {
  const PostShotCard({super.key});

  @override
  State<PostShotCard> createState() => _PostShotCardState();
}

class _PostShotCardState extends State<PostShotCard> {
  // Create once: a new stream per build() would resubscribe and requery on
  // every rebuild of the carousel.
  //
  // Only shots of the machine whose home screen this card belongs to — each
  // home provides its own LiveShotService (see live_tab.dart), which knows
  // its machine key. Without this, the last Meticulous shot would show in
  // the card after a GaggiMate brew.
  late final Stream<ShotEntry?> _latest = context
      .read<AppDatabase>()
      .watchLatestShotEntry(
        machine: context.read<LiveShotService>().machineKey,
      );

  // The setup a shot without one would get on Save (see _SuggestionBox).
  final _chosen = ValueNotifier<SetupSuggestion?>(null);

  // Time of the last confirmed shot (see postConfirmedPrefKey); null =
  // nothing confirmed yet. Until the pref is read the card stays empty, so
  // a confirmed shot does not flash up at startup.
  int? _confirmedMs;
  bool _confirmedLoaded = false;

  String get _prefKey =>
      postConfirmedPrefKey(context.read<LiveShotService>().machineKey);

  @override
  void initState() {
    super.initState();
    final key = _prefKey;
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() {
        _confirmedMs = prefs.getInt(key);
        _confirmedLoaded = true;
      });
    });
  }

  bool _isOpen(ShotEntry entry) {
    final confirmed = _confirmedMs;
    return confirmed == null ||
        entry.shot.timestamp.millisecondsSinceEpoch > confirmed;
  }

  Future<void> _setConfirmed(int? ms) async {
    setState(() => _confirmedMs = ms);
    final prefs = await SharedPreferences.getInstance();
    if (ms == null) {
      await prefs.remove(_prefKey);
    } else {
      await prefs.setInt(_prefKey, ms);
    }
  }

  // Save: takes the suggested setup, completes the cycle and empties the
  // card. The message offers Undo against a mistap.
  Future<void> _save(ShotEntry entry) async {
    FocusScope.of(context).unfocus();
    final live = context.read<LiveShotService>();
    final messenger = ScaffoldMessenger.of(context);
    await _applySuggestion(entry.shot);
    if (!mounted) return;
    final previous = _confirmedMs;
    await _setConfirmed(entry.shot.timestamp.millisecondsSinceEpoch);
    live.confirmPostShot();
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: const Text('Saved'),
        duration: const Duration(seconds: 3),
        // Flutter keeps snackbars with an action until tapped away.
        persist: false,
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            if (!mounted) return;
            _setConfirmed(previous);
            live.undoConfirmPostShot();
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    _chosen.dispose();
    super.dispose();
  }

  // Save on a shot without its setup takes the suggestion shown — only into
  // fields still empty, so what was entered in the shot detail meanwhile
  // stays.
  Future<void> _applySuggestion(Shot shot) async {
    final s = _chosen.value;
    if (s == null || !shotNeedsDetails(shot)) return;
    await s.applyTo(context.read<AppDatabase>(), shot.id);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: context.colors.card,
        borderRadius: BorderRadius.circular(AppRadii.tile),
      ),
      padding: const EdgeInsets.all(14),
      child: StreamBuilder<ShotEntry?>(
        stream: _latest,
        builder: (context, snapshot) {
          final latest = snapshot.data;
          final entry = latest != null && _confirmedLoaded && _isOpen(latest)
              ? latest
              : null;
          final isActiveCard = context.select<LiveShotService, bool>(
            (s) => s.activeCard == ActiveCard.post,
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TileTitle(short: 'POST', active: isActiveCard),
              const SizedBox(height: 10),
              Expanded(
                child: entry != null
                    // Key per shot: for a new shot the note starts empty.
                    ? _Body(
                        key: ValueKey(entry.shot.id),
                        entry: entry,
                        chosen: _chosen,
                      )
                    : !_confirmedLoaded && latest != null
                    ? const SizedBox.shrink()
                    : _Empty(saved: latest),
              ),
              // The AI analysis is tailored to espresso — there is none for
              // pour over.
              if (entry != null && entry.shot.machine != 'pourover')
                _AnalyseRow(shot: entry.shot),
              const SizedBox(height: 10),
              // Empty after Save: the button becomes "Open last shot" (gray,
              // so it does not compete with the accent Save of a new shot).
              if (entry == null && latest != null && _confirmedLoaded)
                AppButton(
                  key: const ValueKey('post-open-last'),
                  label: latest.shot.machine == 'pourover'
                      ? 'Open last brew'
                      : 'Open last shot',
                  variant: AppButtonVariant.neutral,
                  onPressed: () {
                    FocusScope.of(context).unfocus();
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            ShotDetailScreen(shotId: latest.shot.id),
                      ),
                    );
                  },
                )
              else
                AppButton(
                  label: 'Save',
                  onPressed: entry == null ? null : () => _save(entry),
                ),
              const SizedBox(height: AppSpacing.tileActionBottom),
            ],
          );
        },
      ),
    );
  }
}

// Empty card: before the first shot, or after Save until the next one
// ([saved] = the last, already confirmed shot). After Save a check in the
// accent color in the middle; the button below opens that shot.
class _Empty extends StatelessWidget {
  const _Empty({required this.saved});

  final ShotEntry? saved;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shot = saved?.shot;
    if (shot == null) {
      return Align(
        alignment: Alignment.topLeft,
        child: Text(
          'No shot yet. Your last shot shows up here for rating.',
          style: TextStyle(color: colors.textSecondary, fontSize: 13),
        ),
      );
    }
    final noun = shot.machine == 'pourover' ? 'brew' : 'shot';
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            key: const ValueKey('post-saved-check'),
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: colors.divider, width: 1.5),
            ),
            child: Icon(Icons.check_rounded, size: 28, color: colors.accent),
          ),
          const SizedBox(height: 14),
          Text(
            'Your next $noun lands here.',
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.textSecondary, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

// Quiet row above Save: opens the shot detail and starts the analysis there
// — the card has no room to show it itself. Only present when AI is set up
// and the feature is on.
class _AnalyseRow extends StatelessWidget {
  const _AnalyseRow({required this.shot});

  final Shot shot;

  @override
  Widget build(BuildContext context) {
    final enabled = context.select<AiSettings, bool>(
      (s) => s.isEnabled(AiFeature.shotAnalysis),
    );
    if (!enabled) return const SizedBox.shrink();
    final colors = context.colors;
    return InkWell(
      onTap: () {
        FocusScope.of(context).unfocus();
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ShotDetailScreen(shotId: shot.id, analyse: true),
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 2),
        child: Row(
          children: [
            Icon(
              Icons.auto_awesome_outlined,
              size: 16,
              color: colors.textSecondary,
            ),
            const SizedBox(width: 8),
            Text(
              shot.aiAnalysis == null ? 'Analyse this shot' : 'Show analysis',
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}

// Save (see _PostShotCardState._save): rating and note go into the DB
// debounced anyway — the button takes focus away from the text field (which
// writes the note immediately), releases the pre-shot card again and empties
// this card. Same style and same bottom spacing as the buttons of the other
// two cards.

class _Body extends StatelessWidget {
  const _Body({super.key, required this.entry, required this.chosen});

  final ShotEntry entry;
  final ValueNotifier<SetupSuggestion?> chosen;

  @override
  Widget build(BuildContext context) {
    final shot = entry.shot;
    final bean = entry.bean;
    final profile = (shot.profileName ?? '').trim();
    final title = bean?.name ?? (profile.isEmpty ? 'Shot' : profile);
    final details = [
      // Espresso (no machine) has only the one stand-in profile name.
      if (bean != null && profile.isNotEmpty && shot.machine != 'espresso')
        profile,
      // Pour over: water poured and the yield (the coffee in the server,
      // "—" where nothing was weighed).
      if (shot.machine == 'pourover') ...[
        if (shot.finalWeight != null) 'Water ${grams(shot.finalWeight!)} g',
        shot.beverageGrams != null
            ? 'Yield ${grams(shot.beverageGrams!)} g'
            : 'Yield —',
      ] else if (shot.finalWeight != null)
        shot.doseGrams != null
            ? '${grams(shot.doseGrams!)} → ${grams(shot.finalWeight!)} g'
            : '${grams(shot.finalWeight!)} g',
      if (shot.durationMs != null)
        shot.machine == 'pourover'
            ? clockTime(shot.durationMs!)
            : '${seconds(shot.durationMs!)} s',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => ShotDetailScreen(shotId: shot.id),
            ),
          ),
          child: Row(
            children: [
              ShotAvatar(shot: shot, bean: bean, size: 34, badge: 14),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.colors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        dateTimeLabel(shot.timestamp),
                        details,
                      ].where((t) => t.isNotEmpty).join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.colors.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right,
                color: context.colors.textTertiary,
                size: 20,
              ),
            ],
          ),
        ),
        // Brewed while the app was closed (or added later): what Save would
        // fill in, from the Pre-Shot card or the last shot with this profile.
        if (shotNeedsDetails(shot)) _SuggestionBox(shot: shot, chosen: chosen),
        // A machine the app does not talk to: yield and time by hand
        // (prefilled with what the scale and the app's clock measured).
        if (shot.machine == 'espresso') ...[
          const SizedBox(height: 8),
          _ManualFacts(shot: shot),
        ],
        // Stars, divider and chips need spacing, otherwise they stick
        // together.
        const SizedBox(height: 10),
        Center(
          child: StarRating(
            rating: shot.rating ?? 0,
            size: 22,
            gap: 3,
            tapPadding: 5,
            onChanged: (n) =>
                context.read<AppDatabase>().setShotStars(shot.id, n),
          ),
        ),
        const SizedBox(height: 10),
        Divider(height: 1, color: context.colors.divider),
        const SizedBox(height: 12),
        _TasteBlock(shot: shot),
        _DialInLink(shot: shot),
        const SizedBox(height: 4),
        Expanded(
          child: ShotNotesField(
            shotId: shot.id,
            initial: shot.notes,
            expands: true,
          ),
        ),
      ],
    );
  }
}

// The drag rating in the card, one axis at a time. The values go into the
// DB immediately — like the stars; the Save button only completes the
// cycle.
class _TasteBlock extends StatefulWidget {
  const _TasteBlock({required this.shot});

  final Shot shot;

  @override
  State<_TasteBlock> createState() => _TasteBlockState();
}

class _TasteBlockState extends State<_TasteBlock> {
  late final Future<RateValues?> _previous = context
      .read<AppDatabase>()
      .previousRateValues(widget.shot);

  @override
  Widget build(BuildContext context) {
    final db = context.read<AppDatabase>();
    return FutureBuilder<RateValues?>(
      future: _previous,
      builder: (context, snapshot) => TasteRater(
        values: widget.shot.rateValues,
        previous: snapshot.data,
        onChanged: (axis, value) => db.setShotRate(widget.shot.id, axis, value),
      ),
    );
  }
}

// "Open dial-in" under the rating: the coffee × profile of this shot, to see
// what the last changes did. Nothing for Pour Over or a shot without bean
// or profile.
class _DialInLink extends StatefulWidget {
  const _DialInLink({required this.shot});

  final Shot shot;

  @override
  State<_DialInLink> createState() => _DialInLinkState();
}

class _DialInLinkState extends State<_DialInLink> {
  late Future<({String coffee, String profile, String name})?> _target =
      _find();

  Future<({String coffee, String profile, String name})?> _find() =>
      dialInOfShot(context.read<AppDatabase>(), widget.shot);

  @override
  void didUpdateWidget(_DialInLink old) {
    super.didUpdateWidget(old);
    final a = old.shot, b = widget.shot;
    if (a.id != b.id ||
        a.beanId != b.beanId ||
        a.profileName != b.profileName) {
      _target = _find();
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _target,
      builder: (context, snap) {
        final t = snap.data;
        if (t == null) return const SizedBox(height: 6);
        return Center(
          child: TextButton(
            key: const ValueKey('open-dial-in'),
            style: TextButton.styleFrom(
              foregroundColor: context.colors.accent,
              minimumSize: const Size(0, 44),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => DialInScreen(
                  coffeeKey: t.coffee,
                  profileKey: t.profile,
                  coffeeName: t.name,
                  shotId: widget.shot.id,
                ),
              ),
            ),
            child: const Text('Open dial-in'),
          ),
        );
      },
    );
  }
}

// Yield and time of an Espresso shot (Home → Espresso), editable in place:
// without a scale the yield is only known from the user. Writes after a
// short pause in typing.
class _ManualFacts extends StatefulWidget {
  const _ManualFacts({required this.shot});

  final Shot shot;

  @override
  State<_ManualFacts> createState() => _ManualFactsState();
}

class _ManualFactsState extends State<_ManualFacts> {
  late final _yield = TextEditingController(
    text: _num(widget.shot.finalWeight),
  );
  late final _time = TextEditingController(
    text: _num(
      widget.shot.durationMs == null ? null : widget.shot.durationMs! / 1000,
    ),
  );
  Timer? _debounce;

  static String _num(double? v) =>
      v == null ? '' : v.toStringAsFixed(v.truncateToDouble() == v ? 0 : 1);

  static double? _parse(String t) =>
      double.tryParse(t.trim().replaceAll(',', '.'));

  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _write);
  }

  void _write() {
    _debounce?.cancel();
    final grams = _parse(_yield.text);
    final seconds = _parse(_time.text);
    unawaited(
      context.read<AppDatabase>().updateShotFields(
        widget.shot.id,
        ShotsCompanion(
          finalWeight: Value(grams),
          durationMs: Value(seconds == null ? null : (seconds * 1000).round()),
        ),
      ),
    );
  }

  @override
  void dispose() {
    if (_debounce?.isActive ?? false) _write();
    _yield.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _Field(
            label: 'Yield',
            unit: 'g',
            controller: _yield,
            onChanged: (_) => _changed(),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _Field(
            label: 'Time',
            unit: 's',
            controller: _time,
            onChanged: (_) => _changed(),
          ),
        ),
      ],
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.unit,
    required this.controller,
    required this.onChanged,
  });

  final String label;
  final String unit;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return TextField(
      controller: controller,
      onChanged: onChanged,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
      textAlign: TextAlign.end,
      style: TextStyle(color: colors.textPrimary, fontSize: 14),
      decoration: InputDecoration(
        isDense: true,
        prefixText: '$label  ',
        prefixStyle: TextStyle(color: colors.textSecondary, fontSize: 12),
        suffixText: ' $unit',
        suffixStyle: TextStyle(color: colors.textSecondary, fontSize: 12),
        hintText: '—',
        hintStyle: TextStyle(color: colors.textTertiary),
        contentPadding: const EdgeInsets.symmetric(vertical: 8),
        enabledBorder: UnderlineInputBorder(
          borderSide: BorderSide(color: colors.divider),
        ),
        focusedBorder: UnderlineInputBorder(
          borderSide: BorderSide(color: colors.accent),
        ),
      ),
    );
  }
}

// The suggested setup of a shot that came in without one (user 2026-11-23):
// its source ("Pre-Shot" / "Last shot") and what Save would write — dimmed,
// it is only a suggestion.
class _SuggestionBox extends StatefulWidget {
  const _SuggestionBox({required this.shot, required this.chosen});

  final Shot shot;
  final ValueNotifier<SetupSuggestion?> chosen;

  @override
  State<_SuggestionBox> createState() => _SuggestionBoxState();
}

class _SuggestionBoxState extends State<_SuggestionBox> {
  List<SetupSuggestion>? _options;
  SetupSource? _source;

  @override
  void initState() {
    super.initState();
    widget.chosen.value = null;
    _load();
  }

  Future<void> _load() async {
    ShotSetups? setups;
    try {
      setups = context.read<ShotSetups>();
    } on ProviderNotFoundException {
      setups = null;
    }
    final options = await suggestSetups(
      context.read<AppDatabase>(),
      widget.shot,
      setups: setups,
    );
    if (!mounted) return;
    setState(() {
      _options = options;
      _source = options.firstOrNull?.source;
    });
    widget.chosen.value = options.firstOrNull;
  }

  void _pick(SetupSource? source) {
    final s = _options?.where((o) => o.source == source).firstOrNull;
    if (s == null) return;
    setState(() => _source = source);
    widget.chosen.value = s;
  }

  @override
  Widget build(BuildContext context) {
    final options = _options;
    if (options == null || options.isEmpty) return const SizedBox.shrink();
    final colors = context.colors;
    final current =
        options.where((o) => o.source == _source).firstOrNull ?? options.first;
    final others = options.length > 1;
    // One line — the card has a fixed height: the source (tapping it
    // switches when there are two), then what Save would write, dimmed.
    // Tapping that opens the shot to change a value first.
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        key: const ValueKey('post-suggestion'),
        decoration: BoxDecoration(
          border: Border.all(color: colors.divider),
          borderRadius: BorderRadius.circular(10),
        ),
        padding: const EdgeInsets.fromLTRB(10, 2, 2, 2),
        child: Row(
          children: [
            InkWell(
              key: const ValueKey('post-suggestion-source'),
              onTap: others
                  ? () => _pick(
                      options[(options.indexOf(current) + 1) % options.length]
                          .source,
                    )
                  : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      current.source.label,
                      style: TextStyle(
                        color: others ? colors.accent : colors.textTertiary,
                        fontSize: 11.5,
                      ),
                    ),
                    if (others)
                      Icon(Icons.swap_horiz, size: 14, color: colors.accent),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ShotDetailScreen(shotId: widget.shot.id),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SetupSummary(
                        suggestion: current,
                        style: TextStyle(
                          color: colors.textSecondary.withValues(alpha: 0.75),
                          fontSize: 12,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right,
                      size: 18,
                      color: colors.textTertiary,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
