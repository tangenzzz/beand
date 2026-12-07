import 'package:beand/screens/settings/notification_settings_screen.dart';
import 'package:beand/services/notification_settings.dart';
import 'package:beand/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('the count next to "Filters low" sets when it comes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final settings = NotificationSettings(
      prefs: await SharedPreferences.getInstance(),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<NotificationSettings>.value(
        value: settings,
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const NotificationSettingsScreen(),
        ),
      ),
    );
    final field = find.descendant(
      of: find.byKey(const ValueKey('filters-low-at')),
      matching: find.byType(TextField),
    );
    expect(find.text('10'), findsOneWidget);
    await tester.enterText(field, '5');
    expect(settings.filtersLowAt, 5);
    expect((await NotificationSettings.load()).filtersLowAt, 5);
  });
}
