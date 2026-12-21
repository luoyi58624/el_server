import 'dart:convert';

import 'package:el_server/el_server.dart';

/// 一条 Server-Sent Event。字符串按原文发送，其他值转为 JSON。
final class ElSseEvent {
  const ElSseEvent({required this.data, this.event, this.id, this.retry});

  final Object? data;
  final String? event;
  final String? id;

  /// 浏览器重新连接前的等待时长，按整毫秒发送。
  final Duration? retry;

  static final _newline = RegExp(r'\r\n?|\n');

  List<int> _encode() {
    final output = StringBuffer();
    for (final field in {'event': event, 'id': id}.entries) {
      final value = field.value;
      if (value == null) continue;
      if (value.contains(_newline) || value.contains('\x00')) {
        throw ArgumentError.value(value, field.key, '不能包含换行或 NUL');
      }
      output.writeln('${field.key}: $value');
    }
    final delay = retry;
    if (delay != null) {
      if (delay.isNegative) throw ArgumentError.value(delay, 'retry');
      output.writeln('retry: ${delay.inMilliseconds}');
    }
    final text = data is String ? data as String : jsonEncode(data);
    for (final line in text.split(_newline)) {
      output.writeln('data: $line');
    }
    output.writeln();
    return utf8.encode(output.toString());
  }
}

/// SSE 不预读事件流，暂停和取消会传递给上游订阅。
extension ElSseContext on ElContext {
  /// 按事件发送 UTF-8 数据。可在上游流的 onCancel 中释放资源。
  ElResponse sse(Stream<ElSseEvent> events) => stream(
    events.map((event) => event._encode()),
    headers: {'content-type': 'text/event-stream; charset=utf-8', 'cache-control': 'no-cache, no-transform'},
  );
}
