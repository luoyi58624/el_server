import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:el_server/el_server.dart';
import 'package:el_storage/el_storage.dart';
import 'package:encrypt/encrypt.dart' as encrypt;

const _userStorageVersion = 2;

final List<ElStorageMigration> _userStorageMigrations = [
  ElStorageMigration(from: 1, to: 2, migrate: _migrateUsersToV2),
];

class _AesElCodec extends ElCodec {
  _AesElCodec(String secret) : this._(_keyFromSecret(secret));

  _AesElCodec._(encrypt.Key key) : _encrypter = encrypt.Encrypter(encrypt.AES(key));

  final encrypt.Encrypter _encrypter;

  static encrypt.Key _keyFromSecret(String secret) {
    final source = utf8.encode(secret);
    final bytes = Uint8List(32);
    for (var index = 0; index < bytes.length; index++) {
      bytes[index] = index < source.length ? source[index] : 0;
    }
    return encrypt.Key(bytes);
  }

  @override
  String encode(Uint8List bytes) {
    final iv = encrypt.IV.fromSecureRandom(16);
    final encrypted = _encrypter.encryptBytes(bytes, iv: iv);
    return '${iv.base64}.${encrypted.base64}';
  }

  @override
  Uint8List decode(String text) {
    final parts = text.split('.');
    if (parts.length != 2) throw const FormatException('AES storage payload 格式错误');
    final iv = encrypt.IV.fromBase64(parts[0]);
    final encrypted = encrypt.Encrypted.fromBase64(parts[1]);
    return Uint8List.fromList(_encrypter.decryptBytes(encrypted, iv: iv));
  }
}

void _migrateUsersToV2(Map<String, dynamic> data) {
  final rows = data['users'];
  if (rows is! List) return;
  for (final row in rows) {
    if (row is! Map) continue;
    row['role'] ??= 'member';
    row['source'] ??= 'migrated';
  }
}

