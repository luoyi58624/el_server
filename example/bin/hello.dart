import 'dart:io';

import 'package:el_server/el_server.dart';

Future<void> main() async {
  final app = ElServer();
  app.get('/hello', hello);

  await app.serve(host: InternetAddress.loopbackIPv4, port: 8081);
  print('http://127.0.0.1:8081/hello');
}

/// 每次访问 GET /hello 都会调用这个函数。
ElResponse hello(ElContext c) {
  return c.json({'message': 'Hello, el_server!'});
}
