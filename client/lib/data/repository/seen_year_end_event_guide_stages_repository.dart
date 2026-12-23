import 'package:collection/collection.dart';
import 'package:house_worker/data/model/preference_key.dart';
import 'package:house_worker/data/model/year_end_event_stage.dart';
import 'package:house_worker/data/service/preference_service.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'seen_year_end_event_guide_stages_repository.g.dart';

/// 年末年始イベントの案内を業績画面で見た段階を永続化するリポジトリ。
///
/// ホーム画面のメニューに出す印を消すために使う。
///
/// 見たか否かを 1 つの真偽値で持たず段階ごとに記録するのは、予告を見た後に開催が
/// 始まった場合のように、同じユーザーに対して案内の内容が入れ替わるためである。
/// 段階ごとに記録しておけば、新しい内容になったときに改めて印を出せる。
@riverpod
class SeenYearEndEventGuideStagesRepository
    extends _$SeenYearEndEventGuideStagesRepository {
  @override
  Future<Set<YearEndEventStage>> build() async {
    final preferenceService = ref.read(preferenceServiceProvider);
    final values = await preferenceService.getStringList(
      PreferenceKey.seenYearEndEventGuideStages2026To2027,
    );
    if (values == null) {
      return const {};
    }

    // 解釈できない値は、見ていないものとして扱う。印が出るだけで実害はない。
    return values
        .map(
          (value) => YearEndEventStage.values.firstWhereOrNull(
            (stage) => stage.name == value,
          ),
        )
        .whereType<YearEndEventStage>()
        .toSet();
  }

  /// 案内を見た段階として記録する。
  ///
  /// すでに記録済みの場合は何もしない。
  Future<void> markAsSeen(YearEndEventStage stage) async {
    final preferenceService = ref.read(preferenceServiceProvider);

    final currentStages = await future;
    if (currentStages.contains(stage)) {
      return;
    }

    final newStages = {...currentStages, stage};

    await preferenceService.setStringList(
      PreferenceKey.seenYearEndEventGuideStages2026To2027,
      value: newStages.map((stage) => stage.name).toList(),
    );

    if (!ref.mounted) {
      return;
    }

    state = AsyncValue.data(newStages);
  }

  /// 見た段階の記録をリセット (デバッグ用)
  Future<void> resetForDebug() async {
    final preferenceService = ref.read(preferenceServiceProvider);
    await preferenceService.remove(
      PreferenceKey.seenYearEndEventGuideStages2026To2027,
    );

    if (!ref.mounted) {
      return;
    }

    state = const AsyncValue.data(<YearEndEventStage>{});
  }
}
