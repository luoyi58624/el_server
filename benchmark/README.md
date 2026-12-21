# el_server HTTP 性能基线

本机回环 HTTP/1.1 测试，比较的是**具体服务实现**，不是语言排名。框架代码基于 `1128c97`，未改动生产 API。
[逐轮结果](windows-5800h.csv) 包含 27 组、81 轮数据；下表每列独立取三轮中位数。所有正式请求均返回 200，未报告传输错误。

## 复现

按[项目说明](../README.md)配置本地依赖，在仓库根目录执行。需要 Dart SDK、Python 3.8+、psutil 和 [oha](https://github.com/hatoo/oha#usage)。
`routes` 另需 Node.js 和 npm；`hello` 和 `all` 还需 Bun 和 JDK 17（含 javac）。脚本在 .temp 的临时子目录编译 AOT，按需安装 Express 5.3.0，退出时清理构建产物。

```sh
dart pub get --no-example
python -m pip install psutil
python benchmark/run.py hello
python benchmark/run.py routes
# 只测 el_server 的单 isolate 路由场景，不依赖其他服务端运行时
python benchmark/run.py el
```

结果默认覆盖写入 `.temp/<套件名>.csv`。可传 `--out`、`--connections`、`--requests`、`--warmup`、`--rounds`。
`all` 合并两个套件的场景，使用短测参数，不等同于分别跑上面的两组基线。归档 CSV 额外添加了 suite 列。

- 机器：Windows，Ryzen 7 5800H（8 核 16 线程）。Dart 3.14.3 AOT，Node 26.13.0，Bun 1.3.8，JDK 17.0.11，oha 1.12.1。
- 客户端和服务端同机，顺序运行，不绑核。仅监听 127.0.0.1 随机端口。每个路径先校验状态码和响应内容，再预热一次；每轮校验 200 数量、错误分布和总响应体字节数。
- CPU 是服务端进程的用户态和内核态 CPU 时间增量除以实测耗时（含启动 oha），包括运行时辅助线程，不含压测客户端。1.0 约为占用一个逻辑核。RSS 是每轮结束时的驻留内存，不是峰值或堆大小。
- 表中 P99 是各轮第 99 百分位延迟的中位数，不是合并所有请求后的分位数。短测容易受预热、调度和后台负载影响，不宜解读几个百分点的差异。

## hello：5 字节文本

`oha http://127.0.0.1:<port>/text -n 50000 -c 50`，每组先预热 10,000 次。50 是并发连接数，50,000 是每轮总请求数，RPS 是每秒完成数。

| 服务 | RPS | P50 ms | P99 ms | CPU 等效核 | RSS MiB |
| --- | ---: | ---: | ---: | ---: | ---: |
| el_server，1 isolate | 12,111 | 3.978 | 6.496 | 1.19 | 46.7 |
| el_server，4 isolate | 29,694 | 1.608 | 3.357 | 4.17 | 47.3 |
| el_server，8 isolate | 39,758 | 0.999 | 4.511 | 5.50 | 47.8 |
| el_server，1 isolate，关闭请求超时 | 12,862 | 3.797 | 5.265 | 1.18 | 46.8 |
| dart:io，判断路径后 write | 15,045 | 3.258 | 4.790 | 1.20 | 46.5 |
| dart:io，不判断路径，固定字节和长度 | 16,220 | 2.993 | 4.329 | 1.20 | 46.7 |
| Express 5 | 31,409 | 1.546 | 2.191 | 0.97 | 58.5 |
| Bun，逐请求创建 Response | 57,977 | 0.816 | 1.644 | 0.95 | 127.0 |
| Bun，预注册静态 Response | 71,822 | 0.657 | 1.486 | 0.93 | 104.3 |
| JDK HttpServer，1 业务线程 | 34,380 | 1.438 | 2.426 | 1.77 | 388.6 |
| JDK HttpServer，8 业务线程 | 75,577 | 0.610 | 1.382 | 5.24 | 403.0 |

- [Dart](server.dart) 各 isolate 独立注册路由，通过 [shared 监听](https://api.dart.dev/dart-io/HttpServer/bind.html)分配连接。8 isolate 吞吐为 1 个的 3.28 倍，但 P99 比 4 个高。固定 50 条长连接不能说明最大扩展能力。
- 同为单 isolate，el_server 比原生路径判断版低约 19.5%。即使绕过框架、预编码响应，原生样例依然与 Bun 有明显差距。这里没有对 HTTP 解析、写出、内存分配或调度分别计时，不能锁定具体热点。
- [Express](express.cjs) 运行在 production 模式，禁用 ETag 和 X-Powered-By。[Bun](bun.js) 的[静态响应](https://bun.com/docs/runtime/http/routing#static-responses)不需要逐次执行 JS 处理器。[Java](Hello.java) 用 JDK 自带 HttpServer 和固定线程池，复用字节数组；线程数只指业务线程池，不代表 JVM 总线程数。
- 各实现响应体相同，响应头、编码和写出方式并不完全一致。没有数据库、外部 I/O、TLS 或复杂业务。

## routes：接口与路由表

单 isolate 对比单 Node 进程。每个路径预热 1,000 次，每轮 5,000 次、50 并发。普通接口共用同一进程、依次测试；每个大路由表使用新进程。此组预热和轮长较短，尤其 Express 的文本结果与上表不同，不宜跨组计算开销。

| 场景 | el_server RPS | Express RPS | el_server P99 ms | Express P99 ms |
| --- | ---: | ---: | ---: | ---: |
| GET /text | 12,110 | 18,139 | 5.622 | 4.689 |
| GET /json，编码小对象 | 11,986 | 24,225 | 5.733 | 3.461 |
| POST /echo，解析再编码 JSON | 9,351 | 19,112 | 7.546 | 4.409 |
| GET /users/42，读取路径参数 | 11,103 | 24,195 | 6.210 | 3.624 |
| GET /mw，10 层空中间件 | 11,780 | 24,771 | 5.984 | 3.397 |
| GET /items/100 | 11,732 | 17,193 | 6.696 | 4.635 |
| GET /items/1000 | 12,090 | 5,869 | 5.851 | 10.517 |
| GET /items/10000 | 10,760 | 619 | 9.912 | 143.535 |

最后三行在 5 条基础路由之外额外注册 N 条独立的静态路径，每次只请求最后注册的那条。
这是刻意放大查找成本的场景，不是随机访问，更不等同于用一条 `/items/:id` 匹配一万个 ID。
实际选型应按自己的路径分布、负载和目标延迟复测。
