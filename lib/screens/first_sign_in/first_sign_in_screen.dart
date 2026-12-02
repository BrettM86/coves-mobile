import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants/app_colors.dart';
import '../../models/picked_image.dart';
import '../../providers/auth_provider.dart';
import '../../providers/email_verification_controller.dart';
import '../../providers/first_sign_in_provider.dart';
import '../../services/coves_api_service.dart';
import '../../services/own_profile_refresher.dart';
import '../../services/profile_cache.dart';
import '../../utils/error_messages.dart';
import '../../utils/image_crop_utils.dart';
import '../../utils/image_picker_utils.dart';
import '../../widgets/email_verification_step.dart';
import '../../widgets/image_source_picker.dart';
import '../home/edit_profile_screen.dart' show kDisplayNameMaxLength;

/// The first-sign-in flow: verify email (when [flow] includes it), then a
/// display name and avatar. Save, Skip, close and system back all finish
/// the flow and pop the screen; a route removed any other way finishes the
/// flow when it is disposed, or after an in-flight profile save settles.
class FirstSignInScreen extends StatefulWidget {
  const FirstSignInScreen({required this.flow, this.onProfileSaved, super.key});

  final FirstSignInFlowRequest flow;

  /// Called after a profile save lands, before the flow finishes.
  final VoidCallback? onProfileSaved;

  @override
  State<FirstSignInScreen> createState() => _FirstSignInScreenState();
}

class _FirstSignInScreenState extends State<FirstSignInScreen> {
  late final FirstSignInProvider _firstSignIn;
  late final CovesApiService _apiService;
  EmailVerificationController? _emailController;
  late bool _onProfileStep;
  final _displayNameController = TextEditingController();
  PickedImage? _avatar;
  bool _saving = false;
  bool _finishing = false;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    _firstSignIn = context.read<FirstSignInProvider>();
    _apiService = context.read<CovesApiService>();
    _onProfileStep = !widget.flow.includeEmailStep;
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
    super.dispose();
  }

  bool get _busy => _saving || _finishing;

  void _onEmailVerified() {
    _firstSignIn.markEmailVerified(widget.flow.did);
    _showProfileStep();
  }

  void _showProfileStep() {
    if (mounted) {
      setState(() => _onProfileStep = true);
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
    final displayName = _displayNameController.text.trim();
    final avatar = _avatar;
    if (displayName.isEmpty && avatar == null) {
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
        displayName: displayName.isEmpty ? null : displayName,
        avatarBytes: avatar?.bytes,
        avatarMimeType: avatar?.mimeType,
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

  Future<void> _pickAvatar() async {
    final source = await ImageSourcePicker.show(context);
    if (source == null) {
      return;
    }
    try {
      final picked = await ImageCropUtils.pickAndCropImage(source: source);
      if (picked != null && mounted) {
        setState(() => _avatar = picked);
      }
    } on ImageValidationException catch (e) {
      _showSnackBar(e.message);
    } on Exception catch (e) {
      _showSnackBar('Failed to process image: $e');
    }
  }

  void _showSnackBar(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.red.shade700),
    );
  }

  @override
  Widget build(BuildContext context) {
    final emailController = _emailController;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) {
          unawaited(_finish());
        }
      },
      child: Scaffold(
        key: const Key('first-sign-in-screen'),
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          foregroundColor: AppColors.textPrimary,
          title: const Text('Welcome to Coves'),
          leading: IconButton(
            key: const Key('first-sign-in-close'),
            icon: const Icon(Icons.close),
            tooltip: 'Close',
            onPressed: _busy ? null : _finish,
          ),
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: _onProfileStep || emailController == null
                ? _buildProfileStep()
                : EmailVerificationCodeStep(
                    controller: emailController,
                    footer: TextButton(
                      key: const Key('first-sign-in-email-skip'),
                      onPressed: _showProfileStep,
                      child: const Text('Do this later'),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildProfileStep() {
    final avatar = _avatar;
    final saveError = _saveError;
    return Column(
      key: const Key('first-sign-in-profile-step'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: InkWell(
            key: const Key('first-sign-in-avatar'),
            onTap: _busy ? null : _pickAvatar,
            customBorder: const CircleBorder(),
            child: Column(
              children: [
                CircleAvatar(
                  radius: 48,
                  backgroundColor: AppColors.backgroundSecondary,
                  foregroundImage: avatar == null
                      ? null
                      : FileImage(avatar.file),
                  child: avatar == null
                      ? const Icon(
                          Icons.add_a_photo,
                          color: AppColors.textSecondary,
                        )
                      : null,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Choose an avatar',
                  style: TextStyle(color: AppColors.primary),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        TextField(
          key: const Key('first-sign-in-display-name'),
          controller: _displayNameController,
          maxLength: kDisplayNameMaxLength,
          enabled: !_busy,
          style: const TextStyle(color: AppColors.textPrimary),
          decoration: InputDecoration(
            labelText: 'Display name',
            filled: true,
            fillColor: AppColors.backgroundSecondary,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
            counterStyle: const TextStyle(color: AppColors.textSecondary),
          ),
        ),
        if (saveError != null) ...[
          const SizedBox(height: 8),
          Text(saveError, style: const TextStyle(color: AppColors.error)),
        ],
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('first-sign-in-save'),
          onPressed: _busy ? null : _save,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(44),
            shape: const StadiumBorder(),
          ),
          child: _saving
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save'),
        ),
        const SizedBox(height: 8),
        TextButton(
          key: const Key('first-sign-in-skip'),
          onPressed: _busy ? null : _finish,
          child: const Text('Skip'),
        ),
      ],
    );
  }
}
