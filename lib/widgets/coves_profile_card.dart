import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/coves_palette.dart';
import 'user_avatar.dart';

/// Editable slots on [CovesProfileCard].
enum ProfileCardField { banner, avatar, displayName, bio }

/// Preview and interactive profile card used in the welcome / first-sign-in
/// flow, matching the web client's `CovesProfileCard`.
class CovesProfileCard extends StatelessWidget {
  const CovesProfileCard({
    required this.label,
    required this.did,
    this.handle,
    this.accountAvatarUrl,
    this.avatarBytes,
    this.bannerUrl,
    this.bannerBytes,
    this.displayName,
    this.bio,
    this.activeField,
    this.onPick,
    this.showEmptyBio = false,
    super.key,
  });

  final String label;
  final String did;
  final String? handle;
  final String? accountAvatarUrl;
  final Uint8List? avatarBytes;
  final String? bannerUrl;
  final Uint8List? bannerBytes;
  final String? displayName;
  final String? bio;
  final ProfileCardField? activeField;
  final ValueChanged<ProfileCardField>? onPick;
  final bool showEmptyBio;

  bool get _interactive => onPick != null;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final trimmedName = displayName?.trim() ?? '';
    final trimmedBio = bio?.trim() ?? '';
    final handleText = (handle != null && handle!.isNotEmpty)
        ? '@$handle'
        : null;
    final cardBg = palette.surface;
    const bannerHeight = 84.0;
    const avatarSize = 64.0;
    const avatarOverlap = 32.0;

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.border, width: 1.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Label strip with Coves mascot
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                SvgPicture.asset(
                  'assets/logo/lil_dude.svg',
                  width: 18,
                  height: 18,
                  excludeFromSemantics: true,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Banner + overlapping Avatar
          SizedBox(
            height: bannerHeight + avatarOverlap,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: bannerHeight,
                  child: _buildBannerSlot(palette),
                ),
                Positioned(
                  left: 12,
                  top: bannerHeight - avatarOverlap,
                  child: _buildAvatarSlot(palette, cardBg, avatarSize),
                ),
              ],
            ),
          ),

          // Display name + @handle + Bio
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildDisplayNameSlot(palette, trimmedName, handleText),
                if (handleText != null &&
                    (trimmedName.isNotEmpty || _interactive))
                  Padding(
                    padding: const EdgeInsets.only(top: 2, left: 2),
                    child: Text(
                      handleText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.textSecondary,
                        fontSize: 14,
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                _buildBioSlot(palette, trimmedBio),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBannerSlot(CovesPalette palette) {
    final hasBanner = bannerBytes != null || (bannerUrl?.isNotEmpty ?? false);
    final isActive = activeField == ProfileCardField.banner;

    Widget content;
    if (bannerBytes != null) {
      content = Image.memory(bannerBytes!, fit: BoxFit.cover);
    } else if (bannerUrl != null && bannerUrl!.isNotEmpty) {
      content = CachedNetworkImage(
        imageUrl: bannerUrl!,
        fit: BoxFit.cover,
        errorWidget: (_, _, _) => _defaultBanner(palette),
      );
    } else {
      content = _defaultBanner(palette);
    }

    content = Stack(
      fit: StackFit.expand,
      children: [
        content,
        if (_interactive)
          Positioned(
            right: 8,
            bottom: 8,
            child: _imageBadge(palette, existing: hasBanner),
          ),
        if (isActive)
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: palette.accent, width: 2),
              ),
            ),
          ),
      ],
    );

    if (!_interactive) {
      return content;
    }
    return Semantics(
      button: true,
      selected: isActive,
      label: hasBanner ? 'Change banner' : 'Add banner',
      child: InkWell(
        key: const Key('profile-card-banner'),
        onTap: () => onPick!(ProfileCardField.banner),
        child: content,
      ),
    );
  }

  Widget _defaultBanner(CovesPalette palette) {
    final seed = (handle ?? did).hashCode.abs();
    final start = seed.isEven ? palette.link : palette.accent;
    final end = seed.isEven ? palette.recessed : palette.link;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            start.withValues(alpha: 0.45),
            end.withValues(alpha: 0.35),
            palette.canvas,
          ],
        ),
      ),
    );
  }

  Widget _buildAvatarSlot(CovesPalette palette, Color cardBg, double size) {
    final hasAvatar =
        avatarBytes != null || (accountAvatarUrl?.isNotEmpty ?? false);
    final isActive = activeField == ProfileCardField.avatar;

    Widget avatarWidget;
    if (avatarBytes != null) {
      avatarWidget = ClipOval(
        child: Image.memory(
          avatarBytes!,
          width: size,
          height: size,
          fit: BoxFit.cover,
        ),
      );
    } else {
      avatarWidget = UserAvatar(
        name: handle ?? displayName ?? '',
        did: did,
        size: size,
        avatarUrl: accountAvatarUrl,
      );
    }

    final framed = Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: isActive ? palette.accent : cardBg,
          width: 3,
        ),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          avatarWidget,
          if (_interactive)
            Positioned(
              right: -2,
              bottom: -2,
              child: _imageBadge(palette, existing: hasAvatar),
            ),
        ],
      ),
    );

    if (!_interactive) {
      return framed;
    }
    return Semantics(
      button: true,
      selected: isActive,
      label: hasAvatar ? 'Change avatar' : 'Add avatar',
      child: InkWell(
        key: const Key('profile-card-avatar'),
        customBorder: const CircleBorder(),
        onTap: () => onPick!(ProfileCardField.avatar),
        child: framed,
      ),
    );
  }

  Widget _buildDisplayNameSlot(
    CovesPalette palette,
    String trimmedName,
    String? handleText,
  ) {
    final isActive = activeField == ProfileCardField.displayName;
    Widget child;
    if (trimmedName.isNotEmpty) {
      child = Text(
        trimmedName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: palette.textPrimary,
          fontSize: 19,
          fontWeight: FontWeight.w700,
        ),
      );
    } else if (_interactive) {
      child = _addPrompt(palette, 'Add display name');
    } else if (handleText != null) {
      child = Text(
        handleText,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: palette.textPrimary,
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      );
    } else {
      child = const SizedBox.shrink();
    }

    if (!_interactive) {
      return child;
    }
    return Semantics(
      button: true,
      selected: isActive,
      label: trimmedName.isNotEmpty
          ? 'Edit display name: $trimmedName'
          : 'Add display name',
      child: InkWell(
        key: const Key('profile-card-display-name'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => onPick!(ProfileCardField.displayName),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: isActive
                ? Border.all(color: palette.accent, width: 1.5)
                : null,
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _buildBioSlot(CovesPalette palette, String trimmedBio) {
    final isActive = activeField == ProfileCardField.bio;
    Widget child;
    if (trimmedBio.isNotEmpty) {
      final collapsed = trimmedBio.replaceAll(RegExp(r'\n{2,}'), '\n');
      child = Text(
        collapsed,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: palette.textPrimary,
          fontSize: 14,
          height: 1.35,
        ),
      );
    } else if (_interactive) {
      child = _addPrompt(palette, 'Add bio');
    } else if (showEmptyBio) {
      child = Text(
        'No bio yet',
        style: TextStyle(color: palette.textMeta, fontSize: 14),
      );
    } else {
      child = const SizedBox.shrink();
    }

    if (!_interactive) {
      return child;
    }
    return Semantics(
      button: true,
      selected: isActive,
      label: trimmedBio.isNotEmpty ? 'Edit bio: $trimmedBio' : 'Add bio',
      child: InkWell(
        key: const Key('profile-card-bio'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => onPick!(ProfileCardField.bio),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: isActive
                ? Border.all(color: palette.accent, width: 1.5)
                : null,
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _addPrompt(CovesPalette palette, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.add, size: 16, color: palette.textSecondary),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(
            color: palette.textSecondary,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _imageBadge(CovesPalette palette, {required bool existing}) {
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: palette.textPrimary,
        shape: BoxShape.circle,
        border: Border.all(color: palette.canvas, width: 1.5),
      ),
      child: Icon(
        existing ? Icons.edit : Icons.add,
        size: 12,
        color: palette.canvas,
      ),
    );
  }
}
