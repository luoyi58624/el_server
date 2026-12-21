part of 'context.dart';

final class _RequestSlot {
  _RequestSlot(this.context);

  ElContext? context;
}

/// 仅对下游启用 Zone 请求上下文。结束后清空引用，后台任务不能继续读取已结束的请求。
ElMiddleware contextStorage() {
  return (c, next) async {
    final slot = _RequestSlot(c);
    try {
      return await runZoned(next, zoneValues: {ElContext._zoneKey: slot});
    } finally {
      slot.context = null;
    }
  };
}
