// CommunityReportsPage.fromJson and ReportQueueEntry: the tolerant parse of
// social.coves.community.listReports.
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/community_moderation.dart';
import 'package:coves_flutter/models/post.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

const _postUri = 'at://did:plc:alice/social.coves.community.post/p1';
const _commentUri = 'at://did:plc:bob/social.coves.community.comment/c1';
const _removedPostUri = 'at://did:plc:carol/social.coves.community.post/p2';
const _otherUri = 'at://did:plc:dave/social.coves.community.post/p3';

Map<String, dynamic> _postView() => {
  'uri': _postUri,
  'cid': 'bafypost1',
  'rkey': 'p1',
  'author': {'did': 'did:plc:alice', 'handle': 'alice.test'},
  'community': {'did': 'did:plc:community1', 'name': 'modarea'},
  'createdAt': '2026-12-01T12:00:00Z',
  'indexedAt': '2026-12-01T12:00:05Z',
  'record': {'title': 'Spam post title', 'content': 'Body'},
  'stats': {'upvotes': 0, 'downvotes': 0, 'score': 0, 'commentCount': 0},
};

Map<String, dynamic> _commentView() => {
  'uri': _commentUri,
  'cid': 'bafycomment1',
  'record': {'content': 'Rude comment text'},
  'createdAt': '2026-12-02T12:00:00Z',
  'indexedAt': '2026-12-02T12:00:05Z',
  'author': {'did': 'did:plc:bob', 'handle': 'bob.test'},
  'post': {'uri': _postUri, 'cid': 'bafypost1'},
  'stats': {'upvotes': 0, 'downvotes': 0, 'score': 0},
};

Map<String, dynamic> _entry({
  required String subject,
  String subjectType = 'post',
  List<String> reasons = const ['spam'],
  Object reportCount = 1,
  String firstReportedAt = '2026-12-03T12:00:00Z',
  String lastReportedAt = '2026-12-04T12:00:00Z',
}) => {
  'subject': subject,
  'subjectType': subjectType,
  'reasons': reasons,
  'reportCount': reportCount,
  'firstReportedAt': firstReportedAt,
  'lastReportedAt': lastReportedAt,
};

Map<String, dynamic> _appealEntry({
  required String subject,
  String subjectType = 'post',
  Map<String, dynamic>? appeal,
}) => {
  ..._entry(
    subject: subject,
    subjectType: subjectType,
    reasons: const [],
    reportCount: 0,
    firstReportedAt: '2026-12-06T09:30:00Z',
    lastReportedAt: '2026-12-06T09:30:00Z',
  ),
  'entryType': 'appeal',
  'appeal': ?appeal,
};

