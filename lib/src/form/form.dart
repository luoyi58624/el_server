import 'package:el_server/el_server.dart';

/// 解析后的表单数据（application/x-www-form-urlencoded），不可变包装。
///
/// ```dart
/// app.post('/login', (c) async {
///   final form = await c.req.formData();
///   final username = form['username'];      // String?
///   final password = form.get('password', ''); // 带默认值
///   if (form.has('remember')) { ... }
/// });
/// ```
class ElFormData {
  /// 解析后的字段
  final Map<String, String> _data;

  /// 创建表单数据，内部转为不可变 Map
  ElFormData(Map<String, String> data) : _data = Map.unmodifiable(data);

  /// 读取字段，不存在返回 null
  String? operator [](String key) => _data[key];

  /// 读取字段，不存在返回 [defaultValue]
  String? get(String key, [String? defaultValue]) => _data[key] ?? defaultValue;

  /// 是否包含字段
  bool has(String key) => _data.containsKey(key);

  /// 全部字段名
  Iterable<String> get keys => _data.keys;

  /// 全部字段值
  Iterable<String> get values => _data.values;

  /// 全部字段条目
  Iterable<MapEntry<String, String>> get entries => _data.entries;

  /// 转为不可变 Map
  Map<String, String> toMap() => Map.unmodifiable(_data);

  @override
  String toString() => 'ElFormData($_data)';

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ElFormData) return false;
    if (_data.length != other._data.length) return false;
    for (final key in _data.keys) {
      if (_data[key] != other._data[key]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(_data.entries);
}

/// [ElRequest] 的表单解析扩展
extension ElFormRequest on ElRequest {
  /// 解析请求体为表单数据。
  ///
  /// 要求 Content-Type 为 `application/x-www-form-urlencoded`（可带 charset 参数），
  /// 否则抛 [FormatException]；请求体为空时返回空表单。
  ///
  /// ```dart
  /// final form = await c.req.formData();
  /// ```
  Future<ElFormData> formData() async {
    final contentType = headers['content-type'] ?? '';
    if (!contentType.contains('application/x-www-form-urlencoded')) {
      throw FormatException(
        'ElServer Error: 期望 Content-Type 为 application/x-www-form-urlencoded，当前为 ${contentType.isEmpty ? '(empty)' : contentType}',
      );
    }

    final body = await text();
    if (body.isEmpty) return ElFormData({});

    // 自动处理 URL 编码（+ 为空格、percent-encoding 解码）
    return ElFormData(Uri.splitQueryString(body));
  }
}
