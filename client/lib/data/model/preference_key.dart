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

  /// 入り直しの手続きが完了していないか否か
  ///
  /// 認証に成功してから後始末を終えるまでの間にアプリが終了すると、検証できて
  /// いない認証状態が端末に残る。起動時にこの記録を見て、残っていればサインアウト
  /// する。
  accountRestoreInProgress,

  /// 引き継ぎに使われていないと判明したユーザーID の一覧
  ///
  /// 入り直しの際に作られてしまったユーザーを削除できなかった場合、空のユーザーが
  /// 残る。同じアカウントで再び試すと新規ユーザーではなくなるため、記録しておかないと
  /// 引き継げたものとして扱ってしまう。
  notLinkedUserIds,

  /// アカウント引き継ぎの案内を設定画面で見たか否か
  ///
  /// ホーム画面のメニューに出す印を消すために使う。年末年始イベントの案内と違い、
  /// 案内の内容が入れ替わることはないため、段階ではなく真偽値 1 つで持つ。
  seenAccountLinkGuide,
}
