part of 'server.dart';

/// 端点级策略，空值继承服务器配置。限制在所有中间件之前生效。
final class ElRouteOptions {
  const ElRouteOptions({this.maxBodySize, this.requestTimeout});

  /// 当前路由的完整请求体上限（字节），含 multipart 的头与边界。
  final int? maxBodySize;

  /// 生成响应的时限，不包含传输响应体的时间。
  final Duration? requestTimeout;

  void _validate() {
    if (maxBodySize != null) RangeError.checkNotNegative(maxBodySize!, 'maxBodySize');
    if (requestTimeout != null && requestTimeout! <= Duration.zero) {
      throw ArgumentError.value(requestTimeout, 'requestTimeout');
    }
  }
}

/// 路由条目，注册在路由树上的 handler 描述。
///
/// [method] 为 'ALL' 时表示中间件，否则为具体 HTTP 方法。
/// [handler] 的类型由 [method] 决定：'ALL' 为 [ElMiddleware]，否则为 [ElHandler]。
class ElRouteEntry {
  ElRouteEntry._({
    required this._owners,
    required this.method,
    required this.path,
    required this.handler,
    required this.paramNames,
    this.middleware = const [],
    this.options,
  });

  final List<ElRouter> _owners;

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

  /// 当前端点的策略；不会覆盖相邻路由或前缀中间件的配置。
  final ElRouteOptions? options;
}

/// 独立路由模块。挂载后新增的路由和中间件同步生效，允许挂载到多个前缀。
class ElRouter {
  final _matcher = _Matcher();
  final _routes = <ElRouteEntry>[];
  final _parents = <({String prefix, WeakReference<ElRouter> router})>[];
  final _children = <String, List<ElRouter>>{};
  ElHandler? _notFoundHandler;
  ElErrorHandler? _errorHandler;

  /// 全部已注册的路由（用于 OpenAPI 生成等）
  List<ElRouteEntry> get routes => List.unmodifiable(_routes);

  /// 注册 GET 路由。[middleware] 在前缀中间件之后按列表顺序执行，仅作用于当前路由。
  ///
  /// 路径支持参数 `:id` 与通配 `*` / `*filepath`：
  /// ```dart
  /// app.get('/users/:id', (c) => c.json({'id': c.param('id')}));
  /// app.get('/files/*', (c) => c.text('file'));
  /// ```
  ElRouter get(String path, ElHandler handler, {List<ElMiddleware> middleware = const [], ElRouteOptions? options}) =>
      _add('GET', path, handler, middleware, options);

  /// 注册 POST 路由
  ElRouter post(String path, ElHandler handler, {List<ElMiddleware> middleware = const [], ElRouteOptions? options}) =>
      _add('POST', path, handler, middleware, options);

  /// 注册 PUT 路由
  ElRouter put(String path, ElHandler handler, {List<ElMiddleware> middleware = const [], ElRouteOptions? options}) =>
      _add('PUT', path, handler, middleware, options);

  /// 注册 DELETE 路由
  ElRouter delete(
    String path,
    ElHandler handler, {
    List<ElMiddleware> middleware = const [],
    ElRouteOptions? options,
  }) => _add('DELETE', path, handler, middleware, options);

  /// 注册 PATCH 路由
  ElRouter patch(String path, ElHandler handler, {List<ElMiddleware> middleware = const [], ElRouteOptions? options}) =>
      _add('PATCH', path, handler, middleware, options);

  /// 注册 HEAD 路由（未注册时 HEAD 请求自动降级为 GET）
  ElRouter head(String path, ElHandler handler, {List<ElMiddleware> middleware = const [], ElRouteOptions? options}) =>
      _add('HEAD', path, handler, middleware, options);

  /// 注册 OPTIONS 路由
  ElRouter options(
    String path,
    ElHandler handler, {
    List<ElMiddleware> middleware = const [],
    ElRouteOptions? options,
  }) => _add('OPTIONS', path, handler, middleware, options);

  /// 注册中间件，[path] 为 '*' 时作用于所有请求，否则作用于该路径及其全部子路径
  ///
  /// ```dart
  /// app.use((c, next) {
  ///   print('${c.method} ${c.path}');
  ///   return next();
  /// });
  /// app.use(myAuth, path: '/api');
  /// ```
  ElRouter use(ElMiddleware middleware, {String path = '*'}) => _add('ALL', path, middleware);

  /// 自定义 404 处理
  ElRouter notFound(ElHandler handler) {
    _notFoundHandler = handler;
    return this;
  }

