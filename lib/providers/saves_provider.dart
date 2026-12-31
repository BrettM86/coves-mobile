import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/comment.dart';
import '../models/post.dart';
import '../models/save_session.dart';
import '../models/saved.dart';
import '../services/comment_change_broadcast.dart';
import '../services/coves_api_service.dart';
import '../services/post_change_broadcast.dart';
import 'auth_provider.dart';

class SaveState {
  const SaveState({
    this.saved,
    this.saveVersion,
    this.busy = false,
    this.checking = false,
  });

  final bool? saved;
  final String? saveVersion;
  final bool busy;
  final bool checking;
}

/// Session changes and lost permissions invalidate every outstanding operation.
class SavesProvider extends ChangeNotifier {
  SavesProvider({
    required CovesApiService apiService,
    required AuthProvider authProvider,
    this.postChangeBroadcast,
    this.commentChangeBroadcast,
  }) : _api = apiService,
       _auth = authProvider {
    _context = _api.savesContext;
    _auth.addListener(_authChanged);
    postChangeBroadcast?.addPostChangeListener(_postChanged);
    commentChangeBroadcast?.addCommentChangeListener(_commentChanged);
  }

  final PostChangeBroadcast? postChangeBroadcast;
  final CommentChangeBroadcast? commentChangeBroadcast;
  final CovesApiService _api;
  final AuthProvider _auth;
  late ({Object? session, String origin}) _context;
  int _generation = 0;
  int _request = 0;
  int? _readySince;
  bool _needsSignIn = false;
  final _states = <String, SaveState>{};
  final _sequences = <String, int>{};
  final _rows = <String, SavedItem>{};
  final _confirmed =
      <
        String,
        ({DateTime until, String? removedVersion, SavedItem? preview})
      >{};
  bool _firstPage = false;
  String _filter = 'all';
  String? _cursor;
  String? _syncState;
  String? _message;
  bool _loading = false;
  bool _retryable = false;
  bool _libraryEmpty = false;
  bool _partialImport = false;
  bool _noticeDismissed = false;
  bool _notificationScheduled = false;

  int get generation => _generation;
  bool get canLoad => !_blocked;
  bool get firstPage => _firstPage;
  Iterable<SavedItem> get indexedItems =>
      _context == _api.savesContext ? _rows.values : const <SavedItem>[];

  // The preview can outlive the screen where Save was tapped. Invalidate
  // changed content even when the library isn't mounted yet.
  void _postChanged(PostChange change) {
    final uri = switch (change) {
      PostRemoved(:final uri) || PostWithheld(:final uri) => uri,
      PostReplaced(:final post) => post.uri,
    };
    _invalidatePreviews((row) => (row.post ?? row.root)?.uri == uri);
  }

  void _commentChanged(CommentView comment) =>
      _invalidatePreviews((row) => row.comment?.uri == comment.uri);

  void _invalidatePreviews(bool Function(SavedItem) matches) {
    var changed = false;
    for (final entry in _confirmed.entries) {
      final row = entry.value.preview;
      if (row != null && matches(row)) {
        _confirmed[entry.key] = (
          until: entry.value.until,
          removedVersion: entry.value.removedVersion,
          preview: SavedItem(
            subject: row.subject,
            saveVersion: row.saveVersion,
          ),
        );
        changed = true;
      }
    }
    if (changed) {
      notifyListeners();
    }
  }

  String get filter => _filter;
  String? get syncState => _syncState;
  String? get message => _message;
  bool get loading => _loading;
  bool get hasMore => _cursor != null && _context == _api.savesContext;
  bool get retryable => _retryable;
  bool get libraryEmpty => _libraryEmpty && !_partialImport;
  bool get showImportNotice =>
      _syncState == 'ready' && _partialImport && !_noticeDismissed;

  void dismissImportNotice() {
    _noticeDismissed = true;
    notifyListeners();
  }

