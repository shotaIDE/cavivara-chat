import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:house_worker/data/model/ai_answer_caution.dart';
import 'package:house_worker/data/model/ai_response.dart';
import 'package:house_worker/data/model/app_badge.dart';
import 'package:house_worker/data/model/cavivara_profile.dart';
import 'package:house_worker/data/model/chat_message.dart';
import 'package:house_worker/data/model/chat_mode.dart';
import 'package:house_worker/data/model/earned_badge.dart';
import 'package:house_worker/data/model/initial_chat_suggestions_config.dart';
import 'package:house_worker/data/model/preference_key.dart';
import 'package:house_worker/data/model/send_message_exception.dart';
import 'package:house_worker/data/model/year_end_event_stage.dart';
import 'package:house_worker/data/repository/earned_badges_repository.dart';
import 'package:house_worker/data/repository/viva_point_repository.dart';
import 'package:house_worker/data/service/ai_chat_service.dart';
import 'package:house_worker/data/service/cavivara_profile_service.dart';
import 'package:house_worker/data/service/initial_chat_suggestions_config_service.dart';
import 'package:house_worker/data/service/preference_service.dart';
import 'package:house_worker/data/service/remote_config_service.dart';
import 'package:house_worker/data/service/user_database_service.dart';
import 'package:house_worker/ui/component/heads_up_notification_presenter.dart';
import 'package:house_worker/ui/feature/home/home_presenter.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../../data/service/user_database_service_fake.dart';

class MockAiChatService extends Mock implements AiChatService {}

class MockPreferenceService extends Mock implements PreferenceService {}

/// ユーザーの情報の蓄積先。
///
/// Firestore は Firebase の初期化を必要とするため、単体テストでは記憶上の偽物に
/// 差し替える。テストごとに作り直す。
late UserDatabaseServiceFake userDatabaseService;

