import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/domain/models/track.dart';
import 'artwork_image_provider.dart';
import 'audio_file_scanner.dart';
import 'library_repository.dart';
import 'scan_types.dart';

export 'scan_types.dart';

/// 封面缓存默认目录：应用临时/缓存目录下的 `artwork/`（测试或插件不可用时退回系统临时目录）。
Future<String> defaultArtworkCacheDir() async {
  try {
    final dir = await getTemporaryDirectory();
    return p.join(dir.path, 'artwork');
  } catch (_) {
    return p.join(Directory.systemTemp.path, 'wplayer_artwork');
  }
}

/// 规范化曲目号与总数：
///  - SAF / ID3 场景直接给出 `track` 与 `trackTotal`；
///  - MediaStore 的 `TRACK` 列可能编码为 `trackNumber * 1000 + total`（如 1002 表示 1/2），
///    未显式提供总数且数值 >= 1000 时按该编码拆分。
({int track, int total}) decodeTrackNumbers(int? rawTrack, int? rawTotal) {
  var t = (rawTrack == null || rawTrack < 0) ? 0 : rawTrack;
  var total = (rawTotal == null || rawTotal < 0) ? 0 : rawTotal;
  if (total == 0 && t >= 1000) {
    total = t % 1000;
    t = t ~/ 1000;
  }
  return (track: t, total: total);
}

/// 一次系统媒体库扫描的结果。
enum ScanErrorKind {
  /// 用户拒绝或尚未授予读取音频的权限。
  noPermission,

  /// 权限已被永久拒绝，需要去系统设置里手动开启。
  permissionPermanentlyDenied,

  /// 原生通道不可用或原生端执行出错。
  channelError,
}

sealed class ScanResult {
  const ScanResult();

  /// 扫描是否成功（成功时数量可能为 0）。
  bool get isSuccess => this is ScanSuccess;

  /// 成功入库的曲目数；失败时为 0。
  int get musicCount => switch (this) {
        ScanSuccess(:final count) => count,
        ScanFailure() => 0,
      };
}

/// 扫描成功（[count] 为 0 表示权限与通道正常，但音乐文件为空）。
final class ScanSuccess extends ScanResult {
  const ScanSuccess(this.count);

  final int count;
}

/// 扫描失败，必须向用户说明原因并给出授权引导。
final class ScanFailure extends ScanResult {
  const ScanFailure(this.kind, {this.message});

  final ScanErrorKind kind;

  /// 通道错误时的原始信息（用于提示/排查）。
  final String? message;

  /// 简短原因，用于 SnackBar / 空态提示。
  String get reason => switch (kind) {
        ScanErrorKind.noPermission => '未获得读取音频的权限',
        ScanErrorKind.permissionPermanentlyDenied => '读取音频权限已被永久拒绝，请到系统设置中手动开启',
        ScanErrorKind.channelError =>
          '扫描通道异常${message == null || message!.isEmpty ? '' : '（$message）'}',
      };
}

/// 负责请求权限、扫描系统媒体库 / SAF 目录 / 选中文件，并把结果批量写入本地数据库。
///
/// 行转换、元数据读取、目录遍历等纯数据工作用 [Isolate.run] 抛到后台 isolate，
/// 避免大曲库/大文件扫描阻塞 UI 线程。
class LibraryScanner {
  LibraryScanner(
    this.repo, {
    PermissionGateway? permission,
    MediaLibrary? library,
    MethodChannel? folderChannel,
    this.artworkDir,
  })  : _mediaLibrary = library ??
            (permission is MediaLibrary ? permission : MediaLibrary()),
        _permission = permission ?? library ?? MediaLibrary(),
        _folderChannel = folderChannel ?? const MethodChannel(kFolderChannel);

  final LibraryRepository repo;
  final MediaLibrary _mediaLibrary;
  final PermissionGateway _permission;
  final MethodChannel _folderChannel;

  /// 内嵌封面缓存目录（测试可指定临时目录；null 时使用 [defaultArtworkCacheDir]）。
  final String? artworkDir;

  Future<String> _resolveArtworkDir() async => artworkDir ?? await defaultArtworkCacheDir();

  /// 权限网关：默认走原生 `media_store` 通道。
  PermissionGateway get permission => _permission;

  Future<bool> ensurePermission() async {
    if (await permission.isGranted()) return true;
    return permission.request();
  }

