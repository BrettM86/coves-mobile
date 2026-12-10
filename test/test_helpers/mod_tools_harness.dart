// Shared harness for ModToolsScreen widget tests: the provider tree the
// screen needs, wired to a MockCovesApiService whose community, bans and
// profile reads answer per signed-in account, plus the fixtures they share.

import 'package:coves_flutter/constants/app_theme.dart';
import 'package:coves_flutter/main.dart';
import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/user_profile.dart';
import 'package:coves_flutter/models/viewer_authority.dart';
import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/screens/community/mod_tools_screen.dart';
import 'package:coves_flutter/services/api_exceptions.dart';
import 'package:coves_flutter/services/comment_change_broadcast.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:coves_flutter/services/post_change_broadcast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import 'fake_providers.dart';
import 'sign_in_flow_fakes.dart';
import 'test_mocks.dart';

const String modToolsTestCommunityDid = 'did:plc:community1';
const String modToolsTestModeratorDid = 'did:plc:moderator-a';

/// The Mod tools route of [modToolsTestCommunityDid].
const String modToolsTestLocation =
    '/community/$modToolsTestCommunityDid/mod-tools';

/// The text of the stand-in `/login` page of the harness's own router.
const String modToolsLoginPageText = 'Login page';

/// The text of the stand-in `/post/:postUri` page of the harness's own
/// router.
const String modToolsPostPageText = 'Post page';

/// The text the stand-in `/modlog` page of the harness's own router shows
/// for the location [uri] it was opened at.
String modToolsModlogPageText(String uri) => 'Modlog page: $uri';

/// [modToolsTestCommunityDid] as getCommunity serves it to a viewer whose
/// state is [viewer].
CommunityView buildModToolsTestCommunity(CommunityViewerState? viewer) {
  return CommunityView(
    did: modToolsTestCommunityDid,
    name: 'testcove',
    displayName: 'Test Cove',
    viewer: viewer,
  );
}

/// A viewer state with [role] and the actions [actions].
CommunityViewerState modToolsViewer({
  CommunityRole? role,
  Set<CommunityAction> actions = const {},
}) => CommunityViewerState(role: role, communityModeration: actions);

/// Answers getCommunity for the account signed in when it is called (null
/// when signed out).
typedef ModToolsCommunityRead = Future<CommunityView> Function(
  String? accountDid,
);

/// Answers listBans for the account signed in when it is called and the
/// page [cursor] (null for the first page).
typedef ModToolsBansRead = Future<CommunityBansPage> Function(
  String? accountDid,
  String? cursor,
);

/// Answers getModerators for the account signed in when it is called.
typedef ModToolsRosterRead = Future<CommunityRoster> Function(
  String? accountDid,
);

/// Answers listInvitations for the account signed in when it is called.
typedef ModToolsInvitationsRead = Future<List<InvitationView>> Function(
  String? accountDid,
);

/// Answers listReports for the account signed in when it is called and the
/// page [cursor] (null for the first page).
typedef ModToolsReportsRead = Future<CommunityReportsPage> Function(
  String? accountDid,
  String? cursor,
);

/// Answers getCommunityState for the community's own roster state.
typedef ModToolsRosterStateRead = Future<CommunityModerationState> Function();

class ModToolsHarness {
  ModToolsHarness({
    required this.api,
    required this.auth,
    required this.router,
    required this.communityReads,
    required this.listBansCalls,
    required this.moderatorsReads,
    required this.invitationsReads,
    required this.rosterStateReads,
    required this.listReportsCalls,
  });

  final MockCovesApiService api;

  /// Switch accounts with `auth.setSignedInDid`.
  final FakeAuthProvider auth;
  final GoRouter router;

  /// Each getCommunity call in order: the account signed in when it was
  /// sent and the community asked for.
  final List<({String? account, String community})> communityReads;

  /// Each listBans call in order: the account signed in when it was sent,
  /// the community and the cursor (null for the first page).
  final List<({String? account, String community, String? cursor})>
  listBansCalls;

  /// The account signed in for each getModerators call, in order.
  final List<String?> moderatorsReads;

  /// The account signed in for each listInvitations call, in order.
  final List<String?> invitationsReads;

