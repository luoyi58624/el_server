import 'dart:collection';

/// 大小写不敏感的 HTTP 头。下标读取首值，赋值替换全部值；多值使用 [add] 和 [getAll]。
final class ElHeaders extends MapBase<String, String> {
  ElHeaders([Map<String, String>? headers]) {
    if (headers != null) addAll(headers);
  }

  final _values = <String, List<String>>{};

  @override
  Iterable<String> get keys => _values.keys;

  @override
  bool containsKey(Object? key) => key is String && _values.containsKey(key.toLowerCase());

  @override
  String? operator [](Object? key) => key is String ? _values[key.toLowerCase()]?.first : null;

  @override
  void operator []=(String key, String value) => _values[key.toLowerCase()] = [value];

  /// 追加而不覆盖同名字段，尤其适用于多个 Set-Cookie。
  void add(String key, String value) => (_values[key.toLowerCase()] ??= []).add(value);

  /// 按写入顺序返回只读快照；字段不存在时返回空列表。
  List<String> getAll(String key) => List.unmodifiable(_values[key.toLowerCase()] ?? const <String>[]);

  @override
  void addAll(Map<String, String> other) {
    if (other is ElHeaders) {
      other._values.forEach((key, values) => _values[key] = List.of(values));
    } else {
      super.addAll(other);
    }
  }

  @override
  String? remove(Object? key) => key is String ? _values.remove(key.toLowerCase())?.first : null;

  @override
  void clear() => _values.clear();
}
