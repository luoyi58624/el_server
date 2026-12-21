part of 'server.dart';

/// 路由匹配结果
class _Match {
  _Match(this.entries, this.captured);

  /// 按执行顺序排列的条目：先 'ALL'（中间件，祖先节点在前），后具体方法的 handler
  final List<ElRouteEntry> entries;

  /// 位置序捕获的参数值（与各条目自己的 [ElRouteEntry.paramNames] 对应）
  final List<String> captured;
}

/// 分段路由树。每种 HTTP 方法独立匹配，优先级为静态段、参数段、通配段。
/// 中间件按路径前缀单独收集，不因路由回溯或 404 丢失。
class _Matcher {
  final _roots = <String, _ElNode>{};
  // 先找到目标节点，所有父级均校验通过后再写入，避免挂载失败留下半套路由。
  _ElNode target(String method, String path) {
    final segments = _segments(path);

    var node = _roots.putIfAbsent(method, _ElNode.new);
    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i];
      if (segment.startsWith('*')) {
        if (i != segments.length - 1) throw ArgumentError.value(path, 'path', '通配符必须位于末尾');
        // 中间件本身就覆盖子路径，/api/* 与 /api 作用域相同。
        if (method != 'ALL') node = node.wildcardChild ??= _ElNode();
      } else if (segment.startsWith(':')) {
        node = node.paramChild ??= _ElNode();
      } else {
        node = node.staticChildren.putIfAbsent(segment, _ElNode.new);
      }
    }
    return node;
  }

  /// HEAD 优先匹配显式路由，未命中再尝试 GET。未命中端点时仍保留前缀中间件，由服务器处理 404 或 405。
  _Match? match(String method, String path) {
    final segments = _segments(path);
    final entries = <ElRouteEntry>[];
    _roots['ALL']?.collect(segments, 0, entries);
    final captured = <String>[];
    var route = method == 'ALL' ? null : _roots[method]?.find(segments, 0, captured);
    if (method == 'HEAD') route ??= _roots['GET']?.find(segments, 0, captured);
    if (route != null) entries.addAll(route.entries);
    return entries.isEmpty ? null : _Match(entries, captured);
  }

  /// 返回当前路径支持的方法，GET 隐含 HEAD。仅在没有命中端点时查询。
  Set<String> allowedMethods(String path) {
    final segments = _segments(path);
    final allowed = <String>{};
    for (final MapEntry(key: method, value: root) in _roots.entries) {
      if (method == 'ALL' || root.find(segments, 0, null) == null) continue;
      allowed.add(method);
      if (method == 'GET') allowed.add('HEAD');
    }
    return allowed;
  }

  /// 将路径拆分为段，忽略首尾的空段（'/' 与空路径均返回 []）
  static List<String> _segments(String path) {
    if (path.isEmpty || path == '/') return const [];
    final segs = path.split('/');
    var start = segs.first.isEmpty ? 1 : 0;
    var end = segs.length;
    if (segs.last.isEmpty && segs.length > 1) end -= 1;
    if (start == 0 && end == segs.length) return segs;
    if (start >= end) return const [];
    return segs.sublist(start, end);
  }
}

class _ElNode {
  final staticChildren = <String, _ElNode>{};
  _ElNode? paramChild;
  _ElNode? wildcardChild;
  final entries = <ElRouteEntry>[];

  /// 收集匹配前缀，静态和参数前缀可以同时生效。
  void collect(List<String> segments, int index, List<ElRouteEntry> result) {
    if (entries.isNotEmpty) result.addAll(entries);
    if (index == segments.length) return;
    final segment = segments[index];
    staticChildren[segment]?.collect(segments, index + 1, result);
    if (segment.isNotEmpty) paramChild?.collect(segments, index + 1, result);
  }

  _ElNode? find(List<String> segments, int index, List<String>? captured) {
    if (index == segments.length) {
      if (entries.isNotEmpty) return this;
    } else {
      final segment = segments[index];
      final exact = staticChildren[segment]?.find(segments, index + 1, captured);
      if (exact != null) return exact;

      if (paramChild != null && segment.isNotEmpty) {
        captured?.add(segment);
        final match = paramChild!.find(segments, index + 1, captured);
        if (match != null) return match;
        captured?.removeLast();
      }
    }
    final wildcard = wildcardChild;
    if (wildcard == null || wildcard.entries.isEmpty) return null;
    if (captured != null && wildcard.entries.last.paramNames.length > captured.length) {
      captured.add(segments.skip(index).join('/'));
    }
    return wildcard;
  }
}
