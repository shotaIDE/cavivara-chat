import 'package:house_worker/data/model/preference_key.dart';
import 'package:house_worker/data/service/preference_service.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'not_linked_user_ids_repository.g.dart';

/// 引き継ぎに使われていないと判明したユーザーID を永続化するリポジトリ。
///
/// 入り直しの際に、引き継ぎに使われていないアカウントが選ばれると、Firebase は
/// 新しいユーザーを作る。そのユーザーは削除するが、削除に失敗した場合は空のまま
/// 残る。同じアカウントで再び試すと新規ユーザーではなくなるため、ここに記録した
/// ID を突き合わせないと、引き継げたものとして扱ってしまう。
///
/// この記録は端末内にあるため、アプリを入れ直すと失われる。入れ直した後に、
/// 削除できずに残った同じアカウントで試した場合は、再び引き継げたものとして
/// 扱われる。これを塞ぐには、引き継ぎが完了したことをサーバー側に記録する必要が
/// あり、本件の対象外とした。
@riverpod
class NotLinkedUserIdsRepository extends _$NotLinkedUserIdsRepository {
  @override
  Future<Set<String>> build() async {
    final preferenceService = ref.read(preferenceServiceProvider);
    final values = await preferenceService.getStringList(
      PreferenceKey.notLinkedUserIds,
    );
    if (values == null) {
      return const {};
    }

    return values.toSet();
  }

  /// 引き継ぎに使われていないユーザーID として記録する。
  ///
  /// すでに記録済みの場合は何もしない。
  Future<void> add(String userId) async {
    final preferenceService = ref.read(preferenceServiceProvider);

    final currentUserIds = await future;
    if (currentUserIds.contains(userId)) {
      return;
    }

    final newUserIds = {...currentUserIds, userId};

    await preferenceService.setStringList(
      PreferenceKey.notLinkedUserIds,
      value: newUserIds.toList(),
    );

    if (!ref.mounted) {
      return;
    }

    state = AsyncValue.data(newUserIds);
  }
}
