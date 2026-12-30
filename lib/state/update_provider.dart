import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/services/update_service.dart';

/// OTA 更新服务（默认指向 GitHub 最新 Release 的 version.json 资产）。
/// 测试可 override 为假实现，避免发起真实网络请求。
final updateServiceProvider = Provider<UpdateService>((ref) => UpdateService());
