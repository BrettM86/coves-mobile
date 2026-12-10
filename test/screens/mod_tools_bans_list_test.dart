// The Banned accounts list on the Mod tools screen: what each row shows and
// how the next page loads when Load more is tapped.

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/mod_tools_harness.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/semantics_helpers.dart';

const String _alice = 'did:plc:alice';
const String _bob = 'did:plc:bob';
const String _carol = 'did:plc:carol';

CommunityBan _ban(
  String subject, {
  required bool active,
  String? reason,
  DateTime? expiresAt,
}) => CommunityBan(
  subject: subject,
  uri: 'at://$modToolsTestCommunityDid/social.coves.community.ban/$subject',
  reason: reason,
  expiresAt: expiresAt,
  active: active,
);

/// Page 1: alice, bob and enough ended filler bans to overflow the view.
final CommunityBansPage _page1 = CommunityBansPage(
  bans: [
    _ban(_alice, active: true, reason: 'spam'),
    // Local noon, so the calendar day is the same in any host zone.
    _ban(_bob, active: false, expiresAt: DateTime(2026, 1, 15, 12).toUtc()),
    for (var i = 1; i <= 15; i++)
      _ban(
        'did:plc:filler$i',
        active: false,
        expiresAt: DateTime(2026, 2, i, 12).toUtc(),
      ),
  ],
  cursor: 'c2',
);

final CommunityBansPage _page2 = CommunityBansPage(
  bans: [
    _ban(_carol, active: true, expiresAt: DateTime(2027, 3, 10, 12).toUtc()),
  ],
);

/// The row holding [label]: its nearest ancestor that also holds a ban
/// status ("In force" or "Ended").
Finder _row(String label) {
  final statuses = find.byWidgetPredicate(
    (widget) =>
        widget is Text && (widget.data == 'In force' || widget.data == 'Ended'),
  );
  return find
      .ancestor(
        of: find.text(label),
        matching: find.ancestor(
          of: statuses,
          matching: find.byWidgetPredicate((_) => true),
        ),
      )
      .first;
}

Finder _inRow(String label, String text) =>
    find.descendant(of: _row(label), matching: find.text(text));

const String _bansUnavailable = 'Banned accounts could not load.';

final CommunityViewerState _moderator = modToolsViewer(
  role: CommunityRole.moderator,
  actions: {CommunityAction.banAccount, CommunityAction.unbanAccount},
);

final Map<String, UserProfile> _profiles = {
  _alice: UserProfile(did: _alice, handle: 'alice.test'),
  _carol: UserProfile(did: _carol, handle: 'carol.test'),
};

/// Scrolls the list to its Load more button and taps it.
Future<void> _loadMore(WidgetTester tester) async {
  final loadMore = find.text('Load more', skipOffstage: false);
  expect(loadMore, findsOneWidget);
  await tester.ensureVisible(loadMore);
  await pumpFrames(tester);
  await tester.tap(loadMore);
  await pumpFrames(tester);
}

