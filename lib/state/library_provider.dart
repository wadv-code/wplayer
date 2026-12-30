import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/database.dart';
import '../../data/repositories/library_repository.dart';
import '../../data/repositories/library_scanner.dart';
import '../../domain/models/track.dart';
import 'file_actions_provider.dart';

/// 数据库单例。测试里用 `overrideWithValue` 换成内存数据库。
final databaseProvider = Provider<AppDatabase>((ref) {
  throw UnimplementedError('databaseProvider must be overridden at bootstrap');
});

final libraryRepositoryProvider = Provider<LibraryRepository>(
  (ref) => LibraryRepository(ref.watch(databaseProvider)),
);

final libraryScannerProvider = Provider<LibraryScanner>(
  (ref) => LibraryScanner(ref.watch(libraryRepositoryProvider)),
);

/// 原生 SAF 目录 / 文档选择器。测试里可 override 为假实现。
abstract class FolderPicker {
  /// 选择目录（ACTION_OPEN_DOCUMENT_TREE，持久化读权限）并递归扫描其中的音频。
  /// 返回 null 表示用户取消；失败抛出 [ScanChannelException]。
  Future<MediaFolderPick?> pickAndScanFolder();

  /// 多选音频文件（ACTION_OPEN_DOCUMENT，audio/*）并读取元数据。
  /// 返回 null 表示用户取消；失败抛出 [ScanChannelException]。
  Future<MediaFolderPick?> pickAudioFiles();

  /// 重新扫描一个已获持久读权限的 SAF tree URI（不弹系统选择器）。
  /// 返回 null 表示该目录不再可读（权限被撤销等）；失败抛出 [ScanChannelException]。
  Future<MediaFolderPick?> scanPersistedFolder(String treeUri);
}

class NativeFolderPicker implements FolderPicker {
  NativeFolderPicker(this._scanner);

  final LibraryScanner _scanner;

  @override
  Future<MediaFolderPick?> pickAndScanFolder() => _scanner.pickFolderWithNative();

  @override
  Future<MediaFolderPick?> pickAudioFiles() => _scanner.pickFilesWithNative();

  @override
  Future<MediaFolderPick?> scanPersistedFolder(String treeUri) =>
      _scanner.scanSavedFolderWithNative(treeUri);
}

final folderPickerProvider = Provider<FolderPicker>(
  (ref) => NativeFolderPicker(ref.watch(libraryScannerProvider)),
);

/// 一次“添加歌曲”操作的结果，供 UI 提示。
sealed class AddSongsResult {
  const AddSongsResult();
}

/// 用户主动取消了系统选择器（不是错误，不需要提示）。
final class AddSongsCanceled extends AddSongsResult {
  const AddSongsCanceled();
}

/// 选择/扫描成功并写入曲库（[count] 为 0 表示所选范围内没有音频文件）。
final class AddSongsSuccess extends AddSongsResult {
  const AddSongsSuccess(this.count);

  final int count;
}

/// 选择器或原生扫描失败。
final class AddSongsFailure extends AddSongsResult {
  const AddSongsFailure(this.message);

  final String message;
}

/// 曲库状态：全部曲目。只读快照，写库后调用 refresh。
class LibraryNotifier extends AsyncNotifier<List<Track>> {
  @override
  Future<List<Track>> build() =>
      ref.watch(libraryRepositoryProvider).allTracks();

  Future<void> refresh() async {
    state = await AsyncValue.guard(
      () => ref.read(libraryRepositoryProvider).allTracks(),
    );
  }

  /// 启动时检查曲库中每个文件是否仍存在，删除已不存在的曲目并同步刷新。
  ///
  /// 返回移除数量；检查异常时保守返回 0。数据库删除会级联清理我的歌单、
  /// 最近播放与播放状态快照。
  Future<int> pruneMissingFiles() async {
    try {
      final repo = ref.read(libraryRepositoryProvider);
      final tracks = await repo.allTracks();
      if (tracks.isEmpty) return 0;
      final missing = await ref
          .read(trackFileCheckerProvider)
          .missingPaths([for (final t in tracks) t.path]);
      if (missing.isEmpty) return 0;
      final ids = <int>[
        for (final t in tracks)
          if (missing.contains(t.path)) t.id,
      ];
      if (ids.isEmpty) return 0;
      await repo.deleteTracks(ids);
      await refresh();
      return ids.length;
    } catch (_) {
      return 0;
    }
  }

