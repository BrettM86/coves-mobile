// The invitation banner on the community screen: what it offers, how an
// answer lands or closes it, the "no longer open" marker from a
// notification, and the session stamp it follows.

import 'dart:async';

import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../test_helpers/community_feed_harness.dart';
import '../test_helpers/fake_providers.dart';
import '../test_helpers/pump_helpers.dart';
import '../test_helpers/test_mocks.dart';

const String _viewerA = 'did:plc:viewer-a';
const String _viewerB = 'did:plc:viewer-b';
const String _invitationId = 'inv-1';
const int _rosterVersion = 7;

const String _moderatorInvite = "You're invited to moderate this community.";
const String _ownerOffer = "You're offered ownership of this community.";
const String _ownerExplanation =
    'Accepting makes you the owner. The current owner becomes a moderator.';
const String _noLongerOpen = 'This invitation is no longer open.';
const String _expired = 'This invitation has expired.';
const String _unavailable = 'Moderation is temporarily unavailable. Try again.';

CommunityView _community(CommunityViewerState? viewer) {
  return CommunityView(
    did: communityFeedTestDid,
    name: communityFeedTestHandle,
    displayName: 'Test Cove',
    viewer: viewer,
  );
}

CommunityView _invited(CommunityRole role, {String id = _invitationId}) =>
    _community(
      CommunityViewerState(
        invitation: CommunityViewerInvitation(
          id: id,
          role: role,
          expiresAt: DateTime.utc(2027, 1, 15, 12),
        ),
      ),
    );

CommunityView _uninvited() =>
    _community(CommunityViewerState(subscribed: false));

CommunityView _moderatorNow() =>
    _community(CommunityViewerState(role: CommunityRole.moderator));

ViewerInvitation _listed(String subject) => ViewerInvitation(
  invitation: InvitationView(
    id: _invitationId,
    community: communityFeedTestDid,
    subject: subject,
    role: CommunityRole.moderator,
    inviter: 'did:plc:alice',
    createdAt: DateTime.utc(2026, 12, 1, 12),
    expiresAt: DateTime.utc(2027, 1, 15, 12),
  ),
  rosterVersion: _rosterVersion,
);

/// The banner's own visible parts: its offer text and both buttons.
void _expectNoBanner() {
  expect(find.text(_moderatorInvite), findsNothing);
  expect(find.text(_ownerOffer), findsNothing);
  expect(find.text('Accept'), findsNothing);
  expect(find.text('Decline'), findsNothing);
}

