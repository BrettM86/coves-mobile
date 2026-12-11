import 'package:flutter/material.dart';

import '../models/community.dart';
import '../theme/coves_palette.dart';
import '../utils/community_handle_utils.dart';
import '../utils/display_utils.dart';
import '../utils/url_launcher.dart';
import '../utils/url_policy.dart';
import 'community_avatar.dart';
import 'community_role_badge.dart';
import 'community_software_logo.dart';

/// Community header widget displaying banner, avatar, and community info
///
/// Layout matches the profile header design pattern:
/// - Full-width generated gradient banner with geometric pattern overlay
/// - Circular avatar with shadow
/// - Community name, handle, and description
/// - Stats row showing subscriber/member counts, and a "View on `host`"
///   button for bridged communities
class CommunityHeader extends StatelessWidget {
  const CommunityHeader({required this.community, this.viewerRole, super.key});

  final CommunityView? community;

  /// The viewer's role, shown as a badge beside the name; null for none.
  final CommunityRole? viewerRole;

  static const double bannerHeight = 150;

  /// `!name@origin` when resolvable, else the raw handle; null (no line
  /// rendered) when the community is still loading or has neither.
  String? _handleLabel() {
    final c = community;
    if (c == null) {
      return null;
    }
    final resolved = CommunityHandleUtils.resolveDisplayHandle(
      name: c.name,
      origin: c.origin,
      handle: c.handle,
    );
    if (resolved != null) {
      return resolved.toString();
    }
    final handle = c.handle;
    return (handle == null || handle.isEmpty) ? null : handle;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isIOS = Theme.of(context).platform == TargetPlatform.iOS;

    return Stack(
      children: [
        // Decorative banner pattern
        _buildDefaultBanner(),
        // Gradient overlay for text readability
        Positioned.fill(
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  palette.canvas.withValues(alpha: isIOS ? 0.6 : 0.3),
                  palette.canvas,
                ],
                stops: isIOS ? const [0.0, 0.25, 0.55] : const [0.0, 0.5, 1.0],
              ),
            ),
          ),
        ),
        // Community content
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.only(top: kToolbarHeight),
            child: UnconstrainedBox(
              clipBehavior: Clip.hardEdge,
              alignment: Alignment.topLeft,
              constrainedAxis: Axis.horizontal,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Avatar and name row
                  _buildAvatarAndNameRow(palette),
                  // Description
                  if (community?.description != null &&
                      community!.description!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        community!.description!,
                        style: TextStyle(
                          fontSize: 14,
                          color: palette.textPrimary,
                          height: 1.4,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                  // Stats row
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: _buildStatsRow(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDefaultBanner() {
    // Use hash-based color matching the fallback avatar
    final name = community?.name ?? '';
    final baseColor = DisplayUtils.getFallbackColor(name);
    // Generate a secondary accent by shifting the hash
    final secondaryColor = DisplayUtils.getFallbackColor('${name}alt');

    return Stack(
      children: [
        // Base gradient with two-tone effect
        Container(
          height: bannerHeight,
          width: double.infinity,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                baseColor.withValues(alpha: 0.6),
                secondaryColor.withValues(alpha: 0.3),
                baseColor.withValues(alpha: 0.2),
              ],
              stops: const [0.0, 0.5, 1.0],
            ),
          ),
        ),
        // Subtle circle pattern overlay for texture
        SizedBox(
          height: bannerHeight,
          width: double.infinity,
          child: CustomPaint(
            painter: _BannerPatternPainter(
              color: Colors.white.withValues(alpha: 0.04),
              seed: name.hashCode,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAvatarAndNameRow(CovesPalette palette) {
    const avatarSize = 80.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Circular avatar (matches profile style)
          Container(
            width: avatarSize,
            height: avatarSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: palette.canvas, width: 3),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.3),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                  spreadRadius: 1,
                ),
              ],
            ),
            child: CommunityAvatar(
              name: community?.name ?? '',
              avatarUrl: community?.avatar,
              size: avatarSize - 6,
              showLoadingIndicator: true,
            ),
          ),
          const SizedBox(width: 12),
          // Name and handle column
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 4),
                // Display name, then the viewer's role badge
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        community?.displayName ??
                            community?.name ??
                            'Loading...',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: palette.textPrimary,
                          letterSpacing: -0.3,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (CommunityRoleBadge.labelFor(viewerRole) != null) ...[
                      const SizedBox(width: 8),
                      CommunityRoleBadge(role: viewerRole),
                    ],
                  ],
                ),
                // Handle
                if (_handleLabel() case final label?) ...[
                  const SizedBox(height: 2),
                  // The handle ellipsizes before the logo is squeezed out.
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 14,
                            color: palette.link,
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      CommunitySoftwareLogo(
                        software: community?.originSoftware,
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatsRow() {
    final originUrl = community?.originUrl;
    final originHost = isAllowedWebUrl(originUrl)
        ? Uri.parse(originUrl!).host
        : null;
    final stats = Wrap(
      spacing: 16,
      runSpacing: 8,
      children: [
        if (community?.subscriberCount != null)
          _StatItem(label: 'Subscribers', value: community!.subscriberCount!),
        if (community?.memberCount != null)
          _StatItem(label: 'Members', value: community!.memberCount!),
      ],
    );
    if (originHost == null) {
      return stats;
    }
    // The counts take the width they need, leaving the button at least
    // room for a shortened label and its logo; the button gets the rest,
    // where a long host ellipsizes.
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: constraints.maxWidth - _minimumViewOnButtonWidth,
            ),
            child: stats,
          ),
          Flexible(
            child: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: _ViewOnOriginButton(
                originUrl: originUrl!,
                host: originHost,
                software: community?.originSoftware,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The narrowest the View on button gets beside the counts: a shortened
/// label, the logo, its padding and the gap before it.
const double _minimumViewOnButtonWidth = 96;

/// Opens a bridged community's page on its origin instance in the external
/// browser, labelled with the instance host and its software logo.
class _ViewOnOriginButton extends StatelessWidget {
  const _ViewOnOriginButton({
    required this.originUrl,
    required this.host,
    required this.software,
  });

  /// An http(s) URL with a host, as checked by `isAllowedWebUrl`.
  final String originUrl;
  final String host;
  final String? software;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Semantics(
      button: true,
      link: true,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: () =>
              UrlLauncher.launchExternalUrl(originUrl, context: context),
          borderRadius: BorderRadius.circular(14),
          child: Container(
            constraints: const BoxConstraints(minHeight: 26),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: palette.textSecondary.withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    'View on $host',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: palette.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                CommunitySoftwareLogo(software: software, size: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints a subtle geometric pattern on community banners for differentiation.
///
/// Uses the community name hash as a seed to produce different circle layouts
/// per community, making each banner visually distinct.
class _BannerPatternPainter extends CustomPainter {
  _BannerPatternPainter({required this.color, required this.seed});

  final Color color;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 1 || size.height < 1) {
      return;
    }

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    // Generate deterministic circle positions from seed
    final rng = seed.abs();
    final circleCount = 5 + (rng % 4);

    for (var i = 0; i < circleCount; i++) {
      final hash = (rng * (i + 1) * 7919) % 10000;
      final x = (hash % size.width.toInt()).toDouble();
      final y = (hash ~/ 3 % size.height.toInt()).toDouble();
      final r = 20.0 + (hash % 60);
      canvas.drawCircle(Offset(x, y), r, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _BannerPatternPainter oldDelegate) {
    return oldDelegate.seed != seed || oldDelegate.color != color;
  }
}

/// Stats item showing label and value (matches profile pattern)
class _StatItem extends StatelessWidget {
  const _StatItem({required this.label, required this.value});

  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final valueText = DisplayUtils.formatCount(value);

    return RichText(
      text: TextSpan(
        children: [
          TextSpan(
            text: valueText,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: palette.textPrimary,
            ),
          ),
          TextSpan(
            text: ' $label',
            style: TextStyle(fontSize: 14, color: palette.textSecondary),
          ),
        ],
      ),
    );
  }
}
