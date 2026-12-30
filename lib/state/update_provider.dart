import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/services/update_service.dart';
import 'settings_provider.dart';

/// OTA 更新服务（默认直连 GitHub 最新 Release 的 version.json 资产）。
/// 设置页开启代理后，检查更新与下载会动态使用配置的代理地址。
/// 测试可 override 为假实现，避免发起真实网络请求。
final updateServiceProvider = Provider<UpdateService>((ref) {
  final proxy = ref.watch(updateProxyProvider);
  return UpdateService(
    proxyConfigReader: () => UpdateProxyConfig(
      enabled: proxy.enabled,
      url: proxy.url,
    ),
  );
});
