part of '../el_openapi.dart';

/// 生成 OpenAPI 3.1 文档。默认收录普通 HTTP 路由，使用 include 限制公开范围。
final class ElOpenApi {
  ElOpenApi({
    required this.title,
    required this.version,
    this.description,
    this.include,
    List<String> servers = const [],
  }) : servers = List.unmodifiable(servers) {
    if (title.trim().isEmpty || version.trim().isEmpty) throw ArgumentError('标题和版本不能为空');
  }

  final String title;
  final String version;
  final String? description;
  final bool Function(ElRouteEntry route)? include;
  final List<String> servers;

  /// 在注册时绑定请求规则和文档信息。请求先校验路径、查询、请求头，再读取一次请求体。
  /// bearer 只声明文档中的认证方式，不替代真正的鉴权中间件。
  static ElHandler operation<P, Q, H, B>({
    required FutureOr<ElResponse> Function(ElContext c, ElApiInput<P, Q, H, B> input) handler,
    String? summary,
    String? description,
    String? operationId,
    List<String> tags = const [],
    ElSchema<P>? params,
    ElSchema<Q>? query,
    ElSchema<H>? headers,
    ElSchema<B>? json,
    ElSchema<B>? form,
    Map<int, ElApiResponse> responses = const {},
    bool bearer = false,
    bool deprecated = false,
  }) {
    if (json != null && form != null) throw ArgumentError('同一路由不能同时读取 JSON 和表单');
    if (form != null && form.toJsonSchema()['type'] != 'object') throw ArgumentError('表单必须使用 v.object()');
    for (final code in responses.keys) {
      RangeError.checkValueInInterval(code, 100, 599, 'statusCode');
    }

    Future<ElResponse> endpoint(ElContext c) async {
      final input = ElApiInput<P, Q, H, B>._();
      if (params != null) input._params = c.validateParams(params);
      if (query != null) input._query = c.validateQuery(query);
      if (headers != null) input._headers = c.validateHeaders(headers);
      if (json != null) input._body = await c.validateJson(json);
      if (form != null) input._body = await c.validateForm(form);
      // 等待请求体时可能已超时或断连，不再启动可能产生副作用的业务逻辑。
      if (c.isCancelled) return c.response ?? ElResponse.body(null, statusCode: 499);
      return handler(c, input);
    }

    _operations[endpoint] = _Operation(
      summary: summary,
      description: description,
      operationId: operationId,
      tags: List.unmodifiable(tags),
      params: params,
      query: query,
      headers: headers,
      json: json,
      form: form,
      responses: Map.unmodifiable(responses),
      bearer: bearer,
      deprecated: deprecated,
    );
    return endpoint;
  }

  /// 从当前路由表构建一份可 jsonEncode 的文档，不执行处理器。可用于离线导出。
  Map<String, Object?> generate(ElRouter router) {
    final paths = <String, Map<String, Object?>>{};
    final templates = <String, String>{};
    final ids = <String>{};
    var needsBearer = false;
    var needsValidation = false;

    for (final route in router.routes) {
      if (route.method == 'ALL' || _internal[route.handler] == true || !(include?.call(route) ?? true)) continue;
      final parts = route.path.split('/');
      // OpenAPI 没有匹配任意多级路径的模板，不伪装成普通的单段参数。
      if (parts.any((part) => part.startsWith('*'))) continue;
      if (parts.first.isEmpty) parts.removeAt(0);
      if (parts.isNotEmpty && parts.last.isEmpty) parts.removeLast();
      final names = route.paramNames;
      if (names.contains('') || names.toSet().length != names.length || route.path.contains(RegExp(r'[{}?#]'))) {
        throw StateError('无法转为 OpenAPI 路径：${route.path}');
      }
      final path = '/${parts.map((s) => s.startsWith(':') ? '{${s.substring(1)}}' : s).join('/')}';
      final shape = '/${parts.map((s) => s.startsWith(':') ? '{}' : s).join('/')}';
      final previous = templates.putIfAbsent(shape, () => path);
      if (previous != path) throw StateError('等价路径的参数名必须一致：$previous 与 $path');
      final operation = _operations[route.handler] ?? const _Operation();
      final id = operation.operationId;
      if (id != null && !ids.add(id)) throw StateError('重复的 operationId：$id');
      needsBearer |= operation.bearer;
      needsValidation |= operation.validates && !operation.responses.containsKey(422);
      (paths[path] ??= {})[route.method.toLowerCase()] = operation.describe(names);
    }
    return {
      'openapi': '3.1.0',
      'info': {'title': title, 'version': version, 'description': ?description},
      if (servers.isNotEmpty)
        'servers': [
          for (final url in servers) {'url': url},
        ],
      'paths': paths,
      if (needsBearer || needsValidation)
        'components': {
          if (needsBearer)
            'securitySchemes': {
              'bearerAuth': {'type': 'http', 'scheme': 'bearer'},
            },
          if (needsValidation) 'schemas': {'ValidationError': _validationError()},
        },
    };
  }

  // path 的每一段可能是字段名，也可能是数组下标。
  static Map<String, Object?> _validationError() => {
    'type': 'object',
    'required': ['error', 'issues'],
    'properties': {
      'error': {'type': 'string'},
      'source': {'type': 'string'},
      'issues': {
        'type': 'array',
        'items': {
          'type': 'object',
          'required': ['path', 'code', 'message'],
          'properties': {
            'path': {
              'type': 'array',
              'items': {
                'type': ['string', 'integer'],
              },
            },
            'code': {'type': 'string'},
            'message': {'type': 'string'},
          },
        },
      },
    },
  };

  /// 挂载文档入口，默认 /openapi.json 和 /docs。uiPath 为 null 时只提供 JSON。
  /// assets 指向 Scalar standalone.js 所在目录。middleware 同时保护两个入口。
  void mount(
    ElServer app, {
    String jsonPath = '/openapi.json',
    String? uiPath = '/docs',
    String assets = 'https://cdn.jsdelivr.net/npm/@scalar/api-reference@1.89.0/dist/browser',
    List<ElMiddleware> middleware = const [],
  }) {
    for (final path in [jsonPath, ?uiPath]) {
      if (!path.startsWith('/') ||
          path.startsWith('//') ||
          path.contains(RegExp(r'[:*?#\\]')) ||
          Uri.encodeFull(path) != path ||
          Uri.parse(path).normalizePath().path != path) {
        throw ArgumentError.value(path, 'path', '请使用固定的站内绝对路径');
      }
    }
    // 预检已有路由；使用独立子路由使两个入口在冲突时整体注册失败。
    generate(app);
    final docs = ElRouter();
    void register(String path, ElHandler handler) {
      _internal[handler] = true;
      docs.get(path, handler, middleware: middleware);
    }

    register(jsonPath, (c) => c.json(generate(app)));
    if (uiPath != null) {
      final html = _scalarHtml(title, jsonPath, assets);
      register(uiPath, (c) => c.html(html));
    }
    app.route('/', docs);
  }
}
