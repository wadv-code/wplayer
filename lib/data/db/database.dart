import 'dart:io';

import 'package:drift/drift.dart' show QueryExecutor;
import 'package:drift/native.dart';

export 'app_database.dart' hide Track;

/// 打开数据库：应用文档目录下的 sqlite 文件，后台 isolate 执行 I/O。
QueryExecutor openAppDatabaseAt(String filePath) =>
    NativeDatabase.createInBackground(File(filePath));

/// 内存数据库（测试用）。
QueryExecutor openInMemoryDatabase() => NativeDatabase.memory();
