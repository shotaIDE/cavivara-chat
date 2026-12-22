import 'package:house_worker/data/model/chat_mode.dart';
import 'package:material_ui/material_ui.dart';

extension ChatModeExtension on ChatMode {
  String get displayName {
    switch (this) {
      case ChatMode.plectrumSocietyMaster:
        return '結社マスター';
      case ChatMode.chitChatMaster:
        return '雑談マスター';
    }
  }

  /// チャット画面のタイトル部分に表示する短いラベル
  String get shortLabel {
    switch (this) {
      case ChatMode.plectrumSocietyMaster:
        return '結社マスター';
      case ChatMode.chitChatMaster:
        return '雑談マスター';
    }
  }

  String get description {
    switch (this) {
      case ChatMode.plectrumSocietyMaster:
        return 'プレクトラム結社の内部事情や演奏会について知りたい場合に指定します。';
      case ChatMode.chitChatMaster:
        return '雑談をしたい場合に指定します。';
    }
  }

  /// チャット画面のタイトル部分に表示する、モードを象徴するバッジの色。
  ///
  /// 結社マスターモードは赤、雑談マスターモードは青で表現する。
  Color get badgeColor {
    switch (this) {
      case ChatMode.plectrumSocietyMaster:
        return const Color(0xFFFF3B30);
      case ChatMode.chitChatMaster:
        return const Color(0xFF0A84FF);
    }
  }
}
