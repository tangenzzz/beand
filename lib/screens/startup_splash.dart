import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/app_settings.dart';
import '../theme/app_theme.dart';
import '../theme/bean_icon.dart';

/// Shown while the app loads (database, machines, sync): the wordmark with
/// its bean pulsing in the accent color (user 2026-12-13). Only appearance
/// and accent are loaded at this point; main() replaces this with the app
/// once everything else is ready.
class StartupSplash extends StatelessWidget {
  const StartupSplash({super.key, required this.settings});

  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<AppSettings>.value(
      value: settings,
      child: Builder(
        builder: (context) {
          final variant = settings.themeMode.resolve(
            MediaQuery.platformBrightnessOf(context),
          );
          return MaterialApp(
            title: "bean'd",
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(variant: variant, accent: settings.accent),
            home: const _SplashPage(),
          );
        },
      ),
    );
  }
}

class _SplashPage extends StatelessWidget {
  const _SplashPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.colors.bg,
      body: const Center(child: PulsingWordmark(height: 44)),
    );
  }
}

/// The wordmark with its own bean taken out and drawn again on top, so it
/// can take the accent color and pulse. The letters take the text color
/// of the theme (the image's are cream, made for the dark background).
class PulsingWordmark extends StatefulWidget {
  const PulsingWordmark({super.key, required this.height});

  final double height;

  @override
  State<PulsingWordmark> createState() => _PulsingWordmarkState();
}

class _PulsingWordmarkState extends State<PulsingWordmark>
    with SingleTickerProviderStateMixin {
  // Size of assets/branding/wordmark.png and where its bean sits in it.
  static const _imageW = 600.0;
  static const _imageH = 187.0;
  static const _beanCenter = Offset(454.5, 45.5);
  static const _beanSize = 100.0;

  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  late final _curve = CurvedAnimation(parent: _pulse, curve: Curves.easeInOut);

  @override
  void dispose() {
    _curve.dispose();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final h = widget.height;
    final k = h / _imageH;
    final text = colors.textPrimary;
    final bean = _beanSize * k;
    return SizedBox(
      width: _imageW * k,
      height: h,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: ColorFiltered(
              // Letters in the text color; the bean (green over red, where
              // the cream letters are nearly even) becomes transparent.
              colorFilter: ColorFilter.matrix([
                0, 0, 0, 0, (text.r * 255).roundToDouble(), //
                0, 0, 0, 0, (text.g * 255).roundToDouble(), //
                0, 0, 0, 0, (text.b * 255).roundToDouble(), //
                1.6, -1.6, 0, 1, 0, //
              ]),
              child: Image.asset(
                'assets/branding/wordmark.png',
                fit: BoxFit.fill,
              ),
            ),
          ),
          Positioned(
            key: const ValueKey('splash-bean'),
            left: _beanCenter.dx * k - bean / 2,
            top: _beanCenter.dy * k - bean / 2,
            width: bean,
            height: bean,
            child: AnimatedBuilder(
              animation: _curve,
              builder: (context, child) => Opacity(
                opacity: 0.35 + 0.65 * _curve.value,
                child: Transform.scale(
                  scale: 0.9 + 0.12 * _curve.value,
                  child: child,
                ),
              ),
              child: BeanIcon(size: bean, color: colors.accent),
            ),
          ),
        ],
      ),
    );
  }
}
