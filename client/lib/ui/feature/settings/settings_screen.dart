import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:house_worker/data/definition/app_definition.dart';
import 'package:house_worker/data/definition/app_feature.dart';
import 'package:house_worker/data/model/user_profile.dart';
import 'package:house_worker/data/service/app_info_service.dart';
import 'package:house_worker/data/service/auth_service.dart';
import 'package:house_worker/data/service/firebase_installations_service.dart';
import 'package:house_worker/data/service/remote_config_service.dart';
import 'package:house_worker/ui/component/haptic_feedback_helper.dart';
import 'package:house_worker/ui/component/supporter_title_extension.dart';
import 'package:house_worker/ui/component/supporter_title_image.dart';
import 'package:house_worker/ui/feature/auth/account_link_presenter.dart';
import 'package:house_worker/ui/feature/auth/account_link_screen.dart';
import 'package:house_worker/ui/feature/settings/debug_screen.dart';
import 'package:house_worker/ui/feature/settings/section_header.dart';
import 'package:house_worker/ui/feature/settings/submit_feedback_screen.dart';
import 'package:house_worker/ui/feature/settings/support_cavivara_presenter.dart';
import 'package:house_worker/ui/feature/settings/support_cavivara_screen.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:url_launcher/url_launcher.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  static const name = 'SettingsScreen';

  static MaterialPageRoute<SettingsScreen> route() =>
      MaterialPageRoute<SettingsScreen>(
        builder: (_) => const SettingsScreen(),
        settings: const RouteSettings(name: name),
      );

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  /// この表示中、アカウント引き継ぎの案内に NEW の印を出すか否か。
  ///
  /// 画面を開いた時点の未読状態を保持し、表示中は変えない。開いた直後に既読として
  /// 記録するため、プロバイダーをそのまま監視すると、NEW が一瞬だけ出て消える。
  /// それでは印をたどって来たユーザーが、どの項目が新しいのかを見られない。
  bool _showAccountLinkGuideMark = false;

  @override
  void initState() {
    super.initState();

    unawaited(_markAccountLinkGuideAsSeen());
  }

  /// 開いた時点の未読状態を取り込み、案内を見たものとして記録する。
  ///
  /// ユーザー情報はこの画面の先頭に表示されるため、画面を開いた時点で案内は
  /// 読まれたものとして扱う。
  Future<void> _markAccountLinkGuideAsSeen() async {
    // 記録より先に未読状態を読む。記録した後では、必ず既読になっている。
    final bool hasUnread;
    try {
      hasUnread = await ref.read(hasUnreadAccountLinkGuideProvider.future);
    } on Exception {
      // 取得に失敗した場合は印を出さない。設定画面の他の項目は表示できるため、
      // 画面ごと失敗させない。
      return;
    }

    if (!mounted) {
      return;
    }

    setState(() {
      _showAccountLinkGuideMark = hasUnread;
    });

    // 記録できなかった場合はメニューに印が残るだけで、次に開いたときに改めて
    // 記録を試みる。失敗はプレゼンター側で握りつぶす。
    await ref.read(accountLinkGuideSeenMarkerProvider.notifier).markAsSeen();
  }

  @override
  Widget build(BuildContext context) {
    final userProfileAsync = ref.watch(currentUserProfileProvider);

    // 取得に失敗した場合や機能が有効化されていない場合は false となり、引き継ぎの
    // 導線を出さない。
    final canLinkAccount = ref.watch(canLinkAccountProvider).value ?? false;

    // Production-Release Suite では Remote Config でデバッグ機能の表示可否を制御する。
    // それ以外の Suite では常に表示する。
    final showDebugFeature =
        !useRemoteConfigForShowDebugFeature ||
        ref.watch(showDebugFeatureOnProdReleaseProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
      body: userProfileAsync.when(
        data: (userProfile) {
          if (userProfile == null) {
            return const Center(child: Text('ユーザー情報が取得できませんでした'));
          }

          return ListView(
            children: [
              const SectionHeader(title: 'ユーザー情報'),
              _buildUserInfoTile(
                context,
                userProfile,
                canLinkAccount: canLinkAccount,
                hasUnreadAccountLinkGuide: _showAccountLinkGuideMark,
              ),
              const _SupporterTitleDisplayTile(),
              const Divider(),
              const SectionHeader(title: 'アプリについて'),
              const _ReviewAppTile(),
              const _FeedbackTile(),
              _buildShareAppTile(context),
              _buildTermsOfServiceTile(context),
              _buildPrivacyPolicyTile(context),
              _buildLicenseTile(context),
              const Divider(),
              if (showDebugFeature) ...[
                const SectionHeader(title: 'デバッグ'),
                _buildDebugTile(context),
              ],
              const _AppVersionTile(),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => Center(child: Text('エラーが発生しました: $error')),
      ),
    );
  }

  Widget _buildUserInfoTile(
    BuildContext context,
    UserProfile userProfile, {
    required bool canLinkAccount,
    required bool hasUnreadAccountLinkGuide,
  }) {
    final String titleText;
    final Widget? subtitle;
    final Widget? trailing;
    final VoidCallback? onTap;
    Widget leading;

    switch (userProfile) {
      case UserProfileWithGoogleAccount(
        displayName: final displayName,
        email: final email,
        photoUrl: final photoUrl,
      ):
        leading = photoUrl != null
            ? CircleAvatar(
                backgroundImage: NetworkImage(photoUrl),
                radius: 20,
              )
            : const Icon(Icons.person);
        titleText = displayName ?? '名前未設定';
        subtitle = email != null ? Text(email) : null;
        trailing = null;
        onTap = null;

      case UserProfileWithAppleAccount(
        displayName: final displayName,
        email: final email,
      ):
        leading = const FaIcon(FontAwesomeIcons.apple);
        titleText = displayName ?? '名前未設定';
        subtitle = email != null ? Text(email) : null;
        trailing = null;
        onTap = null;

      case UserProfileAnonymous():
        leading = const Icon(Icons.person);
        titleText = 'ゲストユーザー';

        // 引き継げる場合は、タップすると何ができるのかをその場で分かるようにし、
        // 引き継ぎ画面へ進む導線にする。機能が有効化されていない場合は、これまで
        // どおりゲストユーザーの説明だけを表示する。
        if (canLinkAccount) {
          subtitle = const Text('アプリを入れ直しても、同じアカウントで入れます');
          trailing = hasUnreadAccountLinkGuide
              ? const _NewGuideTrailing()
              : const _MoveScreenTrailingIcon();
          onTap = () {
            HapticFeedbackHelper.lightImpact();
            Navigator.of(context).push(AccountLinkScreen.route());
          };

          break;
        }

        subtitle = null;
        trailing = null;
        onTap = () {
          HapticFeedbackHelper.lightImpact();
          _showAnonymousUserInfoDialog(context);
        };
    }

    return ListTile(
      leading: leading,
      title: Text(titleText),
      subtitle: subtitle,
      trailing: trailing,
      onTap: onTap,
    );
  }

  Widget _buildShareAppTile(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.share),
      title: const Text('友達に教える'),
      onTap: () {
        HapticFeedbackHelper.lightImpact();
        // シェア機能
        SharePlus.instance.share(
          ShareParams(
            text: 'プレクトラム結社公式キャラクターのカヴィヴァラさんとお話ししてみませんか？ https://example.com/',
            title: 'カヴィヴァラチャット',
          ),
        );
      },
    );
  }

  Widget _buildTermsOfServiceTile(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.description),
      title: const Text('利用規約'),
      trailing: const _OpenTrailingIcon(),
      onTap: () async {
        HapticFeedbackHelper.lightImpact();
        // 利用規約ページへのリンク
        final url = Uri.parse(termsOfServiceUrl);
        final launched = await launchUrl(url);

        if (!launched && context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('URLを開けませんでした')));
        }
      },
    );
  }

  Widget _buildPrivacyPolicyTile(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.privacy_tip),
      title: const Text('プライバシーポリシー'),
      trailing: const _OpenTrailingIcon(),
      onTap: () async {
        HapticFeedbackHelper.lightImpact();
        // プライバシーポリシーページへのリンク
        final url = Uri.parse(privacyPolicyUrl);
        final launched = await launchUrl(url);

        if (!launched && context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('URLを開けませんでした')));
        }
      },
    );
  }

  Widget _buildLicenseTile(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.description_outlined),
      title: const Text('ライセンス'),
      trailing: const _MoveScreenTrailingIcon(),
      onTap: () {
        HapticFeedbackHelper.lightImpact();
        // ライセンス表示画面へ遷移
        showLicensePage(
          context: context,
          applicationName: 'カヴィヴァラチャット',
          applicationLegalese: '2025 colomney',
        );
      },
    );
  }

  Widget _buildDebugTile(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.bug_report),
      title: const Text('デバッグ画面'),
      trailing: const _MoveScreenTrailingIcon(),
      onTap: () {
        HapticFeedbackHelper.lightImpact();
        Navigator.of(context).push(DebugScreen.route());
      },
    );
  }

  /// ゲストユーザーの説明ダイアログを表示する。
  ///
  /// アカウントでログインする機能は未提供のため、今後実装予定であることと、
  /// アンインストールすると履歴が消える点を説明する。
  void _showAnonymousUserInfoDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('ゲストユーザーについて'),
          content: const Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('現在、ゲストとしてアプリを利用しています。'),
              SizedBox(height: 8),
              Text(
                'アプリをアンインストールすると、これまでのVP(ヴィヴァポイント)の履歴などが消えてしまいますので、ご注意ください。',
              ),
              SizedBox(height: 8),
              Text('アカウントを登録・ログインする機能は、今後追加される予定です。'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('閉じる'),
            ),
          ],
        );
      },
    );
  }
}

