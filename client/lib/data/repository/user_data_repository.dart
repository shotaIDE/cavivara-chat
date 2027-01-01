import 'dart:async';
import 'dart:convert';
import 'dart:math';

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

/// 引き継ぎ元の識別子に使う文字。
const _importIdCharacters = 'abcdefghijklmnopqrstuvwxyz0123456789';

/// 引き継ぎ元の識別子の長さ。
const _importIdLength = 12;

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
  /// 併せて書き移す。引き継ぎ済みか否かはこの端末の記録で判断する。Firestore
  /// 側の印で判断すると、旧データを持たない端末が先に使われた場合に印だけが
  /// 付き、後から旧データを持つ端末を使っても引き継がれなくなる。
  Future<void> setUpCurrentUser() async {
    final hasMigrated = await _hasMigratedLocalData();

    // 引き継ぎ元の識別子を記録できない場合は、引き継ぎを見送る。その場限りの
    // 識別子で進めると、次回やり直した際に別の識別子で同じVPが積まれ、合計が
    // 増えてしまう。次回の起動で改めて試みる。
    final importId = hasMigrated ? null : await _readImportId();
    final migrates = !hasMigrated && importId != null;

    if (!hasMigrated && !migrates) {
      _logger.warning('引き継ぎ元の識別子を用意できなかったため、引き継ぎを見送りました');
    }

    // 引き継がない場合は、もう読み出す必要はない。
    final localData = migrates
        ? await _readLocalUserData()
        : const LocalUserData();

    final accepted = _userDatabaseService.setUpCurrentUser(
      localData: localData,
      migratesLocalData: migrates,
      importId: importId ?? '',
    );

    if (!migrates) {
      return;
    }

    // 引き継ぎがサーバーに受け入れられてから記録する。積んだ時点で記録すると、
    // 書き込みが拒まれた場合に、次回以降も引き継がれないまま終わってしまう。
    //
    // 受け入れられるのを待たずに返す。通信できない場合、書き込みは端末内に
    // 溜められ、回復した時点で反映される。それまで起動やサインインを待たせない。
    unawaited(
      accepted.then((accepted) async {
        if (!accepted) {
          return;
        }

        await _markLocalDataAsMigrated();
      }),
    );
  }

  /// 引き継ぎ元の識別子を読み出す。まだなければ作って記録する。
  ///
  /// 同じアカウントを複数の端末で使った場合に、それぞれの端末から引き継いだ
  /// 内容が混ざらないようにするために使う。一度決めたら変えない。やり直しの際に
  /// 同じ文書へ書き込むためである。
  ///
  /// 読み出せなかった場合と記録できなかった場合は null を返す。確かな識別子が
  /// ないまま引き継ぐと、次回やり直した際に別の識別子になり、同じVPが二重に
  /// 積まれて合計が増えてしまう。引き継ぎそのものを見送り、次回の起動で改めて
  /// 試みるほうが安全である。
  Future<String?> _readImportId() async {
    final String? storedImportId;
    try {
      storedImportId = await _preferenceService.getString(
        PreferenceKey.localUserDataImportId,
      );
    } on Object catch (e) {
      _logger.warning('引き継ぎ元の識別子を読み出せませんでした', e);

      // 読み出せないだけで、すでに記録されている可能性がある。作り直すと、
      // 前回の引き継ぎとは別の識別子になり、二重に積まれてしまう。
      return null;
    }

    if (storedImportId != null && storedImportId.isNotEmpty) {
      return storedImportId;
    }

    final importId = _generateImportId();

    try {
      await _preferenceService.setString(
        PreferenceKey.localUserDataImportId,
        value: importId,
      );
    } on Object catch (e) {
      _logger.warning('引き継ぎ元の識別子を記録できませんでした', e);

      return null;
    }

    return importId;
  }

  String _generateImportId() {
    final random = Random();

    return List.generate(
      _importIdLength,
      (_) => _importIdCharacters[random.nextInt(_importIdCharacters.length)],
    ).join();
  }

  /// この端末のデータを引き継ぎ済みか否かを読み出す。
  ///
  /// 読み出せなかった場合は未引き継ぎとして扱う。引き継ぎの書き込みは繰り返し
  /// 適用しても結果が変わらないため、やり直しても二重には積まれない。
  Future<bool> _hasMigratedLocalData() async {
    try {
      return await _preferenceService.getBool(
            PreferenceKey.localUserDataMigrated,
          ) ??
          false;
    } on Object catch (e) {
      _logger.warning('端末内のデータを引き継ぎ済みか否かを読み出せませんでした', e);

      return false;
    }
  }

  /// この端末のデータを引き継ぎ済みとして記録する。
  ///
  /// 記録できなくても、次回の起動で改めて引き継ぎが試みられるだけである。
  Future<void> _markLocalDataAsMigrated() async {
    try {
      await _preferenceService.setBool(
        PreferenceKey.localUserDataMigrated,
        value: true,
      );
    } on Object catch (e) {
      _logger.warning('端末内のデータの引き継ぎを記録できませんでした', e);
    }
  }

  /// 端末内に残っているデータを読み出す。
  ///
  /// Firestore に移す前の版が書き込んだ形式で読む。読めないものは、引き継げる
  /// ものだけでも引き継げるよう、その項目だけ諦める。
  ///
  /// 期待と違う型の値が保存されていると、`SharedPreferences` は [TypeError] の
  /// ように [Exception] ではない形で失敗する。そのため、捕捉は [Object] で行う。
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
    } on Object catch (e) {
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
    } on Object catch (e) {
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

  /// 端末内に JSON で保存されていた一覧を読み出す。
  ///
  /// 1件でも壊れていると一覧全体を諦めてしまわないよう、要素ごとに組み立てる。
  /// 組み立てに失敗した要素だけを読み飛ばす。
  ///
  /// 形が違う値は [TypeError] のように [Exception] ではない形で失敗することが
  /// あるため、捕捉は [Object] で行う。
  Future<List<T>> _readJsonList<T>(
    PreferenceKey key,
    T Function(Map<String, dynamic>) fromJson, {
    required String description,
  }) async {
    final List<dynamic> jsonList;
    try {
      final jsonString = await _preferenceService.getString(key);
      if (jsonString == null || jsonString.isEmpty) {
        return const [];
      }

      jsonList = jsonDecode(jsonString) as List<dynamic>;
    } on Object catch (e) {
      _logger.warning('端末内の$descriptionを読み出せませんでした', e);

      return const [];
    }

    final items = <T>[];
    for (final json in jsonList) {
      try {
        items.add(fromJson(json as Map<String, dynamic>));
      } on Object catch (e) {
        _logger.warning('端末内の$descriptionに読み取れない項目がありました', e);
      }
    }

    return List.unmodifiable(items);
  }
}
