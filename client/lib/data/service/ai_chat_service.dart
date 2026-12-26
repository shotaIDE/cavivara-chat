import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:house_worker/data/model/ai_response.dart';
import 'package:house_worker/data/model/chat_message.dart';
import 'package:house_worker/data/model/chat_mode.dart';
import 'package:house_worker/data/model/send_message_exception.dart';
import 'package:house_worker/data/service/cavivara_knowledge_service.dart';
import 'package:house_worker/data/service/error_report_service.dart';
import 'package:logging/logging.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'ai_chat_service.g.dart';

/// モデルへ内容を送り、応答のストリームを受け取る関数。
///
/// [ChatSession] は差し替えられない型のため、応答の処理はセッションそのものでは
/// なくこの関数を介してモデルとやり取りする。これにより、モデルとの通信なしに
/// 応答の処理を検証できる。
typedef SendContentToModel =
    Stream<GenerateContentResponse> Function(Content content);

@riverpod
AiChatService aiChatService(Ref ref) {
  return AiChatService(
    errorReportService: ref.watch(errorReportServiceProvider),
    knowledgeBase: ref.watch(cavivaraKnowledgeBaseProvider),
  );
}

class AiChatService {
  AiChatService({
    required this.errorReportService,
    required this.knowledgeBase,
  });

  final ErrorReportService errorReportService;
  final CavivaraKnowledgeBase knowledgeBase;
  final Logger _logger = Logger('AiChatService');

  /// チャットセッションのキャッシュ（systemPromptとChatModeの組み合わせごとに保持）
  final Map<String, ChatSession> _chatSessions = {};

  /// Response Schema定義（AIの返答形式を指定）
  ///
  /// FunctionCallingとレスポンススキーマの併用は不可なため、
  /// [ChatMode.chitChatMaster] でのみ使用する。
  ///
  /// 説明文はモデルへの入力となるため、英語で記述する。
  /// 詳細は [AIプロンプトの言語 概要設計書](../../../../doc/design/ai-prompt-language.md)
  /// を参照する。
  static final _aiResponseSchema = Schema.object(
    properties: {
      'content': Schema.string(
        description: 'Your answer text, in Japanese.',
      ),
      'suggestedReplies': Schema.array(
        description:
            'Up to 3 candidate messages, in Japanese, that the user may send '
            'next in reply to your answer. Write them from the user point of '
            'view so that the user can send them as they are.',
        items: Schema.string(),
      ),
    },
    optionalProperties: ['suggestedReplies'],
  );

  /// Gemini 2.5 Flashモデルを取得（systemPromptとChatModeを指定可能）
  ///
  /// FunctionCallingとレスポンススキーマは同時に指定できないため、
  /// [mode] に応じてどちらか一方のみをモデルに設定する。
  GenerativeModel _getModel(String systemPrompt, ChatMode mode) {
    return FirebaseAI.googleAI().generativeModel(
      model: 'gemini-2.5-flash',
      generationConfig: GenerationConfig(
        // temperature、topP、topK は Gemini 3.x 以降で無視されるため非推奨と
        // なったが、本アプリが使う Gemini 2.5 では有効である。回答の傾向を
        // 変えないため、指定を残す。Gemini 3.x へ移行する際に削除する。
        // ランダム性を制御（0.0-1.0、低い値ほど決定的、高い値ほど創造的）
        // ignore: deprecated_member_use
        temperature: 0.7,
        // 上位P%の確率質量から選択（nucleus sampling）
        // ignore: deprecated_member_use
        topP: 0.8,
        // 上位K個の候補から選択（long tail除去）
        // ignore: deprecated_member_use
        topK: 40,
        // 生成する最大トークン数
        maxOutputTokens: 2048,
        // 雑談マスターモードのみ、Response Schemaを使用して構造化レスポンスを取得
        responseMimeType: switch (mode) {
          ChatMode.plectrumSocietyMaster => null,
          ChatMode.chitChatMaster => 'application/json',
        },
        responseSchema: switch (mode) {
          ChatMode.plectrumSocietyMaster => null,
          ChatMode.chitChatMaster => _aiResponseSchema,
        },
      ),
      systemInstruction: Content.system(buildSystemPrompt(systemPrompt, mode)),
      // 結社マスターモードのみ、FunctionCallingを使用する
      tools: switch (mode) {
        ChatMode.plectrumSocietyMaster => knowledgeBase.tools,
        ChatMode.chitChatMaster => null,
      },
    );
  }

