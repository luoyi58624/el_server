import 'dart:convert';

import 'package:el_server/auth.dart';
import 'package:el_server/el_server.dart';
import 'package:test/test.dart';

const secret = 'test-secret-key-at-least-32-chars-long';

void main() {
  group('ElJwt', () {
    test('secret 少于 32 字符抛错', () {
      expect(() => ElJwt('short'), throwsA(isA<ArgumentError>()));
    });

    test('sign/verify 往返', () {
      final jwt = ElJwt(secret);
      final token = jwt.sign({'sub': 'user-1', 'role': 'admin'});
      final payload = jwt.verify(token);
      expect(payload, isNotNull);
      expect(payload!['sub'], 'user-1');
      expect(payload['role'], 'admin');
      expect(payload.containsKey('iat'), isTrue);
    });

    test('expiresIn 附加 exp 且在有效期内可验证', () {
      final jwt = ElJwt(secret);
      final token = jwt.sign({'sub': '1'}, expiresIn: const Duration(hours: 1));
      final payload = jwt.verify(token);
      expect(payload!['exp'], greaterThan(DateTime.now().millisecondsSinceEpoch ~/ 1000));
    });

    test('过期 token 验证失败', () {
      final jwt = ElJwt(secret);
      final token = jwt.sign({'sub': '1', 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 10});
      expect(jwt.verify(token), isNull);
    });

    test('篡改 payload 验证失败', () {
      final jwt = ElJwt(secret);
      final token = jwt.sign({'sub': '1'});
      final parts = token.split('.');
      final tampered = '${parts[0]}.${_encode({'sub': '2'})}.${parts[2]}';
      expect(jwt.verify(tampered), isNull);
    });

    test('错误密钥验证失败', () {
      final token = ElJwt(secret).sign({'sub': '1'});
      expect(ElJwt('another-secret-key-at-least-32-chars').verify(token), isNull);
    });

    test('非法 token 返回 null', () {
      final jwt = ElJwt(secret);
      expect(jwt.verify('not-a-token'), isNull);
      expect(jwt.verify('a.b.c.d'), isNull);
      expect(jwt.verify(''), isNull);
    });

    test('不同密钥签名不同', () {
      final a = ElJwt(secret).sign({'sub': '1'});
      final b = ElJwt('another-secret-key-at-least-32-chars').sign({'sub': '1'});
      expect(a.split('.').last, isNot(b.split('.').last));
    });
  });

  group('jwt 中间件', () {
    ElServer appWithJwt() {
      return ElServer()
        ..use(jwt(JwtOptions(secret: secret)))
        ..get('/profile', (c) => c.json({'sub': c.jwtPayload?['sub']}))
        ..get('/open', (c) => c.text('open'));
    }

    test('无 Authorization 头返回 401', () async {
      final res = await appWithJwt().request('/profile');
      expect(res.statusCode, 401);
      expect(res.headers['www-authenticate'], 'Bearer');
    });

    test('非 Bearer 方案返回 401', () async {
      final res = await appWithJwt().request('/profile', headers: {'authorization': 'Basic abc'});
      expect(res.statusCode, 401);
    });

    test('无效 token 返回 401', () async {
      final res = await appWithJwt().request('/profile', headers: {'authorization': 'Bearer invalid.token.here'});
      expect(res.statusCode, 401);
    });

    test('有效 token 放行并注入 payload', () async {
      final jwt = ElJwt(secret);
      final token = jwt.sign({'sub': 'user-9'});
      final res = await appWithJwt().request('/profile', headers: {'authorization': 'Bearer $token'});
      expect(res.statusCode, 200);
      expect(jsonDecode(await res.readAsString()), {'sub': 'user-9'});
    });

    test('过期 token 返回 401', () async {
      final jwt = ElJwt(secret);
      final token = jwt.sign({'sub': '1', 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 5});
      final res = await appWithJwt().request('/profile', headers: {'authorization': 'Bearer $token'});
      expect(res.statusCode, 401);
    });

    test('excludedPaths 直接放行', () async {
      final app = ElServer()
        ..use(jwt(JwtOptions(secret: secret, excludedPaths: ['/open'])))
        ..get('/open', (c) => c.text('open'));
      final res = await app.request('/open');
      expect(res.statusCode, 200);
    });

    test('自定义 payloadKey', () async {
      final user = ElKey<Map<String, dynamic>>('user');
      final app = ElServer()
        ..use(jwt(JwtOptions(secret: secret, payloadKey: user)))
        ..get('/me', (c) => c.json({'id': c.read(user)?['id']}));
      final token = ElJwt(secret).sign({'id': '42'});
      final res = await app.request('/me', headers: {'authorization': 'Bearer $token'});
      expect(jsonDecode(await res.readAsString()), {'id': '42'});
    });

    test('excludedPaths 之外仍需鉴权', () async {
      final app = ElServer()
        ..use(jwt(JwtOptions(secret: secret, excludedPaths: ['/open'])))
        ..get('/open', (c) => c.text('open'))
        ..get('/private', (c) => c.text('private'));
      expect((await app.request('/private')).statusCode, 401);
      expect((await app.request('/open')).statusCode, 200);
    });
  });
}

String _encode(Object data) => base64Url.encode(utf8.encode(jsonEncode(data))).replaceAll('=', '');
