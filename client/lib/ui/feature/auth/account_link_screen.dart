import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:house_worker/data/model/sign_in_result.dart';
import 'package:house_worker/ui/component/color.dart';
import 'package:house_worker/ui/component/haptic_feedback_helper.dart';
import 'package:house_worker/ui/feature/auth/account_link_presenter.dart';
import 'package:material_ui/material_ui.dart';

/// ゲストユーザーが、外部アカウントを結びつける画面。
///
/// 匿名アカウントに外部アカウントを結びつける (link) ため、いま使っているアカウント
/// はそのまま保たれる。サインインし直す導線にはしていない。別のアカウントで
/// サインインすると、それまでのアカウントに戻れなくなるためである。
///
/// 引き継げるのはアカウントであって、VPや称号ではない。これらは端末内にのみ
/// 保存されているため、結びつけても別の端末には現れない。この点を取り違えると
/// 「引き継いだのにVPが消えた」と受け取られるため、画面にも明示する。
class AccountLinkScreen extends ConsumerStatefulWidget {
  const AccountLinkScreen({super.key});

  static const name = 'AccountLinkScreen';

  static MaterialPageRoute<AccountLinkScreen> route() =>
      MaterialPageRoute<AccountLinkScreen>(
        builder: (_) => const AccountLinkScreen(),
        settings: const RouteSettings(name: name),
      );

  @override
  ConsumerState<AccountLinkScreen> createState() => _AccountLinkScreenState();
}

class _AccountLinkScreenState extends ConsumerState<AccountLinkScreen> {
  /// 引き継ぎの実行中か否か。
  ///
  /// 実行中に再度押されると、提供元の画面が二重に開くため押せなくする。
  bool _isLinking = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final description = Text(
      'GoogleまたはAppleのアカウントを結びつけると、カヴィヴァラさんが結社の名簿に控えてくれます。'
      'アプリを入れ直したり、端末を変えたりしても、同じアカウントで入り直せます。',
      style: theme.textTheme.bodyLarge,
    );

    const scopeNote = _ScopeNote();

    final googleButton = _LinkButton(
      icon: const FaIcon(FontAwesomeIcons.google, size: 20),
      label: 'Googleアカウントで引き継ぐ',
      backgroundColor: theme.colorScheme.surfaceContainerHighest,
      foregroundColor: theme.colorScheme.onSurface,
      onPressed: _isLinking ? null : _linkWithGoogle,
    );

