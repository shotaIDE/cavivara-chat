import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:house_worker/data/model/chat_bubble_design.dart';
import 'package:house_worker/data/model/chat_message.dart';
import 'package:house_worker/data/model/chat_mode.dart';
import 'package:house_worker/data/model/chat_mode_selection.dart';
import 'package:house_worker/data/repository/chat_mode_selection_repository.dart';
import 'package:house_worker/data/repository/skip_clear_chat_confirmation_repository.dart';
import 'package:house_worker/data/service/cavivara_profile_service.dart';
import 'package:house_worker/ui/component/ai_answer_caution_dialog.dart';
import 'package:house_worker/ui/component/animated_cavivara.dart';
import 'package:house_worker/ui/component/app_drawer.dart';
import 'package:house_worker/ui/component/app_drawer_menu_button.dart';
import 'package:house_worker/ui/component/app_route_observer.dart';
import 'package:house_worker/ui/component/cat_fur_bubble_painter.dart';
import 'package:house_worker/ui/component/chat_bubble_design_extension.dart';
import 'package:house_worker/ui/component/chat_mode_extension.dart';
import 'package:house_worker/ui/component/chat_mode_selection_dialog.dart';
import 'package:house_worker/ui/component/clear_chat_confirmation_dialog.dart';
import 'package:house_worker/ui/component/haptic_feedback_helper.dart';
import 'package:house_worker/ui/component/initial_chat_suggestion_icon_extension.dart';
import 'package:house_worker/ui/component/suggested_reply_list.dart';
import 'package:house_worker/ui/feature/code_scanner/code_scanner_screen.dart';
import 'package:house_worker/ui/feature/home/home_presenter.dart';
import 'package:house_worker/ui/feature/home/year_end_event_presenter.dart';
import 'package:house_worker/ui/feature/settings/settings_screen.dart';
import 'package:house_worker/ui/feature/stats/badge_acquired_dialog.dart';
import 'package:house_worker/ui/feature/stats/user_statistics_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skeletonizer/skeletonizer.dart';