void main() {
  group('CommunityReportsPage.fromJson', () {
    Map<String, dynamic> page() => {
      'reports': [
        _entry(
          subject: _postUri,
          reasons: ['harassment', 'spam'],
          reportCount: 3,
          firstReportedAt: '2026-12-01T12:00:00Z',
          lastReportedAt: '2026-12-05T12:00:00Z',
        )..['post'] = _postView(),
        // Malformed: missing subject.
        _entry(subject: _otherUri)..remove('subject'),
        _entry(subject: _commentUri, subjectType: 'comment', reasons: ['other'])
          ..['comment'] = _commentView(),
        // Malformed: reportCount is a string.
        _entry(subject: _otherUri, reportCount: '2'),
        // Malformed: lastReportedAt does not parse.
        _entry(subject: _otherUri, lastReportedAt: 'not a date'),
        // A served post view that does not parse: the entry stays, without
        // its preview.
        _entry(subject: _otherUri, reasons: ['bad-preview'])
          ..['post'] = {'uri': 42},
        _entry(subject: _removedPostUri)..['postState'] = 'removed',
        _entry(subject: _otherUri, reasons: ['brigading']),
      ],
      'cursor': 'c2',
    };

    test('B1 keeps the five valid entries in order with their fields, skips '
        'the malformed ones and keeps the cursor', () {
      final parsed = CommunityReportsPage.fromJson(page());

      expect(
        [for (final entry in parsed.reports) entry.subject],
        [
          'at://did:plc:alice/social.coves.community.post/p1',
          'at://did:plc:bob/social.coves.community.comment/c1',
          'at://did:plc:dave/social.coves.community.post/p3',
          'at://did:plc:carol/social.coves.community.post/p2',
          'at://did:plc:dave/social.coves.community.post/p3',
        ],
      );
      expect(parsed.cursor, 'c2');

      final post = parsed.reports[0];
      expect(post.subjectType, 'post');
      expect(post.post?.uri, _postUri);
      expect(post.post?.title, 'Spam post title');
      expect(post.reasons, ['harassment', 'spam']);
      expect(post.reportCount, 3);
      expect(post.firstReportedAt, DateTime.utc(2026, 12, 1, 12));
      expect(post.lastReportedAt, DateTime.utc(2026, 12, 5, 12));

      final comment = parsed.reports[1];
      expect(comment.subjectType, 'comment');
      expect(comment.comment?.uri, _commentUri);
      expect(comment.comment?.record?.content, 'Rude comment text');
      expect(comment.reportCount, 1);
      expect(comment.post, isNull);

      final badPreview = parsed.reports[2];
      expect(badPreview.reasons, ['bad-preview']);
      expect(badPreview.post, isNull);

      final removed = parsed.reports[3];
      expect(removed.post, isNull);
      expect(removed.postState, 'removed');

      final unknownReason = parsed.reports[4];
      expect(unknownReason.reasons, ['brigading']);
    });

    test('a malformed comment preview or a non-object preview leaves the '
        'entry without its preview', () {
      final parsed = CommunityReportsPage.fromJson({
        'reports': [
          _entry(subject: _commentUri, subjectType: 'comment')
            ..['comment'] = {'uri': 42},
          _entry(subject: _postUri)..['post'] = 'not an object',
        ],
      });

      expect(
        [
          for (final entry in parsed.reports)
            (entry.subject, entry.post, entry.comment),
        ],
        [(_commentUri, null, null), (_postUri, null, null)],
      );
    });

    test('logs the count of dropped entries without their fields', () {
      final logLines = <String>[];
      final originalDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        logLines.add(message ?? '');
      };
      addTearDown(() => debugPrint = originalDebugPrint);

      CommunityReportsPage.fromJson(page());

      final output = logLines.join('\n');
      expect(output, contains('listReports dropped 3 of 8 malformed entries'));
      expect(output, isNot(contains('did:plc')));
    });

    test('B1 a page without reports throws FormatException', () {
      expect(
        () => CommunityReportsPage.fromJson({'cursor': 'c2'}),
        throwsFormatException,
      );
    });
  });

  group('listReports appeal entries', () {
    test('B1 parses report and appeal entries, reads the appeal fields and '
        'skips an appeal without its appeal and an unknown entry type', () {
      final parsed = CommunityReportsPage.fromJson({
        'reports': [
          _entry(subject: _postUri),
          _entry(subject: _commentUri, subjectType: 'comment')
            ..['entryType'] = 'report',
          _appealEntry(
            subject: _removedPostUri,
            appeal: {
              'appealId': '41',
              'appellant': 'did:plc:carol',
              'reason': 'This is a cooking photo, not NSFW.',
              'createdAt': '2026-12-06T09:30:00Z',
            },
          ),
          // Malformed: an appeal entry without its appeal.
          _appealEntry(subject: _otherUri),
          // Unknown entry type.
          _entry(subject: _otherUri)..['entryType'] = 'escalation',
          _appealEntry(
            subject: _commentUri,
            subjectType: 'comment',
            appeal: {
              'appealId': '42',
              'appellant': 'did:plc:bob',
              'createdAt': '2026-12-07T18:45:10Z',
            },
          ),
        ],
      });

      expect(
        [for (final entry in parsed.reports) (entry.subject, entry.entryType)],
        [
          (
            'at://did:plc:alice/social.coves.community.post/p1',
            ReportQueueEntryType.report,
          ),
          (
            'at://did:plc:bob/social.coves.community.comment/c1',
            ReportQueueEntryType.report,
          ),
          (
            'at://did:plc:carol/social.coves.community.post/p2',
            ReportQueueEntryType.appeal,
          ),
          (
            'at://did:plc:bob/social.coves.community.comment/c1',
            ReportQueueEntryType.appeal,
          ),
        ],
      );
      expect(parsed.reports[0].appeal, isNull);
      expect(parsed.reports[1].appeal, isNull);

      final appeal = parsed.reports[2].appeal;
      expect(appeal?.appealId, '41');
      expect(appeal?.appellant, 'did:plc:carol');
      expect(appeal?.reason, 'This is a cooking photo, not NSFW.');
      expect(appeal?.createdAt, DateTime.utc(2026, 12, 6, 9, 30));

      final withoutReason = parsed.reports[3].appeal;
      expect(withoutReason?.appealId, '42');
      expect(withoutReason?.appellant, 'did:plc:bob');
      expect(withoutReason?.reason, isNull);
      expect(withoutReason?.createdAt, DateTime.utc(2026, 12, 7, 18, 45, 10));
    });

    ReportQueueEntry appealOn({
      PostView? post,
      CommentView? comment,
      String? postState,
      required String appellant,
    }) => ReportQueueEntry(
      entryType: ReportQueueEntryType.appeal,
      appeal: CommunityAppealView(
        appealId: '41',
        appellant: appellant,
        createdAt: DateTime.utc(2026, 12, 6, 9, 30),
      ),
      subject: comment != null ? _commentUri : _postUri,
      subjectType: comment != null ? 'comment' : 'post',
      post: post,
      postState: postState,
      comment: comment,
      reasons: const [],
      reportCount: 0,
      firstReportedAt: DateTime.utc(2026, 12, 6, 9, 30),
      lastReportedAt: DateTime.utc(2026, 12, 6, 9, 30),
    );

    for (final row in [
      (
        name: 'served post by the appellant',
        entry: () => appealOn(
          post: PostView.fromJson(_postView()),
          appellant: 'did:plc:alice',
        ),
        label: 'alice.test',
      ),
      (
        name: 'served comment by the appellant',
        entry: () => appealOn(
          comment: CommentView.fromJson(_commentView()),
          appellant: 'did:plc:bob',
        ),
        label: 'bob.test',
      ),
      (
        name: 'no served view',
        entry: () => appealOn(postState: 'removed', appellant: 'did:plc:alice'),
        label: 'did:plc:alice',
      ),
      (
        name: 'served post by a different author',
        entry: () => appealOn(
          post: PostView.fromJson(_postView()),
          appellant: 'did:plc:mallory',
        ),
        label: 'did:plc:mallory',
      ),
    ]) {
      test('B2 appellantLabel with ${row.name} is ${row.label}', () {
        expect(row.entry().appellantLabel, row.label);
      });
    }
  });
}