  /// 扫描系统媒体库并刷新列表。返回结果分类（成功数量 / 无权限 / 通道错误）。
  Future<ScanResult> scan() async {
    final scanner = ref.read(libraryScannerProvider);
    final result = await scanner.scanWithResult();
    if (result is ScanSuccess) {
      await refresh();
    }
    return result;
  }

  /// 刷新：重新扫描系统媒体库 **以及** 所有已授权并持久保存的 SAF 目录。
  ///
  /// 返回合并后的扫描结果：MediaStore 扫描成功时把 SAF 目录重新入库的数量加到
  /// [ScanSuccess.count] 上；MediaStore 失败（如无权限）时仍尝试重扫已保存的 SAF
  /// 目录，只有 SAF 也没有扫到任何东西才返回失败结果。
  Future<ScanResult> scanAll() async {
    final scanner = ref.read(libraryScannerProvider);
    ScanResult media;
    try {
      media = await scanner.scanWithResult();
    } catch (e) {
      media = ScanFailure(ScanErrorKind.channelError, message: '$e');
    }
    final saved = await rescanSavedFolders();
    await refresh();
    if (media is ScanSuccess) {
      return ScanSuccess(media.count + saved);
    }
    if (saved > 0) return ScanSuccess(saved);
    return media;
  }

  /// 引导用户去系统设置开启读取音频权限。
  Future<bool> openAppSettings() =>
      ref.read(libraryScannerProvider).permission.openAppSettings();

  /// 通过 SAF 系统目录选择器添加文件夹：递归扫描其中的音频并入库。
  /// 同时把已授权的 tree URI 持久保存到设置（saf_folders），之后刷新扫描会重新遍历该目录。
  Future<AddSongsResult> pickFolder() async {
    final picker = ref.read(folderPickerProvider);
    final scanner = ref.read(libraryScannerProvider);
    try {
      final pick = await picker.pickAndScanFolder();
      if (pick == null) return const AddSongsCanceled();
      final n = await scanner.addFolderPick(pick);
      final uri = pick.uri;
      if (uri != null && uri.isNotEmpty) {
        try {
          await ref.read(libraryRepositoryProvider).addSafFolder(uri, displayName: _folderDisplayName(uri));
          ref.read(safFoldersRevisionProvider.notifier).bump();
        } catch (_) {
          // 持久保存失败不影响本次入库。
        }
      }
      await refresh();
      return AddSongsSuccess(n);
    } on ScanChannelException catch (e) {
      return AddSongsFailure(
        '无法读取所选文件夹：${e.message}。可改用“添加文件”，或把歌曲复制到 Music 目录后点刷新扫描。',
      );
    } catch (e) {
      return AddSongsFailure('扫描所选文件夹失败：$e');
    }
  }

  /// 重新扫描所有已持久保存的 SAF 目录（刷新时与 MediaStore 扫描同时进行）。
  /// 不再弹系统选择器；已撤销权限的目录会从保存列表中移除。返回重新入库的曲目数。
  Future<int> rescanSavedFolders() async {
    final repo = ref.read(libraryRepositoryProvider);
    final picker = ref.read(folderPickerProvider);
    final scanner = ref.read(libraryScannerProvider);
    var total = 0;
    final List<SafFolder> saved;
    try {
      saved = await repo.safFolders();
    } catch (_) {
      return 0;
    }
    for (final f in saved) {
      try {
        final pick = await picker.scanPersistedFolder(f.uri);
        if (pick == null) {
          await repo.removeSafFolder(f.uri);
          continue;
        }
        total += await scanner.addFolderPick(pick);
      } catch (_) {
        // 单个目录失败（权限被撤销 / 提供方异常）不影响其它目录与 MediaStore 扫描。
      }
    }
    ref.read(safFoldersRevisionProvider.notifier).bump();
    return total;
  }

  /// 从保存列表移除一个 SAF 目录（不删除曲库中已入库的曲目，只停止刷新时重扫）。
  Future<void> forgetSavedFolder(String uri) async {
    await ref.read(libraryRepositoryProvider).removeSafFolder(uri);
    ref.read(safFoldersRevisionProvider.notifier).bump();
  }

  static String _folderDisplayName(String treeUri) {
    try {
      final decoded = Uri.decodeComponent(treeUri);
      final idx = decoded.lastIndexOf(':');
      final tail = idx >= 0 ? decoded.substring(idx + 1) : decoded;
      return tail.isEmpty ? treeUri : tail;
    } catch (_) {
      return treeUri;
    }
  }

