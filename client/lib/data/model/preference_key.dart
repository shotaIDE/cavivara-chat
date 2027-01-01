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

  /// 端末内に残っていたデータを Firestore に引き継いだか否か
  ///
  /// 引き継ぎ済みか否かは端末ごとに記録する。Firestore 側の印で判断すると、
  /// 旧データを持たない端末が先に使われた場合に印だけが付き、後から旧データを
  /// 持つ端末を使っても引き継がれなくなる。
  ///
  /// この記録が消えても、引き継ぎの書き込みは繰り返し適用しても結果が変わらない
  /// 形で行っているため、二重に積まれることはない。
  localUserDataMigrated,

  /// 端末内に残っていたデータを Firestore に引き継ぐ際の、引き継ぎ元の識別子
  ///
  /// 同じアカウントを複数の端末で使った場合に、それぞれの端末から引き継いだ
  /// 内容が混ざらないようにするために使う。識別子を含めない文書IDや項目名に
  /// すると、後から引き継いだ端末が先の端末の内容を上書きしてしまう。
  ///
  /// 一度決めたら変えない。やり直しの際に同じ文書へ書き込むためである。
  localUserDataImportId,

  chatModeSelection,
  feedbackEmail,

  /// 年末年始イベントの案内を業績画面で見た段階の一覧
  ///
  /// 翌年以降のイベントで同じキーを使い回さないよう、Remote Config のパラメーター名
  /// と同じく年を含める。使い回すと、本年の案内を見たユーザーに翌年の案内の印が
  /// 出なくなる。
  seenYearEndEventGuideStages2026To2027,
}
