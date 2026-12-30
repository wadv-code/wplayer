import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:path/path.dart' as p;

/// 支持的音频扩展名（小写、不带点）。
const Set<String> kSupportedAudioExtensions = {
  'mp3',
  'flac',
  'm4a',
  'aac',
  'ogg',
  'opus',
  'wav',
  'wma',
  'ape',
};

/// 返回小写扩展名（不带点）；无扩展名返回空串。
String audioExtensionOf(String pathOrName) {
  final ext = p.extension(pathOrName);
  if (ext.isEmpty) return '';
  return ext.substring(1).toLowerCase();
}

/// 是否为受支持的音频文件（按扩展名，大小写不敏感）。
bool isSupportedAudioFile(String pathOrName) =>
    kSupportedAudioExtensions.contains(audioExtensionOf(pathOrName));

/// 去掉扩展名后的文件名。
String fileNameWithoutExtension(String path) => p.basenameWithoutExtension(path);

const Set<String> _kNonMusicFolderNames = {
  'recordings',
  'recording',
  'recorder',
  'sound recorder',
  'sound_recorder',
  'soundrecorder',
  'voice recorder',
  'voice_recorder',
  'voicerecorder',
  'voice memos',
  'voice_memos',
  'voicememo',
  'voicememos',
  'voice notes',
  'voice_notes',
  'voice messages',
  'voice_messages',
  'call recordings',
  'call_recordings',
  'call recording',
  'call_recording',
  'call records',
  'call_records',
  'ringtone',
  'ringtones',
  'notification',
  'notifications',
  'alarm',
  'alarms',
  'ui sounds',
  'system sounds',
};

final RegExp _kRecordingFolderPattern = RegExp(
  r'(?:sound|audio|voice|call)[ _-]?record(?:er|ing|ings)?',
  caseSensitive: false,
);
final RegExp _kVoiceFolderPattern = RegExp(r'^voice\s*\d*$', caseSensitive: false);
final RegExp _kRecordingNamePattern = RegExp(
  r'^(?:new\s+)?(?:recording|recordings|voice\s*memo|voice\s*note|audio\s*note)(?:\s*\d+)?$'
  r'|^(?:rec|recording|record)[ _-]?\d'
  r'|^(?:sound|audio|voice)[ _-]?record(?:er|ing)?'
  r'|^(?:voice|voicememo)[ _-]?\d'
  r'|^voice[ _-](?:memo|note|message|msg|record)'
  r'|^wx[ _-]?voice'
  r'|^(?:call)[ _-]?record'
  r'|^(?:新?录音|录音机|录音文件|通话录音|微信语音|语音消息|语音备忘录|语音)'
  r'|^\d{8}[ _-]?\d{6}$'
  r'|^\d{4}[-_.]\d{2}[-_.]\d{2}[ _-]\d{2}[-_.:]\d{2}(?:[-_.:]\d{2})?$'
  r'|^audiorecorder',
  caseSensitive: false,
);

bool _isUnknownMeta(String? value) {
  final v = value?.trim().toLowerCase() ?? '';
  return v.isEmpty ||
      v == '未知艺术家' ||
      v == '未知专辑' ||
      v == '未知曲目' ||
      v == 'unknown' ||
      v == 'unknown artist' ||
      v == 'unknown album' ||
      v == '<unknown>';
}

bool _normalizedLooksLikeRecordingName(String value) {
  final v = value.trim().toLowerCase();
  if (v.isEmpty || _isUnknownMeta(v)) return false;
  return _kRecordingNamePattern.hasMatch(v);
}

