import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/services/update_service.dart';
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/state/settings_provider.dart';
import 'package:wplayer/state/update_provider.dart';
import 'package:wplayer/ui/pages/home_page.dart';
import 'package:wplayer/ui/pages/settings_page.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  RequestOptions? lastOptions;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    lastOptions = options;
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, {int status = 200}) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

class _FakeUpdateService extends UpdateService {
  _FakeUpdateService({this.result, this.error});

  final UpdateInfo? result;
  final Object? error;

  @override
  Future<UpdateInfo?> check() async {
    if (error != null) throw error!;
    return result;
  }

  @override
  Future<String> currentVersionLabel() async => 'v1.0.0 (1)';
}

void main() {
  group('UpdateInfo / DownloadProgress', () {
    test('fromJson 解析字段并容忍缺失字段', () {
      final info = UpdateInfo.fromJson(const {
        'versionCode': 12,
        'versionName': ' 1.0.11 ',
        'url': ' https://github.com/wadv-code/wplayer/releases/download/v1.0.11/wplayer-1.0.11-arm64-v8a.apk ',
        'urls': {
          'arm64-v8a':
              ' https://github.com/wadv-code/wplayer/releases/download/v1.0.11/wplayer-1.0.11-arm64-v8a.apk ',
          'armeabi-v7a':
              'https://github.com/wadv-code/wplayer/releases/download/v1.0.11/wplayer-1.0.11-armeabi-v7a.apk',
          'x86_64': '',
        },
        'notes': ' 修复若干问题 ',
        'force': true,
      });
      expect(info.versionCode, 12);
      expect(info.versionName, '1.0.11');
      expect(
        info.url,
        'https://github.com/wadv-code/wplayer/releases/download/v1.0.11/wplayer-1.0.11-arm64-v8a.apk',
      );
      expect(info.urls, {
        'arm64-v8a':
            'https://github.com/wadv-code/wplayer/releases/download/v1.0.11/wplayer-1.0.11-arm64-v8a.apk',
        'armeabi-v7a':
            'https://github.com/wadv-code/wplayer/releases/download/v1.0.11/wplayer-1.0.11-armeabi-v7a.apk',
      });
      expect(info.urlForAbi('arm64-v8a'), info.url);
      expect(
        info.urlForAbi('armeabi-v7a'),
        'https://github.com/wadv-code/wplayer/releases/download/v1.0.11/wplayer-1.0.11-armeabi-v7a.apk',
      );
      expect(info.urlForAbi('x86_64'), info.url);
      expect(info.urlForAbi('riscv64'), info.url);
      expect(info.urlForAbi(null), info.url);
      expect(info.notes, '修复若干问题');
      expect(info.force, isTrue);
      expect(info.hasDownloadUrl, isTrue);

      final empty = UpdateInfo.fromJson(const {});
      expect(empty.versionCode, 0);
      expect(empty.versionName, isEmpty);
      expect(empty.url, isEmpty);
      expect(empty.urls, isEmpty);
      expect(empty.notes, isEmpty);
      expect(empty.force, isFalse);
      expect(empty.hasDownloadUrl, isFalse);
    });

    test('默认清单地址保持 GitHub 直链，不写入代理地址', () {
      expect(UpdateService.defaultManifestUrl, UpdateService.directManifestUrl);
      expect(UpdateService.defaultManifestUrl, isNot(contains(UpdateService.githubProxy)));
    });

    test('GitHub 地址自动改写为 gh-proxy，代理/非 GitHub 地址保持不变', () {
      expect(
        UpdateService.proxifyUrl(
          'https://github.com/wadv-code/wplayer/releases/download/v1.0.0/wplayer-1.0.0-arm64-v8a.apk',
        ),
        'https://edgeone.gh-proxy.org/https://github.com/wadv-code/wplayer/releases/download/v1.0.0/wplayer-1.0.0-arm64-v8a.apk',
      );
      const proxied =
          'https://edgeone.gh-proxy.org/https://github.com/wadv-code/wplayer/releases/latest/download/version.json';
      expect(UpdateService.proxifyUrl(proxied), proxied);
      expect(
        UpdateService.proxifyUrl('https://example.com/a.apk'),
        'https://example.com/a.apk',
      );
      // 自定义代理地址会自动补全协议和结尾斜杠。
      expect(
        UpdateService.proxifyUrl(
          'https://github.com/wadv-code/wplayer/releases/download/v1.0.0/a.apk',
          proxyBase: 'proxy.example.com',
        ),
        'https://proxy.example.com/https://github.com/wadv-code/wplayer/releases/download/v1.0.0/a.apk',
      );
    });

    test('resolveDownloadUrl 按设备 ABI 选择地址并支持兜底', () {
      const info = UpdateInfo(
        versionCode: 12,
        versionName: '1.0.11',
        url: 'https://example.com/wplayer-1.0.11-arm64-v8a.apk',
        urls: {
          'arm64-v8a': 'https://example.com/wplayer-1.0.11-arm64-v8a.apk',
          'armeabi-v7a': 'https://example.com/wplayer-1.0.11-armeabi-v7a.apk',
          'x86_64': 'https://example.com/wplayer-1.0.11-x86_64.apk',
        },
      );
      final dio = Dio(BaseOptions(validateStatus: (_) => true));
      expect(
        UpdateService(dio: dio, abiReader: () => 'arm64-v8a').resolveDownloadUrl(info),
        'https://example.com/wplayer-1.0.11-arm64-v8a.apk',
      );
      expect(
        UpdateService(dio: dio, abiReader: () => 'armeabi-v7a').resolveDownloadUrl(info),
        'https://example.com/wplayer-1.0.11-armeabi-v7a.apk',
      );
      expect(
        UpdateService(dio: dio, abiReader: () => 'x86_64').resolveDownloadUrl(info),
        'https://example.com/wplayer-1.0.11-x86_64.apk',
      );
      expect(
        UpdateService(dio: dio, abiReader: () => 'riscv64').resolveDownloadUrl(info),
        info.url,
      );
      expect(
        UpdateService(dio: dio, abiReader: () => null).resolveDownloadUrl(info),
        info.url,
      );
      const urlsOnly = UpdateInfo(
        versionCode: 12,
        versionName: '1.0.11',
        url: '',
        urls: {'arm64-v8a': 'https://example.com/arm64.apk'},
      );
      expect(
        UpdateService(dio: dio, abiReader: () => 'arm64-v8a').resolveDownloadUrl(urlsOnly),
        'https://example.com/arm64.apk',
      );
      expect(
        UpdateService(dio: dio, abiReader: () => 'x86_64').resolveDownloadUrl(urlsOnly),
        'https://example.com/arm64.apk',
      );
      const noUrl = UpdateInfo(versionCode: 12, versionName: '1.0.11', url: '');
      expect(
        UpdateService(dio: dio, abiReader: () => 'arm64-v8a').resolveDownloadUrl(noUrl),
        isNull,
      );
      const githubInfo = UpdateInfo(
        versionCode: 12,
        versionName: '1.0.11',
        url: 'https://github.com/wadv-code/wplayer/releases/download/v1.0.11/wplayer-1.0.11-arm64-v8a.apk',
      );
      expect(
        UpdateService(dio: dio, abiReader: () => 'arm64-v8a').resolveDownloadUrl(githubInfo),
        githubInfo.url,
      );
      expect(
        UpdateService(
          dio: dio,
          abiReader: () => 'arm64-v8a',
          proxyConfigReader: () => const UpdateProxyConfig(enabled: true),
        ).resolveDownloadUrl(githubInfo),
        'https://edgeone.gh-proxy.org/https://github.com/wadv-code/wplayer/releases/download/v1.0.11/wplayer-1.0.11-arm64-v8a.apk',
      );
      expect(
        UpdateService(
          dio: dio,
          abiReader: () => 'arm64-v8a',
          proxyConfigReader: () => const UpdateProxyConfig(
            enabled: true,
            url: 'https://my-proxy.example/',
          ),
        ).resolveDownloadUrl(githubInfo),
        'https://my-proxy.example/https://github.com/wadv-code/wplayer/releases/download/v1.0.11/wplayer-1.0.11-arm64-v8a.apk',
      );
    });

    test('download 缓存文件名包含 versionCode，避免同名新包复用旧文件', () {
      final service = UpdateService(dio: Dio(), abiReader: () => 'arm64-v8a');
      const old = UpdateInfo(
        versionCode: 12,
        versionName: '1.0.11',
        url: 'https://example.com/a.apk',
      );
      const rebuilt = UpdateInfo(
        versionCode: 13,
        versionName: '1.0.11',
        url: 'https://example.com/a.apk',
      );
      expect(service.cacheFileName(old, 'arm64-v8a'), 'wplayer-1.0.11-12-arm64-v8a.apk');
      expect(service.cacheFileName(rebuilt, 'arm64-v8a'), 'wplayer-1.0.11-13-arm64-v8a.apk');
      expect(service.cacheFileName(rebuilt, null), 'wplayer-1.0.11-13.apk');
      const weird = UpdateInfo(
        versionCode: 1,
        versionName: '../bad name',
        url: 'https://example.com/a.apk',
      );
      expect(service.cacheFileName(weird, 'x86_64'), 'wplayer-.._bad_name-1-x86_64.apk');
    });

    test('fraction 与 remaining 处理未知大小与零速率', () {
      const half = DownloadProgress(received: 500, total: 1000, speed: 100);
      expect(half.fraction, 0.5);
      expect(half.remaining, const Duration(seconds: 5));

      const over = DownloadProgress(received: 1500, total: 1000, speed: 100);
      expect(over.fraction, 1.0);
      expect(over.remaining, Duration.zero);

      const unknown = DownloadProgress(received: 100, total: 0, speed: 100);
      expect(unknown.fraction, isNull);
      expect(unknown.remaining, isNull);

      const stalled = DownloadProgress(received: 100, total: 1000, speed: 0);
      expect(stalled.fraction, 0.1);
      expect(stalled.remaining, isNull);
    });
  });

  group('UpdateService.check', () {
    UpdateService serviceWith(
      Future<ResponseBody> Function(RequestOptions options) handler, {
      int currentCode = 5,
    }) {
      final dio = Dio(BaseOptions(validateStatus: (_) => true));
      dio.httpClientAdapter = _FakeAdapter(handler);
      return UpdateService(
        manifestUrl:
            'https://github.com/wadv-code/wplayer/releases/latest/download/version.json',
        dio: dio,
        versionCodeReader: () async => currentCode,
        versionLabelReader: () async => 'v1.0.0 (5)',
      );
    }

    test('服务器版本更高时返回更新信息并带防缓存时间戳', () async {
      final dio = Dio(BaseOptions(validateStatus: (_) => true));
      final adapter = _FakeAdapter((_) async => _json(const {
            'versionCode': 6,
            'versionName': '1.0.1',
            'url': 'https://github.com/wadv-code/wplayer/releases/download/v1.0.1/wplayer-1.0.1.apk',
            'notes': '更新说明',
            'force': true,
          }));
      dio.httpClientAdapter = adapter;
      final service = UpdateService(
        dio: dio,
        versionCodeReader: () async => 5,
      );

      final info = await service.check();
      expect(info, isNotNull);
      expect(info!.versionCode, 6);
      expect(info.versionName, '1.0.1');
      expect(info.notes, '更新说明');
      expect(info.force, isTrue);
      expect(adapter.lastOptions!.uri.host, 'github.com');
      expect(
        adapter.lastOptions!.uri.path,
        '/wadv-code/wplayer/releases/latest/download/version.json',
      );
      expect(adapter.lastOptions!.uri.queryParameters['t'], isNotEmpty);
    });

    test('开启代理后检查更新默认走 gh-proxy，支持自定义代理地址', () async {
      final dio = Dio(BaseOptions(validateStatus: (_) => true));
      final adapter = _FakeAdapter((_) async => _json(const {
            'versionCode': 6,
            'versionName': '1.0.1',
            'url': 'https://github.com/wadv-code/wplayer/releases/download/v1.0.1/wplayer-1.0.1.apk',
          }));
      dio.httpClientAdapter = adapter;
      final service = UpdateService(
        dio: dio,
        versionCodeReader: () async => 5,
        proxyConfigReader: () => const UpdateProxyConfig(enabled: true),
      );
      await service.check();
      expect(adapter.lastOptions!.uri.host, 'edgeone.gh-proxy.org');
      expect(
        adapter.lastOptions!.uri.path,
        '/https://github.com/wadv-code/wplayer/releases/latest/download/version.json',
      );

      final custom = UpdateService(
        dio: dio,
        versionCodeReader: () async => 5,
        proxyConfigReader: () => const UpdateProxyConfig(
          enabled: true,
          url: 'https://proxy.example.com',
        ),
      );
      await custom.check();
      expect(adapter.lastOptions!.uri.host, 'proxy.example.com');
      expect(
        adapter.lastOptions!.uri.path,
        '/https://github.com/wadv-code/wplayer/releases/latest/download/version.json',
      );
    });

    test('代理检查更新失败时自动回退 GitHub 直连', () async {
      final dio = Dio(BaseOptions(validateStatus: (_) => true));
      final adapter = _FakeAdapter((options) async {
        if (options.uri.host == 'edgeone.gh-proxy.org') {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        }
        return _json(const {
          'versionCode': 6,
          'versionName': '1.0.1',
          'url': 'https://github.com/wadv-code/wplayer/releases/download/v1.0.1/wplayer-1.0.1-arm64-v8a.apk',
        });
      });
      dio.httpClientAdapter = adapter;
      final service = UpdateService(
        dio: dio,
        versionCodeReader: () async => 5,
        proxyConfigReader: () => const UpdateProxyConfig(enabled: true),
      );

      final info = await service.check();
      expect(info, isNotNull);
      expect(info!.versionCode, 6);
      expect(adapter.lastOptions!.uri.host, 'github.com');
    });

    test('服务器版本不高于当前版本时返回 null', () async {
      final service = serviceWith(
        (_) async => _json(const {
          'versionCode': 5,
          'versionName': '1.0.0',
          'url': 'https://github.com/wadv-code/wplayer/releases/download/v1.0.0/wplayer-1.0.0.apk',
        }),
        currentCode: 5,
      );
      expect(await service.check(), isNull);

      final older = serviceWith(
        (_) async => _json(const {
          'versionCode': 4,
          'versionName': '0.9.0',
          'url': 'https://github.com/wadv-code/wplayer/releases/download/v0.9.0/wplayer-0.9.0.apk',
        }),
        currentCode: 5,
      );
      expect(await older.check(), isNull);
    });

    test('分 ABI 安装包的偏移 versionCode 按基础构建号比较', () async {
      expect(UpdateService.baseVersionCode(2003), 3);
      expect(UpdateService.baseVersionCode(3004), 4);
      expect(UpdateService.baseVersionCode(4), 4);

      final code3 = serviceWith(
        (_) async => _json(const {
          'versionCode': 3,
          'versionName': '1.0.2',
          'url': 'https://github.com/wadv-code/wplayer/releases/download/v1.0.2/wplayer-1.0.2-arm64-v8a.apk',
        }),
        currentCode: 2003,
      );
      expect(await code3.check(), isNull);

      final code4 = serviceWith(
        (_) async => _json(const {
          'versionCode': 4,
          'versionName': '1.0.3',
          'url': 'https://github.com/wadv-code/wplayer/releases/download/v1.0.3/wplayer-1.0.3-arm64-v8a.apk',
        }),
        currentCode: 2003,
      );
      final info = await code4.check();
      expect(info, isNotNull);
      expect(info!.versionCode, 4);
    });

    test('清单格式错误与非 200 响应抛出 UpdateException', () async {
      final invalid = serviceWith(
        (_) async => _json(const {
          'versionCode': 6,
          'versionName': '',
          'url': 'https://github.com/wadv-code/wplayer/releases/download/v1.0.1/wplayer-1.0.1-arm64-v8a.apk',
        }),
      );
      await expectLater(
        invalid.check(),
        throwsA(isA<UpdateException>().having((e) => e.message, 'message', '版本清单格式不正确')),
      );

      final notJson = serviceWith((_) async => _json(const ['not', 'a', 'map']));
      await expectLater(
        notJson.check(),
        throwsA(isA<UpdateException>().having(
          (e) => e.message,
          'message',
          contains('版本清单获取失败'),
        )),
      );

      final notFound = serviceWith((_) async => _json(const {}, status: 404));
      await expectLater(
        notFound.check(),
        throwsA(isA<UpdateException>().having(
          (e) => e.message,
          'message',
          contains('404'),
        )),
      );
    });

    test('清单只有 urls 时仍可检查更新', () async {
      final service = serviceWith(
        (_) async => _json(const {
          'versionCode': 6,
          'versionName': '1.0.1',
          'url': '',
          'urls': {
            'arm64-v8a':
                'https://github.com/wadv-code/wplayer/releases/download/v1.0.1/wplayer-1.0.1-arm64-v8a.apk',
          },
        }),
      );
      final info = await service.check();
      expect(info, isNotNull);
      expect(info!.urlForAbi('arm64-v8a'), contains('arm64-v8a.apk'));
    });

    test('网络连接失败转换为中文提示', () async {
      final service = serviceWith(
        (options) async => throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        ),
      );
      await expectLater(
        service.check(),
        throwsA(isA<UpdateException>().having(
          (e) => e.message,
          'message',
          contains('无法连接更新服务器'),
        )),
      );
    });

    test('currentVersionLabel 优先使用注入的展示文案', () async {
      final service = serviceWith((_) async => _json(const {}));
      expect(await service.currentVersionLabel(), 'v1.0.0 (5)');
      expect(await service.currentVersionCode(), 5);
    });
  });

  group('设置页检查更新', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase(openInMemoryDatabase());
    });

    tearDown(() async {
      await db.close();
    });

    Future<void> pumpSettings(WidgetTester tester, UpdateService service) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            updateServiceProvider.overrideWithValue(service),
          ],
          child: const MaterialApp(home: SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('检查更新'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('已是最新版本时提示，不弹更新弹窗', (tester) async {
      await pumpSettings(tester, _FakeUpdateService());
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      expect(find.text('已是最新版本'), findsOneWidget);
      expect(find.text('发现新版本'), findsNothing);
    });

    testWidgets('有更新时弹出发现新版本弹窗，稍后关闭', (tester) async {
      await pumpSettings(
        tester,
        _FakeUpdateService(
          result: const UpdateInfo(
            versionCode: 6,
            versionName: '1.0.1',
            url: 'https://github.com/wadv-code/wplayer/releases/download/v1.0.1/wplayer-1.0.1.apk',
            notes: '修复若干问题',
            force: true,
          ),
        ),
      );
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      expect(find.text('发现新版本'), findsOneWidget);
      expect(find.text('修复若干问题'), findsOneWidget);
      expect(find.text('此版本为重要更新，建议尽快安装。'), findsOneWidget);
      expect(find.text('立即更新'), findsOneWidget);

      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();
      expect(find.text('发现新版本'), findsNothing);
    });

    testWidgets('检查失败时提示错误信息', (tester) async {
      await pumpSettings(
        tester,
        _FakeUpdateService(error: const UpdateException('无法连接更新服务器')),
      );
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      expect(find.text('无法连接更新服务器'), findsOneWidget);
    });

    testWidgets('代理默认关闭，可开启并修改地址且持久化', (tester) async {
      final store = MemorySettingsStore();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            settingsStoreProvider.overrideWithValue(store),
            updateServiceProvider.overrideWithValue(_FakeUpdateService()),
          ],
          child: const MaterialApp(home: SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('使用代理'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsPage)),
      );
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, kDefaultUpdateProxyUrl);
      expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);

      await tester.enterText(find.byType(TextField), 'https://proxy.example.com/');
      await tester.pump();
      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();

      expect(container.read(updateProxyProvider).enabled, isTrue);
      expect(container.read(updateProxyProvider).url, 'https://proxy.example.com/');
      expect(store.values[kSettingUpdateProxyEnabled], 'true');
      expect(store.values[kSettingUpdateProxyUrl], 'https://proxy.example.com/');
    });

    test('测试环境默认关闭启动自动检查更新', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(autoCheckUpdateProvider), isFalse);
    });
  });
}
