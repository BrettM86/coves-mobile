// Report queue fixtures for the Mod tools Reports section tests: the
// entries listReports serves for [modToolsTestCommunityDid] and the stubs
// the removal and dismissal sheets send through.

import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:coves_flutter/models/post_get_result.dart';
import 'package:mockito/mockito.dart';

import 'comment_removal_fixtures.dart';
import 'mod_tools_harness.dart';
import 'test_mocks.dart';

const String reportPostUri =
    'at://did:plc:alice/social.coves.community.post/p1';
const String reportPostTitle = 'Spam post title';
const String reportCommentUri =
    'at://did:plc:bob/social.coves.community.comment/c1';
const String reportCommentText = 'Rude comment text';
const String reportBlockedPostUri =
    'at://did:plc:carol/social.coves.community.post/p2';
const String reportUnknownReasonPostUri =
    'at://did:plc:dave/social.coves.community.post/p3';
const String reportUnknownReasonPostTitle = 'Brigaded post title';
const String reportPage2PostUri =
    'at://did:plc:erin/social.coves.community.post/p4';
const String reportPage2PostTitle = 'Second page post title';

/// Three hours before now, so the entry reads "Last reported 3h".
DateTime reportThreeHoursAgo() =>
    DateTime.now().toUtc().subtract(const Duration(hours: 3));

/// A post of [modToolsTestCommunityDid] at [uri] titled [title], served
/// with [viewer] (none by default).
PostView reportPostView({
  String uri = reportPostUri,
  String title = reportPostTitle,
  String authorHandle = 'alice.test',
  ViewerState? viewer,
}) => PostView(
  uri: uri,
  cid: 'cid-${uri.split('/').last}',
  rkey: uri.split('/').last,
  author: AuthorView(did: uri.split('/')[2], handle: authorHandle),
  community: CommunityRef(did: modToolsTestCommunityDid, name: 'modarea'),
  createdAt: DateTime.utc(2026, 12, 1, 12),
  indexedAt: DateTime.utc(2026, 12, 1, 12),
  record: PostRecord(title: title, content: 'Body of $title'),
  stats: PostStats(upvotes: 0, downvotes: 0, score: 0, commentCount: 0),
  viewer: viewer,
);

/// A post entry with [post] (the spam post by default), reported for
/// [reasons] [reportCount] times, last three hours ago.
ReportQueueEntry reportPostEntry({
  PostView? post,
  List<String> reasons = const ['harassment', 'spam'],
  int reportCount = 3,
}) {
  final served = post ?? reportPostView();
  return ReportQueueEntry(
    subject: served.uri,
    subjectType: 'post',
    post: served,
    reasons: reasons,
    reportCount: reportCount,
    firstReportedAt: DateTime.utc(2026, 12, 1, 12),
    lastReportedAt: reportThreeHoursAgo(),
  );
}

/// The comment entry: "Rude comment text", reported once.
ReportQueueEntry reportCommentEntry() => ReportQueueEntry(
  subject: reportCommentUri,
  subjectType: 'comment',
  comment: fixtureComment(
    uri: reportCommentUri,
    authorDid: 'did:plc:bob',
    text: reportCommentText,
  ),
  reasons: const ['other'],
  reportCount: 1,
  firstReportedAt: DateTime.utc(2026, 12, 1, 12),
  lastReportedAt: reportThreeHoursAgo(),
);

/// A post entry reported only for the reason "brigading", which the app
/// does not know.
ReportQueueEntry reportUnknownReasonEntry() => reportPostEntry(
  post: reportPostView(
    uri: reportUnknownReasonPostUri,
    title: reportUnknownReasonPostTitle,
    authorHandle: 'dave.test',
  ),
  reasons: const ['brigading'],
  reportCount: 2,
);

/// The entry served on page 2 (cursor "c2").
ReportQueueEntry reportPage2Entry() => reportPostEntry(
  post: reportPostView(
    uri: reportPage2PostUri,
    title: reportPage2PostTitle,
    authorHandle: 'erin.test',
  ),
  reasons: const ['spam'],
  reportCount: 1,
);

