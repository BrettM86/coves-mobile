import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/bluesky_profile_import.dart';
import '../services/api_exceptions.dart';
import '../services/coves_api_service.dart';
import '../services/own_profile_refresher.dart';
import '../services/profile_cache.dart';
import 'auth_provider.dart';

/// Text/image values imported from Bluesky during the current session, shown
/// on the first-sign-in card immediately after the import dialog closes.
class ImportedBlueskyProfilePreview {
  const ImportedBlueskyProfilePreview({
    this.displayName,
    this.bio,
    this.avatarUrl,
    this.bannerUrl,
  });

  final String? displayName;
  final String? bio;
  final String? avatarUrl;
  final String? bannerUrl;
}

/// Checks once per signed-in session whether to offer a Bluesky profile
/// import, and holds the offer until it is shown.
///
/// [settled] turns true once the check answers "nothing to offer", fails, or
/// the shown dialog closes; the first-sign-in welcome flow waits for it.
class BlueskyProfileImportOfferProvider with ChangeNotifier {
  BlueskyProfileImportOfferProvider({
    required this._apiService,
    required this._authProvider,
    required this._sessionKeyOf,
    required this._profileCache,
  }) {
    _sessionKey = _sessionKeyOf();
    _authProvider.addListener(_onAuthChanged);
    if (_sessionKey != null) {
      unawaited(_fetchOffer());
    }
  }

  final CovesApiService _apiService;
  final AuthProvider _authProvider;
  final Object? Function() _sessionKeyOf;
  final ProfileCache _profileCache;
  Object? _sessionKey;
  int _fetchGeneration = 0;
  bool _isDisposed = false;
  List<BlueskyImportChoice>? _pendingChoices;
  bool _settled = false;
  ImportedBlueskyProfilePreview? _importedPreview;

  /// The automatic offer waiting to be shown, or null.
  List<BlueskyImportChoice>? get pendingChoices => _pendingChoices;

  /// True once the offer check has settled (no offer, error, or dialog closed).
  bool get settled => _settled;

  /// Profile fields imported during the current session's offer, if any.
  ImportedBlueskyProfilePreview? get importedPreview => _importedPreview;

  /// Clears the offer and tells the server it was declined. Errors are
  /// ignored.
  Future<void> decline() async {
    _setPendingChoices(null);
    try {
      await _apiService.dismissBlueskyProfileImport();
    } on ApiException {
      // Declining stays local; the offer may come back next session.
    }
  }

  /// Imports [fields], clears the offer, then refreshes the own profile.
  /// Import errors propagate; refresh errors are ignored.
  Future<List<BlueskyProfileField>> importFields(
    List<BlueskyProfileField> fields,
  ) async {
    final sessionKey = _sessionKey;
    final imported = await _apiService.importBlueskyProfile(fields);
    if (sessionKey != _sessionKey) {
      return imported;
    }
    _setPendingChoices(null);
    final did = _authProvider.did;
    if (did != null) {
      try {
        await refreshOwnProfile(
          apiService: _apiService,
          cache: _profileCache,
          did: did,
        );
      } on ApiException {
        // The import landed; profile screens catch up on their next load.
      }
    }
    return imported;
  }

  /// Drops the current offer and fetches it again, so an offer made before
  /// the profile changed is never shown.
  void recheck() {
    if (_sessionKey == null) {
      return;
    }
    _setPendingChoices(null);
    unawaited(_fetchOffer());
  }

  /// Clears the offer without dismissing it, so it is shown only once.
  /// Returns the session the offer was shown for; pass it to [markSettled].
  Object? markShown() {
    _setPendingChoices(null);
    return _sessionKey;
  }

  /// Marks the import offer as settled (dialog closed), optionally recording
  /// [imported] preview fields so the welcome card can display them.
  ///
  /// [shownFor] is the value [markShown] returned. A dialog that closes after
  /// the session changed belongs to the old session, so it settles nothing.
  void markSettled({
    required Object? shownFor,
    ImportedBlueskyProfilePreview? imported,
  }) {
    if (_isDisposed || shownFor != _sessionKey) {
      return;
    }
    if (imported != null) {
      _importedPreview = imported;
    }
    if (_settled && _pendingChoices == null) {
      if (imported != null) {
        notifyListeners();
      }
      return;
    }
    _pendingChoices = null;
    _settled = true;
    notifyListeners();
  }

  void _onAuthChanged() {
    final sessionKey = _sessionKeyOf();
    if (sessionKey == _sessionKey) {
      return;
    }
    _sessionKey = sessionKey;
    _fetchGeneration++;
    _pendingChoices = null;
    _settled = false;
    _importedPreview = null;
    if (!_isDisposed) {
      notifyListeners();
    }
    if (sessionKey != null) {
      unawaited(_fetchOffer());
    }
  }

  Future<void> _fetchOffer() async {
    final generation = ++_fetchGeneration;
    try {
      final profileImport = await _apiService.getBlueskyProfileImport();
      if (_isDisposed || generation != _fetchGeneration) {
        return;
      }
      final choices = automaticImportChoices(profileImport);
      _pendingChoices = choices;
      if (choices == null) {
        _settled = true;
      }
      notifyListeners();
    } on ApiException {
      // The automatic check is silent on errors; settle so first-sign-in runs.
      if (_isDisposed || generation != _fetchGeneration) {
        return;
      }
      _pendingChoices = null;
      _settled = true;
      notifyListeners();
    }
  }

  void _setPendingChoices(List<BlueskyImportChoice>? choices) {
    if (_isDisposed || identical(_pendingChoices, choices)) {
      return;
    }
    _pendingChoices = choices;
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _fetchGeneration++;
    _authProvider.removeListener(_onAuthChanged);
    super.dispose();
  }
}
