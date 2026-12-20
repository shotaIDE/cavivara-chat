import 'dart:async';
import 'dart:math';

import 'package:house_worker/data/definition/app_feature.dart';
import 'package:house_worker/data/model/ai_answer_caution.dart';
import 'package:house_worker/data/model/app_badge.dart';
import 'package:house_worker/data/model/chat_message.dart';
import 'package:house_worker/data/model/chat_mode.dart';
import 'package:house_worker/data/model/chat_mode_selection.dart';
import 'package:house_worker/data/model/earned_badge.dart';
import 'package:house_worker/data/model/initial_chat_suggestions_config.dart';
import 'package:house_worker/data/model/send_message_exception.dart';
import 'package:house_worker/data/model/supporter_title.dart';
import 'package:house_worker/data/repository/chat_mode_selection_repository.dart';
import 'package:house_worker/data/repository/earned_badges_repository.dart';
import 'package:house_worker/data/repository/has_ever_sent_message_repository.dart';
import 'package:house_worker/data/repository/login_bonus_granted_dates_repository.dart';
import 'package:house_worker/data/repository/viva_point_repository.dart';
import 'package:house_worker/data/service/ai_chat_service.dart';
import 'package:house_worker/data/service/cavivara_knowledge_service.dart';
import 'package:house_worker/data/service/cavivara_profile_service.dart';
import 'package:house_worker/data/service/initial_chat_suggestions_config_service.dart';
import 'package:house_worker/ui/component/heads_up_notification_presenter.dart';
import 'package:house_worker/ui/component/supporter_title_extension.dart';
import 'package:house_worker/ui/feature/home/year_end_event_presenter.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'home_presenter.g.dart';

/// チャットメッセージのリストを管理するプロバイダー
@riverpod
class ChatMessages extends _$ChatMessages {
  @override
  List<ChatMessage> build() => [];

