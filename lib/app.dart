import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config/app_config.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/presentation/session_check.dart';

class CnhTmsApp extends ConsumerWidget {
  const CnhTmsApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);

    return MaterialApp.router(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      routerConfig: router,
      builder: (context, child) {
        // Shop-floor tablets are sometimes set to a large system font; clamp it
        // so the data grids stay readable instead of overflowing.
        final scale = MediaQuery.textScalerOf(context).clamp(
          minScaleFactor: 0.85,
          maxScaleFactor: 1.25,
        );
        final page = MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: scale),
          child: SessionCheck(child: child ?? const SizedBox.shrink()),
        );
        // Nobody should take a test for the real thing, or the other way round.
        // At the bottom: the top right corner has the alerts and the profile.
        return AppConfig.isProduction()
            ? page
            : Banner(message: 'TEST', location: BannerLocation.bottomEnd, child: page);
      },
    );
  }
}
