part of '../el_validator.dart';

/// path 按层级存放字段名和从 0 开始的数组下标，不回显输入值。
final class ElValidationIssue {
  ElValidationIssue._(List<Object> path, this.code, this.message) : path = List.unmodifiable(path);

  final List<Object> path;
  final String code;
  final String message;

  Map<String, Object> toJson() => {'path': path, 'code': code, 'message': message};
}

/// 校验错误。未注册 onError 时，el_server 自动将其转换为 422 JSON。
final class ElValidationException implements ElResponseException {
  ElValidationException._(List<ElValidationIssue> issues, this.source) : issues = List.unmodifiable(issues);

  final List<ElValidationIssue> issues;

  /// 请求中的数据来源；独立调用 parse 时为 null。
  final String? source;

  Map<String, Object> toJson() => {
    'error': 'validation_failed',
    'source': ?source,
    'issues': issues.map((issue) => issue.toJson()).toList(),
  };

  @override
  ElResponse toResponse() => ElResponse.json(toJson(), statusCode: 422);

  @override
  String toString() => 'ElValidationException: ${issues.first.message}';
}

// 仅用于跳过失败的分支。来自用户的转换器和自定义规则的异常不应被吞掉。
final class _Invalid implements Exception {
  const _Invalid();
}

final class _Check {
  _Check(this.source, this.coerce);

  final String? source;
  final bool coerce;
  final issues = <ElValidationIssue>[];
  final path = <Object>[];

  Never fail(String code, String message) {
    issues.add(ElValidationIssue._(path, code, message));
    // 有界收集，避免大数组产生比请求体更大的错误响应。
    if (issues.length >= 32) throw ElValidationException._(issues, source);
    throw const _Invalid();
  }

  void at(Object key, void Function() check) {
    path.add(key);
    try {
      check();
    } on _Invalid {
      // 继续检查同级字段，父级返回前统一判定。
    } finally {
      path.removeLast();
    }
  }
}
