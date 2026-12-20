// Reply-preview fixtures P (a post) and C (a comment with one reply),
// shared by the reply screen's preview tests and the feed-card guards.
import 'package:coves_flutter/models/comment.dart';
import 'package:coves_flutter/models/facet.dart';
import 'package:coves_flutter/models/post.dart';

import 'reply_screen_test_harness.dart';

// 2025-01-01T00:00Z; the month and day are the defaults.
final previewCreatedAt = DateTime.utc(2025);
final previewCurrentTime = DateTime.utc(2025, 1, 1, 5);

const previewPostTitle = 'Preview post title';
const previewPostText = 'Preview post body text.';
const previewPostAuthorHandle = 'preview.author.test';

/// Fixture P, with an optional [embed], the self-applied sensitive label,
/// an optional body [text] and its [facets], a [title] (null for none) and
/// the author's [displayName].
FeedViewPost previewPost({
  PostEmbed? embed,
  bool sensitive = false,
  String text = previewPostText,
  String? title = previewPostTitle,
  List<RichTextFacet>? facets,
  String? displayName,
}) => FeedViewPost(
  post: PostView(
    uri: testPostUri,
    cid: testPostCid,
    rkey: '123',
    author: AuthorView(
      did: 'did:plc:preview',
      handle: previewPostAuthorHandle,
      displayName: displayName,
    ),
    community: CommunityRef(did: 'did:plc:community', name: 'tidepools'),
    createdAt: previewCreatedAt,
    indexedAt: previewCreatedAt,
    record: PostRecord(
      title: title,
      content: text,
      facets: facets,
      labels: sensitive ? const ['nsfw'] : const [],
    ),
    stats: PostStats(upvotes: 3, downvotes: 0, score: 3, commentCount: 1),
    embed: embed,
  ),
);

/// The thumbnail of [previewLinkEmbed].
const previewLinkThumb = 'https://cdn.test/story-thumb.jpg';

/// An external link embed to https://example.org/story with a thumbnail.
PostEmbed previewLinkEmbed() => PostEmbed.fromJson({
  r'$type': 'social.coves.embed.external#view',
  'external': {'uri': 'https://example.org/story', 'thumb': previewLinkThumb},
});

CommentView previewCommentView({
  required String id,
  required String? body,
  required String handle,
  String? displayName,
  String? did,
  int score = 0,
  int replyCount = 0,
  bool deleted = false,
  PostEmbed? embed,
  List<RichTextFacet>? facets,
}) => CommentView(
  uri: 'at://did:plc:$id/social.coves.community.comment/$id',
  cid: 'cid-$id',
  record: deleted ? null : CommentRecord(content: body!, facets: facets),
  isDeleted: deleted,
  deletionReason: deleted ? 'author' : null,
  createdAt: previewCreatedAt,
  indexedAt: previewCreatedAt,
  author: AuthorView(
    did: did ?? 'did:plc:$id',
    handle: handle,
    displayName: displayName,
  ),
  post: CommentRef(uri: testPostUri, cid: testPostCid),
  stats: CommentStats(upvotes: score, score: score, replyCount: replyCount),
  parsedEmbed: embed,
);

/// Fixture C; with [nestedDeleted] the reply is a deleted placeholder, and
/// [firstEmbed] goes on the first comment.
ThreadViewComment previewCommentChain({
  bool nestedDeleted = false,
  PostEmbed? firstEmbed,
}) => ThreadViewComment(
  comment: previewCommentView(
    id: 'first',
    body: 'First comment body.',
    handle: 'first.commenter.test',
    score: 5,
    replyCount: 1,
    embed: firstEmbed,
  ),
  replies: [
    ThreadViewComment(
      comment: nestedDeleted
          ? previewCommentView(
              id: 'second',
              body: null,
              handle: 'handle.invalid',
              deleted: true,
            )
          : previewCommentView(
              id: 'second',
              body: 'Nested reply body.',
              handle: 'second.commenter.test',
              score: 2,
            ),
    ),
  ],
);

/// The body of [previewSpoilerComment]: its middle line is a spoiler.
const previewSpoilerCommentBody = 'Nobody guessed\nRosebud\nwas the sled';