void main() {
  testWidgets('B7 rows show handle or DID, reason, end and status, and the '
      'next page loads only when Load more is tapped', (tester) async {
    final harness = await pumpModToolsScreen(
      tester,
      viewers: {modToolsTestModeratorDid: _moderator},
      listBans: (_, cursor) async => cursor == 'c2' ? _page2 : _page1,
      profiles: _profiles,
    );
    await pumpFrames(tester);

    expect(find.text('@alice.test'), findsOneWidget);
    expect(
      [for (final call in harness.listBansCalls) (call.community, call.cursor)],
      [(modToolsTestCommunityDid, null)],
      reason: 'the first page of this community is read once',
    );
    expect(_inRow('@alice.test', 'Reason: spam'), findsOneWidget);
    expect(_inRow('@alice.test', 'Permanent'), findsOneWidget);
    expect(_inRow('@alice.test', 'In force'), findsOneWidget);
    expect(_inRow('@alice.test', 'Unban'), findsOneWidget);

    await tester.ensureVisible(find.text(_bob));
    await pumpFrames(tester);
    expect(_inRow(_bob, 'Ended'), findsOneWidget);
    expect(_inRow(_bob, 'Unban'), findsNothing);

    expect(
      harness.listBansCursors,
      isNot(contains('c2')),
      reason: 'page 2 is not read before Load more is tapped',
    );

    await _loadMore(tester);

    expect(harness.listBansCursors, [null, 'c2']);
    await tester.ensureVisible(find.text('@carol.test'));
    await pumpFrames(tester);
    expect(_inRow('@carol.test', 'Ends March 10, 2027'), findsOneWidget);
    expect(_inRow('@carol.test', 'In force'), findsOneWidget);
    expect(_inRow('@carol.test', 'Unban'), findsOneWidget);
    expect(
      find.text('@alice.test', skipOffstage: false),
      findsOneWidget,
      reason: 'page 2 is added after page 1, not in its place',
    );
    expect(
      find.text('Load more', skipOffstage: false),
      findsNothing,
      reason: 'page 2 has no cursor, so the list has ended',
    );
  });

  testWidgets('a failed next page keeps page 1, is not sent again until '
      'Retry, and Retry loads it', (tester) async {
    var page2Fails = true;
    final harness = await pumpModToolsScreen(
      tester,
      viewers: {modToolsTestModeratorDid: _moderator},
      listBans: (_, cursor) async {
        if (cursor != 'c2') {
          return _page1;
        }
        if (page2Fails) {
          throw ApiException('Server error', statusCode: 500);
        }
        return _page2;
      },
      profiles: _profiles,
    );
    await pumpFrames(tester);

    await _loadMore(tester);

    expect(harness.listBansCursors, [null, 'c2']);
    expect(
      find.text('@alice.test', skipOffstage: false),
      findsOneWidget,
      reason: 'page 1 stays listed',
    );
    expect(find.text(_bansUnavailable, skipOffstage: false), findsOneWidget);

    // Scrolling about the end of the list sends nothing more.
    for (var drags = 0; drags < 5; drags++) {
      await tester.dragFrom(const Offset(400, 300), const Offset(0, 200));
      await pumpFrames(tester);
      await tester.dragFrom(const Offset(400, 400), const Offset(0, -300));
      await pumpFrames(tester);
    }
    expect(harness.listBansCursors, [null, 'c2']);

    page2Fails = false;
    final retry = find.text('Retry', skipOffstage: false);
    await tester.ensureVisible(retry);
    await pumpFrames(tester);
    await tester.tap(retry);
    await pumpFrames(tester);

    expect(harness.listBansCursors, [null, 'c2', 'c2']);
    expect(find.text('@carol.test', skipOffstage: false), findsOneWidget);
    expect(find.text('@alice.test', skipOffstage: false), findsOneWidget);
    expect(find.text(_bansUnavailable, skipOffstage: false), findsNothing);
  });

  testWidgets('a next page repeating a loaded ban lists it once', (
    tester,
  ) async {
    final harness = await pumpModToolsScreen(
      tester,
      viewers: {modToolsTestModeratorDid: _moderator},
      listBans: (_, cursor) async => cursor == 'c2'
          ? CommunityBansPage(bans: [_page1.bans.first, ..._page2.bans])
          : _page1,
      profiles: _profiles,
    );
    await pumpFrames(tester);

    await _loadMore(tester);

    expect(harness.listBansCursors, [null, 'c2']);
    expect(tester.takeException(), isNull);
    expect(find.text('@carol.test', skipOffstage: false), findsOneWidget);
    expect(find.text('@alice.test', skipOffstage: false), findsOneWidget);
  });

  testWidgets('an empty cursor ends the list: no Load more', (tester) async {
    await pumpModToolsScreen(
      tester,
      viewers: {modToolsTestModeratorDid: _moderator},
      listBans: (_, _) async =>
          CommunityBansPage(bans: _page1.bans, cursor: ''),
      profiles: _profiles,
    );
    await pumpFrames(tester);

    // Control: the page is listed.
    expect(find.text('@alice.test'), findsOneWidget);
    expect(find.text('Load more', skipOffstage: false), findsNothing);
  });

  testWidgets('a Forbidden bans read shows the lost-access note, with no '
      'ban field and no Retry', (tester) async {
    await pumpModToolsScreen(
      tester,
      viewers: {modToolsTestModeratorDid: _moderator},
      listBans: (_, _) async => throw ApiException(
        'Forbidden',
        statusCode: 403,
        errorCode: 'Forbidden',
      ),
    );
    await pumpFrames(tester);

    expect(
      find.text(
        "You no longer have access to this community's moderator area.",
      ),
      findsOneWidget,
    );
    expect(find.widgetWithText(TextField, 'Ban an account'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    expect(find.text(_bansUnavailable), findsNothing);
  });

  testWidgets('a Forbidden next page shows the lost-access note in place of '
      'the list and the ban field', (tester) async {
    await pumpModToolsScreen(
      tester,
      viewers: {modToolsTestModeratorDid: _moderator},
      listBans: (_, cursor) async => cursor == 'c2'
          ? throw ApiException(
              'Forbidden',
              statusCode: 403,
              errorCode: 'Forbidden',
            )
          : _page1,
      profiles: _profiles,
    );
    await pumpFrames(tester);

    await _loadMore(tester);

    expect(
      find.text(
        "You no longer have access to this community's moderator area.",
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(find.text('@alice.test', skipOffstage: false), findsNothing);
    expect(
      find.widgetWithText(TextField, 'Ban an account', skipOffstage: false),
      findsNothing,
    );
    expect(find.text('Retry', skipOffstage: false), findsNothing);
  });

  testWidgets('a failed first page shows Retry, and Retry loads the list', (
    tester,
  ) async {
    var fails = true;
    final harness = await pumpModToolsScreen(
      tester,
      viewers: {modToolsTestModeratorDid: _moderator},
      listBans: (_, _) async {
        if (fails) {
          throw ApiException('Server error', statusCode: 500);
        }
        return _page1;
      },
      profiles: _profiles,
    );
    await pumpFrames(tester);

    expect(find.text(_bansUnavailable), findsOneWidget);
    expect(find.text('@alice.test'), findsNothing);

    fails = false;
    await tester.tap(find.text('Retry'));
    await pumpFrames(tester);

    expect(harness.listBansCursors, [null, null]);
    expect(find.text(_bansUnavailable), findsNothing);
    expect(find.text('@alice.test'), findsOneWidget);
  });

  testWidgets('a screen reader reaches the title, the Ban an account field, '
      'the not-found message and each row as separate nodes, with Unban '
      'inside its row', (tester) async {
    final semantics = tester.ensureSemantics();
    final harness = await pumpModToolsScreen(
      tester,
      viewers: {modToolsTestModeratorDid: _moderator},
      listBans: (_, _) async => CommunityBansPage(
        bans: [
          _ban(_alice, active: true, reason: 'spam'),
          // Local noon, so the calendar day is the same in any host zone.
          _ban(
            _bob,
            active: true,
            expiresAt: DateTime(2027, 3, 10, 12).toUtc(),
          ),
        ],
      ),
      profiles: _profiles,
    );
    await pumpFrames(tester);
    when(harness.api.resolveHandle(handle: 'nobody.test')).thenAnswer(
      (_) async =>
          throw ApiException('Unable to resolve handle', statusCode: 400),
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Ban an account'),
      'nobody.test',
    );
    await tester.tap(find.text('Find account'));
    await pumpFrames(tester);

    final nodes = allSemanticsNodes(tester, find.text('Banned accounts'));
    SemanticsNode only(String label) {
      final matches = [
        for (final node in nodes)
          if (node.label == label) node,
      ];
      expect(matches, hasLength(1), reason: 'one node labelled "$label"');
      return matches.single;
    }

    expect(
      only('Banned accounts').getSemanticsData().flagsCollection.isHeader,
      isTrue,
    );
    expect(only('Ban an account'), isSemantics(isTextField: true));
    only('No account found for nobody.test.');

    const aliceRow = '@alice.test\nReason: spam\nPermanent\nIn force';
    const bobRow = '$_bob\nEnds March 10, 2027\nIn force';
    for (final rowLabel in [aliceRow, bobRow]) {
      final row = only(rowLabel);
      final children = <SemanticsNode>[];
      row.visitChildren((child) {
        children.add(child);
        return true;
      });
      expect(
        [for (final child in children) child.label],
        ['Unban'],
        reason: 'the row "$rowLabel" holds its Unban button',
      );
      expect(
        children.single.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
      );
    }

    final aliceUnban = activatableNodes(
      tester,
      find.text('Banned accounts'),
    ).firstWhere((node) => node.parent == only(aliceRow));
    activateSemanticsNode(aliceUnban);
    await pumpFrames(tester);
    expect(find.text('Unban @alice.test?'), findsOneWidget);

    semantics.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });
}
