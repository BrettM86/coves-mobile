import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/widgets/profile_header.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// An aggregator's profile (an automated account) shows a "Bot account" bot
/// icon beside the handle in the profile header; a person's profile shows
/// none.
///
/// The finder matches the label anywhere in a semantics node, so it holds
/// whether the icon is its own node or is merged into a neighbour's
/// announcement.
final _botBadge = find.bySemanticsLabel(RegExp(r'\bBot account\b'));

void main() {
  Future<void> pumpHeader(WidgetTester tester, UserProfile profile) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Builder(
          builder: (context) => Scaffold(
            body: CustomScrollView(
              slivers: [
                SliverAppBar(
                  pinned: true,
                  expandedHeight: ProfileHeader.expandedHeightFor(context),
                  flexibleSpace: ProfileHeader(profile: profile),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 2000)),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  UserProfile profile({required bool aggregator}) => UserProfile(
    did: 'did:plc:kagi',
    handle: 'kagi-news.coves.social',
    displayName: 'Kagi News',
    aggregator: aggregator,
  );

  group('ProfileHeader handle line', () {
    testWidgets('an aggregator profile shows one Bot account icon', (
      tester,
    ) async {
      await pumpHeader(tester, profile(aggregator: true));

      expect(find.text('@kagi-news.coves.social'), findsOneWidget);
      expect(_botBadge, findsOneWidget);
    });

    testWidgets('a plain profile shows no Bot account icon', (tester) async {
      await pumpHeader(tester, profile(aggregator: false));

      expect(find.text('@kagi-news.coves.social'), findsOneWidget);
      expect(_botBadge, findsNothing);
    });
  });
}
