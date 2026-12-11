import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../config/environment_config.dart';
import '../../models/community.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../services/api_exceptions.dart';
import '../../services/coves_api_service.dart';
import '../../services/signup_api_service.dart';
import '../../theme/coves_palette.dart';
import '../../utils/community_handle_utils.dart';
import '../../utils/community_name_validator.dart';
import '../../utils/error_messages.dart';
import '../../widgets/admin_text_field.dart';
import '../../widgets/icons/back_icon.dart';

/// Longest display name the create lexicon accepts, in graphemes.
const int kCommunityDisplayNameMaxLength = 128;

/// Longest description the create lexicon accepts, in graphemes.
const int kCommunityDescriptionMaxLength = 1000;

/// Debounce before querying whether a typed community name is already taken.
const Duration _kAvailabilityDebounce = Duration(milliseconds: 300);

enum _NameAvailability { idle, available, taken }

/// The user-facing "Create a community" screen, pushed from the Communities
/// tab, which offers it to every signed-in viewer.
///
/// The server enforces who may create (`COMMUNITY_CREATION`), and the client
/// cannot see that policy. So this screen handles the server saying no:
/// `CommunityCreationRestricted` replaces the form with an explanation and
/// hides the entry point until the account changes.
///
/// On success it replaces itself with the new community's feed.
class CreateCommunityScreen extends StatefulWidget {
  const CreateCommunityScreen({super.key, this.availabilityApi});

  /// Answers the live name check; the screen makes and closes its own when
  /// null.
  final SignupApiService? availabilityApi;

  @override
  State<CreateCommunityScreen> createState() => _CreateCommunityScreenState();
}

class _CreateCommunityScreenState extends State<CreateCommunityScreen> {
  final _nameController = TextEditingController();
  final _displayNameController = TextEditingController();
  final _descriptionController = TextEditingController();

  String? _nameError;
  String? _formError;
  bool _isSubmitting = false;
  bool _isRestricted = false;

  /// Live availability verdict for [_checkedName].
  _NameAvailability _nameAvailability = _NameAvailability.idle;
  String? _checkedName;

  /// Normalized name the server rejected with `NameTaken` on submit.
  String? _takenName;

  /// Normalized name the last name-field edit produced, so an edit that only
  /// changes case or surrounding whitespace keeps the current verdict.
  String _lastNormalizedName = '';

  /// Debounce timer for live availability lookups.
  Timer? _availabilityTimer;

  /// Counts availability lookups so only the newest one's result applies.
  int _availabilityGeneration = 0;

  /// Asks the backend whether a handle is free, as sign-up does.
  late final SignupApiService _availabilityApi;
  late final bool _ownsAvailabilityApi;

  /// The viewer's creation allowance, or null until it loads or when it
  /// cannot be loaded (the form then behaves as if there were no limit).
  CommunityCreationAllowance? _allowance;

  /// Counts allowance requests, so only the newest one's result applies.
  int _allowanceGeneration = 0;

  /// Each field's text as last seen, so a cursor move or selection change
  /// (which also notifies the controller) is not mistaken for an edit.
  final Map<TextEditingController, String> _lastText = {};

  @override
  void initState() {
    super.initState();
    _ownsAvailabilityApi = widget.availabilityApi == null;
    _availabilityApi = widget.availabilityApi ?? SignupApiService();
    for (final controller in _controllers) {
      _lastText[controller] = controller.text;
      controller.addListener(() => _onControllerChanged(controller));
    }
    _loadAllowance();
  }

