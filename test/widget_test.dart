import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wplayer/app.dart';
import 'package:wplayer/data/db/database.dart';
import 'package:wplayer/data/repositories/library_repository.dart';
import 'package:wplayer/data/repositories/library_scanner.dart';
import 'package:wplayer/domain/models/track.dart';
import 'package:wplayer/state/library_provider.dart';
import 'package:wplayer/ui/widgets/track_tile.dart';

Track _track(int i, {String? title, String? album, int albumId = 1}) => Track(
      id: 0,
      title: title ?? 'Song $i',
      artist: 'Artist $i',
      album: album ?? 'Album $i',
      albumId: albumId,
      durationMs: 60000 + i * 1000,
      path: 'C:/music/song_$i.mp3',
      artworkKey: '',
      trackNumber: i,
    );

void main() {
  late AppDatabase db;
  late LibraryRepository repo;

  setUp(() {
    db = AppDatabase(openInMemoryDatabase());
    repo = LibraryRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('upsert 按路径去重，重复扫描不产生重复行', () async {
    final scanner = LibraryScanner(repo);
    final n1 = await scanner.mergeTracks([_track(1), _track(2)]);
    expect(n1, 2);
    final n2 = await scanner.mergeTracks([_track(1, title: 'Song 1 改名'), _track(3)]);
    expect(n2, 2);

    final tracks = await repo.allTracks();
    expect(tracks, hasLength(3));
    expect(tracks.firstWhere((t) => t.path.endsWith('song_1.mp3')).title, 'Song 1 改名');
  });

  test('专辑与最近播放查询', () async {
    await repo.upsertTracks([
      for (final t in [
        _track(1, album: 'A', albumId: 10),
        _track(2, album: 'B', albumId: 20),
      ])
        TracksCompanion.insert(
          title: Value(t.title),
          artist: Value(t.artist),
          album: Value(t.album),
          albumId: Value(t.albumId),
          durationMs: Value(t.durationMs),
          path: t.path,
        ),
    ]);
    final all = await repo.allTracks();
    final albumA = await repo.tracksByAlbum(10);
    expect(albumA, hasLength(1));
    expect(albumA.single.album, 'A');

    await repo.markPlayed(all.first.id);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await repo.markPlayed(all.last.id);
    final recent = await repo.recentTracks();
    expect(recent.first.id, all.last.id);
    expect(recent, hasLength(2));
  });

  test('TrackTile 格式化时长', () {
    expect(TrackTile.formatDuration(65000), '1:05');
    expect(TrackTile.formatDuration(0), '0:00');
  });

  testWidgets('空曲库显示空状态', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: WPlayerApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('曲库'), findsWidgets);
    expect(find.text('曲库为空'), findsOneWidget);
  });

  test('Track 按路径判等', () {
    expect(_track(1).copyWith(id: 5) == _track(1), isTrue);
  });
}