  /// 扫描系统媒体库（带权限检查与结果分类）。
  ///
  /// 不抛异常：无权限 / 权限被永久拒绝 / 通道异常分别返回对应 [ScanFailure]；
  /// 成功返回 [ScanSuccess]（曲目数可能为 0）。
  Future<ScanResult> scanWithResult() async {
    final bool granted;
    try {
      granted = await ensurePermission();
    } catch (e) {
      return ScanFailure(ScanErrorKind.channelError, message: '$e');
    }
    if (!granted) {
      var deniedForever = false;
      try {
        deniedForever = await permission.isPermanentlyDenied();
      } catch (_) {
        deniedForever = false;
      }
      return ScanFailure(
        deniedForever ? ScanErrorKind.permissionPermanentlyDenied : ScanErrorKind.noPermission,
      );
    }
    try {
      final songs = await _mediaLibrary.querySongs();
      return ScanSuccess(await _upsertSongs(songs));
    } on ScanChannelException catch (e) {
      return ScanFailure(ScanErrorKind.channelError, message: e.message);
    } catch (e) {
      return ScanFailure(ScanErrorKind.channelError, message: '$e');
    }
  }

  /// 兼容旧调用：请求权限并扫描，返回入库曲目数（失败时为 0）。
  Future<int> scanWithPermission() async => (await scanWithResult()).musicCount;

  /// 查询媒体库并写库（不请求权限；通道异常返回 0）。
  Future<int> scan() async {
    try {
      return await _upsertSongs(await _mediaLibrary.querySongs());
    } catch (_) {
      return 0;
    }
  }

