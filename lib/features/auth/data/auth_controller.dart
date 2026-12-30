import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';
import '../../../core/telemetry/telemetry.dart';
import '../../../models/enums.dart';
import '../../../models/user.dart';

enum AuthStatus { unknown, authenticated, unauthenticated }

@immutable
class AuthState {
  const AuthState({
    this.status = AuthStatus.unknown,
    this.unreachable = false,
    this.user,
    this.isBusy = false,
    this.error,
  });

  final AuthStatus status;

  /// While [status] is unknown: the server did not answer. The session is kept,
  /// and asked for again.
  final bool unreachable;
  final AuthUser? user;
  final bool isBusy;
  final String? error;

  bool get isAuthenticated => status == AuthStatus.authenticated && user != null;
  bool get isResolved => status != AuthStatus.unknown;

  AuthState copyWith({
    AuthStatus? status,
    AuthUser? user,
    bool? isBusy,
    String? error,
    bool clearError = false,
    bool clearUser = false,
  }) =>
      AuthState(
        status: status ?? this.status,
        user: clearUser ? null : (user ?? this.user),
        isBusy: isBusy ?? this.isBusy,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Owns the session for the whole app. The router watches this to decide
/// between the login screen and the shell, and every screen reads
/// `user.can(...)` from here to gate its actions.
class AuthController extends StateNotifier<AuthState> {
  AuthController(this._ref) : super(const AuthState()) {
    _listenForExpiry();
    restore();
  }

  final Ref _ref;

  Timer? _checkAgain;
  bool _checking = false;

  @override
  void dispose() {
    _checkAgain?.cancel();
    super.dispose();
  }

  void _listenForExpiry() {
    _ref.read(apiClientProvider).onSessionExpired.listen((_) {
      if (!mounted) return;
      // An expired session is a sign-out too (not awaited).
      if (state.isAuthenticated) Telemetry.signedOut();
      state = const AuthState(
        status: AuthStatus.unauthenticated,
        error: 'Your session expired. Please sign in again.',
      );
    });
  }

  /// Cold start: trust the cached profile for an instant first paint, then
  /// confirm it against the server.
  Future<void> restore() async {
    final repo = _ref.read(authRepositoryProvider);
    if (!repo.hasSession) {
      state = const AuthState(status: AuthStatus.unauthenticated);
      return;
    }

    final cached = repo.cachedUser;
    if (cached != null) {
      // Before the state change, so the screen it leads to is already theirs.
      _identify(cached);
      state = AuthState(status: AuthStatus.authenticated, user: cached);
    }

    await _checkSession();
  }

  /// Confirms the saved session with the server.
  ///
  /// Only a refusal ends it. No answer, or one that is not the API's (weak Wi-Fi,
  /// a deploy, a proxy), says nothing about the session: it is kept and asked for
  /// again every ten seconds.
  Future<void> _checkSession() async {
    if (_checking || !mounted || state.status == AuthStatus.unauthenticated) return;
    _checking = true;
    _checkAgain?.cancel();
    final repo = _ref.read(authRepositoryProvider);
    final userId = state.user?.id;
    // Signed out, refused (_listenForExpiry), or someone else signed in, while it
    // was asked.
    bool outdated() =>
        !mounted || state.status == AuthStatus.unauthenticated || state.user?.id != userId;

    try {
      final fresh = await repo.me();
      if (outdated()) return;
      _identify(fresh); // dropped if it is who the cache said
      state = AuthState(status: AuthStatus.authenticated, user: fresh);
    } catch (e) {
      if (outdated()) return;
      if (e is ApiException && e.endsSession) {
        if (state.isAuthenticated) Telemetry.signedOut(); // not awaited
        await repo.logout();
        state = const AuthState(status: AuthStatus.unauthenticated);
      } else {
        // With a cached profile the app is open, and stays so.
        if (!state.isAuthenticated) state = const AuthState(unreachable: true);
        _checkAgain = Timer(const Duration(seconds: 10), _checkSession);
      }
    } finally {
      _checking = false;
    }
  }

  /// "Try again", while the server cannot be reached.
  void retryCheck() {
    if (state.isResolved) return;
    state = const AuthState();
    _checkSession();
  }

  /// "Sign in as someone else", while the server cannot be reached.
  Future<void> forgetSession() async {
    _checkAgain?.cancel();
    state = const AuthState(status: AuthStatus.unauthenticated);
    await _ref.read(authRepositoryProvider).forgetSession();
  }

  Future<bool> login({
    required String username,
    required String password,
    bool remember = true,
  }) async {
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final session = await _ref
          .read(authRepositoryProvider)
          .login(username: username, password: password, remember: remember);
      // Before the state change, so the screen it leads to is already theirs.
      _identify(session.user);
      state = AuthState(status: AuthStatus.authenticated, user: session.user);
      return true;
    } on ApiException catch (e) {
      state = AuthState(status: AuthStatus.unauthenticated, error: e.message);
      return false;
    } catch (e) {
      state = AuthState(status: AuthStatus.unauthenticated, error: e.toString());
      return false;
    }
  }

  Future<void> logout() async {
    // Not awaited: sign-out never waits for analytics.
    Telemetry.signedOut();
    state = state.copyWith(isBusy: true);
    await _ref.read(authRepositoryProvider).logout();
    state = const AuthState(status: AuthStatus.unauthenticated);
  }

  /// Completes a forced password change. On success the profile is re-read, which
  /// clears `mustChangePassword` and lets the router release the user into the app.
  Future<bool> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      await _ref
          .read(authRepositoryProvider)
          .changePassword(currentPassword: currentPassword, newPassword: newPassword);
      final user = await _ref.read(authRepositoryProvider).me();
      state = AuthState(status: AuthStatus.authenticated, user: user);
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(isBusy: false, error: e.message);
      return false;
    } catch (e) {
      state = state.copyWith(isBusy: false, error: e.toString());
      return false;
    }
  }

  Future<void> refreshProfile() async {
    try {
      final user = await _ref.read(authRepositoryProvider).me();
      state = state.copyWith(user: user, status: AuthStatus.authenticated);
    } on ApiException {
      // Non-fatal: keep the current profile.
    }
  }

  void clearError() => state = state.copyWith(clearError: true);

  /// Usage analytics: who this is (id and role code only). Fire and forget.
  void _identify(AuthUser user) =>
      Telemetry.signedIn(userId: '${user.id}', role: user.role.code);
}

final authControllerProvider =
    StateNotifierProvider<AuthController, AuthState>(AuthController.new);

/// Convenience selectors used all over the UI.
final currentUserProvider = Provider<AuthUser?>((ref) => ref.watch(authControllerProvider).user);

final permissionsProvider = Provider<List<String>>(
  (ref) => ref.watch(authControllerProvider).user?.permissions ?? const [],
);

/// `ref.watch(canProvider(P.toolCreate))` — one place to ask "may this user?".
final canProvider = Provider.family<bool, String>(
  (ref, permission) => ref.watch(permissionsProvider).contains(permission),
);

final visibleModulesProvider = Provider<List<AppModule>>(
  (ref) => ref.watch(authControllerProvider).user?.visibleModules ?? const [],
);

/// True while the account is under a forced password change. Everything except
/// the change-password screen is closed to them, on the client and the server.
final mustChangePasswordProvider = Provider<bool>(
  (ref) => ref.watch(authControllerProvider).user?.mustChangePassword ?? false,
);
