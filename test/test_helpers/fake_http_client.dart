import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One request a [FakeHttpOverrides] client received.
typedef FakeHttpRequest = ({String method, Uri uri, Object? body});

/// Answers a request with a status and a JSON body.
typedef FakeHttpResponder = ({int status, Object? body}) Function(
  FakeHttpRequest request,
);

/// Replaces dart:io's HttpClient for code that builds its own Dio (such as
/// a service constructed with no injected Dio), answering every request
/// from [responder] and recording it in [requests].
///
/// Set it as `HttpOverrides.global` before the first request: the shared
/// connection pools create their HttpClient once and keep it, so tests in
/// one file change [responder] instead of installing a new override.
class FakeHttpOverrides extends HttpOverrides {
  FakeHttpResponder responder = (_) => (status: 404, body: null);
  final List<FakeHttpRequest> requests = [];

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _FakeHttpClient(this);
}

class _FakeHttpClient implements HttpClient {
  _FakeHttpClient(this._overrides);

  final FakeHttpOverrides _overrides;

  @override
  Duration? connectionTimeout;

  @override
  Duration idleTimeout = const Duration(seconds: 15);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeHttpClientRequest(_overrides, method, url);

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientRequest implements HttpClientRequest {
  _FakeHttpClientRequest(this._overrides, this.method, this.uri);

  final FakeHttpOverrides _overrides;
  final List<int> _bytes = [];

  @override
  final String method;

  @override
  final Uri uri;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  bool followRedirects = true;

  @override
  int maxRedirects = 5;

  @override
  bool persistentConnection = true;

  @override
  int contentLength = -1;

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await stream.forEach(_bytes.addAll);
  }

  @override
  void add(List<int> data) => _bytes.addAll(data);

  @override
  Future<HttpClientResponse> close() async {
    final text = utf8.decode(_bytes);
    final request = (
      method: method,
      uri: uri,
      body: text.isEmpty ? null : jsonDecode(text),
    );
    _overrides.requests.add(request);
    final reply = _overrides.responder(request);
    return _FakeHttpClientResponse(
      reply.status,
      reply.body == null ? <int>[] : utf8.encode(jsonEncode(reply.body)),
    );
  }

  @override
  void abort([Object? exception, StackTrace? stackTrace]) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _FakeHttpClientResponse(this.statusCode, this._body);

  final List<int> _body;

  @override
  final int statusCode;

  @override
  final HttpHeaders headers = _FakeHttpHeaders()
    ..set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');

  @override
  bool get isRedirect => false;

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  String get reasonPhrase => statusCode == 200 ? 'OK' : 'Error';

  @override
  int get contentLength => _body.length;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(_body).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _values = {};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name.toLowerCase()] = [value.toString()];
  }

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    (_values[name.toLowerCase()] ??= []).add(value.toString());
  }

  @override
  List<String>? operator [](String name) => _values[name.toLowerCase()];

  @override
  String? value(String name) => _values[name.toLowerCase()]?.single;

  @override
  void forEach(void Function(String name, List<String> values) action) =>
      _values.forEach(action);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