/// An entry with no served view: [subject] of [subjectType] in the state
/// [postState] or [commentState].
ReportQueueEntry reportStateEntry({
  String subject = reportBlockedPostUri,
  String subjectType = 'post',
  String? postState,
  String? commentState,
}) => ReportQueueEntry(
  subject: subject,
  subjectType: subjectType,
  postState: postState,
  commentState: commentState,
  reasons: const ['spam'],
  reportCount: 2,
  firstReportedAt: DateTime.utc(2026, 12, 1, 12),
  lastReportedAt: reportThreeHoursAgo(),
);

/// Stubs the community removal of the post at [postUri]: its community
/// state at version 3, removePost applied, and the re-read post removed by
/// the community.
void stubReportPostRemoval(
  MockCovesApiService api, {
  String postUri = reportPostUri,
}) {
  when(api.getCommunityState(postUri, community: anyNamed('community')))
      .thenAnswer(
        (_) async => CommunityModerationState(
          community: modToolsTestCommunityDid,
          subject: postUri,
          kind: CommunityModerationKind.post,
          version: 3,
          postStatus: CommunityPostStatus.accepted,
        ),
      );
  when(
    api.removePost(
      subjectUri: anyNamed('subjectUri'),
      code: anyNamed('code'),
      reason: anyNamed('reason'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer(
    (_) async => CommunityMutationResult(
      uri: postUri,
      version: 4,
      actionId: 'A1',
      alreadyApplied: false,
    ),
  );
  provideDummy<PostGetResult>(PostGetCommunityRemoved(uri: postUri));
  when(api.getPost(postUri))
      .thenAnswer((_) async => PostGetCommunityRemoved(uri: postUri));
}

/// Stubs the community removal of [reportCommentUri]: its community state
/// at version 3 and removeComment applied.
void stubReportCommentRemoval(MockCovesApiService api) {
  when(
    api.getCommunityState(reportCommentUri, community: anyNamed('community')),
  ).thenAnswer(
    (_) async => const CommunityModerationState(
      community: modToolsTestCommunityDid,
      subject: reportCommentUri,
      kind: CommunityModerationKind.comment,
      version: 3,
      commentRemoved: false,
    ),
  );
  when(
    api.removeComment(
      subjectUri: anyNamed('subjectUri'),
      code: anyNamed('code'),
      reason: anyNamed('reason'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer(
    (_) async => const CommunityMutationResult(
      uri: reportCommentUri,
      version: 4,
      actionId: 'A2',
      alreadyApplied: false,
    ),
  );
}

/// Stubs dismissReports with [answer] (3 reports dismissed by default).
void stubReportDismissal(
  MockCovesApiService api, {
  Future<int> Function()? answer,
}) {
  when(
    api.dismissReports(
      community: anyNamed('community'),
      subject: anyNamed('subject'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer((_) => answer == null ? Future.value(3) : answer());
}

/// Each dismissReports call: community, subject.
List<(Object?, Object?)> reportDismissals(MockCovesApiService api) {
  final captured = verify(
    api.dismissReports(
      community: captureAnyNamed('community'),
      subject: captureAnyNamed('subject'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).captured;
  return [
    for (var i = 0; i + 1 < captured.length; i += 2)
      (captured[i], captured[i + 1]),
  ];
}

// Appeal entries: open appeals of the community's NSFW label, as
// listReports serves them, and the stubs Grant and Deny send through.

const String appealReason = 'This is a cooking photo, not NSFW.';

/// An appeal entry on [subject] of [subjectType] with the served [post] or
/// [comment] (or none, with [postState]), filed by [appellant] with
/// [reason] (none when null).
ReportQueueEntry appealEntry({
  String subject = reportPostUri,
  String subjectType = 'post',
  PostView? post,
  String? postState,
  CommentView? comment,
  String appealId = '41',
  String appellant = 'did:plc:alice',
  String? reason = appealReason,
}) => ReportQueueEntry(
  entryType: ReportQueueEntryType.appeal,
  appeal: CommunityAppealView(
    appealId: appealId,
    appellant: appellant,
    reason: reason,
    createdAt: reportThreeHoursAgo(),
  ),
  subject: subject,
  subjectType: subjectType,
  post: post,
  postState: postState,
  comment: comment,
  reasons: const [],
  reportCount: 0,
  firstReportedAt: reportThreeHoursAgo(),
  lastReportedAt: reportThreeHoursAgo(),
);

/// The appeal by alice (the author) of the spam post, served with its view.
ReportQueueEntry appealPostEntry() => appealEntry(post: reportPostView());

/// The appeal by bob (the author) of the rude comment, served with its view.
ReportQueueEntry appealCommentEntry() => appealEntry(
  subject: reportCommentUri,
  subjectType: 'comment',
  comment: fixtureComment(
    uri: reportCommentUri,
    authorDid: 'did:plc:bob',
    text: reportCommentText,
  ),
  appellant: 'did:plc:bob',
);

/// The appeal of [reportBlockedPostUri], served with no view: its author is
/// blocked.
ReportQueueEntry appealBlockedPostEntry() => appealEntry(
  subject: reportBlockedPostUri,
  postState: 'blocked',
  appellant: 'did:plc:carol',
);

/// Stubs the community state of [subject] (a [kind] at version 5) and
/// retractCommunityContentLabel, which answers with [alreadyApplied].
void stubAppealLabelRetraction(
  MockCovesApiService api, {
  String subject = reportPostUri,
  CommunityModerationKind kind = CommunityModerationKind.post,
  bool alreadyApplied = false,
}) {
  when(
    api.getCommunityState(subject, community: anyNamed('community')),
  ).thenAnswer(
    (_) async => CommunityModerationState(
      community: modToolsTestCommunityDid,
      subject: subject,
      kind: kind,
      version: 5,
      postStatus: kind == CommunityModerationKind.post
          ? CommunityPostStatus.accepted
          : null,
      commentRemoved: kind == CommunityModerationKind.comment ? false : null,
    ),
  );
  when(
    api.retractCommunityContentLabel(
      subject: anyNamed('subject'),
      expectedVersion: anyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer(
    (_) async => CommunityMutationResult(
      uri: 'at://did:plc:community1/social.coves.community.contentLabel/l1',
      version: 6,
      actionId: alreadyApplied ? null : 'A3',
      alreadyApplied: alreadyApplied,
    ),
  );
}

/// Each retractCommunityContentLabel call: subject, expectedVersion.
List<(Object?, Object?)> labelRetractions(MockCovesApiService api) {
  final captured = verify(
    api.retractCommunityContentLabel(
      subject: captureAnyNamed('subject'),
      expectedVersion: captureAnyNamed('expectedVersion'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).captured;
  return [
    for (var i = 0; i + 1 < captured.length; i += 2)
      (captured[i], captured[i + 1]),
  ];
}

/// Stubs denyCommunityAppeal: each call takes the next of [answers] (the
/// last one repeats); appeal 41 denied when none are given.
void stubAppealDenial(
  MockCovesApiService api, {
  List<Future<CommunityAppealDenial> Function()> answers = const [],
}) {
  var call = 0;
  when(
    api.denyCommunityAppeal(
      appealId: anyNamed('appealId'),
      idempotencyKey: anyNamed('idempotencyKey'),
    ),
  ).thenAnswer((_) {
    if (answers.isEmpty) {
      return Future.value(appealDenied());
    }
    final answer = answers[call < answers.length ? call : answers.length - 1];
    call++;
    return answer();
  });
}

/// The answer of a denied appeal [appealId].
CommunityAppealDenial appealDenied({String appealId = '41'}) =>
    CommunityAppealDenial(
      appealId: appealId,
      status: 'resolved',
      outcome: 'denied',
      resolvedAt: DateTime.utc(2026, 12, 8, 12),
    );

/// Each denyCommunityAppeal call: appealId, idempotencyKey.
List<(Object?, Object?)> appealDenials(MockCovesApiService api) {
  final captured = verify(
    api.denyCommunityAppeal(
      appealId: captureAnyNamed('appealId'),
      idempotencyKey: captureAnyNamed('idempotencyKey'),
    ),
  ).captured;
  return [
    for (var i = 0; i + 1 < captured.length; i += 2)
      (captured[i], captured[i + 1]),
  ];
}
