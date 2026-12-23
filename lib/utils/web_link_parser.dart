import 'package:coves_flutter/config/environment_config.dart';
import 'package:coves_flutter/utils/rich_text_composer.dart';

/// Turns a link delivered by the platform into an app destination: the
/// inverse of `WebLinkBuilder` for the read-only screens a link may open.
///
/// Accepts the configured web origin (scheme, host and port equal, no
/// userinfo) and the custom-scheme form `social.coves:/<web path>`. Each path
/// segment is decoded exactly once and must pass the handle, DID or community
/// grammar before it reaches a router location.
class WebLinkParser {
  const WebLinkParser({required this.webUrl});

  factory WebLinkParser.current() =>
      WebLinkParser(webUrl: EnvironmentConfig.current.webUrl);

  final String webUrl;

  /// The scheme of custom-scheme links, which carry no authority.
  static const String _customScheme = 'social.coves';

  /// First path segments whose second segment names a community or actor.
  static const Set<String> _routePrefixes = {'c', 'profile', 'u'};

  /// Web pages under `/profile/` whose name is not an actor.
  static const Set<String> _profilePages = {'settings', 'blocks', 'media'};

  WebLinkParseResult parse(Uri uri) {
    if (!_isAcceptedOrigin(uri)) {
      return const MalformedWebLink();
    }
    final segments = _decodedSegments(uri);
    if (segments == null) {
      return const MalformedWebLink();
    }
    final unsupported = UnsupportedWebLink(
      webUrl: uri.scheme == _customScheme ? null : _webPageUrl(segments),
    );
    if (segments.length < 2 || !_routePrefixes.contains(segments.first)) {
      return unsupported;
    }
    final prefix = segments[0];
    final value = segments[1];
    final isSinglePage = segments.length == 2;
    if (prefix == 'c') {
      if (!_isCommunityIdentifier(value)) {
        return const MalformedWebLink();
      }
      if (isSinglePage) {
        return CommunityLinkDestination(value);
      }
      return _parsePostPath(segments.sublist(2), uri.fragment) ?? unsupported;
    }
    if (_profilePages.contains(value)) {
      return unsupported;
    }
    if (!_isActor(value)) {
      return const MalformedWebLink();
    }
    return isSinglePage ? ProfileLinkDestination(value) : unsupported;
  }

  /// The page at the decoded [segments] on the configured web origin, with
  /// no query or fragment.
  Uri _webPageUrl(List<String> segments) {
    final origin = Uri.parse(webUrl);
    return Uri(
      scheme: origin.scheme,
      host: origin.host,
      port: origin.hasPort ? origin.port : null,
      pathSegments: segments,
    );
  }

  /// `post/<owner>/<rkey>` or
  /// `post/<owner>/<rkey>/comment/<commenter>/<comment rkey>`, the part of a
  /// community path after the community, or null for any other page.
  /// The community itself is not needed to find the post.
  static WebLinkParseResult? _parsePostPath(
    List<String> segments,
    String fragment,
  ) {
    final isPost = segments.length == 3 && segments[0] == 'post';
    final isComment =
        segments.length == 6 &&
        segments[0] == 'post' &&
        segments[3] == 'comment';
    if (!isPost && !isComment) {
      return null;
    }
    final owner = segments[1];
    final rkey = segments[2];
    if (!_isActor(owner) || !_isRecordKey(rkey)) {
      return const MalformedWebLink();
    }
    if (isPost) {
      const prefix = 'comment-';
      if (fragment.startsWith(prefix)) {
        final key = fragment.substring(prefix.length);
        if (_isRecordKey(key)) {
          return CommentLinkDestination(
            owner: owner,
            rkey: rkey,
            commenter: null,
            commentRkey: key,
          );
        }
      }
      return PostLinkDestination(owner: owner, rkey: rkey);
    }
    final commenter = segments[4];
    final commentRkey = segments[5];
    if (!_isActor(commenter) || !_isRecordKey(commentRkey)) {
      return const MalformedWebLink();
    }
    return CommentLinkDestination(
      owner: owner,
      rkey: rkey,
      commenter: commenter,
      commentRkey: commentRkey,
    );
  }

  /// The atproto record key grammar: 1 to 512 of `A-Za-z0-9._~:-`, not `.`
  /// or `..` (dot segments are already rejected while decoding).
  static final RegExp _recordKeyPattern = RegExp(r'^[A-Za-z0-9._~:-]{1,512}$');

  static bool _isRecordKey(String value) =>
      value != '.' && value != '..' && _recordKeyPattern.hasMatch(value);

