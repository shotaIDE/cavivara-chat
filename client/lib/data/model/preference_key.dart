enum PreferenceKey {
  skipClearChatConfirmation,
  hasEverSentMessage,
  totalVivaPoint,
  supportHistoryList,
  loginBonusGrantedDates,
  earnedBadgeList,
  chatModeSelection,
  feedbackEmail,

  /// 年末年始イベントの案内を業績画面で見た段階の一覧
  ///
  /// 翌年以降のイベントで同じキーを使い回さないよう、Remote Config のパラメーター名
  /// と同じく年を含める。使い回すと、本年の案内を見たユーザーに翌年の案内の印が
  /// 出なくなる。
  seenYearEndEventGuideStages2026To2027,
}
