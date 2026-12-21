import 'response.dart';

/// 插件可通过此接口定义默认 HTTP 错误响应。应用自定义的 onError 仍优先。
abstract interface class ElResponseException implements Exception {
  ElResponse toResponse();
}

/// 可直接转换为 HTTP 错误响应的异常。仅在 [message] 中放置可返回给客户端的信息。
///
/// 自定义 onError 优先；未设置时框架按状态码、纯文本消息和响应头返回。
final class ElHttpException implements ElResponseException {
  ElHttpException(this.statusCode, this.message, {this.headers = const {}}) {
    RangeError.checkValueInInterval(statusCode, 400, 599, 'statusCode');
  }

  final int statusCode;
  final String message;
  final Map<String, String> headers;

  @override
  ElResponse toResponse() => ElResponse.text(message, statusCode: statusCode, headers: headers);

  @override
  String toString() => 'ElHttpException($statusCode): $message';
}
