// STUB: remove with the stub bodies.
// ignore_for_file: avoid_unused_constructor_parameters

import 'package:flutter/foundation.dart';

import '../services/coves_api_service.dart';
import 'auth_provider.dart';

// STUB
class FirstSignInFlowRequest {
  const FirstSignInFlowRequest({
    required this.did,
    required this.includeEmailStep,
  });

  final String did;
  final bool includeEmailStep;
}

// STUB
class FirstSignInProvider with ChangeNotifier {
  FirstSignInProvider({
    required CovesApiService apiService,
    required AuthProvider authProvider,
    required Object? Function() sessionKeyOf,
  });

  FirstSignInFlowRequest? get pendingFlow => null;
  bool get settled => false;
  void markShown() {}
  Future<void> finishFlow(FirstSignInFlowRequest flow) async {}
  bool get showVerifyEmailBanner => false;
  void dismissVerifyEmailBanner() {}
  void markEmailVerified() {}
}