class _ReviewAppTile extends StatelessWidget {
  const _ReviewAppTile();

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.star),
      title: const Text('アプリをレビューする'),
      trailing: const _OpenTrailingIcon(),
      // アプリ内レビューは表示回数に制限があるため、ストアに移動するようにしている
      onTap: () {
        HapticFeedbackHelper.lightImpact();
        InAppReview.instance.openStoreListing(appStoreId: appStoreId);
      },
    );
  }
}

class _FeedbackTile extends StatelessWidget {
  const _FeedbackTile();

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.feedback),
      title: const Text('ご意見・ご要望'),
      trailing: const _MoveScreenTrailingIcon(),
      onTap: () {
        HapticFeedbackHelper.lightImpact();
        Navigator.of(context).push(SubmitFeedbackScreen.route());
      },
    );
  }
}

class _OpenTrailingIcon extends StatelessWidget {
  const _OpenTrailingIcon();

  @override
  Widget build(BuildContext context) {
    return const Icon(Icons.open_in_browser);
  }
}

/// まだ見ていない案内があることを示す印と、画面遷移を示す矢印を並べた表示。
///
/// ホーム画面のメニューの印をたどって来たユーザーが、どの項目が新しいのかを
/// その場で見分けられるようにする。印は一度この画面を開くと消える。
class _NewGuideTrailing extends StatelessWidget {
  const _NewGuideTrailing();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // 印の色は、ホーム画面のメニューの印と同じ系統の色に合わせる。既定のエラー色の
    // ままだと、不具合や警告を知らせているように見えてしまう。
    final newLabel = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        'NEW',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onTertiaryContainer,
          fontWeight: FontWeight.bold,
        ),
      ),
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        newLabel,
        const Padding(
          padding: EdgeInsets.only(left: 8),
          child: _MoveScreenTrailingIcon(),
        ),
      ],
    );
  }
}

