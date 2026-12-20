import 'package:house_worker/data/model/preference_key.dart';
import 'package:house_worker/data/service/preference_service.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'viva_point_repository.g.dart';

@riverpod
class VivaPointRepository extends _$VivaPointRepository {
  /// 直近の加算処理。
  ///
  /// 加算は現在値の読み出しと書き込みに分かれるため、複数の加算が同時に走ると、
  /// 同じ値を読んだ加算同士で片方の結果が失われる。ログインボーナスとイベントの
  /// バッジのように、別々の契機から同時に加算されうるため直列化する。
  Future<void> _lastAddPoint = Future<void>.value();

  @override
  Future<int> build() async {
    final preferenceService = ref.read(preferenceServiceProvider);
    final vivaPoint = await preferenceService.getInt(
      PreferenceKey.totalVivaPoint,
    );
    return vivaPoint ?? 0;
  }

  /// VPを加算
  ///
  /// 同時に呼び出された場合でも、直前の加算の完了を待ってから実行することで、
  /// いずれの加算も失われないようにする。
  Future<int> addPoint(int delta) {
    final addPointFuture = _addPointAfter(_lastAddPoint, delta);

    // 加算に失敗しても後続の加算を止めないよう、エラーを握った Future を次の
    // 待ち対象にする。呼び出し元には元の Future を返し、失敗は伝わるようにする。
    _lastAddPoint = addPointFuture.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );

    return addPointFuture;
  }

  Future<int> _addPointAfter(Future<void> previous, int delta) async {
    await previous;

    final preferenceService = ref.read(preferenceServiceProvider);

    final currentPoint = await preferenceService.getInt(
      PreferenceKey.totalVivaPoint,
    );
    final newPoint = (currentPoint ?? 0) + delta;

    await preferenceService.setInt(
      PreferenceKey.totalVivaPoint,
      value: newPoint,
    );

    if (!ref.mounted) {
      return newPoint;
    }

    state = AsyncValue.data(newPoint);

    return newPoint;
  }

  /// VPを設定
  Future<void> setPoint(int point) async {
    final preferenceService = ref.read(preferenceServiceProvider);

    await preferenceService.setInt(
      PreferenceKey.totalVivaPoint,
      value: point,
    );

    if (!ref.mounted) {
      return;
    }

    state = AsyncValue.data(point);
  }

  /// VPをリセット (デバッグ用)
  Future<void> reset() async {
    final preferenceService = ref.read(preferenceServiceProvider);

    await preferenceService.setInt(
      PreferenceKey.totalVivaPoint,
      value: 0,
    );

    if (!ref.mounted) {
      return;
    }

    state = const AsyncValue.data(0);
  }
}