  /// 通过系统文件选择器多选音频文件并入库。
  Future<AddSongsResult> pickFiles() async {
    final picker = ref.read(folderPickerProvider);
    final scanner = ref.read(libraryScannerProvider);
    try {
      final pick = await picker.pickAudioFiles();
      if (pick == null) return const AddSongsCanceled();
      final n = await scanner.addFolderPick(pick);
      await refresh();
      return AddSongsSuccess(n);
    } on ScanChannelException catch (e) {
      return AddSongsFailure('无法读取所选音频文件：${e.message}');
    } catch (e) {
      return AddSongsFailure('读取所选音频文件失败：$e');
    }
  }
}

final libraryProvider =
    AsyncNotifierProvider<LibraryNotifier, List<Track>>(LibraryNotifier.new);

/// 已保存 SAF 目录列表的刷新信号：修改 saf_folders 后递增。
///
/// 不在 [LibraryNotifier] 内部直接 invalidate 依赖 libraryProvider 的
/// [savedFoldersProvider]（Riverpod 会判定为循环依赖），改用独立信号触发重读。
class SafFoldersRevisionNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final safFoldersRevisionProvider =
    NotifierProvider<SafFoldersRevisionNotifier, int>(SafFoldersRevisionNotifier.new);

/// 已持久保存（已授权）的 SAF 目录列表，供设置页展示/管理。
final savedFoldersProvider = FutureProvider<List<SafFolder>>((ref) {
  ref.watch(libraryProvider.select((s) => s.value?.length));
  ref.watch(safFoldersRevisionProvider);
  return ref.watch(libraryRepositoryProvider).safFolders();
});

/// 曲库分页大小：曲库列表按页懒加载（每页 50 首，滚到底部自动加载下一页）。
const int kLibraryPageSize = 50;

/// 曲库分页状态（与 [libraryProvider] 的全量曲目同源，懒加载用于列表渲染）。
class LibraryPageState {
  const LibraryPageState({
    this.tracks = const [],
    this.total = 0,
    this.loading = false,
    this.initialized = false,
  });

  final List<Track> tracks;
  final int total;
  final bool loading;
  final bool initialized;

  bool get hasMore => tracks.length < total;

  LibraryPageState copyWith({
    List<Track>? tracks,
    int? total,
    bool? loading,
    bool? initialized,
  }) =>
      LibraryPageState(
        tracks: tracks ?? this.tracks,
        total: total ?? this.total,
        loading: loading ?? this.loading,
        initialized: initialized ?? this.initialized,
      );
}

/// 曲库分页加载器：全量曲目由 [libraryProvider] 提供，这里只按页切片，
/// 让 ListView 只构建可见项；曲库刷新（扫描/添加）后自动重置到第一页。
class LibraryPagingNotifier extends Notifier<LibraryPageState> {
  @override
  LibraryPageState build() {
    final all = ref.watch(libraryProvider.select((s) => s.value));
    if (all == null) return const LibraryPageState();
    final first = all.length > kLibraryPageSize ? all.sublist(0, kLibraryPageSize) : all;
    return LibraryPageState(
      tracks: first,
      total: all.length,
      initialized: true,
    );
  }

  /// 加载下一页（已全部加载或正在加载时忽略）。
  void loadMore() {
    if (state.loading || !state.hasMore) return;
    final all = ref.read(libraryProvider).value ?? const <Track>[];
    final next = (state.tracks.length + kLibraryPageSize).clamp(0, all.length);
    state = state.copyWith(
      tracks: all.sublist(0, next),
      total: all.length,
    );
  }
}

final libraryPagingProvider =
    NotifierProvider<LibraryPagingNotifier, LibraryPageState>(LibraryPagingNotifier.new);

/// 专辑分组（从全部曲目派生，避免重复查询）。
final albumsProvider = Provider<List<({int id, String name, String artist})>>((ref) {
  final tracks = ref.watch(libraryProvider).value ?? const <Track>[];
  final seen = <int>{};
  final albums = <({int id, String name, String artist})>[];
  for (final t in tracks) {
    if (seen.add(t.albumId)) {
      albums.add((id: t.albumId, name: t.album, artist: t.artist));
    }
  }
  return albums;
});

