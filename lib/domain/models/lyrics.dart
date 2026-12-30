import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../data/repositories/audio_file_scanner.dart';

/// 一行歌词：时间戳（毫秒）+ 文本。
class LyricLine {
  const LyricLine(this.timeMs, this.text);

  final int timeMs;
  final String text;

  @override
  bool operator ==(Object other) => other is LyricLine && other.timeMs == timeMs && other.text == text;

  @override
  int get hashCode => Object.hash(timeMs, text);

  @override
  String toString() => 'LyricLine($timeMs, $text)';
}

/// 解析后的歌词：时间轴行（按时间升序）+ 元数据（ti/ar/al/by/offset 等）。
class ParsedLyrics {
  const ParsedLyrics({required this.lines, this.meta = const {}});

  final List<LyricLine> lines;
  final Map<String, String> meta;

  bool get isEmpty => lines.isEmpty;
}

/// 歌词来源。
enum LyricsSource { lrcFile, embedded, none }

/// 带来源的歌词结果。
class LyricsResult {
  const LyricsResult({required this.source, required this.lyrics});

  static const empty = LyricsResult(source: LyricsSource.none, lyrics: ParsedLyrics(lines: []));

  final LyricsSource source;
  final ParsedLyrics lyrics;

  bool get hasLyrics => !lyrics.isEmpty;
}

/// 解析 LRC 文本（也容忍纯文本：没有时间戳时按行拆成无时间歌词由调用方降级处理）。
///
/// 支持：
///  - 一行多个时间戳：`[00:12.34][01:02.50]歌词`
///  - 毫秒为 1~3 位：`[mm:ss.x]` / `[mm:ss.xx]` / `[mm:ss.xxx]`
///  - `[mm:ss]` / `[mm:ss:xx]`（部分老播放器用冒号分隔毫秒）
///  - 元数据标签 `[ti:] [ar:] [al:] [by:] [offset:]`（offset 单位毫秒，正值歌词提前）
///  - `[00:12.00]` 空文本行保留为间奏占位
ParsedLyrics parseLrc(String raw) {
  final meta = <String, String>{};
  final out = <LyricLine>[];
  final offsetMs = _parseOffset(raw);
  final tsRe = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
  for (final rawLine in const LineSplitter().convert(raw)) {
    final line = rawLine.replaceFirst('\uFEFF', '').trimRight();
    if (line.trim().isEmpty) continue;
    // 纯元数据行：[ti:xxx]，没有冒号-数字时间格式。
    final metaMatch = RegExp(r'^\[([a-zA-Z#]+):(.*)\]$').firstMatch(line.trim());
    if (metaMatch != null) {
      final key = metaMatch.group(1)!.toLowerCase();
      if (key != 'offset') meta[key] = metaMatch.group(2)!.trim();
      continue;
    }
    final matches = tsRe.allMatches(line).toList();
    if (matches.isEmpty) continue;
    final text = line.substring(matches.last.end).trim();
    for (final m in matches) {
      final min = int.parse(m.group(1)!);
      final sec = int.parse(m.group(2)!);
      final fracRaw = m.group(3);
      var fracMs = 0;
      if (fracRaw != null && fracRaw.isNotEmpty) {
        fracMs = switch (fracRaw.length) {
          1 => int.parse(fracRaw) * 100,
          2 => int.parse(fracRaw) * 10,
          _ => int.parse(fracRaw.substring(0, 3)),
        };
      }
      final t = min * 60000 + sec * 1000 + fracMs - offsetMs;
      out.add(LyricLine(t < 0 ? 0 : t, text));
    }
  }
  out.sort((a, b) => a.timeMs.compareTo(b.timeMs));
  return ParsedLyrics(lines: List.unmodifiable(out), meta: Map.unmodifiable(meta));
}

int _parseOffset(String raw) {
  final m = RegExp(r'\[offset:([+-]?\d+)\]', caseSensitive: false).firstMatch(raw);
  if (m == null) return 0;
  return int.tryParse(m.group(1)!) ?? 0;
}

/// 在给定播放进度下定位当前高亮行索引（返回最后一个 timeMs <= position 的行；都未到返回 -1）。
int currentLyricIndex(List<LyricLine> lines, Duration position) {
  if (lines.isEmpty) return -1;
  final ms = position.inMilliseconds;
  var lo = 0;
  var hi = lines.length - 1;
  var ans = -1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (lines[mid].timeMs <= ms) {
      ans = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return ans;
}

/// 歌词加载器：优先读同目录同名 `.lrc` 文件，其次使用内嵌歌词（ID3 USLT / Vorbis LYRICS 等）。
///
/// 抽成可替换的 provider，测试可注入假实现；文件 I/O + 解析在 [Isolate.run] 中执行。
class LyricsLoader {
  const LyricsLoader();

  Future<LyricsResult> load({
    required String path,
    String? embeddedLyrics,
  }) async {
    final local = await _loadLocal(path, embeddedLyrics);
    return local ?? LyricsResult.empty;
  }

  static Future<LyricsResult?> _loadLocal(String path, String? embeddedLyrics) async {
    if (path.startsWith('content://') || path.startsWith('http')) return null;
    // 同目录同名 .lrc（大小写不敏感匹配，常见 Song.lrc / Song.LRC）。
    final lrcFile = _siblingLrcFile(path);
    if (lrcFile != null) {
      final text = await Isolate.run(() => _readTextWithFallback(lrcFile));
      final parsed = await Isolate.run(() => parseLrc(text));
      if (!parsed.isEmpty) {
        return LyricsResult(source: LyricsSource.lrcFile, lyrics: parsed);
      }
    }
    // 内嵌歌词：数据库里存的 embeddedLyrics 优先；否则现场读一次文件标签。
    final given = embeddedLyrics;
    var embedded = (given != null && given.trim().isNotEmpty) ? given : null;
    embedded ??= await Isolate.run(() => _readEmbeddedFromFile(path));
    if (embedded != null && embedded.trim().isNotEmpty) {
      final text = embedded;
      final parsed = await Isolate.run(() => parseLrc(text));
      if (!parsed.isEmpty) {
        return LyricsResult(source: LyricsSource.embedded, lyrics: parsed);
      }
    }
    return null;
  }
}

String? _siblingLrcFile(String audioPath) {
  try {
    final dir = File(audioPath).parent;
    final base = p.basenameWithoutExtension(audioPath).toLowerCase();
    if (!dir.existsSync()) return null;
    for (final e in dir.listSync(followLinks: false)) {
      if (e is! File) continue;
      if (p.extension(e.path).toLowerCase() == '.lrc' && p.basenameWithoutExtension(e.path).toLowerCase() == base) {
        return e.path;
      }
    }
  } catch (_) {}
  return null;
}

String _readTextWithFallback(String filePath) {
  try {
    final bytes = File(filePath).readAsBytesSync();
    // 优先 UTF-8（带 BOM 也能解码）；非法 UTF-8 时按 GBK（中文 LRC 常见）回退。
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return const SystemEncoding().decode(bytes);
    }
  } catch (_) {
    return '';
  }
}

String? _readEmbeddedFromFile(String audioPath) {
  try {
    final meta = readAudioFileMetadata(File(audioPath));
    return meta.lyrics;
  } catch (_) {
    return null;
  }
}

final lyricsLoaderProvider = Provider<LyricsLoader>((ref) => const LyricsLoader());