/// スクロール位置が最下部付近かどうかを判定するピクセル単位のしきい値。
///
/// `maxScrollExtent - pixels` がこの値以下であれば「最下部付近」とみなす。
/// `_HomeScreenState._onMessageSent()` と `_ChatMessageListState._onScroll()` の
/// 両方で使用するため、ここで一元管理する。
const _scrollAtBottomThresholdSize = 100.0;

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  static const name = 'HomeScreen';

  static MaterialPageRoute<HomeScreen> route() => MaterialPageRoute<HomeScreen>(
    builder: (_) => const HomeScreen(),
    settings: const RouteSettings(name: name),
  );

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with SingleTickerProviderStateMixin, RouteAware {
  /// 画面表示時に内容が下からぬるっと浮き上がる入場アニメーションにかける時間。
  static const _entranceDuration = Duration(milliseconds: 700);

  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _messageFocusNode = FocusNode();
  bool _isMessageEmpty = true;
  bool _shouldShowSuggestions = false;
  Timer? _suggestionTimer;

  /// ログインボーナスがすでに有効化済みかどうか。
  ///
  /// バッジダイアログの表示後にログインボーナスを開始するため、重複起動を防ぐフラグ。
  bool _dailyBonusActivated = false;

  /// 年末年始イベントのバッジの祝福を表示中かどうか。
  ///
  /// 1回の会話で2つのバッジを獲得することがあるため、重ねて表示しないよう制御する。
  bool _isYearEndEventBadgeDialogShowing = false;

  late final AnimationController _entranceController;
  late final Animation<double> _entranceFade;
  late final Animation<Offset> _entranceSlide;

  @override
  void initState() {
    super.initState();

    _messageController.addListener(_onMessageChanged);
    _messageFocusNode.addListener(_onFocusChanged);

    // 画面表示時に内容を下からぬるっと浮き上がらせる。
    _entranceController = AnimationController(
      vsync: this,
      duration: _entranceDuration,
    );
    _entranceFade = CurvedAnimation(
      parent: _entranceController,
      curve: Curves.easeOutBack,
    );
    _entranceSlide = Tween<Offset>(
      begin: const Offset(0, 0.18),
      end: Offset.zero,
    ).animate(_entranceFade);
    _entranceController.forward();

    // ビルド完了後にテキストフィールドにフォーカスしてキーボードを表示
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _messageFocusNode.requestFocus();
    });

    ref
      ..listenManual(awardFirstMessageBonusProvider, (_, _) {
        // Providerの副作用のみを利用するため、何もしない
      })
      // バッジダイアログ → ログインボーナス通知の順に表示するため、
      // ログインボーナスの有効化はバッジダイアログを閉じた後まで遅延させる。
      ..listenManual(awardFirstLaunchBadgeProvider, (_, next) {
        next.whenOrNull(
          data: (badge) {
            if (badge != null) {
              WidgetsBinding.instance.addPostFrameCallback((_) async {
                if (!mounted) {
                  return;
                }
                try {
                  await BadgeAcquiredDialog.show(context, earnedBadge: badge);
                } finally {
                  if (mounted) {
                    _activateDailyBonusIfNeeded();
                  }
                }
              });
            } else {
              _activateDailyBonusIfNeeded();
            }
          },
          error: (_, _) {
            _activateDailyBonusIfNeeded();
          },
        );
      })
      // 年末年始イベントのバッジを獲得したら、待ち行列から順に祝福を表示する。
      //
      // 付与の途中で業績画面へ移ると、この画面は破棄される一方で付与処理は続き、
      // 待ち行列にバッジが残ったままになる。画面を作り直しても状態は変化せず、
      // 獲得済みのため再送信でも付与されないため、変化の監視だけでは祝福が永久に
      // 表示されない。`fireImmediately` で生成時にも残りを確認する。
      ..listenManual(
        yearEndEventBadgeQueueProvider,
        (_, _) {
          _showYearEndEventBadgesIfNeeded();
        },
        fireImmediately: true,
      );
  }

  /// 年末年始イベントで獲得したバッジの祝福を、待ち行列の先頭から順に表示する。
  ///
  /// 1 枚目は、この画面が最前面のときにだけ表示する。別の画面が上にある間に
  /// 割り込むと、その画面の遷移がダイアログを巻き込むためである。二次元コードの
  /// 読み取り画面は `pushReplacement` で自身を祝福画面に置き換えるが、上に
  /// ダイアログがあるとそちらが置き換わり、取り除くはずの読み取り画面が残る。
  /// 最前面でないあいだは表示を見送り、[didPopNext] で戻ってきた時点で再開する。
  ///
  /// 2 枚目以降は最前面かどうかを問わない。1 枚目のダイアログから業績画面へ
  /// 移ったユーザーの 2 枚目が、待ち行列に取り残されたまま二度と表示されない
  /// ことを避けるためである。この遷移は祝福から続くものであり、無関係な画面に
  /// 割り込む場合とは区別する。
  void _showYearEndEventBadgesIfNeeded() {
    if (_isYearEndEventBadgeDialogShowing) {
      return;
    }
    if (ref.read(yearEndEventBadgeQueueProvider).isEmpty) {
      return;
    }

    _isYearEndEventBadgeDialogShowing = true;

    // 送信直後のフレームでダイアログを出すと、カヴィヴァラさんの返答の描画と
    // 重なるため、フレームの完了を待ってから表示する。
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // ルートは画面の生存期間中は変わらないため、先に取得しておく。以降は
      // `context` に触れずに最前面かどうかを判定できる。
      final route = mounted ? ModalRoute.of(context) : null;
      var isFirstBadge = true;

      try {
        while (true) {
          if (!mounted) {
            return;
          }
          if (isFirstBadge && !(route?.isCurrent ?? false)) {
            return;
          }

          final queue = ref.read(yearEndEventBadgeQueueProvider);
          if (queue.isEmpty) {
            return;
          }

          final earnedBadge = queue.first;

          // 表示の前に待ち行列から取り除く。表示中に画面を離れた場合に、同じ
          // バッジがいつまでも残り続けることを避けるためである。
          ref.read(yearEndEventBadgeQueueProvider.notifier).consumeFirst();
          isFirstBadge = false;

          await BadgeAcquiredDialog.show(context, earnedBadge: earnedBadge);
        }
      } finally {
        _isYearEndEventBadgeDialogShowing = false;
      }
    });

    // `addPostFrameCallback` はフレームを要求しない。バッジの保存が応答の描画より
    // 後に終わった場合、再描画の予定がないままコールバックが待たされ、次に何か
    // 操作するまで祝福が表示されないため、フレームを明示的に要求する。
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    final route = ModalRoute.of(context);
    if (route != null) {
      appRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPopNext() {
    // 上に重なっていた画面から戻ってきた。表示を見送った祝福が残っていれば、
    // ここで表示を再開する。
    _showYearEndEventBadgesIfNeeded();
  }

  /// ログインボーナスプロバイダーを有効化する（重複起動防止）
  void _activateDailyBonusIfNeeded() {
    if (_dailyBonusActivated) {
      return;
    }
    _dailyBonusActivated = true;
    ref.listenManual(awardDailyLoginBonusProvider, (_, _) {
      // Providerの副作用のみを利用するため、何もしない
    });
  }

  void _onFocusChanged() {
    if (_messageFocusNode.hasFocus) {
      // フォーカスが当たったら少し遅延してからサジェストを表示
      _suggestionTimer?.cancel();
      _suggestionTimer = Timer(const Duration(seconds: 1), () {
        if (mounted && _messageFocusNode.hasFocus) {
          setState(() {
            _shouldShowSuggestions = true;
          });
        }
      });
    } else {
      // フォーカスが外れたらタイマーをキャンセル
      _suggestionTimer?.cancel();
      _suggestionTimer = null;
    }
  }

  void _onMessageChanged() {
    final isEmpty = _messageController.text.trim().isEmpty;
    if (_isMessageEmpty != isEmpty) {
      setState(() {
        _isMessageEmpty = isEmpty;
      });
    }
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    _entranceController.dispose();
    _suggestionTimer?.cancel();
    _messageController
      ..removeListener(_onMessageChanged)
      ..dispose();
    _scrollController.dispose();
    _messageFocusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cavivaraProfile = ref.watch(cavivaraProfileProvider);
    final chatModeSelection = ref.watch(chatModeSelectionRepositoryProvider);
    final resolvedChatMode = ref.watch(resolvedChatModeProvider);

    final title = Row(
      children: [
        Semantics(
          label: 'カヴィヴァラさんのアイコン',
          image: true,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Transform.flip(
              flipX: true,
              child: AnimatedCavivara(
                strokeColor: Theme.of(context).colorScheme.onSurface,
                // 輪郭内側を吹き出し横のアイコンと同じ最内層グレーで塗る。
                fillColor: CatFurBubblePainter.innerSilhouetteColor(
                  Theme.of(context).brightness,
                ),
                // 画面上で約1.2px相当の線になるよう、表示サイズ(48)から
                // ソース画像座標系(幅2308)へ換算する。
                strokeWidth: 1.2 * 2308 / 48,
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Tooltip(
            message: '回答モードを選択する',
            child: InkWell(
              onTap: _showChatModeSelectionDialog,
              borderRadius: BorderRadius.circular(8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    cavivaraProfile.displayName,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 2,
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: _ChatModeIndicator(
                      label: _chatModeLabel(
                        selection: chatModeSelection,
                        resolvedMode: resolvedChatMode,
                      ),
                      mode: _chatModeForBadge(
                        selection: chatModeSelection,
                        resolvedMode: resolvedChatMode,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );

    final clearButton = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Tooltip(
        message: '記憶を消去する',
        child: IconButton(
          onPressed: _clearChat,
          icon: const Icon(Icons.delete_forever),
        ),
      ),
    );

    // キーボードの表示によるビューポートの縮小量を取得する。
    // Scaffold の body 内では resizeToAvoidBottomInset により viewInsets.bottom が
    // 取り除かれてしまうため、Scaffold より上位のこのコンテキストで取得して渡す。
    final viewInsetBottom = MediaQuery.of(context).viewInsets.bottom;

    final body = Column(
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _dismissKeyboard,
            child: _ChatMessageList(
              controller: _scrollController,
              onMessageSent: _onMessageSent,
              shouldShowSuggestions: _shouldShowSuggestions,
              viewInsetBottom: viewInsetBottom,
            ),
          ),
        ),
        _messageInput(),
      ],
    );

    final scaffold = Scaffold(
      appBar: AppBar(
        leading: const AppDrawerMenuButton(),
        title: title,
        actions: [clearButton],
      ),
      drawer: AppDrawer(
        isTalkSelected: true,
        isAchievementSelected: false,
        onSelectTalk: () {
          Navigator.of(context).pushAndRemoveUntil(
            HomeScreen.route(),
            (route) => false,
          );
        },
        onSelectAchievement: () {
          Navigator.of(context).pushAndRemoveUntil(
            UserStatisticsScreen.route(),
            (route) => false,
          );
        },
        onSelectCamera: () {
          Navigator.of(context).push(CodeScannerScreen.route());
        },
        onSelectSettings: () {
          Navigator.of(context).push(SettingsScreen.route());
        },
      ),
      // ドロワーを開く際にキーボードを非表示にする。
      // これにより、ドロワーを閉じた後にフォーカスが復元されてキーボードが
      // 意図せず表示されることを防ぐ。
      onDrawerChanged: (isOpened) {
        if (isOpened) {
          _dismissKeyboard();
        }
      },
      body: body,
    );

    // タイトルバーを含む画面全体を、下からぬるっと浮き上がらせる。
    return FadeTransition(
      opacity: _entranceFade,
      child: SlideTransition(
        position: _entranceSlide,
        child: scaffold,
      ),
    );
  }

  String _chatModeLabel({
    required AsyncValue<ChatModeSelection> selection,
    required ChatMode? resolvedMode,
  }) {
    return selection.whenOrNull(
          data: (value) => switch (value) {
            ChatModeSelectionFixed(:final mode) => mode.shortLabel,
            ChatModeSelectionAuto() =>
              resolvedMode != null ? resolvedMode.shortLabel : '人格の自動選択',
          },
        ) ??
        '人格の自動選択';
  }

  /// バッジの色付けに使う、現在の回答モードを解決する。
  ///
  /// 自動選択でまだモードが確定していない場合は `null` を返し、
  /// インジケーター側で中立色のバッジを表示する。
  ChatMode? _chatModeForBadge({
    required AsyncValue<ChatModeSelection> selection,
    required ChatMode? resolvedMode,
  }) {
    return selection.whenOrNull(
      data: (value) => switch (value) {
        ChatModeSelectionFixed(:final mode) => mode,
        ChatModeSelectionAuto() => resolvedMode,
      },
    );
  }

  Future<void> _showChatModeSelectionDialog() async {
    HapticFeedbackHelper.onDialogShow();

    final currentSelection = await ref.read(
      chatModeSelectionRepositoryProvider.future,
    );

    if (!mounted) {
      return;
    }

    // 会話が始まっている（メッセージが存在する）間はモードを確定とし、変更できない。
    // 記憶を消去してメッセージが空になると、再び選べるようになる。
    final isLocked = ref.read(chatMessagesProvider).isNotEmpty;

    final result = await showDialog<ChatModeSelection>(
      context: context,
      builder: (context) => ChatModeSelectionDialog(
        initialSelection: currentSelection,
        isLocked: isLocked,
      ),
    );

    if (result == null) {
      return;
    }

    await ref.read(chatModeSelectionRepositoryProvider.notifier).save(result);

    // 選択が変わった場合に備え、自動選択の判定結果をリセットし、次のメッセージで
    // 改めて判定できるようにする
    ref.read(resolvedChatModeProvider.notifier).reset();
  }

  Future<void> _clearChat() async {
    final skipConfirmation = await ref.read(
      skipClearChatConfirmationProvider.future,
    );

    if (!skipConfirmation) {
      if (!mounted) {
        return;
      }

      final result = await showDialog<ClearChatDialogResult>(
        context: context,
        builder: (context) => const ClearChatConfirmationDialog(),
      );

      if (result == null || !result.confirmed) {
        return;
      }

      if (result.shouldSkipConfirmation) {
        await ref
            .read(skipClearChatConfirmationProvider.notifier)
            .setShouldSkip();
      }
    }

    if (!mounted) {
      return;
    }

    HapticFeedbackHelper.onClearChat();
    ref.read(chatMessagesProvider.notifier).clearMessages();
  }

  void _sendMessage() {
    final message = _messageController.text.trim();
    if (message.isNotEmpty) {
      HapticFeedbackHelper.onMessageSent();
      ref.read(chatMessagesProvider.notifier).sendMessage(message);
      _messageController.clear();
      _onMessageSent();
    }
  }

  void _dismissKeyboard() {
    // メッセージ入力欄の FocusNode 自体を unfocus する。
    //
    // FocusScope.of(context).unfocus() ではフォーカススコープの親側の
    // _focusedChildren しかクリアされず、TextField はスコープの
    // _focusedChildren に残り続ける。そのためドロワーを閉じた際に
    // フォーカスが復元され、キーボードが意図せず再表示されてしまう。
    // FocusNode を直接 unfocus することでスコープから確実に除去する。
    _messageFocusNode.unfocus();
  }

  void _onMessageSent() {
    if (!_scrollController.hasClients) {
      return;
    }

    // 送信前の時点ですでに最下部付近にいる場合は、_ChatMessageList 側の
    // メッセージ増加に伴う自動スクロールに委ね、animateTo の二重実行を避ける。
    // この判定は新メッセージのレイアウト前（リビルド前）に同期的に行う必要がある。
    // post-frame まで遅らせると maxScrollExtent が増加し、判定が壊れるため。
    final position = _scrollController.position;
    final isAtBottom =
        (position.maxScrollExtent - position.pixels) <=
        _scrollAtBottomThresholdSize;
    if (isAtBottom) {
      return;
    }

    // 最下部から離れている場合は、送信したメッセージとカヴィヴァラさんの
    // ローディング中メッセージが見えるよう、明示的に最下部へスクロールする。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) {
        return;
      }
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutBack,
      );
    });
  }

  Widget _messageInput() {
    final isReceiving = ref.watch(isReceivingMessagesProvider);
    final isSendUnavailable = _isMessageEmpty || isReceiving;

    return Container(
      padding: EdgeInsets.only(
        left: 16 + MediaQuery.of(context).viewPadding.left,
        top: 16,
        right: 16 + MediaQuery.of(context).viewPadding.right,
        bottom: 16 + MediaQuery.of(context).padding.bottom,
      ),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _messageController,
              focusNode: _messageFocusNode,
              decoration: InputDecoration(
                hintText: 'メッセージを入力...',
                filled: true,
                fillColor: Theme.of(context).colorScheme.surfaceContainerHigh,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
              ),
              maxLines: null,
              textInputAction: TextInputAction.newline,
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            onPressed: isSendUnavailable ? null : _sendMessage,
            tooltip: 'メッセージを送信',
            style: IconButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.primaryContainer,
              foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
              disabledBackgroundColor: Theme.of(
                context,
              ).colorScheme.surface,
            ),
            icon: const Icon(Icons.send),
          ),
        ],
      ),
    );
  }
}

