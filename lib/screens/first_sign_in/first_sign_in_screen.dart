import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants/app_colors.dart';
import '../../providers/auth_provider.dart';
import '../../providers/bluesky_profile_import_offer_provider.dart';
import '../../providers/email_verification_controller.dart';
import '../../providers/first_sign_in_provider.dart';
import '../../services/coves_api_service.dart';
import '../../services/own_profile_refresher.dart';
import '../../services/profile_cache.dart';
import '../../utils/default_avatar.dart';
import '../../utils/error_messages.dart';
import '../../utils/image_crop_utils.dart';
import '../../utils/image_picker_utils.dart';
import '../../widgets/avatar_preset_picker.dart';
import '../../widgets/coves_profile_card.dart';
import '../../widgets/email_verification_step.dart';
import '../../widgets/image_source_picker.dart';
import '../home/edit_profile_screen.dart'
    show kBioMaxLength, kDisplayNameMaxLength;

enum _FirstSignInStep { email, welcome, profile }

/// The first-sign-in flow: verify email (when [flow] includes it), a welcome
/// card showing the new account's profile, and an interactive profile
/// customization step (avatar preset or upload, banner, display name, bio).
/// Save, Do this later (welcome and profile steps), Discard changes, close and
/// system back finish the flow and pop the screen; the email step's Do this
/// later moves on to the welcome card. A route removed any other way finishes
/// the flow when it is disposed, or after an in-flight profile save settles.
class FirstSignInScreen extends StatefulWidget {
  const FirstSignInScreen({
    required this.flow,
    this.imported,
    this.onProfileSaved,
    super.key,
  });

  final FirstSignInFlowRequest flow;

  /// Profile fields imported from Bluesky just before this flow, shown on the
  /// welcome and customize cards.
  final ImportedBlueskyProfilePreview? imported;

  /// Called after a profile save lands, before the flow finishes.
  final VoidCallback? onProfileSaved;

  @override
  State<FirstSignInScreen> createState() => _FirstSignInScreenState();
}

class _FirstSignInScreenState extends State<FirstSignInScreen> {
  late final FirstSignInProvider _firstSignIn;
  late final CovesApiService _apiService;
  late final DefaultAvatar _assignedAvatar;
  EmailVerificationController? _emailController;
  late _FirstSignInStep _step;
  ProfileCardField _activeField = ProfileCardField.avatar;

  final _displayNameController = TextEditingController();
  final _bioController = TextEditingController();

  /// The name and bio the editors started from: the saved profile, else what
  /// was imported from Bluesky. Set when the profile step first opens.
  String? _startingDisplayName;
  String? _startingBio;
  final _displayNameFocus = FocusNode();
  final _bioFocus = FocusNode();

  late String _avatarSlug;
  late Color _avatarTint;
  Uint8List? _avatarBytes;
  String? _avatarMimeType;
  Uint8List? _bannerBytes;
  String? _bannerMimeType;

  bool _saving = false;
  bool _finishing = false;
  String? _saveError;
  String? _imageError;

  @override
  void initState() {
    super.initState();
    _firstSignIn = context.read<FirstSignInProvider>();
    _apiService = context.read<CovesApiService>();
    _assignedAvatar = DefaultAvatar.forDid(widget.flow.did);
    _avatarSlug = _assignedAvatar.slug;
    _avatarTint = _assignedAvatar.tint;
    _step = widget.flow.includeEmailStep
        ? _FirstSignInStep.email
        : _FirstSignInStep.welcome;
    if (widget.flow.includeEmailStep) {
      _emailController = EmailVerificationController(
        request: _apiService.requestEmailVerification,
        confirm: _apiService.confirmEmailVerification,
        onVerified: _onEmailVerified,
      );
    }
  }

  @override
  void dispose() {
    // An in-flight save finishes the flow itself once it settles.
    if (!_finishing && !_saving) {
      unawaited(_firstSignIn.finishFlow(widget.flow));
    }
    _emailController?.dispose();
    _displayNameController.dispose();
    _bioController.dispose();
    _displayNameFocus.dispose();
    _bioFocus.dispose();
    super.dispose();
  }

  bool get _busy => _saving || _finishing;

  bool get _displayNameChanged =>
      _displayNameController.text.trim() != (_startingDisplayName ?? '').trim();

  bool get _bioChanged =>
      _bioController.text.trim() != (_startingBio ?? '').trim();

