/// 路由条目，注册在路由树上的 handler 描述。
///
/// [method] 为 'ALL' 时表示中间件，否则为具体 HTTP 方法。
/// [handler] 的类型由 [method] 决定：'ALL' 为 [ElMiddleware]，否则为 [ElHandler]。
class ElRouteEntry {
  ElRouteEntry({required this.method, required this.path, required this.handler, required this.paramNames});

  /// HTTP 方法，'ALL' 表示中间件
  final String method;

  /// 注册的路径模式
  final String path;

  /// 处理器（ElHandler 或 ElMiddleware）
  final Object handler;

  /// 路径模式中的参数名（位置序，与匹配时捕获的值一一对应）
  final List<String> paramNames;
}

/// 路由匹配结果
class ElMatchResult {
  ElMatchResult(this.entries, this.captured);

  /// 按执行顺序排列的条目：先 'ALL'（中间件，祖先节点在前），后具体方法的 handler
  final List<ElRouteEntry> entries;

  /// 位置序捕获的参数值（与各条目自己的 [ElRouteEntry.paramNames] 对应）
  final List<String> captured;
}

/// 基于 Radix-Trie 的路由匹配器。
///
/// 支持三种节点：
/// - 静态段：`/users/me`
/// - 参数段：`/users/:id`（匹配单个非空段）
/// - 通配段：`/static/*`（匹配剩余全部，不捕获）、`/static/*filepath`（捕获剩余全部）
///
/// 匹配优先级：静态 > 参数 > 通配；中间件（'ALL'）沿最佳匹配路径从根到叶收集，
/// 因此带路径前缀注册的中间件天然作用于其全部子路径。
class ElRouter {
  final _ElNode _root = _ElNode();

  final List<ElRouteEntry> _routes = [];

  /// 全部已注册的路由条目（只读）
  List<ElRouteEntry> get routes => List.unmodifiable(_routes);

  /// 注册一条路由，[handler] 为 ElHandler 或 ElMiddleware
  void add(String method, String path, Object handler) {
    final entry = ElRouteEntry(method: method, path: path, handler: handler, paramNames: _paramNamesOf(path));
    _routes.add(entry);

    // 全匹配：'*' 与 '/*' 等价，注册在根节点（对所有路径生效的中间件）
    if (path == '*' || path == '/*') {
      _addHandler(_root, method, entry);
      return;
    }

    var node = _root;
    for (final segment in _segments(path)) {
      if (segment.startsWith('*')) {
        // 通配段必须是最后一段
        final wildcard = node.wildcardChild ??= _ElNode()
          ..wildcardName = segment.length > 1 ? segment.substring(1) : null;
        node = wildcard;
        break;
      } else if (segment.startsWith(':')) {
        node = node.paramChild ??= _ElNode();
      } else {
        node = node.staticChildren.putIfAbsent(segment, () => _ElNode());
      }
    }
    _addHandler(node, method, entry);
  }

  /// 匹配 [method] + [path]，返回命中的条目链与参数值，无命中返回 null
  ElMatchResult? match(String method, String path) {
    final captured = <String>[];
    final all = <ElRouteEntry>[];
    final node = _matchNode(_root, _segments(path), 0, captured, all);

    if (node != null) {
      final entries = <ElRouteEntry>[...all, ...?node.handlers[method]];
      if (entries.isEmpty) return null;
      return ElMatchResult(entries, captured);
    }

    // 路由未命中但存在匹配路径的中间件（如 '*'）：仍返回中间件链，
    // 由中间件链尾部的 notFound 兜底（中间件对 404 请求同样生效）
    if (all.isNotEmpty) return ElMatchResult(all, const []);
    return null;
  }

  static void _addHandler(_ElNode node, String method, ElRouteEntry entry) {
    node.handlers.putIfAbsent(method, () => []).add(entry);
  }

  /// 深度优先匹配：静态 > 参数 > 通配，返回第一个完整命中的节点。
  ///
  /// [captured] 按位置序累积参数值（回溯时回退），[all] 累积路径上的中间件
  /// （同样在回溯时截断，保证只有最佳匹配路径上的中间件生效）。
  ///
  /// 无名通配子节点（`/*`）匹配剩余全部路径，因此其 'ALL' 条目视为祖先级
  /// 中间件，无论更深层是否命中都会收集；命名通配（`/*name`）是真正的路由
  /// 模式，只在它成为最终命中节点时才收集并捕获。
  _ElNode? _matchNode(_ElNode node, List<String> segments, int index, List<String> captured, List<ElRouteEntry> all) {
    all.addAll(node.handlers['ALL'] ?? const []);

    final wildcard = node.wildcardChild;
    if (wildcard != null && wildcard.wildcardName == null) {
      all.addAll(wildcard.handlers['ALL'] ?? const []);
    }

    if (index == segments.length) {
      if (node.handlers.isNotEmpty) return node;
      // 精确路径无 handler 时，命名通配可捕获空剩余
      if (wildcard != null) {
        if (wildcard.wildcardName != null) {
          all.addAll(wildcard.handlers['ALL'] ?? const []);
          captured.add('');
        }
        return wildcard;
      }
      return null;
    }

    final segment = segments[index];

    final static = node.staticChildren[segment];
    if (static != null) {
      final before = all.length;
      final matched = _matchNode(static, segments, index + 1, captured, all);
      if (matched != null) return matched;
      if (all.length > before) all.removeRange(before, all.length);
    }

    final param = node.paramChild;
    if (param != null) {
      captured.add(segment);
      final before = all.length;
      final matched = _matchNode(param, segments, index + 1, captured, all);
      if (matched != null) return matched;
      if (all.length > before) all.removeRange(before, all.length);
      captured.removeLast();
    }

    // 静态、参数均未命中：通配兜底
    if (wildcard != null) {
      if (wildcard.wildcardName != null) {
        all.addAll(wildcard.handlers['ALL'] ?? const []);
        captured.add(segments.sublist(index).join('/'));
      }
      return wildcard;
    }

    return null;
  }

  /// 将路径拆分为段，忽略首尾的空段（'/' 与空路径均返回 []）
  static List<String> _segments(String path) {
    if (path == '/') return const [];
    final segs = path.split('/');
    var start = segs.first.isEmpty ? 1 : 0;
    var end = segs.length;
    if (segs.last.isEmpty && segs.length > 1) end -= 1;
    if (start >= end) return const [];
    return segs.sublist(start, end);
  }

  /// 提取路径模式中的参数名（位置序）：`:id` 与 `*filepath`
  static List<String> _paramNamesOf(String path) {
    final names = <String>[];
    for (final segment in _segments(path)) {
      if (segment.startsWith(':')) {
        names.add(segment.substring(1));
      } else if (segment.startsWith('*') && segment.length > 1) {
        names.add(segment.substring(1));
      }
    }
    return names;
  }
}

/// 路由树节点
class _ElNode {
  /// 静态段子节点
  final Map<String, _ElNode> staticChildren = {};

  /// 参数段子节点（`/:xxx`）
  _ElNode? paramChild;

  /// 通配段子节点（`/*` 或 `/*name`）
  _ElNode? wildcardChild;

  /// 通配捕获名，null 表示不捕获
  String? wildcardName;

  /// 本节点注册的条目：method（'ALL'/'GET'/...）→ 注册序列表
  final Map<String, List<ElRouteEntry>> handlers = {};
}
