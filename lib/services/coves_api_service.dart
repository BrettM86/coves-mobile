import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../constants/image_upload_limits.dart';
import '../constants/moderation_constants.dart';
import '../models/actor_role.dart';
import '../models/bluesky_profile_import.dart';
import '../models/comment.dart';
import '../models/community.dart';
import '../models/community_moderation.dart';
import '../models/liked_item.dart';
import '../models/moderation_action.dart';
import '../models/moderation_subject_state.dart';
import '../models/notification.dart';
import '../models/notification_preferences.dart';
import '../models/post.dart';
import '../models/post_embed_input.dart';
import '../models/post_get_result.dart';
import '../models/save_session.dart';
import '../models/saved.dart';
import '../models/upload_image_response.dart';
import '../models/user_profile.dart';
import '../models/viewer_authority.dart';
import 'api_exceptions.dart';
import 'auth_interceptor.dart';
import 'coves_http.dart';
import 'log_redaction.dart';
import 'retry_interceptor.dart';
import 'seen_reporter.dart';

/// Preserve Dio's debug logging for public routes while withholding the
/// headers, queries and bodies of private moderation, search, notification,
/// like-history (`social.coves.actor.getLikes`), feed interaction
/// (`social.coves.feed.sendInteractions`), email verification and sign-up
/// requests, and the bytes of raw upload bodies.
class _ModerationSafeLogInterceptor extends Interceptor {
  _ModerationSafeLogInterceptor()
    : _publicLogger = LogInterceptor(
        // General request options include private auth origin metadata.
        request: false,
        requestBody: true,
        responseBody: true,
        logPrint: (obj) => debugPrint(redactBearerTokens(obj.toString())),
      );

  final LogInterceptor _publicLogger;

  static bool _isPrivatePath(String path) =>
      isPrivateModerationPath(path) ||
      isPrivateNotificationPath(path) ||
      isPrivateSearchPath(path) ||
      isPrivateLikesPath(path) ||
      isPrivateFeedInteractionsPath(path) ||
      isPrivateEmailVerificationPath(path) ||
      isPrivateSignupPath(path);

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (options.extra.containsKey(savesSessionKey)) {
      handler.next(options);
    } else if (_isPrivatePath(options.path)) {
      debugPrint('${options.method} ${options.path.split('?').first}');
      handler.next(options);
    } else if (options.data is List<int>) {
      // A raw byte body (image upload): name its type and length only.
      final body = options.data as List<int>;
      debugPrint(
        '${options.method} ${options.path.split('?').first} '
        '${options.contentType} ${body.length} bytes',
      );
      handler.next(options);
    } else {
      _publicLogger.onRequest(options, handler);
    }
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    final options = response.requestOptions;
    if (options.extra.containsKey(savesSessionKey) ||
        containsSaveData(response.data)) {
      handler.next(response);
    } else if (_isPrivatePath(options.path)) {
      debugPrint(
        '${options.method} ${options.path.split('?').first} '
        '${response.statusCode}',
      );
      handler.next(response);
    } else {
      _publicLogger.onResponse(response, handler);
    }
  }

  @override
  void onError(DioException error, ErrorInterceptorHandler handler) {
    final options = error.requestOptions;
    if (options.extra.containsKey(savesSessionKey) ||
        containsSaveData(error.response?.data)) {
      handler.next(error);
    } else if (_isPrivatePath(options.path)) {
      debugPrint(
        '${options.method} ${options.path.split('?').first} '
        '${error.response?.statusCode ?? 'no status'}',
      );
      handler.next(error);
    } else {
      _publicLogger.onError(error, handler);
    }
  }
}

/// Coves API Service
///
/// Handles authenticated requests to the Coves backend.
/// Uses dio for HTTP requests with automatic token management.
///
/// IMPORTANT: Accepts a tokenGetter function to fetch fresh access tokens
/// before each authenticated request. This is critical because atProto OAuth
/// rotates tokens automatically (~1 hour expiry), and caching tokens would
/// cause 401 errors after the first token expires.
///
/// Features automatic token refresh on 401 responses (see
/// [createAuthInterceptor]):
/// - When a 401 is received, attempts to refresh the token
/// - Retries the original request with the new token
/// - If refresh fails, propagates the error - sign-out is owned by the
///   token refresher (AuthProvider.refreshToken); sign-out here happens
///   only when a 401 persists after a successful refresh
class CovesApiService {
  CovesApiService({
    required Object? Function() sessionKeyOf,
    Future<String?> Function()? tokenGetter,
    Future<bool> Function()? tokenRefresher,
    Future<void> Function()? signOutHandler,
    Dio? dio,
  }) : _sessionKeyOf = sessionKeyOf {
    _dio = dio ?? createCovesDio(headers: {'Content-Type': 'application/json'});

    // Add retry interceptor FIRST for transient network errors
    // (connection timeouts, mobile network flakiness)
    _dio.interceptors.add(
      RetryInterceptor(dio: _dio, serviceName: 'CovesApiService'),
    );

    // Add shared auth interceptor (bearer token + 401 refresh/retry)
    _dio.interceptors.add(
      createAuthInterceptor(
        sessionKeyOf: sessionKeyOf,
        tokenGetter: tokenGetter,
        tokenRefresher: tokenRefresher,
        signOutHandler: signOutHandler,
        serviceName: 'CovesApiService',
        dio: _dio,
      ),
    );

    // Log private moderation, search, notification, like-history and feed
    // interaction requests without headers, queries or bodies.
    // All other routes keep the existing redacted Dio logging.
    if (kDebugMode) {
      _dio.interceptors.add(_ModerationSafeLogInterceptor());
    }
  }

  /// Maximum number of URIs per [getPosts] call, per the
  /// social.coves.community.post.get lexicon (`uris` has `maxLength: 25`).
  static const int maxPostGetUris = 25;

  late final Dio _dio;
  final Object? Function() _sessionKeyOf;

  ({Object? session, String origin}) get savesContext => (
    session: _sessionKeyOf(),
    origin: Uri.parse(_dio.options.baseUrl).origin,
  );

  Future<SavedPage> getSaved({
    String filter = 'all',
    String? cursor,
    int limit = 50,
  }) => _savesRequest(
    '/xrpc/social.coves.actor.getSaved',
    query: {'filter': filter, 'limit': limit, 'cursor': ?cursor},
    parse: SavedPage.fromJson,
  );

  Future<String> createBookmark(String subject) => _bookmark(subject);

  Future<void> deleteBookmark(String subject, String saveVersion) async {
    await _bookmark(subject, saveVersion: saveVersion);
  }

  Future<String> _bookmark(
    String subject, {
    String? saveVersion,
  }) => _savesRequest(
    '/xrpc/social.coves.feed.bookmark.${saveVersion == null ? 'create' : 'delete'}',
    body: {'subject': subject, 'saveVersion': ?saveVersion},
    parse: (json) {
      final version = json['saveVersion'];
      if (json['subject'] != subject ||
          version is! String ||
          version.isEmpty ||
          (saveVersion != null && saveVersion != version)) {
        throw const SaveException('OutcomeUnknown');
      }
      return version;
    },
  );

  // Only GET may replay after token refresh. No transport retries or redirects.
  Future<T> _savesRequest<T>(
    String path, {
    Map<String, dynamic>? query,
    Map<String, String>? body,
    required T Function(Map<String, dynamic>) parse,
  }) async {
    final context = savesContext;
    bool current() => context == savesContext;
    if (context.session == null) {
      throw const SaveException('AuthenticationRequired');
    }
    final fallback = body == null ? 'TemporarilyUnavailable' : 'OutcomeUnknown';
    try {
      final sequence = nextSaveSequence();
      final response = await _dio.request<dynamic>(
        path,
        queryParameters: query,
        data: body,
        options: Options(
          method: body == null ? 'GET' : 'POST',
          followRedirects: false,
          extra: {RetryInterceptor.noRetryKey: true, savesSessionKey: current},
        ),
      );
      if (!current()) {
        throw const SaveException('SessionChanged');
      }
      final result = decodeForSession((
        session: context.session,
        origin: context.origin,
        sequence: sequence,
      ), () => parse(_asJsonMap(response.data)));
      return result;
    } on SaveException {
      rethrow;
    } on DioException catch (error) {
      if (!current()) {
        throw const SaveException('SessionChanged');
      }
      final data = error.response?.data;
      final code = data is Map ? data['error'] : null;
      // The refresher clears definitively rejected sessions. A surviving
      // session can retry later, but must never replay a bookmark write.
      if (error.response?.statusCode == 401 &&
          error.requestOptions.extra[savesRefreshAttemptedKey] == true) {
        throw const SaveException('TemporarilyUnavailable');
      }
      if (error.response?.statusCode == 401 ||
          error.type == DioExceptionType.cancel) {
        throw const SaveException('AuthenticationRequired');
      }
      const known = {
        'ConsentRequired',
        'UnsupportedProvider',
        'InvalidRequest',
        'InvalidSubject',
        'InvalidCursor',
        'StaleVersion',
        'TemporarilyUnavailable',
        'OutcomeUnknown',
      };
      throw SaveException(
        code is String && known.contains(code) ? code : fallback,
      );
    } on Object {
      throw SaveException(fallback);
    }
  }

