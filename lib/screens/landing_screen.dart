import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../constants/app_typography.dart';
import '../theme/coves_palette.dart';
import '../widgets/bluesky_sign_in_button.dart';
import '../widgets/primary_button.dart';
import 'auth/signup_screen.dart';

/// Landing screen with Coves beach-inspired dark theme design.
class LandingScreen extends StatelessWidget {
  const LandingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final palette = context.palette;

    return Scaffold(
      backgroundColor: palette.canvas,
      body: Stack(
        children: [
          // Ocean gradient background
          _buildOceanGradient(screenHeight, palette),

          // Main content
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox(height: 60),

                    // Brand lockup: Mascot + Logo
                    _buildBrandLockup(palette),

                    const SizedBox(height: 56),

                    // Buttons
                    _buildButtons(context),

                    const SizedBox(height: 48),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOceanGradient(double screenHeight, CovesPalette palette) {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Container(
        height: screenHeight * 0.45,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.transparent,
              palette.link.withValues(alpha: 0.08),
              palette.link.withValues(alpha: 0.15),
            ],
            stops: const [0.0, 0.5, 1.0],
          ),
        ),
      ),
    );
  }

  Widget _buildBrandLockup(CovesPalette palette) {
    return Column(
      children: [
        // Mascot
        SvgPicture.asset(
          'assets/logo/lil_dude.svg',
          width: 110,
          height: 110,
          errorBuilder: (context, error, stackTrace) {
            unawaited(
              Sentry.captureException(
                error,
                stackTrace: stackTrace,
                withScope: (scope) {
                  scope
                    ..setTag('asset', 'lil_dude.svg')
                    ..setTag('screen', 'landing');
                },
              ),
            );
            return Container(
              width: 110,
              height: 110,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: palette.link.withValues(alpha: 0.15),
              ),
              child: Icon(
                Icons.water_drop_rounded,
                size: 48,
                color: palette.link,
              ),
            );
          },
        ),

        const SizedBox(height: 16),

        // Logo text
        SvgPicture.asset(
          'assets/logo/coves_logo_text.svg',
          height: 65,
          errorBuilder: (context, error, stackTrace) {
            unawaited(
              Sentry.captureException(
                error,
                stackTrace: stackTrace,
                withScope: (scope) {
                  scope
                    ..setTag('asset', 'coves_logo_text.svg')
                    ..setTag('screen', 'landing');
                },
              ),
            );
            return Text(
              'Coves',
              style: AppTypography.display.copyWith(
                fontSize: 48,
                color: palette.textPrimary,
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildButtons(BuildContext context) {
    final palette = context.palette;

    return Column(
      children: [
        // Bring your handle text with provider logos
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              'Bring your atproto handle',
              style: TextStyle(
                fontSize: 15,
                color: palette.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(width: 8),
            SvgPicture.asset(
              'assets/icons/atproto/providers_landing.svg',
              height: 18,
              errorBuilder: (context, error, stackTrace) {
                unawaited(
                  Sentry.captureException(
                    error,
                    stackTrace: stackTrace,
                    withScope: (scope) {
                      scope
                        ..setTag('asset', 'providers_landing.svg')
                        ..setTag('screen', 'landing');
                    },
                  ),
                );
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.cloud_outlined,
                      size: 16,
                      color: palette.textSecondary,
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.cloud_outlined,
                      size: 16,
                      color: palette.textSecondary,
                    ),
                  ],
                );
              },
            ),
          ],
        ),

        const SizedBox(height: 20),

        // Sign in button
        PrimaryButton(
          title: 'Sign in',
          onPressed: () => context.push('/login'),
        ),

        const SizedBox(height: 14),

        // Sign in with Bluesky button
        BlueskySignInButton(onPressed: () => context.push('/login')),

        const SizedBox(height: 14),

        // Create account button
        PrimaryButton(
          title: 'Create account',
          variant: ButtonVariant.outline,
          onPressed: () => _openSignup(context),
        ),

        const SizedBox(height: 20),

        // Explore link. The 4px transparent padding around the 40px pill
        // makes the tap area 48px tall; the spacing above shrinks to match.
        Semantics(
          button: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => context.go('/feed'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  vertical: 10,
                  horizontal: 20,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  color: palette.link.withValues(alpha: 0.1),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.explore_outlined,
                      size: 18,
                      color: palette.link,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Explore communities',
                      style: TextStyle(
                        fontSize: 14,
                        color: palette.link,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Opens the native sign-up screen. A finished sign-up lands on /feed; the
/// screen's Log in link replaces it with the login screen itself (see
/// [SignupScreen.logInReplacesScreen]).
///
/// A sign-in changes auth state, and the router's redirect then replaces /
/// with /feed itself, which drops this push (and orphans its result), so
/// the signedIn branch only covers a router that did not redirect.
Future<void> _openSignup(BuildContext context) async {
  final result = await context.push<SignupResult>('/signup?from=landing');
  if (context.mounted && result == SignupResult.signedIn) {
    context.go('/feed');
  }
}
