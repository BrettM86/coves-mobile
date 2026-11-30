import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';

import '../config/environment_config.dart';
import 'retry_interceptor.dart';

/// How long an idle keep-alive connection used for writes (every method but
/// GET, HEAD and OPTIONS) to the Coves backend stays open.
///
/// dio's default adapter closes idle sockets after 3 seconds, so nearly
/// every request after a pause (a vote, opening a post, the next feed page)
/// paid for a fresh DNS + TCP + TLS handshake - two extra round trips.
/// 15 seconds is dart:io's own default: long enough to keep the connection
/// warm while the user reads, short enough that a socket dropped by a
/// network switch or carrier NAT is rarely reused. That matters because the
/// retry policy deliberately never retries a write (votes, comments) that
/// fails on a dead reused socket: the server may already have processed it.
const Duration covesIdleConnectionTimeout = Duration(seconds: 15);

/// How long an idle keep-alive connection used for reads (GET, HEAD,
/// OPTIONS) to the Coves backend stays open.
///
/// Reads have their own pool so they can stay warm longer than writes: a
/// dead reused socket on this pool only ever fails a read. The retry policy
/// ([RetryInterceptor]) retries idempotent requests on connection errors and
/// on a dead reused socket (an unknown error wrapping an [HttpException] or
/// [SocketException]), on a fresh connection.
const Duration covesReadIdleConnectionTimeout = Duration(seconds: 60);

/// The connection pools every client that talks to the Coves backend (API,
/// votes, comments, auth) shares, so a connection opened by one is reused by
/// the others instead of each service holding its own cold pool.
///
/// Reads ([idempotentHttpMethods], any case) use a pool kept idle for
/// [covesReadIdleConnectionTimeout]; every other method uses a write pool
/// kept idle for [covesIdleConnectionTimeout].
///
/// Production uses a single instance through [createCovesDio]; tests build
/// one with a recording [HttpClient] factory.
@visibleForTesting
class CovesHttpPools {
  CovesHttpPools({HttpClient Function() createHttpClient = HttpClient.new})
    : adapter = _UnclosableRoutingAdapter(
        readPool: IOHttpClientAdapter(
          createHttpClient: () =>
              createHttpClient()..idleTimeout = covesReadIdleConnectionTimeout,
        ),
        writePool: IOHttpClientAdapter(
          createHttpClient: () =>
              createHttpClient()..idleTimeout = covesIdleConnectionTimeout,
        ),
      );

  /// The shared adapter every [Dio] from [createDio] uses.
  final HttpClientAdapter adapter;

  /// Builds a [Dio] for the Coves backend on these pools.
  ///
  /// Closing the returned [Dio] does not close the pools - other services
  /// are still using them.
  Dio createDio({Map<String, dynamic>? headers}) {
    return Dio(
      BaseOptions(
        baseUrl: EnvironmentConfig.current.apiUrl,
        // Shorter timeout with retries for mobile network resilience
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 30),
        headers: headers,
      ),
    )..httpClientAdapter = adapter;
  }
}

final CovesHttpPools _sharedCovesPools = CovesHttpPools();

/// Builds a [Dio] for the Coves backend on the shared connection pools.
///
/// Closing the returned [Dio] does not close the shared pools - other
/// services are still using them.
Dio createCovesDio({Map<String, dynamic>? headers}) =>
    _sharedCovesPools.createDio(headers: headers);

/// Sends reads to [readPool] and everything else to [writePool], and ignores
/// [close], so disposing one service's [Dio] can't tear down the pools the
/// others share.
class _UnclosableRoutingAdapter implements HttpClientAdapter {
  _UnclosableRoutingAdapter({required this.readPool, required this.writePool});

  final HttpClientAdapter readPool;
  final HttpClientAdapter writePool;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    final pool = isIdempotentHttpMethod(options.method) ? readPool : writePool;
    return pool.fetch(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}