  bool get needsSignIn => _needsSignIn;
  bool get needsRecheck {
    if (!_firstPage || _loading || _checking || _message != null) {
      return false;
    }
    return switch (_syncState) {
      'delayed' || 'syncing' => true,
      'ready' =>
        _pending.isNotEmpty ||
            _rows.values.any(
              (row) =>
                  _confirmed[row.subject]?.removedVersion == row.saveVersion,
            ),
      _ => false,
    };
  }

  Iterable<SavedItem> get _pending sync* {
    final now = DateTime.now();
    for (final confirmation in _confirmed.values) {
      final row = confirmation.preview;
      if (row != null &&
          (_syncState != 'ready' || now.isBefore(confirmation.until)) &&
          _states[row.subject]?.saved == true &&
          (_filter == 'all' ||
              _filter == (row.comment == null ? 'posts' : 'comments'))) {
        yield row;
      }
    }
  }

  List<SavedItem> get items {
    if (_context != _api.savesContext || _syncState == 'failed') {
      return const [];
    }
    // A profile comment without its root needs the AppView's visibility
    // checks before we can display it in Saved.
    final previews = {
      for (final row in _pending)
        if (row.post != null || row.root != null) row.subject: row,
    };
    return [
      ...previews.values.toList().reversed,
      for (final row in _rows.values)
        if (_states[row.subject]?.saved != false &&
            !previews.containsKey(row.subject))
          row,
    ];
  }

  void _authChanged() {
    final next = _api.savesContext;
    if (_context != next) {
      _context = next;
      _filter = 'all';
      _reset();
      notifyListeners();
    }
  }

  bool _current(int generation) {
    if (generation != _generation) {
      return false;
    }
    _authChanged();
    return generation == _generation;
  }

  void _reset() {
    _generation++;
    _firstPage = false;
    _states.clear();
    _sequences.clear();
    _readySince = null;
    _confirmed.clear();
    _rows.clear();
    _cursor = null;
    _syncState = null;
    _message = null;
    _needsSignIn = false;
    _partialImport = false;
    _noticeDismissed = false;
    _loading = false;
    _retryable = false;
    _libraryEmpty = false;
  }

  @override
  void dispose() {
    _auth.removeListener(_authChanged);
    postChangeBroadcast?.removePostChangeListener(_postChanged);
    commentChangeBroadcast?.removeCommentChangeListener(_commentChanged);
    _reset();
    super.dispose();
  }

  SaveState stateFor(
    String subject, {
    bool? saved,
    String? saveVersion,
    Object? saveSession,
  }) {
    if (_context != _api.savesContext) {
      return const SaveState();
    }
    if (!_needsSignIn &&
        saved != null &&
        saveSession is SaveStamp &&
        saveSession.session != null &&
        saveSession.session == _context.session &&
        saveSession.origin == _context.origin &&
        _states[subject]?.checking != true) {
      // An agreeing ribbon doesn't mean the library has caught up yet.
      final current = _states[subject];
      if (_confirmed.containsKey(subject) &&
          current != null &&
          current.saved == saved &&
          current.saveVersion == saveVersion) {
        return current;
      }
      // The tap must use the same version that won during rendering.
      _reconcile(
        subject,
        SaveState(saved: saved, saveVersion: saved ? saveVersion : null),
        saveSession.sequence,
      );
      // A feed card may be building while a different tab still displays
      // this subject. Notify once after build, not once per card.
      final next = _states[subject];
      if (current != null &&
          !_notificationScheduled &&
          (current.saved != next?.saved ||
              current.saveVersion != next?.saveVersion)) {
        _notificationScheduled = true;
        final generation = _generation;
        scheduleMicrotask(() {
          _notificationScheduled = false;
          if (_current(generation)) {
            notifyListeners();
          }
        });
      }
    }
    return _states[subject] ?? const SaveState();
  }

  bool get _blocked => _context.session == null || _needsSignIn;

