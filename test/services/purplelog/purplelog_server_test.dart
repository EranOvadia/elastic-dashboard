import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'package:elastic_dashboard/services/purplelog/purplelog_routes.dart';
import 'package:elastic_dashboard/services/purplelog/purplelog_server.dart';

/// Set PURPLELOG_EXE to a purpleLog.exe to also run it for real. The test
/// copies it to a temp folder so its games folder starts empty.
final String? realExe = Platform.environment['PURPLELOG_EXE'];

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('purplelog_test');
  });

  tearDown(() async {
    await PurpleLogServer.instance.stop();
    // The exe can take a moment to release its file after being stopped.
    for (int i = 0; i < 10; i++) {
      try {
        await temp.delete(recursive: true);
        break;
      } on FileSystemException {
        await Future.delayed(const Duration(milliseconds: 300));
      }
    }
  });

  test('Games are kept next to the exe', () {
    expect(
      PurpleLogServer.gamesDirFor(p.join('C:', 'tools', 'purpleLog.exe')),
      p.join('C:', 'tools', 'games'),
    );
  });

  Future<String> makeExe(String relativePath, DateTime modified) async {
    final File file = File(p.join(temp.path, relativePath));
    await file.create(recursive: true);
    await file.setLastModified(modified);
    return file.path;
  }

  final DateTime older = DateTime(2026, 12, 1, 20, 13);
  final DateTime newer = DateTime(2026, 12, 1, 20, 59);

  test('Recognizes purpleLog builds by name', () {
    for (final name in [
      'purpleLog.exe',
      'purpleLog-new.exe',
      'PURPLELOG.EXE',
      'purple_log_v2.exe',
    ]) {
      expect(PurpleLogServer.isPurpleLogExe(name), isTrue, reason: name);
    }
    for (final name in ['elastic_dashboard.exe', 'purpleLog.md', 'log.exe']) {
      expect(PurpleLogServer.isPurpleLogExe(name), isFalse, reason: name);
    }
  });

  test('Uses the chosen exe only if it exists', () async {
    final String chosen = p.join(temp.path, 'tools', 'purpleLog.exe');
    expect(
      await PurpleLogServer.findExe(chosen, searchIn: const []),
      isNull,
    );

    await makeExe(p.join('tools', 'purpleLog.exe'), older);
    expect(
      await PurpleLogServer.findExe(chosen, searchIn: const []),
      chosen,
    );
  });

  test('Runs the newest build in the chosen folder', () async {
    final String old = await makeExe(
      p.join('tools', 'purpleLog.exe'),
      older,
    );
    final String latest = await makeExe(
      p.join('tools', 'purpleLog-new.exe'),
      newer,
    );

    expect(PurpleLogServer.newestExeIn(p.dirname(old)), latest);
    expect(await PurpleLogServer.findExe(old, searchIn: const []), latest);
  });

  test('Finds purpleLog in the usual folders without being told', () async {
    // Like OneDrive\Desktop\purpleLog\purplelog-tools\purpleLog-new.exe
    await makeExe(
      p.join('Desktop', 'purpleLog', 'purplelog-tools', 'purpleLog.exe'),
      older,
    );
    final String latest = await makeExe(
      p.join('Desktop', 'purpleLog', 'purplelog-tools', 'purpleLog-new.exe'),
      newer,
    );
    // Not inside node_modules, and not too deep
    await makeExe(
      p.join('Desktop', 'node_modules', 'x', 'purpleLog.exe'),
      DateTime(2027),
    );
    await makeExe(
      p.join('Desktop', 'a', 'b', 'c', 'd', 'purpleLog.exe'),
      DateTime(2027),
    );

    expect(
      await PurpleLogServer.findExe(null, searchIn: [temp.path]),
      latest,
    );
  });

  test('Looks for a shipped purpleLog next to Elastic first', () {
    final String elasticDir = p.dirname(Platform.resolvedExecutable);
    expect(PurpleLogServer.bundledFolders(), [
      p.join(elasticDir, 'purpleLog'),
      elasticDir,
    ]);
  });

  test(
    'Starts the real purpleLog, reuses it, and stops it',
    () async {
      final String exe = p.join(temp.path, 'purpleLog.exe');
      await File(realExe!).copy(exe);

      final Uri url = await PurpleLogServer.instance.start(exe);
      expect(url.host, '127.0.0.1');
      expect(PurpleLogServer.instance.ownsProcess, isTrue);

      final response = await http.get(url.resolve('api/state'));
      expect(response.statusCode, 200);
      final state = jsonDecode(response.body) as Map<String, dynamic>;
      expect(
        p.normalize(state['dataDir']).toLowerCase(),
        p.normalize(PurpleLogServer.gamesDirFor(exe)).toLowerCase(),
      );
      expect(state['competitions'], isEmpty);

      final page = await http.get(url);
      expect(page.body, contains('purpleLog'));

      // Asking again while it runs gives the same server
      expect(await PurpleLogServer.instance.start(exe), url);

      // A dropped log goes where the page's own drop zone would send it
      final String sample = p.join(
        p.dirname(p.dirname(realExe!)),
        'sample.wpilog',
      );
      if (File(sample).existsSync()) {
        final client = http.Client();
        final upload = purpleLogUploadFor(
          'sample.wpilog',
          const PurpleLogLocation(),
        )!;
        final reply = await PurpleLogServer.upload(
          client,
          url,
          sample,
          upload.pathFor('sample.wpilog'),
        );
        client.close();
        expect(reply, isA<Map>());

        final after = jsonDecode(
          (await http.get(url.resolve('api/state'))).body,
        );
        expect(after['games'], hasLength(1));
      }

      await PurpleLogServer.instance.stop();
      await Future.delayed(const Duration(seconds: 1));
      await expectLater(
        http.get(url.resolve('api/state')),
        throwsA(isA<http.ClientException>()),
      );
    },
    skip: realExe == null ? 'Set PURPLELOG_EXE to run purpleLog.exe' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
