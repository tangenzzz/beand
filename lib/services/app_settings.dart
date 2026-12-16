import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/currency.dart';
import '../theme/app_colors.dart';

// The switchable home views (pills at the top left of the Home tab).
enum HomeMode {
  meticulous('Meticulous'),
  pourOver('Pour Over'),
  gaggimate('GaggiMate'),
  // An espresso machine without an app connection: shots are logged by
  // hand, optionally with a Bluetooth scale and/or a pressure sensor.
  espresso('Espresso');

  const HomeMode(this.label);

  final String label;
}

// Configurable fields of the bean form (photo, name and roastery are
// fixed). The order of the values is the default order.
enum BeanFormField {
  processing('Processing'),
  roastLevel('Roast level'),
  country('Country'),
  region('Region'),
  variety('Variety'),
  producer('Producer'),
  altitude('Altitude'),
  roastedFor('Roasted for'),
  type('Type'),
  taste('Taste'),
  roastDate('Roast date'),
  weight('Weight'),
  cost('Cost');

  const BeanFormField(this.label);

  final String label;
}

// Which photo is shown in the circle on the shot in the history (and in the
// post-shot card): the profile's or the bean's that was used.
enum HistoryAvatar {
  profile('Profile photo'),
  bean('Bean photo');

  const HistoryAvatar(this.label);

  final String label;
}

// App-wide settings (Settings menu), stored locally in shared_preferences.
/// Which beans the list shows (Beans tab, above the list).
enum BeanStatus {
  all('All'),
  open('Open'),
  sealed('Sealed'),
  frozen('Frozen'),
  finished('Finished');

  const BeanStatus(this.label);
  final String label;
}

class AppSettings extends ChangeNotifier {
  AppSettings({
    bool showFreshnessRing = true,
    bool showBeanStock = true,
    bool finishBags = true,
    double emptyBelowGrams = 0,
    Set<HomeMode> enabledHomeModes = defaultEnabledHomeModes,
    HomeMode homeMode = HomeMode.meticulous,
    List<HomeMode> homeModeOrder = HomeMode.values,
    List<BeanFormField> beanFormOrder = BeanFormField.values,
    Set<BeanFormField> hiddenBeanFormFields = const {},
    HistoryAvatar historyAvatar = HistoryAvatar.profile,
    BeanStatus beanStatus = BeanStatus.all,
    AppThemeMode themeMode = AppThemeMode.system,
    AppAccent accent = AppAccent.teal,
    bool showStageDetails = true,
    bool showShotFacts = true,
    bool showDaysOffRoast = true,
    bool showGrindFromZero = false,
    bool expandAiAnalysis = true,
    bool expandProfileCurve = true,
    String beanCurrency = defaultCurrencyCode,
    String statisticsPeriod = 'month',
    bool gearBeansOpen = true,
    Map<HomeMode, String> homeModeNames = const {},
  }) {
    _showFreshnessRing = showFreshnessRing;
    _showBeanStock = showBeanStock;
    _finishBags = finishBags;
    _emptyBelowGrams = emptyBelowGrams;
    _showStageDetails = showStageDetails;
    _showShotFacts = showShotFacts;
    _showDaysOffRoast = showDaysOffRoast;
    _showGrindFromZero = showGrindFromZero;
    _expandAiAnalysis = expandAiAnalysis;
    _expandProfileCurve = expandProfileCurve;
    _enabledHomeModes = {...enabledHomeModes};
    _homeMode = homeMode;
    _homeModeOrder = normalizeHomeModeOrder(homeModeOrder);
    _beanFormOrder = normalizeBeanFormOrder(beanFormOrder);
    _hiddenBeanFormFields = {...hiddenBeanFormFields};
    _historyAvatar = historyAvatar;
    _beanStatus = beanStatus;
    _themeMode = themeMode;
    _accent = accent;
    _beanCurrency = currencyFor(beanCurrency).code;
    _statisticsPeriod = statisticsPeriod;
    _gearBeansOpen = gearBeansOpen;
    _homeModeNames = {...homeModeNames};
  }

