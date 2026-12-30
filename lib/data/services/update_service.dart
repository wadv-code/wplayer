import 'dart:ffi';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

/// 默认的 GitHub 直链代理地址（可在设置页修改并开启）。
const String kDefaultUpdateProxyUrl = 'https://edgeone.gh-proxy.org/';

/// 更新代理配置：关闭时直连 GitHub，开启后 GitHub 地址经代理访问并支持直连回退。
class UpdateProxyConfig {
  const UpdateProxyConfig({
    this.enabled = false,
    this.url = kDefaultUpdateProxyUrl,
  });

  final bool enabled;
  final String url;
}

/// 更新流程内部异常，message 可直接展示给用户
class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 服务器 version.json 描述的版本信息
class UpdateInfo {
  const UpdateInfo({
    required this.versionCode,
    required this.versionName,
    required this.url,
    this.urls = const {},
    this.notes = '',
    this.force = false,
  });

  factory UpdateInfo.fromJson(Map<String, dynamic> json) {
    final urls = <String, String>{};
    final rawUrls = json['urls'];
    if (rawUrls is Map) {
      for (final entry in rawUrls.entries) {
        final key = entry.key?.toString().trim() ?? '';
        final value = entry.value?.toString().trim() ?? '';
        if (key.isNotEmpty && value.isNotEmpty) urls[key] = value;
      }
    }
    return UpdateInfo(
      versionCode: (json['versionCode'] as num?)?.toInt() ?? 0,
      versionName: (json['versionName'] as String?)?.trim() ?? '',
      url: (json['url'] as String?)?.trim() ?? '',
      urls: Map.unmodifiable(urls),
      notes: (json['notes'] as String?)?.trim() ?? '',
      force: json['force'] == true,
    );
  }

  /// 递增的构建号，和 APK 的 versionCode 对应，比较它决定是否有更新
  final int versionCode;

  /// 展示用版本名，如 `1.0.1`
  final String versionName;

  /// 默认/兜底的新 APK 下载地址（通常为 arm64-v8a 包）
  final String url;

  /// 按设备 ABI 区分的下载地址，如 `arm64-v8a` / `armeabi-v7a` / `x86_64`
  final Map<String, String> urls;

  /// 更新说明，换行分隔
  final String notes;

  /// 是否强制更新（当前仅用于弹窗文案提示）
  final bool force;

  bool get hasDownloadUrl => url.isNotEmpty || urls.isNotEmpty;

  /// 按设备 ABI 选择下载地址；清单未提供对应 ABI 时回退 [url]。
  String urlForAbi(String? abi) {
    if (abi != null && abi.isNotEmpty) {
      final specific = urls[abi];
      if (specific != null && specific.isNotEmpty) return specific;
    }
    if (url.isNotEmpty) return url;
    return urls['arm64-v8a'] ?? '';
  }
}

/// 下载进度快照，界面按它渲染大小、速率与剩余时间
class DownloadProgress {
  const DownloadProgress({
    required this.received,
    required this.total,
    required this.speed,
  });

  /// 已写入字节数
  final int received;

  /// 总字节数，服务器未回 Content-Length 时为 0
  final int total;

  /// 近期平均速率（字节/秒）
  final double speed;

  /// 0.0 ~ 1.0；总大小未知时为 null，界面改用不定进度条
  double? get fraction => total > 0 ? (received / total).clamp(0.0, 1.0) : null;

  /// 预计还需多久，算不出时为 null
  Duration? get remaining {
    if (total <= 0 || speed <= 0) return null;
    final left = total - received;
    if (left <= 0) return Duration.zero;
    return Duration(seconds: (left / speed).round());
  }
}