  @override
  void dispose() {
    _availabilityTimer?.cancel();
    if (_ownsAvailabilityApi) {
      _availabilityApi.dispose();
    }
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  List<TextEditingController> get _controllers => [
    _nameController,
    _displayNameController,
    _descriptionController,
  ];

  /// Whether the per-account limit is known to be used up.
  bool get _isAtLimit =>
      _allowance?.limit != null && _allowance?.remaining == 0;

  /// Loads the allowance and applies it unless a newer request started
  /// meanwhile. Returns the applied allowance, or null when the request
  /// failed or was superseded. Never throws: the form works without it.
  Future<CommunityCreationAllowance?> _loadAllowance() async {
    final generation = ++_allowanceGeneration;
    final CommunityCreationAllowance allowance;
    try {
      allowance = await context.read<CovesApiService>().getCreationAllowance();
    } on Object catch (e, stackTrace) {
      developer.log(
        'loading community creation allowance failed',
        name: 'CreateCommunityScreen',
        error: e,
        stackTrace: stackTrace,
      );
      return null;
    }
    if (!mounted || generation != _allowanceGeneration) {
      return null;
    }
    setState(() => _allowance = allowance);
    return allowance;
  }

  bool get _isFormComplete =>
      _nameController.text.trim().isNotEmpty &&
      _displayNameController.text.trim().isNotEmpty &&
      _descriptionController.text.trim().isNotEmpty;

  bool get _isNameTaken {
    final normalized = CommunityNameValidator.normalize(_nameController.text);
    if (normalized.isEmpty) {
      return false;
    }
    return _takenName == normalized ||
        (_checkedName == normalized &&
            _nameAvailability == _NameAvailability.taken);
  }

  String get _addressPreview {
    final name = CommunityNameValidator.normalize(_nameController.text);
    return '!${name.isEmpty ? 'name' : name}'
        '@${EnvironmentConfig.current.communityHandleDomain}';
  }

  void _onControllerChanged(TextEditingController controller) {
    if (controller.text == _lastText[controller]) {
      return;
    }
    _lastText[controller] = controller.text;
    if (controller != _nameController) {
      setState(() {
        _formError = null;
      });
      return;
    }

    final raw = _nameController.text;
    final normalized = CommunityNameValidator.normalize(raw);
    if (normalized == _lastNormalizedName) {
      // Case or whitespace only: the name sent to the server is unchanged,
      // so the verdict, error and any pending lookup all still apply.
      setState(() {
        _formError = null;
      });
      return;
    }
    _lastNormalizedName = normalized;

    _availabilityTimer?.cancel();
    final generation = ++_availabilityGeneration;

    if (CommunityNameValidator.firstInvalidChar(raw) != null) {
      setState(() {
        _formError = null;
        _nameError = _nameRuleError(raw);
        _checkedName = null;
        _nameAvailability = _NameAvailability.idle;
      });
      return;
    }

    if (_takenName == normalized && normalized.isNotEmpty) {
      setState(() {
        _formError = null;
        _nameError = ErrorMessage.communityNameTakenMessage;
        _checkedName = normalized;
        _nameAvailability = _NameAvailability.taken;
      });
      return;
    }

    setState(() {
      _formError = null;
      _nameError = null;
      _checkedName = null;
      _nameAvailability = _NameAvailability.idle;
    });

    if (normalized.isEmpty) {
      return;
    }
    _availabilityTimer = Timer(_kAvailabilityDebounce, () {
      // Rules a name can break mid-typing (too short, a trailing hyphen,
      // the reserved prefix) show once typing pauses, instead of waiting for
      // submit.
      final ruleError = _nameRuleError(raw);
      if (ruleError != null) {
        setState(() => _nameError = ruleError);
        return;
      }
      unawaited(_checkNameAvailability(normalized, generation));
    });
  }

  /// The rule [rawName] breaks, or null when it is acceptable. A disallowed
  /// symbol is named, unless the name is also too long.
  String? _nameRuleError(String rawName) {
    final error = CommunityNameValidator.validate(rawName);
    if (error == null) {
      return null;
    }
    final invalidChar = CommunityNameValidator.firstInvalidChar(rawName);
    final normalized = CommunityNameValidator.normalize(rawName);
    return invalidChar != null &&
            normalized.length <= CommunityNameValidator.maxLength
        ? CommunityNameValidator.invalidSymbolMessage(invalidChar)
        : error;
  }

  Future<void> _checkNameAvailability(
    String normalizedName,
    int generation,
  ) async {
    // The community's handle is <name>.<domain>, shared with user accounts,
    // so the handle check (the web form's) sees names users hold and
    // PDS-reserved names, which a community lookup would call free. The
    // deny list can still pass; submit shows the server's refusal.
    final handle =
        '$normalizedName.${EnvironmentConfig.current.communityHandleDomain}';
    try {
      final result = await _availabilityApi.checkHandleAvailability(handle);
      if (!mounted || generation != _availabilityGeneration) {
        return;
      }
      final _NameAvailability verdict;
      if (result.available) {
        verdict = _NameAvailability.available;
      } else if (result.reason == 'taken') {
        verdict = _NameAvailability.taken;
      } else {
        // Any other refusal (an invalid handle, say) shows no indicator;
        // submit reports the server's reason.
        return;
      }
      setState(() {
        _checkedName = normalizedName;
        _nameAvailability = verdict;
        if (verdict == _NameAvailability.taken) {
          _nameError = ErrorMessage.communityNameTakenMessage;
        }
      });
    } on ApiException {
      // The lookup is advisory and the verdict stays idle; submit still
      // enforces uniqueness.
    } on Object catch (error, stackTrace) {
      // SignupApiService wraps HTTP and parse failures as ApiException, so
      // anything else here is a bug; log it, and the verdict stays idle.
      developer.log(
        'community name availability lookup failed',
        name: 'CreateCommunityScreen',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _submit() async {
    if (!_isFormComplete || _isSubmitting || _isNameTaken) {
      return;
    }
    final nameError = _nameRuleError(_nameController.text);
    if (nameError != null) {
      setState(() => _nameError = nameError);
      return;
    }

    FocusScope.of(context).unfocus();
    // Drop any pending availability lookup so it cannot flag the name we are
    // about to create.
    _availabilityTimer?.cancel();
    _availabilityGeneration++;
    setState(() {
      _isSubmitting = true;
      _formError = null;
    });

    final api = context.read<CovesApiService>();
    // The session the request belongs to, so a refusal that lands after an
    // account change is not recorded against the new account.
    final sessionKey = context.read<ViewerAuthorityProvider>().sessionKey;
    final normalizedName = CommunityNameValidator.normalize(
      _nameController.text,
    );
    final CreateCommunityResponse response;
    try {
      response = await api.createCommunity(
        name: normalizedName,
        displayName: _displayNameController.text.trim(),
        description: _descriptionController.text.trim(),
      );
    } on ApiException catch (e, stackTrace) {
      developer.log(
        'create community failed',
        name: 'CreateCommunityScreen',
        error: e,
        stackTrace: stackTrace,
      );
      if (!mounted) {
        return;
      }
      if (e.errorCode == ErrorMessage.tooManyCommunitiesCode) {
        await _handleTooManyCommunities(e);
        return;
      }
      _handleFailure(e, sessionKey: sessionKey, submittedName: normalizedName);
      return;
    } on Object catch (e, stackTrace) {
      developer.log(
        'unexpected error creating community',
        name: 'CreateCommunityScreen',
        error: e,
        stackTrace: stackTrace,
        level: 1000,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _isSubmitting = false;
        _formError = 'Something went wrong. Please try again.';
      });
      return;
    }

    // The community exists from here on: nothing below may report failure.
    if (!mounted) {
      return;
    }
    setState(() => _isSubmitting = false);
    // The server's handle, not the preview: it names the address it minted.
    final address =
        CommunityHandleUtils.resolveDisplayHandle(
          name: normalizedName,
          handle: response.handle,
        )?.toString() ??
        response.handle;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Created $address'),
        behavior: SnackBarBehavior.floating,
      ),
    );
    context.pushReplacement('/community/${response.did}');
  }

  /// Unlocks the form at once, drops the stale allowance and shows the
  /// generic form error, then refetches the allowance for its date. When the
  /// refetch confirms the limit, the limit notice replaces the form error;
  /// otherwise the refetched allowance, which contradicts the server's
  /// refusal, is dropped again so no allowance line shows.
  Future<void> _handleTooManyCommunities(ApiException error) async {
    setState(() {
      _isSubmitting = false;
      _allowance = null;
      _formError = ErrorMessage.createCommunity(error);
    });
    if (await _loadAllowance() == null || !mounted) {
      return;
    }
    setState(() {
      if (_isAtLimit) {
        _formError = null;
      } else {
        _allowance = null;
      }
    });
  }

  void _handleFailure(
    ApiException error, {
    required Object? sessionKey,
    required String submittedName,
  }) {
    final message = ErrorMessage.createCommunity(error);
    switch (error.errorCode) {
      case ErrorMessage.communityCreationRestrictedCode:
        context.read<ViewerAuthorityProvider>().markCommunityCreationRestricted(
          sessionKey: sessionKey,
        );
        setState(() {
          _isSubmitting = false;
          _isRestricted = true;
        });
      case ErrorMessage.communityNameTakenCode:
        setState(() {
          _isSubmitting = false;
          _takenName = submittedName;
          _checkedName = submittedName;
          _nameAvailability = _NameAvailability.taken;
          _nameError = message;
        });
      default:
        setState(() {
          _isSubmitting = false;
          _formError = message;
        });
    }
  }

  /// Pops when there is a route below; otherwise (deep-linked or restored
  /// entry) goes to the feed instead of failing to pop.
  void _goBack() {
    if (_isSubmitting) {
      return;
    }
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      context.go('/feed');
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Held while a create is in flight, so leaving cannot discard a
      // community the server is creating. Route-relative: a dialog above
      // this route must not count.
      canPop: !_isSubmitting && (ModalRoute.canPopOf(context) ?? false),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !mounted || _isSubmitting) {
          return;
        }
        if (!(ModalRoute.canPopOf(context) ?? false)) {
          context.go('/feed');
        }
      },
      child: _buildScaffold(),
    );
  }

  Widget _buildScaffold() {
    final palette = context.palette;
    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: AppBar(
        backgroundColor: palette.canvas,
        surfaceTintColor: Colors.transparent,
        foregroundColor: palette.textPrimary,
        leading: IconButton(
          icon: const BackIcon(),
          tooltip: 'Back',
          onPressed: _isSubmitting ? null : _goBack,
        ),
        title: const Text('Create a community'),
      ),
      body: SafeArea(
        top: false,
        child: _isRestricted
            ? _RestrictedNotice(onBack: _goBack)
            : _buildForm(),
      ),
    );
  }

  /// The allowance line or limit notice shown above the Create button, or
  /// null when the allowance carries no limit.
  Widget? _buildAllowance() {
    final palette = context.palette;
    final limit = _allowance?.limit;
    final remaining = _allowance?.remaining;
    if (limit == null || remaining == null) {
      return null;
    }
    if (remaining > 0) {
      final noun = remaining == 1 ? 'community' : 'communities';
      return Text(
        'You can create $remaining more $noun this week.',
        style: TextStyle(fontSize: 14, color: palette.textSecondary),
      );
    }
    final limitNoun = limit == 1 ? 'community' : 'communities';
    var message = "You've reached the limit of $limit new $limitNoun per week.";
    if (_allowance?.nextAvailableAt?.toLocal() case final local?) {
      final localizations = MaterialLocalizations.of(context);
      final date = localizations.formatMediumDate(local);
      final time = localizations.formatTimeOfDay(
        TimeOfDay.fromDateTime(local),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );
      message += ' You can create another on $date at $time.';
    }
    return _LimitNotice(message: message);
  }

  Widget? _buildNameSuffixIcon() {
    final palette = context.palette;
    final normalized = CommunityNameValidator.normalize(_nameController.text);
    if (normalized.isEmpty) {
      return null;
    }
    if (_isNameTaken) {
      // The field's errorText already announces the taken message.
      return ExcludeSemantics(
        child: Icon(
          Icons.close,
          key: const ValueKey('create-community-name-taken'),
          color: palette.error,
          size: 20,
        ),
      );
    }
    if (_nameError == null &&
        _checkedName == normalized &&
        _nameAvailability == _NameAvailability.available) {
      return Semantics(
        liveRegion: true,
        label: 'That name is available.',
        child: Icon(
          Icons.check,
          key: const ValueKey('create-community-name-available'),
          color: palette.success,
          size: 20,
        ),
      );
    }
    return null;
  }

  Widget _buildForm() {
    final palette = context.palette;
    final canSubmit =
        _isFormComplete && !_isSubmitting && !_isAtLimit && !_isNameTaken;
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            "Start a place for people to share and discuss a topic. You'll "
            'be its owner.',
            style: TextStyle(fontSize: 14, color: palette.textSecondary),
          ),
          const SizedBox(height: 24),
          AdminTextField(
            controller: _nameController,
            label: 'Name',
            hint: 'worldnews',
            errorText: _nameError,
            suffixIcon: _buildNameSuffixIcon(),
            maxLength: CommunityNameValidator.maxLength,
            enabled: !_isSubmitting,
            autocorrect: false,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 8),
          _AddressPreview(address: _addressPreview),
          const SizedBox(height: 20),
          AdminTextField(
            controller: _displayNameController,
            label: 'Display name',
            hint: 'World News',
            helperText: 'Shown at the top of the community.',
            maxLength: kCommunityDisplayNameMaxLength,
            enabled: !_isSubmitting,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 12),
          AdminTextField(
            controller: _descriptionController,
            label: 'Description',
            hint: 'Global news and current events from around the world',
            helperText: 'What the community is about.',
            maxLines: 4,
            maxLength: kCommunityDescriptionMaxLength,
            enabled: !_isSubmitting,
          ),
          if (_formError case final error?) ...[
            const SizedBox(height: 16),
            _FormError(message: error),
          ],
          if (_buildAllowance() case final allowance?) ...[
            const SizedBox(height: 16),
            allowance,
          ],
          const SizedBox(height: 24),
          ElevatedButton(
            onPressed: canSubmit ? _submit : null,
            style: ElevatedButton.styleFrom(
              backgroundColor: palette.accent,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              disabledBackgroundColor: palette.surface,
            ),
            child: _isSubmitting
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  )
                : const Text(
                    'Create community',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
          ),
        ],
      ),
    );
  }
}

