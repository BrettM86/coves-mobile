// The feed card's ⋯ menu groups its entries: the community subscription,
// then blocks, then reporting or deleting, then any admin tools, each group
// set off by a divider. Copy link is not in the menu: Share covers it.
// A failed Subscribe shows the shared subscription error copy.
import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/utils/community_name_validator.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/error_copy_rows.dart';
import '../test_helpers/post_options_menu_rows.dart';
import '../test_helpers/pump_helpers.dart';

void main() {
  group('feed card Post options menu', () {
    testWidgets('long subscription and block labels stay within the screen', (
      tester,
    ) async {
      const size = Size(390, 844);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const community = 'marine-conservation-club';
      const handle = 'a-post-author-with-a-very-long-handle.coves.social';
      expect(CommunityNameValidator.validate(community), isNull);
      const viewer = MenuViewer.signedInNotSubscribed;
      final harness = MenuHarness.create(viewer);
      final original = menuPost(viewer, authorHandle: handle);
      final post = original.copyWith(
        post: original.post.copyWith(
          community: CommunityRef(
            did: menuCommunityDid,
            name: community,
            origin: 'coves.social',
          ),
        ),
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: harness.providers,
          child: MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: PostCard(post: post, sessionStamp: harness.sessionStamp),
            ),
          ),
        ),
      );
      await pumpFrames(tester);
      await tester.tap(find.byTooltip('Post options'));
      await pumpFrames(tester);

      for (final label in [
        'Subscribe to !$community',
        'Block @$handle',
        'Block !$community',
      ]) {
        final row = find.widgetWithText(MenuItemButton, label);
        final rect = tester.getRect(row);
        expect(rect.left, greaterThanOrEqualTo(0), reason: label);
        expect(rect.right, lessThanOrEqualTo(size.width), reason: label);
        expect(find.bySemanticsLabel(label), findsOneWidget);
      }
    });

    for (final row in postOptionsMenuRows) {
      testWidgets('lists grouped entries: ${row.name}', (tester) async {
        tester.view.physicalSize = const Size(540, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (_) async => null,
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        final harness = MenuHarness.create(row.viewer);
        await tester.pumpWidget(
          MultiProvider(
            providers: harness.providers,
            child: MaterialApp(
              theme: AppTheme.dark,
              home: Scaffold(
                body: PostCard(
                  post: menuPost(row.viewer),
                  sessionStamp: harness.sessionStamp,
                ),
              ),
            ),
          ),
        );
        await pumpFrames(tester);

        await tester.tap(find.byTooltip('Post options'));
        await pumpFrames(tester);

        expect(openMenuRows(tester), row.expected);
        expect(find.text('Copy link'), findsNothing);
      });
    }
  });

  testWidgets('a failed Subscribe shows the shared subscription copy', (
    tester,
  ) async {
    const fallback = 'Could not update subscription. Please try again.';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (_) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final rows = <ErrorCopyRow>[
      ...errorCopyRows(fallback),
      (
        name: 'not found',
        error: NotFoundException('Subscription not found'),
        expected: fallback,
        rawText: null,
      ),
    ];

    for (final row in rows) {
      final harness = MenuHarness.create(MenuViewer.signedInNotSubscribed);
      when(harness.api.subscribeToCommunity(community: anyNamed('community')))
          .thenAnswer((_) async => throw row.error);
      await tester.pumpWidget(
        MultiProvider(
          providers: harness.providers,
          child: MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: PostCard(
                post: menuPost(MenuViewer.signedInNotSubscribed),
                sessionStamp: harness.sessionStamp,
              ),
            ),
          ),
        ),
      );
      await pumpFrames(tester);

      await tester.tap(find.byTooltip('Post options'));
      await pumpFrames(tester);
      await tester.tap(find.text('Subscribe to !Gaming'));
      await pumpFrames(tester);

      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.text(row.expected),
        ),
        findsOneWidget,
        reason: row.name,
      );
      if (row.rawText != null) {
        expect(
          find.textContaining(row.rawText!),
          findsNothing,
          reason: row.name,
        );
      }
      await tester.pumpWidget(const SizedBox());
    }
  });
}