  static const showFreshnessRingPrefKey = 'beans_show_freshness_ring';
  static const showBeanStockPrefKey = 'beans_show_stock';
  static const finishBagsPrefKey = 'beans_finish_bags';
  static const emptyBelowPrefKey = 'beans_empty_below_grams';
  static const showStageDetailsPrefKey = 'history_show_stage_details';
  static const showShotFactsPrefKey = 'history_show_shot_facts';
  static const showDaysOffRoastPrefKey = 'history_show_days_off_roast';
  static const showGrindFromZeroPrefKey = 'history_show_grind_from_zero';
  static const expandAiAnalysisPrefKey = 'history_expand_ai_analysis';
  static const expandProfileCurvePrefKey = 'profile_expand_curve';
  static const statisticsPeriodPrefKey = 'statistics_period';
  static const gearBeansOpenPrefKey = 'statistics_gear_beans_open';
  static const homeModePrefKey = 'home_mode_selected';
  static const homeModeOrderPrefKey = 'home_mode_order';
  // New key with the bean card (2026-11-06): its first row is Processing and
  // Roast level, a saved order from before would keep them apart.
  static const beanFormOrderPrefKey = 'beans_form_order_card';
  static const beanFormHiddenPrefKey = 'beans_form_hidden';
  static const historyAvatarPrefKey = 'history_avatar';
  static const beanCurrencyPrefKey = 'beans_currency';
  // Per device, not synced: what this device looks at right now.
  static const beanStatusPrefKey = 'beans_status';
  static const themeModePrefKey = 'appearance_theme_mode';
  static const accentPrefKey = 'appearance_accent';
  static String homeModeNamePrefKey(HomeMode mode) =>
      'home_mode_name_${mode.name}';
  static String homeModeEnabledPrefKey(HomeMode mode) =>
      'home_mode_enabled_${mode.name}';

  // GaggiMate is supported (see lib/machines/gaggimate/), but hidden by
  // default: without such a machine on the network the pill is useless, and
  // the service only connects once it is shown.
  static const defaultEnabledHomeModes = {
    HomeMode.meticulous,
    HomeMode.pourOver,
  };