class _MoveScreenTrailingIcon extends StatelessWidget {
  const _MoveScreenTrailingIcon();

  @override
  Widget build(BuildContext context) {
    return const Icon(Icons.arrow_forward_ios, size: 16);
  }
}

class _AppVersionTile extends ConsumerWidget {
  const _AppVersionTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appVersionAsync = ref.watch(currentAppVersionProvider);

    // バージョン名と Install ID で共通の Typography を使用する。
    final labelStyle = Theme.of(
      context,
    ).textTheme.labelLarge!.copyWith(color: Theme.of(context).dividerColor);

    final versionString = appVersionAsync.when(
      data: (appVersion) =>
          'バージョン: ${appVersion.version} (${appVersion.buildNumber})',
      loading: () => 'バージョン: n.n.n (nnn)',
      error: (_, _) => 'バージョン情報を取得できませんでした',
    );
    final versionText = Skeletonizer(
      enabled: appVersionAsync.isLoading,
      child: Text(versionString, style: labelStyle),
    );

    return Center(
      child: SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              versionText,
              const SizedBox(height: 8),
              _InstallationId(labelStyle: labelStyle),
            ],
          ),
        ),
      ),
    );
  }
}

/// Firebase Installation ID を表示し、コピーボタンを提供するウィジェット
class _InstallationId extends ConsumerWidget {
  const _InstallationId({required this.labelStyle});

