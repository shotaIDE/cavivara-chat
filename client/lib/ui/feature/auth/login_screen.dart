import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:house_worker/data/definition/app_definition.dart';
import 'package:house_worker/data/model/sign_in_result.dart';
import 'package:house_worker/ui/component/cavivara_avatar.dart';
import 'package:house_worker/ui/component/color.dart';
import 'package:house_worker/ui/feature/auth/account_link_presenter.dart';
import 'package:house_worker/ui/feature/auth/login_presenter.dart';
import 'package:house_worker/ui/feature/home/home_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  static const name = 'LoginScreen';

  static MaterialPageRoute<LoginScreen> route() =>
      MaterialPageRoute<LoginScreen>(
        builder: (_) => const LoginScreen(),
        settings: const RouteSettings(name: name),
      );

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  @override
  Widget build(BuildContext context) {
    final continueWithoutAccountButton = ElevatedButton(
      onPressed: _startWithoutAccount,
      style: ElevatedButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 32),
      ),
      child: const Text('はじめる'),
    );

    // 引き継ぎ機能が有効な場合のみ、結びつけたアカウントで入り直す導線を出す。
    // 機能が無効な間は結びつけたアカウント自体が存在しないため、出しても入れない。
    final canSignInWithAccount = ref.watch(canSignInWithAccountProvider);

    final children = <Widget>[
      Text(
        'カヴィヴァラチャット',
        style: Theme.of(context).textTheme.headlineMedium,
      ),
      const SizedBox(height: 16),
      const CavivaraAvatar(
        size: 160,
      ),
      const SizedBox(height: 32),
      Text(
        'カヴィヴァラさんと\n楽しくおしゃべりしよう',
        style: Theme.of(context).textTheme.bodyLarge,
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 60),
      continueWithoutAccountButton,
      if (canSignInWithAccount) ...[
        const SizedBox(height: 24),
        const _SignInWithAccountSection(),
      ],
      const SizedBox(height: 32),
      const _AgreementText(),
    ];

    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          // 横向きなどで縦幅が足りない場合はスクロールできるようにしつつ、
          // 縦幅に余裕がある場合は従来どおり中央に配置する。
          // セーフエリア分の余白はスクロール内容側の余白に含めることで、
          // スクロール中はコンテンツがセーフエリア外にも描画されるようにする。
          final safeAreaPadding = MediaQuery.paddingOf(context);

          return SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  32 + safeAreaPadding.left,
                  24 + safeAreaPadding.top,
                  32 + safeAreaPadding.right,
                  24 + safeAreaPadding.bottom,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: children,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _startWithoutAccount() async {
    await ref.read(startResultProvider.notifier).startWithoutAccount();

    if (!mounted) {
      return;
    }

    await Navigator.of(context).pushReplacement(
      HomeScreen.route(),
    );
  }
}

/// 引き継いだアカウントで入り直すための区画。
///
/// 新規のユーザーが迷わないよう、「はじめる」より下に、控えめな見た目で置く。
/// アプリを入れ直した人だけが使う導線であり、初めて開く人には不要なためである。
class _SignInWithAccountSection extends ConsumerStatefulWidget {
  const _SignInWithAccountSection();

  @override
  ConsumerState<_SignInWithAccountSection> createState() =>
      _SignInWithAccountSectionState();
}