/// 判断扫描到的音频是否更像录音 / 语音（而非音乐），用于首次扫描与添加文件时过滤。
///
/// 采用保守的多重信号：
/// 1. 明确的录音 / 语音 / 铃声文件夹（如 `Recordings`、`Voice Memos`、`录音`、`MicroMsg/voice2`）；
/// 2. 录音机常见文件名 / 标题（`REC_...`、`新录音`、`Voice Memo 1`、时间戳文件名等）；
/// 3. 短时长、无封面、无歌手、无标题（或标题仅等于文件名）的弱标签音频。
///
/// 不做纯按扩展名或“任意短音频”过滤，避免误删真实音乐与测试/损坏文件。
bool isLikelyRecordingOrVoice({
  required String path,
  String? title,
  String? artist,
  String? album,
  bool hasArtwork = false,
  int? durationMs,
  int? trackNumber,
}) {
  var decoded = path.trim().replaceAll('\\', '/');
  try {
    decoded = Uri.decodeFull(decoded);
  } catch (_) {
    try {
      decoded = Uri.decodeComponent(decoded);
    } catch (_) {}
  }
  final normalized = decoded.toLowerCase();
  final segments = normalized.split('/').where((s) => s.isNotEmpty).toList();
  final fileStem = segments.isEmpty
      ? ''
      : p.posix.basenameWithoutExtension(segments.last);
  final dirSegments = segments.length > 1
      ? segments.sublist(0, segments.length - 1)
      : const <String>[];
  for (final seg in dirSegments) {
    final s = seg.trim();
    if (s.isEmpty) continue;
    if (_kNonMusicFolderNames.contains(s)) return true;
    if (s.contains('录音') || s.contains('语音')) return true;
    if (_kRecordingFolderPattern.hasMatch(s)) return true;
    if (_kVoiceFolderPattern.hasMatch(s)) return true;
  }

  final titleText = title?.trim() ?? '';
  if (_normalizedLooksLikeRecordingName(titleText)) return true;
  if (fileStem.isNotEmpty && _normalizedLooksLikeRecordingName(fileStem)) return true;

  final dur = durationMs ?? 0;
  final track = trackNumber ?? 0;
  if (dur > 0 && dur <= 15000 && !hasArtwork && track <= 0) {
    final artistKnown = !_isUnknownMeta(artist);
    final titleLower = titleText.toLowerCase();
    final untitled = titleLower.isEmpty ||
        _isUnknownMeta(titleText) ||
        titleLower == fileStem;
    if (!artistKnown && untitled) return true;
  }
  return false;
}

/// 音频文件元数据（音频标签读取结果）。
class AudioFileMetadata {
  const AudioFileMetadata({
    this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.trackNumber,
    this.trackTotal,
    this.discNumber,
    this.genre,
    this.year,
    this.composer,
    this.bitrate,
    this.sampleRate,
    this.durationMs,
    this.lyrics,
    this.comment,
    this.artworkBytes,
    this.artworkMimeType,
  });

  final String? title;
  final String? artist;
  final String? album;

  /// 专辑歌手（ALBUMARTIST / TPE2）。
  final String? albumArtist;
  final int? trackNumber;
  final int? trackTotal;
  final int? discNumber;

  /// 流派（多个用 ` / ` 连接）。
  final String? genre;

  /// 发行年份（未知为 null）。
  final int? year;

  /// 作曲 / 词曲作者。
  final String? composer;

  /// 比特率（bps）。
  final int? bitrate;

  /// 采样率（Hz）。
  final int? sampleRate;
  final int? durationMs;

  /// 内嵌歌词（ID3 USLT / Vorbis LYRICS / MP4 ©lyr 等；audio_metadata_reader 读不到时为 null）。
  final String? lyrics;

  /// 标签注释 / 备注。
  final String? comment;

  /// 内嵌封面图片字节（读取失败或无封面时为 null）。
  final Uint8List? artworkBytes;

  /// 封面 MIME 类型（如 `image/jpeg`）。
  final String? artworkMimeType;

  bool get hasArtwork => artworkBytes != null && artworkBytes!.isNotEmpty;
}

String? _blankToNull(String? s) {
  final t = s?.trim();
  return (t == null || t.isEmpty) ? null : t;
}

String _joinList(Iterable<dynamic> values) {
  final seen = <String>{};
  final out = <String>[];
  for (final v in values) {
    final s = v?.toString().trim() ?? '';
    if (s.isNotEmpty && seen.add(s)) out.add(s);
  }
  return out.join(' / ');
}

/// 从 ParserTag（各格式私有模型）里取出 composer / comment 等通用字段。
String _dynText(dynamic v) {
  if (v == null) return '';
  if (v is String) return v.trim();
  if (v is Iterable) return _joinList(v);
  return v.toString().trim();
}