  final TextStyle labelStyle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final installationIdAsync = ref.watch(firebaseInstallationIdProvider);

    final installationId = installationIdAsync.whenOrNull(data: (id) => id);
    final installationIdString = installationIdAsync.when(
      data: (id) => 'Install ID: $id',
      loading: () => 'Install ID: nnnnnnnnnnnnnnnnnnnnnn',
      error: (_, _) => 'Install ID を取得できませんでした',
    );
    final installationIdText = Skeletonizer(
      enabled: installationIdAsync.isLoading,
      child: Text(
        installationIdString,
        style: labelStyle,
        textAlign: TextAlign.center,
      ),
    );

    if (installationId == null) {
      return installationIdText;
    }

    // コピーボタンの横幅。左側にも同じ幅の余白を設けて、テキストを中央に見せる。
    const copyButtonSize = 32.0;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 右側のコピーボタンと釣り合いを取り、テキストを中央に配置する。
        const SizedBox(width: copyButtonSize),
        Flexible(child: installationIdText),
        SizedBox(
          width: copyButtonSize,
          child: IconButton(
            icon: const Icon(Icons.copy, size: 16),
            color: labelStyle.color,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            tooltip: 'Install ID をコピー',
            onPressed: () => _copyInstallationId(context, installationId),
          ),
        ),
      ],
    );
  }

  Future<void> _copyInstallationId(
    BuildContext context,
    String installationId,
  ) async {
    HapticFeedbackHelper.lightImpact();

    await Clipboard.setData(ClipboardData(text: installationId));

    if (!context.mounted) {
      return;
    }

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Install ID をコピーしました')));
  }
}

/// 称号表示タイル
class _SupporterTitleDisplayTile extends ConsumerWidget {
  const _SupporterTitleDisplayTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final presenterState = ref.watch(supportCavivaraPresenterProvider);

    return presenterState.when(
      data: (state) {
        return ListTile(
          leading: SupporterTitleImage(
            title: state.currentTitle,
          ),
          title: const Text('応援ステータス'),
          subtitle: Text(
            '${state.totalVP}VP - ${state.currentTitle.displayName}',
          ),
          trailing: const _MoveScreenTrailingIcon(),
          onTap: () {
            HapticFeedbackHelper.lightImpact();
            Navigator.of(context).push(SupportCavivaraScreen.route());
          },
        );
      },
      loading: () => const ListTile(
        leading: CircularProgressIndicator(),
        title: Text('応援ステータス'),
        subtitle: Text('読み込み中...'),
      ),
      error: (error, stack) => const ListTile(
        leading: Icon(Icons.error),
        title: Text('応援ステータス'),
        subtitle: Text('読み込みエラー'),
      ),
    );
  }
}
