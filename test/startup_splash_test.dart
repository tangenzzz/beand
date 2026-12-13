import 'package:beand/screens/startup_splash.dart';
import 'package:beand/services/app_settings.dart';
import 'package:beand/theme/app_theme.dart';
import 'package:beand/theme/bean_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the splash shows the wordmark with its bean pulsing in the '
      'accent', (tester) async {
    final settings = AppSettings(accent: AppAccent.values.last);
    await tester.pumpWidget(StartupSplash(settings: settings));
    final bean = tester.widget<BeanIcon>(find.byType(BeanIcon));
    final colors = tester.element(find.byType(BeanIcon)).colors;
    expect(bean.color, colors.accent);
    expect(find.byType(Image), findsOneWidget);

    double opacity() => tester
        .widget<Opacity>(
          find.descendant(
            of: find.byKey(const ValueKey('splash-bean')),
            matching: find.byType(Opacity),
          ),
        )
        .opacity;
    final start = opacity();
    await tester.pump(const Duration(milliseconds: 550));
    expect(opacity(), greaterThan(start), reason: 'it pulses');

    await tester.pumpWidget(const SizedBox());
  });
}
