import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/environment_config.dart';
import '../../constants/signup_constants.dart';
import '../../constants/web_client_paths.dart';
import '../../providers/auth_provider.dart';
import '../../providers/sign_in_progress_tracker.dart';
import '../../providers/signup_controller.dart';
import '../../services/signup_api_service.dart';
import '../../theme/coves_palette.dart';
import '../../widgets/app_snack_bar.dart';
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
    this.now,
  });

  final TurnstileChallenge turnstile;

  /// Whether Log in replaces this screen with /login instead of popping.
  /// Set when the screen below cannot act on [SignupResult.logIn]: a sign-in
  /// refreshes the router, which can orphan the pushing screen's future.
  final bool logInReplacesScreen;

  /// The sign-up client; null builds (and disposes) one of its own.
  final SignupApiService? api;

  /// Clock source for the Resend cooldown; defaults to [DateTime.now].
  final DateTime Function()? now;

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

  late final _HandleEditingController _username;
  final _password = TextEditingController();
  final _email = TextEditingController();
  final _code = TextEditingController();
  final _emailFocus = FocusNode();

  /// A solved Turnstile token not yet sent; each one is used once.
  String? _token;

  /// Bumped to rebuild the Turnstile widget (after a send, on Retry).
  int _turnstileGeneration = 0;

  /// Whether the active card's Turnstile reported it cannot load.
  bool _captchaUnavailable = false;

  /// Whether the password field on card 1 is obscured.
  bool _obscurePassword = true;

  /// Whether a Verify in browser solve is open; one runs at a time.
  bool _solvingInBrowser = false;

  /// Waits until the email field loses focus once so invalid-format copy does
  /// not flash while the address is still being typed.
  bool _emailTouched = false;

  /// Whether the "Didn't get a code?" disclosure on card 3 is open.
  bool _resendOpen = false;

  /// Whether the resend Turnstile has been mounted on the current card 3 visit.
  bool _resendMounted = false;

  /// Ticks once a second while the Resend cooldown is running.
  Timer? _resendTimer;
  DateTime? _lastCodeSentAt;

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
    // Links opened during the sign-in wait for it, as on the login screen.
    final signInTracker = context.read<SignInProgressTracker>();
    _controller = SignupController(
      api: _api,
      signIn: (handle) => signInTracker.track(authProvider.signIn(handle)),
      handleSuffix: EnvironmentConfig.current.handleSuffix,
      now: widget.now,
    )..addListener(_onControllerChanged);
    _username = _HandleEditingController(suffix: _controller.handleSuffix);
    _card = _controller.card;
    _emailFocus.addListener(_onEmailFocusChange);
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    _emailFocus
      ..removeListener(_onEmailFocusChange)
      ..dispose();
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

  void _onEmailFocusChange() {
    if (!_emailFocus.hasFocus && !_emailTouched) {
      setState(() {
        _emailTouched = true;
      });
    }
  }

  void _syncResendTimer() {
    final sentAt = _controller.codeSentAt;
    if (sentAt == null) {
      _resendTimer?.cancel();
      _resendTimer = null;
      _lastCodeSentAt = null;
      return;
    }
    if (sentAt == _lastCodeSentAt && _resendTimer != null) {
      return;
    }
    _lastCodeSentAt = sentAt;
    _resendTimer?.cancel();
    final now = widget.now ?? DateTime.now;
    if (_controller.resendWaitSeconds(now()) == 0) {
      return;
    }
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_controller.resendWaitSeconds(now()) == 0) {
        timer.cancel();
        _resendTimer = null;
      }
      setState(() {});
    });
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
      _resendOpen = false;
      _resendMounted = false;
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
    _syncResendTimer();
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
        appSnackBar(
          'The verification check couldn’t be completed. Try again.',
          kind: SnackBarKind.error,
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
    final card = _card;
    setState(() {
      _token = null;
    });
    await _controller.requestCode(token);
    if (mounted && _card == card && !_controller.finished) {
      setState(() {
        _turnstileGeneration++;
      });
    }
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
        appSnackBar(
          'Couldn’t open the page. Try again.',
          kind: SnackBarKind.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final palette = context.palette;
    final backReturnsToAccount =
        controller.card == SignupCard.email &&
        !controller.busy &&
        !controller.finished;
    final cardTitle = switch (controller.card) {
      SignupCard.account => 'Choose a username and password',
      SignupCard.email => 'Add your email',
      SignupCard.code => 'Check your inbox',
    };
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
        backgroundColor: palette.canvas,
        appBar: AppBar(
          backgroundColor: palette.canvas,
          foregroundColor: palette.textPrimary,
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
                  Text(
                    'Step ${controller.card.index + 1} of 3',
                    style: TextStyle(
                      color: palette.textSecondary,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Semantics(
                    header: true,
                    child: Text(
                      cardTitle,
                      style: TextStyle(
                        color: palette.textPrimary,
                        fontSize: 24,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.5,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _buildCards(),
                  if (_card == SignupCard.account) ...[
                    const SizedBox(height: 24),
                    _buildFooter(),
                  ],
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
    return ClipRect(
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
              child: ColoredBox(color: context.palette.canvas, child: child),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAccountCard() {
    final controller = _controller;
    final palette = context.palette;
    final availabilityText = _availabilityText();
    final passwordHintColor = controller.password.isEmpty
        ? palette.textSecondary
        : controller.password.length < SignupConstants.passwordMinLength
        ? palette.error
        : palette.success;

    // Only a created account is saved: leaving without one drops the
    // entries instead of offering to save them. Keeping the group scoped to
    // Card 1 avoids mixing offscreen email/OTP fields into the credential
    // form so Android password managers (e.g. Proton Pass) classify Step 1
    // cleanly and fire a fresh autofill request for Email on Step 2.
    return AutofillGroup(
      onDisposeAction: AutofillContextAction.cancel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ..._alertFor(SignupCard.account),
          _LineField(
            fieldKey: const ValueKey('signup-username'),
            label: 'Handle',
            icon: Icons.alternate_email,
            controller: _username,
            onChanged: (value) => controller.setUsername(
              _stripHandleSuffix(value, controller.handleSuffix),
            ),
            inputFormatters: [_HandleSuffixFormatter(controller.handleSuffix)],
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: const [
              AutofillHints.newUsername,
              AutofillHints.username,
            ],
            textInputAction: TextInputAction.next,
            hintText: controller.handleSuffix,
            end: _availabilityMark(),
            below: Semantics(
              key: const ValueKey('signup-availability'),
              liveRegion: true,
              label: switch (controller.availability) {
                AvailabilityState.checking => 'Checking availability…',
                AvailabilityState.available => 'Available',
                _ => availabilityText,
              },
              child: availabilityText.isEmpty
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        availabilityText,
                        style: TextStyle(
                          color: _availabilityColor(),
                          fontSize: 14,
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 20),
          _LineField(
            fieldKey: const ValueKey('signup-password'),
            label: 'Password',
            icon: Icons.lock_outline,
            controller: _password,
            onChanged: controller.setPassword,
            obscureText: _obscurePassword,
            keyboardType: TextInputType.visiblePassword,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: const [
              AutofillHints.newPassword,
              AutofillHints.password,
            ],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => unawaited(controller.submitAccount()),
            end: IconButton(
              key: const ValueKey('signup-password-toggle'),
              onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
              tooltip: _obscurePassword ? 'Show password' : 'Hide password',
              icon: Icon(
                _obscurePassword
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 20,
                color: palette.textSecondary,
              ),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            ),
            below: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'At least 8 characters',
                key: const ValueKey('signup-password-hint'),
                style: TextStyle(color: passwordHintColor, fontSize: 14),
              ),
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

  Widget? _availabilityMark() {
    final palette = context.palette;
    return switch (_controller.availability) {
      AvailabilityState.available => Icon(
        Icons.check,
        key: const ValueKey('signup-availability-mark-available'),
        color: palette.success,
        size: 20,
      ),
      AvailabilityState.taken ||
      AvailabilityState.reserved ||
      AvailabilityState.invalid ||
      AvailabilityState.invalidCharacters ||
      AvailabilityState.tooLong => Icon(
        Icons.close,
        key: const ValueKey('signup-availability-mark-unavailable'),
        color: palette.error,
        size: 20,
      ),
      _ => null,
    };
  }

  String _availabilityText() {
    final controller = _controller;
    return switch (controller.availability) {
      AvailabilityState.invalidCharacters =>
        'Usernames can’t contain ${controller.disallowedCharacters}. Use '
            'letters, numbers and hyphens.',
      AvailabilityState.tooLong =>
        'Usernames can be at most ${SignupConstants.usernameMaxLength} '
            'characters.',
      AvailabilityState.invalid =>
        controller.availabilityMessage ??
            _errorMessage(SignupErrorCode.handleInvalid),
      AvailabilityState.reserved => '${controller.handle} is reserved',
      AvailabilityState.taken => '${controller.handle} is not available',
      AvailabilityState.unknown =>
        'Couldn’t check availability. You can still continue.',
      AvailabilityState.idle ||
      AvailabilityState.checking ||
      AvailabilityState.available => '',
    };
  }

  Color _availabilityColor() {
    final palette = context.palette;
    return switch (_controller.availability) {
      AvailabilityState.taken ||
      AvailabilityState.reserved ||
      AvailabilityState.invalid ||
      AvailabilityState.invalidCharacters ||
      AvailabilityState.tooLong => palette.error,
      _ => palette.textSecondary,
    };
  }

  Widget _buildEmailCard() {
    final controller = _controller;
    final palette = context.palette;
    final emailInvalid =
        _emailTouched &&
        controller.email.trim().isNotEmpty &&
        !looksLikeEmail(controller.email);
    final canContinue =
        _token != null &&
        looksLikeEmail(controller.email) &&
        !controller.finished &&
        !controller.busy &&
        !_solvingInBrowser;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ..._alertFor(SignupCard.email),
        _LineField(
          fieldKey: const ValueKey('signup-email'),
          label: 'Email',
          icon: Icons.mail_outline,
          controller: _email,
          focusNode: _emailFocus,
          onChanged: controller.setEmail,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          autofillHints: const [AutofillHints.email],
          below: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: emailInvalid
                ? Semantics(
                    liveRegion: true,
                    child: Text(
                      'Enter a valid email address, like name@example.com.',
                      key: const ValueKey('signup-email-invalid'),
                      style: TextStyle(color: palette.error, fontSize: 14),
                    ),
                  )
                : Text(
                    'We’ll send a code to confirm it.',
                    style: TextStyle(
                      color: palette.textSecondary,
                      fontSize: 14,
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 20),
        if (_card == SignupCard.email) _buildTurnstile(SignupCard.email),
        const SizedBox(height: 24),
        FilledButton(
          key: const ValueKey('signup-email-continue'),
          onPressed: canContinue ? () => unawaited(_sendCode()) : null,
          style: _buttonStyle,
          child: const Text('Continue'),
        ),
        const SizedBox(height: 8),
        TextButton(
          key: const ValueKey('signup-email-back'),
          onPressed:
              !controller.busy && !controller.finished && !_solvingInBrowser
              ? controller.backToAccount
              : null,
          style: TextButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            shape: const StadiumBorder(),
            foregroundColor: palette.textSecondary,
          ),
          child: const Text('Back'),
        ),
      ],
    );
  }

  Widget _link({
    required String key,
    required String label,
    required VoidCallback? onTap,
    double fontSize = 14,
  }) {
    final palette = context.palette;
    return Semantics(
      link: true,
      child: InkWell(
        key: ValueKey(key),
        onTap: onTap,
        child: Text(
          label,
          style: TextStyle(
            color: palette.link,
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
            decoration: TextDecoration.underline,
            decorationColor: palette.link,
          ),
        ),
      ),
    );
  }

  Widget _buildCodeCard() {
    final controller = _controller;
    final palette = context.palette;
    final canSubmit =
        controller.canSubmitCode &&
        !_solvingInBrowser &&
        controller.emailCode.trim().length == _codeLength;
    final now = (widget.now ?? DateTime.now)();
    final resendWait = controller.resendWaitSeconds(now);
    final resendMinutes = resendWait ~/ 60;
    final resendSeconds = (resendWait % 60).toString().padLeft(2, '0');
    final resendLabel = resendWait > 0
        ? 'Resend in $resendMinutes:$resendSeconds'
        : 'Resend code';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Enter the 6-digit code sent to ${controller.codeSentTo ?? ''}.',
          style: TextStyle(color: palette.textSecondary, fontSize: 14),
        ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerLeft,
          child: Semantics(
            button: true,
            child: InkWell(
              key: const ValueKey('signup-change-email'),
              onTap:
                  !controller.busy && !controller.finished && !_solvingInBrowser
                  ? controller.changeEmail
                  : null,
              child: Text(
                'Change email',
                style: TextStyle(
                  color: palette.link,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.underline,
                  decorationColor: palette.link,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        ..._alertFor(SignupCard.code),
        _LineField(
          fieldKey: const ValueKey('signup-code'),
          label: 'Code',
          icon: Icons.key_outlined,
          controller: _code,
          onChanged: controller.setEmailCode,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          maxLength: _codeLength,
          autofillHints: const [AutofillHints.oneTimeCode],
          textInputAction: TextInputAction.done,
          onSubmitted: canSubmit
              ? (_) => unawaited(controller.submitCode())
              : null,
        ),
        const SizedBox(height: 20),
        FilledButton(
          key: const ValueKey('signup-code-submit'),
          onPressed: canSubmit
              ? () => unawaited(controller.submitCode())
              : null,
          style: _buttonStyle,
          child: const Text('Create account'),
        ),
        const SizedBox(height: 24),
        Divider(color: palette.border, height: 1),
        const SizedBox(height: 16),
        InkWell(
          key: const ValueKey('signup-resend-help'),
          onTap: () {
            setState(() {
              _resendOpen = !_resendOpen;
              if (_resendOpen) {
                _resendMounted = true;
              } else {
                // Collapsing unmounts the check, which can then no longer
                // report its token expiring: drop the token, and move to a
                // new generation so a browser solve still in flight for the
                // old check is ignored. Reopening loads a fresh check.
                _resendMounted = false;
                _captchaUnavailable = false;
                _token = null;
                _turnstileGeneration++;
              }
            });
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Icon(
                  _resendOpen ? Icons.expand_more : Icons.chevron_right,
                  color: palette.textPrimary,
                  size: 18,
                ),
                const SizedBox(width: 6),
                Text(
                  'Didn’t get a code?',
                  style: TextStyle(
                    color: palette.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_card == SignupCard.code && _resendMounted && _resendOpen) ...[
          const SizedBox(height: 12),
          ..._alertFor(SignupCard.code, resend: true),
          Text(
            'Complete the check below to send a new code.',
            style: TextStyle(color: palette.textSecondary, fontSize: 14),
          ),
          const SizedBox(height: 12),
          _buildTurnstile(SignupCard.code),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              key: const ValueKey('signup-resend'),
              onPressed:
                  _token != null &&
                      resendWait == 0 &&
                      !controller.busy &&
                      !controller.finished &&
                      !_solvingInBrowser
                  ? () => unawaited(_sendCode())
                  : null,
              child: Text(resendLabel),
            ),
          ),
        ],
      ],
    );
  }

  /// The Turnstile for [card], or the couldn't-load message with Retry and
  /// Verify in browser, or, while a browser token is held there, the
  /// verified note.
  Widget _buildTurnstile(SignupCard card) {
    final palette = context.palette;
    if (_captchaUnavailable && _token != null) {
      return Container(
        key: const ValueKey('signup-captcha-verified'),
        padding: const EdgeInsets.all(12),
        child: Text(
          'Verified in browser.',
          style: TextStyle(color: palette.success),
        ),
      );
    }
    if (_captchaUnavailable) {
      final controller = _controller;
      return Container(
        key: const ValueKey('signup-captcha-unavailable'),
        padding: const EdgeInsets.all(12),
        decoration: _alertDecoration(palette),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'The verification check couldn’t load. Check your connection '
              'and try again.',
              style: TextStyle(color: palette.textPrimary),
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
  List<Widget> _alertFor(SignupCard card, {bool resend = false}) {
    final error = _controller.error;
    if (error == null || error.card != card || error.resend != resend) {
      return const [];
    }
    final palette = context.palette;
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
          decoration: _alertDecoration(palette),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _errorMessage(error.code),
                style: TextStyle(color: palette.textPrimary),
              ),
              if (message != null && message.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(message, style: TextStyle(color: palette.textSecondary)),
              ],
              if (logInAction != null) ...[
                const SizedBox(height: 4),
                TextButton(
                  key: const ValueKey('signup-alert-log-in'),
                  onPressed: _controller.busy || _solvingInBrowser
                      ? null
                      : logInAction,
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
    final palette = context.palette;
    final agreementStyle = TextStyle(
      color: palette.textSecondary,
      fontSize: 12,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Already have an account?',
              style: TextStyle(color: palette.textSecondary),
            ),
            TextButton(
              key: const ValueKey('signup-log-in'),
              onPressed: _controller.busy || _solvingInBrowser ? null : _logIn,
              child: const Text('Log in'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text.rich(
          TextSpan(
            style: agreementStyle.copyWith(height: 1.4),
            children: [
              const TextSpan(
                text:
                    'By creating an account you confirm you are 18 or older '
                    'and agree to the ',
              ),
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: _link(
                  key: 'signup-guidelines-link',
                  label: 'Community Guidelines',
                  // The bundled copy, not the web page: coves.social's
                  // sidebar advertises the other app store, which App
                  // Review rejects (Guideline 2.3.10).
                  // Disabled while an account is being created: a route
                  // pushed over sign-up would stop the signed-in exit.
                  onTap: _controller.busy || _controller.finished
                      ? null
                      : () => unawaited(
                          context.push('/community-guidelines?viewOnly=true'),
                        ),
                  fontSize: 12,
                ),
              ),
              const TextSpan(text: ' and '),
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _link(
                      key: 'signup-privacy-link',
                      label: 'Privacy Policy',
                      onTap: () =>
                          unawaited(_openWebPage(WebClientPaths.privacy)),
                      fontSize: 12,
                    ),
                    Text('.', style: agreementStyle),
                  ],
                ),
              ),
            ],
          ),
          key: const ValueKey('signup-agreement'),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

/// An underline input with a leading icon, matching the web `LineField`.
class _LineField extends StatefulWidget {
  const _LineField({
    required this.fieldKey,
    required this.label,
    required this.icon,
    required this.controller,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.obscureText = false,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.keyboardType,
    this.inputFormatters,
    this.maxLength,
    this.autofillHints,
    this.textInputAction,
    this.hintText,
    this.end,
    this.below,
  });

  final Key fieldKey;
  final String label;
  final IconData icon;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool obscureText;
  final bool autocorrect;
  final bool enableSuggestions;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final int? maxLength;
  final Iterable<String>? autofillHints;
  final TextInputAction? textInputAction;
  final String? hintText;
  final Widget? end;
  final Widget? below;

  @override
  State<_LineField> createState() => _LineFieldState();
}

class _LineFieldState extends State<_LineField> {
  FocusNode? _ownedFocusNode;
  bool _focused = false;

  FocusNode get _focusNode => widget.focusNode ?? _ownedFocusNode!;

  @override
  void initState() {
    super.initState();
    if (widget.focusNode == null) {
      _ownedFocusNode = FocusNode();
    }
    _focusNode.addListener(_onFocusChange);
    _focused = _focusNode.hasFocus;
  }

  @override
  void didUpdateWidget(_LineField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusNode != oldWidget.focusNode) {
      (oldWidget.focusNode ?? _ownedFocusNode)?.removeListener(_onFocusChange);
      if (widget.focusNode != null) {
        _ownedFocusNode?.dispose();
        _ownedFocusNode = null;
      } else {
        _ownedFocusNode ??= FocusNode();
      }
      _focusNode.addListener(_onFocusChange);
      _focused = _focusNode.hasFocus;
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _ownedFocusNode?.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    setState(() {
      _focused = _focusNode.hasFocus;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final lineColor = _focused ? palette.accent : palette.textMeta;
    final iconColor = _focused ? palette.accent : palette.textSecondary;

    final field = TextField(
      key: widget.fieldKey,
      controller: widget.controller,
      focusNode: _focusNode,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      obscureText: widget.obscureText,
      autocorrect: widget.autocorrect,
      enableSuggestions: widget.enableSuggestions,
      keyboardType: widget.keyboardType,
      inputFormatters: widget.inputFormatters,
      maxLength: widget.maxLength,
      autofillHints: widget.autofillHints,
      textInputAction: widget.textInputAction,
      style: TextStyle(color: palette.textPrimary, fontSize: 16),
      decoration: InputDecoration(
        border: InputBorder.none,
        isCollapsed: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        counterText: '',
        hintText: widget.hintText,
        hintStyle: TextStyle(color: palette.textMeta, fontSize: 16),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Text(
            widget.label,
            style: TextStyle(
              color: palette.textSecondary,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Container(
          constraints: const BoxConstraints(minHeight: 48),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: lineColor, width: _focused ? 2 : 1),
            ),
          ),
          child: Row(
            children: [
              Icon(widget.icon, size: 20, color: iconColor),
              const SizedBox(width: 8),
              // The visible label above is a separate Text, so name the
              // field itself for screen readers.
              Expanded(
                child: Semantics(label: widget.label, child: field),
              ),
              if (widget.end != null) ...[
                const SizedBox(width: 8),
                widget.end!,
              ],
            ],
          ),
        ),
        if (widget.below != null) widget.below!,
      ],
    );
  }
}

String _stripHandleSuffix(String value, String suffix) {
  if (suffix.isEmpty) {
    return value;
  }
  if (value.toLowerCase().endsWith(suffix.toLowerCase())) {
    return value.substring(0, value.length - suffix.length);
  }
  return value;
}

/// Whether [text] is [suffix] with one contiguous run of characters removed.
bool _isSuffixWithOneRunDeleted(String text, String suffix) {
  if (text.length >= suffix.length) {
    return false;
  }
  var head = 0;
  while (head < text.length && text[head] == suffix[head]) {
    head++;
  }
  var tail = 0;
  while (tail < text.length - head &&
      text[text.length - 1 - tail] == suffix[suffix.length - 1 - tail]) {
    tail++;
  }
  return head + tail == text.length;
}

/// Keeps the handle domain suffix appended to non-empty input so OS password
/// managers read the full handle (`alice.coves.social`) as `newUsername`, while
/// clamping cursor/selection to the editable local part.
class _HandleSuffixFormatter extends TextInputFormatter {
  const _HandleSuffixFormatter(this.suffix);

  final String suffix;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (suffix.isEmpty) {
      return newValue;
    }
    final newText = newValue.text;
    if (newText.isEmpty) {
      return TextEditingValue.empty;
    }
    final oldText = oldValue.text;
    final String local;
    if (newText.toLowerCase().endsWith(suffix.toLowerCase())) {
      local = newText.substring(0, newText.length - suffix.length);
    } else if (oldText.toLowerCase().endsWith(suffix.toLowerCase())) {
      // The new text no longer ends with the suffix. If it still starts
      // with the local part, the edit landed in the suffix: a deletion of
      // one run of suffix characters is dropped, and text the keyboard put
      // after the suffix joins the end of the local part. Anything else
      // replaced the local part (a paste or autofill), so the new text is
      // the local part.
      final oldLocal = oldText.substring(0, oldText.length - suffix.length);
      final rest = newText.startsWith(oldLocal)
          ? newText.substring(oldLocal.length)
          : null;
      if (rest != null && rest.startsWith(suffix)) {
        local = '$oldLocal${rest.substring(suffix.length)}';
      } else if (rest != null && _isSuffixWithOneRunDeleted(rest, suffix)) {
        local = oldLocal;
      } else {
        local = newText;
      }
    } else {
      local = newText;
    }

    if (local.isEmpty) {
      return TextEditingValue.empty;
    }

    final fullText = '$local$suffix';
    final maxOffset = local.length;
    final selection = newValue.selection;
    final clampedSelection = selection.isValid
        ? TextSelection(
            baseOffset: selection.baseOffset.clamp(0, maxOffset),
            extentOffset: selection.extentOffset.clamp(0, maxOffset),
            affinity: selection.affinity,
            isDirectional: selection.isDirectional,
          )
        : TextSelection.collapsed(offset: maxOffset);
    final composing = newValue.composing;
    final clampedComposing = composing.isValid
        ? TextRange(
            start: composing.start.clamp(0, maxOffset),
            end: composing.end.clamp(0, maxOffset),
          )
        : TextRange.empty;

    return TextEditingValue(
      text: fullText,
      selection: clampedSelection,
      composing: clampedComposing,
    );
  }
}

/// Renders the trailing handle suffix in [CovesPalette.textMeta] and clamps
/// cursor/selection before it so the user only edits the local username part.
class _HandleEditingController extends TextEditingController {
  _HandleEditingController({required this.suffix});

  final String suffix;

  @override
  set value(TextEditingValue newValue) {
    super.value = _clampSelection(newValue);
  }

  TextEditingValue _clampSelection(TextEditingValue value) {
    if (suffix.isEmpty || !value.text.endsWith(suffix)) {
      return value;
    }
    final maxOffset = value.text.length - suffix.length;
    final selection = value.selection;
    final clampedSelection = selection.isValid
        ? TextSelection(
            baseOffset: selection.baseOffset.clamp(0, maxOffset),
            extentOffset: selection.extentOffset.clamp(0, maxOffset),
            affinity: selection.affinity,
            isDirectional: selection.isDirectional,
          )
        : selection;
    final composing = value.composing;
    final clampedComposing = composing.isValid
        ? TextRange(
            start: composing.start.clamp(0, maxOffset),
            end: composing.end.clamp(0, maxOffset),
          )
        : composing;
    return value.copyWith(
      selection: clampedSelection,
      composing: clampedComposing,
    );
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (suffix.isEmpty || text.isEmpty || !text.endsWith(suffix)) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final localLength = text.length - suffix.length;
    final localPart = text.substring(0, localLength);
    final suffixStyle = (style ?? const TextStyle()).copyWith(
      color: context.palette.textMeta,
    );
    final composing = value.composing;
    final hasComposing =
        withComposing &&
        composing.isValid &&
        !composing.isCollapsed &&
        composing.end <= localLength;

    final children = <InlineSpan>[];
    if (hasComposing) {
      final composingStyle = (style ?? const TextStyle()).copyWith(
        decoration: TextDecoration.underline,
      );
      children.addAll([
        TextSpan(text: localPart.substring(0, composing.start)),
        TextSpan(
          text: localPart.substring(composing.start, composing.end),
          style: composingStyle,
        ),
        TextSpan(text: localPart.substring(composing.end)),
      ]);
    } else {
      children.add(TextSpan(text: localPart));
    }
    children.add(TextSpan(text: suffix, style: suffixStyle));
    return TextSpan(style: style, children: children);
  }
}

final ButtonStyle _buttonStyle = FilledButton.styleFrom(
  minimumSize: const Size.fromHeight(48),
  shape: const StadiumBorder(),
);

BoxDecoration _alertDecoration(CovesPalette palette) => BoxDecoration(
  color: palette.error.withValues(alpha: 0.12),
  borderRadius: BorderRadius.circular(12),
  border: Border.all(color: palette.error.withValues(alpha: 0.5)),
);
