import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../config/environment_config.dart';
import '../../constants/app_spacing.dart';
import '../../constants/web_client_paths.dart';
import '../../providers/display_preferences_provider.dart';
import '../../providers/notification_preferences_provider.dart';
import '../../services/api_exceptions.dart';
import '../../theme/coves_palette.dart';
import '../../utils/error_messages.dart';
import '../../utils/url_launcher.dart';
import '../../widgets/app_snack_bar.dart';
import '../../widgets/icons/lucide_icon_painter.dart';
import '../../widgets/icons/lucide_paths.dart';
import '../../widgets/loading_error_states.dart';
import '../../widgets/primary_button.dart';

const _sectionRadius = 16.0;
const _rowPadding = AppSpacing.md;
const _rowMinHeight = 60.0;

final _switchTrackOutlineColor = WidgetStateProperty.all<Color>(
  Colors.transparent,
);

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  @override
  void initState() {
    super.initState();
    // Values changed elsewhere since the last open, or a failed load, are
    // fetched again; a queued toggle keeps what is shown.
    context.read<NotificationPreferencesProvider>().reloadOnOpen();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Runs on open and whenever the provider notifies, so a new session
    // loads once while Settings is shown.
    context.read<NotificationPreferencesProvider>().loadIfNeeded();
  }

  void _toggle(
    NotificationPreferencesProvider preferences,
    NotificationPreferenceKey key,
  ) {
    // Captured now so a failure still shows after Settings is closed.
    final messenger = ScaffoldMessenger.of(context);
    preferences.toggle(
      key,
      onFailure: (error) => messenger.showSnackBar(
        appSnackBar(
          error is ApiException && error.errorCode == 'AccountNotIndexed'
              ? 'Your account is still being set up. Try again in a minute.'
              : ErrorMessage.notificationPreferences(error),
          kind: SnackBarKind.error,
        ),
      ),
    );
  }

  Widget _switch(
    CovesPalette palette,
    NotificationPreferencesProvider preferences,
    String label,
    NotificationPreferenceKey key,
  ) => _switchRow(
    palette,
    label,
    value: preferences.valueFor(key),
    onChanged: (_) => _toggle(preferences, key),
  );

  Widget _switchRow(
    CovesPalette palette,
    String label, {
    required bool value,
    required ValueChanged<bool> onChanged,
  }) => SwitchListTile(
    title: Text(
      label,
      style: TextStyle(color: palette.textPrimary, fontSize: 16),
    ),
    value: value,
    onChanged: onChanged,
    contentPadding: const EdgeInsets.symmetric(horizontal: _rowPadding),
    minTileHeight: _rowMinHeight,
    thumbColor: WidgetStateProperty.all<Color>(palette.canvas),
    trackColor: WidgetStateProperty.resolveWith<Color>(
      (states) => states.contains(WidgetState.selected)
          ? palette.accent
          : palette.border,
    ),
    trackOutlineColor: _switchTrackOutlineColor,
  );

  Widget _appearanceRow(
    CovesPalette palette,
    DisplayPreferencesProvider display,
  ) => Padding(
    padding: const EdgeInsets.all(_rowPadding),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Appearance',
          style: TextStyle(color: palette.textPrimary, fontSize: 16),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<ThemeMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment<ThemeMode>(
                value: ThemeMode.system,
                label: Text('System'),
              ),
              ButtonSegment<ThemeMode>(
                value: ThemeMode.light,
                label: Text('Light'),
              ),
              ButtonSegment<ThemeMode>(
                value: ThemeMode.dark,
                label: Text('Dark'),
              ),
            ],
            selected: {display.themeMode},
            onSelectionChanged: (selected) {
              if (selected.isNotEmpty) {
                display.setThemeMode(selected.first);
              }
            },
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith<Color>(
                (states) => states.contains(WidgetState.selected)
                    ? palette.primary
                    : palette.recessed,
              ),
              foregroundColor: WidgetStateProperty.resolveWith<Color>(
                (states) => states.contains(WidgetState.selected)
                    ? palette.onPrimary
                    : palette.textSecondary,
              ),
              side: WidgetStateProperty.all<BorderSide>(
                BorderSide(color: palette.border),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _sectionHeader(CovesPalette palette, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(
      AppSpacing.contentInset + _rowPadding,
      24,
      AppSpacing.contentInset,
      10,
    ),
    child: Text(title, style: TextStyle(color: palette.textMeta, fontSize: 14)),
  );

  /// Device-local settings, available signed in or out.
  List<Widget> _displaySection(
    CovesPalette palette,
    DisplayPreferencesProvider display,
  ) => [
    _sectionHeader(palette, 'Display'),
    _section(palette, [
      _appearanceRow(palette, display),
      _switchRow(
        palette,
        'Show software logos',
        value: display.showSoftwareLogos,
        onChanged: display.setShowSoftwareLogos,
      ),
    ]),
  ];

  /// Account actions for a signed-in user.
  List<Widget> _accountSection(CovesPalette palette) => [
    _sectionHeader(palette, 'Account'),
    _section(palette, [
      ListTile(
        title: Text(
          'Delete account',
          style: TextStyle(color: palette.error, fontSize: 16),
        ),
        trailing: Icon(
          Icons.open_in_new_rounded,
          color: palette.textMeta,
          size: 20,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: _rowPadding),
        minTileHeight: _rowMinHeight,
        onTap: () => UrlLauncher.launchExternalUrl(
          '${EnvironmentConfig.current.webUrl}${WebClientPaths.deleteAccount}',
          context: context,
        ),
      ),
    ]),
  ];

  /// A rounded group of rows split by hairlines inset from the leading edge.
  Widget _section(CovesPalette palette, List<Widget> rows) => Padding(
    padding: AppSpacing.contentPadding,
    child: Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_sectionRadius),
        side: BorderSide(color: palette.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(highlightColor: palette.pressedRow),
        child: Column(
          children: [
            for (var index = 0; index < rows.length; index++) ...[
              if (index > 0)
                Divider(
                  height: 0.5,
                  thickness: 0.5,
                  indent: _rowPadding,
                  color: palette.hairline,
                ),
              rows[index],
            ],
          ],
        ),
      ),
    ),
  );

  Widget _buildSignedOutPrompt(CovesPalette palette) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            LucideGlyph(LucidePaths.bell, size: 64, color: palette.accent),
            const SizedBox(height: 16),
            Text(
              'Sign in to manage your notification settings',
              style: TextStyle(fontSize: 16, color: palette.textSecondary),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.majorSectionGap),
            PrimaryButton(
              title: 'Sign in',
              onPressed: () => context.push('/login'),
            ),
          ],
        ),
      ),
    );
  }

  /// The Display section above a notifications state (sign-in prompt,
  /// loading, or load error) that fills the rest of the screen, scrolling
  /// when the screen is too short for both. [footer] rows stay at the
  /// bottom, below the notifications state.
  Widget _withDisplaySection(
    CovesPalette palette,
    DisplayPreferencesProvider display,
    Widget notificationsBody, {
    List<Widget> footer = const [],
  }) => CustomScrollView(
    slivers: [
      SliverList.list(children: _displaySection(palette, display)),
      SliverFillRemaining(
        hasScrollBody: false,
        child: footer.isEmpty
            ? notificationsBody
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: notificationsBody),
                  ...footer,
                  const SizedBox(height: AppSpacing.sectionGap),
                ],
              ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final preferences = context.watch<NotificationPreferencesProvider>();
    final display = context.watch<DisplayPreferencesProvider>();
    final Widget body;
    if (!preferences.isSignedIn) {
      body = _withDisplaySection(
        palette,
        display,
        _buildSignedOutPrompt(palette),
      );
    } else if (!preferences.isLoaded) {
      final loadError = preferences.loadError;
      final notificationsBody = loadError != null
          ? FullScreenError(
              message: ErrorMessage.notificationPreferences(
                loadError,
                isLoad: true,
              ),
              onRetry: preferences.retry,
            )
          : const FullScreenLoading();
      body = _withDisplaySection(
        palette,
        display,
        notificationsBody,
        footer: _accountSection(palette),
      );
    } else {
      body = ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          ..._displaySection(palette, display),
          _sectionHeader(palette, 'Notifications'),
          _section(palette, [
            _switch(
              palette,
              preferences,
              'Replies to your posts',
              NotificationPreferenceKey.postReply,
            ),
            _switch(
              palette,
              preferences,
              'Replies to your comments',
              NotificationPreferenceKey.commentReply,
            ),
            _switch(
              palette,
              preferences,
              'Mentions',
              NotificationPreferenceKey.mention,
            ),
            _switch(
              palette,
              preferences,
              'Likes',
              NotificationPreferenceKey.upvote,
            ),
          ]),
          ..._accountSection(palette),
        ],
      );
    }
    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: AppBar(
        title: const Text('Settings'),
        backgroundColor: palette.canvas,
        foregroundColor: palette.textPrimary,
      ),
      body: body,
    );
  }
}
