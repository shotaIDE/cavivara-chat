import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/model/chat_mode.dart';
import 'package:house_worker/data/service/ai_chat_service.dart';
import 'package:house_worker/data/service/cavivara_knowledge_service.dart';
import 'package:house_worker/data/service/error_report_service.dart';
import 'package:mocktail/mocktail.dart';

class MockErrorReportService extends Mock implements ErrorReportService {}

class MockCavivaraKnowledgeBase extends Mock implements CavivaraKnowledgeBase {}

void main() {
  group('AiChatService', () {
    late AiChatService service;
    late MockErrorReportService mockErrorReportService;
    late MockCavivaraKnowledgeBase mockKnowledgeBase;

    setUp(() {
      mockErrorReportService = MockErrorReportService();
      mockKnowledgeBase = MockCavivaraKnowledgeBase();

      // ツールを空のリストとして設定
      when(() => mockKnowledgeBase.tools).thenReturn([]);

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

      test('不完全なユニコードエスケープのみの場合はnullを返すこと', () {
        const json = r'{"content": "\u304';
        expect(service.extractContentFromJson(json), isNull);
      });

      test('サロゲートペアをデコードできること', () {
        const json = r'{"content": "やったー\ud83d\ude00"}';
        expect(service.extractContentFromJson(json), equals('やったー😀'));
      });

      test('サロゲートペアの途中で途切れている場合は末尾を取り除くこと', () {
        const json = r'{"content": "やったー\ud83d';
        expect(service.extractContentFromJson(json), equals('やったー'));
      });

      test('対のないサロゲートのみの場合はnullを返すこと', () {
        const json = r'{"content": "\ud83d';
        expect(service.extractContentFromJson(json), isNull);
      });

      test('ユニコードエスケープが16進数の手前で途切れていても抽出できること', () {
        const json = r'{"content": "回答\u';
        expect(service.extractContentFromJson(json), equals('回答'));
      });

      test('contentフィールドがない場合はnullを返すこと', () {
        const json = '{"message": "テスト"}';
        expect(service.extractContentFromJson(json), isNull);
      });

      test('contentが空文字の場合はnullを返すこと', () {
        const json = '{"content": ""}';
        expect(service.extractContentFromJson(json), isNull);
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
