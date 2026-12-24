// The viewer's role badge and ban notice on the community screen, and the
// session stamp they follow: viewer state shows only for the session whose
// own community read loaded it.

import 'dart:async';

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/community_feed_harness.dart';
import '../test_helpers/fake_providers.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

const String _viewerA = 'did:plc:viewer-a';
const String _viewerB = 'did:plc:viewer-b';
const String _banNotice = 'You are banned from this community.';

CommunityView _communityWithViewer(CommunityViewerState? viewer) {
  return CommunityView(
    did: communityFeedTestDid,
    name: communityFeedTestHandle,
    displayName: 'Test Cove',
    viewer: viewer,
  );
}

void main() {
  late MockCovesApiService api;

  setUp(() {
    api = MockCovesApiService();
    when(api.getViewerAuthority())
        .thenAnswer((_) async => const ViewerAuthority(instanceAdmin: false));
    when(
      api.getCommunityFeed(
        community: anyNamed('community'),
        sort: anyNamed('sort'),
        timeframe: anyNamed('timeframe'),
        limit: anyNamed('limit'),
        cursor: anyNamed('cursor'),
      ),
    ).thenAnswer((_) async => TimelineResponse(feed: const []));
    // The About roster can never supply "Owner" or "Moderator": every
    // role label on screen is the header badge.
    when(api.getModerators(community: anyNamed('community')))
        .thenThrow(ApiException('Server error', statusCode: 500));
  });

  /// Answers the first getCommunity with [first] and every later one with
  /// [later]; returns the list of reads sent.
  List<String> stubCommunityReads(
    Future<CommunityView> Function() first,
    Future<CommunityView> Function() later,
  ) {
    final reads = <String>[];
    when(api.getCommunity(community: anyNamed('community')))
        .thenAnswer((invocation) {
          reads.add(invocation.namedArguments[#community] as String);
          return reads.length == 1 ? first() : later();
        });
    return reads;
  }

  Future<void> pumpSignedIn(
    WidgetTester tester,
    CommunityView community,
  ) async {
    when(api.getCommunity(community: anyNamed('community')))
        .thenAnswer((_) async => community);
    await pumpCommunityFeedScreen(
      tester,
      api,
      auth: FakeAuthProvider(signedInDid: _viewerA),
    );
    await pumpFrames(tester);
  }

  group('role badge', () {
    testWidgets('a moderator viewer sees a Moderator badge', (tester) async {
      await pumpSignedIn(
        tester,
        _communityWithViewer(
          CommunityViewerState(role: CommunityRole.moderator),
        ),
      );

      expect(find.text('Moderator'), findsOneWidget);
    });

    // Guard: passes on base, which shows no badge at all.
    testWidgets('a viewer with no role sees no badge', (tester) async {
      await pumpSignedIn(
        tester,
        _communityWithViewer(CommunityViewerState(subscribed: false)),
      );

      expect(find.text('Moderator'), findsNothing);
      expect(find.text('Owner'), findsNothing);
    });
  });

  group('ban notice', () {
    testWidgets('a ban with a reason and an end date shows both', (
      tester,
    ) async {
      await pumpSignedIn(
        tester,
        _communityWithViewer(
          CommunityViewerState(
            banned: true,
            banReason: 'Spamming links',
            banExpiresAt: DateTime(2027, 3, 15, 12),
          ),
        ),
      );

      expect(find.text(_banNotice), findsOneWidget);
      expect(find.byTooltip('Create post'), findsNothing);
      expect(find.text('Reason: Spamming links'), findsOneWidget);
      expect(find.text('Your ban ends on March 15, 2027.'), findsOneWidget);
    });

    testWidgets('a ban without an end date says it is permanent', (
      tester,
    ) async {
      await pumpSignedIn(
        tester,
        _communityWithViewer(CommunityViewerState(banned: true)),
      );

      expect(find.text(_banNotice), findsOneWidget);
      expect(find.text('This ban is permanent.'), findsOneWidget);
    });

    // Guard: passes on base, which shows no notice at all.
    testWidgets('a viewer who is not banned sees no notice', (tester) async {
      await pumpSignedIn(
        tester,
        _communityWithViewer(CommunityViewerState(banned: false)),
      );

      expect(find.text(_banNotice), findsNothing);
      expect(find.text('This ban is permanent.'), findsNothing);
    });
  });

  group('session stamp', () {
    testWidgets('switching accounts hides the badge and ban notice at once '
        'and shows the new account state once its read lands', (tester) async {
      final readUnderB = Completer<CommunityView>();
      final reads = stubCommunityReads(
        () async => _communityWithViewer(
          CommunityViewerState(role: CommunityRole.owner, banned: true),
        ),
        () => readUnderB.future,
      );
      final auth = FakeAuthProvider(signedInDid: _viewerA);
      await pumpCommunityFeedScreen(tester, api, auth: auth);
      await pumpFrames(tester);

      expect(find.text('Owner'), findsOneWidget);
      expect(find.text(_banNotice), findsOneWidget);
      expect(find.byTooltip('Create post'), findsNothing);

      auth.setSignedInDid(_viewerB);
      await tester.pump();

      expect(find.text('Owner'), findsNothing);
      expect(find.text(_banNotice), findsNothing);
      expect(find.byTooltip('Create post'), findsNothing);
      expect(
        reads.length,
        greaterThanOrEqualTo(2),
        reason: 'the community is read again under B',
      );

      readUnderB.complete(
        _communityWithViewer(
          CommunityViewerState(role: CommunityRole.moderator, banned: false),
        ),
      );
      await pumpFrames(tester);

      expect(find.text('Moderator'), findsOneWidget);
      expect(find.text(_banNotice), findsNothing);
      expect(find.byTooltip('Create post').hitTestable(), findsOneWidget);
    });

    testWidgets('a read sent under A that lands after the switch to B shows '
        'none of its viewer state', (tester) async {
      final readUnderA = Completer<CommunityView>();
      final readUnderB = Completer<CommunityView>();
      final reads = stubCommunityReads(
        () => readUnderA.future,
        () => readUnderB.future,
      );
      final auth = FakeAuthProvider(signedInDid: _viewerA);
      await pumpCommunityFeedScreen(tester, api, auth: auth);
      await tester.pump();

      auth.setSignedInDid(_viewerB);
      await tester.pump();

      readUnderA.complete(
        _communityWithViewer(
          CommunityViewerState(role: CommunityRole.owner, banned: true),
        ),
      );
      await pumpFrames(tester);

      expect(find.text('Owner'), findsNothing);
      expect(find.text(_banNotice), findsNothing);
      expect(
        reads.length,
        greaterThanOrEqualTo(2),
        reason: 'the community is read again under B',
      );

      readUnderB.complete(
        _communityWithViewer(
          CommunityViewerState(role: CommunityRole.moderator),
        ),
      );
      await pumpFrames(tester);

      expect(find.text('Moderator'), findsOneWidget);
    });

    testWidgets('a read sent under A that fails after the switch to B shows '
        'no error and reads again under B', (tester) async {
      final readUnderA = Completer<CommunityView>();
      final readUnderB = Completer<CommunityView>();
      final reads = stubCommunityReads(
        () => readUnderA.future,
        () => readUnderB.future,
      );
      final auth = FakeAuthProvider(signedInDid: _viewerA);
      await pumpCommunityFeedScreen(tester, api, auth: auth);
      await tester.pump();

      auth.setSignedInDid(_viewerB);
      await tester.pump();

      readUnderA.completeError(ApiException('Unauthorized', statusCode: 401));
      await pumpFrames(tester);

      expect(find.text('Failed to load community'), findsNothing);
      expect(find.text('Retry'), findsNothing);
      expect(
        reads,
        hasLength(2),
        reason: 'the community is read again under B',
      );

      readUnderB.complete(
        _communityWithViewer(
          CommunityViewerState(role: CommunityRole.moderator),
        ),
      );
      await pumpFrames(tester);

      expect(find.text('Moderator'), findsOneWidget);
    });

    testWidgets('a preloaded community shows no viewer state until the '
        "screen's own read lands", (tester) async {
      final ownRead = Completer<CommunityView>();
      when(api.getCommunity(community: anyNamed('community')))
          .thenAnswer((_) => ownRead.future);

      await pumpCommunityFeedScreen(
        tester,
        api,
        auth: FakeAuthProvider(signedInDid: _viewerA),
        community: _communityWithViewer(
          CommunityViewerState(role: CommunityRole.owner, banned: true),
        ),
      );
      await pumpFrames(tester);

      expect(find.text('Owner'), findsNothing);
      expect(find.text(_banNotice), findsNothing);

      ownRead.complete(
        _communityWithViewer(
          CommunityViewerState(role: CommunityRole.moderator, banned: true),
        ),
      );
      await pumpFrames(tester);

      expect(find.text('Moderator'), findsOneWidget);
      expect(find.text(_banNotice), findsOneWidget);
      expect(find.byTooltip('Create post'), findsNothing);
    });
  });
}