  /// ユーザーメッセージを追加し、AIからの返信を取得する
  /// [content] - 送信するメッセージ内容
  Future<void> sendMessage(String content) async {
    if (content.trim().isEmpty) {
      return;
    }

    // メッセージ送信開始時に既存のサジェストをクリア
    ref.read(suggestedRepliesProvider.notifier).clear();

    // 簡単なID生成（DateTime + hashCode）
    final now = DateTime.now();
    final userMessageId = '${now.millisecondsSinceEpoch}_${content.hashCode}';

    final userMessage = ChatMessage(
      id: userMessageId,
      content: content,
      sender: const ChatMessageSender.user(),
      timestamp: now,
    );

    // 送信するメッセージはAIサービスがモデルへ改めて渡すため、会話履歴には
    // 含めない。含めると同じ発言が2回続けてモデルに渡されてしまう。
    final conversationHistory = state.where((msg) => !msg.isStreaming).toList();

    // ユーザーメッセージを追加
    state = [...state, userMessage];

    unawaited(
      ref.read(hasEverSentMessageRepositoryProvider.notifier).markAsSent(),
    );

    final aiChatService = ref.read(aiChatServiceProvider);

    // カヴィヴァラのプロフィールを取得してAI用プロンプトを使用
    final cavivaraProfile = ref.read(cavivaraProfileProvider);
    final systemPrompt = cavivaraProfile.aiPrompt;

    final chatMode = await _resolveChatMode(content);

    final aiMessageId = '${DateTime.now().millisecondsSinceEpoch}_ai';
    final thinkingMessage = ChatMessage(
      id: aiMessageId,
      content: '',
      sender: const ChatMessageSender.ai(),
      timestamp: DateTime.now(),
      isStreaming: true,
    );
    state = [...state, thinkingMessage];

    void updateAiMessage(ChatMessage Function(ChatMessage message) transform) {
      final currentMessages = state;
      final hasMessage = currentMessages.any(
        (message) => message.id == aiMessageId,
      );
      if (!hasMessage) {
        return;
      }

      state = [
        for (final message in currentMessages)
          if (message.id == aiMessageId) transform(message) else message,
      ];
    }

    var hasError = false;
    var buffer = '';
    var lastSuggestedReplies = <String>[];
    try {
      final responseStream = aiChatService.sendMessageStream(
        content,
        systemPrompt: systemPrompt,
        mode: chatMode,
        conversationHistory: conversationHistory,
      );

      await for (final aiResponse in responseStream) {
        // 関数呼び出しの前に届いた前置きは、最終的な回答とは別のテキストのため、
        // 破棄して回答の生成中の表示に戻す
        if (aiResponse.discardsPreviousContent) {
          buffer = '';

          updateAiMessage(
            (message) => message.copyWith(
              content: '',
              timestamp: DateTime.now(),
            ),
          );

          continue;
        }

        final chunk = aiResponse.content;
        if (chunk.isEmpty) {
          continue;
        }

        if (buffer.isEmpty) {
          buffer = chunk;
        } else if (chunk.length >= buffer.length && chunk.startsWith(buffer)) {
          buffer = chunk;
        } else {
          buffer += chunk;
        }

        updateAiMessage(
          (message) => message.copyWith(
            content: buffer,
            timestamp: DateTime.now(),
          ),
        );

        // 最新のサジェストを保持
        lastSuggestedReplies = aiResponse.suggestedReplies;
      }
    } on SendMessageException catch (e) {
      hasError = true;

      switch (e) {
        case SendMessageExceptionNoNetwork():
          updateAiMessage(
            (message) => message.copyWith(
              content: 'カヴィヴァラさんに声が届きませんでした。ネットワークの接続状況を確認してください。',
              sender: const ChatMessageSender.app(),
              timestamp: DateTime.now(),
              isStreaming: false,
            ),
          );

        case SendMessageExceptionNoAnswer():
          // 回答が返らない主な原因は、考えている段階で出力の上限に達すること
          // である。カヴィヴァラさんが考えすぎた結果として伝える。
          updateAiMessage(
            (message) => message.copyWith(
              content:
                  'カヴィヴァラさんが考えすぎて、頭から湯気が出てしまったようです。少し間をおいて、もう一度話しかけてみてください。',
              sender: const ChatMessageSender.app(),
              timestamp: DateTime.now(),
              isStreaming: false,
            ),
          );

        case SendMessageExceptionUncategorized(message: final errorMessage):
          // 一般公開アプリのリリースビルドでは、内部的なエラー詳細をユーザーに見せない
          const baseMessage = '原因不明のエラーが発生しました。カヴィヴァラさんが疲れているのかもしれません';
          final content = showErrorDetail
              ? '$baseMessage: $errorMessage'
              : baseMessage;
          updateAiMessage(
            (message) => message.copyWith(
              content: content,
              sender: const ChatMessageSender.app(),
              timestamp: DateTime.now(),
              isStreaming: false,
            ),
          );
      }
    }

    if (!hasError) {
      updateAiMessage(
        (message) => message.copyWith(
          isStreaming: false,
          timestamp: DateTime.now(),
        ),
      );

      // サジェストを保存
      if (lastSuggestedReplies.isNotEmpty) {
        ref.read(suggestedRepliesProvider.notifier).save(lastSuggestedReplies);
      }
    }

    // 年末年始イベントのバッジ付与を試みる。
    //
    // 獲得条件は期間中にメッセージを1通送信することであり、AIの応答が失敗しても
    // 送信自体は成立しているため、エラーの有無によらず呼び出す。応答側の障害で
    // ユーザーが報酬を取り逃すことを避けるためである。
    //
    // 獲得すると祝福のダイアログが表示されるため、カヴィヴァラさんの返答を
    // 読み終えられるよう、応答を受け切った後に呼び出す。送信処理を待たせない
    // ため待ち受けない。
    unawaited(
      ref.read(yearEndEventPresenterProvider.notifier).tryAwardOnMessageSent(),
    );
  }

  /// チャット履歴をクリアする
  void clearMessages() {
    state = [];

    // サジェストもクリア
    ref.read(suggestedRepliesProvider.notifier).clear();

    // 自動選択モードで解決済みの回答モードもクリアし、次回会話の初回メッセージで
    // 改めて判定できるようにする
    ref.read(resolvedChatModeProvider.notifier).reset();

    // 次の会話では別の注意書きを表示できるよう、選び直す
    ref.read(currentAiAnswerCautionProvider.notifier).reselect();

    // AIサービスのセッションキャッシュもクリア
    final cavivaraProfile = ref.read(cavivaraProfileProvider);
    ref.read(aiChatServiceProvider).clearChatSession(cavivaraProfile.aiPrompt);
  }

  /// 今回のメッセージ送信で使用する回答モードを解決する
  ///
  /// ユーザーが特定のモードを選択している場合はそれを使用し、自動選択モードの
  /// 場合は会話中の最初のメッセージでのみ文言から判定し、以降はその判定結果を
  /// 使い続ける（Gemini APIの都合上、Function Callingとレスポンススキーマは
  /// 同一会話中で切り替えられないため）。
  Future<ChatMode> _resolveChatMode(String content) async {
    final selection = await ref.read(
      chatModeSelectionRepositoryProvider.future,
    );

    return switch (selection) {
      ChatModeSelectionFixed(:final mode) => mode,
      ChatModeSelectionAuto() => _resolveAutoChatMode(content),
    };
  }

