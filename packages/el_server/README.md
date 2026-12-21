# el_server

基于 `dart:io` 的 Dart HTTP 框架，支持分段 Trie 路由、洋葱中间件、文件上传和不占用端口的请求测试。

```dart
import 'dart:io';

import 'package:el_server/el_server.dart';

Future<void> main() async {
  final app = ElServer();
  app.get('/hello', (c) => c.json({'message': 'Hello, el_server!'}));
  await app.serve(host: InternetAddress.loopbackIPv4, port: 8081);
}
```

启动后访问 [http://127.0.0.1:8081/hello](http://127.0.0.1:8081/hello)。
完整安装步骤和 API 用法见[仓库文档](https://github.com/luoyi58624/el_server#readme)，也可运行[交互示例](https://github.com/luoyi58624/el_server/tree/main/example)。
