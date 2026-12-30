import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../data/auth_controller.dart';

/// Stands in for the app while a saved session without a cached profile is
/// checked with the server, and says so when the server cannot be reached.
/// With a cached profile the app opens at once and this never shows.
class SessionCheck extends ConsumerWidget {
  const SessionCheck({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (resolved, unreachable) = ref.watch(
      authControllerProvider.select((s) => (s.isResolved, s.unreachable)),
    );
    if (resolved) return child;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: unreachable ? const _Unreachable() : const CircularProgressIndicator(),
        ),
      ),
    );
  }
}

class _Unreachable extends ConsumerWidget {
  const _Unreachable();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.read(authControllerProvider.notifier);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(Insets.xl),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.wifi_off_rounded, size: 40, color: AppColors.muted),
            const SizedBox(height: Insets.md),
            Text(
              'Cannot reach the server',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            const Text(
              'You are still signed in. The app opens by itself once the server answers.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: AppColors.muted, height: 1.55),
            ),
            const SizedBox(height: Insets.lg),
            FilledButton.icon(
              onPressed: session.retryCheck,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('Try again'),
            ),
            const SizedBox(height: 6),
            TextButton(
              onPressed: session.forgetSession,
              child: const Text('Sign in as someone else'),
            ),
          ],
        ),
      ),
    );
  }
}