  /// Runs one API call with the shared error taxonomy.
  ///
  /// Saves use their own outcome taxonomy; other endpoints share this one:
  /// - [DioException] is mapped by [mapDioException] (the canonical mapper)
  /// - [ApiException]s thrown by [parse] (e.g. invalid response shape)
  ///   propagate untouched
  /// - anything else [parse] throws (FormatException, TypeError, ...)
  ///   becomes a generic parse [ApiException], so callers only ever see
  ///   the [ApiException] taxonomy
  ///
  /// [operation] is a human-readable label used in error messages and debug
  /// logs, e.g. 'fetch timeline'.
  Future<T> _request<T>({
    required String operation,
    required Future<Response<dynamic>> Function() send,
    required T Function(Object? data) parse,
    bool redactParseErrorDetail = false,
    String? parseErrorCode,
  }) async {
    Object? responseData;
    try {
      if (kDebugMode) {
        debugPrint('📡 Starting: $operation');
      }

      final sequence = nextSaveSequence();
      final response = await send();
      responseData = response.data;
      final uri = response.requestOptions.uri;
      final result = decodeForSession((
        session: response.requestOptions.extra[originSessionKey],
        origin: uri.hasAuthority ? uri.origin : '',
        sequence: sequence,
      ), () => parse(responseData));

      if (kDebugMode) {
        debugPrint('✅ Succeeded: $operation');
      }

      return result;
    } on DioException catch (e) {
      throw mapDioException(e, operation: operation);
    } on ApiException {
      rethrow;
    } on Object catch (e) {
      // Object on purpose: Errors from [parse] (TypeError from a bad cast,
      // etc.) are deliberately degraded to a parse ApiException so callers
      // only ever see the ApiException taxonomy.
      if (kDebugMode) {
        final redact = redactParseErrorDetail || containsSaveData(responseData);
        debugPrint(
          '❌ Error parsing $operation response: '
          '${redact ? e.runtimeType : e}',
        );
      }
      throw ApiException(
        'Failed to parse server response',
        errorCode: parseErrorCode,
        originalError: e,
      );
    }
  }

  /// Casts a response body to a JSON object, throwing [FormatException]
  /// when the server returned something else.
  static Map<String, dynamic> _asJsonMap(Object? data) {
    if (data is! Map<String, dynamic>) {
      throw FormatException('Expected Map but got ${data.runtimeType}');
    }
    return data;
  }

  /// Shared implementation for the feed endpoints, which take the
  /// same parameters and return the same shape.
  Future<TimelineResponse> _getFeed(
    String path,
    String operation, {
    String? q,
    String? community,
    required String sort,
    String? timeframe,
    required int limit,
    String? cursor,
  }) {
    return _request(
      operation: operation,
      redactParseErrorDetail: q != null,
      parseErrorCode: q != null ? 'InvalidSearchResponse' : null,
      send: () => _dio.get(
        path,
        queryParameters: {
          'q': ?q,
          'community': ?community,
          'sort': sort,
          'limit': limit,
          'timeframe': ?timeframe,
          'cursor': ?cursor,
        },
      ),
      parse: (data) {
        final page = _asJsonMap(data);
        final results = TimelineResponse.fromJson(page);
        if (q != null) {
          _validateSearchResults(
            page['feed'],
            results.feed,
            cursor,
            results.cursor,
          );
        }
        return results;
      },
    );
  }

  /// Get timeline feed (authenticated, personalized)
  ///
  /// Fetches posts from communities the user is subscribed to.
  /// Requires authentication.
  ///
  /// Parameters:
  /// - [sort]: 'hot', 'top', or 'new' (default: 'hot')
  /// - [timeframe]: 'hour', 'day', 'week', 'month', 'year', 'all'
  ///   (default: 'day' for top sort)
  /// - [limit]: Number of posts per page (default: 15, max: 50)
  /// - [cursor]: Pagination cursor from previous response
  Future<TimelineResponse> getTimeline({
    String sort = 'hot',
    String? timeframe,
    int limit = 15,
    String? cursor,
  }) {
    return _getFeed(
      '/xrpc/social.coves.feed.getTimeline',
      'fetch timeline',
      sort: sort,
      timeframe: timeframe,
      limit: limit,
      cursor: cursor,
    );
  }

  /// Get discover feed (public, no auth required)
  ///
  /// Fetches posts from all communities for exploration.
  /// Does not require authentication.
  Future<TimelineResponse> getDiscover({
    String sort = 'hot',
    String? timeframe,
    int limit = 15,
    String? cursor,
  }) {
    return _getFeed(
      '/xrpc/social.coves.feed.getDiscover',
      'fetch discover feed',
      sort: sort,
      timeframe: timeframe,
      limit: limit,
      cursor: cursor,
    );
  }

  /// Get community feed (public, no auth required)
  ///
  /// Fetches posts from a specific community.
  /// Does not require authentication but optionally includes voter state
  /// when authenticated.
  ///
  /// Parameters:
  /// - [community]: Community DID or handle (required)
  /// - [sort]: 'hot', 'top', or 'new' (default: 'hot')
  /// - [timeframe]: 'hour', 'day', 'week', 'month', 'year', 'all'
  ///   (default: 'day' for top sort)
  /// - [limit]: Number of posts per page (default: 15, max: 50)
  /// - [cursor]: Pagination cursor from previous response
  Future<TimelineResponse> getCommunityFeed({
    required String community,
    String sort = 'hot',
    String? timeframe,
    int limit = 15,
    String? cursor,
  }) {
    return _getFeed(
      '/xrpc/social.coves.communityFeed.getCommunity',
      'fetch community feed',
      community: community,
      sort: sort,
      timeframe: timeframe,
      limit: limit,
      cursor: cursor,
    );
  }

  /// Search posts (public, no auth required)
  ///
  /// Parameters:
  /// - [q]: Search query (required, max 500 bytes of UTF-8)
  /// - [community]: Restrict results to one community (DID, handle or name)
  /// - [sort]: 'relevance', 'new' or 'top' (default: 'relevance')
  /// - [timeframe]: only meaningful with 'top' sort
  /// - [limit]: Number of posts per page (default: 15, max: 50)
  /// - [cursor]: Pagination cursor from previous response
  Future<TimelineResponse> searchPosts({
    required String q,
    String? community,
    String sort = 'relevance',
    String? timeframe,
    int limit = 15,
    String? cursor,
  }) {
    return _getFeed(
      '/xrpc/social.coves.feed.searchPosts',
      'search posts',
      q: q,
      community: community,
      sort: sort,
      timeframe: timeframe,
      limit: limit,
      cursor: cursor,
    );
  }

  // An unusable first page must not masquerade as no results. On later
  // pages keep Show more available if the server can advance past bad rows.
  static void _validateSearchResults(
    Object? rows,
    List<Object> matches,
    String? cursor,
    Object? next,
  ) {
    final canAdvance =
        cursor != null &&
        cursor.isNotEmpty &&
        next is String &&
        next.isNotEmpty &&
        next != cursor;
    if (rows is! List || (rows.isNotEmpty && matches.isEmpty && !canAdvance)) {
      throw const FormatException('Invalid search results');
    }
    if (kDebugMode && rows.length > matches.length) {
      debugPrint(
        'Skipped malformed search rows: ${rows.length - matches.length}',
      );
    }
  }

  static List<T> _searchRows<T extends Object>(
    Object? rows,
    String? cursor,
    Object? next,
    T Function(Map<String, dynamic>) parse,
  ) {
    if (rows is! List) {
      throw const FormatException('Invalid search results');
    }
    final matches = <T>[];
    for (final row in rows) {
      try {
        matches.add(parse(_asJsonMap(row)));
      } on Object {
        // Model casts can throw TypeError. Never log the row or its values.
        continue;
      }
    }
    _validateSearchResults(rows, matches, cursor, next);
    return matches;
  }

  Future<({List<AuthorView> actors, String? cursor})> searchActors({
    required String q,
    String? cursor,
  }) {
    return _request(
      operation: 'search people',
      parseErrorCode: 'InvalidSearchResponse',
      redactParseErrorDetail: true,
      send: () => _dio.get(
        '/xrpc/social.coves.actor.searchActors',
        queryParameters: {'q': q, 'cursor': ?cursor},
      ),
      parse: (data) {
        final page = _asJsonMap(data);
        return (
          actors: _searchRows(
            page['actors'],
            cursor,
            page['cursor'],
            (actor) => AuthorView.fromJson({
              ...actor,
              'handle': actor['handle'] ?? '',
            }),
          ),
          cursor: page['cursor'] is String ? page['cursor'] as String : null,
        );
      },
    );
  }

  Future<
    ({List<({CommentView comment, PostView post})> comments, String? cursor})
  >
  searchComments({required String q, String sort = 'new', String? cursor}) {
    return _request(
      operation: 'search comments',
      parseErrorCode: 'InvalidSearchResponse',
      redactParseErrorDetail: true,
      send: () => _dio.get(
        '/xrpc/social.coves.feed.searchComments',
        queryParameters: {'q': q, 'sort': sort, 'cursor': ?cursor},
      ),
      parse: (data) {
        final page = _asJsonMap(data);
        return (
          comments: _searchRows(page['comments'], cursor, page['cursor'], (
            pair,
          ) {
            final comment = CommentView.fromJson(_asJsonMap(pair['comment']));
            final post = PostView.fromJson(_asJsonMap(pair['post']));
            if (comment.post.uri != post.uri) {
              throw const FormatException('Comment belongs to another post');
            }
            return (comment: comment, post: post);
          }),
          cursor: page['cursor'] is String ? page['cursor'] as String : null,
        );
      },
    );
  }

