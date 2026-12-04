import 'package:flutter_test/flutter_test.dart';

import 'package:elastic_dashboard/services/purplelog/purplelog_routes.dart';

void main() {
  const home = PurpleLogLocation();
  const comp = PurpleLogLocation(view: 'comp', competitionId: 'c-1');
  const unsorted = PurpleLogLocation(
    view: 'comp',
    competitionId: purpleLogUnsortedCompetition,
  );
  const game = PurpleLogLocation(
    view: 'game',
    competitionId: 'c-1',
    gameId: 'g 7',
  );

  group('Upload routes match the page drop zones:', () {
    test('a .purplelog is always a competition import', () {
      for (final where in [home, comp, game]) {
        final upload = purpleLogUploadFor('District 3.purplelog', where)!;
        expect(upload.kind, PurpleLogUploadKind.competitionArchive);
        expect(upload.path, '/api/competitions/import');
      }
    });

    test('a log on the home page is sorted by the server', () {
      final upload = purpleLogUploadFor('q12.wpilog', home)!;
      expect(upload.kind, PurpleLogUploadKind.log);
      expect(upload.path, '/api/import');
    });

    test('a log on a competition goes into that competition', () {
      final upload = purpleLogUploadFor('Q12.WPILOG', comp)!;
      expect(upload.kind, PurpleLogUploadKind.log);
      expect(upload.path, '/api/import?competitionId=c-1');
    });

    test('a log on "Unsorted games" is sorted by the server', () {
      expect(purpleLogUploadFor('q12.wpilog', unsorted)!.path, '/api/import');
    });

    test('one log on a game becomes that game\'s log', () {
      final upload = purpleLogUploadFor('q12.wpilog', game)!;
      expect(upload.kind, PurpleLogUploadKind.gameLog);
      expect(upload.path, '/api/games/g%207/log');
    });

    test('several logs on a game are imported as new games', () {
      final upload = purpleLogUploadFor('q12.wpilog', game, singleLog: false)!;
      expect(upload.kind, PurpleLogUploadKind.log);
      expect(upload.path, '/api/import');
    });

    test('a video on a game becomes that game\'s video', () {
      for (final name in ['match.mp4', 'match.MOV', 'clip.webm']) {
        final upload = purpleLogUploadFor(name, game)!;
        expect(upload.kind, PurpleLogUploadKind.gameVideo);
        expect(upload.path, '/api/games/g%207/video');
      }
    });

    test('other files on a competition are attached to it', () {
      for (final name in ['schedule.pdf', 'pit.jpg', 'match.mp4']) {
        final upload = purpleLogUploadFor(name, comp)!;
        expect(upload.kind, PurpleLogUploadKind.competitionFile);
        expect(upload.path, '/api/competitions/c-1/files');
      }
    });

    test('other files with no competition or game open are skipped', () {
      expect(purpleLogUploadFor('schedule.pdf', home), isNull);
      expect(purpleLogUploadFor('schedule.pdf', unsorted), isNull);
      expect(purpleLogUploadFor('notes.txt', game), isNull);
    });

    test('the file name is added like the page does', () {
      expect(
        const PurpleLogUpload(
          PurpleLogUploadKind.log,
          '/api/import',
        ).pathFor('q 12&1.wpilog'),
        '/api/import?name=q+12%261.wpilog',
      );
      expect(
        const PurpleLogUpload(
          PurpleLogUploadKind.log,
          '/api/import?competitionId=c-1',
        ).pathFor('q12.wpilog'),
        '/api/import?competitionId=c-1&name=q12.wpilog',
      );
    });
  });

  test('Location is read from the page state', () {
    final where = PurpleLogLocation.fromJson({
      'view': 'game',
      'compId': 'c-1',
      'gameId': 'g-2',
    });
    expect(where.inGame, isTrue);
    expect(where.inCompetition, isFalse);
    expect(where.gameId, 'g-2');

    final empty = PurpleLogLocation.fromJson({'view': null, 'compId': 3});
    expect(empty.view, 'home');
    expect(empty.competitionId, isNull);
  });

  test('Server address is read from purpleLog startup output', () {
    expect(
      parsePurpleLogServerUrl(
        'purpleLog games app running at http://127.0.0.1:4749/',
      ),
      Uri.parse('http://127.0.0.1:4749/'),
    );
    expect(parsePurpleLogServerUrl('Games are stored in: C:\\games'), isNull);
  });

  test('Download names come from Content-Disposition', () {
    expect(
      filenameFromContentDisposition(
        "attachment; filename*=UTF-8''District%203%20%E2%80%93%20Q12.purplelog",
      ),
      'District 3 – Q12.purplelog',
    );
    expect(
      filenameFromContentDisposition('attachment; filename="report.md"'),
      'report.md',
    );
    expect(filenameFromContentDisposition('inline'), isNull);
    expect(filenameFromContentDisposition(null), isNull);
  });
}