  /// モデルに渡すシステムプロンプトを組み立てる
  ///
  /// 結社マスターモードでは Function Calling の利用を促す追加指示を、
  /// 雑談マスターモードでは返答サジェストの生成方針の追加指示を付与する。
  @visibleForTesting
  String buildSystemPrompt(String systemPrompt, ChatMode mode) {
    return switch (mode) {
      ChatMode.plectrumSocietyMaster => _buildPlectrumSocietySystemPrompt(
        systemPrompt,
      ),
      ChatMode.chitChatMaster => _buildChitChatSystemPrompt(systemPrompt),
    };
  }

  /// 結社マスターモードのシステムプロンプトを組み立てる
  ///
  /// カヴィヴァラのプロンプトは自身を「百科事典級の知識を持つ専門家」と規定しており、
  /// Function Calling の利用を促す指示がないとモデルは結社の公式情報も自前の知識で
  /// 答えてしまい、提供済みの関数を呼び出さない（Function Calling が働かない）。
  /// そのため、知識ベースが持つ追加指示をシステムプロンプトに追記する。
  String _buildPlectrumSocietySystemPrompt(String systemPrompt) {
    final toolInstruction = knowledgeBase.toolInstruction;
    if (toolInstruction.isEmpty) {
      return systemPrompt;
    }

    return '$systemPrompt\n\n$toolInstruction';
  }

  /// 雑談マスターモードのシステムプロンプトを組み立てる
  ///
  /// カヴィヴァラのプロンプトは語尾や口調をカヴィヴァラ自身のものに統一するよう
  /// 規定しているため、返答サジェストの視点を明示しないと、モデルはサジェストも
  /// カヴィヴァラのセリフとして生成してしまう。返答サジェストはユーザーが次に
  /// 送るメッセージとしてそのまま送信されるため、ユーザー視点で生成させる指示を
  /// システムプロンプトに追記する。
  String _buildChitChatSystemPrompt(String systemPrompt) {
    return '$systemPrompt\n\n$suggestedRepliesInstruction';
  }

  /// 返答サジェストをユーザー視点で生成させるための指示文
  ///
  /// 指示文は英語で記述し、モデルが出力する文言（返答サジェスト本体や、使わせない
  /// 語尾）は日本語のまま記述する。詳細と日本語訳は
  /// [AIプロンプトの言語 概要設計書](../../../../doc/design/ai-prompt-language.md)
  /// を参照する。
  @visibleForTesting
  static const suggestedRepliesInstruction = '''
## How to make the suggested replies (suggestedReplies)
- suggestedReplies are candidate messages that the user, having read your answer, sends to you next
- Write them in Japanese, as words the user speaks to you, in the user's first person and the user's tone
- Do not make them your own lines. Do not use the sentence endings "ヴィヴァ。" or "ヴィヴァ？"
- Make each one a short sentence of 30 Japanese characters or fewer, so that the user can tap and send it as it is
- Give 3 or fewer candidates whose contents do not overlap''';

  /// チャットメッセージをストリーミングで送信する
  ///
  /// [message] - 送信するメッセージ
  /// [systemPrompt] - 使用するシステムプロンプト（必須）
  /// [mode] - 使用する回答モード（必須）
  /// [conversationHistory] - 会話履歴（指定された場合、新しいセッションを開始してhistoryを設定）
  ///
  /// [ChatMode.chitChatMaster] の場合はResponse Schemaを使用して構造化された
  /// AIレスポンスを返し、[ChatMode.plectrumSocietyMaster] の場合はFunction Calling
  /// を使用してプレーンテキストのレスポンスを返す。
  Stream<AiResponse> sendMessageStream(
    String message, {
    required String systemPrompt,
    required ChatMode mode,
    List<ChatMessage>? conversationHistory,
  }) {
    _logger.info(
      'Send message: $message with systemPrompt hash: '
      '${systemPrompt.hashCode}, mode: $mode',
    );

    try {
      final chatSession = _createOrReuseChatSession(
        systemPrompt: systemPrompt,
        mode: mode,
        conversationHistory: conversationHistory,
      );

      return startMessageProcessing(
        sendContentToModel: chatSession.sendMessageStream,
        message: message,
        mode: mode,
      );
    } catch (e, stackTrace) {
      _logger.severe('ストリーミングチャットメッセージの送信に失敗: $e');
      unawaited(errorReportService.recordError(e, stackTrace));
      throw SendMessageException.uncategorized(
        message: '$e',
      );
    }
  }

