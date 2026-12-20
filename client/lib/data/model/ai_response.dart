import 'package:freezed_annotation/freezed_annotation.dart';

part 'ai_response.freezed.dart';
part 'ai_response.g.dart';

/// AIからの返答全体を表すモデル
@freezed
abstract class AiResponse with _$AiResponse {
  const factory AiResponse({
    /// AIの返答テキスト
    required String content,

    /// 返答サジェストのリスト
    ///
    /// ユーザーが次に送るメッセージの候補であり、ユーザー視点の文が入る
    @Default([]) List<String> suggestedReplies,

    /// それまでに受け取った返答テキストを破棄するか否か
    ///
    /// Function Calling では、関数を呼び出す前に「調べますね」のような前置きが
    /// 返ることがある。最終的な回答は関数の実行後に生成されるため、前置きを
    /// 残すと回答と連結して表示されてしまう。これを避けるために、前置きを
    /// 受け取り済みの場合は破棄を指示する。
    ///
    /// アプリ内で表示を制御するための値であり、AIの返答には含まれないため、
    /// JSONの入出力の対象から除外する。
    @JsonKey(includeFromJson: false, includeToJson: false)
    @Default(false)
    bool discardsPreviousContent,
  }) = _AiResponse;

  factory AiResponse.fromJson(Map<String, dynamic> json) =>
      _$AiResponseFromJson(json);
}
