import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../constants/app_colors.dart';
import '../../providers/viewer_authority_provider.dart';
import '../../widgets/icons/app_icons.dart';
import 'communities_discovery_screen.dart';

/// Communities tab: the discovery layout with search, for everyone.
///
/// The header offers "Create community" to every signed-in viewer (the
/// server refuses it on an admin-only instance, and the screen explains
/// that), and the admin tools to instance admins. Both read
/// [ViewerAuthorityProvider].
class CommunitiesScreen extends StatelessWidget {
  const CommunitiesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final authority = context.watch<ViewerAuthorityProvider>();

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
        foregroundColor: Colors.white,
        automaticallyImplyLeading: false,
        title: Row(
          children: [
            AppIcon.communities(size: 22, color: AppColors.coral),
            const SizedBox(width: 10),
            const Text(
              'Communities',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
          ],
        ),
        actions: [
          if (authority.isInstanceAdmin)
            IconButton(
              icon: const Icon(Icons.admin_panel_settings_outlined),
              tooltip: 'Admin tools',
              onPressed: () => context.push('/admin/communities'),
            ),
          if (authority.canCreateCommunity)
            IconButton(
              icon: const Icon(Icons.add),
              tooltip: 'Create community',
              onPressed: () => context.push('/communities/create'),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: const CommunitiesDiscoveryScreen(),
    );
  }
}
