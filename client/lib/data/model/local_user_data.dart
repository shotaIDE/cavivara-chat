import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:house_worker/data/model/earned_badge.dart';
import 'package:house_worker/data/model/support_history.dart';

part 'local_user_data.freezed.dart';

/// 端末内に保存されていたユーザーのデータ。
///
/// Firestore に移す前の版で蓄積されたものであり、Firestore にユーザーの文書を
/// 作る際の引き継ぎ元としてのみ使う。移行後の読み書きはすべて Firestore を正と
/// するため、この型を通した読み出しは行わない。
@freezed
abstract class LocalUserData with _$LocalUserData {
  const factory LocalUserData({
    @Default(0) int totalVivaPoint,
    @Default(<DateTime>[]) List<DateTime> loginBonusGrantedDates,
    @Default(<EarnedBadge>[]) List<EarnedBadge> earnedBadges,
    @Default(<SupportHistory>[]) List<SupportHistory> supportHistories,
  }) = _LocalUserData;

  const LocalUserData._();

  /// 引き継ぐものが何もない状態か否か。
  bool get isEmpty =>
      totalVivaPoint == 0 &&
      loginBonusGrantedDates.isEmpty &&
      earnedBadges.isEmpty &&
      supportHistories.isEmpty;
}