  ChatSession _createOrReuseChatSession({
    required String systemPrompt,
    required ChatMode mode,
    List<ChatMessage>? conversationHistory,
  }) {
    if (conversationHistory != null) {
      // 会話履歴が指定された場合は新しいセッションを作成
      final model = _getModel(systemPrompt, mode);
      final history = _convertChatHistoryToContent(conversationHistory);
      return model.startChat(history: history);
    }

    // 既存のセッションを取得または新規作成
    final sessionKey = _sessionKey(systemPrompt: systemPrompt, mode: mode);
    return _chatSessions[sessionKey] ??= _getModel(
      systemPrompt,
      mode,
    ).startChat();
  }

  String _sessionKey({required String systemPrompt, required ChatMode mode}) {
    return '${systemPrompt.hashCode}_${mode.name}';
  }

  /// メッセージ処理を開始する
  ///
  /// モデルとのやり取りを伴わずに応答の処理だけを検証できるよう、モデルへの
  /// 送信を [SendContentToModel] として受け取る。
  @visibleForTesting
  Stream<AiResponse> startMessageProcessing({
    required SendContentToModel sendContentToModel,
    required String message,
    required ChatMode mode,
  }) {
    final controller = StreamController<AiResponse>();

    unawaited(() async {
      try {
        final responseStream = sendContentToModel(Content.text(message));

        final hasEmittedResponse = await _processResponseStream(
          sendContentToModel: sendContentToModel,
          responseStream: responseStream,
          controller: controller,
          mode: mode,
        );

        // 回答のテキストが1文字も返らないことがある。出力トークンの上限に達した
        // 場合などに起こり、そのままでは空の吹き出しが表示されてしまうため、
        // エラーとして扱ってアプリが用意した文言を表示させる。
        if (!hasEmittedResponse) {
          _logger.warning('AIからの応答に表示できる内容が含まれていません');

          controller.addError(const SendMessageException.noAnswer());
        }
      }
      // 応答の処理は Exception を捕捉するが、Error は捕捉しない。ここで取り
      // こぼすとストリームが閉じられず、画面が生成中のまま止まってしまうため、
      // 想定外の失敗もまとめて捕捉してエラーとして送出する。
      // ignore: avoid_catches_without_on_clauses
      catch (e, stackTrace) {
        _logger.severe('応答の処理で想定外の失敗が発生: $e');

        unawaited(errorReportService.recordError(e, stackTrace));

        controller.addError(
          SendMessageException.uncategorized(message: '$e'),
        );
      } finally {
        // 成否にかかわらずストリームを閉じ、画面の生成中の表示を終わらせる
        await controller.close();
      }
    }());

    return controller.stream;
  }