  Future<int> _upsertSongs(Iterable<MediaSong> songs) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final rows = await _songsToRows(songs.toList(growable: false), now);
    return repo.upsertTracks(rows);
  }

  /// 行构建放到后台 isolate（纯数据转换）；失败时回退当前 isolate 执行。
  static Future<List<TracksCompanion>> _songsToRows(List<MediaSong> songs, int now) async {
    try {
      return await Isolate.run(() => rowsFromSongs(songs, now: now));
    } catch (_) {
      return rowsFromSongs(songs, now: now);
    }
  }

  Future<Map<dynamic, dynamic>> _invokeFolder(String method, [Object? args]) async {
    try {
      final raw = await _folderChannel.invokeMethod<Map<dynamic, dynamic>>(method, args);
      if (raw == null) throw const _UserCanceled();
      return raw;
    } on MissingPluginException catch (e) {
      throw ScanChannelException('$kFolderChannel 未注册', e);
    } on PlatformException catch (e) {
      throw ScanChannelException(
        '${e.code}${e.message == null || e.message!.isEmpty ? '' : '：${e.message}'}',
        e,
      );
    }
  }

  /// 使用原生 SAF 目录选择器（ACTION_OPEN_DOCUMENT_TREE，持久化读权限）选择目录，
  /// 并由原生层用 DocumentsContract/DocumentFile 递归读取音频标签。
  ///
  /// 返回 null 表示用户取消；通道不可用或失败时抛出 [ScanChannelException]。
  Future<MediaFolderPick?> pickFolderWithNative() async {
    try {
      return MediaFolderPick.fromMap(await _invokeFolder('pickAndScanTree'));
    } on _UserCanceled {
      return null;
    }
  }

  /// 直接重新扫描一个已获持久读权限的 SAF tree URI（不弹系统选择器）。
  /// 返回 null 表示该目录不再可读（权限被撤销 / 目录不存在）；失败抛出 [ScanChannelException]。
  Future<MediaFolderPick?> scanSavedFolderWithNative(String treeUri) async {
    try {
      return MediaFolderPick.fromMap(await _invokeFolder('scanTree', {'uri': treeUri}));
    } on _UserCanceled {
      return null;
    }
  }

  /// 使用原生 `ACTION_OPEN_DOCUMENT` 多选文件（audio/*），返回选中文档的元数据。
  ///
  /// 返回 null 表示用户取消；通道不可用或失败时抛出 [ScanChannelException]。
  Future<MediaFolderPick?> pickFilesWithNative() async {
    try {
      return MediaFolderPick.fromMap(await _invokeFolder('pickAudioDocuments'));
    } on _UserCanceled {
      return null;
    }
  }

  /// 把原生返回的 SAF 条目转换成可入库的行（标题空时回退为文件名）。
  static List<TracksCompanion> rowsFromFolderPick(MediaFolderPick pick, {int now = 0}) {
    final entries = [
      for (final e in pick.entries)
        MediaSong(
          title: e.title,
          artist: e.artist,
          album: e.album,
          duration: e.durationMs,
          data: e.path,
          track: e.trackNumber,
          trackTotal: e.trackTotal,
          artworkUri: e.artworkUri,
          albumArtist: e.albumArtist,
          genre: e.genre,
          year: e.year,
          discNumber: e.discNumber,
          composer: e.composer,
          bitrate: e.bitrate,
          sampleRate: e.sampleRate,
          lyrics: e.lyrics,
          comment: e.comment,
        ),
    ];
    return rowsFromSongs(
      entries,
      now: now,
      fallbackTitle: (s) => fileNameWithoutExtension(s.data ?? ''),
    );
  }

  /// 把原生 SAF 选择结果写入数据库，返回入库曲目数。
  ///
  /// 行构建是纯数据转换（毫秒级），直接在调用 isolate 完成；真正的 I/O 密集工作
  /// （本地文件标签读取、目录递归）在 [addLocalFiles] / [addLocalDirectory] 中才走
  /// [Isolate.run]——避免在小批量 SAF 选择时为一个纯 CPU 转换付出跨 isolate 的调度开销。
  Future<int> addFolderPick(MediaFolderPick pick) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final rows = rowsFromFolderPick(pick, now: now);
    return repo.upsertTracks(rows);
  }

  /// 把一组真实路径音频文件读标签并入库（[readAudioFileMetadata]，失败回退文件名）。
  /// 元数据读取在后台 isolate 执行。返回入库曲目数。
  Future<int> addLocalFiles(Iterable<String> paths) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final list = [for (final path in paths) if (isSupportedAudioFile(path)) path];
    if (list.isEmpty) return 0;
    final artDir = await _resolveArtworkDir();
    List<TracksCompanion> rows;
    try {
      rows = await Isolate.run(() => rowsFromLocalPaths(list, now, artworkDir: artDir));
    } catch (_) {
      rows = rowsFromLocalPaths(list, now, artworkDir: artDir);
    }
    return repo.upsertTracks(rows);
  }

  /// 递归扫描一个真实目录（桌面端或原生返回真实路径时），返回入库曲目数。
  /// 遍历与标签读取都在后台 isolate 执行。
  Future<int> addLocalDirectory(String directoryPath) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final artDir = await _resolveArtworkDir();
    List<TracksCompanion> rows;
    try {
      rows = await Isolate.run(() {
        final files = listAudioFilesRecursive(Directory(directoryPath));
        return rowsFromLocalPaths([for (final f in files) f.path], now, artworkDir: artDir);
      });
    } catch (_) {
      final files = listAudioFilesRecursive(Directory(directoryPath));
      rows = rowsFromLocalPaths([for (final f in files) f.path], now, artworkDir: artDir);
    }
    return repo.upsertTracks(rows);
  }

  /// 把一次媒体库 / SAF 查询结果转换为待入库的行（纯函数，便于单元测试）。
  ///
  /// [fallbackTitle] 在标题为空时调用；默认返回“未知曲目”。SAF 场景传入“去扩展名的文件名”。
  static List<TracksCompanion> rowsFromSongs(
    Iterable<MediaSong> songs, {
    int now = 0,
    String Function(MediaSong song)? fallbackTitle,
  }) {
    final byPath = <String, TracksCompanion>{};
    for (final s in songs) {
      final path = s.data?.trim() ?? '';
      if (path.isEmpty) continue;
      final tn = decodeTrackNumbers(s.track, s.trackTotal);
      if (isLikelyRecordingOrVoice(
        path: path,
        title: s.title,
        artist: s.artist,
        album: s.album,
        hasArtwork: (s.artworkUri?.trim().isNotEmpty ?? false),
        durationMs: s.duration,
        trackNumber: tn.track,
      )) {
        continue;
      }
      final fallback = (fallbackTitle?.call(s) ?? '').trim();
      final album = _clean(s.album, '未知专辑');
      final albumArtist = s.albumArtist?.trim() ?? '';
      final rawAlbumId = s.albumId ?? 0;
      // SAF / 不含 MediaStore albumId 的来源：由专辑名 + 专辑歌手派生稳定 ID，
      // 避免不同专辑全部落到 albumId=0 被合并成一张专辑。
      final albumId = rawAlbumId > 0
          ? rawAlbumId
          : (album == '未知专辑' ? 0 : stableAlbumId(album, albumArtist: albumArtist));
      byPath[path] = TracksCompanion.insert(
        title: Value(_clean(s.title, fallback.isEmpty ? '未知曲目' : fallback)),
        artist: Value(_clean(s.artist, '未知艺术家')),
        album: Value(album),
        albumId: Value(albumId),
        durationMs: Value(_nonNegative(s.duration)),
        path: path,
        trackNumber: Value(tn.track),
        trackTotal: Value(tn.total),
        artworkKey: Value(s.artworkUri?.trim() ?? ''),
        lastScannedAt: Value(now),
        albumArtist: Value(albumArtist),
        genre: Value(s.genre?.trim() ?? ''),
        year: Value(_nonNegative(s.year)),
        discNumber: Value(_nonNegative(s.discNumber)),
        composer: Value(s.composer?.trim() ?? ''),
        bitrate: Value(_nonNegative(s.bitrate)),
        sampleRate: Value(_nonNegative(s.sampleRate)),
        lyrics: Value(s.lyrics?.trim() ?? ''),
        comment: Value(s.comment?.trim() ?? ''),
      );
    }
    return byPath.values.toList(growable: false);
  }

  /// 直接合并领域模型（测试用，不依赖插件）。
  Future<int> mergeTracks(List<Track> tracks) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    return repo.upsertTracks([
      for (final t in tracks)
        TracksCompanion.insert(
          title: Value(t.title),
          artist: Value(t.artist),
          album: Value(t.album),
          albumId: Value(t.albumId),
          durationMs: Value(t.durationMs),
          path: t.path,
          trackNumber: Value(t.trackNumber),
          trackTotal: Value(t.trackTotal),
          artworkKey: Value(t.artworkKey),
          lastScannedAt: Value(now),
          albumArtist: Value(t.albumArtist),
          genre: Value(t.genre),
          year: Value(t.year),
          discNumber: Value(t.discNumber),
          composer: Value(t.composer),
          bitrate: Value(t.bitrate),
          sampleRate: Value(t.sampleRate),
          lyrics: Value(t.lyrics),
          comment: Value(t.comment),
        ),
    ]);
  }

  static int _nonNegative(int? v) => (v == null || v < 0) ? 0 : v;

  static String _clean(String? v, String fallback) {
    final t = v?.trim() ?? '';
    return t.isEmpty ? fallback : t;
  }
}