/// 专辑网格项：专辑名、歌手、专辑歌手、年份、流派、音质摘要、曲目数、
/// 封面关键字（取第一首有封面的曲目）、总时长、曲目列表。
typedef AlbumGroup = ({
  int id,
  String name,
  String artist,
  String albumArtist,
  int year,
  String genre,
  String quality,
  int trackCount,
  String artworkKey,
  int durationMs,
  List<Track> tracks,
});

/// 专辑分组（含曲目列表与统计）：按 albumId 聚合，组内按碟号/trackNumber/title 排序。
///
/// 专辑歌手取标签里的 albumArtist；曲目歌手不一致且没有统一专辑歌手时显示“多位艺人”。
/// 年份取首个非零年份，流派去重合并，音质取首个带比特率/采样率的曲目摘要。
final albumGroupsProvider = Provider<List<AlbumGroup>>((ref) {
  final tracks = ref.watch(libraryProvider).value ?? const <Track>[];
  final byAlbum = <int, List<Track>>{};
  for (final t in tracks) {
    byAlbum.putIfAbsent(t.albumId, () => []).add(t);
  }
  final groups = <AlbumGroup>[];
  for (final entry in byAlbum.entries) {
    final list = [...entry.value]..sort((a, b) {
        final d = a.discNumber.compareTo(b.discNumber);
        if (d != 0) return d;
        final c = a.trackNumber.compareTo(b.trackNumber);
        return c != 0 ? c : a.title.compareTo(b.title);
      });
    var artwork = '';
    var duration = 0;
    var year = 0;
    final genres = <String>[];
    final explicitAlbumArtists = <String>{};
    for (final t in list) {
      if (artwork.isEmpty && t.hasArtwork) artwork = t.artworkKey;
      duration += t.durationMs;
      if (year == 0 && t.year > 0) year = t.year;
      final g = t.genre.trim();
      if (g.isNotEmpty) {
        for (final part in g.split(' / ')) {
          final s = part.trim();
          if (s.isNotEmpty && !genres.contains(s)) genres.add(s);
        }
      }
      final aa = t.albumArtist.trim();
      if (aa.isNotEmpty) explicitAlbumArtists.add(aa);
    }
    var artist = list.first.artist;
    if (list.any((t) => t.artist != artist)) {
      artist = explicitAlbumArtists.length == 1 ? explicitAlbumArtists.first : '多位艺人';
    }
    final albumArtist = explicitAlbumArtists.length == 1 ? explicitAlbumArtists.first : artist;
    final qualityTrack = list.firstWhere(
      (t) => t.bitrate > 0 || t.sampleRate > 0,
      orElse: () => list.first,
    );
    groups.add((
      id: entry.key,
      name: list.first.album,
      artist: artist,
      albumArtist: albumArtist,
      year: year,
      genre: genres.join(' / '),
      quality: qualityTrack.qualitySummary,
      trackCount: list.length,
      artworkKey: artwork,
      durationMs: duration,
      tracks: List.unmodifiable(list),
    ));
  }
  groups.sort((a, b) => a.name.compareTo(b.name));
  return groups;
});

/// 歌手分组：按歌手名聚合（曲目列表 + 曲目数 + 专辑数 + 封面），按名字排序。
typedef ArtistGroup = ({
  String name,
  int trackCount,
  int albumCount,
  String artworkKey,
  List<Track> tracks,
});

final artistGroupsProvider = Provider<List<ArtistGroup>>((ref) {
  final tracks = ref.watch(libraryProvider).value ?? const <Track>[];
  final byArtist = <String, List<Track>>{};
  for (final t in tracks) {
    byArtist.putIfAbsent(t.artist, () => []).add(t);
  }
  final groups = <ArtistGroup>[];
  for (final entry in byArtist.entries) {
    final list = [...entry.value]..sort((a, b) {
        final c = a.album.compareTo(b.album);
        if (c != 0) return c;
        final n = a.trackNumber.compareTo(b.trackNumber);
        return n != 0 ? n : a.title.compareTo(b.title);
      });
    var artwork = '';
    for (final t in list) {
      if (t.hasArtwork) {
        artwork = t.artworkKey;
        break;
      }
    }
    groups.add((
      name: entry.key,
      trackCount: list.length,
      albumCount: {for (final t in list) t.albumId}.length,
      artworkKey: artwork,
      tracks: List.unmodifiable(list),
    ));
  }
  groups.sort((a, b) => a.name.compareTo(b.name));
  return groups;
});
