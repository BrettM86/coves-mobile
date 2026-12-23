import 'package:coves_flutter/utils/web_link_parser.dart';
import 'package:flutter_test/flutter_test.dart';

/// The two ways a Coves web path reaches the app: the web origin (App Links /
/// Universal Links) and the custom scheme.
const _origins = <({String name, String prefix})>[
  (name: 'web origin', prefix: 'https://coves.social'),
  (name: 'custom scheme', prefix: 'social.coves:'),
];

void main() {
  const parser = WebLinkParser(webUrl: 'https://coves.social');

  for (final origin in _origins) {
    final post = '${origin.prefix}/c/gaming/post/alice.example/abc';
    test('only valid comment anchors focus a post (${origin.name})', () {
      final link = parser.parse(
        Uri.parse('$post?ref=share#comment-xyz'),
      ) as CommentLinkDestination;
      expect(link.commenter, isNull);
      expect(link.commentRkey, 'xyz');
      for (final fragment in [
        'other',
        'comment-',
        'comment-..',
        'comment-a%2Fb',
        'comment-%FF',
      ]) {
        expect(
          parser.parse(Uri.parse('$post#$fragment')),
          isA<PostLinkDestination>(),
        );
      }
    });

    test('canonical comment wins over a fragment (${origin.name})', () {
      final link = parser.parse(
        Uri.parse('$post/comment/bob.example/xyz#comment-other'),
      ) as CommentLinkDestination;
      expect(link.commenter, 'bob.example');
      expect(link.commentRkey, 'xyz');
    });
  }

  group('B1 community links parse to a community destination', () {
    const rows = <({String description, String path, String identifier})>[
      (description: 'bare local name', path: '/c/gaming', identifier: 'gaming'),
      (
        description: 'remote name@origin',
        path: '/c/comicstrips@lemmy.world',
        identifier: 'comicstrips@lemmy.world',
      ),
      (
        description: 'community handle',
        path: '/c/c-gaming.coves.social',
        identifier: 'c-gaming.coves.social',
      ),
      (
        description: 'bare DID',
        path: '/c/did:plc:abc123',
        identifier: 'did:plc:abc123',
      ),
      (
        description: 'percent-encoded @ is decoded once',
        path: '/c/comicstrips%40lemmy.world',
        identifier: 'comicstrips@lemmy.world',
      ),
      (
        description: 'percent-encoded DID colons are decoded once',
        path: '/c/did%3Aplc%3Aabc123',
        identifier: 'did:plc:abc123',
      ),
    ];

    for (final origin in _origins) {
      for (final row in rows) {
        test('${row.description} (${origin.name})', () {
          final result = parser.parse(Uri.parse('${origin.prefix}${row.path}'));

          expect(result, isA<CommunityLinkDestination>());
          final destination = result as CommunityLinkDestination;
          expect(destination.identifier, row.identifier);
          expect(Uri.parse(destination.location).pathSegments, [
            'community',
            row.identifier,
          ]);
        });
      }
    }
  });

  group('B2 profile links parse to a profile destination', () {
    const rows = <({String description, String path, String actor})>[
      (
        description: '/profile with a handle',
        path: '/profile/alice.coves.social',
        actor: 'alice.coves.social',
      ),
      (
        description: '/profile with a DID',
        path: '/profile/did:plc:abc123',
        actor: 'did:plc:abc123',
      ),
      (
        description: '/u with a handle',
        path: '/u/alice.coves.social',
        actor: 'alice.coves.social',
      ),
      (
        description: '/u with a DID',
        path: '/u/did:plc:abc123',
        actor: 'did:plc:abc123',
      ),
      (
        description: 'a dotted handle whose first label is a reserved word',
        path: '/profile/settings.example.com',
        actor: 'settings.example.com',
      ),
      (
        description: 'percent-encoded DID colons are decoded once',
        path: '/profile/did%3Aplc%3Aabc123',
        actor: 'did:plc:abc123',
      ),
    ];

    for (final origin in _origins) {
      for (final row in rows) {
        test('${row.description} (${origin.name})', () {
          final result = parser.parse(Uri.parse('${origin.prefix}${row.path}'));

          expect(result, isA<ProfileLinkDestination>());
          final destination = result as ProfileLinkDestination;
          expect(destination.actor, row.actor);
          expect(Uri.parse(destination.location).pathSegments, [
            'profile',
            row.actor,
          ]);
        });
      }
    }
  });

  group('B3 well-formed paths the app does not open are unsupported', () {
    const rows = <({String description, String path})>[
      (description: 'profile settings page', path: '/profile/settings'),
      (description: 'profile blocks page', path: '/profile/blocks'),
      (description: 'community settings subpage', path: '/c/gaming/settings'),
      (description: 'community RSS subpage', path: '/c/gaming/rss'),
      (description: 'root', path: '/'),
      (description: 'top-level settings', path: '/settings'),
      (description: 'login', path: '/login'),
      (
        description: 'profile subpage',
        path: '/profile/alice.coves.social/comments',
      ),
      (description: '/u subpage', path: '/u/alice.coves.social/x'),
      (description: '/c with no community', path: '/c'),
      (description: '/profile with no actor', path: '/profile'),
      (description: '/u with no actor', path: '/u'),
    ];

    for (final origin in _origins) {
      for (final row in rows) {
        test('${row.description} (${origin.name})', () {
          final result = parser.parse(Uri.parse('${origin.prefix}${row.path}'));

          expect(result, isA<UnsupportedWebLink>());
        });
      }
    }
  });

  group('B4 links outside the origin or grammar are malformed', () {
    const originRows = <({String description, String uri})>[
      (description: 'wrong scheme', uri: 'http://coves.social/c/x'),
      (description: 'foreign host', uri: 'https://evil.example/c/x'),
      (description: 'unexpected port', uri: 'https://coves.social:8443/c/x'),
      (description: 'userinfo', uri: 'https://user@coves.social/c/x'),
      (
        description: 'custom scheme with an authority',
        uri: 'social.coves://c/x',
      ),
    ];

    for (final row in originRows) {
      test(row.description, () {
        expect(parser.parse(Uri.parse(row.uri)), isA<MalformedWebLink>());
      });
    }

    const segmentRows = <({String description, String path})>[
      (description: 'encoded slash in a segment', path: '/c/a%2Fb'),
      (description: 'encoded slash in a profile segment', path: '/u/a%2Fb'),
      (description: 'encoded question mark', path: '/c/a%3Fb'),
      (description: 'encoded hash', path: '/c/a%23b'),
      (description: 'encoded backslash', path: '/c/a%5Cb'),
      (description: 'encoded newline', path: '/c/a%0Ab'),
      (description: 'encoded NUL', path: '/c/a%00b'),
      (description: 'double-encoded slash', path: '/c/a%252Fb'),
      (
        description: 'double-encoded @ in a community',
        path: '/c/comicstrips%2540lemmy.world',
      ),
      (
        description: 'double-encoded slash in a profile DID',
        path: '/profile/did:plc:a%252Fb',
      ),
      (
        description: 'double-encoded slash in a /u DID',
        path: '/u/did:plc:a%252Fb',
      ),
      (
        description: 'double-encoded slash in a community DID',
        path: '/c/did:plc:a%252Fb',
      ),
      (description: 'empty segment from /c/.', path: '/c/.'),
      (
        description: 'underscore in a handle',
        path: '/profile/alice_example.com',
      ),
      (description: 'DID with an empty identifier', path: '/profile/did:plc:'),
      (
        description: 'dotted value that is not a hostname',
        path: '/profile/3.30pm',
      ),
      (description: 'underscore in a community name', path: '/c/bad_name'),
      (
        description: 'remote origin that is not a hostname',
        path: '/c/gaming@localhost',
      ),
    ];

    for (final origin in _origins) {
      for (final row in segmentRows) {
        test('${row.description} (${origin.name})', () {
          final result = parser.parse(Uri.parse('${origin.prefix}${row.path}'));

          expect(result, isA<MalformedWebLink>());
        });
      }
    }

    const traversalRows = <({String description, String uri})>[
      (
        description: 'encoded dot-dot traversal on the custom scheme',
        uri: 'social.coves:/c/%2E%2E/settings',
      ),
      (
        description: 'dot-dot on the web origin',
        uri: 'https://coves.social/c/..',
      ),
    ];

    for (final row in traversalRows) {
      test('${row.description} is never a destination', () {
        expect(
          parser.parse(Uri.parse(row.uri)),
          isNot(isA<WebLinkDestination>()),
        );
      });
    }

    test('host comparison ignores case', () {
      final result = parser.parse(Uri.parse('https://Coves.Social/c/gaming'));

      expect(result, isA<CommunityLinkDestination>());
      final destination = result as CommunityLinkDestination;
      expect(destination.identifier, 'gaming');
      expect(Uri.parse(destination.location).pathSegments, [
        'community',
        'gaming',
      ]);
    });

    group('configured origin with a port', () {
      const local = WebLinkParser(webUrl: 'http://127.0.0.1:8080');

      test('matching port is a destination', () {
        final result = local.parse(Uri.parse('http://127.0.0.1:8080/c/gaming'));

        expect(result, isA<CommunityLinkDestination>());
        final destination = result as CommunityLinkDestination;
        expect(destination.identifier, 'gaming');
        expect(Uri.parse(destination.location).pathSegments, [
          'community',
          'gaming',
        ]);
      });

      test('different port is malformed', () {
        expect(
          local.parse(Uri.parse('http://127.0.0.1:9090/c/gaming')),
          isA<MalformedWebLink>(),
        );
      });
    });
  });

  group('B5 post and comment links parse to typed destinations', () {
    final longRkey = 'a' * 512;
    final rows =
        <
          ({
            String description,
            String path,
            String owner,
            String rkey,
            ({String commenter, String commentRkey})? comment,
          })
        >[
          (
            description: 'post with a handle owner',
            path: '/c/gaming/post/alice.coves.social/3kpost',
            owner: 'alice.coves.social',
            rkey: '3kpost',
            comment: null,
          ),
          (
            description: 'post with a DID owner in a name@origin community',
            path: '/c/gaming@coves.social/post/did:plc:alicecoves/3kpost',
            owner: 'did:plc:alicecoves',
            rkey: '3kpost',
            comment: null,
          ),
          (
            description: 'post rkey with every allowed punctuation mark',
            path: '/c/gaming/post/alice.coves.social/a_b-1:~.x',
            owner: 'alice.coves.social',
            rkey: 'a_b-1:~.x',
            comment: null,
          ),
          (
            description: 'post rkey of 512 characters',
            path: '/c/gaming/post/alice.coves.social/$longRkey',
            owner: 'alice.coves.social',
            rkey: longRkey,
            comment: null,
          ),
          (
            description: 'comment with handle owner and handle commenter',
            path:
                '/c/gaming/post/alice.coves.social/3kpost'
                '/comment/bob.coves.social/3kcomment',
            owner: 'alice.coves.social',
            rkey: '3kpost',
            comment: (commenter: 'bob.coves.social', commentRkey: '3kcomment'),
          ),
          (
            description: 'comment with a DID commenter',
            path:
                '/c/gaming/post/alice.coves.social/3kpost'
                '/comment/did:plc:bobcoves/3kcomment',
            owner: 'alice.coves.social',
            rkey: '3kpost',
            comment: (commenter: 'did:plc:bobcoves', commentRkey: '3kcomment'),
          ),
        ];

    for (final origin in _origins) {
      for (final row in rows) {
        test('${row.description} (${origin.name})', () {
          final result = parser.parse(Uri.parse('${origin.prefix}${row.path}'));

          final comment = row.comment;
          if (comment == null) {
            expect(result, isA<PostLinkDestination>());
            final destination = result as PostLinkDestination;
            expect(destination.owner, row.owner);
            expect(destination.rkey, row.rkey);
          } else {
            expect(result, isA<CommentLinkDestination>());
            final destination = result as CommentLinkDestination;
            expect(destination.owner, row.owner);
            expect(destination.rkey, row.rkey);
            expect(destination.commenter, comment.commenter);
            expect(destination.commentRkey, comment.commentRkey);
          }
        });
      }
    }
  });

  group('B6 post and comment links with an invalid part are malformed', () {
    final rows = <({String description, String path})>[
      (
        description: 'post rkey with an encoded space',
        path: '/c/gaming/post/alice.coves.social/a%20b',
      ),
      (
        description: 'post rkey of 513 characters',
        path: '/c/gaming/post/alice.coves.social/${'a' * 513}',
      ),
      (
        description: 'owner that is not a handle or DID',
        path: '/c/gaming/post/not%20a%20handle/3kpost',
      ),
      (
        description: 'commenter that is not a handle or DID',
        path:
            '/c/gaming/post/alice.coves.social/3kpost'
            '/comment/not%20a%20handle/3kcomment',
      ),
      (
        description: 'comment rkey with an encoded space',
        path:
            '/c/gaming/post/alice.coves.social/3kpost'
            '/comment/bob.coves.social/a%20b',
      ),
    ];

    for (final origin in _origins) {
      for (final row in rows) {
        test('${row.description} (${origin.name})', () {
          final result = parser.parse(Uri.parse('${origin.prefix}${row.path}'));

          expect(result, isA<MalformedWebLink>());
        });
      }
    }
  });

  group(
    'B7 post paths outside the post and comment grammar are unsupported',
    () {
      const rows = <({String description, String path})>[
        (
          description: 'extra segment after the post rkey',
          path: '/c/gaming/post/alice.coves.social/3kpost/extra',
        ),
        (
          description: 'extra segment after the comment rkey',
          path:
              '/c/gaming/post/alice.coves.social/3kpost'
              '/comment/bob.coves.social/3kcomment/extra',
        ),
        (
          description: 'post with no rkey',
          path: '/c/gaming/post/alice.coves.social',
        ),
        (
          description: 'comment with no comment rkey',
          path:
              '/c/gaming/post/alice.coves.social/3kpost'
              '/comment/bob.coves.social',
        ),
        (
          description: 'replies instead of comment',
          path:
              '/c/gaming/post/alice.coves.social/3kpost'
              '/replies/bob.coves.social/3kcomment',
        ),
        (
          description: 'post-shaped path without the post keyword',
          path: '/c/gaming/wiki/alice.coves.social/3kpost',
        ),
        (
          description: 'comment-shaped path without the post keyword',
          path:
              '/c/gaming/wiki/alice.coves.social/3kpost'
              '/comment/bob.coves.social/3kcomment',
        ),
      ];

      for (final origin in _origins) {
        for (final row in rows) {
          test('${row.description} (${origin.name})', () {
            final result = parser.parse(
              Uri.parse('${origin.prefix}${row.path}'),
            );

            expect(result, isA<UnsupportedWebLink>());
          });
        }
      }
    },
  );
}
