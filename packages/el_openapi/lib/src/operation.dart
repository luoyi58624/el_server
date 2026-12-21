part of '../el_openapi.dart';

/// 校验后的请求输入。只读取在 operation 中声明的来源，类型由相应的 ElSchema 推导。
final class ElApiInput<P, Q, H, B> {
  ElApiInput._();

  late final P _params;
  late final Q _query;
  late final H _headers;
  late final B _body;

  P get params => _params;
  Q get query => _query;
  H get headers => _headers;

  /// json 或 form 的校验结果，业务处理器无需再次读取请求体。
  B get body => _body;
}

/// 描述一种 HTTP 响应。不校验或改写实际响应；无 schema 和 example 时仅输出说明。
final class ElApiResponse {
  const ElApiResponse(this.description, {this.schema, this.contentType = 'application/json', this.example});

  final String description;
  final ElSchema<Object?>? schema;
  final String contentType;
  final Object? example;

  Map<String, Object?> _describe() => {
    'description': description,
    if (schema != null || example != null)
      'content': {
        contentType: {'schema': ?schema?.toJsonSchema(), 'example': ?example},
      },
  };
}

// 只关联包装后的闭包，挂载路由时 ElRouter 保留同一处理器，不需要在核心包增加插件依赖。
final _operations = Expando<_Operation>();
final _internal = Expando<bool>();

final class _Operation {
  const _Operation({
    this.summary,
    this.description,
    this.operationId,
    this.tags = const [],
    this.params,
    this.query,
    this.headers,
    this.json,
    this.form,
    this.responses = const {},
    this.bearer = false,
    this.deprecated = false,
  });

  final String? summary;
  final String? description;
  final String? operationId;
  final List<String> tags;
  final ElSchema<Object?>? params, query, headers, json, form;
  final Map<int, ElApiResponse> responses;
  final bool bearer, deprecated;

  bool get validates => params != null || query != null || headers != null || json != null || form != null;

  Map<String, Object?> describe(List<String> names) {
    final parameters = [
      ..._parameters('path', params, names),
      ..._parameters('query', query),
      ..._parameters('header', headers),
    ];
    final body = json ?? form;
    final mediaType = json != null ? 'application/json' : 'application/x-www-form-urlencoded';
    return {
      'operationId': ?operationId,
      'summary': ?summary,
      'description': ?description,
      if (tags.isNotEmpty) 'tags': tags.toList(),
      if (deprecated) 'deprecated': true,
      if (bearer)
        'security': [
          {'bearerAuth': <String>[]},
        ],
      if (parameters.isNotEmpty) 'parameters': parameters,
      if (body != null)
        'requestBody': {
          'required': true,
          'content': {
            mediaType: {'schema': body.toJsonSchema()},
          },
        },
      'responses': {
        if (responses.isEmpty) '200': {'description': 'OK'},
        for (final response in responses.entries) response.key.toString(): response.value._describe(),
        if (validates && !responses.containsKey(422))
          '422': {
            'description': '请求参数校验失败',
            'content': {
              'application/json': {
                'schema': {r'$ref': '#/components/schemas/ValidationError'},
              },
            },
          },
      },
    };
  }

  // path 的名称来自实际挂载后的完整路径，未声明规则的父级参数仍是必填字符串。
  static Iterable<Map<String, Object?>> _parameters(
    String location,
    ElSchema<Object?>? schema, [
    List<String> names = const [],
  ]) sync* {
    final object = schema?.toJsonSchema();
    if (object != null && object['type'] != 'object') {
      throw ArgumentError('$location 参数必须使用 v.object()');
    }
    final fields = object?['properties'] as Map<String, Object?>? ?? const {};
    final requiredNames = (object?['required'] as List? ?? const []).toSet();
    if (location == 'path') {
      for (final name in fields.keys) {
        if (!names.contains(name)) throw ArgumentError('路径中没有参数 :$name');
      }
    }
    final seen = <String>{};
    for (final name in location == 'path' ? names : fields.keys) {
      if (location == 'header') {
        final lower = name.toLowerCase();
        if (const {'accept', 'content-type', 'authorization'}.contains(lower)) continue;
        if (!seen.add(lower)) throw ArgumentError('重复的请求头参数：$name');
      }
      yield {
        'in': location,
        'name': name,
        'required': location == 'path' || requiredNames.contains(name),
        'schema': fields[name] ?? {'type': 'string'},
      };
    }
  }
}