/// Whether the banner button labelled [label] can be pressed.
bool _isEnabled(WidgetTester tester, String label) => tester
    .widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text(label),
        matching: find.bySubtype<ButtonStyleButton>(),
      ),
    )
    .enabled;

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
    // The About roster can never supply "Moderator": the role label on
    // screen is the header badge.
    when(api.getModerators(community: anyNamed('community')))
        .thenThrow(ApiException('Server error', statusCode: 500));
    when(api.listViewerInvitations())
        .thenAnswer((_) async => [_listed(_viewerA)]);
    when(
      api.acceptInvitation(
        invitation: anyNamed('invitation'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    ).thenAnswer(
      (_) async => const RosterMutationResult(
        community: communityFeedTestDid,
        subject: _viewerA,
        version: 8,
      ),
    );
    when(
      api.declineInvitation(
        invitation: anyNamed('invitation'),
        expectedVersion: anyNamed('expectedVersion'),
        idempotencyKey: anyNamed('idempotencyKey'),
      ),
    ).thenAnswer((_) async {});
  });

  void useTallView(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// Answers the first getCommunity with [first] and every later one with
  /// [later].
  void stubCommunityReads(CommunityView first, CommunityView later) {
    var reads = 0;
    when(api.getCommunity(community: anyNamed('community'))).thenAnswer((_) {
      reads++;
      return Future.value(reads == 1 ? first : later);
    });
  }

  Future<FakeAuthProvider> pumpSignedIn(
    WidgetTester tester, {
    bool invitationMarker = false,
  }) async {
    useTallView(tester);
    final auth = FakeAuthProvider(signedInDid: _viewerA);
    await pumpCommunityFeedScreen(
      tester,
      api,
      auth: auth,
      invitationMarker: invitationMarker,
    );
    await pumpFrames(tester);
    return auth;
  }

  Future<void> tapAndSettle(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await pumpFrames(tester);
  }

  group('B6 banner copy', () {
    for (final (role, shown, absent) in [
      (
        CommunityRole.moderator,
        [_moderatorInvite],
        [_ownerOffer, _ownerExplanation],
      ),
      (
        CommunityRole.owner,
        [_ownerOffer, _ownerExplanation],
        [_moderatorInvite],
      ),
    ]) {
      testWidgets('an invitation to ${role.name} offers it with Accept and '
          'Decline', (tester) async {
        when(api.getCommunity(community: anyNamed('community')))
            .thenAnswer((_) async => _invited(role));
        await pumpSignedIn(tester);

        for (final text in shown) {
          expect(find.text(text), findsOneWidget, reason: text);
        }
        for (final text in absent) {
          expect(find.text(text), findsNothing, reason: text);
        }
        expect(find.text('Accept'), findsOneWidget);
        expect(find.text('Decline'), findsOneWidget);
      });
    }

    testWidgets("Accept's label uses the theme's onPrimary, which reads on "
        'the coral fill', (tester) async {
      when(api.getCommunity(community: anyNamed('community')))
          .thenAnswer((_) async => _invited(CommunityRole.moderator));
      await pumpSignedIn(tester);

      final label = tester.widget<RichText>(
        find.descendant(
          of: find.widgetWithText(FilledButton, 'Accept'),
          matching: find.byType(RichText),
        ),
      );
      final colors = Theme.of(tester.element(find.text('Accept'))).colorScheme;
      expect(label.text.style?.color, colors.onPrimary);
    });
  });

  group('B7 answering', () {
    testWidgets('accepting sends the listed roster version, then the banner '
        'goes and the re-read role badge shows', (tester) async {
      stubCommunityReads(_invited(CommunityRole.moderator), _moderatorNow());
      await pumpSignedIn(tester);
      expect(find.text(_moderatorInvite), findsOneWidget);

      await tapAndSettle(tester, 'Accept');

      final sent = verify(
        api.acceptInvitation(
          invitation: captureAnyNamed('invitation'),
          expectedVersion: captureAnyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).captured;
      expect(sent, [_invitationId, _rosterVersion]);
      _expectNoBanner();
      expect(find.text('Moderator'), findsOneWidget);
    });

    testWidgets('opened from a notification, an accepted invitation does not '
        'then say it is no longer open', (tester) async {
      stubCommunityReads(_invited(CommunityRole.moderator), _moderatorNow());
      await pumpSignedIn(tester, invitationMarker: true);
      expect(find.text(_moderatorInvite), findsOneWidget);

      await tapAndSettle(tester, 'Accept');

      _expectNoBanner();
      expect(find.text('Moderator'), findsOneWidget);
      expect(find.text(_noLongerOpen), findsNothing);
    });

    testWidgets('an accept landing while a refresh is in flight still '
        're-reads the community and shows the role badge', (tester) async {
      final refreshRead = Completer<CommunityView>();
      final acceptLanded = Completer<RosterMutationResult>();
      var reads = 0;
      when(api.getCommunity(community: anyNamed('community'))).thenAnswer((_) {
        reads++;
        return switch (reads) {
          1 => Future.value(_invited(CommunityRole.moderator)),
          2 => refreshRead.future,
          _ => Future.value(_moderatorNow()),
        };
      });
      when(
        api.acceptInvitation(
          invitation: anyNamed('invitation'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenAnswer((_) => acceptLanded.future);
      await pumpSignedIn(tester);
      expect(find.text(_moderatorInvite), findsOneWidget);

      await tapAndSettle(tester, 'Accept');
      unawaited(
        tester
            .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
            .show(),
      );
      await pumpFrames(tester);
      expect(reads, 2);

      acceptLanded.complete(
        const RosterMutationResult(
          community: communityFeedTestDid,
          subject: _viewerA,
          version: 8,
        ),
      );
      await pumpFrames(tester);
      // The refresh was sent before the accept landed: no role yet.
      refreshRead.complete(_uninvited());
      await pumpFrames(tester);

      _expectNoBanner();
      expect(find.text('Moderator'), findsOneWidget);
    });

    testWidgets('declining removes the banner', (tester) async {
      stubCommunityReads(_invited(CommunityRole.moderator), _uninvited());
      await pumpSignedIn(tester);
      expect(find.text(_moderatorInvite), findsOneWidget);

      await tapAndSettle(tester, 'Decline');

      final sent = verify(
        api.declineInvitation(
          invitation: captureAnyNamed('invitation'),
          expectedVersion: captureAnyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).captured;
      expect(sent, [_invitationId, _rosterVersion]);
      _expectNoBanner();
    });
  });

  group('B8 an accept the server closes', () {
    for (final (name, error, message) in [
      (
        'InvitationLapsed',
        ApiException('Lapsed', statusCode: 409, errorCode: 'InvitationLapsed'),
        'This invitation has expired.',
      ),
      (
        'InvitationNotOpen',
        ApiException(
          'Not open',
          statusCode: 409,
          errorCode: 'InvitationNotOpen',
        ),
        'This invitation was already answered or replaced.',
      ),
      (
        'InvitationNotFound',
        NotFoundException('Not found', errorCode: 'InvitationNotFound'),
        'This invitation could not be found.',
      ),
      (
        'InvitationStale',
        ApiException('Stale', statusCode: 409, errorCode: 'InvitationStale'),
        'This ownership offer was made by someone who is no longer the owner.',
      ),
      (
        'Forbidden',
        ApiException('Forbidden', statusCode: 403, errorCode: 'Forbidden'),
        _noLongerOpen,
      ),
    ]) {
      testWidgets('$name replaces the banner with its message', (tester) async {
        when(api.getCommunity(community: anyNamed('community')))
            .thenAnswer((_) async => _invited(CommunityRole.moderator));
        when(
          api.acceptInvitation(
            invitation: anyNamed('invitation'),
            expectedVersion: anyNamed('expectedVersion'),
            idempotencyKey: anyNamed('idempotencyKey'),
          ),
        ).thenThrow(error);
        await pumpSignedIn(tester);
        expect(find.text(_moderatorInvite), findsOneWidget);

        await tapAndSettle(tester, 'Accept');

        expect(find.text(message), findsOneWidget);
        expect(find.text('Accept'), findsNothing);
        expect(find.text('Decline'), findsNothing);
        expect(find.text('Failed to load community'), findsNothing);
        expect(find.text('Test Cove'), findsWidgets);
      });
    }
  });

  group('B9 a decline that fails', () {
    for (final (name, error, message) in [
      (
        'InvitationLapsed',
        ApiException('Lapsed', statusCode: 409, errorCode: 'InvitationLapsed'),
        'This invitation has expired.',
      ),
      (
        'InvitationNotOpen',
        ApiException(
          'Not open',
          statusCode: 409,
          errorCode: 'InvitationNotOpen',
        ),
        'This invitation was already answered or replaced.',
      ),
      (
        'InvitationNotFound',
        NotFoundException('Not found', errorCode: 'InvitationNotFound'),
        'This invitation could not be found.',
      ),
    ]) {
      testWidgets('$name replaces the banner with its message', (tester) async {
        when(api.getCommunity(community: anyNamed('community')))
            .thenAnswer((_) async => _invited(CommunityRole.moderator));
        when(
          api.declineInvitation(
            invitation: anyNamed('invitation'),
            expectedVersion: anyNamed('expectedVersion'),
            idempotencyKey: anyNamed('idempotencyKey'),
          ),
        ).thenThrow(error);
        await pumpSignedIn(tester);
        expect(find.text(_moderatorInvite), findsOneWidget);

        await tapAndSettle(tester, 'Decline');

        expect(find.text(message), findsOneWidget);
        expect(find.text('Accept'), findsNothing);
        expect(find.text('Decline'), findsNothing);
      });
    }

    testWidgets('ModerationUnavailable keeps the banner with Retry, which '
        'sends the same decline again', (tester) async {
      when(api.getCommunity(community: anyNamed('community')))
          .thenAnswer((_) async => _invited(CommunityRole.moderator));
      final sent = <(String, int, String)>[];
      when(
        api.declineInvitation(
          invitation: anyNamed('invitation'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenAnswer((call) async {
        sent.add((
          call.namedArguments[#invitation] as String,
          call.namedArguments[#expectedVersion] as int,
          call.namedArguments[#idempotencyKey] as String,
        ));
        if (sent.length == 1) {
          throw ApiException(
            'Down',
            statusCode: 503,
            errorCode: 'ModerationUnavailable',
          );
        }
      });
      await pumpSignedIn(tester);
      expect(find.text(_moderatorInvite), findsOneWidget);

      await tapAndSettle(tester, 'Decline');

      expect(find.text(_moderatorInvite), findsOneWidget);
      expect(find.text('Accept'), findsOneWidget);
      expect(find.text('Decline'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      // A fresh answer would drop the retained submission and its key.
      expect(_isEnabled(tester, 'Accept'), isFalse);
      expect(_isEnabled(tester, 'Decline'), isFalse);
      expect(_isEnabled(tester, 'Retry'), isTrue);

      await tapAndSettle(tester, 'Retry');

      expect(sent, hasLength(2));
      expect(sent[0].$1, _invitationId);
      expect(sent[0].$2, _rosterVersion);
      expect(sent[1], sent[0]);
    });
  });

  group('B10 the notification marker', () {
    testWidgets('with the marker and no open invitation, the screen says it '
        'is no longer open', (tester) async {
      when(api.getCommunity(community: anyNamed('community')))
          .thenAnswer((_) async => _uninvited());
      await pumpSignedIn(tester, invitationMarker: true);

      expect(find.text(_noLongerOpen), findsOneWidget);
    });

    // Guard: passes on base, which never shows the message.
    testWidgets('without the marker nothing is said', (tester) async {
      when(api.getCommunity(community: anyNamed('community')))
          .thenAnswer((_) async => _uninvited());
      await pumpSignedIn(tester);

      expect(find.text(_noLongerOpen), findsNothing);
    });

    testWidgets('the production community route reads the marker from '
        '?invitation=1', (tester) async {
      useTallView(tester);
      when(api.getCommunity(community: anyNamed('community')))
          .thenAnswer((_) async => _uninvited());
      await pumpCommunityFeedScreen(
        tester,
        api,
        auth: FakeAuthProvider(signedInDid: _viewerA),
        productionLocation: '/community/$communityFeedTestDid?invitation=1',
      );
      await pumpFrames(tester);

      expect(find.text('Test Cove'), findsWidgets);
      expect(find.text(_noLongerOpen), findsOneWidget);
    });
  });

  group('B11 session stamp', () {
    testWidgets("switching accounts hides A's banner at once and B's read "
        'without an invitation keeps it hidden', (tester) async {
      final readUnderB = Completer<CommunityView>();
      late final FakeAuthProvider auth;
      when(api.getCommunity(community: anyNamed('community'))).thenAnswer(
        (_) => auth.did == _viewerB
            ? readUnderB.future
            : Future.value(_invited(CommunityRole.moderator)),
      );
      useTallView(tester);
      auth = FakeAuthProvider(signedInDid: _viewerA);
      await pumpCommunityFeedScreen(tester, api, auth: auth);
      await pumpFrames(tester);
      expect(find.text(_moderatorInvite), findsOneWidget);

      auth.setSignedInDid(_viewerB);
      await tester.pump();

      _expectNoBanner();

      readUnderB.complete(_uninvited());
      await pumpFrames(tester);

      _expectNoBanner();
    });

    testWidgets("with the marker, A's accepted answer does not carry over: "
        "B sees nothing while its read is pending, then 'no longer open'", (
      tester,
    ) async {
      final readUnderB = Completer<CommunityView>();
      late final FakeAuthProvider auth;
      var readsUnderA = 0;
      when(api.getCommunity(community: anyNamed('community'))).thenAnswer((_) {
        if (auth.did == _viewerB) {
          return readUnderB.future;
        }
        readsUnderA++;
        return Future.value(
          readsUnderA == 1
              ? _invited(CommunityRole.moderator)
              : _moderatorNow(),
        );
      });
      useTallView(tester);
      auth = FakeAuthProvider(signedInDid: _viewerA);
      await pumpCommunityFeedScreen(
        tester,
        api,
        auth: auth,
        invitationMarker: true,
      );
      await pumpFrames(tester);
      expect(find.text(_moderatorInvite), findsOneWidget);

      await tapAndSettle(tester, 'Accept');

      _expectNoBanner();
      expect(find.text(_noLongerOpen), findsNothing);

      auth.setSignedInDid(_viewerB);
      await tester.pump();

      _expectNoBanner();
      expect(find.text(_noLongerOpen), findsNothing);

      readUnderB.complete(_uninvited());
      await pumpFrames(tester);

      _expectNoBanner();
      expect(find.text(_noLongerOpen), findsOneWidget);
    });

    testWidgets("A's failed decline with Retry does not carry into A's next "
        'session after A to B to A', (tester) async {
      late final FakeAuthProvider auth;
      when(api.getCommunity(community: anyNamed('community'))).thenAnswer(
        (_) async => auth.did == _viewerB
            ? _uninvited()
            : _invited(CommunityRole.moderator),
      );
      when(
        api.declineInvitation(
          invitation: anyNamed('invitation'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenThrow(
        ApiException(
          'Down',
          statusCode: 503,
          errorCode: 'ModerationUnavailable',
        ),
      );
      useTallView(tester);
      auth = FakeAuthProvider(signedInDid: _viewerA);
      await pumpCommunityFeedScreen(tester, api, auth: auth);
      await pumpFrames(tester);

      await tapAndSettle(tester, 'Decline');
      expect(find.text(_unavailable), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      auth.setSignedInDid(_viewerB);
      await pumpFrames(tester);
      auth.setSignedInDid(_viewerA);
      await pumpFrames(tester);

      expect(find.text(_moderatorInvite), findsOneWidget);
      expect(_isEnabled(tester, 'Accept'), isTrue);
      expect(_isEnabled(tester, 'Decline'), isTrue);
      expect(find.text('Retry'), findsNothing);
      expect(find.text(_unavailable), findsNothing);
    });

    testWidgets("A's closed invitation does not replace B's own invitation "
        'once B reads it', (tester) async {
      late final FakeAuthProvider auth;
      when(api.getCommunity(community: anyNamed('community'))).thenAnswer(
        (_) async => auth.did == _viewerB
            ? _invited(CommunityRole.moderator, id: 'inv-2')
            : _invited(CommunityRole.moderator),
      );
      when(
        api.acceptInvitation(
          invitation: anyNamed('invitation'),
          expectedVersion: anyNamed('expectedVersion'),
          idempotencyKey: anyNamed('idempotencyKey'),
        ),
      ).thenThrow(
        ApiException('Lapsed', statusCode: 409, errorCode: 'InvitationLapsed'),
      );
      useTallView(tester);
      auth = FakeAuthProvider(signedInDid: _viewerA);
      await pumpCommunityFeedScreen(tester, api, auth: auth);
      await pumpFrames(tester);

      await tapAndSettle(tester, 'Accept');
      expect(find.text(_expired), findsOneWidget);

      auth.setSignedInDid(_viewerB);
      await pumpFrames(tester);

      expect(find.text(_moderatorInvite), findsOneWidget);
      expect(_isEnabled(tester, 'Accept'), isTrue);
      expect(_isEnabled(tester, 'Decline'), isTrue);
      expect(find.text(_expired), findsNothing);
    });
  });
}
