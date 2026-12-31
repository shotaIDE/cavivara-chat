import 'dart:convert';

import 'package:house_worker/data/model/earned_badge.dart';
import 'package:house_worker/data/model/local_user_data.dart';
import 'package:house_worker/data/model/preference_key.dart';
import 'package:house_worker/data/model/support_history.dart';
import 'package:house_worker/data/service/auth_service.dart';
import 'package:house_worker/data/service/preference_service.dart';
import 'package:house_worker/data/service/user_database_service.dart';
import 'package:logging/logging.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'user_data_repository.g.dart';

final _logger = Logger('UserDataRepository');

@riverpod
UserDataRepository userDataRepository(Ref ref) {
  return UserDataRepository(
    preferenceService: ref.watch(preferenceServiceProvider),
    userDatabaseService: ref.watch(userDatabaseServiceProvider),
  );
}

/// サインイン中のユーザーの文書を用意する。
///
/// 失敗しても例外は投げない。文書を用意できなくても、VPの加算などの書き込みは
/// 文書を作りながら行われるため、アプリは使い続けられる。起動やサインインそのものを
/// 止めないことを優先する。
///
/// 端末内のデータの引き継ぎは、文書に済んだ印が付くまで繰り返し試される。この回で
/// 失敗しても、次回の起動で改めて引き継がれる。
///
/// サインインした直後に呼ぶことを想定している。サインインしているか否かが
/// 定かでない場合は [setUpUserDataIfSignedIn] を使う。
Future<void> setUpUserData(Ref ref) async {
  // await をまたいで ref を使うと、その間に参照先が破棄されている場合がある。
  // そのため、ref への参照は await より前に済ませる。
  final repository = ref.read(userDataRepositoryProvider);

  try {
    await repository.setUpCurrentUser();
  } on Exception catch (e) {
    _logger.warning('ユーザーの情報を Firestore に用意できませんでした', e);
  }
}

/// サインイン中であれば、ユーザーの文書を用意する。
///
/// 起動時のように、サインインしているか否かが定かでない場面で使う。
Future<void> setUpUserDataIfSignedIn(Ref ref) async {
  final isSignedIn = ref.read(isSignedInProvider);
  if (!isSignedIn) {
    return;
  }

  await setUpUserData(ref);
}

/// ユーザーの情報を蓄積するリポジトリ。
///
/// 蓄積先は Firestore であり、端末内には持たない。アカウントを引き継いだ際に、
/// 別の端末でも同じ情報を引き継げるようにするためである。
class UserDataRepository {
  const UserDataRepository({
    required this._preferenceService,
    required this._userDatabaseService,
  });

  final PreferenceService _preferenceService;
  final UserDatabaseService _userDatabaseService;

  /// サインイン中のユーザーの文書を用意する。
  ///
  /// Firestore に移す前の版で端末内に蓄積されたデータが残っている場合は、
  /// 併せて書き移す。
  Future<void> setUpCurrentUser() async {
    final localData = await _readLocalUserData();

    await _userDatabaseService.setUpCurrentUser(localData: localData);
  }

  /// 端末内に残っているデータを読み出す。
  ///
  /// Firestore に移す前の版が書き込んだ形式で読む。読めないものは、引き継げる
  /// ものだけでも引き継げるよう、その項目だけ諦める。
  Future<LocalUserData> _readLocalUserData() async {
    return LocalUserData(
      totalVivaPoint: await _readTotalVivaPoint(),
      loginBonusGrantedDates: await _readLoginBonusGrantedDates(),
      earnedBadges: await _readEarnedBadges(),
      supportHistories: await _readSupportHistories(),
    );
  }

  Future<int> _readTotalVivaPoint() async {
    try {
      return await _preferenceService.getInt(PreferenceKey.totalVivaPoint) ?? 0;
    } on Exception catch (e) {
      _logger.warning('端末内の累計VPを読み出せませんでした', e);

      return 0;
    }
  }

  Future<List<DateTime>> _readLoginBonusGrantedDates() async {
    try {
      final values = await _preferenceService.getStringList(
        PreferenceKey.loginBonusGrantedDates,
      );
      if (values == null) {
        return const [];
      }

      return values
          .map(DateTime.tryParse)
          .whereType<DateTime>()
          .toList(growable: false);
    } on Exception catch (e) {
      _logger.warning('端末内のログインボーナスの付与日を読み出せませんでした', e);

      return const [];
    }
  }

  Future<List<EarnedBadge>> _readEarnedBadges() {
    return _readJsonList(
      PreferenceKey.earnedBadgeList,
      EarnedBadge.fromJson,
      description: '獲得済みバッジ',
    );
  }

  Future<List<SupportHistory>> _readSupportHistories() {
    return _readJsonList(
      PreferenceKey.supportHistoryList,
      SupportHistory.fromJson,
      description: '応援履歴',
    );
  }

  Future<List<T>> _readJsonList<T>(
    PreferenceKey key,
    T Function(Map<String, dynamic>) fromJson, {
    required String description,
  }) async {
    try {
      final jsonString = await _preferenceService.getString(key);
      if (jsonString == null || jsonString.isEmpty) {
        return const [];
      }

      final jsonList = jsonDecode(jsonString) as List<dynamic>;

      return jsonList
          .map((json) => fromJson(json as Map<String, dynamic>))
          .toList(growable: false);
    } on Exception catch (e) {
      _logger.warning('端末内の$descriptionを読み出せませんでした', e);

      return const [];
    }
  }
}
