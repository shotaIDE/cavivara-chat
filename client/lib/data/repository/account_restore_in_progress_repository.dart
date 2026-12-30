import 'package:house_worker/data/model/preference_key.dart';
import 'package:house_worker/data/service/preference_service.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'account_restore_in_progress_repository.g.dart';

/// 入り直しの手続きが完了していないことを永続化するリポジトリ。
///
/// 認証に成功した時点で、Firebase は認証状態を端末に書き込む。そこから後始末を
/// 終えるまでの間にアプリが終了すると、検証できていない認証状態だけが残る。
/// 起動時の判定はユーザーの存在しか見ないため、記録がなければ、引き継いでいない
/// アカウントのままホーム画面へ進んでしまう。
///
/// 手続きを始める前に記録し、終えたら消す。起動時に記録が残っていれば、前回の
/// 手続きが完了しなかったことを意味する。
@riverpod
class AccountRestoreInProgressRepository
    extends _$AccountRestoreInProgressRepository {
  @override
  Future<bool> build() async {
    final preferenceService = ref.read(preferenceServiceProvider);
    final value = await preferenceService.getBool(
      PreferenceKey.accountRestoreInProgress,
    );

    return value ?? false;
  }

  /// 手続きを始めたものとして記録する。
  Future<void> markStarted() async {
    final preferenceService = ref.read(preferenceServiceProvider);

    await preferenceService.setBool(
      PreferenceKey.accountRestoreInProgress,
      value: true,
    );

    if (!ref.mounted) {
      return;
    }

    state = const AsyncValue.data(true);
  }

  /// 手続きを終えたものとして記録を消す。
  Future<void> clear() async {
    final preferenceService = ref.read(preferenceServiceProvider);

    await preferenceService.remove(PreferenceKey.accountRestoreInProgress);

    if (!ref.mounted) {
      return;
    }

    state = const AsyncValue.data(false);
  }
}
