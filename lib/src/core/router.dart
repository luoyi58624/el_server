import 'handler.dart';

/// 路由条目，注册在路由树上的 handler 描述。
///
/// [method] 为 'ALL' 时表示中间件，否则为具体 HTTP 方法。
/// [handler] 的类型由 [method] 决定：'ALL' 为 [ElMiddleware]，否则为 [ElHandler]。
class ElRouteEntry {
  ElRouteEntry({
    required this.method,
    required this.path,
    required this.handler,
    required this.paramNames,
    this.middleware = const [],
  });

  /// HTTP 方法，'ALL' 表示中间件
  final String method;

  /// 注册的路径模式
  final String path;

  /// 处理器（ElHandler 或 ElMiddleware）
  final Object handler;

  /// 路径模式中的参数名（位置序，与匹配时捕获的值一一对应）
  final List<String> paramNames;

  /// 仅当前端点命中时执行的中间件，按注册时的顺序保存。
  final List<ElMiddleware> middleware;
}

/// 路由匹配结果
class ElMatchResult {
  ElMatchResult(this.entries, this.captured);

  /// 按执行顺序排列的条目：先 'ALL'（中间件，祖先节点在前），后具体方法的 handler
  final List<ElRouteEntry> entries;

  /// 位置序捕获的参数值（与各条目自己的 [ElRouteEntry.paramNames] 对应）
  final List<String> captured;
}

/// 分段路由树。每种 HTTP 方法独立匹配，优先级为静态段、参数段、通配段。
/// 中间件按路径前缀单独收集，不因路由回溯或 404 丢失。
class ElRouter {
  final _roots = <String, _ElNode>{};
  final _routes = <ElRouteEntry>[];

  /// 全部已注册的路由条目（只读）
  List<ElRouteEntry> get routes => List.unmodifiable(_routes);

  /// 注册路由或中间件。通配符只能放在最后一段。
  void add(String method, String path, Object handler, {List<ElMiddleware> middleware = const []}) {
    if (method == 'ALL' && middleware.isNotEmpty) throw ArgumentError('前缀中间件不能配置路由级中间件');
    final segments = _segments(path);
    final names = <String>[];
    var node = _roots.putIfAbsent(method, _ElNode.new);
    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i];
      if (segment.startsWith('*')) {
        if (i != segments.length - 1) throw ArgumentError.value(path, 'path', '通配符必须位于末尾');
        // 中间件本身就覆盖子路径，/api/* 与 /api 作用域相同。
        if (method != 'ALL') node = node.wildcardChild ??= _ElNode();
        if (segment.length > 1) names.add(segment.substring(1));
      } else if (segment.startsWith(':')) {
        names.add(segment.substring(1));
        node = node.paramChild ??= _ElNode();
      } else {
        node = node.staticChildren.putIfAbsent(segment, _ElNode.new);
      }
    }
    if (method != 'ALL' && node.entries.isNotEmpty) {
      throw StateError('重复路由：$method $path 与已注册的 ${node.entries.last.path} 冲突');
    }
    final entry = ElRouteEntry(
      method: method,
      path: path,
      handler: handler,
      paramNames: List.unmodifiable(names),
      middleware: middleware.isEmpty ? const [] : List.unmodifiable(middleware),
    );
    _routes.add(entry);
    // 注册时展开端点中间件，匹配时直接复用；它们不进入前缀树或公开路由表。
    for (final fn in entry.middleware) {
      node.entries.add(ElRouteEntry(method: 'ALL', path: path, handler: fn, paramNames: const []));
    }
    node.entries.add(entry);
  }

  /// HEAD 优先匹配显式路由，未命中再尝试 GET。未命中端点时仍保留前缀中间件，由服务器处理 404 或 405。
  ElMatchResult? match(String method, String path) {
    final segments = _segments(path);
    final entries = <ElRouteEntry>[];
    _roots['ALL']?.collect(segments, 0, entries);
    final captured = <String>[];
    var route = method == 'ALL' ? null : _roots[method]?.find(segments, 0, captured);
    if (method == 'HEAD') route ??= _roots['GET']?.find(segments, 0, captured);
    if (route != null) entries.addAll(route.entries);
    return entries.isEmpty ? null : ElMatchResult(entries, captured);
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
    if (captured != null && wildcard != null && wildcard.entries.last.paramNames.length > captured.length) {
      captured.add(segments.skip(index).join('/'));
    }
    return wildcard;
  }
}
