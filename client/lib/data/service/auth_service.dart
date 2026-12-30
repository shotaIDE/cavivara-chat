import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' as firebase_auth;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:house_worker/data/model/sign_in_result.dart';
import 'package:house_worker/data/model/user_profile.dart';
import 'package:house_worker/data/service/error_report_service.dart';
import 'package:house_worker/data/service/sign_in_google_exception.dart';
import 'package:logging/logging.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'auth_service.g.dart';

@riverpod
AuthService authService(Ref ref) {
  return AuthService(errorReportService: ref.watch(errorReportServiceProvider));
}

@riverpod
bool isSignedIn(Ref ref) {
  final user = firebase_auth.FirebaseAuth.instance.currentUser;
  if (user == null) {
    return false;
  }

  return true;
}

@riverpod
Stream<UserProfile?> currentUserProfile(Ref ref) {
  return firebase_auth.FirebaseAuth.instance.userChanges().map((user) {
    if (user == null) {
      return null;
    }

    return UserProfile.fromFirebaseAuthUser(user);
  });
}

/// 入り直しで作られてしまったユーザーの削除を試みる回数
const _deleteUserMaxAttempts = 2;

class AuthService {
  AuthService({required this._errorReportService});

  final ErrorReportService _errorReportService;
  final _logger = Logger('AuthService');

  Future<SignInResult> signInWithGoogle() async {
    final firebase_auth.AuthCredential authCredential;
    try {
      authCredential = await _loginGoogle();
    } on SignInGoogleException catch (e, stack) {
      switch (e) {
        case SignInGoogleExceptionCancelled():
          _logger.warning('Google sign-in cancelled.');

          throw const SignInWithGoogleException.cancelled();
        case SignInGoogleExceptionUncategorized():
          _logger.warning('Google sign-in failed.');

          unawaited(_errorReportService.recordError(e, stack));

          throw const SignInWithGoogleException.uncategorized();
      }
    }

    final firebase_auth.UserCredential userCredential;
    try {
      userCredential = await firebase_auth.FirebaseAuth.instance
          .signInWithCredential(authCredential);
    } on firebase_auth.FirebaseAuthException catch (e, stack) {
      unawaited(_errorReportService.recordError(e, stack));

      throw const SignInWithGoogleException.uncategorized();
    }

    final user = userCredential.user!;

    _logger.info('Signed in with Google.');

    return SignInResult(
      userId: user.uid,
      isNewUser: userCredential.additionalUserInfo?.isNewUser ?? false,
    );
  }

  Future<void> linkWithGoogle() async {
    final user = firebase_auth.FirebaseAuth.instance.currentUser!;

    final firebase_auth.AuthCredential authCredential;
    try {
      authCredential = await _loginGoogle();
    } on SignInGoogleException catch (e, stack) {
      switch (e) {
        case SignInGoogleExceptionCancelled():
          _logger.warning('Google sign-in cancelled.');

          throw const LinkWithGoogleException.cancelled();
        case SignInGoogleExceptionUncategorized():
          _logger.warning('Google sign-in failed.');

          unawaited(_errorReportService.recordError(e, stack));

          throw const LinkWithGoogleException.uncategorized();
      }
    }

    try {
      await user.linkWithCredential(authCredential);
    } on firebase_auth.FirebaseAuthException catch (e, stack) {
      if (e.code == 'credential-already-in-use') {
        _logger.warning('This Google account is already in use.');

        throw const LinkWithGoogleException.alreadyInUse();
      }

      unawaited(_errorReportService.recordError(e, stack));

      throw const LinkWithGoogleException.uncategorized();
    }

    _logger.info('Linked with Google account.');
  }

  Future<SignInResult> signInWithApple() async {
    final appleAuthProvider = _getAppleAuthProvider();

    final firebase_auth.UserCredential userCredential;
    try {
      userCredential = await firebase_auth.FirebaseAuth.instance
          .signInWithProvider(appleAuthProvider);
    } on firebase_auth.FirebaseAuthException catch (e, stack) {
      if (e.code == 'canceled') {
        throw const SignInWithAppleException.cancelled();
      }

      unawaited(_errorReportService.recordError(e, stack));

      throw const SignInWithAppleException.uncategorized();
    }

    final user = userCredential.user;
    if (user == null) {
      const exception = SignInWithAppleException.uncategorized();
      unawaited(_errorReportService.recordError(exception, StackTrace.current));

      throw exception;
    }

    return SignInResult(
      userId: user.uid,
      isNewUser: userCredential.additionalUserInfo?.isNewUser ?? false,
    );
  }