  /// 応答のストリームを処理し、返答テキストかエラーを送出する
  ///
  /// 送出した場合は `true` を返す。関数呼び出しを挟んだ場合は、前置きを破棄した
  /// うえでその後の応答だけで判定する。呼び出し元が「表示できる内容が何も
  /// 返らなかった」ことを検知できるようにするため、戻り値で伝える。
  Future<bool> _processResponseStream({
    required SendContentToModel sendContentToModel,
    required Stream<GenerateContentResponse> responseStream,
    required StreamController<AiResponse> controller,
    required ChatMode mode,
    int functionCallDepth = 0,
  }) async {
    // 関数呼び出しの最大深度を制限（無限再帰を防ぐ）
    const maxFunctionCallDepth = 10;

    if (functionCallDepth > maxFunctionCallDepth) {
      _logger.warning(
        'Function call depth limit exceeded ($maxFunctionCallDepth). '
        'Stopping further function calls to prevent infinite recursion.',
      );
      controller.addError(
        const SendMessageException.uncategorized(
          message: '関数呼び出しの深度制限を超過しました。処理を停止します。',
        ),
      );
      return true;
    }
    try {
      // Response Schema使用時（雑談マスターモード）は、レスポンス全体がJSON形式で
      // 返されるため、ストリーミング中のJSONテキストを蓄積する
      final jsonBuffer = StringBuffer();

      // モデルは 1 回の応答で複数の関数呼び出しを要求することがある（並行 Function
      // Calling）。1 件ずつ結果を返すと、1 件目の結果だけでモデルが回答を生成して
      // しまい、同じ問いへの回答が複数回送出されるため、応答をすべて受け取ってから
      // まとめて実行する。
      final functionCalls = <FunctionCall>[];

      // 送出済みのテキスト。次の2つの判断に使うが、見る観点が異なる。
      //
      // - 前置きを破棄させるか: 送出した文字があるか (空白も含む)
      // - 表示できる内容が返ったか: 空白を除いて文字が残るか
      final emittedText = StringBuffer();

      await for (final chunk in responseStream) {
        functionCalls.addAll(chunk.functionCalls);

        // 関数呼び出しを要求する応答では、最終的な回答は関数の結果を返した後に
        // 生成される。この段階のテキストは「調べますね」のような前置きであり、
        // 送出すると最終的な回答とは別のテキストとして UI に残ってしまうため、
        // 関数呼び出しを検出した以降のテキストは無視して関数の実行に進む。
        if (functionCalls.isNotEmpty) {
          continue;
        }

        final text = chunk.text;
        if (text == null) {
          _logger.warning('AIからの応答チャンクがnullです');
          continue;
        }

        if (text.isEmpty) {
          continue;
        }

        _logger.info('応答チャンクを受信: $text');

        switch (mode) {
          case ChatMode.plectrumSocietyMaster:
            // Function Calling使用時はレスポンススキーマを使えないため、
            // プレーンテキストのままチャンクごとに送出する
            controller.add(AiResponse(content: text));
            emittedText.write(text);
          case ChatMode.chitChatMaster:
            jsonBuffer.write(text);
        }
      }

      if (functionCalls.isNotEmpty) {
        // 関数呼び出しは、テキストとは別のチャンクで後から届くことがある。
        // その場合は前置きを送出済みのため、破棄させてから関数の実行に進む。
        //
        // 空白だけのチャンクもすでに画面へ送出されており、残すと最終的な回答の
        // 先頭に連結されてしまう。そのため破棄の要否は、表示できる文字があるか
        // ではなく、送出した文字があるかで判断する。
        if (emittedText.isNotEmpty) {
          _logger.info('関数呼び出しの前に受信した前置きのテキストを破棄します');

          controller.add(
            const AiResponse(content: '', discardsPreviousContent: true),
          );
        }

        // 前置きは破棄済みで画面には残らないため、表示できる内容が返ったか
        // どうかは、関数の実行後の応答だけで判定する。
        return await _handleFunctionCalls(
          sendContentToModel: sendContentToModel,
          functionCalls: functionCalls,
          controller: controller,
          mode: mode,
          functionCallDepth: functionCallDepth,
        );
      }

      if (mode == ChatMode.plectrumSocietyMaster) {
        // 空白だけの応答は表示しても空の吹き出しに見えるため、こちらは表示できる
        // 文字があったかどうかで判定する
        return emittedText.toString().trim().isNotEmpty;
      }

      // ストリーミング完了後、JSONをパースしてAiResponseを送信
      final fullJsonText = jsonBuffer.toString();
      // 空白のみの応答はJSONとして解釈できず、抽出もできないため、
      // 「表示できる内容が返らなかった」として扱う
      if (fullJsonText.trim().isEmpty) {
        return false;
      }

      try {
        // JSON文字列をMapとしてパース
        final jsonMap = Map<String, dynamic>.from(
          const JsonDecoder().convert(fullJsonText) as Map<dynamic, dynamic>,
        );

        final aiResponse = AiResponse.fromJson(jsonMap);
        _logger.info(
          '構造化レスポンスをパース: '
          'content="${aiResponse.content}", '
          'suggestedReplies=${aiResponse.suggestedReplies}',
        );

        // 返答テキストが空、または空白のみの場合、送出しても空の吹き出しが
        // 残るだけのため、何も送出していないものとして扱う
        if (aiResponse.content.trim().isEmpty) {
          return false;
        }

        // パースしたAiResponseを送信
        controller.add(aiResponse);
      } on Exception catch (e, stackTrace) {
        _logger.warning('JSONパースに失敗、テキストから抽出を試みます: $e');
        unawaited(errorReportService.recordError(e, stackTrace));

        // パースに失敗した場合、正規表現でcontentフィールドの抽出を試みる
        final extractedContent = extractContentFromJson(fullJsonText);
        if (extractedContent == null) {
          // 素のJSONを表示してもユーザーには意味を成さないため、エラーとして
          // 扱い、アプリが用意した文言を表示させる
          controller.addError(
            SendMessageException.uncategorized(
              message: 'Failed to extract content from response: $e',
            ),
          );

          return true;
        }

        if (extractedContent.trim().isEmpty) {
          return false;
        }

        controller.add(
          AiResponse(content: extractedContent),
        );
      }

      return true;
    } on SocketException catch (e) {
      _logger.severe('Network error occurred during response processing: $e');

      controller.addError(const SendMessageException.noNetwork());

      return true;
    } on Exception catch (e, stackTrace) {
      _logger.severe('Failed to process response stream: $e');

      unawaited(errorReportService.recordError(e, stackTrace));

      controller.addError(
        SendMessageException.uncategorized(
          message: 'Failed to process response stream: $e',
        ),
      );

      return true;
    }
  }