  /// True only when this write was acknowledged in the initiating session.
  Future<bool> toggle(
    String subject, {
    bool? saved,
    String? saveVersion,
    PostView? post,
    CommentView? comment,
  }) async {
    if (!_current(_generation)) {
      return false;
    }
    final previous =
        _states[subject] ?? SaveState(saved: saved, saveVersion: saveVersion);
    if (_blocked || previous.busy || previous.checking) {
      return false;
    }
    // A delayed tap must not reverse a newer action or delete a version
    // that the person who pressed Unsave never observed.
    if (saved != previous.saved ||
        (saved == true && saveVersion != previous.saveVersion)) {
      return false;
    }
    final removing = previous.saved == true;
    final version = previous.saveVersion;
    if (removing && (version == null || version.isEmpty)) {
      await _check(subject);
      return false;
    }
    final generation = _generation;
    _states[subject] = SaveState(saved: !removing, busy: true);
    _message = null;
    notifyListeners();
    try {
      String? created;
      if (removing) {
        await _api.deleteBookmark(subject, version!);
      } else {
        created = await _api.createBookmark(subject);
      }
      if (!_current(generation)) {
        return false;
      }
      _states[subject] = SaveState(saved: !removing, saveVersion: created);
      _sequences[subject] = nextSaveSequence();
      final now = DateTime.now();
      if (_syncState == 'ready') {
        _confirmed.removeWhere((_, entry) => !now.isBefore(entry.until));
      }
      final prior = _confirmed.remove(subject);
      _confirmed[subject] = (
        until: now.add(const Duration(minutes: 1)),
        removedVersion: removing ? version : prior?.removedVersion,
        preview: created == null
            ? null
            : SavedItem(
                subject: subject,
                saveVersion: created,
                post: comment == null ? post : null,
                comment: comment,
                root: comment == null ? null : post,
              ),
      );
      if (removing) {
        _rows.remove(subject);
        if (_filter == 'all' &&
            _readySince != null &&
            !hasMore &&
            _rows.isEmpty &&
            _pending.isEmpty) {
          _libraryEmpty = true;
        }
      } else {
        _libraryEmpty = false;
      }
    } on Exception catch (error) {
      if (!_current(generation)) {
        return false;
      }
      final code = error is SaveException ? error.code : 'OutcomeUnknown';
      if (_handleSignInRequired(code)) {
        return false;
      }
      if (code == 'OutcomeUnknown' ||
          code == 'StaleVersion' ||
          code == 'InvalidResponse') {
        await _check(
          subject,
          rejectedVersion: code == 'StaleVersion' ? version : null,
        );
        return false;
      }
      _states[subject] = previous;
      _message = code == 'UnsupportedProvider'
          ? _unsupported
          : 'Could not update this save. Try again.';
      notifyListeners();
      return false;
    }
    notifyListeners();
    return true;
  }

  Future<void> _check(String subject, {String? rejectedVersion}) async {
    _confirmed.remove(subject);
    _states[subject] = SaveState(checking: true, saveVersion: rejectedVersion);
    // Each new uncertainty needs a traversal started after the write.
    _cursor = null;
    await refresh();
  }

  bool get _checking => _states.values.any((state) => state.checking);

  Future<void> refresh() async {
    final generation = _generation;
    var request = _request;
    if (_checking && _filter == 'all' && hasMore) {
      await loadMore();
    } else {
      await load(filter: _checking ? 'all' : _filter);
    }
    // A subject may be beyond the first page. Bound automatic reads and
    // leave Load more available for larger libraries.
    for (var page = 1; page < 10 && _checking && hasMore; page++) {
      if (!_current(generation) ||
          _request != ++request ||
          _loading ||
          _message != null) {
        return;
      }
      await loadMore();
    }
  }

  Future<void> load({String filter = 'all', bool quiet = false}) =>
      _read(filter, null, quiet: quiet);

  Future<void> loadMore() async {
    _authChanged();
    if (!_loading && hasMore) {
      await _read(_filter, _cursor);
    }
  }

  static const _unsupported =
      'Your account provider doesn’t support private saves yet.';

  bool _handleSignInRequired(String? code) {
    if (code != 'ConsentRequired' && code != 'AuthenticationRequired') {
      return false;
    }
    _reset();
    _needsSignIn = true;
    _message = 'Sign in again to access private saves.';
    notifyListeners();
    return true;
  }

