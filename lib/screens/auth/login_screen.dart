import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../../constants/app_typography.dart';
import '../../providers/auth_provider.dart';
import '../../providers/sign_in_progress_tracker.dart';
import '../../services/coves_auth_service.dart';
import '../../theme/coves_palette.dart';
import '../../utils/app_route_observer.dart';
import '../../widgets/primary_button.dart';
import 'signup_screen.dart';

/// Login screen with Coves design language.
///
/// Features the warm beach-inspired aesthetic with custom typography
/// and refined input styling.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> with RouteAware {
  final _handleController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  final _focusNode = FocusNode();
  _AuthFlow? _activeFlow;
  bool _isFocused = false;

  /// Whether the sign-up screen was opened from here and has not closed.
  bool _signupOpen = false;

  /// Whether leaving after a sign-up's sign-in is already scheduled.
  bool _leavingAfterSignup = false;

  /// Whether a sign-in flow is running.
  bool get _isLoading => _activeFlow != null;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChange);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) {
      appRouteObserver
        ..unsubscribe(this)
        ..subscribe(this, route);
    }
  }

  void _onFocusChange() {
    setState(() => _isFocused = _focusNode.hasFocus);
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    _handleController.dispose();
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    super.dispose();
  }

  void _showHandleHelpDialog() {
    showDialog(
      context: context,
      builder: (context) {
        final palette = context.palette;
        return AlertDialog(
          backgroundColor: palette.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: palette.border),
          ),
          title: Text(
            'What is a handle?',
            style: TextStyle(
              color: palette.textPrimary,
              fontWeight: FontWeight.w700,
              fontSize: 20,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Your handle is your unique identifier on the AT '
                'Protocol network.',
                style: TextStyle(
                  color: palette.textSecondary,
                  fontSize: 15,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: palette.link.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: palette.link.withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.alternate_email, color: palette.link, size: 20),
                    const SizedBox(width: 10),
                    Text(
                      'alice.bsky.social',
                      style: TextStyle(
                        color: palette.link,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'If you don\'t have one yet, tap Create account to make '
                'one on Coves.',
                style: TextStyle(
                  color: palette.textMuted,
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              style: TextButton.styleFrom(
                foregroundColor: palette.accent,
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
              ),
              child: const Text(
                'Got it',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
            ),
          ],
        );
      },
    );
  }

  /// Returns a signed-in user to the route this screen was pushed over, or
  /// sends them to /feed when there is nothing to return to. The landing
  /// screen is not a place to return to, so a login pushed over / also goes
  /// to /feed.
  ///
  /// The router's redirect sends a signed-in user on / or /login to /feed,
  /// but go_router runs it against the base location only, never a route
  /// pushed over it. A /login reached with go (a cold start) is the base
  /// location, so the redirect replaces it when auth changes. A /login pushed
  /// over / is dropped when the redirect replaces / with /feed. A /login
  /// pushed over any other route is never redirected; only this method
  /// leaves it.
  ///
  /// Does nothing when this route is not current. After the redirect has
  /// replaced it, that is expected. A route that is still active is covered,
  /// for example by the handle help dialog, and the signed-in user stays on
  /// /login; a debug breadcrumb records that case.
  void _leaveAfterSignIn() {
    if (!(ModalRoute.isCurrentOf(context) ?? false)) {
      if (kDebugMode && (ModalRoute.of(context)?.isActive ?? false)) {
        debugPrint(
          'LoginScreen: signed in while another route covers the login '
          'route; not leaving /login',
        );
      }
      return;
    }
    final baseLocation = GoRouter.of(context)
        .routerDelegate
        .currentConfiguration
        .uri
        .path;
    if (Navigator.of(context).canPop() && baseLocation != '/') {
      context.pop();
    } else {
      context.go('/feed');
    }
  }

  Future<void> _handleSignIn() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    final handle = _handleController.text.trim();
    await _runAuthFlow(
      _AuthFlow.signIn,
      (authProvider) => authProvider.signIn(handle),
    );
  }

  /// Opens the native sign-up screen. A sign-up that ends signed in leaves
  /// /login as a sign-in from here does; Log in there returns here.
  Future<void> _handleCreateAccount() async {
    if (_signupOpen) {
      return;
    }
    _signupOpen = true;
    final result = await context.push<SignupResult>('/signup');
    // The sign-in refreshes the router, which rebuilds pushed routes with
    // new completers and leaves this future waiting forever; didPopNext
    // covers that case.
    _signupOpen = false;
    if (result == SignupResult.signedIn) {
      _leaveAfterSignup();
    }
  }

  @override
  void didPopNext() {
    if (!_signupOpen) {
      return;
    }
    _signupOpen = false;
    if (Provider.of<AuthProvider>(context, listen: false).isAuthenticated) {
      _leaveAfterSignup();
    }
  }

  /// Leaves /login once the sign-up screen above it has closed signed in.
  void _leaveAfterSignup() {
    if (_leavingAfterSignup || !mounted) {
      return;
    }
    _leavingAfterSignup = true;
    // Wait for the Navigator to settle after the sign-up route's pop and
    // the router's rebuild for the new auth state.
    WidgetsBinding.instance.endOfFrame.then((_) {
      if (mounted) {
        _leaveAfterSignIn();
      }
    });
  }

  /// Runs [start] for [flow] with both buttons disabled, reports how it
  /// ended, and leaves /login once it has signed the user in.
  Future<void> _runAuthFlow(
    _AuthFlow flow,
    Future<void> Function(AuthProvider authProvider) start,
  ) async {
    // Two taps in one frame both see the buttons enabled; only the first runs.
    if (_activeFlow != null) {
      return;
    }
    setState(() => _activeFlow = flow);

    var signedIn = false;
    try {
      final authProvider = Provider.of<AuthProvider>(context, listen: false);
      await context.read<SignInProgressTracker>().track(start(authProvider));
      signedIn = true;
    } on SignInCancelledException {
      // The user backed out of the OAuth flow (closed the tab, hit Cancel
      // on the PDS sign-in page, or denied consent). Not an error: no
      // Sentry capture, just a quiet confirmation they're back in the app.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              flow.cancelledMessage,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
      }
      // ignore: avoid_catching_errors
    } on ArgumentError catch (e) {
      // Handle validation failed (e.g. validateAndNormalizeHandle rejecting
      // 'alice-.bsky.social', which passes the form validator). ArgumentError
      // is an Error, not an Exception, so without this branch it would escape
      // the catch chain below and crash. It's a user-input problem, not an
      // app fault — show the validation message, skip Sentry.
      if (mounted) {
        final palette = context.palette;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e.message is String
                  ? e.message as String
                  : 'Invalid handle. Please check it and try again.',
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: palette.onPrimary,
              ),
            ),
            backgroundColor: palette.error,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
      }
    } on Exception catch (e, stackTrace) {
      // Log all sign-in errors to Sentry with categorization
      final errorString = e.toString().toLowerCase();
      String userMessage;
      String errorCategory;

      if (e is SignInExchangeException) {
        userMessage = switch (e) {
          SignInStateMismatchException() =>
            SignInStateMismatchException.userMessage,
          SignInCodeRejectedException() =>
            SignInCodeRejectedException.userMessage,
          SignInRedemptionFailedException() =>
            SignInRedemptionFailedException.userMessage,
        };
        errorCategory = 'sign_in_exchange';
      } else if (errorString.contains('timeout') ||
          errorString.contains('socketexception') ||
          errorString.contains('connection')) {
        userMessage =
            'Network error. Please check your connection and try again.';
        errorCategory = 'network';
      } else if (errorString.contains('404') ||
          errorString.contains('not found')) {
        userMessage = 'Handle not found. Please verify your handle is correct.';
        errorCategory = 'not_found';
      } else if (errorString.contains('401') ||
          errorString.contains('403') ||
          errorString.contains('unauthorized')) {
        userMessage = 'Authorization failed. Please try again.';
        errorCategory = 'auth_failure';
      } else {
        userMessage = flow.failedMessage;
        errorCategory = 'unexpected';
      }

      unawaited(
        Sentry.captureException(
          e,
          stackTrace: stackTrace,
          withScope: (scope) {
            scope
              ..setTag('error_category', errorCategory)
              ..setTag('screen', 'login')
              ..setTag('action', flow.sentryAction)
              ..setContexts('sign_in', {
                'handle_provided': _handleController.text.isNotEmpty,
              });
          },
        ),
      );

      if (mounted) {
        final palette = context.palette;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              userMessage,
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: palette.onPrimary,
              ),
            ),
            backgroundColor: palette.error,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _activeFlow = null);
      }
    }

    // Outside the try so a navigation failure is not reported as a failed
    // sign-in. The router refreshes on the auth change. Wait for the
    // Navigator to rebuild from that configuration: popping a page built
    // from the previous one leaves the login route in the router's
    // configuration, which puts it straight back.
    if (!signedIn) {
      return;
    }
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) {
      _leaveAfterSignIn();
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final palette = context.palette;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && context.canPop()) {
          context.pop();
        }
      },
      child: Scaffold(
        backgroundColor: palette.canvas,
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            // Ocean gradient background
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                height: screenHeight * 0.35,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      palette.link.withValues(alpha: 0.06),
                      palette.link.withValues(alpha: 0.12),
                    ],
                  ),
                ),
              ),
            ),

            // Main content
            SafeArea(
              child: Column(
                children: [
                  // App bar
                  _buildAppBar(context),

                  // Scrollable content
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      // Tap-to-dismiss the keyboard is a pointer convenience;
                      // a screen reader must not see a full-screen button.
                      excludeFromSemantics: true,
                      onTap: () => FocusScope.of(context).unfocus(),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Form(
                          key: _formKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const SizedBox(height: 32),

                              // Title with Shrikhand display font
                              _buildTitle(),

                              const SizedBox(height: 32),

                              // Handle input field
                              _buildHandleInput(),

                              const SizedBox(height: 28),

                              // Sign in button
                              Center(
                                child: PrimaryButton(
                                  title: _isLoading
                                      ? 'Signing in...'
                                      : 'Sign in',
                                  onPressed: _isLoading ? () {} : _handleSignIn,
                                  disabled: _isLoading,
                                ),
                              ),

                              const SizedBox(height: 14),

                              // Create account button
                              Center(
                                child: PrimaryButton(
                                  title: 'Create account',
                                  variant: ButtonVariant.outline,
                                  onPressed: _isLoading
                                      ? () {}
                                      : () => unawaited(_handleCreateAccount()),
                                  disabled: _isLoading,
                                ),
                              ),

                              const SizedBox(height: 24),

                              // Info text
                              _buildInfoText(),

                              // 4px of the help link's 48px tap area
                              // replaces spacing, so the text stays put.
                              const SizedBox(height: 36),

                              // Help link
                              _buildHelpLink(),

                              const SizedBox(height: 32),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAppBar(BuildContext context) {
    final canGoBack = context.canPop();
    final palette = context.palette;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Row(
        children: [
          if (canGoBack)
            IconButton(
              icon: Icon(
                Icons.arrow_back_rounded,
                color: palette.textSecondary,
              ),
              tooltip: 'Back',
              onPressed: () => context.pop(),
              style: IconButton.styleFrom(
                backgroundColor: palette.surface,
                padding: const EdgeInsets.all(12),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTitle() {
    final palette = context.palette;
    return Column(
      children: [
        // Decorative line
        Container(
          width: 40,
          height: 3,
          decoration: BoxDecoration(
            color: palette.accent,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(height: 20),

        Text(
          'Welcome back',
          style: AppTypography.display.copyWith(
            fontSize: 28,
            color: palette.textPrimary,
            height: 1.2,
          ),
          textAlign: TextAlign.center,
        ),

        const SizedBox(height: 12),

        // Provider logos
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              'Sign in with your atproto identity',
              style: TextStyle(
                fontSize: 15,
                color: palette.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),

        const SizedBox(height: 12),

        SvgPicture.asset(
          'assets/icons/atproto/providers_stack.svg',
          height: 24,
          errorBuilder: (context, error, stackTrace) {
            Sentry.captureException(
              error,
              stackTrace: stackTrace,
              withScope: (scope) {
                scope
                  ..setTag('asset', 'providers_stack.svg')
                  ..setTag('screen', 'login');
              },
            );
            return Text(
              'Bluesky \u2022 ATProto',
              style: TextStyle(
                fontSize: 12,
                color: context.palette.textMuted,
                fontWeight: FontWeight.w500,
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildHandleInput() {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Label
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            'YOUR HANDLE',
            style: TextStyle(
              fontSize: 11,
              color: palette.textMeta,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
            ),
          ),
        ),

        // Input field with custom styling
        AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            boxShadow: _isFocused
                ? [
                    BoxShadow(
                      color: palette.accent.withValues(alpha: 0.2),
                      blurRadius: 12,
                    ),
                  ]
                : null,
          ),
          child: TextFormField(
            controller: _handleController,
            focusNode: _focusNode,
            enabled: !_isLoading,
            style: TextStyle(
              color: palette.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
            decoration: InputDecoration(
              hintText: 'alice.bsky.social',
              hintStyle: TextStyle(color: palette.textMuted, fontSize: 16),
              filled: true,
              fillColor: palette.recessed,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 18,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: palette.border, width: 2),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: palette.border, width: 2),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: palette.accent, width: 2),
              ),
              errorBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: palette.error, width: 2),
              ),
              focusedErrorBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: palette.error, width: 2),
              ),
              errorStyle: TextStyle(color: palette.error, fontSize: 12),
              prefixIcon: Padding(
                padding: const EdgeInsets.only(left: 20, right: 4),
                child: Text(
                  '@',
                  style: TextStyle(
                    color: _isFocused ? palette.accent : palette.textMeta,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              prefixIconConstraints: const BoxConstraints(),
            ),
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _handleSignIn(),
            validator: (value) {
              if (value == null || value.trim().isEmpty) {
                return 'Please enter your handle';
              }
              if (!value.contains('.')) {
                return 'Handle must contain a domain (e.g., user.bsky.social)';
              }
              return null;
            },
          ),
        ),
      ],
    );
  }

  Widget _buildInfoText() {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.link.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.link.withValues(alpha: 0.2)),
      ),
      child: Row(
        children: [
          Icon(Icons.security_rounded, color: palette.link, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'You\'ll be redirected to authorize securely with your '
              'atproto provider.',
              style: TextStyle(
                fontSize: 13,
                color: palette.textSecondary,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHelpLink() {
    final palette = context.palette;
    return Center(
      child: Semantics(
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _showHandleHelpDialog,
          child: Container(
            // 14px vertical padding makes the tap area 48px tall.
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.help_outline_rounded,
                  color: palette.accent,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Text(
                  'What is a handle?',
                  style: TextStyle(
                    color: palette.accent,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The flows that open the in-app browser from the login screen, with what
/// the screen tells the user when each one ends without signing in.
enum _AuthFlow {
  signIn(
    sentryAction: 'sign_in',
    cancelledMessage: 'Sign in cancelled.',
    failedMessage: 'Sign in failed. Please try again later.',
  );

  const _AuthFlow({
    required this.sentryAction,
    required this.cancelledMessage,
    required this.failedMessage,
  });

  final String sentryAction;
  final String cancelledMessage;
  final String failedMessage;
}