    final appleButton = _LinkButton(
      icon: const FaIcon(FontAwesomeIcons.apple, size: 20),
      label: 'Appleアカウントで引き継ぐ',
      backgroundColor: signInWithAppleBackgroundColor(context),
      foregroundColor: signInWithAppleForegroundColor(context),
      onPressed: _isLinking ? null : _linkWithApple,
    );

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        description,
        const Padding(
          padding: EdgeInsets.only(top: 24),
          child: scopeNote,
        ),
        Padding(
          padding: const EdgeInsets.only(top: 32),
          child: googleButton,
        ),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: appleButton,
        ),
      ],
    );

    final safeAreaPadding = MediaQuery.paddingOf(context);

    // 結びつけの最中はこの画面を閉じさせない。閉じると実行中かどうかの状態が
    // 失われ、開き直すことで二重に実行できてしまう。閉じている間に終わった場合は、
    // 成功の知らせも出せない。
    // 型引数を明示する。推論に委ねるとコールバックの引数から決まり、どの型として
    // 構築されるかがソースから読み取れない。
    return PopScope<Object?>(
      canPop: !_isLinking,
      onPopInvokedWithResult: _onPopInvoked,
      child: Scaffold(
        appBar: AppBar(title: const Text('アカウントの引き継ぎ')),
        body: SingleChildScrollView(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              24 + safeAreaPadding.left,
              24,
              24 + safeAreaPadding.right,
              24 + safeAreaPadding.bottom,
            ),
            child: body,
          ),
        ),
      ),
    );
  }

  /// 閉じる操作が止められた場合に、待ってほしいことを伝える。
  ///
  /// 止められたことが分からないと、操作を受け付けない画面に見えてしまう。
  void _onPopInvoked(bool didPop, Object? result) {
    if (didPop || !mounted) {
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('カヴィヴァラさんが名簿に書き写しています。終わるまでお待ちください。')),
    );
  }

  Future<void> _linkWithGoogle() async {
    HapticFeedbackHelper.lightImpact();

    await _link(
      () => ref.read(accountLinkPresenterProvider.notifier).linkWithGoogle(),
      toMessage: _googleExceptionMessage,
    );
  }

  Future<void> _linkWithApple() async {
    HapticFeedbackHelper.lightImpact();

    await _link(
      () => ref.read(accountLinkPresenterProvider.notifier).linkWithApple(),
      toMessage: _appleExceptionMessage,
    );
  }

  /// 引き継ぎを実行し、結果に応じた文言を表示する。
  ///
  /// 失敗したときの文言は、提供元ごとに異なる例外型から組み立てる。中断した場合は
  /// ユーザー自身が取りやめた操作であるため、何も表示しない。
  Future<void> _link(
    Future<void> Function() link, {
    required String? Function(Exception) toMessage,
  }) async {
    // ボタンを押せなくするのは次の再描画からであるため、それより前に連続して
    // 押されると二重に実行されうる。入口でも実行中かを確かめる。
    if (_isLinking) {
      return;
    }

    setState(() {
      _isLinking = true;
    });

    try {
      await link();
    } on Exception catch (e) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isLinking = false;
      });

      final message = toMessage(e);
      if (message == null) {
        return;
      }

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));

      return;
    }

    if (!mounted) {
      return;
    }

    // 画面を閉じた後も知らせを出せるよう、閉じる前に取得しておく。閉じた後では
    // この画面の `context` から辿れなくなる。
    final scaffoldMessenger = ScaffoldMessenger.of(context);

    // 引き継いだ後のこの画面は、できることがない状態で残るため閉じる。設定画面の
    // ユーザー情報の表示は、結びつけたアカウントのものに自動で切り替わる。
    Navigator.of(context).pop();

    scaffoldMessenger.showSnackBar(
      const SnackBar(
        content: Text('カヴィヴァラさんが名簿に控えてくれました。'),
      ),
    );
  }

  /// 中断した場合は null を返し、何も表示しないことを表す。
  String? _googleExceptionMessage(Exception exception) {
    if (exception is! LinkWithGoogleException) {
      return _uncategorizedMessage;
    }

    return switch (exception) {
      LinkWithGoogleExceptionCancelled() => null,
      LinkWithGoogleExceptionAlreadyInUse() => _alreadyInUseMessage,
      LinkWithGoogleExceptionUncategorized() => _uncategorizedMessage,
    };
  }

  /// 中断した場合は null を返し、何も表示しないことを表す。
  String? _appleExceptionMessage(Exception exception) {
    if (exception is! LinkWithAppleException) {
      return _uncategorizedMessage;
    }

    return switch (exception) {
      LinkWithAppleExceptionCancelled() => null,
      LinkWithAppleExceptionAlreadyInUse() => _alreadyInUseMessage,
      LinkWithAppleExceptionUncategorized() => _uncategorizedMessage,
    };
  }

  static const _alreadyInUseMessage =
      'そのアカウントは、すでに別の名簿に控えられています。別のアカウントでお試しください。';

  static const _uncategorizedMessage =
      'カヴィヴァラさんが名簿に書き写すのに手間取ってしまったようです。少し間をおいて、もう一度お試しください。';
}

/// 引き継ぎで何がどうなるのかを伝える注記。
///
/// 「ログイン」と聞くと記録が作り直されると受け取られかねないため、いまの記録が
/// そのまま残ることを明示する。併せて、VPや称号は端末内にのみ保存されており、
/// 結びつけても別の端末には現れないことを書く。引き継げる範囲を実態より広く
/// 受け取られると、端末を変えたときに失望させることになる。
class _ScopeNote extends StatelessWidget {
  const _ScopeNote();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final note = Text(
      '結びつけても、いまの会話や記録はそのままです。'
      'ただし、VP（ヴィヴァポイント）や称号はこの端末に保存されているため、別の端末には引き継がれません。',
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onSecondaryContainer,
      ),
    );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.inventory_2_outlined,
            size: 20,
            color: theme.colorScheme.onSecondaryContainer,
          ),
          const SizedBox(width: 12),
          Expanded(child: note),
        ],
      ),
    );
  }
}

/// 提供元ごとの引き継ぎボタン。
///
/// 提供元の指定に沿った配色を外から与えられるようにしている。
class _LinkButton extends StatelessWidget {
  const _LinkButton({
    required this.icon,
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.onPressed,
  });

  final Widget icon;
  final String label;
  final Color backgroundColor;
  final Color foregroundColor;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return ElevatedButton.icon(
      onPressed: onPressed,
      icon: icon,
      label: Text(label),
      style: ElevatedButton.styleFrom(
        backgroundColor: backgroundColor,
        foregroundColor: foregroundColor,
        padding: const EdgeInsets.symmetric(vertical: 16),
      ),
    );
  }
}
