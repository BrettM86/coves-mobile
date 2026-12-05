import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/environment_config.dart';
import '../../constants/app_colors.dart';
import '../../constants/web_client_paths.dart';
import '../../providers/auth_provider.dart';
import '../../providers/signup_controller.dart';
import '../../services/signup_api_service.dart';
import '../../widgets/turnstile_challenge.dart';

/// How the sign-up screen was left.
enum SignupResult { signedIn, logIn }

/// The native three-card sign-up flow: account, email, code.
///
/// Once the account exists the screen runs the app's sign-in for the new
/// handle. Signed in, it pops with [SignupResult.signedIn] (or goes to /feed
/// when there is nothing to pop to). The footer Log in and the
/// already-registered alert's Log in open the login screen: they pop with
/// [SignupResult.logIn], or replace this screen with /login when
/// [logInReplacesScreen] is set or there is nothing to pop to. The
/// setup-incomplete alert's Log in retries the sign-in for the created
/// account. While a request is in flight the screen cannot be left.
class SignupScreen extends StatefulWidget {
  const SignupScreen({
    super.key,
    this.turnstile = const WebViewTurnstileChallenge(),
    this.api,
    this.logInReplacesScreen = false,
  });

  final TurnstileChallenge turnstile;

  /// Whether Log in replaces this screen with /login instead of popping.
  /// Set when the screen below cannot act on [SignupResult.logIn]: a sign-in
  /// refreshes the router, which can orphan the pushing screen's future.
  final bool logInReplacesScreen;

  /// The sign-up client; null builds (and disposes) one of its own.
  final SignupApiService? api;

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

/// The copy for each [SignupErrorCode], word for word from the web client.
String _errorMessage(SignupErrorCode code) => switch (code) {
  SignupErrorCode.handleTaken =>
    'That handle is already taken. Choose another username.',
  SignupErrorCode.handleInvalid => 'That username can’t be used.',
  SignupErrorCode.weakPassword => 'Choose a stronger password.',
  SignupErrorCode.invalidEmail => 'That email address can’t be used.',
  SignupErrorCode.captcha => 'The verification check failed. Try again.',
  SignupErrorCode.invalidCode => 'That code is not correct.',
  SignupErrorCode.expiredCode =>
    'This code can no longer be used. Resend a new code or change your '
        'email.',
  SignupErrorCode.expiredTicket =>
    'Your sign-up timed out. Complete the check and continue again.',
  SignupErrorCode.rateLimited =>
    'Too many attempts. Wait a minute and try again.',
  SignupErrorCode.alreadyRegistered =>
    'An account already uses this email. Log in instead, or use Forgot '
        'password on the sign-in page.',
  SignupErrorCode.setupIncomplete =>
    'Your account was created, but signing in didn’t finish. Log in to '
        'continue.',
  SignupErrorCode.generic => 'Something went wrong. Try again.',
};

const _codeLength = 6;

class _SignupScreenState extends State<SignupScreen> {
  late final SignupApiService _api;
  late final bool _ownsApi;
  late final SignupController _controller;

  final _username = TextEditingController();
  final _password = TextEditingController();
  final _email = TextEditingController();
  final _code = TextEditingController();

  /// A solved Turnstile token not yet sent; each one is used once.
  String? _token;

  /// Bumped to rebuild the Turnstile widget (after a send, on Retry).
  int _turnstileGeneration = 0;

  /// Whether the active card's Turnstile reported it cannot load.
  bool _captchaUnavailable = false;

  /// Whether a Verify in browser solve is open; one runs at a time.
  bool _solvingInBrowser = false;

  late SignupCard _card;

  /// The card shown before [_card]; only it slides away on a card change.
  SignupCard? _previousCard;
  bool _leaving = false;

  /// Whether the password manager was told the account fields were used.
  bool _autofillFinished = false;