  /// 要求されたすべての関数を実行し、結果をまとめてモデルに返す
  ///
  /// 関数の結果は 1 通のメッセージにまとめて送信する。1 件ずつ送信すると、
  /// モデルが未回答の関数呼び出しに対する応答を待たずに回答を生成してしまう。
  ///
  /// 戻り値の意味は [_processResponseStream] と同じ。
  Future<bool> _handleFunctionCalls({
    required SendContentToModel sendContentToModel,
    required List<FunctionCall> functionCalls,
    required StreamController<AiResponse> controller,
    required ChatMode mode,
    required int functionCallDepth,
  }) async {
    final functionResponses = <FunctionResponse>[];
    for (final functionCall in functionCalls) {
      _logger.info(
        'Function call requested: ${functionCall.name} with args: '
        '${functionCall.args}',
      );

      functionResponses.add(
        FunctionResponse(
          functionCall.name,
          await _executeFunctionCall(functionCall),
        ),
      );
    }

    return _processResponseStream(
      sendContentToModel: sendContentToModel,
      // Gemini Developer API は `function` ロールを受け付けず、関数の結果も
      // `user` ロールで送る必要がある。`Content.functionResponses` は
      // `function` ロールを付けるため使えない。送った内容はそのまま会話履歴へ
      // 残るため、`function` ロールを一度でも混ぜると以降の送信もすべて失敗する。
      responseStream: sendContentToModel(Content.multi(functionResponses)),
      controller: controller,
      mode: mode,
      functionCallDepth: functionCallDepth + 1,
    );
  }

  /// 関数を 1 つ実行し、モデルに返す応答内容を取得する
  ///
  /// 1 件の失敗でターン全体を打ち切ると、成功した関数の結果もモデルに渡らず、
  /// 会話が進まなくなる。そのため、失敗した場合もその旨を応答内容として返し、
  /// 分からない旨を回答させる。
  Future<Map<String, dynamic>> _executeFunctionCall(
    FunctionCall functionCall,
  ) async {
    try {
      return await knowledgeBase.execute(
        functionName: functionCall.name,
        arguments: functionCall.args,
      );
    } on Exception catch (e, stackTrace) {
      _logger.severe('関数呼び出しの処理に失敗: ${functionCall.name}: $e');

      unawaited(errorReportService.recordError(e, stackTrace));

      return {
        'found': false,
        // モデルへの入力となる文言は、トークン数を抑えるため英語で記述する
        'message': 'The function failed to run.',
        'requestedFunction': functionCall.name,
      };
    }
  }