  /// The account signed in for each read of the community's roster state
  /// (getCommunityState with the community as subject), when
  /// [pumpModToolsScreen] was given `rosterState`.
  final List<String?> rosterStateReads;

  /// Each listReports call in order: the account signed in when it was
  /// sent, the community and the cursor (null for the first page).
  final List<({String? account, String community, String? cursor})>
  listReportsCalls;

  /// The cursors listReports was called with, in order.
  List<String?> get listReportsCursors => [
    for (final call in listReportsCalls) call.cursor,
  ];

  /// The cursors listBans was called with, in order.
  List<String?> get listBansCursors => [
    for (final call in listBansCalls) call.cursor,
  ];
}

/// Pumps the Mod tools screen of [modToolsTestCommunityDid], without
/// settling past the first post-frame callback; the caller pumps on
/// (pumpFrames) when the reads should land.
///
/// Signed in as [signedInDid] (null: signed out). The harness stubs these
/// reads on [api] (a new mock when not given); stub every other call, such
/// as resolveHandle, getCommunityState, banAccount or unbanAccount, on the
/// returned `api`:
/// - getViewerAuthority: [instanceAdmin] (false by default).
/// - getCommunity: [communityRead] when given, otherwise the community with
///   `viewers[account]` as its viewer (no viewer for an account not listed).
/// - listBans: [listBans] when given, otherwise an empty page.
/// - getProfile: `profiles[actor]`; an actor not listed fails with a 500.
/// - getModerators: [roster] when given, otherwise an empty roster.
/// - listInvitations: [invitations] when given, otherwise none.
/// - getCommunityState of the community itself (its roster state):
///   [rosterState] when given; not stubbed otherwise.
/// - listReports: [reports] when given, otherwise an empty page.
///
/// Besides the API, auth and viewer authority, the tree provides a
/// [PostChangeBroadcast], a [CommentChangeBroadcast] and a [VoteProvider]
/// (a FakeVoteProvider), as lib/main.dart does, for the sheets the screen
/// opens (e.g. the community removal sheet of a reported post).
///
/// The screen is the `/community/:identifier/mod-tools` route of a test
/// router that also has a stand-in `/login` page showing
/// [modToolsLoginPageText], a stand-in `/post/:postUri` page showing
/// [modToolsPostPageText] and a stand-in `/modlog` page (with a back
/// button when it can pop) showing [modToolsModlogPageText]. With
/// [productionRouter] the production router (`createRouter`, acceptances
/// done) is opened at [modToolsTestLocation] instead, so the app's own route
/// builds the screen.
Future<ModToolsHarness> pumpModToolsScreen(
  WidgetTester tester, {
  MockCovesApiService? api,
  String? signedInDid = modToolsTestModeratorDid,
  Map<String, CommunityViewerState> viewers = const {},
  ModToolsCommunityRead? communityRead,
  ModToolsBansRead? listBans,
  Map<String, UserProfile> profiles = const {},
  ModToolsRosterRead? roster,
  ModToolsInvitationsRead? invitations,
  ModToolsRosterStateRead? rosterState,
  ModToolsReportsRead? reports,
  bool instanceAdmin = false,
  bool productionRouter = false,
}) async {
  final apiService = api ?? MockCovesApiService();
  final auth = FakeAuthProvider(signedInDid: signedInDid);
  final communityReads = <({String? account, String community})>[];
  final listBansCalls =
      <({String? account, String community, String? cursor})>[];

  final moderatorsReads = <String?>[];
  final invitationsReads = <String?>[];
  final rosterStateReads = <String?>[];
  final listReportsCalls =
      <({String? account, String community, String? cursor})>[];

  when(apiService.getViewerAuthority())
      .thenAnswer((_) async => ViewerAuthority(instanceAdmin: instanceAdmin));
  when(apiService.getModerators(community: anyNamed('community')))
      .thenAnswer((_) {
        final account = auth.did;
        moderatorsReads.add(account);
        if (roster != null) {
          return roster(account);
        }
        return Future.value(CommunityRoster(moderators: []));
      });
  when(apiService.listInvitations(community: anyNamed('community')))
      .thenAnswer((_) {
        final account = auth.did;
        invitationsReads.add(account);
        if (invitations != null) {
          return invitations(account);
        }
        return Future.value(<InvitationView>[]);
      });
  if (rosterState != null) {
    when(
      apiService.getCommunityState(
        modToolsTestCommunityDid,
        community: modToolsTestCommunityDid,
      ),
    ).thenAnswer((_) {
      rosterStateReads.add(auth.did);
      return rosterState();
    });
  }
  when(apiService.getCommunity(community: anyNamed('community')))
      .thenAnswer((invocation) {
        final account = auth.did;
        communityReads.add((
          account: account,
          community: invocation.namedArguments[#community] as String,
        ));
        if (communityRead != null) {
          return communityRead(account);
        }
        return Future.value(buildModToolsTestCommunity(viewers[account]));
      });
  when(
    apiService.listBans(
      community: anyNamed('community'),
      limit: anyNamed('limit'),
      cursor: anyNamed('cursor'),
    ),
  ).thenAnswer((invocation) {
    final account = auth.did;
    final cursor = invocation.namedArguments[#cursor] as String?;
    listBansCalls.add((
      account: account,
      community: invocation.namedArguments[#community] as String,
      cursor: cursor,
    ));
    if (listBans != null) {
      return listBans(account, cursor);
    }
    return Future.value(const CommunityBansPage(bans: []));
  });
  when(
    apiService.listReports(
      community: anyNamed('community'),
      limit: anyNamed('limit'),
      cursor: anyNamed('cursor'),
    ),
  ).thenAnswer((invocation) {
    final account = auth.did;
    final cursor = invocation.namedArguments[#cursor] as String?;
    listReportsCalls.add((
      account: account,
      community: invocation.namedArguments[#community] as String,
      cursor: cursor,
    ));
    if (reports != null) {
      return reports(account, cursor);
    }
    return Future.value(const CommunityReportsPage(reports: []));
  });
  when(apiService.getProfile(actor: anyNamed('actor')))
      .thenAnswer((invocation) async {
        final profile = profiles[invocation.namedArguments[#actor] as String];
        if (profile == null) {
          throw ApiException('Server error', statusCode: 500);
        }
        return profile;
      });

  final GoRouter router;
  if (productionRouter) {
    final eula = AcceptedEulaProvider();
    final guidelines = AcceptedGuidelinesProvider();
    router = createRouter(auth, eula, guidelines)..go(modToolsTestLocation);
    addTearDown(() {
      router.dispose();
      guidelines.dispose();
      eula.dispose();
    });
  } else {
    router = GoRouter(
      initialLocation: modToolsTestLocation,
      routes: [
        GoRoute(
          path: '/community/:identifier/mod-tools',
          builder: (_, state) =>
              ModToolsScreen(identifier: state.pathParameters['identifier']!),
        ),
        GoRoute(
          path: '/login',
          builder: (_, _) =>
              const Scaffold(body: Center(child: Text(modToolsLoginPageText))),
        ),
        GoRoute(
          path: '/post/:postUri',
          builder: (_, _) =>
              const Scaffold(body: Center(child: Text(modToolsPostPageText))),
        ),
        GoRoute(
          path: '/modlog',
          builder: (_, state) => Scaffold(
            appBar: AppBar(),
            body: Center(child: Text(modToolsModlogPageText('${state.uri}'))),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
  }

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<CovesApiService>.value(value: apiService),
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        viewerAuthorityRegistration(auth: auth, apiService: apiService),
        Provider<PostChangeBroadcast>(create: (_) => PostChangeBroadcast()),
        Provider<CommentChangeBroadcast>(
          create: (_) => CommentChangeBroadcast(),
        ),
        ChangeNotifierProvider<VoteProvider>(
          create: (_) => FakeVoteProvider(auth),
        ),
      ],
      child: MaterialApp.router(theme: AppTheme.dark, routerConfig: router),
    ),
  );
  // Runs the post-frame callbacks that start the screen's reads.
  await tester.pump();

  return ModToolsHarness(
    api: apiService,
    auth: auth,
    router: router,
    communityReads: communityReads,
    listBansCalls: listBansCalls,
    moderatorsReads: moderatorsReads,
    invitationsReads: invitationsReads,
    rosterStateReads: rosterStateReads,
    listReportsCalls: listReportsCalls,
  );
}

/// The Banned accounts row holding [label]: its nearest ancestor that also
/// holds a ban status ("In force" or "Ended").
Finder modToolsBanRow(String label) {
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

/// [text] inside the Banned accounts row holding [label].
Finder modToolsInBanRow(String label, String text) =>
    find.descendant(of: modToolsBanRow(label), matching: find.text(text));

/// The Team row holding [label]: the innermost `Semantics(container: true)`
/// above [label]'s Text that also holds a role badge ("Owner" or
/// "Moderator"). With [pending] it is a Pending invitations row (it also
/// holds an "Expires ..." text); otherwise a roster row (it holds none).
Finder modToolsTeamRow(String label, {bool pending = false}) {
  bool holdsText(Element root, bool Function(String text) test) {
    var found = false;
    void visit(Element element) {
      if (found) {
        return;
      }
      final widget = element.widget;
      if (widget is Text && widget.data != null && test(widget.data!)) {
        found = true;
        return;
      }
      element.visitChildren(visit);
    }

    visit(root);
    return found;
  }

  bool isRow(Element element) {
    final widget = element.widget;
    return widget is Semantics &&
        widget.container &&
        holdsText(element, (text) => text == label) &&
        holdsText(element, (text) => text == 'Owner' || text == 'Moderator') &&
        holdsText(element, (text) => text.startsWith('Expires ')) == pending;
  }

  bool holdsRowBelow(Element root) {
    var found = false;
    void visit(Element element) {
      if (found) {
        return;
      }
      if (isRow(element)) {
        found = true;
        return;
      }
      element.visitChildren(visit);
    }

    root.visitChildren(visit);
    return found;
  }

  return find.byElementPredicate(
    (element) => isRow(element) && !holdsRowBelow(element),
    description: '${pending ? 'pending invitation' : 'team'} row of $label',
  );
}

/// [text] inside the Team row holding [label] (see [modToolsTeamRow]).
Finder modToolsInTeamRow(String label, String text, {bool pending = false}) =>
    find.descendant(
      of: modToolsTeamRow(label, pending: pending),
      matching: find.text(text),
    );

/// Whether a Text under [root] (inclusive) has data passing [test].
bool _holdsText(Element root, bool Function(String text) test) {
  var found = false;
  void visit(Element element) {
    if (found) {
      return;
    }
    final widget = element.widget;
    if (widget is Text && widget.data != null && test(widget.data!)) {
      found = true;
      return;
    }
    element.visitChildren(visit);
  }

  visit(root);
  return found;
}

/// The Reports entry holding [text] (its preview text, e.g. the post title
/// or comment content, or its state text, e.g. "You blocked this author.").
///
/// Finder contract for the Reports section: each entry is wrapped in its own
/// `Semantics(container: true)` that holds the entry's preview or state text
/// and its "Last reported ..." text, plus its reason chips, report count and
/// its Remove and Dismiss buttons (Text labels). The finder matches the
/// innermost such container holding a Text equal to [text] and a Text
/// starting with "Last reported ", so it never spans two entries.
Finder modToolsReportEntry(String text) {
  bool isEntry(Element element) {
    final widget = element.widget;
    return widget is Semantics &&
        widget.container &&
        _holdsText(element, (data) => data == text) &&
        _holdsText(element, (data) => data.startsWith('Last reported '));
  }

  bool holdsEntryBelow(Element root) {
    var found = false;
    void visit(Element element) {
      if (found) {
        return;
      }
      if (isEntry(element)) {
        found = true;
        return;
      }
      element.visitChildren(visit);
    }

    root.visitChildren(visit);
    return found;
  }

  return find.byElementPredicate(
    (element) => isEntry(element) && !holdsEntryBelow(element),
    description: 'Reports entry holding "$text"',
  );
}

/// [text] inside the Reports entry holding [entryText] (see
/// [modToolsReportEntry]).
Finder modToolsInReportEntry(String entryText, String text) => find.descendant(
  of: modToolsReportEntry(entryText),
  matching: find.text(text),
);

/// The appeal entry of the Reports section holding [text] (its preview
/// text, e.g. the post title or comment content, or its state text).
///
/// Finder contract for appeal entries: each is wrapped in its own
/// `Semantics(container: true)` that holds the entry's preview or state
/// text and its "Appeal" badge (a Text), plus "Appealed by ...", the quoted
/// reason and its Grant and Deny buttons (Text labels). The finder matches
/// the innermost such container holding a Text equal to [text] and a Text
/// equal to "Appeal", so it never spans a report entry for the same subject.
Finder modToolsAppealEntry(String text) {
  bool isEntry(Element element) {
    final widget = element.widget;
    return widget is Semantics &&
        widget.container &&
        _holdsText(element, (data) => data == text) &&
        _holdsText(element, (data) => data == 'Appeal');
  }

  bool holdsEntryBelow(Element root) {
    var found = false;
    void visit(Element element) {
      if (found) {
        return;
      }
      if (isEntry(element)) {
        found = true;
        return;
      }
      element.visitChildren(visit);
    }

    root.visitChildren(visit);
    return found;
  }

  return find.byElementPredicate(
    (element) => isEntry(element) && !holdsEntryBelow(element),
    description: 'appeal entry holding "$text"',
  );
}

/// [text] inside the appeal entry holding [entryText] (see
/// [modToolsAppealEntry]).
Finder modToolsInAppealEntry(String entryText, String text) => find.descendant(
  of: modToolsAppealEntry(entryText),
  matching: find.text(text),
);

// Team fixtures: the owner (viewer) owner.test, the moderator bob.test and
// the invitee carol.test of [modToolsTestCommunityDid].

const String modToolsTestOwnerDid = 'did:plc:owner1';
const String modToolsTestBobDid = 'did:plc:bob';
const String modToolsTestCarolDid = 'did:plc:carol';

/// Local noon on December 13, 2026, so the shown date is the same in any
/// host time zone.
final DateTime modToolsTestInvitationExpiry = DateTime(
  2026,
  12,
  13,
  12,
).toUtc();

/// The profiles of the team fixtures, by DID.
final Map<String, UserProfile> modToolsTeamProfiles = {
  modToolsTestOwnerDid: UserProfile(
    did: modToolsTestOwnerDid,
    handle: 'owner.test',
  ),
  modToolsTestBobDid: UserProfile(did: modToolsTestBobDid, handle: 'bob.test'),
  modToolsTestCarolDid: UserProfile(
    did: modToolsTestCarolDid,
    handle: 'carol.test',
  ),
};

/// The roster getModerators serves: owner.test as owner (unless
/// [withOwner] is false) and bob.test as moderator (unless [withBob] is
/// false).
CommunityRoster modToolsTeamRoster({
  bool withOwner = true,
  bool withBob = true,
}) {
  final since = DateTime.utc(2026, 11, 1, 12);
  return CommunityRoster(
    owner: withOwner
        ? CommunityRoleView(
            subject: modToolsTestOwnerDid,
            role: CommunityRole.owner,
            createdAt: since,
          )
        : null,
    moderators: [
      if (withBob)
        CommunityRoleView(
          subject: modToolsTestBobDid,
          role: CommunityRole.moderator,
          createdAt: since,
        ),
    ],
  );
}

/// An open invitation of [subject] to [role], sent by owner.test and
/// expiring at [modToolsTestInvitationExpiry].
InvitationView modToolsTeamInvitation({
  String id = 'inv-1',
  String subject = modToolsTestCarolDid,
  CommunityRole role = CommunityRole.moderator,
}) => InvitationView(
  id: id,
  community: modToolsTestCommunityDid,
  subject: subject,
  role: role,
  inviter: modToolsTestOwnerDid,
  createdAt: DateTime.utc(2026, 12, 6, 12),
  expiresAt: modToolsTestInvitationExpiry,
);

/// The community's roster state at [version], with owner.test and bob.test.
CommunityModerationState modToolsRosterState(int version) =>
    CommunityModerationState(
      community: modToolsTestCommunityDid,
      subject: modToolsTestCommunityDid,
      kind: CommunityModerationKind.roster,
      version: version,
      roster: const CommunityRosterState(
        owner: modToolsTestOwnerDid,
        moderators: [modToolsTestBobDid],
      ),
    );
