part of '../el_validator.dart';

/// 字符串规则按调用顺序执行，长度按 Unicode 码点计算。
extension ElStringRules on ElSchema<String> {
  /// 清除首尾空白，通常放在长度校验之前。
  ElSchema<String> trim() => map((text) => text.trim());

  ElSchema<String> min(int length) {
    RangeError.checkNotNegative(length, 'length');
    return _rule((text) => text.runes.length >= length, 'minLength', '至少需要 $length 个字符', {'minLength': length});
  }

  ElSchema<String> max(int length) {
    RangeError.checkNotNegative(length, 'length');
    return _rule((text) => text.runes.length <= length, 'maxLength', '最多允许 $length 个字符', {'maxLength': length});
  }

  /// 基础邮箱格式检查，不验证邮箱是否存在。
  ElSchema<String> email() => _rule(_email.hasMatch, 'email', '邮箱格式不正确', {'format': 'email'});

  static final _email = RegExp(r'^[^\s@.]+(?:\.[^\s@.]+)*@[^\s@.]+(?:\.[^\s@.]+)+$');

  /// 字符串枚举，只允许给定的值。
  ElSchema<String> oneOf(Iterable<String> values) {
    final allowed = values.toSet();
    if (allowed.isEmpty) throw ArgumentError.value(values, 'values');
    return ElSchema<String>._(
      (input, check) {
        final value = _read(input, check);
        if (!allowed.contains(value)) check.fail('enum', '不在允许的取值范围内');
        return value;
      },
      () => _describeWith({'enum': allowed.toList()}),
      isOptional: isOptional,
      many: _many,
    );
  }
}

/// 数值上下界均包含端点。
extension ElNumberRules<T extends num> on ElSchema<T> {
  ElSchema<T> min(num bound) {
    if (!bound.isFinite) throw ArgumentError.value(bound, 'bound');
    return _rule((value) => value >= bound, 'minimum', '不能小于 $bound', {'minimum': bound});
  }

  ElSchema<T> max(num bound) {
    if (!bound.isFinite) throw ArgumentError.value(bound, 'bound');
    return _rule((value) => value <= bound, 'maximum', '不能大于 $bound', {'maximum': bound});
  }
}

extension ElListRules<T> on ElSchema<List<T>> {
  ElSchema<List<T>> min(int length) {
    RangeError.checkNotNegative(length, 'length');
    return _rule((items) => items.length >= length, 'minItems', '至少需要 $length 项', {'minItems': length});
  }

  ElSchema<List<T>> max(int length) {
    RangeError.checkNotNegative(length, 'length');
    return _rule((items) => items.length <= length, 'maxItems', '最多允许 $length 项', {'maxItems': length});
  }
}