  /// Get comments for a post (authenticated)
  ///
  /// Fetches threaded comments for a specific post.
  /// Requires authentication.
  ///
  /// Parameters:
  /// - [postUri]: Post URI (required)
  /// - [sort]: 'hot', 'top', or 'new' (default: 'hot')
  /// - [timeframe]: 'hour', 'day', 'week', 'month', 'year', 'all'
  /// - [depth]: Maximum nesting depth for replies (default: 10)
  /// - [limit]: Number of comments per page (default: 50, max: 100)
  /// - [cursor]: Pagination cursor from previous response
  /// - [parentRkey]: Record key of a comment within the post. When provided,
  ///   the response contains only the subtree rooted at that comment (the
  ///   comment itself as the sole top-level entry). Used to load more
  ///   replies past the per-parent sibling cap or the depth cutoff.
  Future<CommentsResponse> getComments({
    required String postUri,
    String sort = 'hot',
    String? timeframe,
    int depth = 10,
    int limit = 50,
    String? cursor,
    String? parentRkey,
  }) {
    return _request(
      operation: 'fetch comments',
      send: () => _dio.get(
        '/xrpc/social.coves.community.comment.getComments',
        queryParameters: {
          'post': postUri,
          'sort': sort,
          'depth': depth,
          'limit': limit,
          if (parentRkey != null && parentRkey.isNotEmpty)
            'parentRkey': parentRkey,
          'timeframe': ?timeframe,
          'cursor': ?cursor,
        },
      ),
      parse: (data) => CommentsResponse.fromJson(_asJsonMap(data)),
    );
  }

  /// Get posts by AT-URI (public, optional auth)
  ///
  /// Batch-fetches post views for feed hydration and permalink/cold-load
  /// rendering. The social.coves.community.post.get lexicon guarantees the
  /// server returns posts in the same order as the input URIs.
  /// Posts that are deleted or never indexed come back as [PostGetNotFound],
  /// blocked posts as [PostGetBlocked], posts removed by instance-scoped or
  /// inherited moderation as [PostGetModerated], and posts removed by their
  /// community as [PostGetCommunityRemoved], instead of failing the whole
  /// batch. (Malformed URIs are rejected by the server with a 400
  /// InvalidRequest error, surfaced as an [ApiException].) Entries that fail
  /// to parse are likewise degraded to [PostGetNotFound].
  ///
  /// Parameters:
  /// - [uris]: 1 to [maxPostGetUris] post AT-URIs (throws [ArgumentError]
  ///   otherwise)
  // Kept `async` (like the other validating methods below) so validation
  // failures surface as failed Futures, not synchronous throws — callers
  // using .catchError or Future.wait must observe them asynchronously.
  Future<List<PostGetResult>> getPosts({required List<String> uris}) async {
    if (uris.isEmpty) {
      throw ArgumentError.value(uris, 'uris', 'must not be empty');
    }
    if (uris.length > maxPostGetUris) {
      throw ArgumentError.value(
        uris,
        'uris',
        'must not contain more than $maxPostGetUris URIs',
      );
    }

    return _request(
      operation: 'fetch posts',
      // atproto expects repeated `uris=a&uris=b` params; pin ListFormat.multi
      // explicitly so the required encoding can't change with Dio defaults.
      send: () => _dio.get(
        '/xrpc/social.coves.community.post.get',
        queryParameters: {'uris': uris},
        options: Options(listFormat: ListFormat.multi),
      ),
      parse: (data) {
        final posts = _asJsonMap(data)['posts'] as List<dynamic>? ?? [];

        final results = <PostGetResult>[];
        for (var i = 0; i < posts.length; i++) {
          final item = posts[i];
          try {
            results.add(PostGetResult.fromJson(item as Map<String, dynamic>));
          } on Object catch (e) {
            // Degrade a single malformed entry to notFound instead of failing
            // the whole batch. Read the uri defensively; fall back to the
            // corresponding input URI (server guarantees order).
            final fallbackUri = (item is Map && item['uri'] is String)
                ? item['uri'] as String
                : (i < uris.length ? uris[i] : '');
            if (kDebugMode) {
              debugPrint('⚠️ Failed to parse post entry $i ($fallbackUri): $e');
            }
            results.add(PostGetNotFound(fallbackUri));
          }
        }
        return results;
      },
    );
  }

  /// Get a single post by AT-URI (public, optional auth)
  ///
  /// Convenience wrapper around [getPosts] for permalink/cold-load rendering.
  /// Returns the first result whose uri matches [uri], or [PostGetNotFound]
  /// if the server response contains no entry for it.
  Future<PostGetResult> getPost(String uri) async {
    final results = await getPosts(uris: [uri]);
    for (final result in results) {
      if (result.uri == uri) {
        return result;
      }
    }
    return PostGetNotFound(uri);
  }

  Future<ModerationActionPage> listModerationActions({
    String? cursor,
    int limit = 50,
    String? action,
    String? community,
    String? subject,
  }) {
    return _request(
      operation: 'fetch moderation actions',
      send: () => _dio.get(
        '/xrpc/social.coves.moderation.listActions',
        queryParameters: {
          'limit': limit.clamp(1, 100),
          'cursor': ?cursor,
          'action': ?action,
          'community': ?community,
          'subject': ?subject,
        },
      ),
      parse: (data) => ModerationActionPage.fromJson(_asJsonMap(data)),
    );
  }

  Future<AdminModerationActionPage> listAdminModerationActions({
    String? cursor,
    int limit = 50,
    String? action,
    String? community,
    String? subject,
  }) {
    return _request(
      operation: 'fetch admin moderation actions',
      send: () => _dio.get(
        '/xrpc/social.coves.moderation.listAdminActions',
        queryParameters: {
          'limit': limit.clamp(1, 100),
          'cursor': ?cursor,
          'action': ?action,
          'community': ?community,
          'subject': ?subject,
        },
      ),
      parse: (data) => AdminModerationActionPage.fromJson(_asJsonMap(data)),
    );
  }

  Future<ModerationSubjectState> getModerationSubjectState(String subjectUri) {
    return _request(
      operation: 'fetch moderation subject state',
      send: () => _dio.get(
        '/xrpc/social.coves.moderation.getSubjectState',
        queryParameters: {'subject': subjectUri},
      ),
      parse: (data) => ModerationSubjectState.fromJson(
        _asJsonMap(_asJsonMap(data)['state']),
      ),
    );
  }

  /// Reads the community moderation state of the post or comment at
  /// [subjectUri], or of the account DID [subjectUri] in [community] (an
  /// account subject needs the community). Every failure, including a
  /// response without an integer version, is an [ApiException].
  Future<CommunityModerationState> getCommunityState(
    String subjectUri, {
    String? community,
  }) {
    return _request(
      operation: 'fetch community moderation state',
      send: () => _dio.get(
        '/xrpc/social.coves.moderation.getCommunityState',
        queryParameters: {'subject': subjectUri, 'community': ?community},
      ),
      parse: (data) => CommunityModerationState.fromJson(_asJsonMap(data)),
    );
  }

