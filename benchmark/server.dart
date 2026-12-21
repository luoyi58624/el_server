import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:el_server/el_server.dart';

const _data = {'id': 42, 'name': 'el', 'active': true};

/// 同一份 AOT 产物，所有模式仅监听 IPv4 回环地址。
Future<void> main(List<String> args) async {
  final workers = int.parse(args[2]);
  final port = await _serve(args.first, int.parse(args[1]), 0, workers > 1);
  for (var i = 1; i < workers; i++) {
    final ready = ReceivePort();
    await Isolate.spawn(_worker, (ready.sendPort, args.first, int.parse(args[1]), port), errorsAreFatal: true);
    await ready.first;
    ready.close();
  }
  stdout.writeln(port);
}

Future<void> _worker((SendPort, String, int, int) args) async {
  final (ready, mode, count, port) = args;
  ready.send(await _serve(mode, count, port, true));
}

Future<int> _serve(String mode, int count, int port, bool shared) async {
  if (mode == 'raw' || mode == 'fixed') {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port, shared: shared);
    if (mode == 'fixed') {
      final bytes = utf8.encode('hello');
      server.listen((request) {
        request.response
          ..headers.contentType = ContentType.text
          ..contentLength = bytes.length
          ..add(bytes)
          ..close();
      });
    } else {
      server.listen(_raw);
    }
    return server.port;
  }

  final app = (mode == 'no-timer' ? ElServer(requestTimeout: null) : ElServer())
    ..get('/text', (c) => c.text('hello'))
    ..get('/json', (c) => c.json(_data))
    ..post('/echo', (c) async => c.json(await c.req.json()))
    ..get('/users/:id', (c) => c.text(c.param('id')))
    ..get('/mw', (c) => c.text('hello'), middleware: List.filled(10, (c, next) => next()));

  for (var i = 1; i <= count; i++) {
    final value = i.toString();
    app.get('/items/$value', (c) => c.text(value));
  }
  final server = await app.serve(host: InternetAddress.loopbackIPv4, port: port, shared: shared);
  return server.port;
}

/// dart:io 对照组只测文本、JSON 编码和解码，不模拟路由或中间件。
Future<void> _raw(HttpRequest request) async {
  final res = request.response;
  final path = request.uri.path;
  if (path == '/text') {
    res.headers.contentType = ContentType.text;
    res.write('hello');
  } else if (path == '/json' || path == '/echo') {
    res.headers.contentType = ContentType.json;
    final data = path == '/json' ? _data : jsonDecode(await utf8.decodeStream(request));
    res.write(jsonEncode(data));
  } else {
    res.statusCode = 404;
  }
  await res.close();
}
