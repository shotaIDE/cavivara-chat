import 'package:material_ui/material_ui.dart';

/// 画面の遷移を購読するための RouteObserver。
///
/// 別の画面から戻ってきたことを検知する必要がある画面が購読する。会話画面は、
/// 祝福のダイアログを表示できないまま別の画面へ移った場合に、戻ってきた時点で
/// 表示を再開するために使う。
final appRouteObserver = RouteObserver<ModalRoute<Object?>>();
