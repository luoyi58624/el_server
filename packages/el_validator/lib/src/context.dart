part of '../el_validator.dart';

final class _Values {
  const _Values(this.items);
  final List<String> items;
}

/// 请求数据校验。请求体只能读取一次；解析错误保留核心包的 400、413 或 415。
extension ElContextValidation on ElContext {
  /// 校验任意 JSON 值。默认严格区分字符串、数字和布尔值。
  Future<T> validateJson<T>(ElSchema<T> schema, {bool coerce = false}) async =>
      schema._parse(await req.jsonOf<Object?>(), 'json', coerce);

  /// 校验查询参数。列表按原顺序保留重复值，单值参数重复时返回 422。
  T validateQuery<T>(ElSchema<T> schema) {
    final Map<String, List<String>> query;
    try {
      query = req.queryParametersAll;
    } on FormatException {
      throw ElHttpException(400, 'Invalid query encoding');
    }
    return schema._parse(query.map((key, values) => MapEntry(key, _Values(values))), 'query', true);
  }

  /// 校验路径参数，自动转换数字和布尔值。
  T validateParams<T>(ElSchema<T> schema) => schema._parse(pathParams, 'params', true);

  /// 校验 URL 编码表单，沿用 el_server 的单值表单语义。
  Future<T> validateForm<T>(ElSchema<T> schema) async => schema._parse((await req.formData()).toMap(), 'form', true);

  /// 请求头名称不区分大小写，多值头使用列表规则。
  T validateHeaders<T>(ElSchema<T> schema) => schema._parse(headers, 'headers', true);
}
