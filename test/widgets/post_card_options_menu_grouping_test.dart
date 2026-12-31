// The feed card's ⋯ menu groups its entries: copying, community subscription,
// then blocks, then reporting or deleting, then any admin tools, each group
// set off by a divider.
// A failed Subscribe shows the shared subscription error copy.
import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/facet.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/utils/community_name_validator.dart';
import 'package:coves_flutter/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../test_helpers/error_copy_rows.dart';
import '../test_helpers/post_options_menu_rows.dart';
import '../test_helpers/pump_helpers.dart';
import 'composer/clipboard_test_helpers.dart';

// Both surfaces open the same menu, but own their reveal state separately.
void copyTextVisibilityTests({
  required String tooltip,
  required Widget Function(FeedViewPost, MenuHarness) surface,
}) {
  Future<void> pumpPost(WidgetTester tester, PostRecord record) async {
    const viewer = MenuViewer.signedOut;
    final harness = MenuHarness.create(viewer);
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    final original = menuPost(viewer);
    final post = original.copyWith(
      post: original.post.copyWith(record: record),
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: harness.providers,
        child: MaterialApp(theme: AppTheme.dark, home: surface(post, harness)),
      ),
    );
    await pumpFrames(tester);
  }

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byTooltip(tooltip));
    await pumpFrames(tester);
    expect(find.text('Copy link'), findsOneWidget);
  }

  testWidgets('Copy text follows Show and Hide on a sensitive post', (
    tester,
  ) async {
    installClipboard(tester);
    await pumpPost(
      tester,
      const PostRecord(title: 'Title', content: 'Secret', labels: ['nsfw']),
    );
    final visible = <bool>[];
    for (final action in [null, 'Show', 'Hide']) {
      if (action != null) {
        await tester.tap(find.text(action));
        await pumpFrames(tester);
      }
      await openMenu(tester);
      visible.add(find.text('Copy text').evaluate().isNotEmpty);
      await tester.tap(find.text('Copy link'));
      await pumpFrames(tester);
      expect(find.text('Copy link'), findsNothing);
    }
    expect(visible, [false, true, false]);
  });

  testWidgets('Copy text masks an inline spoiler until tapped', (tester) async {
    final clipboard = installClipboard(tester);
    await pumpPost(
      tester,
      const PostRecord(
        content: '🌊 red  fox!',
        facets: [
          RichTextFacet(
            index: ByteSlice(byteStart: 5, byteEnd: 13),
            features: [SpoilerFacetFeature()],
          ),
        ],
      ),
    );

    Future<String?> copyText() async {
      clipboard.text = null;
      await openMenu(tester);
      await tester.tap(find.text('Copy text'));
      await pumpFrames(tester);
      return clipboard.text;
    }

    final concealed = await copyText();
    // The hidden span's semantics label replaces the x's in text finders.
    final paragraph = tester.renderObject<RenderParagraph>(
      find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.text.toPlainText(includeSemanticsLabels: false) ==
                '🌊 xxx  xxx!',
      ),
    );
    final word = paragraph.getBoxesForSelection(
      const TextSelection(baseOffset: 3, extentOffset: 6),
    );
    await tester.tapAt(paragraph.localToGlobal(word.first.toRect().center));
    await pumpFrames(tester);
    expect(find.text('🌊 red  fox!', findRichText: true), findsOneWidget);
    final revealed = await copyText();
    expect(revealed, '🌊 red  fox!');
    expect(concealed, '🌊 xxx  xxx!');
  });
}

void main() {
  group('feed card Post options menu', () {
    copyTextVisibilityTests(
      tooltip: 'Post options',
      surface: (post, harness) => Scaffold(
        body: PostCard(post: post, sessionStamp: harness.sessionStamp),
      ),
    );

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
      });
    }

    for (final (action, record, expected) in const [
      (
        'Copy link',
        PostRecord(title: 'Menu post', content: 'Body'),
        'https://coves.social/c/gaming/post/alice.coves.social/p1',
      ),
      (
        'Copy text',
        PostRecord(title: 'Menu post', content: 'Body'),
        'Menu post\n\nBody',
      ),
      ('Copy text', PostRecord(title: 'Title only', content: ''), 'Title only'),
      ('Copy text', PostRecord(content: 'Body only'), 'Body only'),
    ]) {
      testWidgets('$action writes ${expected.replaceAll('\n', r'\n')}', (
        tester,
      ) async {
        final clipboard = installClipboard(tester);
        const viewer = MenuViewer.signedOut;
        final harness = MenuHarness.create(viewer);
        final original = menuPost(viewer);
        final post = original.copyWith(
          post: original.post.copyWith(record: record),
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
        await tester.tap(find.text(action));
        await pumpFrames(tester);
        expect(clipboard.text, expected);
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
