part of 'server.dart';

/// 每个应用共享一轮启动；最后一个监听器关闭后，下次启动创建全新资源。
final class _Lifecycle {
  final _hooks = <FutureOr<void> Function(ElResources)>[];
  ElResources? resources;
  Future<void>? _starting;
  Future<void>? _closing;
  int _active = 0;
  Completer<void>? _drain;
  bool _force = false;

  // 在第一次 await 前计入请求，避免并发 close() 把已接受的请求当成新请求拒绝。
  Future<void>? enter() {
    if (_closing != null) throw StateError('应用正在关闭');
    _active++;
    return resources == null ? start() : null;
  }

  void leave(ElResources scope) {
    // 强制关闭后，上一轮的迟到请求不能影响新一轮的计数。
    if (identical(scope, resources) && --_active == 0) _finishDrain();
  }

  void _finishDrain() {
    final drain = _drain;
    if (drain != null && !drain.isCompleted) drain.complete();
  }

  void register(FutureOr<void> Function(ElResources) hook) {
    if (_starting != null || _closing != null) throw StateError('请在启动应用前注册生命周期钩子');
    _hooks.add(hook);
  }

  Future<void> start() {
    if (_closing != null) throw StateError('应用正在关闭');
    return _starting ??= Future.microtask(_initialize);
  }

  Future<void> _initialize() async {
    final scope = ElResources();
    try {
      for (final hook in _hooks) {
        await hook(scope);
      }
      scope.seal();
      resources = scope;
    } catch (error, stack) {
      try {
        await scope.dispose();
      } catch (failure, trace) {
        el.w(failure, title: 'ElServer 启动回滚失败', stackTrace: trace);
      }
      _starting = null;
      _active = 0;
      Error.throwWithStackTrace(error, stack);
    }
  }

  Future<void> close({required bool force}) {
    if (force) {
      _force = true;
      _finishDrain();
    }
    return _closing ??= Future.microtask(_shutdown);
  }

  Future<void> _shutdown() async {
    try {
      await _starting;
      if (!_force && _active > 0) {
        _drain = Completer<void>();
        await _drain!.future;
      }
      await resources?.dispose();
    } finally {
      resources = null;
      _active = 0;
      _force = false;
      _starting = null;
      _closing = null;
      _drain = null;
    }
  }
}
