enum PreferenceKey {
  skipClearChatConfirmation,
  hasEverSentMessage,

  /// 累計VP (Firestore に移す前の版が書き込んだもの)
  ///
  /// 蓄積先は Firestore に移っており、いまは書き込まない。初回の引き継ぎ元として
  /// 読み出すだけである。引き継いだ後も控えとして残す。
  /// [supportHistoryList]、[loginBonusGrantedDates]、[earnedBadgeList] も同じ。
  totalVivaPoint,

  /// 応援履歴 (Firestore に移す前の版が書き込んだもの)
  supportHistoryList,

  /// ログインボーナスの付与日 (Firestore に移す前の版が書き込んだもの)
  loginBonusGrantedDates,

  /// 獲得済みバッジ (Firestore に移す前の版が書き込んだもの)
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
