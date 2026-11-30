import 'package:beand/screens/live/espresso/espresso_home.dart';
import 'package:beand/sensors/pressure_sensor.dart';
import 'package:beand/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// User 2026-11-23: the Pressensor's own logo in the command row — in its
// colours while connected, grey like the other icons otherwise.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the Pressensor brings its logo, and it is a bundled asset', () async {
    final asset = const PressensorDriver().logoAsset;
    expect(asset, 'assets/pressensor/logo.png');
    final data = await rootBundle.load(asset!);
    expect(data.lengthInBytes, greaterThan(1000));
  });

  // User 2026-11-30: Bookoo sent the "BK" mark and agreed to its use.
  test('the Bookoo monitor brings the BK mark, a bundled asset', () async {
    final asset = const BookooMonitorDriver().logoAsset;
    expect(asset, 'assets/bookoo/logo.png');
    final data = await rootBundle.load(asset!);
    expect(data.lengthInBytes, greaterThan(1000));
  });

  Future<void> pump(WidgetTester tester, {required bool colored}) =>
      tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: IconTheme(
            data: const IconThemeData(color: Colors.grey),
            child: SensorLogo(
              asset: 'assets/pressensor/logo.png',
              colored: colored,
            ),
          ),
        ),
      );

  testWidgets('connected: own colours; otherwise one grey', (tester) async {
    await pump(tester, colored: true);
    expect(find.byKey(const ValueKey('sensor-logo-colored')), findsOneWidget);
    expect(find.byType(ColorFiltered), findsNothing);

    await pump(tester, colored: false);
    expect(find.byKey(const ValueKey('sensor-logo-plain')), findsOneWidget);
    final filter = tester.widget<ColorFiltered>(find.byType(ColorFiltered));
    expect(
      filter.colorFilter,
      const ColorFilter.mode(Colors.grey, BlendMode.srcIn),
    );
  });

  testWidgets('Bookoo: green mark on Light, white on Dark and Black', (
    tester,
  ) async {
    for (final (variant, expected) in [
      (AppThemeVariant.light, 'assets/bookoo/logo.png'),
      (AppThemeVariant.dark, 'assets/bookoo/logo_white.png'),
      (AppThemeVariant.black, 'assets/bookoo/logo_white.png'),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(variant: variant),
          home: const SensorLogo(
            asset: 'assets/bookoo/logo.png',
            darkAsset: 'assets/bookoo/logo_white.png',
            colored: true,
          ),
        ),
      );
      // MaterialApp fades between themes.
      await tester.pumpAndSettle();
      final image = tester.widget<Image>(find.byType(Image)).image;
      expect((image as AssetImage).assetName, expected, reason: '$variant');
    }
  });
}