  /// Removes the post at [subjectUri] from its community at
  /// [expectedVersion] for [code]. [reason] is the message shown to the
  /// author and is omitted from the body when null.
  ///
  /// Throws [ArgumentError] without sending a request when [code] is
  /// [CommunityRemovalCode.unknown]; every other failure is an
  /// [ApiException].
  Future<CommunityMutationResult> removePost({
    required String subjectUri,
    required CommunityRemovalCode code,
    String? reason,
    required int expectedVersion,
    required String idempotencyKey,
  }) async {
    final codeToken = code.wireToken;
    if (codeToken == null) {
      throw ArgumentError.value(code, 'code', 'must be a known removal code');
    }
    return _request(
      operation: 'remove community post',
      send: () => _dio.post(
        '/xrpc/social.coves.community.removePost',
        data: {
          'subject': subjectUri,
          'code': codeToken,
          'reason': ?reason,
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
        },
      ),
      parse: (data) => CommunityMutationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// The viewer's open community invitations, each with the roster version
  /// to answer it at. Every failure is an [ApiException].
  Future<List<ViewerInvitation>> listViewerInvitations() {
    return _request(
      operation: 'fetch viewer invitations',
      send: () =>
          _dio.get('/xrpc/social.coves.community.listViewerInvitations'),
      parse: (data) =>
          ViewerInvitationsResponse.fromJson(_asJsonMap(data)).invitations,
    );
  }

  /// Accepts the invitation [invitation] at [expectedVersion]. Every failure
  /// is an [ApiException].
  Future<RosterMutationResult> acceptInvitation({
    required String invitation,
    required int expectedVersion,
    required String idempotencyKey,
  }) {
    return _request(
      operation: 'accept community invitation',
      send: () => _dio.post(
        '/xrpc/social.coves.community.acceptInvitation',
        data: {
          'invitation': invitation,
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
        },
      ),
      parse: (data) => RosterMutationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// Declines the invitation [invitation] at [expectedVersion]. Every failure
  /// is an [ApiException].
  Future<void> declineInvitation({
    required String invitation,
    required int expectedVersion,
    required String idempotencyKey,
  }) {
    return _request<void>(
      operation: 'decline community invitation',
      send: () => _dio.post(
        '/xrpc/social.coves.community.declineInvitation',
        data: {
          'invitation': invitation,
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
        },
      ),
      parse: (_) {},
    );
  }

  /// Bans the account DID [subject] from [community] at [expectedVersion].
  /// [reason] is shown to the banned account; a null [expiresAt] bans
  /// permanently. Null fields are omitted from the body. Every failure is an
  /// [ApiException].
  Future<CommunityMutationResult> banAccount({
    required String community,
    required String subject,
    String? reason,
    String? expiresAt,
    required int expectedVersion,
    required String idempotencyKey,
  }) {
    return _request(
      operation: 'ban community account',
      send: () => _dio.post(
        '/xrpc/social.coves.community.banAccount',
        data: {
          'community': community,
          'subject': subject,
          'reason': ?reason,
          'expiresAt': ?expiresAt,
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
        },
      ),
      parse: (data) => CommunityMutationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// Invites the account [subject] (a handle or DID) to moderate
  /// [community] at the roster version [expectedVersion]. Every failure is
  /// an [ApiException].
  Future<CommunityInvitationResult> inviteModerator({
    required String community,
    required String subject,
    required int expectedVersion,
    required String idempotencyKey,
  }) {
    return _request(
      operation: 'invite community moderator',
      send: () => _dio.post(
        '/xrpc/social.coves.community.inviteModerator',
        data: {
          'community': community,
          'subject': subject,
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
        },
      ),
      parse: (data) => CommunityInvitationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// Offers ownership of [community] to the moderator [subject] (a handle or
  /// DID) at the roster version [expectedVersion]. Every failure is an
  /// [ApiException].
  Future<CommunityInvitationResult> offerOwnership({
    required String community,
    required String subject,
    required int expectedVersion,
    required String idempotencyKey,
  }) {
    return _request(
      operation: 'offer community ownership',
      send: () => _dio.post(
        '/xrpc/social.coves.community.offerOwnership',
        data: {
          'community': community,
          'subject': subject,
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
        },
      ),
      parse: (data) => CommunityInvitationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// Removes the moderator DID [subject] from [community] at the roster
  /// version [expectedVersion]. Every failure is an [ApiException].
  Future<RosterMutationResult> removeModerator({
    required String community,
    required String subject,
    required int expectedVersion,
    required String idempotencyKey,
  }) {
    return _request(
      operation: 'remove community moderator',
      send: () => _dio.post(
        '/xrpc/social.coves.community.removeModerator',
        data: {
          'community': community,
          'subject': subject,
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
        },
      ),
      parse: (data) => RosterMutationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// Gives up the viewer's moderator role in [community] at the roster
  /// version [expectedVersion]. Every failure is an [ApiException].
  Future<RosterMutationResult> resignModerator({
    required String community,
    required int expectedVersion,
    required String idempotencyKey,
  }) {
    return _request(
      operation: 'resign community moderator',
      send: () => _dio.post(
        '/xrpc/social.coves.community.resignModerator',
        data: {
          'community': community,
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
        },
      ),
      parse: (data) => RosterMutationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// The pending invitations of [community]; malformed items are skipped
  /// and counted in a debug log. A response without an `invitations` list
  /// fails. Every failure is an [ApiException].
  Future<List<InvitationView>> listInvitations({required String community}) {
    return _request(
      operation: 'fetch community invitations',
      send: () => _dio.get(
        '/xrpc/social.coves.community.listInvitations',
        queryParameters: {'community': community},
      ),
      parse: (data) {
        final items = _asJsonMap(data)['invitations'];
        if (items is! List) {
          throw const FormatException('invitations must be a list');
        }
        final invitations = [
          for (final item in items)
            if (item is Map<String, dynamic>) ?InvitationView.tryFromJson(item),
        ];
        if (kDebugMode && invitations.length < items.length) {
          debugPrint(
            '⚠️ listInvitations dropped '
            '${items.length - invitations.length} of ${items.length} '
            'malformed entries',
          );
        }
        return invitations;
      },
    );
  }

  /// Lists the bans of [community], one page at a time. Null [limit] and
  /// [cursor] are omitted from the query. Every failure is an
  /// [ApiException].
  Future<CommunityBansPage> listBans({
    required String community,
    int? limit,
    String? cursor,
  }) {
    return _request(
      operation: 'fetch community bans',
      send: () => _dio.get(
        '/xrpc/social.coves.community.listBans',
        queryParameters: {
          'community': community,
          'limit': ?limit,
          'cursor': ?cursor,
        },
      ),
      parse: (data) => CommunityBansPage.fromJson(_asJsonMap(data)),
    );
  }

  /// Lists the open reports of [community], one page at a time.
  Future<CommunityReportsPage> listReports({
    required String community,
    int? limit,
    String? cursor,
  }) {
    return _request(
      operation: 'fetch community reports',
      send: () => _dio.get(
        '/xrpc/social.coves.community.listReports',
        queryParameters: {
          'community': community,
          'limit': ?limit,
          'cursor': ?cursor,
        },
      ),
      parse: (data) => CommunityReportsPage.fromJson(_asJsonMap(data)),
    );
  }

  /// Dismisses the open reports on [subject] in [community]; returns the
  /// number of reports dismissed.
  Future<int> dismissReports({
    required String community,
    required String subject,
    required String idempotencyKey,
  }) {
    return _request(
      operation: 'dismiss community reports',
      send: () => _dio.post(
        '/xrpc/social.coves.community.dismissReports',
        data: {
          'community': community,
          'subject': subject,
          'idempotencyKey': idempotencyKey,
        },
      ),
      parse: (data) {
        final dismissedCount = _asJsonMap(data)['dismissedCount'];
        if (dismissedCount is! int) {
          throw const FormatException('dismissedCount must be an integer');
        }
        return dismissedCount;
      },
    );
  }

  /// Retracts the community's NSFW label from [subject] at
  /// [expectedVersion]. Every failure is an [ApiException].
  Future<CommunityMutationResult> retractCommunityContentLabel({
    required String subject,
    required int expectedVersion,
    required String idempotencyKey,
  }) {
    return _request(
      operation: 'retract community content label',
      send: () => _dio.post(
        '/xrpc/social.coves.community.retractContentLabel',
        data: {
          'subject': subject,
          'labelValue': 'nsfw',
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
        },
      ),
      parse: (data) => CommunityMutationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// Marks the post or comment [subject] at [cid] NSFW with the community's
  /// label at [expectedVersion]. Every failure is an [ApiException].
  Future<CommunityMutationResult> labelCommunityContent({
    required String subject,
    required String cid,
    required int expectedVersion,
    required String idempotencyKey,
  }) {
    return _request(
      operation: 'label community content',
      send: () => _dio.post(
        '/xrpc/social.coves.community.labelContent',
        data: {
          'subject': subject,
          'cid': cid,
          'labelValue': 'nsfw',
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
        },
      ),
      parse: (data) => CommunityMutationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// Denies the community appeal [appealId]. Every failure is an
  /// [ApiException].
  Future<CommunityAppealDenial> denyCommunityAppeal({
    required String appealId,
    required String idempotencyKey,
  }) {
    return _request(
      operation: 'deny community appeal',
      send: () => _dio.post(
        '/xrpc/social.coves.community.denyAppeal',
        data: {'appealId': appealId, 'idempotencyKey': idempotencyKey},
      ),
      parse: (data) => CommunityAppealDenial.fromJson(_asJsonMap(data)),
    );
  }

  /// Lifts the ban of the account DID [subject] from [community] at
  /// [expectedVersion]. Every failure is an [ApiException].
  Future<CommunityMutationResult> unbanAccount({
    required String community,
    required String subject,
    required int expectedVersion,
    required String idempotencyKey,
  }) {
    return _request(
      operation: 'unban community account',
      send: () => _dio.post(
        '/xrpc/social.coves.community.unbanAccount',
        data: {
          'community': community,
          'subject': subject,
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
        },
      ),
      parse: (data) => CommunityMutationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// Restores the post at [subjectUri], which its community removed, at
  /// [expectedVersion]. Every failure is an [ApiException].
  Future<CommunityMutationResult> restorePost({
    required String subjectUri,
    required int expectedVersion,
    required String idempotencyKey,
  }) {
    return _request(
      operation: 'restore community post',
      send: () => _dio.post(
        '/xrpc/social.coves.community.restorePost',
        data: {
          'subject': subjectUri,
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
        },
      ),
      parse: (data) => CommunityMutationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// Removes the comment at [subjectUri] from its community at
  /// [expectedVersion] for [code]. [reason] is the message shown to the
  /// author and is omitted from the body when null.
  ///
  /// Throws [ArgumentError] without sending a request when [code] is
  /// [CommunityRemovalCode.unknown]; every other failure is an
  /// [ApiException].
  Future<CommunityMutationResult> removeComment({
    required String subjectUri,
    required CommunityRemovalCode code,
    String? reason,
    required int expectedVersion,
    required String idempotencyKey,
  }) async {
    final codeToken = code.wireToken;
    if (codeToken == null) {
      throw ArgumentError.value(code, 'code', 'must be a known removal code');
    }
    return _request(
      operation: 'remove community comment',
      send: () => _dio.post(
        '/xrpc/social.coves.community.removeComment',
        data: {
          'subject': subjectUri,
          'code': codeToken,
          'reason': ?reason,
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
        },
      ),
      parse: (data) => CommunityMutationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// Restores the comment at [subjectUri], which its community removed, at
  /// [expectedVersion]. Every failure is an [ApiException].
  Future<CommunityMutationResult> restoreComment({
    required String subjectUri,
    required int expectedVersion,
    required String idempotencyKey,
  }) {
    return _request(
      operation: 'restore community comment',
      send: () => _dio.post(
        '/xrpc/social.coves.community.restoreComment',
        data: {
          'subject': subjectUri,
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
        },
      ),
      parse: (data) => CommunityMutationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// Lists the communities in which [actor] holds a role. Every failure,
  /// including a malformed role list, is an [ApiException].
  Future<List<ActorRoleView>> getActorRoles(String actor) {
    return _request(
      operation: 'fetch actor roles',
      send: () => _dio.get(
        '/xrpc/social.coves.community.getActorRoles',
        queryParameters: {'actor': actor},
      ),
      parse: (data) {
        final roles = _asJsonMap(data)['roles'];
        if (roles is! List) {
          throw const FormatException('roles must be a list');
        }
        return [for (final role in roles) ActorRoleView.fromJson(role)];
      },
    );
  }

  /// Removes [subject] at [expectedVersion] for [reason].
  ///
  /// Throws [ArgumentError] without sending a request when [reason] is
  /// [ModerationReason.unknown]; every other failure is an [ApiException].
  Future<ModerationMutationResult> removeContent({
    required StrongRef subject,
    required String expectedVersion,
    required String idempotencyKey,
    required ModerationReason reason,
    String? privateNote,
  }) async {
    final reasonToken = _reasonWireToken(reason);
    return _request(
      operation: 'remove content',
      send: () => _dio.post(
        '/xrpc/social.coves.moderation.removeContent',
        data: {
          'subject': _strongRefJson(subject),
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
          'reason': reasonToken,
          'privateNote': ?privateNote,
        },
      ),
      parse: (data) => ModerationMutationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// Applies the NSFW content label to [subject] at [expectedVersion].
  ///
  /// [reason] and [privateNote] are optional and omitted from the body when
  /// null. Throws [ArgumentError] without sending a request when [reason] is
  /// [ModerationReason.unknown]; every other failure is an [ApiException].
  Future<ModerationMutationResult> labelContent({
    required StrongRef subject,
    required String expectedVersion,
    required String idempotencyKey,
    ModerationReason? reason,
    String? privateNote,
  }) async {
    final reasonToken = reason == null ? null : _reasonWireToken(reason);
    return _request(
      operation: 'label content',
      send: () => _dio.post(
        '/xrpc/social.coves.moderation.labelContent',
        data: {
          'subject': _strongRefJson(subject),
          'labelValue': nsfwLabelValue,
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
          'reason': ?reasonToken,
          'privateNote': ?privateNote,
        },
      ),
      parse: (data) => ModerationMutationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// Reverses the removal made by moderation action [actionId] at
  /// [expectedVersion] for [reason].
  ///
  /// [reviewedSubject] and [privateNote] are optional and omitted from the
  /// body when null. Throws [ArgumentError] without sending a request when
  /// [reason] is [ModerationReason.unknown]; every other failure is an
  /// [ApiException].
  Future<ModerationMutationResult> restoreContent({
    required String actionId,
    required String expectedVersion,
    required String idempotencyKey,
    required ModerationReason reason,
    StrongRef? reviewedSubject,
    String? privateNote,
  }) async {
    final reasonToken = _reasonWireToken(reason);
    return _request(
      operation: 'restore content',
      send: () => _dio.post(
        '/xrpc/social.coves.moderation.restoreContent',
        data: {
          'actionId': actionId,
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
          'reason': reasonToken,
          'reviewedSubject': ?(reviewedSubject == null
              ? null
              : _strongRefJson(reviewedSubject)),
          'privateNote': ?privateNote,
        },
      ),
      parse: (data) => ModerationMutationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// Retracts the label applied by moderation action [actionId] at
  /// [expectedVersion].
  ///
  /// [reason], [reviewedSubject] and [privateNote] are optional and omitted
  /// from the body when null. Throws [ArgumentError] without sending a request
  /// when [reason] is [ModerationReason.unknown]; every other failure is an
  /// [ApiException].
  Future<ModerationMutationResult> retractContentLabel({
    required String actionId,
    required String expectedVersion,
    required String idempotencyKey,
    ModerationReason? reason,
    StrongRef? reviewedSubject,
    String? privateNote,
  }) async {
    final reasonToken = reason == null ? null : _reasonWireToken(reason);
    return _request(
      operation: 'retract content label',
      send: () => _dio.post(
        '/xrpc/social.coves.moderation.retractContentLabel',
        data: {
          'actionId': actionId,
          'expectedVersion': expectedVersion,
          'idempotencyKey': idempotencyKey,
          'reason': ?reasonToken,
          'reviewedSubject': ?(reviewedSubject == null
              ? null
              : _strongRefJson(reviewedSubject)),
          'privateNote': ?privateNote,
        },
      ),
      parse: (data) => ModerationMutationResult.fromJson(_asJsonMap(data)),
    );
  }

  /// Appeals the instance NSFW label on [subject], the signed-in user's own
  /// post or comment, with an optional [reason].
  Future<void> createLabelAppeal({required StrongRef subject, String? reason}) {
    final trimmedReason = reason?.trim();
    return _request<void>(
      operation: 'send label appeal',
      send: () => _dio.post(
        '/xrpc/com.atproto.moderation.createReport',
        data: {
          'reasonType': 'com.atproto.moderation.defs#reasonAppeal',
          'subject': {
            r'$type': 'com.atproto.repo.strongRef',
            ..._strongRefJson(subject),
          },
          if (trimmedReason != null && trimmedReason.isNotEmpty)
            'reason': trimmedReason,
        },
      ),
      parse: (_) {},
    );
  }

  /// Appeals the community NSFW label on [subject], the signed-in author's
  /// own post or comment.
  Future<CommunityLabelAppealResult> appealCommunityContentLabel({
    required StrongRef subject,
    String? reason,
  }) {
    final trimmedReason = reason?.trim();
    return _request<CommunityLabelAppealResult>(
      operation: 'send community label appeal',
      send: () => _dio.post(
        '/xrpc/social.coves.community.appealContentLabel',
        data: {
          'subject': _strongRefJson(subject),
          if (trimmedReason != null && trimmedReason.isNotEmpty)
            'reason': trimmedReason,
        },
      ),
      parse: (data) => CommunityLabelAppealResult.fromJson(_asJsonMap(data)),
    );
  }

  static Map<String, String> _strongRefJson(StrongRef ref) => {
    'uri': ref.uri,
    'cid': ref.cid,
  };

  static String _reasonWireToken(ModerationReason reason) {
    final reasonToken = reason.wireToken;
    if (reasonToken == null) {
      throw ArgumentError.value(
        reason,
        'reason',
        'must be a known moderation reason',
      );
    }
    return reasonToken;
  }

  Future<int> getUnreadCount() {
    return _request(
      operation: 'fetch unread notification count',
      redactParseErrorDetail: true,
      send: () => _dio.get('/xrpc/social.coves.notification.getUnreadCount'),
      parse: (data) {
        final count = _asJsonMap(data)['count'];
        if (count is! int) {
          throw ApiException('Invalid unread notification count response');
        }
        return count;
      },
    );
  }

  Future<NotificationPage> listNotifications({String? cursor}) {
    return _request(
      operation: 'fetch notifications',
      redactParseErrorDetail: true,
      send: () => _dio.get(
        '/xrpc/social.coves.notification.listNotifications',
        queryParameters: {'cursor': ?cursor},
      ),
      parse: (data) => NotificationPage.fromJson(_asJsonMap(data)),
    );
  }

  Future<void> updateNotificationsSeen({required String seenAt}) {
    return _request<void>(
      operation: 'update notification seen time',
      redactParseErrorDetail: true,
      send: () => _dio.post(
        '/xrpc/social.coves.notification.updateSeen',
        data: {'seenAt': seenAt},
      ),
      parse: (_) {},
    );
  }

  /// Fetches the at-uris of the feed generators the AppView describes.
  ///
  /// Entries that are not at-uri strings are skipped.
  Future<List<String>> describeFeedGeneratorUris() {
    return _request(
      operation: 'describe feed generators',
      send: () => _dio.get('/xrpc/social.coves.feed.describeFeedGenerator'),
      parse: (data) {
        final feeds = _asJsonMap(data)['feeds'];
        if (feeds is! List) {
          throw FormatException(
            'Expected feeds to be a List but got ${feeds.runtimeType}',
          );
        }
        return [
          for (final feed in feeds)
            if (feed is Map<String, dynamic>)
              if (feed['uri'] case final String uri
                  when uri.startsWith('at://'))
                uri,
        ];
      },
    );
  }

  /// Reports feed interactions (seen, clickthrough) for one feed generator.
  Future<void> sendInteractions({
    required String feed,
    required List<SeenInteraction> interactions,
  }) {
    return _request<void>(
      operation: 'send feed interactions',
      send: () => _dio.post(
        '/xrpc/social.coves.feed.sendInteractions',
        data: {
          'feed': feed,
          'interactions': [
            for (final interaction in interactions) interaction.toJson(),
          ],
        },
      ),
      parse: (_) {},
    );
  }

  Future<NotificationPreferences> getNotificationPreferences() {
    return _request(
      operation: 'fetch notification preferences',
      redactParseErrorDetail: true,
      send: () => _dio.get('/xrpc/social.coves.notification.getPreferences'),
      parse: (data) => NotificationPreferences.fromJson(_asJsonMap(data)),
    );
  }

  Future<NotificationPreferences> putNotificationPreferences({
    bool? postReply,
    bool? commentReply,
    bool? mention,
    bool? upvote,
  }) {
    return _request(
      operation: 'update notification preferences',
      redactParseErrorDetail: true,
      send: () => _dio.post(
        '/xrpc/social.coves.notification.putPreferences',
        data: {
          'postReply': ?postReply,
          'commentReply': ?commentReply,
          'mention': ?mention,
          'upvote': ?upvote,
        },
      ),
      parse: (data) => NotificationPreferences.fromJson(_asJsonMap(data)),
    );
  }

  Future<ViewerAuthority> getViewerAuthority() {
    return _request(
      operation: 'fetch viewer authority',
      send: () => _dio.get('/xrpc/social.coves.actor.getViewerAuthority'),
      parse: (data) {
        final json = _asJsonMap(data);
        try {
          return ViewerAuthority.fromJson(json);
        } on FormatException {
          throw ApiException('Invalid viewer authority response');
        }
      },
    );
  }

  /// List communities with optional filtering
  ///
  /// Fetches a list of communities with pagination support.
  /// Requires authentication when filtering by subscribed communities.
  ///
  /// Parameters:
  /// - [limit]: Number of communities per page (default: 50, max: 100)
  /// - [cursor]: Pagination cursor from previous response
  /// - [sort]: Sort order - 'popular', 'new', or 'alphabetical'
  ///   (default: 'popular')
  /// - [subscribed]: If true, only return communities the user is
  ///   subscribed to
  Future<CommunitiesResponse> listCommunities({
    int limit = 50,
    String? cursor,
    String sort = 'popular',
    bool? subscribed,
  }) {
    return _request(
      operation: 'fetch communities',
      send: () => _dio.get(
        '/xrpc/social.coves.community.list',
        queryParameters: {
          'limit': limit,
          'sort': sort,
          'cursor': ?cursor,
          if (subscribed ?? false) 'subscribed': 'true',
        },
      ),
      parse: (data) => CommunitiesResponse.fromJson(_asJsonMap(data)),
    );
  }

  /// Default page size for [searchCommunities].
  static const int communitySearchLimit = 50;

  /// Search communities by name, display name or description
  ///
  /// Server-side search over every community the AppView knows, so a
  /// result does not depend on which sorted page the client happened to
  /// load. Ranked by the server: exact and prefix name matches first.
  ///
  /// Parameters:
  /// - [query]: Search text (required, non-empty)
  /// - [limit]: Number of results (default: 50, max: 100)
  Future<CommunitiesResponse> searchCommunities({
    required String query,
    int limit = communitySearchLimit,
    String sort = 'relevance',
    String? cursor,
  }) {
    return _request(
      operation: 'search communities',
      parseErrorCode: 'InvalidSearchResponse',
      redactParseErrorDetail: true,
      send: () => _dio.get(
        '/xrpc/social.coves.community.search',
        queryParameters: {
          'q': query,
          'limit': limit,
          if (sort != 'relevance') 'sort': sort,
          'cursor': ?cursor,
        },
      ),
      parse: (data) {
        final page = _asJsonMap(data);
        final results = CommunitiesResponse.fromJson(page);
        final offset = page['cursor'];
        final total = page['total'];
        final next =
            offset is int &&
                total is int &&
                offset < total &&
                offset > (int.tryParse(cursor ?? '') ?? 0)
            ? '$offset'
            : results.cursor;
        _validateSearchResults(
          page['communities'],
          results.communities,
          cursor,
          next,
        );
        return CommunitiesResponse(
          communities: results.communities,
          cursor: next,
        );
      },
    );
  }

  /// Get a single community by identifier
  ///
  /// Fetches community details by DID or handle.
  /// Does not require authentication.
  ///
  /// Parameters:
  /// - [community]: Community DID or handle (required)
  Future<CommunityView> getCommunity({required String community}) {
    return _request(
      operation: 'fetch community',
      send: () => _dio.get(
        '/xrpc/social.coves.community.get',
        queryParameters: {'community': community},
      ),
      parse: (data) => CommunityView.fromJson(_asJsonMap(data)),
    );
  }

  /// The owner and moderators of [community] (a DID), from
  /// social.coves.community.getModerators.
  Future<CommunityRoster> getModerators({required String community}) {
    return _request(
      operation: 'fetch community moderators',
      send: () => _dio.get(
        '/xrpc/social.coves.community.getModerators',
        queryParameters: {'community': community},
      ),
      parse: (data) => CommunityRoster.fromJson(_asJsonMap(data)),
    );
  }

  /// Resolves [handle] to its DID through the AppView's
  /// com.atproto.identity.resolveHandle.
  Future<String> resolveHandle({required String handle}) {
    return _request(
      operation: 'resolve handle',
      send: () => _dio.get(
        '/xrpc/com.atproto.identity.resolveHandle',
        queryParameters: {'handle': handle},
      ),
      parse: (data) {
        final did = _asJsonMap(data)['did'];
        if (did is! String) {
          throw FormatException(
            'Expected did string but got ${did.runtimeType}',
          );
        }
        return did;
      },
    );
  }

  /// Create a new post in a community
  ///
  /// Creates a new post with optional title, content, and embed.
  /// Requires authentication.
  ///
  /// Parameters:
  /// - [community]: Community identifier (required)
  /// - [title]: Post title (optional)
  /// - [content]: Post content (optional)
  /// - [embed]: External embed (link, image, etc.) (optional)
  /// - [langs]: Language codes for the post (optional)
  /// - [labels]: Self-applied content labels (optional)
  Future<CreatePostResponse> createPost({
    required String community,
    String? title,
    String? content,
    List<RichTextFacet>? facets,
    PostEmbedInput? embed,
    List<String>? langs,
    SelfLabels? labels,
  }) {
    return _request(
      operation: 'create post',
      send: () => _dio.post(
        '/xrpc/social.coves.community.post.create',
        data: {
          'community': community,
          'title': ?title,
          'content': ?content,
          if (facets != null && facets.isNotEmpty)
            'facets': facets.map((f) => f.toJson()).toList(),
          if (embed != null) 'embed': embed.toJson(),
          if (langs != null && langs.isNotEmpty) 'langs': langs,
          if (labels != null) 'labels': labels.toJson(),
        },
      ),
      parse: (data) => CreatePostResponse.fromJson(_asJsonMap(data)),
    );
  }

  /// Upload one post image as the raw request body.
  ///
  /// POST /xrpc/social.coves.media.uploadImage with [contentType] and a
  /// 120 s send and receive timeout on this request only.
  Future<UploadImageResponse> uploadImage(
    Uint8List bytes,
    String contentType, {
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
  }) {
    return _request(
      operation: 'upload image',
      send: () => _dio.post(
        '/xrpc/social.coves.media.uploadImage',
        data: bytes,
        options: Options(
          contentType: contentType,
          sendTimeout: _uploadImageTimeout,
          receiveTimeout: _uploadImageTimeout,
        ),
        cancelToken: cancelToken,
        onSendProgress: onSendProgress,
      ),
      parse: (data) => UploadImageResponse.fromJson(_asJsonMap(data)),
    );
  }

  /// Send and receive timeout of one image upload: a 10 MB body over a slow
  /// uplink outlasts the shared 30 s receive timeout. Matches the AppView's
  /// upload read timeout.
  static const _uploadImageTimeout = Duration(seconds: 120);

  /// Delete a post
  ///
  /// Deletes a post from the community. Only the post author can delete.
  /// Requires authentication.
  ///
  /// Parameters:
  /// - [uri]: AT-URI of the post to delete
  ///
  /// Throws:
  /// - [AuthenticationException] if not authenticated (401)
  /// - [ApiException] with statusCode 403 if not the post author
  /// - [NotFoundException] if post doesn't exist (404)
  /// - [NetworkException] for connection issues
  Future<void> deletePost({required String uri}) {
    return _request(
      operation: 'delete post',
      send: () => _dio.post(
        '/xrpc/social.coves.community.post.delete',
        data: {'uri': uri},
      ),
      parse: (_) {},
    );
  }

  /// Create a new community
  ///
  /// Creates a new community with the given name, display name, and
  /// description. Requires authentication and admin privileges
  /// (backend enforces).
  ///
  /// Parameters:
  /// - [name]: DNS-valid unique identifier (e.g., "worldnews")
  /// - [displayName]: Human-readable display name (e.g., "World News")
  /// - [description]: Community description
  /// - [visibility]: Visibility level - 'public', 'unlisted', or 'private'
  ///   (default: 'public')
  Future<CreateCommunityResponse> createCommunity({
    required String name,
    required String displayName,
    required String description,
    String visibility = 'public',
  }) {
    return _request(
      operation: 'create community',
      send: () => _dio.post(
        '/xrpc/social.coves.community.create',
        data: {
          'name': name,
          'displayName': displayName,
          'description': description,
          'visibility': visibility,
        },
      ),
      parse: (data) => CreateCommunityResponse.fromJson(_asJsonMap(data)),
    );
  }

  /// Get the signed-in viewer's community creation allowance
  ///
  /// Reports whether the viewer can create a community now and, when a
  /// per-account limit applies, the limit, how many creates remain, and
  /// when the next one frees up.
  ///
  /// Throws:
  /// - [AuthenticationException] if not authenticated (401)
  /// - [NetworkException] for connection issues
  Future<CommunityCreationAllowance> getCreationAllowance() {
    return _request(
      operation: 'fetch community creation allowance',
      send: () => _dio.get('/xrpc/social.coves.community.getCreationAllowance'),
      parse: (data) => CommunityCreationAllowance.fromJson(_asJsonMap(data)),
    );
  }

  /// Get user profile by DID or handle
  ///
  /// Fetches detailed profile information for a user.
  /// Works with both DID (did:plc:...) or handle (user.bsky.social).
  ///
  /// Parameters:
  /// - [actor]: User's DID or handle (required)
  ///
  /// Throws:
  /// - `NotFoundException` if the user does not exist
  /// - `AuthenticationException` if authentication is required/expired
  /// - `ApiException` for other API errors
  Future<UserProfile> getProfile({required String actor}) {
    return _request(
      operation: 'fetch profile',
      send: () => _dio.get(
        '/xrpc/social.coves.actor.getProfile',
        queryParameters: {'actor': actor},
      ),
      parse: (data) => UserProfile.fromJson(_asJsonMap(data)),
    );
  }

  /// What the viewer's Bluesky profile can fill in on their Coves profile.
  Future<BlueskyProfileImport> getBlueskyProfileImport() {
    return _request(
      operation: 'fetch Bluesky profile import',
      send: () => _dio.get('/xrpc/social.coves.actor.getBlueskyProfileImport'),
      parse: (data) => BlueskyProfileImport.fromJson(_asJsonMap(data)),
    );
  }

  /// Copies [fields] from the viewer's Bluesky profile and returns the fields
  /// the server imported. Server errors keep their XRPC code in
  /// [ApiException.errorCode], e.g. 'NothingToImport' or 'Conflict'.
  Future<List<BlueskyProfileField>> importBlueskyProfile(
    List<BlueskyProfileField> fields,
  ) {
    return _request(
      operation: 'import Bluesky profile',
      send: () => _dio.post(
        '/xrpc/social.coves.actor.importBlueskyProfile',
        data: {
          'fields': [for (final field in fields) field.wireName],
        },
      ),
      parse: (data) {
        final imported = _asJsonMap(data)['imported'];
        if (imported is! List) {
          throw const FormatException('imported must be a list');
        }
        return [
          for (final name in imported)
            if (name is String) ?BlueskyProfileField.fromWireName(name),
        ];
      },
    );
  }

  /// Declines the automatic Bluesky import offer.
  Future<void> dismissBlueskyProfileImport() {
    return _request(
      operation: 'dismiss Bluesky profile import',
      send: () =>
          _dio.post('/xrpc/social.coves.actor.dismissBlueskyProfileImport'),
      parse: (_) {},
    );
  }

  /// Whether to show the viewer the first-sign-in flow. A 404
  /// `AccountNotFound` means do not show.
  Future<bool> getFirstSignIn() {
    return _request(
      operation: 'fetch first sign-in',
      send: () => _dio.get('/xrpc/social.coves.actor.getFirstSignIn'),
      parse: (data) {
        final show = _asJsonMap(data)['show'];
        if (show is! bool) {
          throw const FormatException('show must be a bool');
        }
        return show;
      },
    );
  }

  /// Marks the first-sign-in flow as done (completed, skipped or closed).
  Future<void> dismissFirstSignIn() {
    return _request(
      operation: 'dismiss first sign-in',
      send: () => _dio.post('/xrpc/social.coves.actor.dismissFirstSignIn'),
      parse: (_) {},
    );
  }

  /// Emails the viewer a verification code. Server errors keep their XRPC
  /// code in [ApiException.errorCode].
  Future<void> requestEmailVerification() {
    return _request(
      operation: 'request email verification',
      send: () =>
          _dio.post('/xrpc/social.coves.actor.requestEmailVerification'),
      parse: (_) {},
    );
  }

  /// Confirms the emailed verification [code]. Server errors keep their
  /// XRPC code in [ApiException.errorCode].
  Future<void> confirmEmailVerification(String code) {
    return _request(
      operation: 'confirm email verification',
      send: () => _dio.post(
        '/xrpc/social.coves.actor.confirmEmailVerification',
        data: {'code': code},
      ),
      parse: (_) {},
      redactParseErrorDetail: true,
    );
  }

  /// The viewer's verified methods from GET /api/me, or null when the field
  /// is absent (not Coves-hosted, or the lookup failed server-side).
  /// Non-string entries are skipped.
  Future<List<String>?> getVerifiedMethods() {
    return _request(
      operation: 'fetch verified methods',
      send: () => _dio.get('/api/me'),
      parse: (data) {
        final methods = _asJsonMap(data)['verifiedMethods'];
        if (methods == null) {
          return null;
        }
        if (methods is! List) {
          throw const FormatException('verifiedMethods must be a list');
        }
        return [
          for (final method in methods)
            if (method is String) method,
        ];
      },
      redactParseErrorDetail: true,
    );
  }

  /// Get posts by a specific actor
  ///
  /// Fetches posts created by a specific user using the dedicated
  /// actor posts endpoint.
  ///
  /// Parameters:
  /// - [actor]: User's DID or handle (required)
  /// - [filter]: Post filter type (optional):
  ///   - 'posts_with_replies': Include replies
  ///   - 'posts_no_replies': Exclude replies (default behavior)
  ///   - 'posts_with_media': Only posts with media attachments
  /// - [community]: Filter to posts in a specific community (optional)
  /// - [limit]: Number of posts per page (default: 15, max: 50)
  /// - [cursor]: Pagination cursor from previous response
  ///
  /// Throws:
  /// - `NotFoundException` if the actor does not exist
  /// - `AuthenticationException` if authentication is required/expired
  /// - `ApiException` for other API errors
  Future<TimelineResponse> getAuthorPosts({
    required String actor,
    String? filter,
    String? community,
    int limit = 15,
    String? cursor,
  }) {
    return _request(
      operation: 'fetch actor posts',
      send: () => _dio.get(
        '/xrpc/social.coves.actor.getPosts',
        queryParameters: {
          'actor': actor,
          'limit': limit,
          'filter': ?filter,
          'community': ?community,
          'cursor': ?cursor,
        },
      ),
      parse: (data) => TimelineResponse.fromJson(_asJsonMap(data)),
    );
  }

  /// Get the posts and comments the signed-in viewer has liked (upvoted),
  /// newest like first.
  ///
  /// Likes are private: only the actor themself may list them.
  ///
  /// Parameters:
  /// - [actor]: The signed-in user's DID (required)
  /// - [filter]: Which liked items to list (default: all)
  /// - [limit]: Number of items per page (default: 15)
  /// - [cursor]: Pagination cursor from previous response
  ///
  /// Throws:
  /// - `AuthenticationException` if signed out or the session expired
  /// - `ApiException` (status 403) when [actor] is not the viewer
  /// - `ApiException` when the page has items but none of them parse
  /// - `ApiException` for other API errors
  Future<LikesResponse> getActorLikes({
    required String actor,
    LikesFilter filter = LikesFilter.all,
    int limit = 15,
    String? cursor,
  }) {
    return _request(
      operation: 'fetch actor likes',
      redactParseErrorDetail: true,
      send: () => _dio.get(
        '/xrpc/social.coves.actor.getLikes',
        queryParameters: {
          'actor': actor,
          // Omitting the filter means all; only narrowing filters are sent.
          if (filter != LikesFilter.all) 'filter': filter.wireValue,
          'limit': limit,
          'cursor': ?cursor,
        },
      ),
      parse: (data) {
        final json = _asJsonMap(data);
        final response = LikesResponse.fromJson(json);
        // Items exist but none parsed (e.g. an older backend without
        // `$type`): a failed page, not an empty one, or the client would
        // walk the cursor through nothing to a false "No likes yet".
        final rawFeed = json['feed'];
        if (response.feed.isEmpty && rawFeed is List && rawFeed.isNotEmpty) {
          throw ApiException('No liked item in the page could be read');
        }
        return response;
      },
    );
  }

  /// Get comments by a specific actor
  ///
  /// Fetches comments created by a specific user for their profile page.
  ///
  /// Parameters:
  /// - [actor]: User's DID or handle (required)
  /// - [community]: Filter to comments in a specific community (optional)
  /// - [limit]: Number of comments per page (default: 50, max: 100)
  /// - [cursor]: Pagination cursor from previous response
  ///
  /// Throws:
  /// - `NotFoundException` if the actor does not exist
  /// - `AuthenticationException` if authentication is required/expired
  /// - `ApiException` for other API errors
  Future<ActorCommentsResponse> getActorComments({
    required String actor,
    String? community,
    int limit = 50,
    String? cursor,
  }) {
    return _request(
      operation: 'fetch actor comments',
      send: () => _dio.get(
        '/xrpc/social.coves.actor.getComments',
        queryParameters: {
          'actor': actor,
          'limit': limit,
          'community': ?community,
          'cursor': ?cursor,
        },
      ),
      parse: (data) => ActorCommentsResponse.fromJson(_asJsonMap(data)),
    );
  }

  /// Subscribe to a community
  ///
  /// Subscribes the authenticated user to a community.
  /// Requires authentication.
  ///
  /// Parameters:
  /// - [community]: Community DID or handle (required)
  ///
  /// Returns the subscription URI on success.
  Future<String> subscribeToCommunity({required String community}) {
    return _request(
      operation: 'subscribe to community',
      send: () => _dio.post(
        '/xrpc/social.coves.community.subscribe',
        data: {'community': community},
      ),
      parse: (data) {
        final uri = _asJsonMap(data)['uri'] as String?;
        if (uri == null || uri.isEmpty) {
          throw ApiException('Server returned invalid subscription response');
        }
        return uri;
      },
    );
  }

  /// Unsubscribe from a community
  ///
  /// Unsubscribes the authenticated user from a community.
  /// Requires authentication.
  ///
  /// Parameters:
  /// - [community]: Community DID or handle (required)
  Future<void> unsubscribeFromCommunity({required String community}) {
    return _request(
      operation: 'unsubscribe from community',
      send: () => _dio.post(
        '/xrpc/social.coves.community.unsubscribe',
        data: {'community': community},
      ),
      parse: (_) {},
    );
  }

  /// Block a user by DID. Returns the block record URI.
  Future<String> blockUser({required String actor}) => _performBlock(
    did: actor,
    didLabel: 'user',
    endpoint: '/xrpc/social.coves.actor.blockUser',
    dataKey: 'subject',
  );

  /// Unblock a user by DID.
  Future<void> unblockUser({required String actor}) => _performUnblock(
    did: actor,
    didLabel: 'user',
    endpoint: '/xrpc/social.coves.actor.unblockUser',
    dataKey: 'subject',
  );

  /// Block a community by DID. Returns the block record URI.
  Future<String> blockCommunity({required String community}) => _performBlock(
    did: community,
    didLabel: 'community',
    endpoint: '/xrpc/social.coves.community.blockCommunity',
    dataKey: 'community',
  );

  /// Unblock a community by DID.
  Future<void> unblockCommunity({required String community}) => _performUnblock(
    did: community,
    didLabel: 'community',
    endpoint: '/xrpc/social.coves.community.unblockCommunity',
    dataKey: 'community',
  );

  /// Shared helper for block operations that return a record URI.
  Future<String> _performBlock({
    required String did,
    required String didLabel,
    required String endpoint,
    required String dataKey,
  }) async {
    if (did.isEmpty || !did.startsWith('did:')) {
      throw ApiException('Invalid $didLabel DID');
    }
    return _request(
      operation: 'block $didLabel',
      send: () => _dio.post(endpoint, data: {dataKey: did}),
      parse: (data) {
        final recordUri =
            (_asJsonMap(data)['block'] as Map<String, dynamic>)['recordUri']
                as String?;
        if (recordUri == null || recordUri.isEmpty) {
          throw ApiException('Server returned invalid block response');
        }
        return recordUri;
      },
    );
  }

  /// Shared helper for unblock operations.
  Future<void> _performUnblock({
    required String did,
    required String didLabel,
    required String endpoint,
    required String dataKey,
  }) async {
    if (did.isEmpty || !did.startsWith('did:')) {
      throw ApiException('Invalid $didLabel DID');
    }
    return _request(
      operation: 'unblock $didLabel',
      send: () => _dio.post(endpoint, data: {dataKey: did}),
      parse: (_) {},
    );
  }

  /// Update a community's profile (e.g., avatar)
  ///
  /// Updates a community's profile with a new avatar image.
  /// Requires authentication and admin privileges (backend enforces).
  ///
  /// Parameters:
  /// - [communityDid]: The DID of the community to update (required)
  /// - [imageBytes]: The avatar image bytes (required, max 1 MB)
  /// - [mimeType]: The MIME type of the image (required)
  ///   Supported: 'image/jpeg', 'image/png', 'image/webp'
  ///
  /// Returns [CreateCommunityResponse] with updated community info.
  ///
  /// Throws:
  /// - [ApiException] if image exceeds 1 MB or has unsupported MIME type
  /// - [AuthenticationException] if not authenticated
  /// - [ApiException] for other API errors
  Future<CreateCommunityResponse> updateCommunity({
    required String communityDid,
    required Uint8List imageBytes,
    required String mimeType,
  }) async {
    if (imageBytes.length > ImageUploadLimits.avatarMaxSizeBytes) {
      throw ApiException(
        'Image size exceeds maximum of 1 MB '
        '(${ImageUploadLimits.formatMegabytes(imageBytes.length)})',
      );
    }
    _validateImageMimeType(mimeType);

    return _request(
      operation: 'update community',
      send: () => _dio.post(
        '/xrpc/social.coves.community.update',
        data: {
          'communityDid': communityDid,
          'avatarBlob': base64Encode(imageBytes),
          'avatarMimeType': mimeType,
        },
      ),
      parse: (data) => CreateCommunityResponse.fromJson(_asJsonMap(data)),
    );
  }

  /// Update the authenticated user's profile
  ///
  /// All parameters are optional - only non-null values will be sent to
  /// the API. This allows updating individual fields without affecting
  /// others.
  ///
  /// Parameters:
  /// - [displayName]: New display name (optional, max 64 chars)
  /// - [bio]: New bio text, sent as `description` (optional, max 256 chars)
  /// - [avatarBytes]: Avatar image bytes (optional, max 1 MB)
  /// - [avatarMimeType]: Avatar MIME type (required if avatarBytes provided)
  /// - [bannerBytes]: Banner image bytes (optional, max 2 MB)
  /// - [bannerMimeType]: Banner MIME type (required if bannerBytes provided)
  ///
  /// Returns [UpdateProfileResponse] with URI and CID of updated profile.
  ///
  /// Throws:
  /// - [ApiException] if validation fails (size, MIME type, missing params)
  /// - [AuthenticationException] if not authenticated
  /// - [ApiException] for other API errors
  Future<UpdateProfileResponse> updateProfile({
    String? displayName,
    String? bio,
    Uint8List? avatarBytes,
    String? avatarMimeType,
    Uint8List? bannerBytes,
    String? bannerMimeType,
  }) async {
    // Validate avatar if provided
    if (avatarBytes != null) {
      if (avatarMimeType == null) {
        throw ApiException('avatarMimeType required when avatarBytes provided');
      }
      if (avatarBytes.length > ImageUploadLimits.avatarMaxSizeBytes) {
        throw ApiException(
          'Avatar size exceeds maximum of 1 MB '
          '(${ImageUploadLimits.formatMegabytes(avatarBytes.length)})',
        );
      }
      _validateImageMimeType(avatarMimeType);
    }

    // Validate banner if provided
    if (bannerBytes != null) {
      if (bannerMimeType == null) {
        throw ApiException('bannerMimeType required when bannerBytes provided');
      }
      if (bannerBytes.length > ImageUploadLimits.bannerMaxSizeBytes) {
        throw ApiException(
          'Banner size exceeds maximum of 2 MB '
          '(${ImageUploadLimits.formatMegabytes(bannerBytes.length)})',
        );
      }
      _validateImageMimeType(bannerMimeType);
    }

    return _request(
      operation: 'update profile',
      send: () => _dio.post(
        '/xrpc/social.coves.actor.updateProfile',
        data: {
          'displayName': ?displayName,
          'description': ?bio,
          if (avatarBytes != null) ...{
            'avatarBlob': base64Encode(avatarBytes),
            'avatarMimeType': avatarMimeType,
          },
          if (bannerBytes != null) ...{
            'bannerBlob': base64Encode(bannerBytes),
            'bannerMimeType': bannerMimeType,
          },
        },
      ),
      parse: (data) => UpdateProfileResponse.fromJson(_asJsonMap(data)),
    );
  }

  /// Validate image MIME type for profile images
  void _validateImageMimeType(String mimeType) {
    const supportedMimeTypes = {'image/jpeg', 'image/png', 'image/webp'};
    if (!supportedMimeTypes.contains(mimeType)) {
      throw ApiException(
        'Unsupported image type: $mimeType. '
        'Supported types: ${supportedMimeTypes.join(', ')}',
      );
    }
  }

  /// Submit a report for content moderation
  ///
  /// Reports a post or comment to administrators for review.
  /// Requires authentication.
  ///
  /// Parameters:
  /// - [targetUri]: AT-URI of the content being reported (post or comment)
  /// - [reason]: Category of the report. Must be one of:
  ///   'spam', 'harassment', 'doxing', 'illegal', 'csam', 'other'
  /// - [explanation]: Optional description (max 1000 characters)
  ///
  /// Returns the report ID on success.
  ///
  /// Throws:
  /// - [AuthenticationException] if not authenticated
  /// - [ApiException] if validation fails or server error
  Future<int> submitReport({
    required String targetUri,
    required String reason,
    String? explanation,
  }) async {
    // Validate inputs before making API call
    const validReasons = {
      'spam',
      'harassment',
      'doxing',
      'illegal',
      'csam',
      'other',
    };

    if (targetUri.isEmpty || !targetUri.startsWith('at://')) {
      throw ApiException('Invalid target URI');
    }

    if (!validReasons.contains(reason)) {
      throw ApiException('Invalid report reason: $reason');
    }

    if (explanation != null && explanation.runes.length > 1000) {
      throw ApiException(
        'Explanation exceeds maximum length of 1000 characters',
      );
    }

    return _request(
      operation: 'submit report',
      send: () => _dio.post(
        '/xrpc/social.coves.admin.submitReport',
        data: {
          'targetUri': targetUri,
          'reason': reason,
          if (explanation != null && explanation.isNotEmpty)
            'explanation': explanation,
        },
      ),
      parse: (data) {
        final reportId = _asJsonMap(data)['reportId'] as int?;
        if (reportId == null) {
          throw ApiException('Server returned invalid report response');
        }
        return reportId;
      },
    );
  }

  /// Dispose resources
  void dispose() {
    _dio.close();
  }
}

/// Response from POST /xrpc/social.coves.actor.updateProfile
class UpdateProfileResponse {
  const UpdateProfileResponse({required this.uri, required this.cid});

  factory UpdateProfileResponse.fromJson(Map<String, dynamic> json) {
    final uri = json['uri'];
    final cid = json['cid'];

    if (uri is! String || uri.isEmpty) {
      throw const FormatException(
        'UpdateProfileResponse: missing or invalid uri',
      );
    }
    if (cid is! String || cid.isEmpty) {
      throw const FormatException(
        'UpdateProfileResponse: missing or invalid cid',
      );
    }

    return UpdateProfileResponse(uri: uri, cid: cid);
  }

  final String uri;
  final String cid;
}
