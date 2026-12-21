import 'dart:async';
import 'dart:convert';

/// 消息体的字节流包装，共享"一次性读取"语义：请求体只能读一次，
/// 响应体也只能写一次（由 [ElBody.read] 消费后即失效）。
class ElBody {
  ElBody._(this._stream, this.encoding, this.contentLength);

  /// 剩余的可读字节流，读取后置空
  Stream<List<int>>? _stream;

  /// 用于编码字符串的编码器，默认为 UTF-8
  final Encoding? encoding;

  /// 内容的字节长度，无法确定时为 null
  final int? contentLength;

  /// 将 [body] 统一转换为字节流。
  ///
  /// [body] 可以是 [String]、`List<int>`、`Stream<List<int>>` 或 null。
  factory ElBody(Object? body, [Encoding? encoding]) {
    if (body is ElBody) return body;

    Stream<List<int>> stream;
    int? contentLength;
    if (body == null) {
      contentLength = 0;
      stream = const Stream.empty();
    } else if (body is String) {
      final bytes = (encoding ?? utf8).encode(body);
      contentLength = bytes.length;
      stream = Stream.value(bytes);
    } else if (body is List<int>) {
      contentLength = body.length;
      stream = Stream.value(body);
    } else if (body is Stream<List<int>>) {
      stream = body;
    } else {
      throw ArgumentError('ElServer Error: body 必须是 String/List<int>/Stream<List<int>>，当前为 ${body.runtimeType}');
    }

    return ElBody._(stream, encoding, contentLength);
  }

  /// 读取剩余的字节流，只能调用一次
  Stream<List<int>> read() {
    final stream = _stream;
    if (stream == null) {
      throw StateError('ElServer Error: body 只能读取一次');
    }
    _stream = null;
    return stream;
  }
}
