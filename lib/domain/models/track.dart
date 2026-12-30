/// 缺省元信息占位文案（导入曲目缺字段时使用）。
const String kUnknownTitle = '未知曲目';
const String kUnknownArtist = '未知艺术家';
const String kUnknownAlbum = '未知专辑';

/// 曲目模型：与 drift 表解耦的领域对象。
///
/// 除基础的标题/歌手/专辑/时长/路径/封面外，还保存完整的音频标签信息：
/// 专辑歌手、流派、年份、碟号、曲目号/总数、作曲、比特率（bps）、采样率（Hz）、
/// 内嵌歌词与注释。新增字段全部带默认值，旧测试与旧数据无需改动即可兼容。
class Track {
  const Track({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.albumId,
    required this.durationMs,
    required this.path,
    required this.artworkKey,
    this.trackNumber = 0,
    this.trackTotal = 0,
    this.albumArtist = '',
    this.genre = '',
    this.year = 0,
    this.discNumber = 0,
    this.composer = '',
    this.bitrate = 0,
    this.sampleRate = 0,
    this.lyrics = '',
    this.comment = '',
    this.liked = false,
    this.rating = 0,
    this.bookmarkMs = 0,
  });

  final int id;
  final String title;
  final String artist;
  final String album;
  final int albumId;
  final int durationMs;
  final String path;
  final String artworkKey;
  final int trackNumber;

  /// 专辑总曲目数（标签里 TRACK 形如 `3/12` 时读到 12；未知为 0）。
  final int trackTotal;

  /// 专辑歌手（标签 ALBUMARTIST / TPE2；未知为空串，展示时回退 [artist]）。
  final String albumArtist;

  /// 流派（多个流派用 ` / ` 连接；未知为空串）。
  final String genre;

  /// 发行年份（未知为 0）。
  final int year;

  /// 碟号（多碟专辑；未知为 0）。
  final int discNumber;

  /// 作曲 / 词曲作者（未知为空串）。
  final String composer;

  /// 比特率，单位 bps（如 320000；未知为 0）。
  final int bitrate;

  /// 采样率，单位 Hz（如 44100；未知为 0）。
  final int sampleRate;

  /// 内嵌歌词（ID3 USLT / Vorbis LYRICS / MP4 ©lyr 等；没有为空串）。
  final String lyrics;

  /// 标签注释 / 备注（未知为空串）。
  final String comment;

  /// 是否已喜欢（红心收藏）。
  final bool liked;

  /// 星级评分：0 表示未评分，1..5 星。
  final int rating;

  /// 书签保存的播放进度（毫秒；0 表示未设置）。
  final int bookmarkMs;

  bool get hasBookmark => bookmarkMs > 0;

  bool get hasArtwork => artworkKey.isNotEmpty;

  bool get hasLyrics => lyrics.trim().isNotEmpty;

  /// 展示用专辑歌手：标签里的专辑歌手优先，缺失时回退到曲目歌手。
  String get effectiveAlbumArtist {
    final a = albumArtist.trim();
    return a.isEmpty ? artist : a;
  }

  /// 文件格式（小写扩展名，不带点；`content://` URI 也尽量从路径末尾解析）。
  String get extension {
    final raw = path.split('?').first.split('#').first;
    // SAF 文档 URI 里的文件名可能被百分号编码（如 `%2Fsong.mp3`）。
    final decoded = _safeDecode(raw);
    final slash = decoded.lastIndexOf('/');
    final name = slash >= 0 ? decoded.substring(slash + 1) : decoded;
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  /// 列表副标题：`歌手 · 专辑`（未知专辑不展示）。
  String get subtitle {
    final a = artist.trim();
    final al = album.trim();
    if (al.isEmpty || al == kUnknownAlbum) return a;
    return a.isEmpty ? al : '$a · $al';
  }

  /// 采样率展示（44.1 kHz / 48 kHz）。
  String get sampleRateLabel {
    if (sampleRate <= 0) return '';
    final khz = sampleRate / 1000;
    final text = sampleRate % 1000 == 0 ? khz.toStringAsFixed(0) : khz.toStringAsFixed(1);
    return '$text kHz';
  }

  /// 比特率展示（约 320 kbps）。
  String get bitrateLabel {
    if (bitrate <= 0) return '';
    final kbps = bitrate >= 1000 ? (bitrate / 1000).round() : bitrate;
    return '$kbps kbps';
  }

  /// 音质摘要：`FLAC · 900 kbps · 44.1 kHz`（缺失的项自动省略）。
  String get qualitySummary {
    final parts = <String>[
      if (extension.isNotEmpty) extension.toUpperCase(),
      if (bitrateLabel.isNotEmpty) bitrateLabel,
      if (sampleRateLabel.isNotEmpty) sampleRateLabel,
    ];
    return parts.join(' · ');
  }

  static String _safeDecode(String raw) {
    if (!raw.contains('%')) return raw;
    try {
      return Uri.decodeFull(raw);
    } catch (_) {
      return raw;
    }
  }

  Track copyWith({
    int? id,
    bool? liked,
    int? rating,
    int? bookmarkMs,
  }) =>
      Track(
        id: id ?? this.id,
        title: title,
        artist: artist,
        album: album,
        albumId: albumId,
        durationMs: durationMs,
        path: path,
        artworkKey: artworkKey,
        trackNumber: trackNumber,
        trackTotal: trackTotal,
        albumArtist: albumArtist,
        genre: genre,
        year: year,
        discNumber: discNumber,
        composer: composer,
        bitrate: bitrate,
        sampleRate: sampleRate,
        lyrics: lyrics,
        comment: comment,
        liked: liked ?? this.liked,
        rating: rating ?? this.rating,
        bookmarkMs: bookmarkMs ?? this.bookmarkMs,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is Track && other.path == path);

  @override
  int get hashCode => path.hashCode;
}
