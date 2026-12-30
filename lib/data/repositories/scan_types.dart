import 'package:flutter/services.dart';

/// 自建扫描通道（原生侧见 `MainActivity.kt`）：
///  - `io.github.wadvcode.wplayer/media_store`：运行时权限 + MediaStore.Audio 查询；
///  - `io.github.wadvcode.wplayer/folder`：SAF 目录选择（ACTION_OPEN_DOCUMENT_TREE + persistable 权限）与
///    DocumentsContract/DocumentFile 遍历，规避 Android 13+ 对 `/storage/emulated/0/Android/data`
///    等目录 `listFiles()` 的限制。
const String kMediaStoreChannel = 'io.github.wadvcode.wplayer/media_store';
const String kFolderChannel = 'io.github.wadvcode.wplayer/folder';

/// 读取音频权限的抽象。默认实现走原生 MethodChannel，测试可替换为假实现。
abstract class PermissionGateway {
  /// 是否已获得读取音频的权限；通道不可用时返回 false。
  Future<bool> isGranted();

  /// 请求读取音频权限，返回用户是否授权。
  Future<bool> request();

  /// 是否已被永久拒绝（用户勾选“不再询问”或在设置里关闭）。
  Future<bool> isPermanentlyDenied();

  /// 跳转系统应用详情页（用于引导用户手动授权）。通道不支持时返回 false。
  Future<bool> openAppSettings();
}

/// 原生 `media_store` 通道实现。
class MediaLibrary implements PermissionGateway {
  MediaLibrary({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(kMediaStoreChannel);

  final MethodChannel _channel;

  /// 是否已获得读取音频的权限。通道不可用（无原生端 / 测试环境）时返回 false。
  Future<bool> permissionsStatus() async {
    try {
      return await _channel.invokeMethod<bool>('permissionsStatus') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 请求读取音频权限（READ_MEDIA_AUDIO / READ_EXTERNAL_STORAGE），
  /// 原生端会挂起请求直到用户应答；返回用户是否授权。
  Future<bool> permissionsRequest() async {
    try {
      return await _channel.invokeMethod<bool>('permissionsRequest') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> isGranted() => permissionsStatus();

  @override
  Future<bool> request() => permissionsRequest();

  @override
  Future<bool> isPermanentlyDenied() async {
    try {
      return await _channel.invokeMethod<bool>('permissionsPermanentlyDenied') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openAppSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openAppSettings') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 查询外部存储上的歌曲，原生端按标题升序返回。
  ///
  /// 通道不可用或原生端报错时抛出 [ScanChannelException]，由调用方归类为“通道错误”。
  Future<List<MediaSong>> querySongs() async {
    final List<dynamic>? raw;
    try {
      raw = await _channel.invokeMethod<List<dynamic>>('querySongs');
    } on MissingPluginException catch (e) {
      throw ScanChannelException('$kMediaStoreChannel 未注册', e);
    } on PlatformException catch (e) {
      throw ScanChannelException(
        '${e.code}${e.message == null || e.message!.isEmpty ? '' : '：${e.message}'}',
        e,
      );
    }
    return [
      for (final item in raw ?? const <dynamic>[])
        if (item is Map) MediaSong.fromMap(item.cast<String, dynamic>()),
    ];
  }
}

/// 原生通道不可用或返回错误。
class ScanChannelException implements Exception {
  const ScanChannelException(this.message, [this.cause]);

  final String message;
  final Object? cause;

  @override
  String toString() => 'ScanChannelException: $message';
}

int? _intOf(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

String? _strOf(dynamic v) {
  if (v == null) return null;
  final s = v.toString();
  return s.isEmpty ? null : s;
}

/// 媒体库返回的歌曲原始信息（完整标签字段 + 封面关键字）。
class MediaSong {
  const MediaSong({
    this.id,
    this.title,
    this.artist,
    this.album,
    this.albumId,
    this.duration,
    this.data,
    this.track,
    this.trackTotal,
    this.artworkUri,
    this.albumArtist,
    this.genre,
    this.year,
    this.discNumber,
    this.composer,
    this.bitrate,
    this.sampleRate,
    this.lyrics,
    this.comment,
  });

  factory MediaSong.fromMap(Map<String, dynamic> m) => MediaSong(
        id: _intOf(m['id']),
        title: _strOf(m['title']),
        artist: _strOf(m['artist']),
        album: _strOf(m['album']),
        albumId: _intOf(m['albumId']),
        duration: _intOf(m['duration']),
        data: _strOf(m['data']),
        track: _intOf(m['track']),
        trackTotal: _intOf(m['trackTotal']),
        artworkUri: _strOf(m['artworkUri']),
        albumArtist: _strOf(m['albumArtist']),
        genre: _strOf(m['genre']),
        year: _intOf(m['year']),
        discNumber: _intOf(m['discNumber']),
        composer: _strOf(m['composer']),
        bitrate: _intOf(m['bitrate']),
        sampleRate: _intOf(m['sampleRate']),
        lyrics: _strOf(m['lyrics']),
        comment: _strOf(m['comment']),
      );

  /// 从原生 SAF 目录扫描 / DocumentFile 遍历返回的 Map 构造。
  factory MediaSong.fromScannedEntry(Map<dynamic, dynamic> m) => MediaSong.fromMap(
        m.map((key, value) => MapEntry(key.toString(), value)),
      );

  final int? id;
  final String? title;
  final String? artist;
  final String? album;
  final int? albumId;

  /// 时长（毫秒）。
  final int? duration;

  /// 文件绝对路径；SAF 目录里无法映射为真实路径的文档为 `content://` URI。
  final String? data;
  final int? track;

  /// 专辑总曲目数（`track` 形如 `3/12` 或 MediaStore 的 `track*1000+total` 编码时解析）。
  final int? trackTotal;

  /// 封面关键字：MediaStore 专辑封面 `content://` URI、内嵌封面缓存文件路径，或空。
  final String? artworkUri;

  /// 专辑歌手（ALBUMARTIST / TPE2）。
  final String? albumArtist;

  /// 流派（多个用 ` / ` 分隔）。
  final String? genre;

  /// 发行年份。
  final int? year;

  /// 碟号。
  final int? discNumber;

  /// 作曲 / 词曲作者。
  final String? composer;

  /// 比特率（bps）。
  final int? bitrate;

  /// 采样率（Hz）。
  final int? sampleRate;

  /// 内嵌歌词。
  final String? lyrics;

  /// 备注 / 注释。
  final String? comment;
}
