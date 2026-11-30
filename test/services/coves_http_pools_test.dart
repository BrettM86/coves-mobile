import 'dart:io';

import 'package:coves_flutter/services/coves_http.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// An [HttpClient] that records what the shared pools configure on it and
/// every request opened through it, and fails each request as a refused
/// connection so nothing reaches the network.
class _RecordingHttpClient implements HttpClient {
  @override
  Duration idleTimeout = const Duration(seconds: 15);

  @override
  Duration? connectionTimeout;

  final List<String> openedMethods = [];
  bool closed = false;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    openedMethods.add(method);
    return Future.error(const SocketException('recording client: refused'));
  }

  @override
  void close({bool force = false}) {
    closed = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late List<_RecordingHttpClient> createdClients;
  late CovesHttpPools pools;

  setUp(() {
    createdClients = [];
    pools = CovesHttpPools(
      createHttpClient: () {
        final client = _RecordingHttpClient();
        createdClients.add(client);
        return client;
      },
    );
  });

  /// Sends [method] through [dio] (it fails at the recording client) and
  /// returns the idle timeout of the pool client that opened it.
  ///
  /// Dio upper-cases the method of every request it builds, so a lower-case
  /// method only reaches the shared adapter from a caller that hands it
  /// [RequestOptions] directly; [dio] null sends it that way.
  Future<Duration> idleTimeoutOfPoolFor(Dio? dio, String method) async {
    await expectLater(
      dio == null
          ? pools.adapter.fetch(
              RequestOptions(
                path: 'http://127.0.0.1:1/xrpc/test',
                method: method,
              ),
              null,
              null,
            )
          : dio.request<void>('/xrpc/test', options: Options(method: method)),
      throwsA(isA<DioException>()),
    );
    final openers = createdClients
        .where((client) => client.openedMethods.contains(method))
        .toList();
    expect(openers, hasLength(1), reason: '$method opened on one pool');
    return openers.single.idleTimeout;
  }

  test('reads go to a 60 s idle pool and writes to a 15 s one, shared by '
      'every client and kept open when one client closes', () async {
    final closedClient = pools.createDio();
    final liveClient = pools.createDio(headers: {'X-Test': '1'});

    // Warm both pools from the client that then closes.
    await idleTimeoutOfPoolFor(closedClient, 'GET');
    await idleTimeoutOfPoolFor(closedClient, 'POST');
    closedClient.close();

    const rows = <(String, Duration, {bool throughAdapter})>[
      ('GET', Duration(seconds: 60), throughAdapter: false),
      ('HEAD', Duration(seconds: 60), throughAdapter: false),
      ('OPTIONS', Duration(seconds: 60), throughAdapter: false),
      ('get', Duration(seconds: 60), throughAdapter: true),
      ('head', Duration(seconds: 60), throughAdapter: true),
      ('options', Duration(seconds: 60), throughAdapter: true),
      ('POST', Duration(seconds: 15), throughAdapter: false),
      ('PUT', Duration(seconds: 15), throughAdapter: false),
      ('PATCH', Duration(seconds: 15), throughAdapter: false),
      ('DELETE', Duration(seconds: 15), throughAdapter: false),
    ];
    for (final (method, expectedIdleTimeout, :throughAdapter) in rows) {
      expect(
        await idleTimeoutOfPoolFor(throughAdapter ? null : liveClient, method),
        expectedIdleTimeout,
        reason: '$method idle timeout',
      );
    }

    expect(
      createdClients,
      hasLength(2),
      reason: 'one read pool and one write pool, shared by both clients',
    );
    expect(createdClients.map((client) => client.closed), [
      false,
      false,
    ], reason: 'closing one client must not close the shared pools');
  });
}
