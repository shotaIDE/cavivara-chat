import 'package:house_worker/data/service/user_database_service.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'viva_point_repository.g.dart';

@riverpod
class VivaPointRepository extends _$VivaPointRepository {
  /// 直近の加算処理。
  ///
  /// Firestore への加算そのものは追記の操作であり、同時に書き込んでも失われない。
  /// 一方、画面に出す現在値は、加算前の値に足して求める場合があるため、同時に
  /// 走ると同じ値をもとにした加算同士で片方の結果が失われる。ログインボーナスと
  /// イベントのバッジのように、別々の契機から同時に加算されうるため直列化する。
  Future<void> _lastAddPoint = Future<void>.value();

  @override
  Future<int> build() {
    final userDatabaseService = ref.read(userDatabaseServiceProvider);

    return userDatabaseService.getTotalVivaPoint();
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

    // 加算後の累計VPは、端末内の控えから読み直した値を使う。控えには他の端末で
    // 加算された分も含まれるため、手元の値に足すよりも実際の値に近くなる。
    final newPointFromDatabase = await userDatabaseService.addTotalVivaPoint(
      delta,
    );

    // 控えから読み出せなかった場合に限り、手元の値から求める。
    final newPoint = newPointFromDatabase ?? await currentPointFuture + delta;

    if (!ref.mounted) {
      return newPoint;
    }

    state = AsyncValue.data(newPoint);

    return newPoint;
  }

  /// VPを設定
  Future<void> setPoint(int point) async {
    final currentFuture = future;

    ref.read(userDatabaseServiceProvider).setTotalVivaPoint(point);

    // 読み出しの途中であれば、その完了を待ってから上書きする。待たないと、
    // 後から返ってきた読み出しの結果で、書き込んだ値が消える。
    await currentFuture.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );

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
