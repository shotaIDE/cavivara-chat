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

  /// アカウント引き継ぎの案内を設定画面で見たか否か
  ///
  /// ホーム画面のメニューに出す印を消すために使う。年末年始イベントの案内と違い、
  /// 案内の内容が入れ替わることはないため、段階ではなく真偽値 1 つで持つ。
  seenAccountLinkGuide,
}