String _tryField(dynamic raw, Object? Function(dynamic r) read) {
  try {
    return _dynText(read(raw));
  } catch (_) {
    return '';
  }
}

({String composer, String comment, String albumArtist, String artist}) _extraTags(File file) {
  try {
    // readAllMetadata 返回各格式原始 tag 模型（ParserTag），包含 composer / comment / TPE2，
    // 而 readMetadata 转换后的 AudioMetadata 未暴露这些字段（MP3 尤其如此）。
    final dynamic raw = readAllMetadata(file, getImage: false);
    final composer = _tryField(raw, (r) => r.composer);
    // MP3 的专辑歌手是 ID3 TPE2（bandOrOrchestra）；其它格式有 albumArtist。
    var albumArtist = _tryField(raw, (r) => r.albumArtist);
    if (albumArtist.isEmpty) albumArtist = _tryField(raw, (r) => r.bandOrOrchestra);
    // MP3 的曲目歌手首选 TPE1（leadPerformer）；库内的 AudioMetadata 对 MP3
    // 误把 TPE2 放在 TPE1 之前，这里用原始标签纠正。
    final lead = _tryField(raw, (r) => r.leadPerformer);
    var comment = _tryField(raw, (r) => r.comment);
    if (comment.isEmpty) {
      try {
        final comments = raw.comments;
        if (comments is Iterable) {
          comment = _joinList(comments.map((c) => c is String ? c : c?.text));
        }
      } catch (_) {}
    }
    return (composer: composer, comment: comment, albumArtist: albumArtist, artist: lead);
  } catch (_) {
    return (composer: '', comment: '', albumArtist: '', artist: '');
  }
}

/// 读取本地音频文件标签：标题 / 歌手 / 专辑 / 专辑歌手 / 流派 / 年份 / 曲目号 / 碟号 /
/// 作曲 / 音质参数 / 时长 / 内嵌歌词 / 注释 / 内嵌封面字节。
///
/// 优先用纯 Dart 的 audio_metadata_reader（按文件头自动识别 mp3/flac/m4a/ogg/opus/wav/ape）；
/// 解析失败或格式不支持时回退为“标题 = 文件名、时长 0、路径即可播放”，保证仍可入库。
AudioFileMetadata readAudioFileMetadata(File file, {String? fallbackTitle}) {
  final fallback = (fallbackTitle == null || fallbackTitle.trim().isEmpty)
      ? fileNameWithoutExtension(file.path)
      : fallbackTitle.trim();
  try {
    final m = readMetadata(file, getImage: true);
    final durationMs = m.duration?.inMilliseconds ?? 0;
    final title = m.title?.trim();
    String? artist = m.artist?.trim();
    final album = m.album?.trim();
    final track = m.trackNumber;
    final lyrics = m.lyrics?.trim();
    final extras = _extraTags(file);
    if (extras.artist.isNotEmpty) artist = extras.artist;

    // 流派 / 年份。
    final genre = _joinList(m.genres);
    final y = m.year?.year ?? 0;
    final year = (y >= 100 && y <= 9999) ? y : null;

    // 曲目总数 / 碟号 / 音质。
    final trackTotal = m.trackTotal;
    final disc = m.discNumber;
    final bitrate = m.bitrate;
    final sampleRate = m.sampleRate;

    // 内嵌封面：优先正面封面，没有则取第一张。
    Uint8List? artBytes;
    String? artMime;
    if (m.pictures.isNotEmpty) {
      Picture? picked;
      for (final pic in m.pictures) {
        if (pic.pictureType == PictureType.coverFront) {
          picked = pic;
          break;
        }
      }
      picked ??= m.pictures.first;
      if (picked.bytes.isNotEmpty) {
        artBytes = picked.bytes;
        artMime = picked.mimetype;
      }
    }

    final albumArtist = _blankToNull(m.albumArtist) ?? _blankToNull(extras.albumArtist);

    return AudioFileMetadata(
      title: (title == null || title.isEmpty) ? fallback : title,
      artist: (artist == null || artist.isEmpty) ? null : artist,
      album: (album == null || album.isEmpty) ? null : album,
      albumArtist: albumArtist,
      trackNumber: (track == null || track < 0) ? 0 : track,
      trackTotal: (trackTotal == null || trackTotal < 0) ? 0 : trackTotal,
      discNumber: (disc == null || disc < 0) ? 0 : disc,
      genre: genre.isEmpty ? null : genre,
      year: year,
      composer: _blankToNull(extras.composer),
      comment: _blankToNull(extras.comment),
      bitrate: (bitrate == null || bitrate <= 0) ? 0 : bitrate,
      sampleRate: (sampleRate == null || sampleRate <= 0) ? 0 : sampleRate,
      durationMs: durationMs < 0 ? 0 : durationMs,
      lyrics: (lyrics == null || lyrics.isEmpty) ? null : lyrics,
      artworkBytes: artBytes,
      artworkMimeType: artMime,
    );
  } catch (_) {
    // 标签损坏、文件被截断或格式不受支持：回退到文件名。
    return AudioFileMetadata(title: fallback, durationMs: 0);
  }
}

