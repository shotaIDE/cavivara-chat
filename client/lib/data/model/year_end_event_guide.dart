import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:house_worker/data/model/app_badge.dart';

part 'year_end_event_guide.freezed.dart';

/// アプリ内に表示する年末年始イベントの案内
///
/// 開催前の予告と開催中の案内を 1 つの型で表す。ドロワーの印も業績画面のカードも
/// この型だけを見て表示を決めるため、予告と案内が同時に出る、あるいは片方の画面
/// だけが開催中の表示になる、といった食い違いが起きない。
///
/// 表示する文言と日程は UI 層が持つ。どちらを出すかの判断のみをこの型で表す。
@freezed
sealed class YearEndEventGuide with _$YearEndEventGuide {
  /// 開催前の予告
  ///
  /// まだ獲得できるものがないため、獲得できるバッジは持たない。
  const factory YearEndEventGuide.upcoming() = YearEndEventGuideUpcoming;

  /// 開催中の案内
  const factory YearEndEventGuide.ongoing({
    /// いまの期間にこれから獲得できるバッジ
    required List<AppBadge> obtainableBadges,
  }) = YearEndEventGuideOngoing;
}
