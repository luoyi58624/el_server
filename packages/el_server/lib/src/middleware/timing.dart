import 'package:el_server/el_server.dart';

/// 在 Server-Timing 中追加下游生成响应的耗时（毫秒），不计入流式传输时间。
ElMiddleware serverTiming({String name = 'app'}) {
  if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(name)) throw ArgumentError.value(name, 'name');
  return (c, next) async {
    final timer = Stopwatch()..start();
    final response = await next();
    final ms = (timer.elapsedMicroseconds / 1000).toStringAsFixed(3);
    final values = response.headers.getAll('server-timing');
    response.headers['server-timing'] = [...values, '$name;dur=$ms'].join(', ');
    return response;
  };
}
