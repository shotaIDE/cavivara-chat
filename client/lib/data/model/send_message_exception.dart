import 'package:freezed_annotation/freezed_annotation.dart';

part 'send_message_exception.freezed.dart';

@freezed
sealed class SendMessageException
    with _$SendMessageException
    implements Exception {
  const factory SendMessageException.noNetwork() =
      SendMessageExceptionNoNetwork;

  /// モデルから表示できる回答が返らなかった場合の例外
  ///
  /// 出力トークンの上限に達した場合などに発生する。原因不明のエラーとは
  /// 区別して、専用の文言を表示するために分けている。
  const factory SendMessageException.noAnswer() = SendMessageExceptionNoAnswer;

  const factory SendMessageException.uncategorized({required String message}) =
      SendMessageExceptionUncategorized;
}
