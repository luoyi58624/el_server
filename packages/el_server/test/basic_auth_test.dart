import 'package:el_server/auth.dart';
import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

void main() {
  ElServer appWithAuth({List<String> excludedPaths = const []}) {
    return ElServer()
      ..use(
        basicAuth(
          BasicAuthOptions(
            verify: (username, password) async => username == 'admin' && password == 'secret',
            excludedPaths: excludedPaths,
          ),
        ),
      )
      ..get('/private', (c) => c.json({'user': c.get<String>('username')}))
      ..get('/health', (c) => c.text('ok'));
  }

  test('正确凭据放行并注入 username', () async {
    final res = await appWithAuth().request('/private', headers: {'authorization': basicAuthHeader('admin', 'secret')});
    expect(res.statusCode, 200);
    expect((await res.readAsString()), contains('admin'));
  });

  test('错误密码返回 401', () async {
    final res = await appWithAuth().request('/private', headers: {'authorization': basicAuthHeader('admin', 'wrong')});
    expect(res.statusCode, 401);
  });

  test('未知用户返回 401', () async {
    final res = await appWithAuth().request(
      '/private',
      headers: {'authorization': basicAuthHeader('hacker', 'secret')},
    );
    expect(res.statusCode, 401);
  });

  test('无 Authorization 头返回 401 并携带 WWW-Authenticate', () async {
    final res = await appWithAuth().request('/private');
    expect(res.statusCode, 401);
    expect(res.headers['www-authenticate'], contains('Basic realm='));
  });

  test('非 Basic 方案返回 401', () async {
    final res = await appWithAuth().request('/private', headers: {'authorization': 'Bearer xyz'});
    expect(res.statusCode, 401);
  });

  test('excludedPaths 直接放行', () async {
    final app = appWithAuth(excludedPaths: ['/health']);
    final res = await app.request('/health');
    expect(res.statusCode, 200);
    expect((await app.request('/private')).statusCode, 401);
  });

  test('包含冒号的密码正确解析', () async {
    final app = ElServer()
      ..use(basicAuth(BasicAuthOptions(verify: (username, password) async => username == 'u' && password == 'p:a:ss')))
      ..get('/x', (c) => c.text('ok'));
    final res = await app.request('/x', headers: {'authorization': basicAuthHeader('u', 'p:a:ss')});
    expect(res.statusCode, 200);
  });

  test('中文用户名', () async {
    final app = ElServer()
      ..use(basicAuth(BasicAuthOptions(verify: (username, password) async => username == '张三' && password == 'pw')))
      ..get('/x', (c) => c.text(c.get<String>('username') ?? ''));
    final res = await app.request('/x', headers: {'authorization': basicAuthHeader('张三', 'pw')});
    expect(await res.readAsString(), '张三');
  });

  test('无效 Base64 返回 401', () async {
    final res = await appWithAuth().request('/private', headers: {'authorization': 'Basic !!!not-base64!!!'});
    expect(res.statusCode, 401);
  });
}
