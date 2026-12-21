import 'dart:io';

import 'package:dio/dio.dart';
import 'package:el_server/auth.dart';
import 'package:el_server/el_server.dart';
import 'package:el_server/static.dart';
import 'package:el_storage/el_storage.dart';
import 'package:el_validator/el_validator.dart';

import 'demos.dart';

String _storageFilePath(ElStorage storage) => '${storage.path!}${Platform.pathSeparator}${storage.key}.json';

int _fileBytes(String path) {
  final file = File(path);
  return file.existsSync() ? file.lengthSync() : 0;
}

class _UserStore {
  _UserStore(this._storage) {
    _users = _loadUsers();
    _nextId = _loadNextId();
  }

  final ElStorage _storage;
  late final List<Map<String, dynamic>> _users;
  late int _nextId;

  List<Map<String, dynamic>> _loadUsers() {
    final rows = _storage.getItem<Object?>('users');
    if (rows is! List) return [];
    final users = [
      for (final row in rows)
        if (row is Map) {for (final entry in row.entries) '${entry.key}': entry.value},
    ];
    users.sort((left, right) => _idOf(left).compareTo(_idOf(right)));
    return users;
  }

  Map<String, dynamic> page({required int page, required int pageSize}) {
    final safePage = page.clamp(1, 1000000000);
    final safePageSize = pageSize.clamp(1, 100);
    final start = (safePage - 1) * safePageSize;
    final total = _users.length;
    final end = (start + safePageSize).clamp(0, total);
    final list = start >= total
        ? <Map<String, dynamic>>[]
        : [for (var index = start; index < end; index++) Map<String, dynamic>.of(_users[index])];
    return {'list': list, 'total': total, 'page': safePage, 'pageSize': safePageSize};
  }

  Map<String, dynamic> create(Map<String, Object?> data) {
    final id = _nextId++;
    final name = data['name'];
    final user = {
      'id': id,
      'name': name is String && name.trim().isNotEmpty ? name.trim() : 'anonymous',
      'age': data['age'].toIntOrNull(),
      'role': _roleOf(data['role']),
      'source': 'api',
    };
    _users.add(user);
    _save();
    return user;
  }

  Map<String, dynamic> createMany(int count) {
    final watch = Stopwatch()..start();
    final startId = _nextId;
    for (var offset = 0; offset < count; offset++) {
      final id = startId + offset;
      _users.add({'id': id, 'name': 'batch_user_$id', 'age': 18 + id % 40, 'role': 'member', 'source': 'bulk'});
    }
    _nextId = startId + count;
    _save();
    watch.stop();
    return {
      'inserted': count,
      'total': _users.length,
      'fromId': startId,
      'toId': startId + count - 1,
      'buildMs': watch.elapsedMilliseconds,
    };
  }

  Map<String, dynamic>? find(int id) {
    final index = _indexOf(id);
    return index == -1 ? null : Map<String, dynamic>.of(_users[index]);
  }

  int clear() {
    final count = _users.length;
    _users.clear();
    _nextId = 1;
    _save();
    return count;
  }

  bool delete(int id) {
    final index = _indexOf(id);
    if (index == -1) return false;
    _users.removeAt(index);
    _save();
    return true;
  }

  int _loadNextId() {
    final saved = _storage.getItem<Object?>('next_id');
    if (saved is num && saved > 0) return saved.toInt();

    var id = 1;
    for (final user in _users) {
      final current = _idOf(user);
      if (current >= id) id = current + 1;
    }
    return id;
  }

  int _idOf(Map<String, dynamic> user) {
    final id = user['id'];
    return id is num ? id.toInt() : 0;
  }

  String _roleOf(Object? role) {
    if (role is String && role.trim().isNotEmpty) return role.trim();
    return 'member';
  }

  int _indexOf(int id) {
    var left = 0;
    var right = _users.length - 1;
    while (left <= right) {
      final middle = left + ((right - left) >> 1);
      final current = _idOf(_users[middle]);
      if (current == id) return middle;
      if (current < id) {
        left = middle + 1;
      } else {
        right = middle - 1;
      }
    }
    return -1;
  }

  void _save() {
    _storage.setItem('users', _users, write: false);
    _storage.setItem('next_id', _nextId, write: false);
    _storage.write();
  }
}

class _PublicLogStore {
  _PublicLogStore(this._storage) {
    _logs = _loadLogs();
    _nextId = _loadNextId();
  }

  final ElStorage _storage;
  late final List<Map<String, dynamic>> _logs;
  late int _nextId;

  int get length => _logs.length;

  List<Map<String, dynamic>> all() => [for (final log in _logs) Map<String, dynamic>.of(log)];

  Map<String, dynamic> create(Map<String, Object?> data) {
    final message = data['message'];
    final log = {
      'id': _nextId++,
      'message': message is String && message.trim().isNotEmpty ? message.trim() : 'public log',
      'created_at': DateTime.now().toIso8601String(),
    };
    _logs.add(log);
    _save();
    return log;
  }

  int clear() {
    final count = _logs.length;
    _logs.clear();
    _nextId = 1;
    _save();
    return count;
  }