/// OTA 整包更新：检查版本清单 → 下载 APK → 拉起系统安装器
///
/// 版本清单托管在 GitHub Releases：默认读取仓库最新 Release 的 `version.json` 资产，
/// APK 与 `version.json` 作为同一 Release 的资产一起上传，无需自建服务器。
/// 发版时把 pubspec 的 version 加一（如 `1.0.0+1` → `1.0.1+2`），
/// version.json 的 versionCode 与 `+2` 保持一致。
class UpdateService {
  UpdateService({
    this.manifestUrl = defaultManifestUrl,
    Dio? dio,
    this.versionCodeReader,
    this.versionLabelReader,
    this.abiReader,
    this.proxyConfigReader,
  }) : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 10),
                sendTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 20),
                validateStatus: (_) => true,
              ),
            );

  /// 默认 GitHub 直链代理地址（设置页可修改，默认不开启）。
  static const String defaultProxyUrl = kDefaultUpdateProxyUrl;

  /// 兼容旧调用：默认代理地址的别名。
  static const String githubProxy = kDefaultUpdateProxyUrl;

  /// GitHub 直连的最新版本清单地址。
  static const String directManifestUrl =
      'https://github.com/wadv-code/wplayer/releases/latest/download/version.json';

  /// 版本清单地址：默认直连 GitHub 最新 Release 的 version.json；
  /// 客户端请求时内部自动改写为 gh-proxy 代理，失败再回退直连。
  /// 也可通过 `--dart-define=UPDATE_MANIFEST_URL=...` 覆盖。
  static const String defaultManifestUrl = String.fromEnvironment(
    'UPDATE_MANIFEST_URL',
    defaultValue: directManifestUrl,
  );

  /// 规范化代理地址：补全 https:// 并确保以 `/` 结尾。
  static String normalizeProxyBase(String raw) {
    var base = raw.trim();
    if (base.isEmpty) base = kDefaultUpdateProxyUrl;
    if (!base.contains('://')) base = 'https://$base';
    if (!base.endsWith('/')) base = '$base/';
    return base;
  }

  /// 将 GitHub 直链改写为指定代理地址；已是该代理地址或非 GitHub 地址则保持不变。
  static String proxifyUrl(
    String url, {
    String proxyBase = kDefaultUpdateProxyUrl,
  }) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return trimmed;
    final base = normalizeProxyBase(proxyBase);
    if (trimmed.startsWith(base)) return trimmed;
    final uri = Uri.tryParse(trimmed);
    if (uri != null && (uri.host == 'github.com' || uri.host == 'www.github.com')) {
      return '$base$trimmed';
    }
    return trimmed;
  }

  /// 从代理地址还原 GitHub 直链，供代理失败时回退直连。
  static String? _directGithubUrl(String url, String proxyBase) {
    final trimmed = url.trim();
    final base = normalizeProxyBase(proxyBase);
    if (!trimmed.startsWith(base)) return null;
    final rest = trimmed.substring(base.length);
    final uri = Uri.tryParse(rest);
    if (uri != null && (uri.host == 'github.com' || uri.host == 'www.github.com')) {
      return rest;
    }
    return null;
  }

  UpdateProxyConfig get _proxyConfig =>
      proxyConfigReader?.call() ?? const UpdateProxyConfig();

  /// 开启代理时优先代理地址，并对 GitHub 链接附带直连兜底；关闭时只直连。
  List<String> _candidateUrls(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    final config = _proxyConfig;
    if (!config.enabled) return [trimmed];
    final proxied = proxifyUrl(trimmed, proxyBase: config.url);
    final direct = _directGithubUrl(proxied, config.url);
    return [proxied, if (direct != null && direct != proxied) direct];
  }

  static Uri _withCacheBuster(String url) {
    final uri = Uri.parse(url);
    return uri.replace(
      queryParameters: {
        ...uri.queryParameters,
        't': DateTime.now().millisecondsSinceEpoch.toString(),
      },
    );
  }

  final String manifestUrl;
  final Dio _dio;
  final Future<int> Function()? versionCodeReader;
  final Future<String> Function()? versionLabelReader;

  /// 动态读取设置页的代理开关与地址；关闭时直连 GitHub。
  final UpdateProxyConfig Function()? proxyConfigReader;

  /// 当前设备 ABI（如 `arm64-v8a`）；测试可注入，返回 null 时回退清单 `url`。
  final String? Function()? abiReader;

  String? _currentAbi() {
    if (abiReader != null) return abiReader!();
    final abi = Abi.current().toString();
    switch (abi) {
      case 'android_arm64':
        return 'arm64-v8a';
      case 'android_arm':
        return 'armeabi-v7a';
      case 'android_x64':
        return 'x86_64';
      default:
        return null;
    }
  }

  /// 按当前设备 ABI 解析实际下载地址（开启代理时 GitHub 链接自动改写）；
  /// 无法解析时返回 null。
  String? resolveDownloadUrl(UpdateInfo info) {
    final resolved = info.urlForAbi(_currentAbi());
    if (resolved.isEmpty) return null;
    final config = _proxyConfig;
    if (!config.enabled) return resolved.trim();
    return proxifyUrl(resolved, proxyBase: config.url);
  }

  /// 已下载 APK 的缓存文件名：同时包含 versionName 与 versionCode，
  /// 避免同名版本重新发包（build number 递增）时误复用旧安装包。
  String cacheFileName(UpdateInfo info, String? abi) {
    final safeName = info.versionName.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
    final suffix = abi == null ? '' : '-$abi';
    return 'wplayer-$safeName-${info.versionCode}$suffix.apk';
  }

  /// 当前安装包的构建号（Android 的 versionCode 即 buildNumber）
  Future<int> currentVersionCode() async {
    if (versionCodeReader != null) return versionCodeReader!();
    final package = await PackageInfo.fromPlatform();
    return int.tryParse(package.buildNumber) ?? 0;
  }

  /// 分 ABI 打包时 Flutter 会自动给 APK 的 versionCode 加上 1000 × ABI 序号
  /// （如 arm64-v8a 为 +2000），而版本清单记录的是 pubspec 里的基础构建号。
  /// 比较更新时还原基础构建号，避免安装包 versionCode 永大于清单导致漏更新。
  static int baseVersionCode(int versionCode) =>
      versionCode >= 1000 ? versionCode % 1000 : versionCode;

  /// 当前版本展示文案，如 `v1.0.0 (1)`
  Future<String> currentVersionLabel() async {
    if (versionLabelReader != null) return versionLabelReader!();
    final package = await PackageInfo.fromPlatform();
    return 'v${package.version} (${package.buildNumber})';
  }

  /// 检查更新；已是最新（清单版本不高于当前）时返回 null。
  /// 设置开启代理时优先走代理，失败自动回退 GitHub 直连。 
  Future<UpdateInfo?> check() async {
    final candidates = _candidateUrls(manifestUrl);
    UpdateException? lastError;
    for (var i = 0; i < candidates.length; i++) {
      final candidate = candidates[i];
      try {
        Response<dynamic> response;
        try {
          // 带时间戳绕过 CDN / 静态服务器对 version.json 的缓存
          response = await _dio.getUri<dynamic>(_withCacheBuster(candidate));
        } on DioException catch (error) {
          throw UpdateException(_describe(error, '检查更新失败'));
        }

        final data = response.data;
        if (response.statusCode != 200 || data is! Map) {
          throw UpdateException('版本清单获取失败（${response.statusCode ?? '无响应'}）');
        }

        final info = UpdateInfo.fromJson(Map<String, dynamic>.from(data));
        if (info.versionCode <= 0 || info.versionName.isEmpty || !info.hasDownloadUrl) {
          throw const UpdateException('版本清单格式不正确');
        }
        if (info.versionCode <= baseVersionCode(await currentVersionCode())) {
          return null;
        }
        return info;
      } on UpdateException catch (error) {
        lastError = error;
        if (i == candidates.length - 1) rethrow;
      }
    }
    throw lastError ?? const UpdateException('检查更新失败');
  }

  /// 下载新 APK，返回本地路径；[onProgress] 收下载字节、总大小与速率
  ///
  /// 同一个版本已经完整下载过时直接复用本地文件，不再重复下载。
  Future<String> download(
    UpdateInfo info, {
    required void Function(DownloadProgress progress) onProgress,
    CancelToken? cancelToken,
  }) async {
    final url = resolveDownloadUrl(info);
    if (url == null) {
      throw const UpdateException('版本清单缺少当前设备可用的安装包地址');
    }
    final candidates = _candidateUrls(url);
    final abi = _currentAbi();
    final base =
        await getExternalStorageDirectory() ?? await getTemporaryDirectory();
    final dir = Directory('${base.path}/update');
    if (!await dir.exists()) await dir.create(recursive: true);
    final path = '${dir.path}/${cacheFileName(info, abi)}';
    final file = File(path);

    // 之前已下好同一个包：直接复用，重进 App 不用再等一次下载
    if (await _isCompleteApk(file)) return path;

    // 先写 .part 临时文件，校验通过后再转正，避免半截文件被下次当成完整包
    final partial = File('$path.part');

    DioException? lastDioError;
    String? lastProblem;
    for (final candidate in candidates) {
      if (await partial.exists()) await partial.delete();
      final clock = Stopwatch()..start();
      var markAt = Duration.zero;
      var markReceived = 0;
      var speed = 0.0;

      try {
        await _dio.download(
          candidate,
          partial.path,
          cancelToken: cancelToken,
          onReceiveProgress: (received, total) {
            // 速率取近半秒的均值：用整体均值会把开头握手慢算成一直很慢，
            // 用瞬时值剩余时间又会每帧乱跳
            final elapsed = clock.elapsed;
            final span = elapsed - markAt;
            if (span >= const Duration(milliseconds: 500)) {
              speed = (received - markReceived) / (span.inMicroseconds / 1e6);
              markAt = elapsed;
              markReceived = received;
            }
            onProgress(
              DownloadProgress(received: received, total: total, speed: speed),
            );
          },
        );
      } on DioException catch (error) {
        if (CancelToken.isCancel(error)) {
          throw const UpdateException('已取消下载');
        }
        lastDioError = error;
        lastProblem = _describe(error, '下载失败');
        continue;
      }

      lastDioError = null;
      if (await _isCompleteApk(partial)) {
        await partial.rename(path);
        return path;
      }
      lastProblem = '安装包下载不完整，请重试';
    }

    if (lastDioError != null) {
      throw UpdateException(_describe(lastDioError, '下载失败'));
    }
    throw UpdateException(lastProblem ?? '安装包下载不完整，请重试');
  }

  /// 文件存在且看起来是完整 APK（至少 1MB 且以 ZIP 头 PK 开头）
  Future<bool> _isCompleteApk(File file) async {
    if (!await file.exists()) return false;
    if (await file.length() < 1024 * 1024) return false;
    final raf = await file.open();
    try {
      final header = await raf.read(2);
      return header.length == 2 && header[0] == 0x50 && header[1] == 0x4B;
    } finally {
      await raf.close();
    }
  }

  /// 拉起系统安装器；用户需在系统弹层确认覆盖安装
  Future<void> install(String apkPath) async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      // Android 8+ 必须先获得「安装未知应用」授权，
      // 否则系统会静默拦截安装器（表现为下载完成后什么都没发生）
      var status = await Permission.requestInstallPackages.status;
      if (!status.isGranted) {
        status = await Permission.requestInstallPackages.request();
        if (!status.isGranted) {
          throw const UpdateException(
            '未获得「安装未知应用」权限。\n请在系统设置中允许「知音阁」安装应用后重试，安装包已下载完成，无需重新下载。',
          );
        }
      }
    }

    final result = await OpenFilex.open(
      apkPath,
      type: 'application/vnd.android.package-archive',
    );
    if (result.type != ResultType.done) {
      throw UpdateException('无法启动安装器：${result.message}');
    }
  }

  String _describe(DioException error, String prefix) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return '$prefix：连接超时，请检查网络';
      case DioExceptionType.connectionError:
        return '$prefix：无法连接更新服务器';
      case DioExceptionType.badResponse:
        return '$prefix：服务器响应异常（${error.response?.statusCode}）';
      default:
        return '$prefix：${error.message ?? '网络错误'}';
    }
  }
}
