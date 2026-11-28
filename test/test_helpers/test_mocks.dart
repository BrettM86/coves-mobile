// Shared mockito mocks for widget tests.
//
// Owns the @GenerateMocks annotation for interfaces shared across widget tests
// so widget tests import `test_mocks.mocks.dart` (re-exported here) instead of
// coupling to another test file's generated mocks.
//
// Regenerate with:
//   dart run build_runner build --delete-conflicting-outputs

import 'package:coves_flutter/providers/auth_provider.dart';
import 'package:coves_flutter/providers/vote_provider.dart';
import 'package:coves_flutter/services/comment_service.dart';
import 'package:coves_flutter/services/coves_api_service.dart';
import 'package:mockito/annotations.dart';

export 'test_mocks.mocks.dart';

@GenerateMocks([AuthProvider, CovesApiService, VoteProvider, CommentService])
// ignore: unreachable_from_main
void main() {}