  List<Map<String, dynamic>> _loadLogs() {
    final rows = _storage.getItem<Object?>('logs');
    if (rows is! List) return [];
    final logs = [
      for (final row in rows)
        if (row is Map) {for (final entry in row.entries) '${entry.key}': entry.value},
    ];
    logs.sort((left, right) => _idOf(left).compareTo(_idOf(right)));
    return logs;
  }

  int _loadNextId() {
    final saved = _storage.getItem<Object?>('next_id');
    if (saved is num && saved > 0) return saved.toInt();

    var id = 1;
    for (final log in _logs) {
      final current = _idOf(log);
      if (current >= id) id = current + 1;
    }
    return id;
  }

  int _idOf(Map<String, dynamic> log) {
    final id = log['id'];
    return id is num ? id.toInt() : 0;
  }

  void _save() {
    _storage.setItem('logs', _logs, write: false);
    _storage.setItem('next_id', _nextId, write: false);
    _storage.write();
  }
}

/// el_server 功能示例 + 交互式示例（/）和仪表盘（/dashboard.html）。
///
/// 运行：`dart run bin/main.dart`，然后访问 http://localhost:8080
///
/// 仪表盘页面由 serveStatic 加载，可操作：
/// - 请求测试器（任意 method/URL/headers/body，经 /api/proxy 代理）
/// - 文件上传（/api/upload，multipart）
/// - 本地 API 演示（ElStorage 持久化 users CRUD + 明文 public_logs）
void main() async {
  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080;
  final app = ElServer();
  app.use(requestId());
  app.use(secureHeaders());
  app.use(compress(), path: '/demo/examples');

  // ---------- 交互示例和仪表盘（GET / → public/index.html） ----------
  app.use(serveStatic('public', index: 'index.html'));

  // ---------- 登录（admin / 123456）→ 签发 JWT ----------
  const jwtSecret = 'el-server-dashboard-secret-key-123456';
  final signer = ElJwt(jwtSecret);

  app.post('/api/login', (c) async {
    final data = await c.req.json();
    final username = data['username'];
    final password = data['password'];
    if (username == 'admin' && password == '123456') {
      return c.json({
        'token': signer.sign({'username': username}, expiresIn: const Duration(hours: 2)),
      });
    }
    return c.json({'error': '用户名或密码错误'}, statusCode: 401);
  });

  // ---------- 授权：/api 全部端点需 Bearer token（登录接口除外） ----------
  app.use(
    jwt(JwtOptions(secret: jwtSecret, excludedPaths: ['/api/login'])),
    path: '/api',
  );

  // ---------- 请求代理：仪表盘请求测试器后端 ----------
  app.post('/api/proxy', (c) async {
    final data = await c.req.json();
    final method = (data['method'] as String? ?? 'GET').toUpperCase();
    final url = (data['url'] as String? ?? '').trim();
    final headers = Map<String, dynamic>.of((data['headers'] as Map?)?.cast<String, dynamic>() ?? {});
    final body = data['body'] as String?;

    final local = url.startsWith('/');
    final target = local ? Uri.parse('http://127.0.0.1:${c.raw!.connectionInfo!.localPort}$url') : Uri.tryParse(url);
    if (target == null || !{'http', 'https'}.contains(target.scheme) || target.host.isEmpty) {
      throw ElHttpException(400, '请填写以 / 开头的路径或完整的 HTTP 地址');
    }

    final start = DateTime.now();
    // 外部请求不得自动携带仪表盘的演示令牌。
    if (!local) {
      headers.removeWhere(
        (name, value) => name.toLowerCase() == 'authorization' && value == c.headers['authorization'],
      );
    }
    final dio = Dio(
      BaseOptions(
        validateStatus: (_) => true,
        followRedirects: false,
        connectTimeout: const Duration(seconds: 5),
        sendTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
      ),
    );
    try {
      final res = await dio.request<dynamic>(
        target.toString(),
        options: Options(method: method, headers: headers, responseType: ResponseType.plain),
        data: (body == null || body.isEmpty) ? null : body,
      );
      return c.json({
        'status': res.statusCode,
        'ms': DateTime.now().difference(start).inMilliseconds,
        'headers': res.headers.map.entries.map((e) => '${e.key}: ${e.value.first}').toList(),
        'body': res.data,
      });
    } on DioException catch (e) {
      // 连接失败 / 超时等非响应类错误
      final status = e.response?.statusCode ?? 0;
      return c.json({
        'status': status,
        'ms': DateTime.now().difference(start).inMilliseconds,
        'error': '${e.type}: ${e.message}',
        'body': e.response?.data,
      });
    } finally {
      dio.close();
    }
  });

  // ---------- 文件上传：仪表盘上传后端 ----------
  app.post('/api/upload', (c) async {
    final dir = await Directory('uploads').create(recursive: true);
    final batch = await dir.createTemp('batch-');
    final files = <Map<String, Object>>[];
    try {
      await for (final part in c.req.multipartStream(maxFileSize: 100 << 20)) {
        if (part.filename == null) continue;
        // 不把客户端提供的路径用于写入；本次请求完全成功后才保留这一批文件。
        final size = await part.saveTo('${batch.path}/${files.length}.bin');
        files.add({'filename': part.filename!, 'size': size, 'contentType': part.contentType});
      }
      if (files.isEmpty) throw ElHttpException(400, '缺少文件');
      if (c.isCancelled) throw ElHttpException(408, '上传已取消');
      return c.json({'files': files});
    } catch (_) {
      await batch.delete(recursive: true);
      rethrow;
    }
  }, options: const ElRouteOptions(maxBodySize: 101 << 20));

  // ---------- 本地 API 演示（ElStorage 快照持久化） ----------
  // 1.0 仅使用普通 JSON 快照，独立目录保留旧版编码文件。
  final storageGroup = ElStorageGroup(path: Platform.environment['EL_EXAMPLE_DATA'], key: 'el_server_example_v1');
  final userStorage = await storageGroup.open('users', debounceTime: 0);
  final users = _UserStore(userStorage);
  final userStoragePath = _storageFilePath(userStorage);
  final publicStorage = await storageGroup.open('public_logs', debounceTime: 0);
  final publicStoragePath = _storageFilePath(publicStorage);
  final publicLogs = _PublicLogStore(publicStorage);
  final store = await storageGroup.open('playground', debounceTime: 0);
  Demos.register(app, store, jwtSecret);

  app.get('/api/users', (c) async {
    final page = c.query['page'].toIntOrNull() ?? 1;
    final pageSize = c.query['pageSize'].toIntOrNull() ?? 10;
    return c.json(users.page(page: page, pageSize: pageSize));
  });

  app.post('/api/users', (c) async {
    final data = await c.req.json();
    return c.json(users.create(data), statusCode: 201);
  });

  app.post('/api/users/bulk', (c) async {
    final watch = Stopwatch()..start();
    final count = (c.query['count'].toIntOrNull() ?? 10000).clamp(1, 100000).toInt();
    final result = users.createMany(count);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    watch.stop();
    return c.json({
      ...result,
      'elapsedMs': watch.elapsedMilliseconds,
      'snapshotBytes': _fileBytes(userStoragePath),
      'snapshotPath': userStoragePath,
    }, statusCode: 201);
  });

  app.get('/api/users/:id', (c) async {
    final idNum = c.param('id').toIntOrNull();
    if (idNum == null) return c.json({'error': 'id 必须是数字'}, statusCode: 400);
    final user = users.find(idNum);
    return user == null ? c.json({'error': 'not found'}, statusCode: 404) : c.json(user);
  });

  app.delete('/api/users', (c) async {
    return c.json({'deleted': users.clear()});
  });

  app.delete('/api/users/:id', (c) async {
    final idNum = c.param('id').toIntOrNull();
    if (idNum == null) return c.json({'error': 'id 必须是数字'}, statusCode: 400);
    return users.delete(idNum) ? c.json({'deleted': true}) : c.json({'error': 'not found'}, statusCode: 404);
  });

  app.get('/api/public-logs', (c) {
    return c.json({'list': publicLogs.all(), 'total': publicLogs.length});
  });

  app.post('/api/public-logs', (c) async {
    final data = await c.req.json();
    return c.json(publicLogs.create(data), statusCode: 201);
  });

  app.delete('/api/public-logs', (c) {
    return c.json({'deleted': publicLogs.clear()});
  });

  app.get('/api/storage', (c) {
    return c.json({
      'users': {
        'key': userStorage.key,
        'encrypted': false,
        'snapshotBytes': _fileBytes(userStoragePath),
        'snapshotPath': userStoragePath,
      },
      'publicLogs': {
        'key': publicStorage.key,
        'encrypted': false,
        'snapshotBytes': _fileBytes(publicStoragePath),
        'snapshotPath': publicStoragePath,
      },
    });
  });

  // ---------- 基础路由（供请求测试器演示） ----------
  app.get('/users/:id', (c) => c.json({'id': c.param('id')}));

  app.get('/search', (c) => c.json({'q': c.queryParam('q', 'default'), 'page': c.queryParam('page', '1')}));

  app.get('/download', (c) {
    final file = File('public/hello.txt');
    return c.stream(file.openRead(), headers: {'content-type': 'text/plain'});
  });

  app.get('/old', (c) => c.redirect('/hello'));

  final api = ElRouter()..get('/version', (c) => c.json({'version': '0.0.2'}));
  app.route('/api', api); // GET /api/version

  app.notFound((c) => c.json({'error': 'Not Found'}, statusCode: 404));

  app.onError((error, c) {
    if (error is ElValidationException) return error.toResponse();
    if (error is ElHttpException) {
      return c.json({'error': error.message}, statusCode: error.statusCode, headers: error.headers);
    }
    return c.json({'error': 'Internal Server Error'}, statusCode: 500);
  });

  final server = await app.serve(host: InternetAddress.loopbackIPv4, port: port);
  print('Server started at http://localhost:${server.port}');
  print('User storage snapshot: $userStoragePath');
  print('Plain public log storage snapshot: $publicStoragePath');
}