/// A single comment whose middle line, "Rosebud" (UTF-8 bytes 15 to 22),
/// is a spoiler, shown concealed as "xxxxxxx". No other text has an "x".
ThreadViewComment previewSpoilerComment() => ThreadViewComment(
  comment: previewCommentView(
    id: 'spoiler',
    body: previewSpoilerCommentBody,
    handle: 'spoiler.commenter.test',
    facets: _previewSpoilerFacets,
  ),
);

/// The spoiler on "Rosebud", UTF-8 bytes 15 to 22 of
/// [previewSpoilerCommentBody] and of [previewSpoilerPostBody].
const _previewSpoilerFacets = [
  RichTextFacet(
    index: ByteSlice(byteStart: 15, byteEnd: 22),
    features: [SpoilerFacetFeature()],
  ),
];

/// The body of [previewSpoilerPost]: five lines, one more than Peek shows,
/// the second a spoiler.
const previewSpoilerPostBody =
    'Nobody guessed\nRosebud\nwas the sled\nby the fire\nlate at night';

/// Fixture P with [previewSpoilerPostBody], its "Rosebud" a spoiler shown
/// concealed as "xxxxxxx". No other text has an "x".
FeedViewPost previewSpoilerPost() =>
    previewPost(text: previewSpoilerPostBody, facets: _previewSpoilerFacets);

/// 40 sentences in one paragraph: far more than 4 lines at any phone width.
final previewLongText = [
  for (var i = 1; i <= 40; i++) 'Long sentence $i keeps the parent going.',
].join(' ');

/// A single comment whose body is [previewLongText].
ThreadViewComment previewLongComment() => ThreadViewComment(
  comment: previewCommentView(
    id: 'long',
    body: previewLongText,
    handle: 'long.commenter.test',
  ),
);

/// The opening of [previewTappableComment] and [previewTappablePost]: a
/// link on "example.org", a mention of "@alice.test" (did:plc:alice) and a
/// concealed spoiler on "Rosebud" (shown as "xxxxxxx"), all within its
/// first line or two.
const previewTappableOpening = 'See example.org, ask @alice.test, Rosebud. ';

/// The link, mention and spoiler facets of [previewTappableOpening].
List<RichTextFacet> _previewTappableFacets() {
  const body = previewTappableOpening;
  RichTextFacet on(String word, FacetFeature feature) {
    final start = body.indexOf(word);
    return RichTextFacet(
      index: ByteSlice(byteStart: start, byteEnd: start + word.length),
      features: [feature],
    );
  }

  return [
    on('example.org', const LinkFacetFeature(uri: 'https://example.org/story')),
    on('@alice.test', const MentionFacetFeature(did: 'did:plc:alice')),
    on('Rosebud', const SpoilerFacetFeature()),
  ];
}

/// A comment starting with [previewTappableOpening], then [previewLongText].
ThreadViewComment previewTappableComment() => ThreadViewComment(
  comment: previewCommentView(
    id: 'tappable',
    body: '$previewTappableOpening$previewLongText',
    handle: 'tappable.commenter.test',
    facets: _previewTappableFacets(),
  ),
);

/// Fixture P whose body starts with [previewTappableOpening], then
/// [previewLongText].
FeedViewPost previewTappablePost() => previewPost(
  text: '$previewTappableOpening$previewLongText',
  facets: _previewTappableFacets(),
);

/// The uri [previewCommentView] gives the comment [id].
String previewCommentUri(String id) =>
    'at://did:plc:$id/social.coves.community.comment/$id';

/// The body of ancestor [n] of [previewAncestorChain]: starts with
/// "Ancestor n body:" and runs to several lines at phone widths.
String previewAncestorText(int n) =>
    'Ancestor $n body: ${'It goes on about the tide pools for a while. ' * 5}'
        .trim();

/// [count] ancestors, root first: ids a1 to aN, display names
/// "Commenter n", handles "an.commenter.test", bodies
/// [previewAncestorText].
List<ThreadViewComment> previewAncestorChain(int count) => [
  for (var n = 1; n <= count; n++)
    ThreadViewComment(
      comment: previewCommentView(
        id: 'a$n',
        body: previewAncestorText(n),
        handle: 'a$n.commenter.test',
        displayName: 'Commenter $n',
      ),
    ),
];
