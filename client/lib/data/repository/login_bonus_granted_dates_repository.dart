import 'package:house_worker/data/service/user_database_service.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'login_bonus_granted_dates_repository.g.dart';

/// ログインボーナスを付与した日付の一覧を永続化するリポジトリ。
///
/// 1日1回のログインボーナス付与判定に使用する。各日付は時刻を切り捨てた
/// 日付単位で保持し、同一日付に対する重複付与を防ぐ。
@riverpod
class LoginBonusGrantedDatesRepository
    extends _$LoginBonusGrantedDatesRepository {
  @override
  Future<List<DateTime>> build() {
    final userDatabaseService = ref.read(userDatabaseServiceProvider);

    return userDatabaseService.getLoginBonusGrantedDates();
  }

  /// 付与した日付を追加する。
  ///
  /// [date] の時刻は切り捨てて日付単位で保存する。同一日付がすでに存在する
  /// 場合は何もしない。
  Future<void> add(DateTime date) async {
    final userDatabaseService = ref.read(userDatabaseServiceProvider);

    final normalizedDate = DateTime(date.year, date.month, date.day);
    final currentDates = await future;

    final alreadyGranted = currentDates.any(
      (d) =>
          d.year == normalizedDate.year &&
          d.month == normalizedDate.month &&
          d.day == normalizedDate.day,
    );
    if (alreadyGranted) {
      return;
    }

    userDatabaseService.addLoginBonusGrantedDate(normalizedDate);

    final newDates = [...currentDates, normalizedDate];

    if (!ref.mounted) {
      return;
    }

    state = AsyncValue.data(newDates);
  }

  /// 付与日の一覧をリセット (デバッグ用)
  Future<void> resetForDebug() async {
    final currentFuture = future;

    ref.read(userDatabaseServiceProvider).clearLoginBonusGrantedDates();

    // 読み出しの途中であれば、その完了を待ってから上書きする。待たないと、
    // 後から返ってきた読み出しの結果で、書き込んだ値が消える。
    await currentFuture.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );

    if (!ref.mounted) {
      return;
    }

    state = const AsyncValue.data(<DateTime>[]);
  }
}