  ChatMode _resolveAutoChatMode(String content) {
    final alreadyResolvedMode = ref.read(resolvedChatModeProvider);
    if (alreadyResolvedMode != null) {
      return alreadyResolvedMode;
    }

    final knowledgeBase = ref.read(cavivaraKnowledgeBaseProvider);
    final mode = knowledgeBase.hasRelevantKnowledge(content)
        ? ChatMode.plectrumSocietyMaster
        : ChatMode.chitChatMaster;

    ref.read(resolvedChatModeProvider.notifier).resolve(mode);

    return mode;
  }
}

/// 自動選択モードにおいて、現在の会話で解決済みの回答モードを保持するプロバイダー
///
/// 会話をクリアするまでの間、自動選択の判定結果を保持し続けるために使用する
@riverpod
class ResolvedChatMode extends _$ResolvedChatMode {
  @override
  ChatMode? build() => null;

  /// 自動選択の判定結果を保持する
  // ignore: use_setters_to_change_properties
  void resolve(ChatMode mode) {
    state = mode;
  }

  /// 判定結果をクリアする
  void reset() {
    state = null;
  }
}

/// 現在の会話でカヴィヴァラさんの回答に添える注意書きを保持するプロバイダー
///
/// 1つの会話の流れの中では文言を統一するため、会話をクリアするまで最初に選んだ
/// 注意書きを保持し続ける。
///
/// 注意書きは、吹き出しの下のボタンがタップされたときにのみ読み出される。自動破棄
/// されるとタップのたびに文言が選び直されてしまうため、破棄せずに保持する。
@Riverpod(keepAlive: true)
class CurrentAiAnswerCaution extends _$CurrentAiAnswerCaution {
  @override
  AiAnswerCaution build() => _selectRandomly();

  /// 注意書きを選び直す
  void reselect() {
    state = _selectRandomly();
  }

  static AiAnswerCaution _selectRandomly() {
    const candidates = AiAnswerCaution.values;
    return candidates[Random().nextInt(candidates.length)];
  }
}

/// AIがメッセージを受信中かどうかを返すプロバイダー
@riverpod
bool isReceivingMessages(Ref ref) {
  final messages = ref.watch(chatMessagesProvider);
  return messages.any((message) => message.isStreaming);
}

/// 会話開始時に一度に表示するサジェストの件数
///
/// カードを横に並べるレイアウトに依存する値のため、Remote Config では変更しない。
const _initialChatSuggestionDisplayCount = 3;

/// 会話開始時に表示するサジェストを返すプロバイダー
///
/// 設定された候補から [_initialChatSuggestionDisplayCount] 件をランダムに選ぶ。
/// 候補がそれに満たない場合は候補すべてを返す。
///
/// 選んだ結果はプロバイダーが破棄されるまで保持されるため、画面の再構築では
/// 並びが変わらない。会話をクリアしてサジェストが表示し直される際は、監視元が
/// いなくなってプロバイダーが破棄されるため、改めて選び直される。
@riverpod
List<InitialChatSuggestion> initialChatSuggestions(Ref ref) {
  final config = ref.watch(initialChatSuggestionsConfigProvider);

  final shuffled = List.of(config.suggestions)..shuffle(Random());

  return List.unmodifiable(shuffled.take(_initialChatSuggestionDisplayCount));
}

/// サジェストリストを管理するプロバイダー
@riverpod
class SuggestedReplies extends _$SuggestedReplies {
  @override
  List<String> build() => [];

  /// サジェストリストを保存
  // ignore: use_setters_to_change_properties
  void save(List<String> suggestions) {
    state = suggestions;
  }

  /// サジェストをクリア
  void clear() {
    state = [];
  }
}

/// 初回メッセージボーナスのVP
const _firstMessageBonusVP = 10;

@riverpod
class AwardFirstMessageBonus extends _$AwardFirstMessageBonus {
  @override
  void build() {
    // vivaPointRepositoryへの依存関係を作成し、参照を保持
    ref.watch(vivaPointRepositoryProvider);
    final vivaPointRepository = ref.read(vivaPointRepositoryProvider.notifier);

    ref.listen(
      hasEverSentMessageRepositoryProvider,
      (previous, next) {
        final previousValue = previous?.whenOrNull(data: (value) => value);
        final currentValue = next.whenOrNull(data: (value) => value);

        // 初回メッセージ送信を検知（falseからtrueへの変化）
        if (previousValue == false && currentValue == true) {
          _handleFirstMessageSent(vivaPointRepository);
        }
      },
    );
  }

