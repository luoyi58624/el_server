import 'package:el_server/el_server.dart';

/// 单个中间件实例内的固定窗口限流。默认按可信客户端 IP 分桶，未知 IP 共享一个桶。
/// 不同 isolate/进程不共享计数；达到 [maxKeys] 时拒绝新键，不驱逐仍有效的配额。
ElMiddleware rateLimit({
  required int limit,
  required Duration duration,
  String Function(ElContext c)? key,
  int maxKeys = 10000,
}) {
  if (limit < 1) throw RangeError.range(limit, 1, null, 'limit');
  if (maxKeys < 1) throw RangeError.range(maxKeys, 1, null, 'maxKeys');
  if (duration <= Duration.zero) throw ArgumentError.value(duration, 'duration');
  final clock = Stopwatch()..start();
  final buckets = <String, _Window>{};
  return (c, next) {
    final id = key?.call(c) ?? c.req.ip ?? 'unknown';
    final now = clock.elapsedMicroseconds;
    // 到期时间与插入顺序一致，无需后台定时器或按请求全表扫描。
    while (buckets.isNotEmpty && buckets.values.first.end <= now) {
      buckets.remove(buckets.keys.first);
    }
    final full = buckets.length >= maxKeys && !buckets.containsKey(id);
    final window = full ? buckets.values.first : buckets.putIfAbsent(id, () => _Window(now + duration.inMicroseconds));
    final rejected = full || window.used >= limit;
    if (!rejected) window.used++;
    c.header('x-ratelimit-limit', '$limit');
    c.header('x-ratelimit-remaining', rejected ? '0' : '${limit - window.used}');
    if (rejected) {
      final retry = (window.end - now + 999999) ~/ 1000000;
      return c.text('Too Many Requests', statusCode: 429, headers: {'retry-after': '$retry'});
    }
    return next();
  };
}

final class _Window {
  _Window(this.end);
  final int end;
  int used = 0;
}