/// 顶层纯函数：在后台 isolate 中读取一组本地文件的标签并生成入库行。
///
/// 若提供 [artworkDir] 且文件带内嵌封面，封面字节写入该目录并把路径作为 `artworkKey`。
List<TracksCompanion> rowsFromLocalPaths(
  List<String> paths,
  int now, {
  String? artworkDir,
}) {
  final rows = <TracksCompanion>[];
  for (final path in paths) {
    final meta = readAudioFileMetadata(File(path));
    if (isLikelyRecordingOrVoice(
      path: path,
      title: meta.title,
      artist: meta.artist,
      album: meta.album,
      hasArtwork: meta.hasArtwork,
      durationMs: meta.durationMs,
      trackNumber: meta.trackNumber,
    )) {
      continue;
    }
    final title = (meta.title ?? '').trim();
    final artist = (meta.artist ?? '').trim();
    final album = (meta.album ?? '').trim();
    final albumArtist = (meta.albumArtist ?? '').trim();
    final duration = meta.durationMs ?? 0;
    final track = meta.trackNumber ?? 0;
    var artworkKey = '';
    final bytes = meta.artworkBytes;
    if (artworkDir != null && bytes != null && bytes.isNotEmpty) {
      artworkKey = saveArtworkFile(
        directory: artworkDir,
        sourceKey: path,
        bytes: bytes,
        mimeType: meta.artworkMimeType,
      );
    }
    rows.add(TracksCompanion.insert(
      title: Value(title.isEmpty ? fileNameWithoutExtension(path) : title),
      artist: Value(artist.isEmpty ? '未知艺术家' : artist),
      album: Value(album.isEmpty ? '未知专辑' : album),
      albumId: Value(album.isEmpty ? 0 : stableAlbumId(album, albumArtist: albumArtist)),
      durationMs: Value(duration < 0 ? 0 : duration),
      path: path,
      trackNumber: Value(track < 0 ? 0 : track),
      trackTotal: Value((meta.trackTotal ?? 0) < 0 ? 0 : (meta.trackTotal ?? 0)),
      artworkKey: Value(artworkKey),
      lastScannedAt: Value(now),
      albumArtist: Value(albumArtist),
      genre: Value(meta.genre ?? ''),
      year: Value(meta.year ?? 0),
      discNumber: Value((meta.discNumber ?? 0) < 0 ? 0 : (meta.discNumber ?? 0)),
      composer: Value(meta.composer ?? ''),
      bitrate: Value((meta.bitrate ?? 0) < 0 ? 0 : (meta.bitrate ?? 0)),
      sampleRate: Value((meta.sampleRate ?? 0) < 0 ? 0 : (meta.sampleRate ?? 0)),
      lyrics: Value(meta.lyrics ?? ''),
      comment: Value(meta.comment ?? ''),
    ));
  }
  return rows;
}