  @override
  void initState() {
    super.initState();
    _ownsApi = widget.api == null;
    _api = widget.api ?? SignupApiService();
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    _controller = SignupController(
      api: _api,
      signIn: authProvider.signIn,
      handleSuffix: EnvironmentConfig.current.handleSuffix,
    )..addListener(_onControllerChanged);
    _card = _controller.card;
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onControllerChanged)
      ..dispose();
    if (_ownsApi) {
      _api.dispose();
    }
    _username.dispose();
    _password.dispose();
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    final card = _controller.card;
    if (card != _card) {
      _previousCard = _card;
      _card = card;
      // Each card mounts its own Turnstile, so a token solved on one card
      // is not carried to the next.
      _token = null;
      _captchaUnavailable = false;
    }
    // The controller clears the code when a resend starts and on Change
    // email.
    if (_code.text != _controller.emailCode) {
      _code.text = _controller.emailCode;
    }
    // The account exists: let the password manager offer to save the
    // username and password.
    if (_controller.finished && !_autofillFinished) {
      _autofillFinished = true;
      TextInput.finishAutofillContext();
    }
    if (_controller.signedIn && !_leaving) {
      _leaving = true;
      unawaited(_leaveSignedIn());
    }
    setState(() {});
  }

  /// Closes the screen once the new account is signed in. The sign-in
  /// refreshes the router; wait for the Navigator to rebuild from that
  /// configuration first. A redirect may already have removed this route.
  Future<void> _leaveSignedIn() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !(ModalRoute.isCurrentOf(context) ?? false)) {
      return;
    }
    if (context.canPop()) {
      context.pop(SignupResult.signedIn);
    } else {
      context.go('/feed');
    }
  }

  void _logIn() {
    if (widget.logInReplacesScreen) {
      context.pushReplacement('/login');
    } else if (context.canPop()) {
      context.pop(SignupResult.logIn);
    } else {
      context.go('/login');
    }
  }

  void _solved(String token) {
    setState(() {
      _token = token;
      _captchaUnavailable = false;
    });
  }

  void _turnstileFailed() {
    setState(() {
      _token = null;
      _captchaUnavailable = true;
    });
  }

  /// The token expired before it was sent: drop it until a new one arrives.
  void _turnstileExpired() {
    setState(() {
      _token = null;
    });
  }

  /// Runs the challenge in the browser when the WebView can't load it. A
  /// token is held like a WebView token; a closed browser changes nothing.
  /// The result applies only while the same card and Turnstile generation
  /// are current; otherwise it is dropped, failure included, silently.
  Future<void> _verifyInBrowser() async {
    if (_solvingInBrowser || _controller.busy || _controller.finished) {
      return;
    }
    final card = _card;
    final generation = _turnstileGeneration;
    setState(() {
      _solvingInBrowser = true;
    });
    String? token;
    var failed = false;
    try {
      token = await widget.turnstile.solveInBrowser();
    } on Object catch (error) {
      failed = true;
      if (kDebugMode) {
        debugPrint('Turnstile browser check failed: ${error.runtimeType}');
      }
    }
    if (!mounted) {
      return;
    }
    final current = card == _card && generation == _turnstileGeneration;
    setState(() {
      _solvingInBrowser = false;
      // A token solved for a card or check that is no longer shown is not
      // used.
      if (token != null && current) {
        _token = token;
      }
    });
    if (failed && current) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'The verification check couldn’t be completed. Try again.',
          ),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  void _retryTurnstile() {
    setState(() {
      _captchaUnavailable = false;
      _turnstileGeneration++;
    });
  }

  Future<void> _sendCode() async {
    final token = _token;
    if (token == null) {
      return;
    }
    setState(() {
      _token = null;
      _turnstileGeneration++;
    });
    await _controller.requestCode(token);
  }

  Future<void> _openWebPage(String path) async {
    final uri = Uri.parse('${EnvironmentConfig.current.webUrl}$path');
    var launched = false;
    try {
      launched = await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
    } on Exception catch (error) {
      if (kDebugMode) {
        debugPrint('Opening $path failed: ${error.runtimeType}');
      }
    }
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Couldn’t open the page. Try again.'),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final backReturnsToAccount =
        controller.card == SignupCard.email &&
        !controller.busy &&
        !controller.finished;
    return PopScope(
      // Leaving mid-request would dispose the controller and drop the reply,
      // possibly a created account. While a browser solve is open, back does
      // nothing, so the solve's card stays current.
      canPop: !backReturnsToAccount && !controller.busy && !_solvingInBrowser,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_solvingInBrowser) {
          controller.backToAccount();
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          foregroundColor: AppColors.textPrimary,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
        body: SafeArea(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // Tap-to-dismiss the keyboard is a pointer convenience; a screen
            // reader must not see a full-screen button.
            excludeFromSemantics: true,
            onTap: () => FocusScope.of(context).unfocus(),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: const Text(
                      'Create account',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Step ${controller.card.index + 1} of 3',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _buildCards(),
                  const SizedBox(height: 24),
                  _buildFooter(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The three cards side by side, the active one in view. A card change
  /// puts the new card in place at once, so it can be used straight away,
  /// and slides the old one off horizontally over it; the card neither
  /// shown nor left (on a jump between cards 1 and 3) moves instantly. The
  /// stack takes the active card's height. Inactive cards are hidden from
  /// semantics, focus and touch, and only the active card builds its
  /// Turnstile.
  Widget _buildCards() {
    final slide = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 300);
    // A Stack clips only overflow it measured at layout, not cards moved
    // by AnimatedSlide's paint offset, so the neighbours would show in the
    // page's side padding without this clip.
    // The top padding keeps a focused field's floating label, which sits
    // above the field, inside the clip.
    return ClipRect(
      child: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Stack(
          children: [
            // The active card first, so a card sliding away paints over it.
            for (final card in [
              _card,
              ...SignupCard.values.where((card) => card != _card),
            ])
              _cardSlot(card, slide, switch (card) {
                SignupCard.account => _buildAccountCard(),
                SignupCard.email => _buildEmailCard(),
                SignupCard.code => _buildCodeCard(),
              }),
          ],
        ),
      ),
    );
  }

  Widget _cardSlot(SignupCard card, Duration slide, Widget child) {
    final active = card == _card;
    return Align(
      key: ValueKey<SignupCard>(card),
      alignment: Alignment.topCenter,
      heightFactor: active ? 1 : 0,
      child: AnimatedSlide(
        offset: Offset((card.index - _card.index).sign.toDouble(), 0),
        duration: card == _previousCard ? slide : Duration.zero,
        curve: Curves.easeOut,
        child: ExcludeSemantics(
          excluding: !active,
          child: ExcludeFocus(
            excluding: !active,
            child: IgnorePointer(
              ignoring: !active,
              child: ColoredBox(color: AppColors.background, child: child),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAccountCard() {
    final controller = _controller;
    // Only a created account is saved: leaving without one drops the
    // entries instead of offering to save them.
    return AutofillGroup(
      onDisposeAction: AutofillContextAction.cancel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ..._alertFor(SignupCard.account),
          TextField(
            key: const ValueKey('signup-username'),
            controller: _username,
            onChanged: controller.setUsername,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: const [AutofillHints.newUsername],
            textInputAction: TextInputAction.next,
            style: _fieldTextStyle,
            decoration: _fieldDecoration('Username'),
          ),
          const SizedBox(height: 8),
          Padding(
            key: const ValueKey('signup-handle-preview'),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'Your handle: ${controller.handle}',
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          ),
          const SizedBox(height: 4),
          Padding(
            key: const ValueKey('signup-availability'),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Semantics(
              liveRegion: true,
              child: Text(
                _availabilityText(),
                style: TextStyle(color: _availabilityColor()),
              ),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('signup-password'),
            controller: _password,
            onChanged: controller.setPassword,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: const [AutofillHints.newPassword],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => unawaited(controller.submitAccount()),
            style: _fieldTextStyle,
            decoration: _fieldDecoration(
              'Password',
              helperText: 'At least 8 characters',
            ),
          ),
          const SizedBox(height: 24),
          FilledButton(
            key: const ValueKey('signup-account-continue'),
            onPressed:
                controller.canContinueAccount &&
                    !controller.busy &&
                    !controller.finished
                ? () => unawaited(controller.submitAccount())
                : null,
            style: _buttonStyle,
            child: const Text('Continue'),
          ),
        ],
      ),
    );
  }

  String _availabilityText() {
    final controller = _controller;
    return switch (controller.availability) {
      AvailabilityState.idle => '',
      AvailabilityState.checking => 'Checking availability…',
      AvailabilityState.available => 'Available',
      AvailabilityState.taken => 'Already taken',
      AvailabilityState.invalid =>
        controller.availabilityMessage ??
            _errorMessage(SignupErrorCode.handleInvalid),
      AvailabilityState.unknown =>
        'Couldn’t check availability. You can still continue.',
    };
  }

  Color _availabilityColor() => switch (_controller.availability) {
    AvailabilityState.available => AppColors.success,
    AvailabilityState.taken || AvailabilityState.invalid => AppColors.error,
    _ => AppColors.textSecondary,
  };

  Widget _buildEmailCard() {
    final controller = _controller;
    final canContinue =
        _token != null &&
        controller.acceptedTerms &&
        controller.email.trim().isNotEmpty &&
        !controller.finished &&
        !controller.busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ..._alertFor(SignupCard.email),
        TextField(
          key: const ValueKey('signup-email'),
          controller: _email,
          onChanged: controller.setEmail,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          autofillHints: const [AutofillHints.email],
          style: _fieldTextStyle,
          decoration: _fieldDecoration(
            'Email',
            helperText: 'We’ll send a code to confirm it.',
          ),
        ),
        const SizedBox(height: 16),
        _buildTermsRow(),
        const SizedBox(height: 16),
        if (_card == SignupCard.email) _buildTurnstile(SignupCard.email),
        const SizedBox(height: 24),
        FilledButton(
          key: const ValueKey('signup-email-continue'),
          onPressed: canContinue ? () => unawaited(_sendCode()) : null,
          style: _buttonStyle,
          child: const Text('Continue'),
        ),
      ],
    );
  }

  Widget _buildTermsRow() {
    final controller = _controller;
    const textStyle = TextStyle(color: AppColors.textSecondary, fontSize: 14);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The checkbox carries the whole sentence for screen readers; the
        // visible sentence's plain text is excluded so it is not read twice,
        // and the two links stay separate.
        Checkbox(
          key: const ValueKey('signup-terms'),
          value: controller.acceptedTerms,
          semanticLabel:
              'I am 18 or older and I agree to the Terms of Service and '
              'Community Guidelines',
          onChanged: (value) => controller.setAcceptedTerms(value ?? false),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const ExcludeSemantics(
                  child: Text(
                    'I am 18 or older and I agree to the ',
                    style: textStyle,
                  ),
                ),
                _link(
                  key: 'signup-terms-link',
                  label: 'Terms of Service',
                  path: WebClientPaths.terms,
                ),
                const ExcludeSemantics(child: Text(' and ', style: textStyle)),
                _link(
                  key: 'signup-guidelines-link',
                  label: 'Community Guidelines',
                  path: WebClientPaths.communityGuidelines,
                ),
                const ExcludeSemantics(child: Text('.', style: textStyle)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _link({
    required String key,
    required String label,
    required String path,
  }) {
    return Semantics(
      link: true,
      child: InkWell(
        key: ValueKey(key),
        onTap: () => unawaited(_openWebPage(path)),
        child: Text(
          label,
          style: const TextStyle(
            color: AppColors.textLink,
            fontSize: 14,
            fontWeight: FontWeight.w600,
            decoration: TextDecoration.underline,
            decorationColor: AppColors.textLink,
          ),
        ),
      ),
    );
  }

  Widget _buildCodeCard() {
    final controller = _controller;
    final canSubmit =
        controller.canSubmitCode &&
        !_solvingInBrowser &&
        controller.emailCode.trim().length == _codeLength;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: const Text(
            'Check your email',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Enter the 6-digit code sent to ${controller.codeSentTo ?? ''}.',
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        const SizedBox(height: 16),
        ..._alertFor(SignupCard.code),
        TextField(
          key: const ValueKey('signup-code'),
          controller: _code,
          onChanged: controller.setEmailCode,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          maxLength: _codeLength,
          autofillHints: const [AutofillHints.oneTimeCode],
          textInputAction: TextInputAction.done,
          style: _fieldTextStyle,
          decoration: _fieldDecoration('Code').copyWith(counterText: ''),
        ),
        const SizedBox(height: 16),
        FilledButton(
          key: const ValueKey('signup-code-submit'),
          onPressed: canSubmit
              ? () => unawaited(controller.submitCode())
              : null,
          style: _buttonStyle,
          child: const Text('Create account'),
        ),
        const SizedBox(height: 24),
        const Divider(color: AppColors.border),
        const SizedBox(height: 16),
        const Text(
          'Complete the check below to send a new code.',
          style: TextStyle(color: AppColors.textSecondary),
        ),
        const SizedBox(height: 12),
        if (_card == SignupCard.code) _buildTurnstile(SignupCard.code),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              key: const ValueKey('signup-resend'),
              onPressed:
                  _token != null &&
                      !controller.busy &&
                      !controller.finished &&
                      !_solvingInBrowser
                  ? () => unawaited(_sendCode())
                  : null,
              child: const Text('Resend code'),
            ),
            OutlinedButton(
              key: const ValueKey('signup-change-email'),
              onPressed:
                  !controller.busy && !controller.finished && !_solvingInBrowser
                  ? controller.changeEmail
                  : null,
              child: const Text('Change email'),
            ),
          ],
        ),
      ],
    );
  }

  /// The Turnstile for [card], or the couldn't-load message with Retry and
  /// Verify in browser, or, while a browser token is held there, the
  /// verified note.
  Widget _buildTurnstile(SignupCard card) {
    if (_captchaUnavailable && _token != null) {
      return Container(
        key: const ValueKey('signup-captcha-verified'),
        padding: const EdgeInsets.all(12),
        child: const Text(
          'Verified in browser.',
          style: TextStyle(color: AppColors.success),
        ),
      );
    }
    if (_captchaUnavailable) {
      final controller = _controller;
      return Container(
        key: const ValueKey('signup-captcha-unavailable'),
        padding: const EdgeInsets.all(12),
        decoration: _alertDecoration,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'The verification check couldn’t load. Check your connection '
              'and try again.',
              style: TextStyle(color: AppColors.textPrimary),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  key: const ValueKey('signup-captcha-retry'),
                  onPressed: _solvingInBrowser ? null : _retryTurnstile,
                  child: const Text('Retry'),
                ),
                TextButton(
                  key: const ValueKey('signup-captcha-browser'),
                  onPressed:
                      _solvingInBrowser ||
                          controller.busy ||
                          controller.finished
                      ? null
                      : _verifyInBrowser,
                  child: const Text('Verify in browser'),
                ),
              ],
            ),
          ],
        ),
      );
    }
    return Center(
      child: widget.turnstile.build(
        key: ValueKey('turnstile-${card.name}-$_turnstileGeneration'),
        onToken: _solved,
        onError: _turnstileFailed,
        onExpired: _turnstileExpired,
      ),
    );
  }

  /// The error alert when the controller's error belongs to [card].
  List<Widget> _alertFor(SignupCard card) {
    final error = _controller.error;
    if (error == null || error.card != card) {
      return const [];
    }
    final message = error.message;
    final logInAction = switch (error.code) {
      SignupErrorCode.alreadyRegistered => _logIn,
      SignupErrorCode.setupIncomplete => () => unawaited(
        _controller.retrySignIn(),
      ),
      _ => null,
    };
    return [
      Semantics(
        liveRegion: true,
        child: Container(
          key: const ValueKey('signup-alert'),
          padding: const EdgeInsets.all(12),
          decoration: _alertDecoration,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _errorMessage(error.code),
                style: const TextStyle(color: AppColors.textPrimary),
              ),
              if (message != null && message.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  message,
                  style: const TextStyle(color: AppColors.textSecondary),
                ),
              ],
              if (logInAction != null) ...[
                const SizedBox(height: 4),
                TextButton(
                  key: const ValueKey('signup-alert-log-in'),
                  onPressed: _controller.busy ? null : logInAction,
                  child: const Text('Log in'),
                ),
              ],
            ],
          ),
        ),
      ),
      const SizedBox(height: 16),
    ];
  }

  Widget _buildFooter() {
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text(
          'Already have an account?',
          style: TextStyle(color: AppColors.textSecondary),
        ),
        TextButton(
          key: const ValueKey('signup-log-in'),
          onPressed: _controller.busy || _solvingInBrowser ? null : _logIn,
          child: const Text('Log in'),
        ),
      ],
    );
  }
}

const _fieldTextStyle = TextStyle(color: AppColors.textPrimary, fontSize: 16);

InputDecoration _fieldDecoration(String label, {String? helperText}) {
  return InputDecoration(
    labelText: label,
    helperText: helperText,
    helperStyle: const TextStyle(color: AppColors.textSecondary),
    filled: true,
    fillColor: AppColors.backgroundSecondary,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide.none,
    ),
  );
}

final ButtonStyle _buttonStyle = FilledButton.styleFrom(
  minimumSize: const Size.fromHeight(48),
  shape: const StadiumBorder(),
);

final BoxDecoration _alertDecoration = BoxDecoration(
  color: AppColors.error.withValues(alpha: 0.12),
  borderRadius: BorderRadius.circular(12),
  border: Border.all(color: AppColors.error.withValues(alpha: 0.5)),
);