  Future<void> _read(
    String filter,
    String? cursor, {
    bool quiet = false,
  }) async {
    _authChanged();
    if (_blocked) {
      return;
    }
    final generation = _generation;
    final request = ++_request;
    bool current() => _current(generation) && request == _request;
    _firstPage = cursor == null;
    if (cursor == null && !quiet) {
      _filter = filter;
      _rows.clear();
      _cursor = null;
      _syncState = null;
      _libraryEmpty = false;
    }
    _loading = !quiet;
    _retryable = false;
    _message = null;
    if (_loading) {
      notifyListeners();
    }
    try {
      final sequence = nextSaveSequence();
      final page = await _api.getSaved(filter: filter, cursor: cursor);
      if (!current()) {
        return;
      }
      var status = page;
      if (filter != 'all' &&
          cursor == null &&
          page.items.isEmpty &&
          page.syncState == 'ready') {
        status = await _api.getSaved(limit: 1);
        if (!current()) {
          return;
        }
      }
      _syncState = status.syncState;
      _partialImport = status.reason == 'invalid-records';
      _retryable = status.retryable ?? _syncState == 'failed';
      if (cursor == null) {
        _rows.clear();
        _libraryEmpty = false;
        _readySince = sequence;
      }
      if (_syncState != 'ready') {
        _readySince = null;
      }
      if (_syncState == 'ready' || _syncState == 'delayed') {
        _cursor = page.cursor;
        for (final row in page.items) {
          _rows[row.subject] = row;
          _reconcile(
            row.subject,
            SaveState(saved: true, saveVersion: row.saveVersion),
            sequence,
          );
        }
        // Only a complete, ready traversal proves absence, as of page one.
        final readySince = _readySince;
        if (readySince != null &&
            !hasMore &&
            (filter == 'all' || status.items.isEmpty && cursor == null)) {
          for (final subject in _states.keys) {
            if (!_rows.containsKey(subject)) {
              _reconcile(subject, const SaveState(saved: false), readySince);
            }
          }
        }
        _libraryEmpty =
            _syncState == 'ready' &&
            cursor == null &&
            status.items.isEmpty &&
            !_confirmed.keys.any((key) => _states[key]?.saved == true);
      } else {
        _rows.clear();
        _cursor = null;
      }
    } on Exception catch (error) {
      if (!current()) {
        return;
      }
      final code = error is SaveException ? error.code : null;
      if (code == 'InvalidCursor' && cursor != null) {
        await load(filter: filter);
        return;
      }
      if (_handleSignInRequired(code)) {
        return;
      }
      if ((cursor != null || quiet) && code == 'TemporarilyUnavailable') {
        _loading = false;
        _retryable = true;
        if (!quiet) {
          _message = 'Could not load saves. Try again.';
        }
        notifyListeners();
        return;
      }
      _rows.clear();
      _cursor = null;
      _syncState = 'failed';
      _retryable = code != 'UnsupportedProvider';
      _message = _retryable ? 'Could not load saves. Try again.' : _unsupported;
    }
    _loading = false;
    notifyListeners();
  }

  // A delete covers only the observed version. A different version may
  // represent a later save from another device and must remain visible.
  void _reconcile(String subject, SaveState incoming, int sequence) {
    final current = _states[subject];
    if (current?.busy == true ||
        (current?.checking == true &&
            incoming.saveVersion != null &&
            incoming.saveVersion == current?.saveVersion) ||
        sequence <= (_sequences[subject] ?? 0)) {
      return;
    }
    final confirmation = _confirmed[subject];
    if (confirmation != null) {
      final version = incoming.saveVersion;
      final saved = _states[subject]?.saved == true;
      final disagrees = saved
          ? version == null || version == confirmation.removedVersion
          : version == confirmation.removedVersion;
      if (disagrees &&
          (_syncState != 'ready' ||
              DateTime.now().isBefore(confirmation.until))) {
        return;
      }
      _confirmed.remove(subject);
    }
    _states[subject] = incoming;
    _sequences[subject] = sequence;
  }
}