class _SignInWithAccountSectionState
    extends ConsumerState<_SignInWithAccountSection> {
  /// サインインの実行中か否か。
  ///
  /// 実行中に再度押されると、提供元の画面が二重に開くため押せなくする。
  bool _isSigningIn = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final caption = Text(
      'アカウントを引き継いでいる場合',
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
      textAlign: TextAlign.center,
    );

    final googleButton = OutlinedButton.icon(
      onPressed: _isSigningIn ? null : _startWithGoogle,
      icon: const FaIcon(FontAwesomeIcons.google, size: 16),
      label: const Text('Googleアカウントで入る'),
    );

    final appleButton = OutlinedButton.icon(
      onPressed: _isSigningIn ? null : _startWithApple,
      icon: const FaIcon(FontAwesomeIcons.apple, size: 16),
      label: const Text('Appleアカウントで入る'),
      style: OutlinedButton.styleFrom(
        foregroundColor: signInWithAppleBackgroundColor(context),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        caption,
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: googleButton,
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: appleButton,
        ),
      ],
    );
  }

  Future<void> _startWithGoogle() async {
    await _signIn(
      () => ref.read(startResultProvider.notifier).startWithGoogle(),
      toMessage: _googleExceptionMessage,
    );
  }

  Future<void> _startWithApple() async {
    await _signIn(
      () => ref.read(startResultProvider.notifier).startWithApple(),
      toMessage: _appleExceptionMessage,
    );
  }

  /// サインインを実行し、成功した場合はホーム画面へ遷移する。
  ///
  /// 失敗したときの文言は、提供元ごとに異なる例外型から組み立てる。中断した場合は
  /// ユーザー自身が取りやめた操作であるため、何も表示しない。
  Future<void> _signIn(
    Future<void> Function() signIn, {
    required String? Function(Exception) toMessage,
  }) async {
    setState(() {
      _isSigningIn = true;
    });

    try {
      await signIn();
    } on Exception catch (e) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isSigningIn = false;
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

    await Navigator.of(context).pushReplacement(HomeScreen.route());
  }

  /// 中断した場合は null を返し、何も表示しないことを表す。
  String? _googleExceptionMessage(Exception exception) {
    if (exception is! SignInWithGoogleException) {
      return _uncategorizedMessage;
    }

    return switch (exception) {
      SignInWithGoogleExceptionCancelled() => null,
      SignInWithGoogleExceptionUncategorized() => _uncategorizedMessage,
    };
  }

  /// 中断した場合は null を返し、何も表示しないことを表す。
  String? _appleExceptionMessage(Exception exception) {
    if (exception is! SignInWithAppleException) {
      return _uncategorizedMessage;
    }

    return switch (exception) {
      SignInWithAppleExceptionCancelled() => null,
      SignInWithAppleExceptionUncategorized() => _uncategorizedMessage,
    };
  }

  static const _uncategorizedMessage =
      'カヴィヴァラさんが名簿を見つけられなかったようです。少し間をおいて、もう一度お試しください。';
}

/// 「はじめる」をタップして利用を開始すると、利用規約とプライバシーポリシーに
/// 同意したものとみなす旨を表示するウィジェット。
///
/// 「利用規約」「プライバシーポリシー」の文言はそれぞれのページへのリンクになっている。
class _AgreementText extends StatefulWidget {
  const _AgreementText();

  @override
  State<_AgreementText> createState() => _AgreementTextState();
}

class _AgreementTextState extends State<_AgreementText> {
  final _termsOfServiceRecognizer = TapGestureRecognizer();
  final _privacyPolicyRecognizer = TapGestureRecognizer();

  @override
  void initState() {
    super.initState();
    _termsOfServiceRecognizer.onTap = () => _launch(termsOfServiceUrl);
    _privacyPolicyRecognizer.onTap = () => _launch(privacyPolicyUrl);
  }

  @override
  void dispose() {
    _termsOfServiceRecognizer.dispose();
    _privacyPolicyRecognizer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final baseStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: Theme.of(context).colorScheme.onSurface,
    );
    final linkStyle = baseStyle?.copyWith(
      color: Theme.of(context).colorScheme.primary,
      decoration: TextDecoration.underline,
    );

    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          const TextSpan(text: '「はじめる」をタップして利用を開始すると、\n'),
          TextSpan(
            text: '利用規約',
            style: linkStyle,
            recognizer: _termsOfServiceRecognizer,
          ),
          const TextSpan(text: 'と'),
          TextSpan(
            text: 'プライバシーポリシー',
            style: linkStyle,
            recognizer: _privacyPolicyRecognizer,
          ),
          const TextSpan(text: 'に同意したものとみなされます。'),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }

  Future<void> _launch(String urlString) async {
    final url = Uri.parse(urlString);
    final launched = await launchUrl(url);

    if (!launched && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('URLを開けませんでした')));
    }
  }
}
