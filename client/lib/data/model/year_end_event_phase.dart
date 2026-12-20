/// 年末年始イベントの開催期間の区分
///
/// 期間は端末の日付ではなく Remote Config のフラグで表すため、この列挙型は日付を
/// 持たない。開催中の期間の解決は `currentYearEndEventPhase` が行う。
enum YearEndEventPhase {
  /// 年の瀬の期間
  yearEnd,

  /// 年明けの期間
  newYear,
}