  /// 不完全なJSONテキストからcontentフィールドの値を抽出する
  ///
  /// AIがResponse Schemaに従わない形式で返した場合や、
  /// JSONが途中で切れている場合のフォールバック処理。
  ///
  /// contentフィールドが見つからなかった場合は `null` を返し、見つかったものの
  /// 内容が空になる場合は空文字を返す。呼び出し元で「抽出できなかった」と
  /// 「回答が空だった」を区別し、後者には専用の文言を表示するためである。
  @visibleForTesting
  String? extractContentFromJson(String jsonText) {
    // "content": "..." の形式でcontentフィールドを抽出する。
    // 出力トークンの上限に達した場合は値の文字列が閉じられないまま途切れるため、
    // 閉じ引用符がない場合はテキストの末尾までを値として扱う。
    // 末尾が円記号で途切れている場合は、エスケープの対象となる文字がないため、
    // その円記号を読み飛ばす。
    final contentMatch = RegExp(
      r'"content"\s*:\s*"((?:[^"\\]|\\.)*)\\?(?:"|$)',
      dotAll: true,
    ).firstMatch(jsonText);

    final extractedContent = contentMatch?.group(1);
    if (extractedContent == null) {
      _logger.fine('contentフィールドの抽出に失敗しました');
      return null;
    }

    // 不完全なエスケープだけが残っていた場合（例: `\u304` で途切れた場合）、
    // 読み飛ばした結果は空文字になる。これは「抽出できなかった」のではなく
    // 「回答が空だった」であるため、空文字のまま返す。
    return _removeTrailingLoneSurrogate(
      _decodeJsonStringEscapes(extractedContent),
    );
  }

  /// 末尾に残った対のないサロゲートを取り除く
  ///
  /// 絵文字などはサロゲートペア（例: `\ud83d\ude00`）で表されるため、出力
  /// トークンの上限に達してペアの途中で途切れると、上位サロゲートだけが残る。
  /// そのままでは不正なUTF-16となり、文字化けして表示されてしまう。
  String _removeTrailingLoneSurrogate(String value) {
    if (value.isEmpty) {
      return value;
    }

    final lastCodeUnit = value.codeUnitAt(value.length - 1);
    const highSurrogateStart = 0xD800;
    const highSurrogateEnd = 0xDBFF;
    if (lastCodeUnit < highSurrogateStart || lastCodeUnit > highSurrogateEnd) {
      return value;
    }

    return value.substring(0, value.length - 1);
  }

  /// JSON文字列のエスケープをデコードする
  ///
  /// エスケープを種類ごとに順番に置き換えると、エスケープされた円記号に続く
  /// 文字（例: `\\n`）を誤って変換してしまう。これを避けるため、円記号から
  /// 始まるエスケープを先頭から1回の走査でまとめて置き換える。
  ///
  /// 出力トークンの上限に達すると `\\u304` のようにユニコードエスケープの途中で
  /// 途切れることがある。16進数が4桁そろっていないものを数値に変換しようとすると
  /// 例外になり、抽出できていた回答まで失われるため、末尾の不完全なエスケープは
  /// まとめて読み飛ばす。
  String _decodeJsonStringEscapes(String value) {
    return value.replaceAllMapped(
      RegExp(r'\\(u[0-9a-fA-F]{4}|u[0-9a-fA-F]{0,3}$|.)', dotAll: true),
      (match) {
        final escape = match.group(1)!;
        if (escape.startsWith('u')) {
          // 16進数が4桁そろっていない場合は、途中で途切れたエスケープとして捨てる
          if (escape.length != 5) {
            return '';
          }

          return String.fromCharCode(int.parse(escape.substring(1), radix: 16));
        }

        return switch (escape) {
          'n' => '\n',
          't' => '\t',
          'r' => '\r',
          'b' => '\b',
          'f' => '\f',
          // 引用符・円記号・スラッシュは、円記号を取り除いた文字そのものになる
          _ => escape,
        };
      },
    );
  }

  /// ChatMessageのリストをFirebase AI用のContentリストに変換
  List<Content> _convertChatHistoryToContent(List<ChatMessage> history) {
    return history
        .map((message) {
          return switch (message.sender) {
            ChatMessageSenderUser() => Content.text(message.content),
            ChatMessageSenderAi() => Content.model([TextPart(message.content)]),
            // アプリメッセージはAIモデルに送信される会話の一部となることを意図していないため、
            // チャット履歴から除外
            ChatMessageSenderApp() => null,
          };
        })
        .nonNulls
        .toList();
  }

  /// 特定のsystemPromptのチャットセッションをクリア（全ChatMode分）
  void clearChatSession(String systemPrompt) {
    for (final mode in ChatMode.values) {
      final sessionKey = _sessionKey(systemPrompt: systemPrompt, mode: mode);
      _chatSessions.remove(sessionKey);
    }
    _logger.info(
      'Chat session cleared for systemPrompt hash: '
      '${systemPrompt.hashCode}',
    );
  }
}