  static Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    return AppSettings(
      showFreshnessRing: prefs.getBool(showFreshnessRingPrefKey) ?? true,
      showBeanStock: prefs.getBool(showBeanStockPrefKey) ?? true,
      finishBags: prefs.getBool(finishBagsPrefKey) ?? true,
      emptyBelowGrams: prefs.getDouble(emptyBelowPrefKey) ?? 0,
      showStageDetails: prefs.getBool(showStageDetailsPrefKey) ?? true,
      showShotFacts: prefs.getBool(showShotFactsPrefKey) ?? true,
      showDaysOffRoast: prefs.getBool(showDaysOffRoastPrefKey) ?? true,
      showGrindFromZero: prefs.getBool(showGrindFromZeroPrefKey) ?? false,
      expandAiAnalysis: prefs.getBool(expandAiAnalysisPrefKey) ?? true,
      expandProfileCurve: prefs.getBool(expandProfileCurvePrefKey) ?? true,
      statisticsPeriod: prefs.getString(statisticsPeriodPrefKey) ?? 'month',
      gearBeansOpen: prefs.getBool(gearBeansOpenPrefKey) ?? true,
      homeModeNames: {
        for (final mode in HomeMode.values)
          if (prefs.getString(homeModeNamePrefKey(mode)) case final n?
              when n.trim().isNotEmpty)
            mode: n.trim(),
      },
      enabledHomeModes: {
        for (final mode in HomeMode.values)
          if (prefs.getBool(homeModeEnabledPrefKey(mode)) ??
              defaultEnabledHomeModes.contains(mode))
            mode,
      },
      beanStatus:
          BeanStatus.values.asNameMap()[prefs.getString(beanStatusPrefKey)] ??
          BeanStatus.all,
      homeMode:
          HomeMode.values.asNameMap()[prefs.getString(homeModePrefKey)] ??
          HomeMode.meticulous,
      homeModeOrder: _modesFromNames(prefs.getStringList(homeModeOrderPrefKey)),
      beanFormOrder: _fieldsFromNames(
        prefs.getStringList(beanFormOrderPrefKey),
      ),
      hiddenBeanFormFields: _fieldsFromNames(
        prefs.getStringList(beanFormHiddenPrefKey),
      ).toSet(),
      historyAvatar:
          HistoryAvatar.values.asNameMap()[prefs.getString(
            historyAvatarPrefKey,
          )] ??
          HistoryAvatar.profile,
      themeMode:
          AppThemeMode.values.asNameMap()[prefs.getString(themeModePrefKey)] ??
          AppThemeMode.system,
      accent:
          AppAccent.values.asNameMap()[prefs.getString(accentPrefKey)] ??
          AppAccent.teal,
      beanCurrency: prefs.getString(beanCurrencyPrefKey) ?? defaultCurrencyCode,
    );
  }

  static List<HomeMode> _modesFromNames(List<String>? names) {
    final byName = HomeMode.values.asNameMap();
    return [
      for (final name in names ?? const <String>[])
        if (byName[name] != null) byName[name]!,
    ];
  }

  // Remove duplicates, append modes added later at the end — so a stored
  // order survives an app update.
  static List<HomeMode> normalizeHomeModeOrder(Iterable<HomeMode> order) {
    final result = <HomeMode>[];
    for (final mode in [...order, ...HomeMode.values]) {
      if (!result.contains(mode)) result.add(mode);
    }
    return result;
  }

  static List<BeanFormField> _fieldsFromNames(List<String>? names) {
    final byName = BeanFormField.values.asNameMap();
    return [
      for (final name in names ?? const <String>[])
        if (byName[name] != null) byName[name]!,
    ];
  }

  // Remove duplicates and append missing fields (e.g. ones added later) at
  // the end in default order.
  static List<BeanFormField> normalizeBeanFormOrder(
    Iterable<BeanFormField> order,
  ) {
    final result = <BeanFormField>[];
    for (final field in order) {
      if (!result.contains(field)) result.add(field);
    }
    // A field the saved order doesn't know yet (e.g. Roast level, new
    // 2026-10-19) goes right after its predecessor in the default order when
    // that one was saved, otherwise to the end.
    final saved = result.toSet();
    for (var i = 0; i < BeanFormField.values.length; i++) {
      final field = BeanFormField.values[i];
      if (result.contains(field)) continue;
      final previous = i == 0 ? null : BeanFormField.values[i - 1];
      if (previous != null && saved.contains(previous)) {
        result.insert(result.indexOf(previous) + 1, field);
      } else {
        result.add(field);
      }
    }
    return result;
  }

  /// After adopting data from sync: re-read all values from the prefs.
  Future<void> reload() async {
    final fresh = await load();
    _showFreshnessRing = fresh._showFreshnessRing;
    _showBeanStock = fresh._showBeanStock;
    _finishBags = fresh._finishBags;
    _emptyBelowGrams = fresh._emptyBelowGrams;
    _showStageDetails = fresh._showStageDetails;
    _showShotFacts = fresh._showShotFacts;
    _showDaysOffRoast = fresh._showDaysOffRoast;
    _showGrindFromZero = fresh._showGrindFromZero;
    _expandAiAnalysis = fresh._expandAiAnalysis;
    _expandProfileCurve = fresh._expandProfileCurve;
    _enabledHomeModes = fresh._enabledHomeModes;
    _homeMode = fresh._homeMode;
    _homeModeOrder = fresh._homeModeOrder;
    _beanFormOrder = fresh._beanFormOrder;
    _hiddenBeanFormFields = fresh._hiddenBeanFormFields;
    _historyAvatar = fresh._historyAvatar;
    _beanStatus = fresh._beanStatus;
    _themeMode = fresh._themeMode;
    _accent = fresh._accent;
    _beanCurrency = fresh._beanCurrency;
    _statisticsPeriod = fresh._statisticsPeriod;
    _gearBeansOpen = fresh._gearBeansOpen;
    _homeModeNames = fresh._homeModeNames;
    fresh.dispose();
    notifyListeners();
  }

  late bool _showFreshnessRing;
  late String _statisticsPeriod;
  late bool _gearBeansOpen;
  late Map<HomeMode, String> _homeModeNames;

  /// The name of a Home view as shown on its pill — set by the user
  /// (Settings → Home → Espresso → Display name: "Lelit Bianca"), else
  /// the view's own.
  String homeModeName(HomeMode mode) => _homeModeNames[mode] ?? mode.label;

  /// Empty goes back to the view's own name.
  Future<void> setHomeModeName(HomeMode mode, String name) async {
    final trimmed = name.trim();
    final next = trimmed.isEmpty || trimmed == mode.label ? null : trimmed;
    if (next == _homeModeNames[mode]) return;
    if (next == null) {
      _homeModeNames.remove(mode);
    } else {
      _homeModeNames[mode] = next;
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    if (next == null) {
      await prefs.remove(homeModeNamePrefKey(mode));
    } else {
      await prefs.setString(homeModeNamePrefKey(mode), next);
    }
  }

  late bool _showBeanStock;
  late bool _finishBags;
  late double _emptyBelowGrams;
  late bool _showStageDetails;
  late bool _showShotFacts;
  late bool _showDaysOffRoast;
  late bool _showGrindFromZero;
  late bool _expandAiAnalysis;
  late bool _expandProfileCurve;
  late Set<HomeMode> _enabledHomeModes;
  late HomeMode _homeMode;
  late List<HomeMode> _homeModeOrder;
  late List<BeanFormField> _beanFormOrder;
  late Set<BeanFormField> _hiddenBeanFormFields;
  late HistoryAvatar _historyAvatar;
  late BeanStatus _beanStatus;
  late AppThemeMode _themeMode;
  late AppAccent _accent;
  late String _beanCurrency;

  // Freshness ring (days since roast) in the bean list and picker; off =
  // only the text "12 d".
  bool get showFreshnessRing => _showFreshnessRing;

  Future<void> setShowFreshnessRing(bool value) async {
    if (value == _showFreshnessRing) return;
    _showFreshnessRing = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(showFreshnessRingPrefKey, value);
  }

  // Remaining amount in the bag: ring around the bean photo plus grams, and
  // the pre-shot card hides empty beans. Only for beans with a bag weight.
  bool get showBeanStock => _showBeanStock;

  Future<void> setShowBeanStock(bool value) async {
    if (value == _showBeanStock) return;
    _showBeanStock = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(showBeanStockPrefKey, value);
  }

  // Plans to use up a nearly empty bag (BagPlanService), in the Beans tab
  // and the Pre cards. Works with the bag level only.
  bool get finishBags => _finishBags;

  Future<void> setFinishBags(bool value) async {
    if (value == _finishBags) return;
    _finishBags = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(finishBagsPrefKey, value);
  }

  // A shot or brew that leaves less than this in the bag marks it as empty
  // (BagEmptyWatcher). 0 = off. Works with the bag level only.
  double get emptyBelowGrams => _emptyBelowGrams;

  Future<void> setEmptyBelowGrams(double value) async {
    if (value == _emptyBelowGrams) return;
    _emptyBelowGrams = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(emptyBelowPrefKey, value);
  }

  // Shot detail: target and result of the stage at the cursor below the
  // stage bar — expandable/collapsible via the stage name, for a cleaner
  // view. Applies to all shots until toggled again.
  bool get showStageDetails => _showStageDetails;

  Future<void> setShowStageDetails(bool value) async {
    if (value == _showStageDetails) return;
    _showStageDetails = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(showStageDetailsPrefKey, value);
  }

  // Fixed findings without AI below the curve in the shot detail (History
  // settings).
  bool get showShotFacts => _showShotFacts;

  Future<void> setShowShotFacts(bool value) async {
    if (value == _showShotFacts) return;
    _showShotFacts = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(showShotFactsPrefKey, value);
  }

  // Gear sheet in Statistics: "Beans ground" unfolded or not, kept across
  // app starts.
  bool get gearBeansOpen => _gearBeansOpen;

  Future<void> setGearBeansOpen(bool open) async {
    if (open == _gearBeansOpen) return;
    _gearBeansOpen = open;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(gearBeansOpenPrefKey, open);
  }

  // The period last chosen in Settings → Statistics, as a StatsPeriod
  // name ("month", "year", …); kept across app starts.
  String get statisticsPeriod => _statisticsPeriod;

  Future<void> setStatisticsPeriod(String name) async {
    if (name == _statisticsPeriod) return;
    _statisticsPeriod = name;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(statisticsPeriodPrefKey, name);
  }

  // Beside the bean name in the shot detail header: how long after roasting
  // the shot was made ("12 d off roast"), freezer days left out (History
  // settings).
  bool get showDaysOffRoast => _showDaysOffRoast;

  Future<void> setShowDaysOffRoast(bool value) async {
    if (value == _showDaysOffRoast) return;
    _showDaysOffRoast = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(showDaysOffRoastPrefKey, value);
  }

  // Next to the grind in the history list and the comparison: how far the
  // dial stood from the zero point of its day ("3.2 (+2.7)") — so shots
  // from before and after re-zeroing compare fairly (History settings).
  bool get showGrindFromZero => _showGrindFromZero;

  Future<void> setShowGrindFromZero(bool value) async {
    if (value == _showGrindFromZero) return;
    _showGrindFromZero = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(showGrindFromZeroPrefKey, value);
  }

  // AI analysis expanded or collapsed, applies to all shots and is persisted
  // (like the stage details).
  bool get expandAiAnalysis => _expandAiAnalysis;

  Future<void> setExpandAiAnalysis(bool value) async {
    if (value == _expandAiAnalysis) return;
    _expandAiAnalysis = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(expandAiAnalysisPrefKey, value);
  }

  // Target curve in the profile views expanded or collapsed: applies to all
  // profiles and is persisted.
  bool get expandProfileCurve => _expandProfileCurve;

  Future<void> setExpandProfileCurve(bool value) async {
    if (value == _expandProfileCurve) return;
    _expandProfileCurve = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(expandProfileCurvePrefKey, value);
  }

  bool isHomeModeEnabled(HomeMode mode) => _enabledHomeModes.contains(mode);

  // Order of the pills, set by the user via drag. Also contains hidden
  // modes so their position is kept when they are shown again.
  List<HomeMode> get homeModeOrder => List.unmodifiable(_homeModeOrder);

  // Visible modes in the order chosen by the user.
  List<HomeMode> get enabledHomeModes => [
    for (final mode in _homeModeOrder)
      if (_enabledHomeModes.contains(mode)) mode,
  ];

  // A pill was moved in the bar. The bar only shows the visible modes — the
  // hidden ones keep their place in between, so they do not jump to the
  // start when shown again.
  Future<void> reorderEnabledHomeModes(int from, int to) async {
    final visible = enabledHomeModes;
    if (from < 0 || from >= visible.length) return;
    final moved = [...visible];
    moved.insert(to.clamp(0, moved.length - 1), moved.removeAt(from));

    var next = 0;
    final merged = [
      for (final mode in _homeModeOrder)
        if (_enabledHomeModes.contains(mode)) moved[next++] else mode,
    ];
    await setHomeModeOrder(merged);
  }

  Future<void> setHomeModeOrder(List<HomeMode> order) async {
    final normalized = normalizeHomeModeOrder(order);
    if (normalized.toString() == _homeModeOrder.toString()) return;
    _homeModeOrder = normalized;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(homeModeOrderPrefKey, [
      for (final mode in normalized) mode.name,
    ]);
  }

  // Active view: the selected one as long as it is visible; otherwise the
  // first visible mode. If all are off, it stays on the Meticulous home.
  HomeMode get activeHomeMode {
    if (_enabledHomeModes.contains(_homeMode)) return _homeMode;
    return enabledHomeModes.firstOrNull ?? HomeMode.meticulous;
  }

  Future<void> setHomeMode(HomeMode mode) async {
    if (mode == _homeMode) return;
    _homeMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(homeModePrefKey, mode.name);
  }

  Future<void> setHomeModeEnabled(HomeMode mode, bool value) async {
    if (value == _enabledHomeModes.contains(mode)) return;
    if (value) {
      _enabledHomeModes.add(mode);
    } else {
      _enabledHomeModes.remove(mode);
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(homeModeEnabledPrefKey(mode), value);
  }

  // All configurable form fields in the chosen order.
  List<BeanFormField> get beanFormFields => List.unmodifiable(_beanFormOrder);

  bool isBeanFormFieldVisible(BeanFormField field) =>
      !_hiddenBeanFormFields.contains(field);

  List<BeanFormField> get visibleBeanFormFields => [
    for (final field in _beanFormOrder)
      if (!_hiddenBeanFormFields.contains(field)) field,
  ];

  Future<void> setBeanFormFieldVisible(
    BeanFormField field,
    bool visible,
  ) async {
    if (visible == isBeanFormFieldVisible(field)) return;
    if (visible) {
      _hiddenBeanFormFields.remove(field);
    } else {
      _hiddenBeanFormFields.add(field);
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(beanFormHiddenPrefKey, [
      for (final f in _hiddenBeanFormFields) f.name,
    ]);
  }

  // [newIndex] as in ReorderableListView.onReorderItem (already adjusted
  // for the removal of the moved entry).
  Future<void> reorderBeanFormFields(int oldIndex, int newIndex) async {
    if (newIndex == oldIndex) return;
    _beanFormOrder.insert(newIndex, _beanFormOrder.removeAt(oldIndex));
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(beanFormOrderPrefKey, [
      for (final f in _beanFormOrder) f.name,
    ]);
  }

  // Photo in the circle on the shot: profile (default, as it always was) or
  // bean.
  HistoryAvatar get historyAvatar => _historyAvatar;

  Future<void> setHistoryAvatar(HistoryAvatar value) async {
    if (value == _historyAvatar) return;
    _historyAvatar = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(historyAvatarPrefKey, value.name);
  }

  // Currency of bean prices (Settings → Beans). Prices are bare numbers:
  // switching it changes the unit shown, not the stored values.
  Currency get beanCurrency => currencyFor(_beanCurrency);

  Future<void> setBeanCurrency(Currency value) async {
    if (value.code == _beanCurrency) return;
    _beanCurrency = value.code;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(beanCurrencyPrefKey, value.code);
  }

  // The Beans tab stays on the view last chosen, also after a restart.
  BeanStatus get beanStatus => _beanStatus;

  Future<void> setBeanStatus(BeanStatus value) async {
    if (value == _beanStatus) return;
    _beanStatus = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(beanStatusPrefKey, value.name);
  }

  // Appearance (Settings → Appearance). Both are loaded at app start before
  // the first frame (main.dart), so nothing flickers.
  AppThemeMode get themeMode => _themeMode;

  Future<void> setThemeMode(AppThemeMode value) async {
    if (value == _themeMode) return;
    _themeMode = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(themeModePrefKey, value.name);
  }

  AppAccent get accent => _accent;

  Future<void> setAccent(AppAccent value) async {
    if (value == _accent) return;
    _accent = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(accentPrefKey, value.name);
  }
}