  /// [uri]'s path with every segment replaced by `*` except a first segment
  /// that is a route prefix (`c`, `profile`, `u`), so it can be reported
  /// without the handles, names or other values the link carried.
  static String pathTemplate(Uri uri) {
    final template = [
      for (final (index, segment) in _rawSegments(uri).indexed)
        if (index == 0 && _routePrefixes.contains(segment)) segment else '*',
    ];
    return '/${template.join('/')}';
  }

  bool _isAcceptedOrigin(Uri uri) {
    if (uri.scheme == _customScheme) {
      return !uri.hasAuthority;
    }
    final origin = Uri.parse(webUrl);
    return uri.hasAuthority &&
        uri.userInfo.isEmpty &&
        uri.scheme == origin.scheme.toLowerCase() &&
        uri.host.toLowerCase() == origin.host.toLowerCase() &&
        uri.port == origin.port;
  }

  /// The encoded segments of [uri]'s path, empty for the root.
  static List<String> _rawSegments(Uri uri) {
    final path = uri.path;
    if (path.isEmpty || path == '/') {
      return const [];
    }
    return (path.startsWith('/') ? path.substring(1) : path).split('/');
  }

  /// The path segments decoded once, or null when the path is not absolute
  /// or any segment is empty, a dot segment, not valid percent-encoding, or
  /// decodes to a separator or control character.
  static List<String>? _decodedSegments(Uri uri) {
    if (uri.path.isNotEmpty && !uri.path.startsWith('/')) {
      return null;
    }
    final decoded = <String>[];
    for (final raw in _rawSegments(uri)) {
      final String segment;
      try {
        segment = Uri.decodeComponent(raw);
      } on FormatException {
        // Not UTF-8 once decoded. Uri itself re-escapes stray `%`, so the
        // percent-encoding is always well formed.
        return null;
      }
      if (segment.isEmpty ||
          segment == '.' ||
          segment == '..' ||
          segment.codeUnits.any(_isForbiddenCodeUnit)) {
        return null;
      }
      decoded.add(segment);
    }
    return decoded;
  }

  static bool _isForbiddenCodeUnit(int unit) =>
      unit < 0x20 ||
      unit == 0x7F ||
      unit == 0x2F || // /
      unit == 0x3F || // ?
      unit == 0x23 || // #
      unit == 0x5C; // \

  /// A handle or DID. A `%` left after the single decode means the segment
  /// was encoded twice, which is malformed even though the DID grammar
  /// allows `%`.
  static bool _isActor(String value) =>
      !value.contains('%') && (isValidHandle(value) || isValidDid(value));

  static bool _isCommunityIdentifier(String value) =>
      isValidCommunityAddress(value) || _isActor(value);
}

sealed class WebLinkParseResult {
  const WebLinkParseResult();
}

/// A link that opens a screen; [location] is its router location.
sealed class WebLinkDestination extends WebLinkParseResult {
  const WebLinkDestination();

  String get location;
}

final class CommunityLinkDestination extends WebLinkDestination {
  const CommunityLinkDestination(this.identifier);

  /// A community name, `name@origin`, handle or DID.
  final String identifier;

  @override
  String get location =>
      Uri(pathSegments: ['', 'community', identifier]).toString();
}

final class ProfileLinkDestination extends WebLinkDestination {
  const ProfileLinkDestination(this.actor);

  /// A handle or DID.
  final String actor;

  @override
  String get location => Uri(pathSegments: ['', 'profile', actor]).toString();
}

final class PostLinkDestination extends WebLinkDestination {
  const PostLinkDestination({required this.owner, required this.rkey});

  /// The post author's handle or DID.
  final String owner;
  final String rkey;

  @override
  String get location =>
      Uri(pathSegments: ['', 'post', owner, rkey]).toString();
}

final class CommentLinkDestination extends WebLinkDestination {
  const CommentLinkDestination({
    required this.owner,
    required this.rkey,
    required this.commenter,
    required this.commentRkey,
  });

  /// The post author's handle or DID.
  final String owner;
  final String rkey;

  /// Web fragments carry only a key; canonical links also name the author.
  final String? commenter;
  final String commentRkey;

  @override
  String get location => Uri(
    pathSegments: ['', 'post', owner, rkey, 'comment', ?commenter, commentRkey],
  ).toString();
}

/// A well-formed Coves web link to a page the app does not open.
final class UnsupportedWebLink extends WebLinkParseResult {
  const UnsupportedWebLink({this.webUrl});

  /// The page on the configured web origin, rebuilt from the validated path
  /// without the incoming query or fragment; null for a custom-scheme link.
  final Uri? webUrl;
}

/// A link outside the accepted origins or the path grammar.
final class MalformedWebLink extends WebLinkParseResult {
  const MalformedWebLink();
}