/// チャット画面のタイトル下に、現在の回答モードをさりげなく表示するインジケーター
class _ChatModeIndicator extends StatelessWidget {
  const _ChatModeIndicator({required this.label, required this.mode});

  final String label;

  /// 現在の回答モード。自動選択で未確定の場合は `null`。
  final ChatMode? mode;

  @override
  Widget build(BuildContext context) {
    final mutedColor = Theme.of(context).colorScheme.onSurfaceVariant;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ChatModeGlowBadge(mode: mode),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: mutedColor),
          ),
        ),
      ],
    );
  }
}

/// 回答モードを象徴する、定期的に発光する丸いバッジ。
///
/// 結社マスターモードは赤、雑談マスターモードは青で表示し、モードが未確定の
/// 場合は中立色で発光を控えめにする。発光は明滅を繰り返すアニメーションで表現する。
class _ChatModeGlowBadge extends StatefulWidget {
  const _ChatModeGlowBadge({required this.mode});

  final ChatMode? mode;

  @override
  State<_ChatModeGlowBadge> createState() => _ChatModeGlowBadgeState();
}

class _ChatModeGlowBadgeState extends State<_ChatModeGlowBadge>
    with SingleTickerProviderStateMixin {
  /// バッジ本体の直径。
  static const _badgeSize = 10.0;

  /// 明滅アニメーション1周期にかける時間。
  static const _pulseDuration = Duration(milliseconds: 1600);

  late final AnimationController _pulseController;
  late final Animation<double> _pulse;

  @override
  void initState() {
    super.initState();

    _pulseController = AnimationController(
      vsync: this,
      duration: _pulseDuration,
    );
    _pulse = CurvedAnimation(
      parent: _pulseController,
      curve: Curves.easeInOut,
    );
    _syncPulseWithMode();
  }

  @override
  void didUpdateWidget(_ChatModeGlowBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode) {
      _syncPulseWithMode();
    }
  }

  /// モードの確定状況に応じて明滅アニメーションを開始・停止する。
  ///
  /// 自動選択でまだモードが確定していない（`mode` が `null`）場合は発光させず、
  /// 静止したバッジのみを表示する。
  void _syncPulseWithMode() {
    if (widget.mode == null) {
      // 発光を止め、最も弱い状態に戻す。
      _pulseController
        ..stop()
        ..value = 0;
      return;
    }
    // 発光が強まる→弱まるを永続的に繰り返す。
    _pulseController.repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // モード未確定時は中立色（控えめなグレー）で表示する。
    final badgeColor =
        widget.mode?.badgeColor ??
        Theme.of(context).colorScheme.onSurfaceVariant;

    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        // 発光の強さを明滅させる。0.0〜1.0を行き来する値に応じて、
        // 影のぼかし・広がり・不透明度を変化させる。
        final t = _pulse.value;

        return Container(
          width: _badgeSize,
          height: _badgeSize,
          decoration: BoxDecoration(
            color: badgeColor,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: badgeColor.withValues(alpha: 0.3 + 0.5 * t),
                blurRadius: 2 + 6 * t,
                spreadRadius: 0.5 + 1.5 * t,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ChatMessageList extends ConsumerStatefulWidget {
  const _ChatMessageList({
    required this.controller,
    required this.onMessageSent,
    required this.shouldShowSuggestions,
    required this.viewInsetBottom,
  });

  final ScrollController controller;
  final VoidCallback onMessageSent;
  final bool shouldShowSuggestions;

  /// キーボードの表示によるビューポート下部の縮小量。
  ///
  /// Scaffold の body 内では resizeToAvoidBottomInset により MediaQuery の
  /// viewInsets.bottom が 0 に置き換えられるため、上位コンテキストの値を受け取る。
  final double viewInsetBottom;

  @override
  ConsumerState<_ChatMessageList> createState() => _ChatMessageListState();
}

class _ChatMessageListState extends ConsumerState<_ChatMessageList> {
  bool _isAtBottom = true;
  int _previousMessageCount = 0;
  bool _previousHasStreamingMessages = false;
  bool _previousStreamingMessageHadContent = false;
  double _previousViewInsetBottom = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll() {
    if (!widget.controller.hasClients) {
      return;
    }

    final maxScrollExtent = widget.controller.position.maxScrollExtent;
    final currentPosition = widget.controller.position.pixels;

    _isAtBottom =
        (maxScrollExtent - currentPosition) <= _scrollAtBottomThresholdSize;
  }

  void _scrollToBottom() {
    if (!widget.controller.hasClients) {
      return;
    }

    widget.controller.animateTo(
      widget.controller.position.maxScrollExtent,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutBack,
    );
  }

  @override
  Widget build(BuildContext context) {
    final messages = ref.watch(chatMessagesProvider);
    final hasStreamingMessages = messages.any(
      (ChatMessage message) => message.isStreaming,
    );

    // ストリーミング中のメッセージがコンテンツを持っているかどうか
    final streamingMessageHasContent = messages.any(
      (ChatMessage message) =>
          message.isStreaming && message.content.isNotEmpty,
    );

    // コンテンツ受信開始を検知（前回コンテンツなし→今回コンテンツあり）
    final isContentReceiveStarted =
        !_previousStreamingMessageHadContent && streamingMessageHasContent;
    // ストリーミング完了を検知（前回あり→今回なし）
    final isStreamingCompleted =
        _previousHasStreamingMessages && !hasStreamingMessages;
    // ストリーミング完了時に初めてコンテンツを受信した場合を検知
    // （ストリーミング中にコンテンツが一度も表示されず、完了時に初めて表示された場合）
    final isContentReceivedOnCompletion =
        isStreamingCompleted && !_previousStreamingMessageHadContent;

    // Haptic Feedbackを発生させる
    // 両者が同時のタイミングだったら、2回振動を優先させる
    if (isContentReceiveStarted || isContentReceivedOnCompletion) {
      unawaited(HapticFeedbackHelper.onMessageReceiveStart());
    } else if (isStreamingCompleted) {
      HapticFeedbackHelper.onMessageReceiveComplete();
    }

    // キーボードが表示されて画面が縮小したことを検知する。
    // 上位コンテキストから受け取った viewInsetBottom が増加したタイミングが
    // キーボードの出現に対応する。
    // Scaffold の resizeToAvoidBottomInset によりビューポートが縮小するが、
    // ListView のスクロール位置は自動調整されないため、明示的に最下部へ移動する必要がある。
    final currentViewInsetBottom = widget.viewInsetBottom;
    final isKeyboardAppearing =
        currentViewInsetBottom > _previousViewInsetBottom;
    _previousViewInsetBottom = currentViewInsetBottom;

    // メッセージ数が増えた場合、ストリーミングが終了した場合、またはキーボードが表示された場合で、
    // ユーザーが最下部にいる場合のみ自動スクロール
    final shouldAutoScroll =
        _isAtBottom &&
        (messages.length > _previousMessageCount ||
            isStreamingCompleted ||
            isKeyboardAppearing);

    if (shouldAutoScroll) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToBottom();
      });
    }

    _previousMessageCount = messages.length;
    _previousHasStreamingMessages = hasStreamingMessages;
    _previousStreamingMessageHadContent = streamingMessageHasContent;

    if (messages.isEmpty) {
      if (!widget.shouldShowSuggestions) {
        return const SizedBox.shrink();
      }
      return Align(
        alignment: Alignment.bottomCenter,
        child: _ChatSuggestions(
          onSuggestionSelected: _sendSuggestion,
        ),
      );
    }

    return ListView.builder(
      controller: widget.controller,
      itemCount: messages.length + 1, // サジェストリスト分を追加
      itemBuilder: (context, index) {
        // 最後のアイテムはサジェストリスト。
        // 上下の余白は SuggestedReplyList が内部で持つため、サジェストが
        // 存在しないときは余白も発生しない。
        if (index == messages.length) {
          return SuggestedReplyList(
            onSuggestionTap: _sendSuggestion,
          );
        }

        final message = messages[index];
        final isLastMessage = index == messages.length - 1;
        // カヴィヴァラさん(AI)の発言は猫毛様式で毛先がはみ出すため、
        // 上下の余白を広めに確保する。
        final verticalPadding = message.sender is ChatMessageSenderAi
            ? 16.0
            : 8.0;
        // 注意書きアイコンを添えるときは、発言の下端が毛先ではなくアイコンの
        // タップ領域になる。毛先のための余白は不要なため下側を詰める。
        final hasCaution =
            message.sender is ChatMessageSenderAi &&
            _AiChatBubble.showsCaution(message, isLastMessage: isLastMessage);
        return Padding(
          padding: EdgeInsets.only(
            left: 16 + MediaQuery.of(context).viewPadding.left,
            right: 16 + MediaQuery.of(context).viewPadding.right,
            top: verticalPadding,
            bottom: hasCaution ? 8 : verticalPadding,
          ),
          child: _ChatBubble(
            message: message,
            isLastMessage: isLastMessage,
          ),
        );
      },
    );
  }

  void _sendSuggestion(String message) {
    HapticFeedbackHelper.onSuggestionTap();
    ref.read(chatMessagesProvider.notifier).sendMessage(message);
    widget.onMessageSent();
  }
}