/// The `!name@instance` address the name field will produce.
class _AddressPreview extends StatelessWidget {
  const _AddressPreview({required this.address});

  final String address;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      label: 'Community address $address',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: palette.recessed,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: palette.border),
        ),
        child: Row(
          children: [
            Icon(Icons.link, color: palette.textSecondary, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                address,
                style: TextStyle(
                  color: palette.community,
                  fontWeight: FontWeight.w500,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// An error from the server that is not about one field.
class _FormError extends StatelessWidget {
  const _FormError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.error.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.error.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, color: palette.error, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: palette.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

/// The per-account creation limit is used up; Create stays disabled.
class _LimitNotice extends StatelessWidget {
  const _LimitNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.recessed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            color: palette.textSecondary,
            size: 20,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: palette.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown in place of the form once the server refuses this viewer with
/// `CommunityCreationRestricted`.
class _RestrictedNotice extends StatelessWidget {
  const _RestrictedNotice({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.lock_outline,
            size: 40,
            color: palette.textSecondary,
          ),
          const SizedBox(height: 16),
          Text(
            ErrorMessage.communityCreationRestrictedMessage,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: palette.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 24),
          OutlinedButton(
            onPressed: onBack,
            style: OutlinedButton.styleFrom(
              foregroundColor: palette.textPrimary,
              side: BorderSide(color: palette.border),
            ),
            child: const Text('Back to communities'),
          ),
        ],
      ),
    );
  }
}
