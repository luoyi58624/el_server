import 'dart:convert';
import 'dart:io';

import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  test('默认限制区分普通与 multipart，按 UTF-8 字节数包含边界', () async {
    final app = ElServer();
    expect(app.maxBodySize, 1 << 20);
    expect(app.maxMultipartSize, 10 << 20);
    expect(() => ElServer(maxBodySize: -1), throwsRangeError);
    final small = ElServer(maxBodySize: 3, maxMultipartSize: 6)..post('/', (c) async => c.text(await c.req.text()));
    Future<int> send(String data, {String? type}) async =>
        (await small.request('/', method: 'POST', body: data, headers: {'Content-Type': ?type})).statusCode;
    expect(await send('中'), 200);
    expect(await send('中文'), 413);
    expect(await send('中文', type: 'Multipart/Form-Data; boundary=xyz'), 200);
    expect(await send('中文!', type: 'multipart/form-data'), 413);
  });

  test('超过流上限时取消订阅，不请求下一块，直接读取 body 也受限', () async {
    var consumed = 0;
    var closed = false;
    Stream<List<int>> chunks() async* {
      try {
        for (var i = 0; i < 5; i++) {
          consumed++;
          yield [1, 2];
        }
      } finally {
        closed = true;
      }
    }

    final app = ElServer(maxBodySize: 3)
      ..post('/', (c) async {
        await c.req.body.read().drain<void>();
        return c.text('ok');
      });
    expect((await app.request('/', method: 'POST', body: chunks())).statusCode, 413);
    expect(consumed, 2);
    expect(closed, isTrue);
  });

  test('multipart 的全局上限与调用时上限取较小者，格式错误和类型错误分开', () async {
    const type = {'content-type': 'multipart/form-data; boundary=x'};
    final app = ElServer(maxMultipartSize: 10)
      ..post('/small', (c) async {
        await c.req.multipart(maxTotalSize: 4);
        return c.text('ok');
      })
      ..post('/large', (c) async {
        await c.req.multipart(maxTotalSize: 100);
        return c.text('ok');
      });
    Future<int> send(String path, String data) async =>
        (await app.request(path, method: 'POST', headers: type, body: Stream.value(utf8.encode(data)))).statusCode;
    expect(await send('/small', '--x--'), 413);
    expect(await send('/large', '--x--'), 200);
    expect(await send('/large', 'bad'), 400);
    expect(await send('/large', '12345678901'), 413);
  });

  test('输入错误返回 400/415，业务 FormatException 仍是 500', () async {
    final app = ElServer()
      ..post('/', (c) async => c.json(await c.req.json()))
      ..get('/bug', (c) => throw FormatException('business'));
    Future<int> send(Object data, [String type = 'application/json']) async =>
        (await app.request('/', method: 'POST', body: data, headers: {'Content-Type': type})).statusCode;
    expect(await send([255]), 400);
    expect(await send('[]'), 400);
    expect(await send('{}', 'text/plain'), 415);
    expect(await send('{}', 'application/problem+json; charset=utf-8'), 200);
    expect((await app.request('/bug')).statusCode, 500);
  });

  test('真实 HTTP 声明长度和分块上传超限均返回 413', () async {
    final app = ElServer(maxBodySize: 3)..post('/', (c) async => c.text(await c.req.text()));
    final server = await app.serve(host: InternetAddress.loopbackIPv4, port: 0);
    final client = HttpClient();
    try {
      for (final chunked in [false, true]) {
        final req = await client.postUrl(Uri.parse('http://127.0.0.1:${server.port}/'));
        if (!chunked) req.contentLength = 4;
        req.add([1, 2]);
        if (chunked) await req.flush();
        req.add([3, 4]);
        final res = await req.close();
        await res.drain<void>();
        expect(res.statusCode, 413);
      }
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });
}
