/// 可直接转换为 HTTP 错误响应的异常。仅在 [message] 中放置可返回给客户端的信息。
///
/// 自定义 onError 优先；未设置时框架按状态码、纯文本消息和响应头返回。
final class ElHttpException implements Exception {
  ElHttpException(this.statusCode, this.message, {this.headers = const {}}) {
    RangeError.checkValueInInterval(statusCode, 400, 599, 'statusCode');
  }

  final int statusCode;
  final String message;
  final Map<String, String> headers;

  @override
  String toString() => 'ElHttpException($statusCode): $message';
}