class _UserCanceled implements Exception {
  const _UserCanceled();
}

/// 原生 SAF 目录 / 文档选择的结果：一组已读取元数据的条目。
class MediaFolderPick {
  const MediaFolderPick({this.uri, required this.entries});

  factory MediaFolderPick.fromMap(Map<dynamic, dynamic> m) => MediaFolderPick(
        uri: m['uri'] as String?,
        entries: [
          for (final e in (m['entries'] as List<dynamic>? ?? const <dynamic>[]))
            if (e is Map) ScannedAudioEntry.fromMap(e),
        ],
      );

  /// 选中的目录 tree URI（仅目录选择时有）。
  final String? uri;
  final List<ScannedAudioEntry> entries;
}

/// 原生层（DocumentsContract + MediaMetadataRetriever）读出的单个音频条目。
class ScannedAudioEntry {
  const ScannedAudioEntry({
    required this.path,
    this.title,
    this.artist,
    this.album,
    this.durationMs,
    this.trackNumber,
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

  factory ScannedAudioEntry.fromMap(Map<dynamic, dynamic> m) {
    int? toInt(dynamic v) => v is num ? v.toInt() : (v is String ? int.tryParse(v.trim()) : null);
    return ScannedAudioEntry(
      path: (m['path'] as String?) ?? '',
      title: m['title'] as String?,
      artist: m['artist'] as String?,
      album: m['album'] as String?,
      durationMs: toInt(m['duration'] ?? m['durationMs']),
      trackNumber: toInt(m['track'] ?? m['trackNumber']),
      trackTotal: toInt(m['trackTotal']),
      artworkUri: m['artworkUri'] as String?,
      albumArtist: m['albumArtist'] as String?,
      genre: m['genre'] as String?,
      year: toInt(m['year']),
      discNumber: toInt(m['discNumber']),
      composer: m['composer'] as String?,
      bitrate: toInt(m['bitrate']),
      sampleRate: toInt(m['sampleRate']),
      lyrics: m['lyrics'] as String?,
      comment: m['comment'] as String?,
    );
  }

  /// 绝对路径；无法映射为真实路径的 SAF 文档为 `content://` URI。
  final String path;
  final String? title;
  final String? artist;
  final String? album;
  final int? durationMs;
  final int? trackNumber;
  final int? trackTotal;

  /// 封面关键字：内嵌封面缓存文件路径，或 null。
  final String? artworkUri;
  final String? albumArtist;
  final String? genre;
  final int? year;
  final int? discNumber;
  final String? composer;
  final int? bitrate;
  final int? sampleRate;
  final String? lyrics;
  final String? comment;
}

/// 把曲目封面关键字解析成可展示的 ImageProvider。
///
///  - `content://`：MediaStore 专辑封面 URI，Android 上由 [ArtworkImageProvider]
///    通过原生通道读取字节（测试环境返回 null，避免依赖平台通道）；
///  - `file://` 与本地绝对路径（内嵌封面缓存文件）：[FileImage]；
///  - 其余（空串 / 未知）：null，由 UI 显示占位图。
ImageProvider? resolveTrackArtwork(String artworkKey) {
  final key = artworkKey.trim();
  if (key.isEmpty) return null;
  if (key.startsWith('content://')) {
    // 测试环境下没有平台绑定，content:// 无法解码。
    if (Platform.environment.containsKey('FLUTTER_TEST')) return null;
    return ArtworkImageProvider(key);
  }
  if (key.startsWith('file://')) {
    return FileImage(File(Uri.parse(key).toFilePath()));
  }
  if (key.startsWith('/')) return FileImage(File(key));
  // Windows 桌面路径（C:\...）。
  if (key.length > 2 && key[1] == ':' && (key[2] == '\\' || key[2] == '/')) {
    return FileImage(File(key));
  }
  return null;
}
