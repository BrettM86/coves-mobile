import 'dart:async';

typedef SaveStamp = ({Object? session, String origin, int sequence});

// Order viewer reads, library reads and write confirmations on one timeline.
int _sequence = 0;
int nextSaveSequence() => ++_sequence;

// Scope the request stamp to synchronous decoding, including nested views.
// Never accept a session identifier from the wire or consult live auth here.
final _sessionKey = Object();

Object? get decodingSaveSession => Zone.current[_sessionKey];

T decodeForSession<T>(Object? session, T Function() decode) =>
    runZoned(decode, zoneValues: {_sessionKey: session});
