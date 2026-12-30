import 'package:house_worker/data/model/preference_key.dart';
import 'package:house_worker/data/service/preference_service.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'seen_account_link_guide_repository.g.dart';

/// アカウント引き継ぎの案内を設定画面で見たか否かを永続化するリポジトリ。
///
/// ホーム画面のメニューに出す印を消すために使う。
///
/// 引き継ぎを済ませたか否かは、この記録ではなく Firebase Authentication の
/// アカウント種別から判断する。引き継いだ端末と記録を残した端末が別でも、
/// 引き継ぎ済みのユーザーに案内が出ないようにするためである。
@riverpod
class SeenAccountLinkGuideRepository extends _$SeenAccountLinkGuideRepository {
  @override
  Future<bool> build() async {
    final preferenceService = ref.read(preferenceServiceProvider);
    final value = await preferenceService.getBool(
      PreferenceKey.seenAccountLinkGuide,
    );

    return value ?? false;
  }

  /// 案内を見たものとして記録する。
  ///
  /// すでに記録済みの場合は何もしない。
  Future<void> markAsSeen() async {
    final preferenceService = ref.read(preferenceServiceProvider);

    final hasSeen = await future;
    if (hasSeen) {
      return;
    }

    await preferenceService.setBool(
      PreferenceKey.seenAccountLinkGuide,
      value: true,
    );

    if (!ref.mounted) {
      return;
    }

    state = const AsyncValue.data(true);
  }

  /// 見た記録をリセット (デバッグ用)
  Future<void> resetForDebug() async {
    final preferenceService = ref.read(preferenceServiceProvider);
    await preferenceService.remove(PreferenceKey.seenAccountLinkGuide);

    if (!ref.mounted) {
      return;
    }

    state = const AsyncValue.data(false);
  }
}
