import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'data/db/database.dart';
import 'data/repositories/library_repository.dart';
import 'services/audio/player_service.dart';
import 'state/library_provider.dart';
import 'state/player_provider.dart';
import 'state/settings_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final dir = await getApplicationDocumentsDirectory();
  Directory(dir.path).createSync(recursive: true);
  final db = AppDatabase(openAppDatabaseAt(p.join(dir.path, 'wplayer.sqlite')));

  // Android/iOS 上初始化 audio_service（后台播放 + 通知栏媒体控件），
  // 拿到与 audio_service 共用的 PlayerService；桌面/测试环境降级为普通播放器。
  final session = await initPlayerSession();
  final service = session.service;
  final repo = LibraryRepository(db);

  runApp(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        playerServiceProvider.overrideWithValue(service),
        audioServiceHandlerProvider.overrideWithValue(session.handler),
        settingsStoreProvider.overrideWithValue(
          DbSettingsStore(repo.getSetting, repo.setSetting),
        ),
      ],
      child: const WPlayerApp(),
    ),
  );
}
