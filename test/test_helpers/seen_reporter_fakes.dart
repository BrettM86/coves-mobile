// A real SeenReporter wired to fakes: a switchable signed-in viewer, a
// resolver that maps each record key to a dev generator at-uri, and a send
// that records what would go over the wire.

import 'dart:async';

import 'package:coves_flutter/services/seen_reporter.dart';

/// The event string a seen interaction carries.
const String interactionSeenEvent = 'social.coves.feed.defs#interactionSeen';

/// The event string a clickthrough interaction carries.
const String clickthroughEvent = 'social.coves.feed.defs#clickthroughItem';

class RecordingSeenReporter {
  RecordingSeenReporter({Future<String?> Function(String recordKey)? resolve}) {
    reporter = SeenReporter(
      send: (feedUri, interactions) async {
        for (final interaction in interactions) {
          sent.add('$feedUri ${interaction.event} ${interaction.item}');
        }
      },
      resolveFeed:
          resolve ??
          (recordKey) async =>
              'at://did:web:dev.example/social.coves.feed.generator/'
              '$recordKey',
      viewer: () => viewerDid,
    );
  }

  late final SeenReporter reporter;

  /// The signed-in viewer the reporter sees; null is signed out. Call
  /// `reporter.viewerChanged()` after changing it.
  String? viewerDid = 'did:plc:viewer';

  /// One line per sent interaction: `<feed uri> <event> <post uri>`.
  final List<String> sent = [];

  /// Flushes the reporter and returns everything sent so far.
  Future<List<String>> flushed() async {
    await reporter.flush();
    return List.of(sent);
  }
}