  Future<void> _handleFirstMessageSent(
    VivaPointRepository vivaPointRepository,
  ) async {
    final newTotalVP = await vivaPointRepository.addPoint(_firstMessageBonusVP);

    final newTitle = SupporterTitleLogic.fromTotalVP(newTotalVP);

    // 通知を表示
    ref
        .read(headsUpNotificationProvider.notifier)
        .showFirstMessageBonus(
          earnedVP: _firstMessageBonusVP,
          newTitleName: newTitle.displayName,
        );
  }
}

/// ログインボーナスで付与するVP
const _dailyLoginBonusVP = 1;

/// 年末年始イベントの期間中のログインボーナスで付与するVP
const _yearEndEventDailyLoginBonusVP = 2;

/// 当日のログインボーナスで付与するVP
///
/// 年末年始イベントの期間中は増量する。期間外は従来どおりの付与量に戻る。
@riverpod
int dailyLoginBonusVP(Ref ref) {
  final phase = ref.watch(currentYearEndEventPhaseProvider);

  return phase == null ? _dailyLoginBonusVP : _yearEndEventDailyLoginBonusVP;
}

/// 1日1回のログインボーナスを付与するプロバイダー。
///
/// 画面表示などでこのプロバイダーが監視されたタイミングで、当日がまだ付与済み
/// でなければVPを付与し、アプリ内通知を表示する。付与した日付は
/// [LoginBonusGrantedDatesRepository]で配列として永続化し、同一日付に対する
/// 重複付与を防ぐ。
@riverpod
class AwardDailyLoginBonus extends _$AwardDailyLoginBonus {
  @override
  void build() {
    unawaited(_tryAwardDailyLoginBonus());
  }

  Future<void> _tryAwardDailyLoginBonus() async {
    // await をまたぐ前に、イベントの開催状況から付与量と通知の文言を決める。
    final isYearEndEvent = ref.read(currentYearEndEventPhaseProvider) != null;
    final earnedVP = ref.read(dailyLoginBonusVPProvider);

    final grantedDates = await ref.read(
      loginBonusGrantedDatesRepositoryProvider.future,
    );
    if (!ref.mounted) {
      return;
    }

    // 日付単位で比較するため、時刻部分を切り捨てた当日の日付を求める
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    // 当日がすでに付与済みの日付に含まれる場合は何もしない
    final hasGrantedToday = grantedDates.any(
      (date) =>
          date.year == today.year &&
          date.month == today.month &&
          date.day == today.day,
    );
    if (hasGrantedToday) {
      return;
    }

    // VPを付与
    await ref.read(vivaPointRepositoryProvider.notifier).addPoint(earnedVP);
    if (!ref.mounted) {
      return;
    }

    // 付与日を記録
    await ref
        .read(loginBonusGrantedDatesRepositoryProvider.notifier)
        .add(today);
    if (!ref.mounted) {
      return;
    }

    // 通知を表示
    ref
        .read(headsUpNotificationProvider.notifier)
        .showDailyLoginBonus(
          earnedVP: earnedVP,
          isYearEndEvent: isYearEndEvent,
        );
  }
}

/// アプリ初回起動時にバッジを付与するプロバイダー。
///
/// 初回起動バッジがまだ付与されていない場合は付与して返す。
/// すでに付与済みの場合は null を返す。
@riverpod
class AwardFirstLaunchBadge extends _$AwardFirstLaunchBadge {
  @override
  Future<EarnedBadge?> build() async {
    final earnedBadges = await ref.read(
      earnedBadgesRepositoryProvider.future,
    );

    // 初回起動バッジがすでに付与済みかチェック
    final hasFirstLaunchBadge = earnedBadges.any(
      (b) => b.badge == AppBadge.firstLaunch,
    );
    if (hasFirstLaunchBadge) {
      return null;
    }

    // バッジを付与
    final badge = EarnedBadge(
      badge: AppBadge.firstLaunch,
      earnedAt: DateTime.now(),
    );

    await ref.read(earnedBadgesRepositoryProvider.notifier).add(badge);

    if (!ref.mounted) {
      return null;
    }

    return badge;
  }
}
