part of '../el_validator.dart';

/// 可复用的不可变规则，T 是校验成功后的结果类型。
final class ElSchema<T> {
  ElSchema._(this._read, this._describe, {this.isOptional = false, this._many = false});

  final T Function(Object?, _Check) _read;
  final Map<String, Object?> Function() _describe;
  final bool _many;

  /// 作为对象字段时可省略；与显式传入 null 不同。
  final bool isOptional;

  /// 独立校验。默认不转换字符串，失败抛出 ElValidationException。
  T parse(Object? input, {bool coerce = false}) => _parse(input, null, coerce);

  T _parse(Object? input, String? source, bool coerce) {
    final check = _Check(source, coerce);
    try {
      return _read(input, check);
    } on _Invalid {
      throw ElValidationException._(check.issues, source);
    }
  }

  /// 返回输入规则的 JSON Schema 快照。自定义断言和结果映射不写入文档。
  Map<String, Object?> toJsonSchema() => _describe();

  /// 允许缺少该字段，缺少时不会把它写入结果。
  ElSchema<T> optional() => ElSchema._(_read, _describe, isOptional: true, many: _many);

  /// 允许显式传入 null，未使用 optional 时仍要求字段存在。
  ElSchema<T?> nullable() => ElSchema<T?>._(
    (value, check) => value == null ? null : _read(value, check),
    () => {
      'anyOf': [
        _describe(),
        {'type': 'null'},
      ],
    },
    isOptional: isOptional,
    many: _many,
  );

  /// 校验通过后转换为业务模型或 Dart Record，保留原始输入的规则描述。
  ElSchema<R> map<R>(R Function(T value) convert) =>
      ElSchema<R>._((input, check) => convert(_read(input, check)), _describe, isOptional: isOptional, many: _many);

  /// 自定义同步断言，可用于检查多个字段间的关系。message 会直接返回给客户端。
  ElSchema<T> refine(bool Function(T value) test, {required String message, String code = 'custom'}) =>
      _rule(test, code, message);

  ElSchema<T> _rule(bool Function(T) test, String code, String message, [Map<String, Object?> constraints = const {}]) {
    return ElSchema<T>._(
      (input, check) {
        final value = _read(input, check);
        if (!test(value)) check.fail(code, message);
        return value;
      },
      () => _describeWith(constraints),
      isOptional: isOptional,
      many: _many,
    );
  }

  // 同一规则可叠加，后面的约束不能覆盖前面的约束。
  Map<String, Object?> _describeWith(Map<String, Object?> constraints) {
    final schema = _describe();
    if (constraints.keys.any(schema.containsKey)) {
      return {
        'allOf': [
          schema,
          {...constraints},
        ],
      };
    }
    return schema..addAll(constraints);
  }
}

/// 校验规则入口。建议在注册路由时创建规则并复用。
const v = ElValidator._();

/// 基础类型、列表和对象的规则工厂。
final class ElValidator {
  const ElValidator._();

  /// 仅接受字符串，不把其他类型强制转为文本。
  ElSchema<String> string() =>
      ElSchema._((value, check) => value is String ? value : check.fail('type', '应为字符串'), () => {'type': 'string'});

  /// 允许转换时仅接受十进制整数文本，不截断浮点数。
  ElSchema<core.int> int() => ElSchema._(_integer, () => {'type': 'integer'});

  /// 有限数值，不接受 NaN 或无穷大。
  ElSchema<num> number() => ElSchema._(_number, () => {'type': 'number'});

  /// 允许转换时接受 true 和 false 两种文本。
  ElSchema<core.bool> bool() => ElSchema._(_boolean, () => {'type': 'boolean'});

  /// 逐项校验并保留元素的静态类型。
  ElSchema<List<T>> list<T>(ElSchema<T> item) => ElSchema<List<T>>._(
    (input, check) {
      if (input is! List) check.fail('type', '应为数组');
      final result = <T>[];
      final before = check.issues.length;
      for (var i = 0; i < input.length; i++) {
        check.at(i, () => result.add(item._read(input[i], check)));
      }
      if (before != check.issues.length) throw const _Invalid();
      return result;
    },
    () => {'type': 'array', 'items': item.toJsonSchema()},
    many: true,
  );

  /// 默认只输出声明过的字段；strict 模式会拒绝额外字段。
  ElSchema<Map<String, Object?>> object(Map<String, ElSchema<Object?>> fields, {core.bool strict = false}) {
    final shape = Map<String, ElSchema<Object?>>.unmodifiable(fields);
    return ElSchema<Map<String, Object?>>._(
      (input, check) {
        if (input is! Map || (input is! Map<String, Object?> && input.keys.any((key) => key is! String))) {
          check.fail('type', '应为对象');
        }
        final before = check.issues.length;
        final result = <String, Object?>{};
        for (final field in shape.entries) {
          final name = field.key;
          final schema = field.value;
          check.at(name, () {
            if (!input.containsKey(name)) {
              if (!schema.isOptional) check.fail('required', '缺少必填字段');
              return;
            }
            Object? value = input[name];
            if (input is ElHeaders) value = _Values(input.getAll(name));
            if (value is _Values) {
              if (!schema._many && value.items.length != 1) check.fail('multiple', '不允许重复参数');
              value = schema._many ? value.items : value.items.single;
            }
            result[name] = schema._read(value, check);
          });
        }
        if (strict) {
          final names = input is ElHeaders ? shape.keys.map((key) => key.toLowerCase()).toSet() : shape.keys.toSet();
          for (final key in input.keys) {
            if (!names.contains(key)) check.at(key, () => check.fail('unknown', '未声明的字段'));
          }
        }
        if (before != check.issues.length) throw const _Invalid();
        return result;
      },
      () => {
        'type': 'object',
        'properties': {for (final field in shape.entries) field.key: field.value.toJsonSchema()},
        'required': [
          for (final field in shape.entries)
            if (!field.value.isOptional) field.key,
        ],
        if (strict) 'additionalProperties': false,
      },
    );
  }

  static core.int _integer(Object? input, _Check check) {
    if (input is core.int) return input;
    if (check.coerce && input is String) {
      final parsed = core.int.tryParse(input, radix: 10);
      if (parsed != null) return parsed;
    }
    check.fail('type', '应为整数');
  }

  static num _number(Object? input, _Check check) {
    if (input is num && input.isFinite) return input;
    if (check.coerce && input is String && _decimal.hasMatch(input)) {
      final parsed = num.tryParse(input);
      if (parsed != null && parsed.isFinite) return parsed;
    }
    check.fail('type', '应为有限数字');
  }

  static final _decimal = RegExp(r'^[+-]?(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[eE][+-]?[0-9]+)?$');

  static core.bool _boolean(Object? input, _Check check) {
    if (input is core.bool) return input;
    if (check.coerce) {
      if (input == 'true') return true;
      if (input == 'false') return false;
    }
    check.fail('type', '应为布尔值');
  }
}
