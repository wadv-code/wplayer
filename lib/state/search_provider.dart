import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repositories/library_repository.dart';
import '../domain/models/track.dart';
import 'library_provider.dart';

/// 曲库筛选条件：搜索关键字（标题/歌手/专辑/专辑歌手/流派/年份/作曲/文件名）+ 文件类型（扩展名）。
class LibraryFilter {
  const LibraryFilter({this.query = '', this.extension = ''});

  final String query;

  /// 小写不带点的扩展名；空串表示全部类型。
  final String extension;

  bool get isActive => query.trim().isNotEmpty || extension.isNotEmpty;

  LibraryFilter copyWith({String? query, String? extension}) =>
      LibraryFilter(query: query ?? this.query, extension: extension ?? this.extension);
}

/// 纯函数：对曲目列表应用搜索与类型筛选。
///
/// 搜索匹配标题、歌手、专辑、专辑歌手、流派、年份、作曲与文件路径（含文件名）。
List<Track> applyLibraryFilter(List<Track> tracks, LibraryFilter filter) {
  final q = filter.query.trim().toLowerCase();
  final ext = filter.extension.trim().toLowerCase();
  if (q.isEmpty && ext.isEmpty) return tracks;
  return [
    for (final t in tracks)
      if ((ext.isEmpty || t.extension == ext) &&
          (q.isEmpty ||
              t.title.toLowerCase().contains(q) ||
              t.artist.toLowerCase().contains(q) ||
              t.album.toLowerCase().contains(q) ||
              t.albumArtist.toLowerCase().contains(q) ||
              t.genre.toLowerCase().contains(q) ||
              (t.year > 0 && t.year.toString().contains(q)) ||
              t.composer.toLowerCase().contains(q) ||
              t.path.toLowerCase().contains(q)))
        t,
  ];
}

/// 曲库排序方式（按专辑 / 歌手 / 年份等浏览维度）。
enum LibrarySortMode {
  /// 默认顺序（数据库顺序：专辑 → 曲目号 → 标题）。
  defaultOrder,

  /// 按标题（A→Z）。
  title,

  /// 按歌手 → 专辑 → 曲目号。
  artist,

  /// 按专辑 → 曲目号。
  album,

  /// 按年份（新→旧，未知年份排最后）。
  year,

  /// 按文件格式（同格式再按标题）。
  format,
}

extension LibrarySortModeLabel on LibrarySortMode {
  String get label => switch (this) {
        LibrarySortMode.defaultOrder => '默认排序',
        LibrarySortMode.title => '按标题',
        LibrarySortMode.artist => '按歌手',
        LibrarySortMode.album => '按专辑',
        LibrarySortMode.year => '按年份',
        LibrarySortMode.format => '按格式',
      };
}

String _lower(String s) => s.toLowerCase();

/// 纯函数：按 [mode] 返回排序后的新列表（[LibrarySortMode.defaultOrder] 原样返回）。
List<Track> sortTracks(List<Track> tracks, LibrarySortMode mode) {
  if (mode == LibrarySortMode.defaultOrder || tracks.length < 2) return tracks;
  final out = [...tracks];
  int byTitle(Track a, Track b) {
    final c = _lower(a.title).compareTo(_lower(b.title));
    if (c != 0) return c;
    final ar = _lower(a.artist).compareTo(_lower(b.artist));
    return ar != 0 ? ar : a.path.compareTo(b.path);
  }

  switch (mode) {
    case LibrarySortMode.defaultOrder:
      break;
    case LibrarySortMode.title:
      out.sort(byTitle);
    case LibrarySortMode.artist:
      out.sort((a, b) {
        final c = _lower(a.artist).compareTo(_lower(b.artist));
        if (c != 0) return c;
        final al = _lower(a.album).compareTo(_lower(b.album));
        if (al != 0) return al;
        final d = a.discNumber.compareTo(b.discNumber);
        if (d != 0) return d;
        final n = a.trackNumber.compareTo(b.trackNumber);
        return n != 0 ? n : byTitle(a, b);
      });
    case LibrarySortMode.album:
      out.sort((a, b) {
        final c = _lower(a.album).compareTo(_lower(b.album));
        if (c != 0) return c;
        final d = a.discNumber.compareTo(b.discNumber);
        if (d != 0) return d;
        final n = a.trackNumber.compareTo(b.trackNumber);
        return n != 0 ? n : byTitle(a, b);
      });
    case LibrarySortMode.year:
      out.sort((a, b) {
        // 新年份在前，未知年份（0）排最后。
        if (a.year > 0 && b.year == 0) return -1;
        if (a.year == 0 && b.year > 0) return 1;
        final c = b.year.compareTo(a.year);
        if (c != 0) return c;
        final al = _lower(a.album).compareTo(_lower(b.album));
        if (al != 0) return al;
        final n = a.trackNumber.compareTo(b.trackNumber);
        return n != 0 ? n : byTitle(a, b);
      });
    case LibrarySortMode.format:
      out.sort((a, b) {
        final c = a.extension.compareTo(b.extension);
        return c != 0 ? c : byTitle(a, b);
      });
  }
  return out;
}

