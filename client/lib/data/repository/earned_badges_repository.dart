import 'dart:convert';

import 'package:house_worker/data/model/earned_badge.dart';
import 'package:house_worker/data/model/preference_key.dart';
import 'package:house_worker/data/service/preference_service.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'earned_badges_repository.g.dart';

/// 獲得済みバッジの一覧を永続化するリポジトリ
@riverpod
class EarnedBadgesRepository extends _$EarnedBadgesRepository {
  /// 直近の追加処理。
  ///
  /// 追加は一覧の読み出しと書き込みに分かれるため、複数の追加が同時に走ると、
  /// 同じ一覧を読んだ追加同士で片方のバッジが失われる。VPは失われないため、
  /// 消えたバッジを獲得し直すとVPが重複して加算される。二次元コードの読み取りと
  /// イベントの付与のように、別々の契機から同時に追加されうるため直列化する。
  Future<void> _lastAdd = Future<void>.value();

  @override
  Future<List<EarnedBadge>> build() async {
    final preferenceService = ref.read(preferenceServiceProvider);
    final jsonString = await preferenceService.getString(
      PreferenceKey.earnedBadgeList,
    );

    if (jsonString == null || jsonString.isEmpty) {
      return [];
    }

    final jsonList = jsonDecode(jsonString) as List<dynamic>;
    return jsonList
        .map((json) => EarnedBadge.fromJson(json as Map<String, dynamic>))
        .toList();
  }

  /// バッジを追加する（最新が先頭）
  ///
  /// 同時に呼び出された場合でも、直前の追加の完了を待ってから実行することで、
  /// いずれのバッジも失われないようにする。
  Future<void> add(EarnedBadge badge) {
    final addFuture = _addAfter(_lastAdd, badge);

    // 追加に失敗しても後続の追加を止めないよう、エラーを握った Future を次の
    // 待ち対象にする。呼び出し元には元の Future を返し、失敗は伝わるようにする。
    _lastAdd = addFuture.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );

    return addFuture;
  }

  Future<void> _addAfter(Future<void> previous, EarnedBadge badge) async {
    await previous;

    final preferenceService = ref.read(preferenceServiceProvider);
    final current = await future;

    final updated = [badge, ...current];

    final jsonList = updated.map((b) => b.toJson()).toList();
    final jsonString = jsonEncode(jsonList);

    await preferenceService.setString(
      PreferenceKey.earnedBadgeList,
      value: jsonString,
    );

    if (!ref.mounted) {
      return;
    }

    state = AsyncValue.data(updated);
  }

  /// 獲得済みバッジの一覧をリセットする (デバッグ用)
  Future<void> resetForDebug() async {
    final preferenceService = ref.read(preferenceServiceProvider);
    await preferenceService.remove(PreferenceKey.earnedBadgeList);

    if (!ref.mounted) {
      return;
    }
    state = const AsyncValue.data(<EarnedBadge>[]);
  }
}
