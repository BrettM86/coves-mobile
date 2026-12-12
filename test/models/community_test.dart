import 'package:coves_flutter/models/community.dart';
import 'package:coves_flutter/models/post_embed_input.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CommunitiesResponse', () {
    test('should parse valid JSON with communities', () {
      final json = {
        'communities': [
          {
            'did': 'did:plc:community1',
            'name': 'test-community',
            'handle': 'test.coves.social',
            'displayName': 'Test Community',
            'description': 'A test community',
            'avatar': 'https://example.com/avatar.jpg',
            'visibility': 'public',
            'subscriberCount': 100,
            'memberCount': 50,
            'postCount': 200,
          },
        ],
        'cursor': 'next-cursor',
      };

      final response = CommunitiesResponse.fromJson(json);

      expect(response.communities.length, 1);
      expect(response.cursor, 'next-cursor');
      expect(response.communities[0].did, 'did:plc:community1');
      expect(response.communities[0].name, 'test-community');
      expect(response.communities[0].displayName, 'Test Community');
    });

    test('should handle null communities array', () {
      final json = {'communities': null, 'cursor': null};

      final response = CommunitiesResponse.fromJson(json);

      expect(response.communities, isEmpty);
      expect(response.cursor, null);
    });

    test('should handle empty communities array', () {
      final json = {'communities': [], 'cursor': null};

      final response = CommunitiesResponse.fromJson(json);

      expect(response.communities, isEmpty);
      expect(response.cursor, null);
    });

    test('should parse without cursor', () {
      final json = {
        'communities': [
          {'did': 'did:plc:community1', 'name': 'test-community'},
        ],
      };

      final response = CommunitiesResponse.fromJson(json);

      expect(response.cursor, null);
      expect(response.communities.length, 1);
    });

    test('should skip malformed communities but keep valid ones', () {
      final json = {
        'communities': [
          {'did': 'did:plc:community1', 'name': 'first'},
          // Malformed: missing required name raises a TypeError (an
          // Error, not an Exception) during parsing
          {'did': 'did:plc:community-bad'},
          // Not even a map
          'garbage',
          {'did': 'did:plc:community2', 'name': 'second'},
        ],
      };

      final response = CommunitiesResponse.fromJson(json);

      expect(response.communities.length, 2);
      expect(response.communities[0].name, 'first');
      expect(response.communities[1].name, 'second');
    });

    test('should treat a wrong-typed cursor or non-list array as absent', () {
      final response = CommunitiesResponse.fromJson({
        'communities': 'nope',
        'cursor': 99,
      });

      expect(response.communities, isEmpty);
      expect(response.cursor, null);
    });
  });

  group('CommunityView', () {
    test('should parse complete JSON with all fields', () {
      final json = {
        'did': 'did:plc:community1',
        'name': 'test-community',
        'handle': 'test.coves.social',
        'origin': 'coves.social',
        'displayName': 'Test Community',
        'description': 'A community for testing',
        'avatar': 'https://example.com/avatar.jpg',
        'visibility': 'public',
        'subscriberCount': 1000,
        'memberCount': 500,
        'postCount': 2500,
        'viewer': {'subscribed': true, 'member': false},
      };

      final community = CommunityView.fromJson(json);

      expect(community.did, 'did:plc:community1');
      expect(community.name, 'test-community');
      expect(community.handle, 'test.coves.social');
      expect(community.origin, 'coves.social');
      expect(community.displayName, 'Test Community');
      expect(community.description, 'A community for testing');
      expect(community.avatar, 'https://example.com/avatar.jpg');
      expect(community.visibility, 'public');
      expect(community.subscriberCount, 1000);
      expect(community.memberCount, 500);
      expect(community.postCount, 2500);
      expect(community.viewer, isNotNull);
      expect(community.viewer!.subscribed, true);
      expect(community.viewer!.member, false);
    });

    test('should parse minimal JSON with required fields only', () {
      final json = {'did': 'did:plc:community1', 'name': 'test-community'};

      final community = CommunityView.fromJson(json);

      expect(community.did, 'did:plc:community1');
      expect(community.name, 'test-community');
      expect(community.handle, null);
      expect(community.displayName, null);
      expect(community.description, null);
      expect(community.avatar, null);
      expect(community.visibility, null);
      expect(community.subscriberCount, null);
      expect(community.memberCount, null);
      expect(community.postCount, null);
      expect(community.viewer, null);
    });

    test('should handle null optional fields', () {
      final json = {
        'did': 'did:plc:community1',
        'name': 'test-community',
        'handle': null,
        'displayName': null,
        'description': null,
        'avatar': null,
        'visibility': null,
        'subscriberCount': null,
        'memberCount': null,
        'postCount': null,
        'viewer': null,
      };

      final community = CommunityView.fromJson(json);

      expect(community.did, 'did:plc:community1');
      expect(community.name, 'test-community');
      expect(community.handle, null);
      expect(community.displayName, null);
      expect(community.description, null);
      expect(community.avatar, null);
      expect(community.visibility, null);
      expect(community.subscriberCount, null);
      expect(community.memberCount, null);
      expect(community.postCount, null);
      expect(community.viewer, null);
    });
  });

  group('CommunityView.origin', () {
    test('is null when the appview omits it', () {
      final community = CommunityView.fromJson({
        'did': 'did:plc:community1',
        'name': 'test-community',
        'handle': 'c-test-community.coves.social',
      });
      expect(community.origin, null);
    });

    test('ignores a non-string origin instead of failing the parse', () {
      final community = CommunityView.fromJson({
        'did': 'did:plc:community1',
        'name': 'test-community',
        'origin': 42,
      });
      expect(community.origin, null);
    });
  });

  group('CommunityView origin software and URL', () {
    test('exposes originSoftware and originUrl when served', () {
      final community = CommunityView.fromJson({
        'did': 'did:plc:community1',
        'name': 'selfhosted',
        'origin': 'lemmy.world',
        'originSoftware': 'lemmy',
        'originUrl': 'https://lemmy.world/c/selfhosted',
      });
      expect(community.originSoftware, 'lemmy');
      expect(community.originUrl, 'https://lemmy.world/c/selfhosted');
    });

    test('are null when omitted or not strings', () {
      final omitted = CommunityView.fromJson({
        'did': 'did:plc:community1',
        'name': 'gaming',
      });
      expect(omitted.originSoftware, null);
      expect(omitted.originUrl, null);

      final wrongTyped = CommunityView.fromJson({
        'did': 'did:plc:community1',
        'name': 'gaming',
        'originSoftware': 1,
        'originUrl': false,
      });
      expect(wrongTyped.originSoftware, null);
      expect(wrongTyped.originUrl, null);
    });
  });

  group('CommunityView.banner', () {
    test('B1 reads a string banner; a missing or non-string banner is null '
        'and the rest of the item still parses', () {
      // Guard rows first so every row runs before the string row.
      final rows =
          <({String label, Object? banner, bool present, String? expected})>[
            (label: 'missing', banner: null, present: false, expected: null),
            (label: 'number', banner: 42, present: true, expected: null),
            (
              label: 'map',
              banner: <String, dynamic>{},
              present: true,
              expected: null,
            ),
            (
              label: 'string',
              banner: 'https://img.coves.social/banner.jpg',
              present: true,
              expected: 'https://img.coves.social/banner.jpg',
            ),
          ];
      for (final row in rows) {
        final community = CommunityView.fromJson({
          'did': 'did:plc:community1',
          'name': 'gaming',
          'displayName': 'Gaming',
          if (row.present) 'banner': row.banner,
        });
        expect(community.banner, row.expected, reason: row.label);
        expect(community.name, 'gaming', reason: row.label);
        expect(community.displayName, 'Gaming', reason: row.label);
      }
    });
  });

  group('CommunityViewerState', () {
    test('should parse with all fields', () {
      final json = {'subscribed': true, 'member': true};

      final viewer = CommunityViewerState.fromJson(json);

      expect(viewer.subscribed, true);
      expect(viewer.member, true);
    });

    test('should parse with false values', () {
      final json = {'subscribed': false, 'member': false};

      final viewer = CommunityViewerState.fromJson(json);

      expect(viewer.subscribed, false);
      expect(viewer.member, false);
    });

    test('should handle null values', () {
      final json = {'subscribed': null, 'member': null};

      final viewer = CommunityViewerState.fromJson(json);

      expect(viewer.subscribed, null);
      expect(viewer.member, null);
    });

    test('should handle missing fields', () {
      final json = <String, dynamic>{};

      final viewer = CommunityViewerState.fromJson(json);

      expect(viewer.subscribed, null);
      expect(viewer.member, null);
    });
  });

  group('CommunityViewerState role and ban', () {
    test('B1 parses role, ban, reason and expiry', () {
      final viewer = CommunityViewerState.fromJson({
        'role': 'owner',
        'banned': true,
        'banReason': 'Spamming links',
        'banExpiresAt': '2027-03-15T12:00:00Z',
      });

      expect(viewer.role, CommunityRole.owner);
      expect(viewer.banned, true);
      expect(viewer.banReason, 'Spamming links');
      expect(viewer.banExpiresAt, DateTime.utc(2027, 3, 15, 12));
      expect(viewer.banExpiresAt!.isUtc, true);
    });

    for (final row in [
      (role: 'moderator', expected: CommunityRole.moderator),
      (role: 'curator', expected: CommunityRole.unknown),
    ]) {
      test('B1 role ${row.role} parses as ${row.expected.name}', () {
        final viewer = CommunityViewerState.fromJson({'role': row.role});

        expect(viewer.role, row.expected);
      });
    }

    test('B1 malformed role and ban fields are each null while the '
        'community and subscribed still parse', () {
      final community = CommunityView.fromJson({
        'did': 'did:plc:community1',
        'name': 'test-community',
        'viewer': {
          'subscribed': true,
          'role': 5,
          'banned': 'yes',
          'banReason': 7,
          'banExpiresAt': 'not a date',
        },
      });

      expect(community.did, 'did:plc:community1');
      final viewer = community.viewer!;
      expect(viewer.subscribed, true);
      expect(viewer.role, isNull);
      expect(viewer.banned, isNull);
      expect(viewer.banReason, isNull);
      expect(viewer.banExpiresAt, isNull);
    });
  });

  group('CommunityViewerState invitation', () {
    test('B2 an invitation exposes its id, role and expiry', () {
      final viewer = CommunityViewerState.fromJson({
        'invitation': {
          'id': 'inv-1',
          'role': 'owner',
          'expiresAt': '2026-12-12T12:00:00Z',
        },
      });

      final invitation = viewer.invitation;
      expect(invitation, isNotNull);
      expect(invitation!.id, 'inv-1');
      expect(invitation.role, CommunityRole.owner);
      expect(invitation.expiresAt, DateTime.utc(2026, 12, 12, 12));
      expect(invitation.expiresAt.isUtc, isTrue);
    });

    test('B2 no invitation is null', () {
      final viewer = CommunityViewerState.fromJson({'role': 'moderator'});

      expect(viewer.invitation, isNull);
    });
  });

  group('CommunityViewerState communityModeration', () {
    for (final row
        in <({String name, Object? json, Set<CommunityAction> expected})>[
          (
            name: 'ban and unban with an unknown token dropped',
            json: ['ban-account', 'unban-account', 'foo'],
            expected: {
              CommunityAction.banAccount,
              CommunityAction.unbanAccount,
            },
          ),
          (
            name: 'all five tokens',
            json: [
              'ban-account',
              'unban-account',
              'grant-role',
              'remove-role',
              'transfer-ownership',
            ],
            expected: {
              CommunityAction.banAccount,
              CommunityAction.unbanAccount,
              CommunityAction.grantRole,
              CommunityAction.removeRole,
              CommunityAction.transferOwnership,
            },
          ),
          (name: 'not a list', json: 'ban-account', expected: {}),
        ]) {
      test('B1 ${row.name} parses to ${row.expected.length} actions', () {
        final viewer = CommunityViewerState.fromJson({
          'role': 'moderator',
          'communityModeration': row.json,
        });

        expect(viewer.communityModeration, row.expected);
      });
    }

    test('B1 a missing communityModeration is an empty set', () {
      final viewer = CommunityViewerState.fromJson({'role': 'moderator'});

      expect(viewer.communityModeration, <CommunityAction>{});
    });
  });

  group('CreatePostResponse', () {
    test('should parse valid JSON', () {
      final json = {
        'uri': 'at://did:plc:test/social.coves.community.post/123',
        'cid': 'bafyreicid123',
      };

      final response = CreatePostResponse.fromJson(json);

      expect(response.uri, 'at://did:plc:test/social.coves.community.post/123');
      expect(response.cid, 'bafyreicid123');
    });

    test('should be const constructible', () {
      const response = CreatePostResponse(
        uri: 'at://did:plc:test/post/123',
        cid: 'cid123',
      );

      expect(response.uri, 'at://did:plc:test/post/123');
      expect(response.cid, 'cid123');
    });
  });

  group('ExternalEmbedInput', () {
    test('should serialize complete JSON', () {
      final embed = ExternalEmbedInput(
        uri: 'https://example.com/article',
        title: 'Article Title',
        description: 'Article description',
      );

      final json = embed.toJson();

      expect(json[r'$type'], 'social.coves.embed.external');
      expect(json['external']['uri'], 'https://example.com/article');
      expect(json['external']['title'], 'Article Title');
      expect(json['external']['description'], 'Article description');
    });

    test('should serialize minimal JSON with only required fields', () {
      final embed = ExternalEmbedInput(uri: 'https://example.com/article');

      final json = embed.toJson();

      expect(json['external']['uri'], 'https://example.com/article');
      expect((json['external'] as Map).containsKey('title'), false);
      expect((json['external'] as Map).containsKey('description'), false);
    });

    test('should validate URI and store fields correctly', () {
      final embed = ExternalEmbedInput(
        uri: 'https://example.com',
        title: 'Test',
      );

      expect(embed.uri, 'https://example.com');
      expect(embed.title, 'Test');
    });

    test('should serialize embed with uri and description only', () {
      final embed = ExternalEmbedInput(
        uri: 'https://example.com/article',
        description: 'Article description',
      );

      final json = embed.toJson();

      expect(json['external']['uri'], 'https://example.com/article');
      expect((json['external'] as Map).containsKey('title'), false);
      expect(json['external']['description'], 'Article description');
    });

    test('should throw ArgumentError for empty URI', () {
      expect(
        () => ExternalEmbedInput(uri: ''),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.name, 'name', 'uri')
              .having((e) => e.message, 'message', 'URI cannot be empty'),
        ),
      );
    });

    test('should throw ArgumentError for ftp scheme', () {
      expect(
        () => ExternalEmbedInput(uri: 'ftp://example.com/file'),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.name, 'name', 'uri')
              .having(
                (e) => e.message,
                'message',
                'URI must be a valid HTTP or HTTPS URL',
              ),
        ),
      );
    });

    test('should throw ArgumentError for javascript scheme', () {
      expect(
        () => ExternalEmbedInput(uri: 'javascript:alert(1)'),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.name, 'name', 'uri')
              .having(
                (e) => e.message,
                'message',
                'URI must be a valid HTTP or HTTPS URL',
              ),
        ),
      );
    });

    test('should throw ArgumentError for malformed URL', () {
      expect(
        () => ExternalEmbedInput(uri: 'not a valid url'),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.name, 'name', 'uri')
              .having(
                (e) => e.message,
                'message',
                'URI must be a valid HTTP or HTTPS URL',
              ),
        ),
      );
    });

    test('should accept valid HTTP URL', () {
      final embed = ExternalEmbedInput(uri: 'http://example.com');
      expect(embed.uri, 'http://example.com');
    });

    test('should accept valid HTTPS URL', () {
      final embed = ExternalEmbedInput(uri: 'https://example.com/path?query=1');
      expect(embed.uri, 'https://example.com/path?query=1');
    });
  });

  group('SelfLabels', () {
    test('should serialize to JSON', () {
      const labels = SelfLabels(
        values: [
          SelfLabel(val: 'nsfw'),
          SelfLabel(val: 'spoiler'),
        ],
      );

      final json = labels.toJson();

      expect(json['values'], isA<List>());
      expect((json['values'] as List).length, 2);
      expect((json['values'] as List)[0]['val'], 'nsfw');
      expect((json['values'] as List)[1]['val'], 'spoiler');
    });

    test('should be const constructible', () {
      const labels = SelfLabels(values: [SelfLabel(val: 'nsfw')]);

      expect(labels.values.length, 1);
      expect(labels.values[0].val, 'nsfw');
    });
  });

  group('SelfLabel', () {
    test('should serialize to JSON', () {
      const label = SelfLabel(val: 'nsfw');

      final json = label.toJson();

      expect(json['val'], 'nsfw');
    });

    test('should be const constructible', () {
      const label = SelfLabel(val: 'spoiler');

      expect(label.val, 'spoiler');
    });
  });

  group('CreatePostRequest', () {
    test('should serialize complete request', () {
      final request = CreatePostRequest(
        community: 'did:plc:community1',
        title: 'Test Post',
        content: 'Post content here',
        embed: ExternalEmbedInput(
          uri: 'https://example.com',
          title: 'Link Title',
        ),
        langs: ['en', 'es'],
        labels: const SelfLabels(values: [SelfLabel(val: 'nsfw')]),
      );

      final json = request.toJson();

      expect(json['community'], 'did:plc:community1');
      expect(json['title'], 'Test Post');
      expect(json['content'], 'Post content here');
      expect(json['embed'], isA<Map>());
      expect(json['langs'], ['en', 'es']);
      expect(json['labels'], isA<Map>());
    });

    test('should serialize minimal request with only required fields', () {
      final request = CreatePostRequest(community: 'did:plc:community1');

      final json = request.toJson();

      expect(json['community'], 'did:plc:community1');
      expect(json.containsKey('title'), false);
      expect(json.containsKey('content'), false);
      expect(json.containsKey('embed'), false);
      expect(json.containsKey('langs'), false);
      expect(json.containsKey('labels'), false);
    });

    test('should not include empty langs array', () {
      final request = CreatePostRequest(
        community: 'did:plc:community1',
        langs: [],
      );

      final json = request.toJson();

      expect(json.containsKey('langs'), false);
    });
  });
}