void _migrateLegacyUserFile(File file) {
  if (!file.existsSync()) return;

  dynamic raw;
  try {
    raw = jsonDecode(file.readAsStringSync());
  } catch (_) {
    return;
  }
  if (raw is! Map) return;

  final data = raw.cast<String, dynamic>();
  if (data.containsKey('__el_storage_snapshot_version__') || data.containsKey('__el_storage_codec_version__')) return;
  if (!data.containsKey('users') && !data.containsKey('next_id')) return;

  file.writeAsStringSync(
    jsonEncode({'__el_storage_snapshot_version__': 1, 'version': 1, 'data': data, 'expires': <String, dynamic>{}}),
  );
}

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
    final safePage = page < 1 ? 1 : page;
    final safePageSize = pageSize < 1 ? 10 : pageSize;
    final start = (safePage - 1) * safePageSize;
    final total = _users.length;
    final end = (start + safePageSize).clamp(0, total);
    final list = start >= total
        ? <Map<String, dynamic>>[]
        : [for (var index = start; index < end; index++) Map<String, dynamic>.of(_users[index])];
    return {'list': list, 'total': total, 'page': safePage, 'pageSize': safePageSize};
  }

  Map<String, dynamic> create(Map<String, dynamic> data) {
    final id = _nextId++;
    final name = data['name'];
    final user = {
      'id': id,
      'name': name is String && name.trim().isNotEmpty ? name.trim() : 'anonymous',
      'age': _ageOf(data['age']),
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

  int? _ageOf(Object? age) {
    if (age is num) return age.toInt();
    if (age is String) return int.tryParse(age);
    return null;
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

  Map<String, dynamic> create(Map<String, dynamic> data) {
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

/// el_server 功能示例 + 纯 HTML 仪表盘（public/index.html）。
///
/// 运行：`dart run bin/main.dart`，然后访问 http://localhost:8080
///
/// 仪表盘页面由 serveStatic 加载，可操作：
/// - 请求测试器（任意 method/URL/headers/body，经 /api/proxy 代理）
/// - 文件上传（/api/upload，multipart）
/// - 本地 API 演示（ElStorage 持久化 users CRUD + 明文 public_logs）
void main() async {
  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080;
  // 示例允许 100 MiB 单文件，完整请求另留 1 MiB 给表单字段和边界。
  final app = ElServer(maxMultipartSize: 101 << 20);

  // ---------- 仪表盘静态页面（GET / → public/index.html） ----------
  app.use(serveStatic('public', index: 'index.html'));

  // ---------- 登录（admin / 123456）→ 签发 JWT ----------
  const jwtSecret = 'el-server-dashboard-secret-key-123456';
  final signer = ElJwt(jwtSecret);

  app.post('/api/login', (c) async {
    final data = await c.req.jsonOf<Map<String, dynamic>>();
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
    final data = await c.req.jsonOf<Map<String, dynamic>>();
    final method = (data['method'] as String? ?? 'GET').toUpperCase();
    final url = (data['url'] as String? ?? '').trim();
    final headers = (data['headers'] as Map?)?.cast<String, dynamic>() ?? {};
    final body = data['body'] as String?;

    if (url.isEmpty) return c.json({'error': 'url 不能为空'}, statusCode: 400);

    final start = DateTime.now();
    // 代理请求走独立 Dio 实例：不经过 ElHttp 业务拦截器链（重试/日志/缓存），
    // 任何状态码（401/404/500）都透传给前端展示
    final dio = Dio(
      BaseOptions(
        validateStatus: (_) => true,
        sendTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
      ),
    );
    try {
      final res = await dio.request<dynamic>(
        url.startsWith('http') ? url : 'http://localhost:$port$url',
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
    }
  });

  // ---------- 文件上传：仪表盘上传后端 ----------
  app.post('/api/upload', (c) async {
    final form = await c.req.multipart(maxFileSize: 100 * 1024 * 1024);
    final files = form.files.values.expand((e) => e).toList();
    final dir = Directory('uploads');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    for (final file in files) {
      await file.saveTo('uploads/${file.filename}');
    }
    return c.json({
      'files': files.map((f) => {'filename': f.filename, 'size': f.size, 'contentType': f.contentType}).toList(),
    });
  });

  // ---------- 本地 API 演示（ElStorage 快照持久化） ----------
  final storageGroup = ElStorageGroup(
    key: 'el_server_example',
    codec: _AesElCodec(Platform.environment['EL_EXAMPLE_STORAGE_KEY'] ?? 'el_server_example_storage_key_01'),
  );
  _migrateLegacyUserFile(File('${storageGroup.path}${Platform.pathSeparator}users.json'));

  final userStorage = await storageGroup.open(
    'users',
    debounceTime: 0,
    version: _userStorageVersion,
    migrations: _userStorageMigrations,
  );
  userStorage.write();
  final userStoragePath = _storageFilePath(userStorage);
  final users = _UserStore(userStorage);

  final publicStorage = await storageGroup.open('public_logs', debounceTime: 0, codec: const ElCodec());
  publicStorage.write();
  final publicStoragePath = _storageFilePath(publicStorage);
  final publicLogs = _PublicLogStore(publicStorage);

  app.get('/api/users', (c) async {
    final page = int.tryParse(c.queryParam('page', '1')) ?? 1;
    final pageSize = int.tryParse(c.queryParam('pageSize', '10')) ?? 10;
    return c.json(users.page(page: page, pageSize: pageSize));
  });

  app.post('/api/users', (c) async {
    final data = await c.req.jsonOf<Map<String, dynamic>>();
    return c.json(users.create(data), statusCode: 201);
  });

  app.post('/api/users/bulk', (c) async {
    final watch = Stopwatch()..start();
    final count = (int.tryParse(c.queryParam('count', '10000')) ?? 10000).clamp(1, 100000).toInt();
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
    final idNum = int.tryParse(c.param('id'));
    if (idNum == null) return c.json({'error': 'id 必须是数字'}, statusCode: 400);
    final user = users.find(idNum);
    return user == null ? c.json({'error': 'not found'}, statusCode: 404) : c.json(user);
  });

  app.delete('/api/users', (c) async {
    return c.json({'deleted': users.clear()});
  });

  app.delete('/api/users/:id', (c) async {
    final idNum = int.tryParse(c.param('id'));
    if (idNum == null) return c.json({'error': 'id 必须是数字'}, statusCode: 400);
    return users.delete(idNum) ? c.json({'deleted': true}) : c.json({'error': 'not found'}, statusCode: 404);
  });

  app.get('/api/public-logs', (c) {
    return c.json({'list': publicLogs.all(), 'total': publicLogs.length});
  });

  app.post('/api/public-logs', (c) async {
    final data = await c.req.jsonOf<Map<String, dynamic>>();
    return c.json(publicLogs.create(data), statusCode: 201);
  });

  app.delete('/api/public-logs', (c) {
    return c.json({'deleted': publicLogs.clear()});
  });

  app.get('/api/storage', (c) {
    return c.json({
      'users': {
        'key': userStorage.key,
        'version': userStorage.version,
        'encrypted': true,
        'snapshotBytes': _fileBytes(userStoragePath),
        'snapshotPath': userStoragePath,
      },
      'publicLogs': {
        'key': publicStorage.key,
        'version': publicStorage.version,
        'encrypted': false,
        'snapshotBytes': _fileBytes(publicStoragePath),
        'snapshotPath': publicStoragePath,
      },
    });
  });

  // ---------- 基础路由（供请求测试器演示） ----------
  app.get('/hello', (c) => c.json({'message': 'Hello, el_server!'}));

  app.get('/users/:id', (c) => c.json({'id': c.param('id')}));

  app.get('/search', (c) => c.json({'q': c.queryParam('q', 'default'), 'page': c.queryParam('page', '1')}));

  app.get('/download', (c) {
    final file = File('example/hello.txt');
    return c.stream(file.openRead(), headers: {'content-type': 'text/plain'});
  });

  app.get('/old', (c) => c.redirect('/hello'));

  final api = ElRouter()..get('/version', (c) => c.json({'version': '0.0.2'}));
  app.route('/api', api); // GET /api/version

  app.notFound((c) => c.json({'error': 'Not Found'}, statusCode: 404));

  app.onError((error, c) {
    if (error is ElHttpException) {
      return c.json({'error': error.message}, statusCode: error.statusCode, headers: error.headers);
    }
    return c.json({'error': 'Internal Server Error'}, statusCode: 500);
  });

  final server = await app.serve(port: port);
  print('Server started at http://localhost:${server.port}');
  print('Encrypted user storage snapshot: $userStoragePath');
  print('Plain public log storage snapshot: $publicStoragePath');
}