  Future<void> linkWithApple() async {
    final user = firebase_auth.FirebaseAuth.instance.currentUser!;

    final appleAuthProvider = _getAppleAuthProvider();

    try {
      await user.linkWithProvider(appleAuthProvider);
    } on firebase_auth.FirebaseAuthException catch (e, stack) {
      if (e.code == 'canceled') {
        throw const LinkWithAppleException.cancelled();
      }

      if (e.code == 'credential-already-in-use') {
        throw const LinkWithAppleException.alreadyInUse();
      }

      unawaited(_errorReportService.recordError(e, stack));

      throw const LinkWithAppleException.uncategorized();
    }
  }

  Future<String> signInAnonymously() async {
    final firebase_auth.UserCredential userCredential;

    try {
      userCredential = await firebase_auth.FirebaseAuth.instance
          .signInAnonymously();
    } on firebase_auth.FirebaseAuthException catch (e, stack) {
      unawaited(_errorReportService.recordError(e, stack));

      throw const SignInAnonymouslyException();
    }

    final user = userCredential.user;
    if (user == null) {
      const exception = SignInAnonymouslyException();
      unawaited(_errorReportService.recordError(exception, StackTrace.current));

      throw exception;
    }

    _logger.info('Signed in anonymously. user ID = ${user.uid}');

    return user.uid;
  }

  /// いま利用しているアカウントのユーザーID。
  ///
  /// サインインしていない場合と、ゲストユーザーの場合は null を返す。起動時に
  /// 「引き継ぎで入ったアカウントか」を確かめる用途のため、ゲストユーザーは
  /// 対象外としている。
  String? get currentLinkedUserId {
    final user = firebase_auth.FirebaseAuth.instance.currentUser;
    if (user == null || user.isAnonymous) {
      return null;
    }

    return user.uid;
  }

  Future<void> signOut() async {
    await firebase_auth.FirebaseAuth.instance.signOut();
  }

  /// 現在のユーザーを削除する。
  ///
  /// 引き継ぎに使われていないアカウントで入り直そうとしたときに、その拍子に作られた
  /// ユーザーを後始末するために使う。作成直後の呼び出しであるため、再認証は不要で
  /// ある。
  ///
  /// 一時的な失敗で空のユーザーが残らないよう、一度だけ再試行する。それでも削除
  /// できなかった場合は、そのユーザーのまま利用を続けさせないようサインアウトする。
  /// 残ったユーザーは何も持たない空のアカウントであり、既存のユーザーには影響しない。
  ///
  /// 削除できたか否かを返す。削除できなかった場合、呼び出し元は、そのユーザーIDで
  /// 再び入り直そうとしても引き継げたものとして扱わないよう記録する必要がある。
  Future<bool> deleteCurrentUser() async {
    final user = firebase_auth.FirebaseAuth.instance.currentUser;
    if (user == null) {
      return true;
    }

    for (var attempt = 1; attempt <= _deleteUserMaxAttempts; attempt++) {
      try {
        await user.delete();

        _logger.info('Deleted the newly created user.');

        return true;
      } on firebase_auth.FirebaseAuthException catch (e, stack) {
        _logger.warning(
          'Failed to delete the newly created user. '
          'attempt = $attempt/$_deleteUserMaxAttempts',
          e,
        );

        if (attempt == _deleteUserMaxAttempts) {
          unawaited(_errorReportService.recordError(e, stack));
        }
      }
    }

    await firebase_auth.FirebaseAuth.instance.signOut();

    return false;
  }

  Future<firebase_auth.AuthCredential> _loginGoogle() async {
    final GoogleSignInAccount account;
    try {
      account = await GoogleSignIn.instance.authenticate(
        scopeHint: ['https://www.googleapis.com/auth/userinfo.profile'],
      );
    } on GoogleSignInException catch (e, stack) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        throw const SignInGoogleException.cancelled();
      }

      unawaited(_errorReportService.recordError(e, stack));

      throw const SignInGoogleException.uncategorized();
    }

    final authentication = account.authentication;
    final idToken = authentication.idToken;
    if (idToken == null) {
      throw const SignInGoogleException.uncategorized();
    }

    _logger.info(
      'Signed in Google account: '
      'user ID = ${account.id}, '
      'display name = ${account.displayName}, '
      'photo URL = ${account.photoUrl}',
    );

    return firebase_auth.GoogleAuthProvider.credential(idToken: idToken);
  }

  firebase_auth.AppleAuthProvider _getAppleAuthProvider() {
    return firebase_auth.AppleAuthProvider()..addScope('name');
  }
}
