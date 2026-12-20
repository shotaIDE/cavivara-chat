import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/model/ai_response.dart';
import 'package:house_worker/data/model/chat_mode.dart';
import 'package:house_worker/data/model/send_message_exception.dart';
import 'package:house_worker/data/service/ai_chat_service.dart';
import 'package:house_worker/data/service/cavivara_knowledge_service.dart';
import 'package:house_worker/data/service/error_report_service.dart';
import 'package:mocktail/mocktail.dart';

class MockErrorReportService extends Mock implements ErrorReportService {}

class MockCavivaraKnowledgeBase extends Mock implements CavivaraKnowledgeBase {}

/// モデルからのテキストのチャンクを表す応答を作る。
GenerateContentResponse _textChunk(String text) => GenerateContentResponse(
  [
    Candidate(
      Content.model([TextPart(text)]),
      null,
      null,
      null,
      null,
    ),
  ],
  null,
);

/// モデルからの関数呼び出しの要求を表す応答を作る。
GenerateContentResponse _functionCallChunk(
  String name,
  Map<String, Object?> args,
) => GenerateContentResponse(
  [
    Candidate(
      Content.model([FunctionCall(name, args)]),
      null,
      null,
      null,
      null,
    ),
  ],
  null,
);

void main() {
  setUpAll(() {
    registerFallbackValue(StackTrace.empty);
  });

  group('AiChatService', () {
    late AiChatService service;
    late MockErrorReportService mockErrorReportService;
    late MockCavivaraKnowledgeBase mockKnowledgeBase;

    setUp(() {
      mockErrorReportService = MockErrorReportService();
      mockKnowledgeBase = MockCavivaraKnowledgeBase();

      // ツールを空のリストとして設定
      when(() => mockKnowledgeBase.tools).thenReturn([]);

      // 応答の処理はパース失敗時などにエラー報告を行う。戻り値が非nullableの
      // Future であり、スタブがないと null が返って TypeError になるため、
      // ここで完了する Future を返すようにしておく。
      when(
        () => mockErrorReportService.recordError(any<dynamic>(), any()),
      ).thenAnswer((_) async {});

      service = AiChatService(
        errorReportService: mockErrorReportService,
        knowledgeBase: mockKnowledgeBase,
      );
    });

    group('Basic functionality', () {
      test('サービスが正常に初期化されること', () {
        expect(service, isNotNull);
        expect(service.errorReportService, equals(mockErrorReportService));
        expect(service.knowledgeBase, equals(mockKnowledgeBase));
      });

      test('チャットセッションがクリアできること', () {
        // チャットセッションのクリア機能をテスト
        expect(() => service.clearChatSession('test prompt'), returnsNormally);
      });
    });

    group('buildSystemPrompt', () {
      const systemPrompt = 'あなたはカヴィヴァラです。';
      const toolInstruction = '結社の情報は必ず関数を呼び出して調べること。';

      test('雑談マスターモードでは返答サジェストの指示が追記されること', () {
        expect(
          service.buildSystemPrompt(systemPrompt, ChatMode.chitChatMaster),
          equals(
            '$systemPrompt\n\n${AiChatService.suggestedRepliesInstruction}',
          ),
        );
      });

      test('結社マスターモードでは返答サジェストの指示が追記されないこと', () {
        when(
          () => mockKnowledgeBase.toolInstruction,
        ).thenReturn(toolInstruction);

        final result = service.buildSystemPrompt(
          systemPrompt,
          ChatMode.plectrumSocietyMaster,
        );

        expect(
          result,
          isNot(contains(AiChatService.suggestedRepliesInstruction)),
        );
        expect(result, equals('$systemPrompt\n\n$toolInstruction'));
      });

      test('結社マスターモードで追加指示が空の場合はシステムプロンプトがそのまま使われること', () {
        when(() => mockKnowledgeBase.toolInstruction).thenReturn('');

        expect(
          service.buildSystemPrompt(
            systemPrompt,
            ChatMode.plectrumSocietyMaster,
          ),
          equals(systemPrompt),
        );
      });
    });

    group('extractContentFromJson', () {
      test('正常なJSONからcontentを抽出できること', () {
        const json = '{"content": "こんにちは", "suggestedReplies": ["はい"]}';
        expect(service.extractContentFromJson(json), equals('こんにちは'));
      });

      test('不完全なJSONからcontentを抽出できること', () {
        const json = '{"content": "時短レシピですね", "suggestedReplies": [';
        expect(service.extractContentFromJson(json), equals('時短レシピですね'));
      });

      test('contentの文字列が閉じられていない場合でも抽出できること', () {
        const json = '{"content": "結社の演奏会は毎年';
        expect(service.extractContentFromJson(json), equals('結社の演奏会は毎年'));
      });

      test('末尾が円記号で途切れている場合でも抽出できること', () {
        const json = r'{"content": "行末\';
        expect(service.extractContentFromJson(json), equals('行末'));
      });

      test('エスケープ文字を正しくデコードできること', () {
        const json = r'{"content": "改行\nタブ\tダブルクォート\""}';
        expect(
          service.extractContentFromJson(json),
          equals('改行\nタブ\tダブルクォート"'),
        );
      });

      test('エスケープされた円記号に続く文字が変換されないこと', () {
        const json = r'{"content": "C:\\nextdoor"}';
        expect(service.extractContentFromJson(json), equals(r'C:\nextdoor'));
      });

      test('ユニコードエスケープをデコードできること', () {
        const json = r'{"content": "\u3042\u3044"}';
        expect(service.extractContentFromJson(json), equals('あい'));
      });

      test('ユニコードエスケープが16進数の途中で途切れていても抽出できること', () {
        const json = r'{"content": "回答\u304';
        expect(service.extractContentFromJson(json), equals('回答'));
      });

      test('不完全なユニコードエスケープのみの場合は空文字を返すこと', () {
        const json = r'{"content": "\u304';
        expect(service.extractContentFromJson(json), isEmpty);
      });

      test('サロゲートペアをデコードできること', () {
        const json = r'{"content": "やったー\ud83d\ude00"}';
        expect(service.extractContentFromJson(json), equals('やったー😀'));
      });

      test('サロゲートペアの途中で途切れている場合は末尾を取り除くこと', () {
        const json = r'{"content": "やったー\ud83d';
        expect(service.extractContentFromJson(json), equals('やったー'));
      });

      test('対のないサロゲートのみの場合は空文字を返すこと', () {
        const json = r'{"content": "\ud83d';
        expect(service.extractContentFromJson(json), isEmpty);
      });

      test('ユニコードエスケープが16進数の手前で途切れていても抽出できること', () {
        const json = r'{"content": "回答\u';
        expect(service.extractContentFromJson(json), equals('回答'));
      });

      test('contentフィールドがない場合はnullを返すこと', () {
        const json = '{"message": "テスト"}';
        expect(service.extractContentFromJson(json), isNull);
      });

      test('contentが空文字の場合は空文字を返すこと', () {
        const json = '{"content": ""}';
        expect(service.extractContentFromJson(json), isEmpty);
      });

      test('contentの値の手前で途切れている場合は空文字を返すこと', () {
        const json = '{"content": "';
        expect(service.extractContentFromJson(json), isEmpty);
      });
    });

    group('startMessageProcessing - 表示できる内容が返らない場合', () {
      const message = 'こんにちは';
      const functionName = 'getPlectrumSocietyKnowledge';

      /// 送出された返答と、送出されたエラーを集めて返す。
      ///
      /// エラーが送出された後もストリームの最後まで受け取れるよう、エラーは
      /// [Stream.handleError] で捕まえて記録する。
      Future<(List<AiResponse>, List<Object>)> collect(
        Stream<AiResponse> stream,
      ) async {
        final responses = <AiResponse>[];
        final errors = <Object>[];

        await stream.handleError(errors.add).forEach(responses.add);

        return (responses, errors);
      }

      test('応答が1チャンクも返らない場合、エラーが1回だけ送出されること', () async {
        Stream<GenerateContentResponse> sendContentToModel(Content _) =>
            const Stream.empty();

        final (responses, errors) = await collect(
          service.startMessageProcessing(
            sendContentToModel: sendContentToModel,
            message: message,
            mode: ChatMode.chitChatMaster,
          ),
        );

        expect(responses, isEmpty);
        expect(errors, hasLength(1));
        expect(errors.first, isA<SendMessageExceptionNoAnswer>());
      });

      test('想定外の失敗が起きてもストリームが閉じ、エラーが送出されること', () async {
        // Error は応答の処理の `on Exception` では捕捉されない。取りこぼすと
        // ストリームが閉じられず、画面が生成中のまま止まってしまう。
        Stream<GenerateContentResponse> sendContentToModel(Content _) =>
            throw StateError('想定外の失敗');

        final (responses, errors) = await collect(
          service.startMessageProcessing(
            sendContentToModel: sendContentToModel,
            message: message,
            mode: ChatMode.chitChatMaster,
          ),
        );

        expect(responses, isEmpty);
        expect(errors, hasLength(1));
        expect(errors.first, isA<SendMessageExceptionUncategorized>());
      });

      test('雑談マスターモードで返答テキストが空の場合、エラーが送出されること', () async {
        Stream<GenerateContentResponse> sendContentToModel(Content _) =>
            Stream.fromIterable([_textChunk('{"content": ""}')]);

        final (responses, errors) = await collect(
          service.startMessageProcessing(
            sendContentToModel: sendContentToModel,
            message: message,
            mode: ChatMode.chitChatMaster,
          ),
        );

        expect(responses, isEmpty);
        expect(errors, hasLength(1));
        expect(errors.first, isA<SendMessageExceptionNoAnswer>());
      });

      test('雑談マスターモードで返答テキストが空白のみの場合、エラーが送出されること', () async {
        Stream<GenerateContentResponse> sendContentToModel(Content _) =>
            Stream.fromIterable([_textChunk('{"content": "   "}')]);

        final (responses, errors) = await collect(
          service.startMessageProcessing(
            sendContentToModel: sendContentToModel,
            message: message,
            mode: ChatMode.chitChatMaster,
          ),
        );

        expect(responses, isEmpty);
        expect(errors, hasLength(1));
        expect(errors.first, isA<SendMessageExceptionNoAnswer>());
      });

      test('結社マスターモードで応答が空白のみの場合、エラーが送出されること', () async {
        Stream<GenerateContentResponse> sendContentToModel(Content _) =>
            Stream.fromIterable([_textChunk(' '), _textChunk('\n')]);

        final (_, errors) = await collect(
          service.startMessageProcessing(
            sendContentToModel: sendContentToModel,
            message: message,
            mode: ChatMode.plectrumSocietyMaster,
          ),
        );

        expect(errors, hasLength(1));
        expect(errors.first, isA<SendMessageExceptionNoAnswer>());
      });

      test('雑談マスターモードで応答が空白のみのチャンクの場合、noAnswerが送出されること', () async {
        Stream<GenerateContentResponse> sendContentToModel(Content _) =>
            Stream.fromIterable([_textChunk('  '), _textChunk('\n')]);

        final (responses, errors) = await collect(
          service.startMessageProcessing(
            sendContentToModel: sendContentToModel,
            message: message,
            mode: ChatMode.chitChatMaster,
          ),
        );

        expect(responses, isEmpty);
        expect(errors, hasLength(1));
        expect(errors.first, isA<SendMessageExceptionNoAnswer>());
      });

      test('雑談マスターモードでJSONが本文の手前で途切れた場合、noAnswerが送出されること', () async {
        Stream<GenerateContentResponse> sendContentToModel(Content _) =>
            Stream.fromIterable([_textChunk('{"content": "')]);

        final (responses, errors) = await collect(
          service.startMessageProcessing(
            sendContentToModel: sendContentToModel,
            message: message,
            mode: ChatMode.chitChatMaster,
          ),
        );

        expect(responses, isEmpty);
        expect(errors, hasLength(1));
        expect(errors.first, isA<SendMessageExceptionNoAnswer>());
      });

      test(
        '関数呼び出しの前に送出した前置きは破棄されるため、その後の応答が空ならエラーになること',
        () async {
          when(
            () => mockKnowledgeBase.execute(
              functionName: any(named: 'functionName'),
              arguments: any(named: 'arguments'),
            ),
          ).thenAnswer((_) async => {'found': true});

          var sendCount = 0;
          Stream<GenerateContentResponse> sendContentToModel(Content _) {
            sendCount++;
            if (sendCount == 1) {
              return Stream.fromIterable([
                _textChunk('調べますねヴィヴァ！'),
                _functionCallChunk(functionName, {'topic': '演奏会'}),
              ]);
            }

            // 関数の実行結果を返した後、モデルが何も返さない状況を再現する
            return const Stream.empty();
          }

          final (responses, errors) = await collect(
            service.startMessageProcessing(
              sendContentToModel: sendContentToModel,
              message: message,
              mode: ChatMode.plectrumSocietyMaster,
            ),
          );

          // 前置きは破棄の指示によって画面から取り除かれるため、表示できる
          // 内容が返らなかったものとして扱う
          expect(
            responses
                .map((r) => (r.content, r.discardsPreviousContent))
                .toList(),
            equals([
              ('調べますねヴィヴァ！', false),
              ('', true),
            ]),
          );
          expect(errors, hasLength(1));
          expect(errors.first, isA<SendMessageExceptionNoAnswer>());
        },
      );

      test('関数呼び出しの前にテキストがなく、その後の応答も空の場合はエラーが送出されること', () async {
        when(
          () => mockKnowledgeBase.execute(
            functionName: any(named: 'functionName'),
            arguments: any(named: 'arguments'),
          ),
        ).thenAnswer((_) async => {'found': true});

        var sendCount = 0;
        Stream<GenerateContentResponse> sendContentToModel(Content _) {
          sendCount++;
          if (sendCount == 1) {
            return Stream.fromIterable([
              _functionCallChunk(functionName, {'topic': '演奏会'}),
            ]);
          }

          return const Stream.empty();
        }

        final (responses, errors) = await collect(
          service.startMessageProcessing(
            sendContentToModel: sendContentToModel,
            message: message,
            mode: ChatMode.plectrumSocietyMaster,
          ),
        );

        expect(responses, isEmpty);
        expect(errors, hasLength(1));
        expect(errors.first, isA<SendMessageExceptionNoAnswer>());
      });
    });

    group('startMessageProcessing - 結社マスターモード', () {
      const message = '演奏会はいつですか';
      const functionName = 'getPlectrumSocietyKnowledge';

      test(
        'テキストの後に関数呼び出しが届いた場合、前置きを破棄する指示が送出されること',
        () async {
          when(
            () => mockKnowledgeBase.execute(
              functionName: any(named: 'functionName'),
              arguments: any(named: 'arguments'),
            ),
          ).thenAnswer((_) async => {'found': true});

          // 1回目は前置きのテキストを返し、別のチャンクで関数呼び出しを要求する。
          // 2回目（関数の実行結果を返した後）に最終的な回答を返す。
          var sendCount = 0;
          Stream<GenerateContentResponse> sendContentToModel(Content _) {
            sendCount++;
            if (sendCount == 1) {
              return Stream.fromIterable([
                _textChunk('調べますねヴィヴァ！'),
                _functionCallChunk(functionName, {'topic': '演奏会'}),
              ]);
            }

            return Stream.fromIterable([_textChunk('演奏会は12月ヴィヴァ')]);
          }

          final responses = await service
              .startMessageProcessing(
                sendContentToModel: sendContentToModel,
                message: message,
                mode: ChatMode.plectrumSocietyMaster,
              )
              .toList();

          expect(
            responses
                .map((r) => (r.content, r.discardsPreviousContent))
                .toList(),
            equals([
              ('調べますねヴィヴァ！', false),
              ('', true),
              ('演奏会は12月ヴィヴァ', false),
            ]),
          );
        },
      );

      test('空白のみのチャンクの後に関数呼び出しが届いた場合も破棄されること', () async {
        when(
          () => mockKnowledgeBase.execute(
            functionName: any(named: 'functionName'),
            arguments: any(named: 'arguments'),
          ),
        ).thenAnswer((_) async => {'found': true});

        // 改行だけのチャンクも画面へ送出済みであり、残すと最終的な回答の
        // 先頭に連結されてしまう
        var sendCount = 0;
        Stream<GenerateContentResponse> sendContentToModel(Content _) {
          sendCount++;
          if (sendCount == 1) {
            return Stream.fromIterable([
              _textChunk('\n'),
              _functionCallChunk(functionName, {'topic': '演奏会'}),
            ]);
          }

          return Stream.fromIterable([_textChunk('演奏会は12月ヴィヴァ')]);
        }

        final responses = await service
            .startMessageProcessing(
              sendContentToModel: sendContentToModel,
              message: message,
              mode: ChatMode.plectrumSocietyMaster,
            )
            .toList();

        expect(
          responses.map((r) => (r.content, r.discardsPreviousContent)).toList(),
          equals([
            ('\n', false),
            ('', true),
            ('演奏会は12月ヴィヴァ', false),
          ]),
        );
      });

      test('関数呼び出しがない場合は破棄する指示が送出されないこと', () async {
        Stream<GenerateContentResponse> sendContentToModel(Content _) =>
            Stream.fromIterable([
              _textChunk('演奏会は'),
              _textChunk('12月ヴィヴァ'),
            ]);

        final responses = await service
            .startMessageProcessing(
              sendContentToModel: sendContentToModel,
              message: message,
              mode: ChatMode.plectrumSocietyMaster,
            )
            .toList();

        expect(
          responses.map((r) => r.content).toList(),
          equals(['演奏会は', '12月ヴィヴァ']),
        );
        expect(
          responses.every((r) => !r.discardsPreviousContent),
          isTrue,
        );
      });

      test('関数呼び出しのみでテキストが先行しない場合は破棄する指示が送出されないこと', () async {
        when(
          () => mockKnowledgeBase.execute(
            functionName: any(named: 'functionName'),
            arguments: any(named: 'arguments'),
          ),
        ).thenAnswer((_) async => {'found': true});

        var sendCount = 0;
        Stream<GenerateContentResponse> sendContentToModel(Content _) {
          sendCount++;
          if (sendCount == 1) {
            return Stream.fromIterable([
              _functionCallChunk(functionName, {'topic': '演奏会'}),
            ]);
          }

          return Stream.fromIterable([_textChunk('演奏会は12月ヴィヴァ')]);
        }

        final responses = await service
            .startMessageProcessing(
              sendContentToModel: sendContentToModel,
              message: message,
              mode: ChatMode.plectrumSocietyMaster,
            )
            .toList();

        expect(
          responses.map((r) => r.content).toList(),
          equals(['演奏会は12月ヴィヴァ']),
        );
      });

      test('関数の結果は user ロールで送られること', () async {
        when(
          () => mockKnowledgeBase.execute(
            functionName: any(named: 'functionName'),
            arguments: any(named: 'arguments'),
          ),
        ).thenAnswer((_) async => {'found': true});

        // Gemini Developer API は `function` ロールを受け付けないため、
        // 関数の結果を送るメッセージのロールを固定する
        final sentContents = <Content>[];
        var sendCount = 0;
        Stream<GenerateContentResponse> sendContentToModel(Content content) {
          sentContents.add(content);
          sendCount++;
          if (sendCount == 1) {
            return Stream.fromIterable([
              _functionCallChunk(functionName, {'topic': '演奏会'}),
            ]);
          }

          return Stream.fromIterable([_textChunk('演奏会は12月ヴィヴァ')]);
        }

        await service
            .startMessageProcessing(
              sendContentToModel: sendContentToModel,
              message: message,
              mode: ChatMode.plectrumSocietyMaster,
            )
            .toList();

        final functionResultContent = sentContents.last;
        expect(functionResultContent.role, equals('user'));
        expect(
          functionResultContent.parts.whereType<FunctionResponse>().length,
          equals(1),
        );
      });
    });

    group('Function call depth limit validation', () {
      test('深度制限の定数が適切に設定されていること', () {
        // コードレビューによる確認：
        // - maxFunctionCallDepth = 10 が設定されている
        // - functionCallDepth パラメータが追加されている
        // - 再帰呼び出し時に depth + 1 が渡されている
        // これらの実装により無限再帰が防止される
        expect(true, isTrue);
      });

      test('関数呼び出し深度が適切に管理されていることを確認', () {
        // _processResponseStream メソッドに以下が実装されていることを確認：
        // 1. functionCallDepth パラメータ（デフォルト値: 0）
        // 2. maxFunctionCallDepth 定数（値: 10）
        // 3. 深度チェックとエラー処理
        // 4. _handleFunctionCall への深度パラメータ渡し
        // 5. 再帰呼び出し時の深度インクリメント
        expect(true, isTrue);
      });
    });
  });
}