  /// 自定义错误处理
  ElRouter onError(ElErrorHandler handler) {
    _errorHandler = handler;
    return this;
  }

  /// 同步配置子路由，作用域与直接调用 [route] 相同。
  ElRouter group(String prefix, void Function(ElRouter group) configure) {
    final group = ElRouter();
    configure(group);
    return route(prefix, group);
  }

  /// 动态挂载。拒绝循环引用及重复挂载；任意端点冲突时整个操作失败。
  ElRouter route(String basePath, ElRouter child) {
    final parts = _Matcher._segments(basePath);
    if (parts.any((s) => s.startsWith('*'))) throw ArgumentError.value(basePath, 'basePath');
    final prefix = parts.isEmpty ? '' : '/${parts.join('/')}';
    if (child._contains(this)) throw StateError('不能循环挂载路由');
    if (_children[prefix]?.contains(child) ?? false) throw StateError('重复挂载：$prefix');

    final pending = _Registration();
    for (final entry in child._routes) {
      _stage(
        pending,
        entry.method,
        _join(prefix, entry.path),
        entry.handler,
        entry.middleware,
        entry._owners,
        entry.options,
      );
    }
    pending.commit();
    (_children[prefix] ??= []).add(child);
    child._parents.add((prefix: prefix, router: WeakReference(this)));
    return this;
  }

  bool _contains(ElRouter router) =>
      identical(this, router) || _children.values.any((children) => children.any((child) => child._contains(router)));

  static String _join(String prefix, String path) => path.startsWith('/') ? prefix + path : '$prefix/$path';

  ElRouter _add(
    String method,
    String path,
    Object handler, [
    List<ElMiddleware> middleware = const [],
    ElRouteOptions? options,
  ]) {
    options?._validate();
    final pending = _Registration();
    _stage(
      pending,
      method,
      path,
      handler,
      middleware.isEmpty ? const [] : List.unmodifiable(middleware),
      const [],
      options,
    );
    pending.commit();
    return this;
  }

  // 在注册阶段向各挂载点增量传播，不在请求路径上遍历或重建路由树。
  void _stage(
    _Registration pending,
    String method,
    String path,
    Object handler,
    List<ElMiddleware> middleware,
    List<ElRouter> nested,
    ElRouteOptions? options,
  ) {
    final node = _matcher.target(method, path);
    if (method != 'ALL' && (node.entries.isNotEmpty || !pending.targets.add(node))) {
      throw StateError('重复路由：$method $path');
    }
    final owners = [...nested, this];
    final entry = ElRouteEntry._(
      method: method,
      path: path,
      handler: handler,
      owners: owners,
      paramNames: List.unmodifiable([
        for (final segment in _Matcher._segments(path))
          if (segment.startsWith(':') || (segment.startsWith('*') && segment.length > 1)) segment.substring(1),
      ]),
      middleware: middleware,
      options: options,
    );
    pending.actions.add(() {
      _routes.add(entry);
      for (final fn in middleware) {
        node.entries.add(ElRouteEntry._(method: 'ALL', path: path, handler: fn, owners: owners, paramNames: const []));
      }
      node.entries.add(entry);
    });
    _parents.removeWhere((link) => link.router.target == null);
    for (final link in _parents) {
      link.router.target?._stage(pending, method, _join(link.prefix, path), handler, middleware, owners, options);
    }
  }

  // 仅 404 需要检查子路由的兜底处理器。更深的挂载点优先。
  List<ElRouter>? _fallback(List<String> path) {
    List<ElRouter>? result;
    var longest = -1;
    for (final mount in _children.entries) {
      final parts = _Matcher._segments(mount.key);
      if (parts.length > path.length || parts.length <= longest) continue;
      var matches = true;
      for (var i = 0; i < parts.length; i++) {
        if (parts[i].startsWith(':') ? path[i].isEmpty : parts[i] != path[i]) {
          matches = false;
          break;
        }
      }
      if (!matches) continue;
      for (final child in mount.value) {
        final chain = child._fallback(path.sublist(parts.length));
        if (chain != null) {
          result = [...chain, this];
          longest = parts.length;
          break;
        }
      }
    }
    return result ?? (_notFoundHandler == null ? null : [this]);
  }
}

class _Registration {
  final targets = <_ElNode>{};
  final actions = <void Function()>[];
  void commit() {
    for (final action in actions) {
      action();
    }
  }
}
