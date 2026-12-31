import 'package:house_worker/data/model/earned_badge.dart';
import 'package:house_worker/data/model/local_user_data.dart';
import 'package:house_worker/data/model/support_history.dart';
import 'package:house_worker/data/service/user_database_service.dart';

/// テスト用の [UserDatabaseService]。
///
/// Firestore の代わりに、記憶上でユーザーの情報を保持する。Firestore 側の書き方で
/// 保証している次の性質は、本物と同じように振る舞わせる。
///
/// - 同じバッジは1件しか積まれない (文書ID をバッジの名前にしているため)
/// - 同じ日付は1件しか積まれない (`FieldValue.arrayUnion` を使っているため)
/// - 一覧は新しいものから並ぶ (日時の降順で問い合わせているため)
class UserDatabaseServiceFake implements UserDatabaseService {
  UserDatabaseServiceFake({
    this.totalVivaPoint = 0,
    List<DateTime> loginBonusGrantedDates = const [],
    List<EarnedBadge> earnedBadges = const [],
    List<SupportHistory> supportHistories = const [],
    this.hasMigratedLocalData = false,
  }) : _loginBonusGrantedDates = loginBonusGrantedDates
           .map(_toDateOnly)
           .toList(),
       _earnedBadges = [...earnedBadges],
       _supportHistories = [...supportHistories];

  /// アプリで獲得した累計VP。
  int totalVivaPoint;

  /// 端末内から引き継いだVP。引き継ぎ元ごとに分けて持つ。
  final Map<String, int> migratedVivaPoints = <String, int>{};

  final List<DateTime> _loginBonusGrantedDates;

  /// 獲得済みバッジ。追加した順に並ぶ。
  final List<EarnedBadge> _earnedBadges;

  /// 応援履歴。追加した順に並ぶ。
  final List<SupportHistory> _supportHistories;

  /// 端末内のデータを引き継いだか否か。
  bool hasMigratedLocalData;

  /// 引き継ぎで渡された端末内のデータ。
  ///
  /// 引き継ぎが行われなかった場合は null のままとなる。
  LocalUserData? migratedLocalData;

  /// 引き継ぎで渡された引き継ぎ元の識別子。
  String? migratedImportId;

  /// 引き継ぎの書き込みを受け入れるか否か。
  ///
  /// 書き込みが拒まれた場合の振る舞いを確かめるために差し替える。
  bool acceptsMigration = true;

  /// 引き継ぎを試した回数。
  int setUpCount = 0;

  @override
  Future<bool> setUpCurrentUser({
    required LocalUserData localData,
    required bool hasMigratedLocalData,
    required String importId,
  }) async {
    setUpCount++;

    if (hasMigratedLocalData) {
      return true;
    }

    if (!acceptsMigration) {
      return false;
    }

    this.hasMigratedLocalData = true;
    migratedLocalData = localData;
    migratedImportId = importId;

    // 引き継いだ分は引き継ぎ元ごとに絶対値で持たせる。繰り返し適用しても
    // 結果が変わらない。
    if (localData.totalVivaPoint != 0) {
      migratedVivaPoints[importId] = localData.totalVivaPoint;
    }
    localData.loginBonusGrantedDates.forEach(addLoginBonusGrantedDate);
    localData.earnedBadges.forEach(addEarnedBadge);
    for (final history in localData.supportHistories) {
      if (!_supportHistories.contains(history)) {
        _supportHistories.add(history);
      }
    }

    return true;
  }

  @override
  Future<int> getTotalVivaPoint() async => _totalVivaPointIncludingMigrated;

  @override
  Future<int?> addTotalVivaPoint(int delta) async {
    totalVivaPoint += delta;

    return _totalVivaPointIncludingMigrated;
  }

  @override
  void setTotalVivaPoint(int point) {
    totalVivaPoint = point;
    migratedVivaPoints.clear();
  }

  int get _totalVivaPointIncludingMigrated =>
      totalVivaPoint +
      migratedVivaPoints.values.fold<int>(0, (total, point) => total + point);

  @override
  Future<List<DateTime>> getLoginBonusGrantedDates() async =>
      List.unmodifiable(_loginBonusGrantedDates);

  @override
  void addLoginBonusGrantedDate(DateTime date) {
    final dateOnly = _toDateOnly(date);
    if (_loginBonusGrantedDates.contains(dateOnly)) {
      return;
    }

    _loginBonusGrantedDates.add(dateOnly);
  }

  @override
  void clearLoginBonusGrantedDates() {
    _loginBonusGrantedDates.clear();
  }

  @override
  Future<List<EarnedBadge>> getEarnedBadges() async =>
      _sortedByNewest(_earnedBadges, (badge) => badge.earnedAt);

  @override
  void addEarnedBadge(EarnedBadge badge) {
    _earnedBadges
      ..removeWhere((earned) => earned.badge == badge.badge)
      ..add(badge);
  }

  @override
  Future<void> clearEarnedBadges() async {
    _earnedBadges.clear();
  }

  @override
  Future<List<SupportHistory>> getSupportHistories() async =>
      _sortedByNewest(_supportHistories, (history) => history.timestamp);

  @override
  void addSupportHistory(SupportHistory history) {
    _supportHistories.add(history);
  }

  @override
  Future<void> clearSupportHistories() async {
    _supportHistories.clear();
  }

  /// 日時の降順に並べ替える。
  ///
  /// 日時が同じものは、後から追加したものを先に置く。追加したものが一覧の先頭に
  /// 現れる、という Firestore 側と同じ見え方にするためである。
  static List<T> _sortedByNewest<T>(
    List<T> items,
    DateTime Function(T) getDateTime,
  ) {
    final indexed = items.indexed.toList()
      ..sort((a, b) {
        final comparison = getDateTime(
          b.$2,
        ).compareTo(getDateTime(a.$2));
        if (comparison != 0) {
          return comparison;
        }

        return b.$1.compareTo(a.$1);
      });

    return indexed.map((entry) => entry.$2).toList(growable: false);
  }

  static DateTime _toDateOnly(DateTime date) =>
      DateTime(date.year, date.month, date.day);
}
