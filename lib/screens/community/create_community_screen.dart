import 'dart:developer' as developer;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../config/environment_config.dart';
import '../../constants/app_colors.dart';
import '../../models/community.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../services/api_exceptions.dart';
import '../../services/coves_api_service.dart';
import '../../utils/community_handle_utils.dart';
import '../../utils/community_name_validator.dart';
import '../../utils/error_messages.dart';
import '../../widgets/admin_text_field.dart';
import '../../widgets/icons/back_icon.dart';

/// Longest display name the create lexicon accepts, in graphemes.
const int kCommunityDisplayNameMaxLength = 128;

/// Longest description the create lexicon accepts, in graphemes.
const int kCommunityDescriptionMaxLength = 1000;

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
  const CreateCommunityScreen({super.key});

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

  /// Each field's text as last seen, so a cursor move or selection change
  /// (which also notifies the controller) is not mistaken for an edit.
  final Map<TextEditingController, String> _lastText = {};

  @override
  void initState() {
    super.initState();
    for (final controller in _controllers) {
      _lastText[controller] = controller.text;
      controller.addListener(() => _onControllerChanged(controller));
    }
  }

  @override
  void dispose() {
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

  bool get _isFormComplete =>
      _nameController.text.trim().isNotEmpty &&
      _displayNameController.text.trim().isNotEmpty &&
      _descriptionController.text.trim().isNotEmpty;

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
    setState(() {
      // A name error describes the name as it was; editing clears it, as
      // does any edit after a failed submit.
      _nameError = null;
      _formError = null;
    });
  }

  Future<void> _submit() async {
    if (!_isFormComplete || _isSubmitting) {
      return;
    }
    final nameError = CommunityNameValidator.validate(_nameController.text);
    if (nameError != null) {
      setState(() => _nameError = nameError);
      return;
    }

    FocusScope.of(context).unfocus();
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
      _handleFailure(e, sessionKey: sessionKey);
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

  void _handleFailure(ApiException error, {required Object? sessionKey}) {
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
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
        foregroundColor: Colors.white,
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

  Widget _buildForm() {
    final canSubmit = _isFormComplete && !_isSubmitting;
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            "Start a place for people to share and discuss a topic. You'll "
            'be its owner.',
            style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 24),
          AdminTextField(
            controller: _nameController,
            label: 'Name',
            hint: 'worldnews',
            helperText:
                "Lowercase letters, numbers and hyphens. Can't be changed "
                'later.',
            errorText: _nameError,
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
          const SizedBox(height: 24),
          ElevatedButton(
            onPressed: canSubmit ? _submit : null,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              disabledBackgroundColor: AppColors.backgroundSecondary,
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
    return Semantics(
      label: 'Community address $address',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.insetSurface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.insetBorder),
        ),
        child: Row(
          children: [
            const Icon(Icons.link, color: AppColors.textSecondary, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                address,
                style: const TextStyle(
                  color: AppColors.communityName,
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
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline, color: AppColors.error, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(color: AppColors.textPrimary),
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
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.lock_outline,
            size: 40,
            color: AppColors.textSecondary,
          ),
          const SizedBox(height: 16),
          const Text(
            ErrorMessage.communityCreationRestrictedMessage,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 24),
          OutlinedButton(
            onPressed: onBack,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.textPrimary,
              side: const BorderSide(color: AppColors.border),
            ),
            child: const Text('Back to communities'),
          ),
        ],
      ),
    );
  }
}
