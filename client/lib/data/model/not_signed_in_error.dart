/// サインインしていない状態で、ユーザーの情報を読み書きしようとしたことを表すエラー。
///
/// ユーザーの情報は Firestore のユーザーごとの文書に置いており、読み書きには
/// ユーザーID が要る。サインイン前に呼ばれることは想定しておらず、呼び出し側の
/// 誤りであるため、例外ではなくエラーとして扱う。
class NotSignedInError extends Error {
  @override
  String toString() {
    return 'The user is not signed in.';
  }
}