void main() {
  setUp(() {
    userDatabaseService = UserDatabaseServiceFake();
  });

  setUpAll(() {
    // Register fallback values for mocktail matchers
    registerFallbackValue(PreferenceKey.skipClearChatConfirmation);
    registerFallbackValue(ChatMode.chitChatMaster);
  });

  group('Home Presenter - Chat Messages', () {
    late MockAiChatService mockAiChatService;
    late MockPreferenceService mockPreferenceService;
    late ProviderContainer container;

    setUp(() {
      mockAiChatService = MockAiChatService();
      mockPreferenceService = MockPreferenceService();

      // モックの設定 - VivaPointRepository用
      when(
        () => mockPreferenceService.getInt(any()),
      ).thenAnswer((_) async => 0);
      when(
        () => mockPreferenceService.setInt(any(), value: any(named: 'value')),
      ).thenAnswer((_) async {});

      // HasEverSentMessageRepository用のモック
      when(
        () => mockPreferenceService.getBool(any()),
      ).thenAnswer((_) async => false);
      when(
        () => mockPreferenceService.setBool(
          any(),
          value: any(named: 'value'),
        ),
      ).thenAnswer((_) async {});

      // ChatModeSelectionRepository用のモック（未設定時は自動選択扱い）
      when(
        () => mockPreferenceService.getString(any()),
      ).thenAnswer((_) async => null);

      // テスト用のカヴィヴァラプロフィールを作成
      const testCavivaraProfile = CavivaraProfile(
        displayName: 'テストカヴィヴァラ',
        title: 'テスト用',
        description: 'テスト用のカヴィヴァラです',
        iconPath: 'test_icon.png',
        aiPrompt: 'You are a helpful assistant.',
        tags: ['test'],
      );

      container = ProviderContainer(
        overrides: [
          userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
          aiChatServiceProvider.overrideWith((ref) => mockAiChatService),
          preferenceServiceProvider.overrideWith(
            (ref) => mockPreferenceService,
          ),
          cavivaraProfileProvider.overrideWith(
            (ref) => testCavivaraProfile,
          ),
          // 送信完了後に年末年始イベントの開催状況を参照する。Remote Config は
          // Firebase の初期化を必要とするため、未設定として値を上書きする。
          yearEndEventStage2026To2027Provider.overrideWith((_) => null),
        ],
      );
    });

    tearDown(() {
      container.dispose();
    });

    group('chatMessagesProvider', () {
      test('初期状態では空のメッセージリストが返されること', () {
        final messages = container.read(chatMessagesProvider);

        expect(messages, isEmpty);
      });
    });

    group('sendMessage', () {
      test('メッセージ送信に成功した場合、メッセージリストが更新されること', () async {
        const messageText = 'テストメッセージ';

        // AI サービスのモック設定
        when(
          () => mockAiChatService.sendMessageStream(
            messageText,
            systemPrompt: any<String>(named: 'systemPrompt'),
            mode: any(named: 'mode'),
            conversationHistory: any<List<ChatMessage>?>(
              named: 'conversationHistory',
            ),
          ),
        ).thenAnswer(
          (_) => Stream.value(
            const AiResponse(content: 'AIからの返信'),
          ),
        );

        final notifier = container.read(chatMessagesProvider.notifier);

        // メッセージ送信
        await notifier.sendMessage(messageText);

        final messages = container.read(chatMessagesProvider);

        // ユーザーメッセージとAIメッセージが追加されていることを確認
        expect(messages, hasLength(2));
        expect(messages[0].content, equals(messageText));
        expect(messages[0].sender, equals(const ChatMessageSender.user()));
        expect(messages[1].content, equals('AIからの返信'));
        expect(messages[1].sender, equals(const ChatMessageSender.ai()));
      });

      test(
        'AI サービス呼び出し時に適切なパラメーターが渡されること',
        () async {
          const messageText = 'テストメッセージ';

          when(
            () => mockAiChatService.sendMessageStream(
              messageText,
              systemPrompt: any<String>(named: 'systemPrompt'),
              mode: any(named: 'mode'),
              conversationHistory: any<List<ChatMessage>?>(
                named: 'conversationHistory',
              ),
            ),
          ).thenAnswer(
            (_) => Stream.value(
              const AiResponse(content: 'AIからの返信'),
            ),
          );

          final notifier = container.read(chatMessagesProvider.notifier);
          await notifier.sendMessage(messageText);

          // AI サービスが適切なパラメーターで呼び出されたことを確認
          verify(
            () => mockAiChatService.sendMessageStream(
              messageText,
              systemPrompt: any<String>(named: 'systemPrompt'),
              mode: any(named: 'mode'),
              conversationHistory: any<List<ChatMessage>?>(
                named: 'conversationHistory',
              ),
            ),
          ).called(1);
        },
      );

      test('会話履歴に送信中のメッセージが含まれないこと', () async {
        const firstMessageText = '最初のメッセージ';
        const secondMessageText = '2通目のメッセージ';
        const aiReplyText = 'AIからの返信';

        when(
          () => mockAiChatService.sendMessageStream(
            any(),
            systemPrompt: any<String>(named: 'systemPrompt'),
            mode: any(named: 'mode'),
            conversationHistory: any<List<ChatMessage>?>(
              named: 'conversationHistory',
            ),
          ),
        ).thenAnswer(
          (_) => Stream.value(
            const AiResponse(content: aiReplyText),
          ),
        );

        final notifier = container.read(chatMessagesProvider.notifier);
        await notifier.sendMessage(firstMessageText);
        await notifier.sendMessage(secondMessageText);

        final capturedHistories = verify(
          () => mockAiChatService.sendMessageStream(
            any(),
            systemPrompt: any<String>(named: 'systemPrompt'),
            mode: any(named: 'mode'),
            conversationHistory: captureAny<List<ChatMessage>?>(
              named: 'conversationHistory',
            ),
          ),
        ).captured;

        // 1通目の送信時点では、まだ会話履歴がない
        expect(capturedHistories[0], isEmpty);

        // 2通目の送信時点では、1通目のやり取りだけが会話履歴に含まれる
        final secondHistory = capturedHistories[1]! as List<ChatMessage>;
        expect(
          secondHistory.map((message) => message.content),
          equals([firstMessageText, aiReplyText]),
        );
      });

      test(
        '雑談を示唆する文言の場合、雑談マスターモードで呼び出されること',
        () async {
          const messageText = '今日はいい天気だね';

          when(
            () => mockAiChatService.sendMessageStream(
              messageText,
              systemPrompt: any<String>(named: 'systemPrompt'),
              mode: any(named: 'mode'),
              conversationHistory: any<List<ChatMessage>?>(
                named: 'conversationHistory',
              ),
            ),
          ).thenAnswer(
            (_) => Stream.value(
              const AiResponse(content: 'AIからの返信'),
            ),
          );

          final notifier = container.read(chatMessagesProvider.notifier);
          await notifier.sendMessage(messageText);

          verify(
            () => mockAiChatService.sendMessageStream(
              messageText,
              systemPrompt: any<String>(named: 'systemPrompt'),
              mode: ChatMode.chitChatMaster,
              conversationHistory: any<List<ChatMessage>?>(
                named: 'conversationHistory',
              ),
            ),
          ).called(1);
        },
      );

      test(
        '結社の知識に関連する文言の場合、結社マスターモードで呼び出されること',
        () async {
          // 組み込みデフォルト設定の知識に含まれるキーワードを使う。
          // 演奏会などの更新頻度が高い情報は Remote Config で管理するため、
          // アプリに埋め込まれた設定には含まれない。
          const messageText = '結社の給料はいくらですか？';

          when(
            () => mockAiChatService.sendMessageStream(
              messageText,
              systemPrompt: any<String>(named: 'systemPrompt'),
              mode: any(named: 'mode'),
              conversationHistory: any<List<ChatMessage>?>(
                named: 'conversationHistory',
              ),
            ),
          ).thenAnswer(
            (_) => Stream.value(
              const AiResponse(content: 'AIからの返信'),
            ),
          );

          final notifier = container.read(chatMessagesProvider.notifier);
          await notifier.sendMessage(messageText);

          verify(
            () => mockAiChatService.sendMessageStream(
              messageText,
              systemPrompt: any<String>(named: 'systemPrompt'),
              mode: ChatMode.plectrumSocietyMaster,
              conversationHistory: any<List<ChatMessage>?>(
                named: 'conversationHistory',
              ),
            ),
          ).called(1);
        },
      );

      test(
        '自動選択モードでは、会話中の2通目以降は初回の判定結果が使われ続けること',
        () async {
          const firstMessage = '結社の給料はいくらですか？';
          const secondMessage = '今日はいい天気だね';

          when(
            () => mockAiChatService.sendMessageStream(
              any<String>(),
              systemPrompt: any<String>(named: 'systemPrompt'),
              mode: any(named: 'mode'),
              conversationHistory: any<List<ChatMessage>?>(
                named: 'conversationHistory',
              ),
            ),
          ).thenAnswer(
            (_) => Stream.value(
              const AiResponse(content: 'AIからの返信'),
            ),
          );

          final notifier = container.read(chatMessagesProvider.notifier);
          await notifier.sendMessage(firstMessage);
          await notifier.sendMessage(secondMessage);

          // 2通目は雑談を示唆する文言だが、初回に判定した結社マスターモードが
          // 維持されること
          verify(
            () => mockAiChatService.sendMessageStream(
              secondMessage,
              systemPrompt: any<String>(named: 'systemPrompt'),
              mode: ChatMode.plectrumSocietyMaster,
              conversationHistory: any<List<ChatMessage>?>(
                named: 'conversationHistory',
              ),
            ),
          ).called(1);
        },
      );

      test('メッセージ送信エラー時に適切に処理されること', () async {
        const messageText = 'エラーテスト';

        when(
          () => mockAiChatService.sendMessageStream(
            messageText,
            systemPrompt: any<String>(named: 'systemPrompt'),
            mode: any(named: 'mode'),
            conversationHistory: any<List<ChatMessage>?>(
              named: 'conversationHistory',
            ),
          ),
        ).thenThrow(
          const SendMessageException.uncategorized(
            message: 'AI service error',
          ),
        );

        final notifier = container.read(chatMessagesProvider.notifier);

        // エラーが発生してもメッセージリストが破綻しないことを確認
        await notifier.sendMessage(messageText);

        final messages = container.read(chatMessagesProvider);

        // ユーザーメッセージとエラーメッセージが追加されていることを確認
        expect(messages, hasLength(2));
        expect(messages[0].content, equals(messageText));
        expect(messages[0].sender, equals(const ChatMessageSender.user()));
        expect(messages[1].content, contains('原因不明のエラーが発生しました'));
        expect(messages[1].sender, equals(const ChatMessageSender.app()));
      });

      test('表示できる回答が返らなかった場合、考えすぎた旨のメッセージが表示されること', () async {
        const messageText = '長く考えさせる質問';

        when(
          () => mockAiChatService.sendMessageStream(
            messageText,
            systemPrompt: any<String>(named: 'systemPrompt'),
            mode: any(named: 'mode'),
            conversationHistory: any<List<ChatMessage>?>(
              named: 'conversationHistory',
            ),
          ),
        ).thenAnswer(
          (_) => Stream.error(const SendMessageException.noAnswer()),
        );

        final notifier = container.read(chatMessagesProvider.notifier);
        await notifier.sendMessage(messageText);

        final messages = container.read(chatMessagesProvider);

        expect(messages, hasLength(2));
        expect(messages[1].content, contains('考えすぎて'));
        expect(messages[1].content, isNot(contains('原因不明のエラー')));
        expect(messages[1].sender, equals(const ChatMessageSender.app()));
      });

      test('ストリーミングレスポンスが部分的に更新されること', () async {
        const messageText = 'ストリーミングテスト';

        // ストリーミングレスポンスのモック設定
        when(
          () => mockAiChatService.sendMessageStream(
            messageText,
            systemPrompt: any<String>(named: 'systemPrompt'),
            mode: any(named: 'mode'),
            conversationHistory: any<List<ChatMessage>?>(
              named: 'conversationHistory',
            ),
          ),
        ).thenAnswer(
          (_) => Stream.fromIterable([
            const AiResponse(content: 'AI'),
            const AiResponse(content: ' から'),
            const AiResponse(content: 'の返信'),
          ]),
        );

        final notifier = container.read(chatMessagesProvider.notifier);
        await notifier.sendMessage(messageText);

        final messages = container.read(chatMessagesProvider);

        // 最終的にストリーミングが完了したメッセージが保存されることを確認
        expect(messages, hasLength(2));
        expect(messages[1].content, equals('AI からの返信'));
        expect(messages[1].sender, equals(const ChatMessageSender.ai()));
      });

      test('返答テキストの破棄を指示された場合、それまでの内容が残らないこと', () async {
        const messageText = '結社の演奏会はいつですか';

        // 関数呼び出しの前に前置きが届き、破棄を指示されるケースを再現する
        when(
          () => mockAiChatService.sendMessageStream(
            messageText,
            systemPrompt: any<String>(named: 'systemPrompt'),
            mode: any(named: 'mode'),
            conversationHistory: any<List<ChatMessage>?>(
              named: 'conversationHistory',
            ),
          ),
        ).thenAnswer(
          (_) => Stream.fromIterable([
            const AiResponse(content: '調べますねヴィヴァ！'),
            const AiResponse(content: '', discardsPreviousContent: true),
            const AiResponse(content: '演奏会は'),
            const AiResponse(content: '12月ヴィヴァ'),
          ]),
        );

        final notifier = container.read(chatMessagesProvider.notifier);
        await notifier.sendMessage(messageText);

        final messages = container.read(chatMessagesProvider);

        expect(messages, hasLength(2));
        expect(messages[1].content, equals('演奏会は12月ヴィヴァ'));
      });
    });

    group('clearMessages', () {
      test('メッセージがクリアされること', () async {
        // AI サービスのモック設定
        when(
          () => mockAiChatService.sendMessageStream(
            any<String>(),
            systemPrompt: any<String>(named: 'systemPrompt'),
            mode: any(named: 'mode'),
            conversationHistory: any<List<ChatMessage>?>(
              named: 'conversationHistory',
            ),
          ),
        ).thenAnswer(
          (_) => Stream.value(
            const AiResponse(content: 'AIからの返信'),
          ),
        );

        // メッセージを追加
        final notifier = container.read(chatMessagesProvider.notifier);
        await notifier.sendMessage('メッセージ1');

        expect(container.read(chatMessagesProvider), hasLength(2));

        // メッセージをクリア
        notifier.clearMessages();

        expect(container.read(chatMessagesProvider), isEmpty);
      });
    });
  });

  group('Home Presenter - Suggested Replies', () {
    late ProviderContainer container;

    setUp(() {
      container = ProviderContainer(
        overrides: [
          userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
        ],
      );
    });

    tearDown(() {
      container.dispose();
    });

    group('suggestedRepliesProvider', () {
      test('初期状態では空のサジェストリストが返されること', () {
        final suggestions = container.read(suggestedRepliesProvider);

        expect(suggestions, isEmpty);
      });

      test('save メソッドでサジェストを保存できること', () {
        final testSuggestions = ['質問1', '質問2', '質問3'];

        container.read(suggestedRepliesProvider.notifier).save(testSuggestions);

        final suggestions = container.read(suggestedRepliesProvider);

        expect(suggestions, equals(testSuggestions));
      });

      test('clear メソッドでサジェストをクリアできること', () {
        final testSuggestions = ['質問1', '質問2', '質問3'];

        container.read(suggestedRepliesProvider.notifier).save(testSuggestions);

        // 保存されていることを確認
        expect(
          container.read(suggestedRepliesProvider),
          equals(testSuggestions),
        );

        // クリア
        container.read(suggestedRepliesProvider.notifier).clear();

        final suggestions = container.read(suggestedRepliesProvider);

        expect(suggestions, isEmpty);
      });

      test('空のリストを保存できること', () {
        final testSuggestions = ['質問1', '質問2'];

        final notifier = container.read(suggestedRepliesProvider.notifier)
          ..save(testSuggestions);

        // 最初にサジェストを保存されていることを確認
        expect(
          container.read(suggestedRepliesProvider),
          equals(testSuggestions),
        );

        // 空のリストで上書き
        notifier.save([]);

        final suggestions = container.read(suggestedRepliesProvider);

        expect(suggestions, isEmpty);
      });
    });

    group('sendMessage - サジェスト管理', () {
      late MockAiChatService mockAiChatService;
      late MockPreferenceService mockPreferenceService;
      late ProviderContainer container;

      setUp(() {
        mockAiChatService = MockAiChatService();
        mockPreferenceService = MockPreferenceService();

        // モックの設定
        when(
          () => mockPreferenceService.getInt(any()),
        ).thenAnswer((_) async => 0);
        when(
          () => mockPreferenceService.setInt(
            any(),
            value: any(named: 'value'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => mockPreferenceService.getBool(any()),
        ).thenAnswer((_) async => false);
        when(
          () => mockPreferenceService.setBool(
            any(),
            value: any(named: 'value'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => mockPreferenceService.getString(any()),
        ).thenAnswer((_) async => null);

        container = ProviderContainer(
          overrides: [
            userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
            aiChatServiceProvider.overrideWith((ref) => mockAiChatService),
            preferenceServiceProvider.overrideWith(
              (ref) => mockPreferenceService,
            ),
            cavivaraProfileProvider.overrideWith(
              (ref) => const CavivaraProfile(
                displayName: 'テストカヴィヴァラ',
                title: 'テスト用',
                description: 'テスト用のカヴィヴァラです',
                iconPath: 'test_icon.png',
                aiPrompt: 'You are a helpful assistant.',
                tags: ['test'],
              ),
            ),
          ],
        );
      });

      tearDown(() {
        container.dispose();
      });

      test('メッセージ送信開始時に既存のサジェストがクリアされること', () async {
        final testSuggestions = ['質問1', '質問2', '質問3'];

        // 事前にサジェストを保存
        container.read(suggestedRepliesProvider.notifier).save(testSuggestions);

        // サジェストが保存されていることを確認
        expect(
          container.read(suggestedRepliesProvider),
          equals(testSuggestions),
        );

        // AIサービスのモック設定
        when(
          () => mockAiChatService.sendMessageStream(
            any<String>(),
            systemPrompt: any<String>(named: 'systemPrompt'),
            mode: any(named: 'mode'),
            conversationHistory: any<List<ChatMessage>?>(
              named: 'conversationHistory',
            ),
          ),
        ).thenAnswer(
          (_) => Stream.value(
            const AiResponse(content: 'AIからの返信'),
          ),
        );

        // メッセージ送信
        final notifier = container.read(chatMessagesProvider.notifier);
        await notifier.sendMessage('テストメッセージ');

        // サジェストがクリアされていることを確認
        final suggestions = container.read(suggestedRepliesProvider);
        expect(suggestions, isEmpty);
      });

      test('AIからサジェスト付きレスポンスを受信した場合、サジェストが保存されること', () async {
        const messageText = 'テストメッセージ';
        final testSuggestions = ['次の質問1', '次の質問2', '次の質問3'];

        // AIサービスのモック設定
        when(
          () => mockAiChatService.sendMessageStream(
            messageText,
            systemPrompt: any<String>(named: 'systemPrompt'),
            mode: any(named: 'mode'),
            conversationHistory: any<List<ChatMessage>?>(
              named: 'conversationHistory',
            ),
          ),
        ).thenAnswer(
          (_) => Stream.value(
            AiResponse(
              content: 'AIからの返信',
              suggestedReplies: testSuggestions,
            ),
          ),
        );

        // メッセージ送信
        final notifier = container.read(chatMessagesProvider.notifier);
        await notifier.sendMessage(messageText);

        // サジェストが保存されていることを確認
        final suggestions = container.read(suggestedRepliesProvider);
        expect(suggestions, equals(testSuggestions));
      });

      test('AIからサジェストなしレスポンスを受信した場合、サジェストは空のままであること', () async {
        const messageText = 'テストメッセージ';

        // AIサービスのモック設定（サジェストなし）
        when(
          () => mockAiChatService.sendMessageStream(
            messageText,
            systemPrompt: any<String>(named: 'systemPrompt'),
            mode: any(named: 'mode'),
            conversationHistory: any<List<ChatMessage>?>(
              named: 'conversationHistory',
            ),
          ),
        ).thenAnswer(
          (_) => Stream.value(
            const AiResponse(content: 'AIからの返信'),
          ),
        );

        // メッセージ送信
        final notifier = container.read(chatMessagesProvider.notifier);
        await notifier.sendMessage(messageText);

        // サジェストが空であることを確認
        final suggestions = container.read(suggestedRepliesProvider);
        expect(suggestions, isEmpty);
      });

      test('ストリーミング中に複数のサジェストを受信した場合、最後のサジェストが保存されること', () async {
        const messageText = 'テストメッセージ';

        // ストリーミングレスポンスのモック設定
        when(
          () => mockAiChatService.sendMessageStream(
            messageText,
            systemPrompt: any<String>(named: 'systemPrompt'),
            mode: any(named: 'mode'),
            conversationHistory: any<List<ChatMessage>?>(
              named: 'conversationHistory',
            ),
          ),
        ).thenAnswer(
          (_) => Stream.fromIterable([
            const AiResponse(
              content: 'AI',
              suggestedReplies: ['質問A', '質問B'],
            ),
            const AiResponse(
              content: ' から',
              suggestedReplies: ['質問C', '質問D'],
            ),
            const AiResponse(
              content: 'の返信',
              suggestedReplies: ['最終質問1', '最終質問2', '最終質問3'],
            ),
          ]),
        );

        // メッセージ送信
        final notifier = container.read(chatMessagesProvider.notifier);
        await notifier.sendMessage(messageText);

        // 最後のサジェストが保存されていることを確認
        final suggestions = container.read(suggestedRepliesProvider);
        expect(suggestions, equals(['最終質問1', '最終質問2', '最終質問3']));
      });

      test('チャットクリア時にサジェストもクリアされること', () {
        final testSuggestions = ['質問1', '質問2', '質問3'];

        // サジェストを保存
        container.read(suggestedRepliesProvider.notifier).save(testSuggestions);

        // サジェストが保存されていることを確認
        expect(
          container.read(suggestedRepliesProvider),
          equals(testSuggestions),
        );

        // チャットをクリア
        container.read(chatMessagesProvider.notifier).clearMessages();

        // サジェストがクリアされていることを確認
        final suggestions = container.read(suggestedRepliesProvider);
        expect(suggestions, isEmpty);
      });
    });
  });

  group('Home Presenter - Initial Chat Suggestions', () {
    /// サジェストの設定を差し替えたコンテナーを生成する
    ProviderContainer createContainer(InitialChatSuggestionsConfig config) {
      final container = ProviderContainer(
        overrides: [
          userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
          initialChatSuggestionsConfigProvider.overrideWithValue(config),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    /// 指定された件数のサジェストを組み立てる
    List<InitialChatSuggestion> buildSuggestions(int count) {
      return List.generate(
        count,
        (index) => InitialChatSuggestion(label: 'サジェスト$index'),
      );
    }

    test('表示件数の分だけ候補から選ばれること', () {
      final container = createContainer(
        InitialChatSuggestionsConfig(
          schemaVersion: 1,
          suggestions: buildSuggestions(10),
        ),
      );

      final suggestions = container.read(initialChatSuggestionsProvider);

      expect(suggestions.length, equals(3));
      // 同じサジェストが重複して選ばれないこと
      expect(
        suggestions.map((suggestion) => suggestion.label).toSet().length,
        equals(3),
      );
    });

    test('候補が表示件数に満たない場合は候補すべてが返されること', () {
      final container = createContainer(
        InitialChatSuggestionsConfig(
          schemaVersion: 1,
          suggestions: buildSuggestions(2),
        ),
      );

      expect(container.read(initialChatSuggestionsProvider).length, equals(2));
    });

    test('候補が空の場合は空のリストが返されること', () {
      final container = createContainer(
        const InitialChatSuggestionsConfig(schemaVersion: 1),
      );

      expect(container.read(initialChatSuggestionsProvider), isEmpty);
    });

    test('繰り返し読み出しても同じ並びが返されること', () {
      final container = createContainer(
        InitialChatSuggestionsConfig(
          schemaVersion: 1,
          suggestions: buildSuggestions(20),
        ),
      );

      expect(
        container.read(initialChatSuggestionsProvider),
        equals(container.read(initialChatSuggestionsProvider)),
      );
    });
  });

  group('Home Presenter - AwardFirstLaunchBadge', () {
    late ProviderContainer container;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      container = ProviderContainer(
        overrides: [
          userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
        ],
      );
    });

    tearDown(() {
      container.dispose();
    });

    group('awardFirstLaunchBadgeProvider', () {
      test('初回起動バッジが未付与の場合、バッジを付与して返すこと', () async {
        final earnedBadge = await container.read(
          awardFirstLaunchBadgeProvider.future,
        );

        expect(earnedBadge, isNotNull);
        expect(earnedBadge!.badge, AppBadge.firstLaunch);
      });

      test('初回起動バッジが未付与の場合、リポジトリに追加されること', () async {
        await container.read(awardFirstLaunchBadgeProvider.future);

        final badges = await container.read(
          earnedBadgesRepositoryProvider.future,
        );
        expect(badges.length, 1);
        expect(badges.first.badge, AppBadge.firstLaunch);
      });

      test('初回起動バッジがすでに付与済みの場合、null を返すこと', () async {
        // 事前にバッジを追加
        final badge = EarnedBadge(
          badge: AppBadge.firstLaunch,
          earnedAt: DateTime(2026, 6, 27, 12),
        );
        await container
            .read(earnedBadgesRepositoryProvider.notifier)
            .add(
              badge,
            );

        // 別のコンテナで確認（同一コンテナではキャッシュされるため）
        final container2 = ProviderContainer(
          overrides: [
            userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
          ],
        );
        addTearDown(container2.dispose);

        final earnedBadge = await container2.read(
          awardFirstLaunchBadgeProvider.future,
        );

        expect(earnedBadge, isNull);
      });

      test('初回起動バッジがすでに付与済みの場合、リポジトリへの追加が行われないこと', () async {
        // 事前にバッジを追加
        final badge = EarnedBadge(
          badge: AppBadge.firstLaunch,
          earnedAt: DateTime(2026, 6, 27, 12),
        );
        await container
            .read(earnedBadgesRepositoryProvider.notifier)
            .add(
              badge,
            );

        // 別のコンテナで awardFirstLaunchBadgeProvider を呼び出す
        final container2 = ProviderContainer(
          overrides: [
            userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
          ],
        );
        addTearDown(container2.dispose);

        await container2.read(awardFirstLaunchBadgeProvider.future);

        final badges = await container2.read(
          earnedBadgesRepositoryProvider.future,
        );
        // 重複追加されず、元の1件のみ
        expect(badges.length, 1);
      });
    });
  });

  group('Home Presenter - Current Ai Answer Caution', () {
    late MockAiChatService mockAiChatService;
    late ProviderContainer container;

    setUp(() {
      mockAiChatService = MockAiChatService();

      container = ProviderContainer(
        overrides: [
          userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
          aiChatServiceProvider.overrideWith((ref) => mockAiChatService),
          cavivaraProfileProvider.overrideWith(
            (ref) => const CavivaraProfile(
              displayName: 'テストカヴィヴァラ',
              title: 'テスト用',
              description: 'テスト用のカヴィヴァラです',
              iconPath: 'test_icon.png',
              aiPrompt: 'You are a helpful assistant.',
              tags: ['test'],
            ),
          ),
        ],
      );
    });

    tearDown(() {
      container.dispose();
    });

    test('同じ会話の中では常に同じ注意書きが返されること', () {
      final caution = container.read(currentAiAnswerCautionProvider);

      for (var i = 0; i < 10; i++) {
        expect(container.read(currentAiAnswerCautionProvider), equals(caution));
      }
    });

    test('チャットクリア時に注意書きが選び直されること', () {
      // 選び直しは無作為であり、同じ注意書きが続けて選ばれることもあるため、
      // クリアを繰り返して複数種類が現れることで選び直しを確認する。
      final selectedCautions = <AiAnswerCaution>{
        container.read(currentAiAnswerCautionProvider),
      };

      for (var i = 0; i < 50; i++) {
        container.read(chatMessagesProvider.notifier).clearMessages();
        selectedCautions.add(container.read(currentAiAnswerCautionProvider));
      }

      expect(selectedCautions.length, greaterThan(1));
    });
  });

  group('Home Presenter - Daily Login Bonus', () {
    /// Remote Config は Firebase の初期化を必要とするため、単体テストでは
    /// 値を上書きする。
    ProviderContainer createContainer({required bool isYearEndEvent}) {
      return ProviderContainer(
        overrides: [
          userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
          yearEndEventStage2026To2027Provider.overrideWith(
            (_) => isYearEndEvent ? YearEndEventStage.yearEnd : null,
          ),
        ],
      );
    }

    /// ログインボーナスの付与は非同期に進むため、通知が表示されるまで
    /// イベントループを回して待つ。
    Future<void> waitForNotification(ProviderContainer container) async {
      for (var i = 0; i < 200; i++) {
        final isShown = container
            .read(headsUpNotificationProvider)
            .maybeWhen(dailyLoginBonus: (_, _) => true, orElse: () => false);
        if (isShown) {
          return;
        }
        await Future<void>.delayed(Duration.zero);
      }
    }

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
    });

    test('イベント期間外は1VPであること', () {
      final container = createContainer(isYearEndEvent: false);
      addTearDown(container.dispose);

      expect(container.read(dailyLoginBonusVPProvider), 1);
    });

    test('イベント期間中は2VPであること', () {
      final container = createContainer(isYearEndEvent: true);
      addTearDown(container.dispose);

      expect(container.read(dailyLoginBonusVPProvider), 2);
    });

    test('イベント期間外は1VPが付与され、通常の通知が表示されること', () async {
      final container = createContainer(isYearEndEvent: false);
      addTearDown(container.dispose);

      // ヘッズアップ通知のプロバイダーは自動破棄される。監視していないと、
      // 付与処理が設定した状態が読み取りより前に失われてしまうため、先に監視を
      // 開始して生存させる。
      container
        ..listen(headsUpNotificationProvider, (_, _) {})
        ..listen(awardDailyLoginBonusProvider, (_, _) {});
      await waitForNotification(container);

      expect(await container.read(vivaPointRepositoryProvider.future), 1);
      expect(
        container
            .read(headsUpNotificationProvider)
            .maybeWhen(
              dailyLoginBonus: (earnedVP, isYearEndEvent) => (
                earnedVP,
                isYearEndEvent,
              ),
              orElse: () => null,
            ),
        (1, false),
      );
    });

    test('イベント期間中は2VPが付与され、年越しボーナスの通知が表示されること', () async {
      final container = createContainer(isYearEndEvent: true);
      addTearDown(container.dispose);

      // ヘッズアップ通知のプロバイダーは自動破棄される。監視していないと、
      // 付与処理が設定した状態が読み取りより前に失われてしまうため、先に監視を
      // 開始して生存させる。
      container
        ..listen(headsUpNotificationProvider, (_, _) {})
        ..listen(awardDailyLoginBonusProvider, (_, _) {});
      await waitForNotification(container);

      expect(await container.read(vivaPointRepositoryProvider.future), 2);
      expect(
        container
            .read(headsUpNotificationProvider)
            .maybeWhen(
              dailyLoginBonus: (earnedVP, isYearEndEvent) => (
                earnedVP,
                isYearEndEvent,
              ),
              orElse: () => null,
            ),
        (2, true),
      );
    });
  });

  group('Home Presenter - 年末年始イベントのバッジ付与', () {
    late MockAiChatService mockAiChatService;
    late ProviderContainer container;

    /// 付与は待ち受けずに進むため、バッジが保存されるまでイベントループを回す。
    Future<void> waitForBadge(AppBadge badge) async {
      for (var i = 0; i < 200; i++) {
        final badges = container.read(earnedBadgesRepositoryProvider).value;
        if (badges != null &&
            badges.any((earnedBadge) => earnedBadge.badge == badge)) {
          return;
        }
        await Future<void>.delayed(Duration.zero);
      }
    }

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();

      mockAiChatService = MockAiChatService();

      container =
          ProviderContainer(
              overrides: [
                userDatabaseServiceProvider.overrideWithValue(
                  userDatabaseService,
                ),
                aiChatServiceProvider.overrideWith((ref) => mockAiChatService),
                cavivaraProfileProvider.overrideWith(
                  (ref) => const CavivaraProfile(
                    displayName: 'テストカヴィヴァラ',
                    title: 'テスト用',
                    description: 'テスト用のカヴィヴァラです',
                    iconPath: 'test_icon.png',
                    aiPrompt: 'You are a helpful assistant.',
                    tags: ['test'],
                  ),
                ),
                yearEndEventStage2026To2027Provider.overrideWith(
                  (_) => YearEndEventStage.yearEnd,
                ),
              ],
            )
            // 付与結果を読み取る前にプロバイダーが破棄されないよう、監視しておく。
            ..listen(earnedBadgesRepositoryProvider, (_, _) {});
    });

    tearDown(() {
      container.dispose();
    });

    test('開催中にメッセージを送信するとバッジとVPが付与されること', () async {
      when(
        () => mockAiChatService.sendMessageStream(
          any(),
          systemPrompt: any<String>(named: 'systemPrompt'),
          mode: any(named: 'mode'),
          conversationHistory: any<List<ChatMessage>?>(
            named: 'conversationHistory',
          ),
        ),
      ).thenAnswer(
        (_) => Stream.value(const AiResponse(content: 'AIからの返信')),
      );

      await container
          .read(chatMessagesProvider.notifier)
          .sendMessage('こんにちはヴィヴァ');
      await waitForBadge(AppBadge.yearEnd2026);

      final badges = await container.read(
        earnedBadgesRepositoryProvider.future,
      );

      expect(
        badges.map((earnedBadge) => earnedBadge.badge),
        contains(AppBadge.yearEnd2026),
      );
    });

    test('応答が失敗してもバッジが付与されること', () async {
      // 獲得条件は期間中に1通送信することであり、応答側の障害で報酬を
      // 取り逃してはならない。
      when(
        () => mockAiChatService.sendMessageStream(
          any(),
          systemPrompt: any<String>(named: 'systemPrompt'),
          mode: any(named: 'mode'),
          conversationHistory: any<List<ChatMessage>?>(
            named: 'conversationHistory',
          ),
        ),
      ).thenThrow(
        const SendMessageException.uncategorized(message: 'AI service error'),
      );

      await container
          .read(chatMessagesProvider.notifier)
          .sendMessage('こんにちはヴィヴァ');
      await waitForBadge(AppBadge.yearEnd2026);

      final badges = await container.read(
        earnedBadgesRepositoryProvider.future,
      );

      expect(
        badges.map((earnedBadge) => earnedBadge.badge),
        contains(AppBadge.yearEnd2026),
      );
    });

    test('開催期間外は送信してもバッジが付与されないこと', () async {
      final offContainer = ProviderContainer(
        overrides: [
          userDatabaseServiceProvider.overrideWithValue(userDatabaseService),
          aiChatServiceProvider.overrideWith((ref) => mockAiChatService),
          cavivaraProfileProvider.overrideWith(
            (ref) => const CavivaraProfile(
              displayName: 'テストカヴィヴァラ',
              title: 'テスト用',
              description: 'テスト用のカヴィヴァラです',
              iconPath: 'test_icon.png',
              aiPrompt: 'You are a helpful assistant.',
              tags: ['test'],
            ),
          ),
          yearEndEventStage2026To2027Provider.overrideWith((_) => null),
        ],
      );
      addTearDown(offContainer.dispose);
      offContainer.listen(earnedBadgesRepositoryProvider, (_, _) {});

      when(
        () => mockAiChatService.sendMessageStream(
          any(),
          systemPrompt: any<String>(named: 'systemPrompt'),
          mode: any(named: 'mode'),
          conversationHistory: any<List<ChatMessage>?>(
            named: 'conversationHistory',
          ),
        ),
      ).thenAnswer(
        (_) => Stream.value(const AiResponse(content: 'AIからの返信')),
      );

      await offContainer
          .read(chatMessagesProvider.notifier)
          .sendMessage('こんにちはヴィヴァ');
      for (var i = 0; i < 50; i++) {
        await Future<void>.delayed(Duration.zero);
      }

      final badges = await offContainer.read(
        earnedBadgesRepositoryProvider.future,
      );

      expect(badges, isEmpty);
    });
  });
}