  bool get _hasEdits =>
      _displayNameChanged ||
      _bioChanged ||
      _avatarBytes != null ||
      _bannerBytes != null;

  void _onEmailVerified() {
    _firstSignIn.markEmailVerified(widget.flow.did);
    // A confirmation can land after Do this later moved on; only advance
    // from the email step itself.
    if (_step == _FirstSignInStep.email) {
      _showWelcomeStep();
    }
  }

  void _showWelcomeStep() {
    if (mounted) {
      setState(() => _step = _FirstSignInStep.welcome);
    }
  }

  void _showProfileStep() {
    if (!mounted) {
      return;
    }
    if (_startingDisplayName == null) {
      final cached = context.read<ProfileCache>().get(widget.flow.did);
      final imported = widget.imported;
      _startingDisplayName = cached?.displayName ?? imported?.displayName ?? '';
      _startingBio = cached?.bio ?? imported?.bio ?? '';
      _displayNameController.text = _startingDisplayName!;
      _bioController.text = _startingBio!;
    }
    setState(() => _step = _FirstSignInStep.profile);
  }

  void _pickSlot(ProfileCardField field) {
    if (_busy) {
      return;
    }
    setState(() => _activeField = field);
    if (field == ProfileCardField.displayName) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _displayNameFocus.requestFocus();
        }
      });
    } else if (field == ProfileCardField.bio) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _bioFocus.requestFocus();
        }
      });
    } else {
      FocusScope.of(context).unfocus();
    }
  }

  /// Tells the server the flow is done, then removes this screen's route,
  /// leaving any route pushed above it in place.
  Future<void> _finish() async {
    if (_finishing) {
      return;
    }
    setState(() => _finishing = true);
    await _firstSignIn.finishFlow(widget.flow);
    if (!mounted) {
      return;
    }
    final route = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    if (route == null || route.isCurrent) {
      navigator.pop();
    } else if (route.isActive) {
      navigator.removeRoute(route);
    }
  }

  Future<void> _save() async {
    if (_busy) {
      return;
    }
    // Only changed fields are sent; an emptied field is sent as empty so it
    // clears the saved or imported value.
    final displayName = _displayNameChanged
        ? _displayNameController.text.trim()
        : null;
    final bio = _bioChanged ? _bioController.text.trim() : null;
    final avatarBytes = _avatarBytes;
    final avatarMimeType = _avatarMimeType;
    final bannerBytes = _bannerBytes;
    final bannerMimeType = _bannerMimeType;
    if (displayName == null &&
        bio == null &&
        avatarBytes == null &&
        bannerBytes == null) {
      await _finish();
      return;
    }
    final profileCache = context.read<ProfileCache>();
    final authProvider = context.read<AuthProvider>();
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await _apiService.updateProfile(
        displayName: displayName,
        bio: bio,
        avatarBytes: avatarBytes,
        avatarMimeType: avatarMimeType,
        bannerBytes: bannerBytes,
        bannerMimeType: bannerMimeType,
      );
    } on Exception catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = ErrorMessage.updateProfile(e);
        });
      } else {
        await _firstSignIn.finishFlow(widget.flow);
      }
      return;
    }
    if (authProvider.did == widget.flow.did) {
      try {
        await refreshOwnProfile(
          apiService: _apiService,
          cache: profileCache,
          did: widget.flow.did,
        );
      } on Exception {
        // The update landed; profile screens catch up on their next load.
      }
      widget.onProfileSaved?.call();
    }
    if (!mounted) {
      await _firstSignIn.finishFlow(widget.flow);
      return;
    }
    setState(() => _saving = false);
    await _finish();
  }

  Future<void> _choosePresetAvatar() async {
    if (_busy) {
      return;
    }
    final result = await AvatarPresetPicker.show(
      context,
      initialSlug: _avatarSlug,
      initialTint: _avatarTint,
    );
    if (result != null && mounted) {
      setState(() {
        _avatarSlug = result.slug;
        _avatarTint = result.tint;
        _avatarBytes = result.bytes;
        _avatarMimeType = 'image/png';
        _imageError = null;
      });
    }
  }

  Future<void> _pickAvatar() async {
    final source = await ImageSourcePicker.show(context);
    if (source == null) {
      return;
    }
    try {
      final picked = await ImageCropUtils.pickAndCropImage(source: source);
      if (picked != null && mounted) {
        setState(() {
          _avatarBytes = picked.bytes;
          _avatarMimeType = picked.mimeType;
          _imageError = null;
        });
      }
    } on ImageValidationException catch (e) {
      _showImageError(e.message);
    } on Exception {
      _showImageError("Couldn't use that image. Try another.");
    }
  }

  Future<void> _pickBanner() async {
    final source = await ImageSourcePicker.show(context);
    if (source == null) {
      return;
    }
    try {
      final picked = await ImageCropUtils.pickAndCropImage(
        source: source,
        constraints: ImageConstraints.banner,
        cropConfig: CropConfig.banner,
      );
      if (picked != null && mounted) {
        setState(() {
          _bannerBytes = picked.bytes;
          _bannerMimeType = picked.mimeType;
          _imageError = null;
        });
      }
    } on ImageValidationException catch (e) {
      _showImageError(e.message);
    } on Exception {
      _showImageError("Couldn't use that image. Try another.");
    }
  }

  /// Shows an image-picking error inside the dialog: a SnackBar would land
  /// in the shell's Scaffold, behind the dialog and its barrier.
  void _showImageError(String message) {
    if (mounted) {
      setState(() => _imageError = message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final emailController = _emailController;
    final title = _step == _FirstSignInStep.profile
        ? 'Customize profile'
        : 'You’re signed in';
    final maxHeight = MediaQuery.sizeOf(context).height * 0.86;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) {
          unawaited(_finish());
        }
      },
      child: Dialog(
        key: const Key('first-sign-in-screen'),
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AppColors.border),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 440, maxHeight: maxHeight),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: () => FocusScope.of(context).unfocus(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 8, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        key: const Key('first-sign-in-close'),
                        icon: const Icon(
                          Icons.close,
                          color: AppColors.textSecondary,
                        ),
                        tooltip: 'Close',
                        onPressed: _busy ? null : _finish,
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                    child: switch (_step) {
                      _FirstSignInStep.email when emailController != null =>
                        _buildEmailStep(emailController),
                      _FirstSignInStep.profile => _buildProfileStep(),
                      _ => _buildWelcomeStep(),
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmailStep(EmailVerificationController emailController) {
    // EmailVerificationCodeStep shows why to verify itself.
    return EmailVerificationCodeStep(
      controller: emailController,
      footer: TextButton(
        key: const Key('first-sign-in-email-skip'),
        onPressed: _showWelcomeStep,
        child: const Text('Do this later'),
      ),
    );
  }

  Widget _buildWelcomeStep() {
    final authProvider = context.watch<AuthProvider>();
    final cached = context.read<ProfileCache>().get(widget.flow.did);
    final imported = widget.imported;
    return Column(
      key: const Key('first-sign-in-welcome-step'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Add to your profile now, or edit it later in Settings.',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 14),
        ),
        const SizedBox(height: 16),
        CovesProfileCard(
          key: const Key('first-sign-in-welcome-card'),
          label: 'Your profile',
          did: widget.flow.did,
          handle: authProvider.handle,
          accountAvatarUrl: cached?.avatar ?? imported?.avatarUrl,
          bannerUrl: cached?.banner ?? imported?.bannerUrl,
          displayName: cached?.displayName ?? imported?.displayName,
          bio: cached?.bio ?? imported?.bio,
          showEmptyBio: true,
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                key: const Key('first-sign-in-later'),
                onPressed: _busy ? null : _finish,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  shape: const StadiumBorder(),
                ),
                child: const Text('Do this later', textAlign: TextAlign.center),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                key: const Key('first-sign-in-customize'),
                onPressed: _busy ? null : _showProfileStep,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  shape: const StadiumBorder(),
                ),
                child: const Text('Customize', textAlign: TextAlign.center),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildProfileStep() {
    final authProvider = context.watch<AuthProvider>();
    final cached = context.read<ProfileCache>().get(widget.flow.did);
    final imported = widget.imported;
    final saveError = _saveError;
    final imageError = _imageError;
    final typedName = _displayNameController.text.trim();
    final typedBio = _bioController.text.trim();
    return Column(
      key: const Key('first-sign-in-profile-step'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Select your avatar, banner, display name, or bio to edit it.',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 14),
        ),
        const SizedBox(height: 16),
        CovesProfileCard(
          key: const Key('first-sign-in-card'),
          label: 'Your profile',
          did: widget.flow.did,
          handle: authProvider.handle,
          accountAvatarUrl: cached?.avatar ?? imported?.avatarUrl,
          avatarBytes: _avatarBytes,
          bannerUrl: cached?.banner ?? imported?.bannerUrl,
          bannerBytes: _bannerBytes,
          // The editors start from the current values, so they are the
          // preview; an emptied field shows as empty.
          displayName: typedName.isNotEmpty
              ? _displayNameController.text
              : null,
          bio: typedBio.isNotEmpty ? _bioController.text : null,
          activeField: _activeField,
          onPick: _pickSlot,
        ),
        const SizedBox(height: 20),
        _buildActiveEditor(),
        if (imageError != null) ...[
          const SizedBox(height: 12),
          Text(
            imageError,
            key: const Key('first-sign-in-image-error'),
            style: const TextStyle(color: AppColors.error, fontSize: 14),
          ),
        ],
        if (saveError != null) ...[
          const SizedBox(height: 12),
          Text(
            saveError,
            key: const Key('first-sign-in-error'),
            style: const TextStyle(color: AppColors.error, fontSize: 14),
          ),
        ],
        const SizedBox(height: 20),
        Row(
          children: [
            TextButton(
              key: const Key('first-sign-in-skip'),
              onPressed: _busy ? null : _finish,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 48),
                foregroundColor: AppColors.textSecondary,
              ),
              child: Text(_hasEdits ? 'Discard changes' : 'Do this later'),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                key: const Key('first-sign-in-save'),
                onPressed: _busy ? null : _save,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  shape: const StadiumBorder(),
                ),
                child: _saving
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Save profile'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildActiveEditor() {
    return switch (_activeField) {
      ProfileCardField.avatar => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton.icon(
            key: const Key('first-sign-in-choose-avatar'),
            onPressed: _busy ? null : _choosePresetAvatar,
            icon: const Icon(Icons.grid_view_outlined, size: 18),
            label: const Text('Choose an avatar'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              shape: const StadiumBorder(),
            ),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            key: const Key('first-sign-in-avatar'),
            onPressed: _busy ? null : _pickAvatar,
            icon: const Icon(Icons.upload_outlined, size: 18),
            label: const Text('Upload an avatar'),
            style: TextButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              shape: const StadiumBorder(),
              foregroundColor: AppColors.textSecondary,
            ),
          ),
        ],
      ),
      ProfileCardField.displayName => _buildUnderlineField(
        fieldKey: const Key('first-sign-in-display-name'),
        label: 'Display name',
        icon: Icons.person_outline,
        controller: _displayNameController,
        focusNode: _displayNameFocus,
        maxLength: kDisplayNameMaxLength,
      ),
      ProfileCardField.bio => _buildUnderlineField(
        fieldKey: const Key('first-sign-in-bio'),
        label: 'Bio',
        icon: Icons.description_outlined,
        controller: _bioController,
        focusNode: _bioFocus,
        maxLength: kBioMaxLength,
        multiline: true,
      ),
      ProfileCardField.banner => OutlinedButton.icon(
        key: const Key('first-sign-in-banner'),
        onPressed: _busy ? null : _pickBanner,
        icon: const Icon(Icons.upload_outlined, size: 18),
        label: Text(
          _bannerBytes != null ? 'Choose another banner' : 'Choose a banner',
        ),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          shape: const StadiumBorder(),
        ),
      ),
    };
  }

  Widget _buildUnderlineField({
    required Key fieldKey,
    required String label,
    required IconData icon,
    required TextEditingController controller,
    required FocusNode focusNode,
    required int maxLength,
    bool multiline = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Text(
            label,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(height: 4),
        // The visible label above is a separate Text, so name the field
        // itself for screen readers.
        Semantics(
          label: label,
          child: TextField(
            key: fieldKey,
            controller: controller,
            focusNode: focusNode,
            enabled: !_busy,
            maxLength: maxLength,
            minLines: multiline ? 3 : 1,
            maxLines: multiline ? 4 : 1,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(color: AppColors.textPrimary, fontSize: 16),
            decoration: InputDecoration(
              hintText: 'Optional',
              hintStyle: const TextStyle(color: AppColors.textMeta),
              prefixIcon: Icon(icon, size: 20, color: AppColors.textSecondary),
              enabledBorder: const UnderlineInputBorder(
                borderSide: BorderSide(color: AppColors.textMeta),
              ),
              focusedBorder: const UnderlineInputBorder(
                borderSide: BorderSide(color: AppColors.coral, width: 2),
              ),
              counterStyle: const TextStyle(color: AppColors.textSecondary),
            ),
          ),
        ),
      ],
    );
  }
}
