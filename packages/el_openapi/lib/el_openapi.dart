/// 从 el_server 路由和 el_validator 规则生成 OpenAPI 3.1，并按需提供 Scalar 接口文档。
library;

import 'dart:async';
import 'dart:convert';

import 'package:el_server/el_server.dart';
import 'package:el_validator/el_validator.dart';

part 'src/document.dart';
part 'src/operation.dart';
part 'src/scalar.dart';
