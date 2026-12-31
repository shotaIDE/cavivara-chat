import 'package:house_worker/data/service/user_database_service.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'viva_point_repository.g.dart';

@riverpod
class VivaPointRepository extends _$VivaPointRepository {
  /// 直近の加算処理。
  ///
  /// Firestore への加算そのものは追記の操作であり、同時に書き込んでも失われない。
  /// 一方、画面に出す現在値は、加算前の値に足して求めるため、同時に走ると同じ値を
  /// もとにした加算同士で片方の結果が失われる。ログインボーナスとイベントのバッジの
  /// ように、別々の契機から同時に加算されうるため直列化する。
  Future<void> _lastAddPoint = Future<void>.value();

  /// 直近の加算を反映した後のVP。
  ///
  /// 加算のたびに読み出し直すと、そのぶん通信が増える。加算は追記で行っており、
  /// 加算後の値はこのリポジトリだけで決まるため、手元に持っておく。
  int? _latestPoint;

  @override
  Future<int> build() async {
    final userDatabaseService = ref.read(userDatabaseServiceProvider);

    final point = await userDatabaseService.getTotalVivaPoint();

    _latestPoint = point;

    return point;
  }

  /// VPを加算
  ///
  /// 同時に呼び出された場合でも、直前の加算の完了を待ってから実行することで、
  /// いずれの加算も失われないようにする。
  Future<int> addPoint(int delta) {
    // await をまたいで ref を使うと、その間にこのプロバイダーが破棄されて ref が
    // 無効化される場合がある。そのため、ref への参照は await より前に済ませる。
    final userDatabaseService = ref.read(userDatabaseServiceProvider);
    final currentPointFuture = future;

    final addPointFuture = _addPointAfter(
      _lastAddPoint,
      delta,
      userDatabaseService: userDatabaseService,
      currentPointFuture: currentPointFuture,
    );

    // 加算に失敗しても後続の加算を止めないよう、エラーを握った Future を次の
    // 待ち対象にする。呼び出し元には元の Future を返し、失敗は伝わるようにする。
    _lastAddPoint = addPointFuture.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );

    return addPointFuture;
  }

  Future<int> _addPointAfter(
    Future<void> previous,
    int delta, {
    required UserDatabaseService userDatabaseService,
    required Future<int> currentPointFuture,
  }) async {
    await previous;

    // 初回の読み出しが終わる前に加算された場合に限り、読み出しの完了を待つ。
    final currentPoint = _latestPoint ?? await currentPointFuture;
    final newPoint = currentPoint + delta;

    await userDatabaseService.addTotalVivaPoint(delta);

    _latestPoint = newPoint;

    if (!ref.mounted) {
      return newPoint;
    }

    state = AsyncValue.data(newPoint);

    return newPoint;
  }

  /// VPを設定
  Future<void> setPoint(int point) async {
    final userDatabaseService = ref.read(userDatabaseServiceProvider);

    await userDatabaseService.setTotalVivaPoint(point);

    _latestPoint = point;

    if (!ref.mounted) {
      return;
    }

    state = AsyncValue.data(point);
  }

  /// VPをリセット (デバッグ用)
  Future<void> reset() async {
    await setPoint(0);
  }
}