/// 稳定 32 位 FNV-1a 哈希：跨进程 / isolate 一致，用于生成专辑 ID 与封面缓存文件名。
int stableHash32(String input) {
  var hash = 0x811c9dc5;
  for (final code in input.codeUnits) {
    hash ^= code;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash;
}

/// 由专辑名（及专辑歌手）派生的稳定专辑 ID；未知专辑返回 0。
int stableAlbumId(String album, {String albumArtist = ''}) {
  final a = album.trim();
  if (a.isEmpty) return 0;
  final aa = albumArtist.trim();
  final key = aa.isEmpty ? a : '$a\u0000$aa';
  final id = stableHash32(key) & 0x7fffffff;
  return id == 0 ? 1 : id;
}

/// 把内嵌封面字节写入缓存目录，返回缓存文件绝对路径；失败返回空串。
///
/// [sourceKey] 用于生成稳定文件名（同一曲目重复扫描覆盖同一文件，不累积垃圾）。
String saveArtworkFile({
  required String directory,
  required String sourceKey,
  required Uint8List bytes,
  String? mimeType,
}) {
  if (bytes.isEmpty) return '';
  var ext = 'jpg';
  final mt = (mimeType ?? '').toLowerCase();
  if (mt.contains('png')) {
    ext = 'png';
  } else if (mt.contains('webp')) {
    ext = 'webp';
  } else if (mt.contains('jpeg') || mt.contains('jpg')) {
    ext = 'jpg';
  } else if (bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50) {
    ext = 'png';
  } else if (bytes.length > 12 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[8] == 0x57) {
    ext = 'webp';
  }
  try {
    final dir = Directory(directory)..createSync(recursive: true);
    final name = '${stableHash32(sourceKey).toRadixString(16).padLeft(8, '0')}.$ext';
    final file = File(p.join(dir.path, name));
    file.writeAsBytesSync(bytes, flush: false);
    return file.path;
  } catch (_) {
    return '';
  }
}

/// 递归列出 [root] 下所有受支持的音频文件（跳过隐藏文件/目录与不可读目录）。
///
/// 纯 IO 版本，用于真实路径（如桌面端、原生返回的真实路径）；Android 上 SAF 的 tree URI
/// 由原生 `scanTree` 用 DocumentsContract 遍历。
List<File> listAudioFilesRecursive(
  Directory root, {
  int maxFiles = 20000,
  int maxDepth = 12,
}) {
  final out = <File>[];
  void walk(Directory dir, int depth) {
    if (out.length >= maxFiles || depth > maxDepth) return;
    final List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } catch (_) {
      return;
    }
    for (final e in entries) {
      if (out.length >= maxFiles) return;
      final name = p.basename(e.path);
      if (name.startsWith('.')) continue;
      if (e is Directory) {
        walk(e, depth + 1);
      } else if (e is File && isSupportedAudioFile(e.path)) {
        out.add(e);
      }
    }
  }

  walk(root, 0);
  return out;
}
