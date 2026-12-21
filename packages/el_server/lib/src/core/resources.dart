part of 'context.dart';

/// 用同一个键实例读写；名称仅用于诊断，不参与比较。
final class ElKey<T extends Object> {
  ElKey([this.name]);

  final String? name;

  // 即使调用处因泛型协变把 T 推宽，也必须按键本身的类型检查后再写入。
  void _put(Map<ElKey<Object>, Object> values, T value) => values[this] = value;

  @override
  String toString() => name ?? 'ElKey<$T>';
}

/// 一次应用运行期共享的资源。初始化时注册，请求中通过 c.resources.read(key) 读取。
final class ElResources {
  final _values = <ElKey<Object>, Object>{};
  final _cleanup = <FutureOr<void> Function()>[];
  bool _sealed = false;

  /// 仅限启动期间调用。重复注册同一键会报错，不会替换已有资源。
  void provide<T extends Object>(ElKey<T> key, T value, {FutureOr<void> Function(T value)? dispose}) {
    if (_sealed) throw StateError('应用资源只能在启动时注册');
    if (_values.containsKey(key)) throw StateError('重复注册应用资源：$key');
    key._put(_values, value);
    if (dispose != null) onClose(() => dispose(value));
  }

  /// 资源不存在通常意味着缺少插件或启动顺序有误，直接抛错。
  T read<T extends Object>(ElKey<T> key) {
    final value = _values[key];
    if (value == null) throw StateError('未注册应用资源：$key');
    return value as T;
  }

  /// 登记清理任务，适合定时器、订阅等不需要共享的资源。
  void onClose(FutureOr<void> Function() close) {
    if (_sealed) throw StateError('清理任务只能在启动时注册');
    _cleanup.add(close);
  }
}

/// 仅供应用生命周期调度，不从公共入口导出。
extension ElResourceLifecycle on ElResources {
  void seal() => _sealed = true;

  Future<void> dispose() async {
    seal();
    Object? firstError;
    StackTrace? firstStack;
    for (final close in _cleanup.reversed) {
      try {
        await close();
      } catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
      }
    }
    _cleanup.clear();
    _values.clear();
    if (firstError != null) Error.throwWithStackTrace(firstError, firstStack!);
  }
}