class _ChatBubble extends ConsumerWidget {
  const _ChatBubble({
    required this.message,
    required this.isLastMessage,
  });

  final ChatMessage message;

  /// 会話の最後のメッセージかどうか
  final bool isLastMessage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return switch (message.sender) {
      ChatMessageSenderUser() => _UserChatBubble(message: message),
      ChatMessageSenderAi() => _AiChatBubble(
        message: message,
        isLastMessage: isLastMessage,
      ),
      ChatMessageSenderApp() => _AppChatBubble(
        message: message,
      ),
    };
  }
}

class _ChatSuggestions extends ConsumerStatefulWidget {
  const _ChatSuggestions({
    required this.onSuggestionSelected,
  });

  final ValueChanged<String> onSuggestionSelected;

  @override
  ConsumerState<_ChatSuggestions> createState() => _ChatSuggestionsState();
}

class _ChatSuggestionsState extends ConsumerState<_ChatSuggestions>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animationController;
  late final Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();

    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeIn,
    );

    // 表示されたら即座にアニメーション開始
    _animationController.forward();
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 表示するサジェストの選出はプロバイダーが行う。ここで監視することで、
    // このウィジェットが表示されている間は同じ並びが保たれる。
    final suggestions = ref.watch(initialChatSuggestionsProvider);

    // Remote Config でサジェストをすべて無効化した場合は、見出しごと表示しない
    if (suggestions.isEmpty) {
      return const SizedBox.shrink();
    }

    final title = Text(
      '質問してみましょう',
      style: Theme.of(context).textTheme.titleMedium,
    );

    return FadeTransition(
      opacity: _fadeAnimation,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            Padding(
              padding: EdgeInsets.only(
                left: 16 + MediaQuery.of(context).viewPadding.left,
                right: 16 + MediaQuery.of(context).viewPadding.right,
              ),
              child: title,
            ),
            SizedBox(
              height: 136,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                primary: false,
                padding: EdgeInsets.only(
                  left: 16 + MediaQuery.of(context).viewPadding.left,
                  right: 16 + MediaQuery.of(context).viewPadding.right,
                ),
                itemBuilder: (context, index) {
                  final suggestion = suggestions[index];
                  return _SuggestionCard(
                    icon: suggestion.icon.iconData,
                    label: suggestion.label,
                    onTap: () => widget.onSuggestionSelected(suggestion.label),
                  );
                },
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemCount: suggestions.length,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SuggestionCard extends StatelessWidget {
  const _SuggestionCard({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final indicatorIcon = Icon(
      icon,
      color: Theme.of(context).colorScheme.primary,
    );
    final bodyText = Text(
      label,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurface,
      ),
    );

    return SizedBox(
      width: 240,
      child: Card(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
        ),
        child: InkWell(
          onTap: () {
            HapticFeedbackHelper.onSuggestionTap();
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [
                indicatorIcon,
                bodyText,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UserChatBubble extends StatelessWidget {
  const _UserChatBubble({
    required this.message,
  });

  /// ユーザーの発言は社内標準様式で表示する。
  static const ChatBubbleDesign _design = ChatBubbleDesign.corporateStandard;

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final bodyText = Text(
      message.content,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurface,
      ),
    );
    final bubbleColor = Theme.of(context).colorScheme.primaryContainer;
    final bubble = _design.buildBubble(
      context: context,
      backgroundColor: bubbleColor,
      child: bodyText,
      seed: message.id.hashCode,
    );

    final bubbleWithPointer = _design.shouldWithPointer
        ? Stack(
            clipBehavior: Clip.none,
            children: [
              bubble,
              Positioned(
                right: -10,
                top: 12,
                child: _BubblePointer(
                  color: bubbleColor,
                  direction: _BubblePointerDirection.right,
                ),
              ),
            ],
          )
        : bubble;

    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: 4,
      children: [
        bubbleWithPointer,
      ],
    );
  }
}

class _AiChatBubble extends ConsumerWidget {
  const _AiChatBubble({
    required this.message,
    required this.isLastMessage,
  });

  final ChatMessage message;

  /// 会話の最後のメッセージかどうか
  final bool isLastMessage;

  /// カヴィヴァラさん(AI)の発言は毛並み(猫毛様式)で表示する。
  static const ChatBubbleDesign _design = ChatBubbleDesign.catFur;

  /// 注意書きアイコンを添えるかどうか。
  ///
  /// 注意書きは会話の最後がカヴィヴァラさんの発言のときだけ添える。
  /// 発言ごとに繰り返すと会話が読みづらくなるため、直近の回答にのみ表示する。
  /// また、回答の生成中は内容が出そろってから表示する。
  ///
  /// アイコンの有無で発言の下側に必要な余白が変わるため、呼び出し元でも
  /// この判定を参照できるようにしている。
  static bool showsCaution(
    ChatMessage message, {
    required bool isLastMessage,
  }) => isLastMessage && !message.isStreaming;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cavivaraProfile = ref.watch(cavivaraProfileProvider);
    final textColor = CatFurBubblePainter.recommendedForegroundColor(
      Theme.of(context).brightness,
    );
    final indicatorColor = Theme.of(context).colorScheme.primary;

    Widget bodyText;
    if (message.isStreaming && message.content.isEmpty) {
      // 考え中は、返答を生成している様子を文字列のスケルトンで表現する。
      final skeletonTextStyle = Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(color: textColor);
      bodyText = Skeletonizer(
        child: Text(
          '${cavivaraProfile.displayName}が考えています',
          style: skeletonTextStyle,
        ),
      );
    } else {
      final textWidget = Text(
        message.content,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: textColor,
        ),
      );

      if (message.isStreaming) {
        bodyText = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: textWidget),
            const SizedBox(width: 8),
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(indicatorColor),
              ),
            ),
          ],
        );
      } else {
        bodyText = textWidget;
      }
    }

    final bubbleColor = Theme.of(context).colorScheme.surfaceContainer;

    final bubble = _design.buildBubble(
      context: context,
      backgroundColor: bubbleColor,
      child: bodyText,
      seed: message.id.hashCode,
    );

    final bubbleWithPointer = _design.shouldWithPointer
        ? Stack(
            clipBehavior: Clip.none,
            children: [
              bubble,
              Positioned(
                left: -10,
                top: 12,
                child: _BubblePointer(
                  color: bubbleColor,
                  direction: _BubblePointerDirection.left,
                ),
              ),
            ],
          )
        : bubble;

    final avatar = Semantics(
      label: 'カヴィヴァラさんのアイコン',
      image: true,
      child: SizedBox(
        width: 56,
        height: 56,
        child: Transform.flip(
          flipX: true,
          child: AnimatedCavivara(
            strokeColor: Theme.of(context).colorScheme.onSurface,
            // 輪郭内側を吹き出しの最内層グレーと同じ色で塗りつぶす。
            fillColor: CatFurBubblePainter.innerSilhouetteColor(
              Theme.of(context).brightness,
            ),
            // 画面上で約1.2px相当の線になるよう、表示サイズ(56)から
            // ソース画像座標系(幅2308)へ換算する。
            strokeWidth: 1.2 * 2308 / 56,
          ),
        ),
      ),
    );

    final shouldShowCaution = showsCaution(
      message,
      isLastMessage: isLastMessage,
    );
    // 会話の流れを邪魔しないよう、普段は小さなアイコンだけを置き、
    // タップしたときにダイアログで注意書きを表示する。
    final cautionButton = shouldShowCaution
        ? IconButton(
            onPressed: () => unawaited(
              AiAnswerCautionDialog.show(
                context,
                caution: ref.read(currentAiAnswerCautionProvider),
              ),
            ),
            icon: const Icon(Icons.info_outline),
            iconSize: 16,
            color: Theme.of(context).colorScheme.onSurface.withAlpha(100),
            tooltip: '回答についての注意を見る',
            // アイコン自体は小さいため、Material の最小インタラクションサイズ
            // (48dp) をタップ領域として確保する。
            // アイコンの見た目の位置は吹き出しの左端に揃える。
            padding: const EdgeInsets.only(left: 8),
            alignment: Alignment.centerLeft,
            constraints: const BoxConstraints(
              minWidth: kMinInteractiveDimension,
              minHeight: kMinInteractiveDimension,
            ),
          )
        : null;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          avatar,
          const SizedBox(width: 8),
          Flexible(
            // アイコンに対して吹き出しを少し下げつつ、上下の余白を揃える。
            // ただし注意書きアイコンはタップ領域として上下に余白を内包するため、
            // 添えるときは下側の余白を重ねて設けない。
            child: Padding(
              padding: EdgeInsets.only(
                top: 8,
                bottom: cautionButton == null ? 8 : 0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  bubbleWithPointer,
                  ?cautionButton,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AppChatBubble extends StatelessWidget {
  const _AppChatBubble({
    required this.message,
  });

  /// アプリ(システム)の発言は社内標準様式で表示する。
  static const ChatBubbleDesign _design = ChatBubbleDesign.corporateStandard;

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final bodyText = Text(
      message.content,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurface.withAlpha(150),
      ),
    );
    final bubbleColor = Theme.of(
      context,
    ).colorScheme.surfaceContainer.withAlpha(100);
    final bubble = _design.buildBubble(
      context: context,
      backgroundColor: bubbleColor,
      child: bodyText,
      seed: message.id.hashCode,
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: 4,
      children: [
        Expanded(child: bubble),
      ],
    );
  }
}

enum _BubblePointerDirection { left, right }

class _BubblePointer extends StatelessWidget {
  const _BubblePointer({
    required this.color,
    required this.direction,
  });

  final Color color;
  final _BubblePointerDirection direction;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _BubblePointerPainter(
        color: color,
        direction: direction,
      ),
      size: const Size(10, 8),
    );
  }
}

class _BubblePointerPainter extends CustomPainter {
  _BubblePointerPainter({
    required this.color,
    required this.direction,
  });

  final Color color;
  final _BubblePointerDirection direction;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final Path path;
    switch (direction) {
      case _BubblePointerDirection.left:
        path = Path()
          ..moveTo(size.width, 0)
          ..lineTo(0, size.height / 2)
          ..lineTo(size.width, size.height)
          ..close();
      case _BubblePointerDirection.right:
        path = Path()
          ..moveTo(0, 0)
          ..lineTo(size.width, size.height / 2)
          ..lineTo(0, size.height)
          ..close();
    }

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _BubblePointerPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.direction != direction;
  }
}
