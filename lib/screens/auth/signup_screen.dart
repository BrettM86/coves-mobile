// ignore_for_file: avoid_unused_constructor_parameters
import 'package:flutter/material.dart';

import '../../services/signup_api_service.dart';
import '../../widgets/turnstile_challenge.dart';

/// How the sign-up screen was left.
enum SignupResult { signedIn, logIn }

/// The native three-card sign-up flow.
class SignupScreen extends StatefulWidget {
  const SignupScreen({
    super.key,
    this.turnstile = const WebViewTurnstileChallenge(),
    this.api,
  });

  final TurnstileChallenge turnstile;
  final SignupApiService? api;

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