/// 曲库中出现过的全部文件类型（按固定顺序：mp3 / flac / m4a / ...，其余按字母序追加）。
List<String> availableExtensions(List<Track> tracks) {
  final found = <String>{};
  for (final t in tracks) {
    final e = t.extension;
    if (e.isNotEmpty) found.add(e);
  }
  const preferred = ['mp3', 'flac', 'm4a', 'aac', 'ogg', 'opus', 'wav', 'wma', 'ape'];
  final ordered = [for (final e in preferred) if (found.remove(e)) e];
  final rest = found.toList()..sort();
  return [...ordered, ...rest];
}

/// 当前曲库筛选条件（搜索框与类型芯片读写）。
class LibraryFilterNotifier extends Notifier<LibraryFilter> {
  @override
  LibraryFilter build() => const LibraryFilter();

  void setQuery(String query) => state = state.copyWith(query: query);

  void setExtension(String extension) => state = state.copyWith(extension: extension);

  void clear() => state = const LibraryFilter();
}

final libraryFilterProvider =
    NotifierProvider<LibraryFilterNotifier, LibraryFilter>(LibraryFilterNotifier.new);

/// 当前曲库排序方式。
class LibrarySortNotifier extends Notifier<LibrarySortMode> {
  @override
  LibrarySortMode build() => LibrarySortMode.defaultOrder;

  void setMode(LibrarySortMode mode) => state = mode;
}

final librarySortProvider =
    NotifierProvider<LibrarySortNotifier, LibrarySortMode>(LibrarySortNotifier.new);

/// 筛选并排序后的曲库曲目。
final filteredLibraryProvider = Provider<List<Track>>((ref) {
  final tracks = ref.watch(libraryProvider).value ?? const <Track>[];
  final filter = ref.watch(libraryFilterProvider);
  final sort = ref.watch(librarySortProvider);
  return sortTracks(applyLibraryFilter(tracks, filter), sort);
});

/// 曲库中出现过的文件类型列表。
final libraryExtensionsProvider = Provider<List<String>>((ref) {
  final tracks = ref.watch(libraryProvider).value ?? const <Track>[];
  return availableExtensions(tracks);
});

/// 搜索历史（最多 8 条，持久化到 app_settings）。
const kSettingSearchHistory = 'library.searchHistory';
const int kMaxSearchHistory = 8;

class SearchHistoryNotifier extends Notifier<List<String>> {
  @override
  List<String> build() {
    final repo = ref.watch(libraryRepositoryProvider);
    Future.microtask(() => _load(repo));
    return const [];
  }

  Future<void> _load(LibraryRepository repo) async {
    try {
      final raw = await repo.getSetting(kSettingSearchHistory);
      if (raw == null || raw.isEmpty) return;
      final list = (jsonDecode(raw) as List<dynamic>).whereType<String>().toList();
      if (ref.mounted) state = list;
    } catch (_) {}
  }

  Future<void> add(String term) async {
    final t = term.trim();
    if (t.isEmpty) return;
    final next = [t, ...state.where((e) => e != t)].take(kMaxSearchHistory).toList();
    state = next;
    await _save(next);
  }

  Future<void> remove(String term) async {
    final next = state.where((e) => e != term).toList();
    state = next;
    await _save(next);
  }

  Future<void> clear() async {
    state = const [];
    await _save(const []);
  }

  Future<void> _save(List<String> list) async {
    try {
      await ref.read(libraryRepositoryProvider).setSetting(kSettingSearchHistory, jsonEncode(list));
    } catch (_) {}
  }
}

final searchHistoryProvider =
    NotifierProvider<SearchHistoryNotifier, List<String>>(SearchHistoryNotifier.new);

/// 曲库搜索/筛选服务（供纯逻辑测试与设置页复用）。
class LibrarySearch {
  LibrarySearch(this.repo);

  final LibraryRepository repo;

  Future<List<Track>> search(String query, {String extension = ''}) async {
    final all = await repo.allTracks();
    return applyLibraryFilter(all, LibraryFilter(query: query, extension: extension));
  }
}
