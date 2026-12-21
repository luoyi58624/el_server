import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  test('默认日志输出请求与响应两行', () async {
    final lines = <String>[];
    final app = ElServer()
      ..use(
        logger(
          onRequest: (c) => lines.add('req ${c.method} ${c.path}'),
          onResponse: (c, ms) => lines.add('res ${c.response?.statusCode} ${ms}ms'),
        ),
      )
      ..get('/hello', (c) => c.text('ok'));
    await app.request('/hello');
    expect(lines.length, 2);
    expect(lines[0], 'req GET /hello');
    expect(lines[1], startsWith('res 200 '));
    expect(lines[1], endsWith('ms'));
  });

  test('404 也记录响应状态码', () async {
    final lines = <String>[];
    final app = ElServer()
      ..use(logger(onResponse: (c, ms) => lines.add('${c.response?.statusCode}')))
      ..get('/hello', (c) => c.text('ok'));
    await app.request('/nope');
    expect(lines.single, '404');
  });

  test('异常请求仍记录（错误处理后 statusCode 为 500）', () async {
    final lines = <String>[];
    final app = ElServer()
      ..use(logger(onResponse: (c, ms) => lines.add('${c.response?.statusCode}')))
      ..get('/boom', (c) => throw StateError('boom'));
    final res = await app.request('/boom');
    expect(res.statusCode, 500);
    expect(lines.single, '500');
  });
}
