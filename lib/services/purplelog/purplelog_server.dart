import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'package:elastic_dashboard/services/log.dart';
import 'package:elastic_dashboard/services/purplelog/purplelog_routes.dart';

/// Runs `purpleLog.exe` in the background so Elastic can show its page.
///
/// purpleLog saves everything in a `games` folder next to its exe, so using
/// the same exe here and when it's opened on its own shares the same games.
class PurpleLogServer {
  PurpleLogServer._();

  static final PurpleLogServer instance = PurpleLogServer._();

  /// purpleLog starts at this port and moves up if it's taken.
  static const int firstPort = 4747;
  static const int lastPort = firstPort + 20;

  static const Duration startTimeout = Duration(seconds: 30);

  Process? _process;
  Uri? _url;
  String? _exePath;
  Future<Uri>? _starting;

  Uri? get url => _url;

  /// Whether Elastic started the purpleLog that's running (and so stops it).
  bool get ownsProcess => _process != null;

  /// The `games` folder purpleLog uses for [exePath].
  static String gamesDirFor(String exePath) =>
      p.join(p.dirname(exePath), 'games');

  /// Folders next to Elastic where a shipped purpleLog is looked for first.
  static List<String> bundledFolders() {
    final String elasticDir = p.dirname(Platform.resolvedExecutable);
    return [p.join(elasticDir, 'purpleLog'), elasticDir];
  }

  /// Folders searched (a few levels deep) when purpleLog isn't next to
  /// Elastic: the Desktop, Documents and Downloads, and OneDrive (where
  /// Windows often keeps the Desktop, under a translated folder name).
  static List<String> searchRoots() {
    final String? home = Platform.environment['USERPROFILE'];
    final String? oneDrive = Platform.environment['OneDrive'];
    return [
      if (home != null) ...[
        p.join(home, 'Desktop'),
        p.join(home, 'Documents'),
        p.join(home, 'Downloads'),
      ],
      ?oneDrive,
    ];
  }

  static final RegExp _exeName = RegExp(
    r'^purple_?log.*\.exe$',
    caseSensitive: false,
  );

  /// Whether [path] looks like a purpleLog build (`purpleLog.exe`,
  /// `purpleLog-new.exe`, ...).
  static bool isPurpleLogExe(String path) =>
      _exeName.hasMatch(p.basename(path));

  /// The newest purpleLog build in [folder]. purpleLog is rebuilt under a new
  /// name while it's running (e.g. `purpleLog-new.exe`), and every build in a
  /// folder uses the same `games` folder, so the newest one is the one to run.
  static String? newestExeIn(String folder) {
    final Directory dir = Directory(folder);
    if (!dir.existsSync()) return null;

    File? newest;
    DateTime? newestTime;
    try {
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is! File || !isPurpleLogExe(entity.path)) continue;
        final DateTime modified = entity.lastModifiedSync();
        if (newestTime == null || modified.isAfter(newestTime)) {
          newest = entity;
          newestTime = modified;
        }
      }
    } on FileSystemException {
      return null;
    }
    return newest?.path;
  }

  static const Set<String> _skipFolders = {
    'node_modules',
    'appdata',
    '\$recycle.bin',
    'games',
  };

  /// Looks through [roots] up to [maxDepth] folders deep for purpleLog
  /// builds and returns the newest one found.
  static Future<String?> searchForExe(
    List<String> roots, {
    int maxDepth = 3,
    int maxFolders = 4000,
  }) async {
    String? best;
    DateTime? bestTime;
    int visited = 0;

    Future<void> visit(Directory dir, int depth) async {
      if (visited++ > maxFolders) return;
      final List<Directory> children = [];
      try {
        await for (final entity in dir.list(followLinks: false)) {
          final String name = p.basename(entity.path);
          if (entity is File && isPurpleLogExe(name)) {
            final DateTime modified = await entity.lastModified();
            if (bestTime == null || modified.isAfter(bestTime!)) {
              best = entity.path;
              bestTime = modified;
            }
          } else if (entity is Directory &&
              depth < maxDepth &&
              !name.startsWith('.') &&
              !_skipFolders.contains(name.toLowerCase())) {
            children.add(entity);
          }
        }
      } on FileSystemException {
        return;
      }
      for (final child in children) {
        await visit(child, depth + 1);
      }
    }

    for (final root in roots) {
      final Directory dir = Directory(root);
      if (await dir.exists()) await visit(dir, 0);
    }
    return best;
  }

  /// Finds the purpleLog to run: the newest build in the folder of the one
  /// chosen before, then one shipped next to Elastic, then a search of the
  /// usual places.
  static Future<String?> findExe(
    String? chosenPath, {
    List<String>? searchIn,
  }) async {
    if (chosenPath != null && chosenPath.isNotEmpty) {
      final String? inChosenFolder = newestExeIn(p.dirname(chosenPath));
      if (inChosenFolder != null) return inChosenFolder;
    }

    for (final folder in bundledFolders()) {
      final String? bundled = newestExeIn(folder);
      if (bundled != null) return bundled;
    }

    return searchForExe(searchIn ?? searchRoots());
  }

  /// Starts purpleLog (or reuses one already running for the same games
  /// folder) and returns the address of its page.
  Future<Uri> start(String exePath) async {
    if (_url != null && _exePath == exePath) return _url!;
    if (_starting != null) return _starting!;

    if (_exePath != null && _exePath != exePath) await stop();

    _starting = _start(exePath);
    try {
      return await _starting!;
    } finally {
      _starting = null;
    }
  }

  Future<Uri> _start(String exePath) async {
    final running = await _findRunning(gamesDirFor(exePath));
    if (running != null) {
      logger.info('Using purpleLog already running at $running');
      _url = running;
      _exePath = exePath;
      return running;
    }

    logger.info('Starting purpleLog from $exePath');

    // Detached so Windows doesn't open a console window for it; the pipes
    // still carry its output so we can read the address it picked.
    final Process process = await Process.start(
      exePath,
      ['--no-open', '--port=$firstPort'],
      workingDirectory: p.dirname(exePath),
      mode: ProcessStartMode.detachedWithStdio,
    );
    _process = process;
    _exePath = exePath;

    final Completer<Uri> address = Completer();
    final List<String> recentOutput = [];
    int openStreams = 2;

    void onLine(String line) {
      logger.debug('[purpleLog] $line');
      recentOutput.add(line);
      if (recentOutput.length > 20) recentOutput.removeAt(0);

      final Uri? url = parsePurpleLogServerUrl(line);
      if (url != null && !address.isCompleted) address.complete(url);
    }

    void onDone() {
      openStreams--;
      if (openStreams > 0) return;
      // Both pipes closed: purpleLog exited.
      if (_process == process) {
        _process = null;
        _url = null;
      }
      if (!address.isCompleted) {
        address.completeError(
          PurpleLogStartException(
            'purpleLog stopped before it started.',
            recentOutput.join('\n'),
          ),
        );
      }
    }

    for (final Stream<List<int>> stream in [process.stdout, process.stderr]) {
      stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(onLine, onDone: onDone, onError: (_) {});
    }

    try {
      _url = await address.future.timeout(startTimeout);
      logger.info('purpleLog running at $_url');
      return _url!;
    } on TimeoutException {
      await stop();
      throw PurpleLogStartException(
        'purpleLog took too long to start.',
        recentOutput.join('\n'),
      );
    } catch (_) {
      await stop();
      rethrow;
    }
  }

  /// Finds a purpleLog that's already serving [gamesDir], e.g. one the user
  /// opened by double-clicking the exe, so both don't write the same folder.
  Future<Uri?> _findRunning(String gamesDir) async {
    final String wanted = p.normalize(gamesDir).toLowerCase();
    final http.Client client = http.Client();
    try {
      for (int port = firstPort; port <= lastPort; port++) {
        final Uri base = Uri.parse('http://127.0.0.1:$port/');
        try {
          final response = await client
              .get(base.resolve('api/state'))
              .timeout(const Duration(milliseconds: 500));
          if (response.statusCode != 200) continue;
          final Object? body = jsonDecode(response.body);
          if (body is! Map || body['dataDir'] is! String) continue;
          if (p.normalize(body['dataDir']).toLowerCase() == wanted) {
            return base;
          }
        } catch (_) {
          // nothing there, or not purpleLog
        }
      }
    } finally {
      client.close();
    }
    return null;
  }

  /// Sends a file to purpleLog the way its page uploads one: the raw bytes
  /// in a PUT to [serverPath] (which includes the `name` parameter).
  /// Returns purpleLog's JSON reply, or throws its error message.
  static Future<Object?> upload(
    http.Client client,
    Uri base,
    String filePath,
    String serverPath,
  ) async {
    final File file = File(filePath);
    final http.StreamedRequest request = http.StreamedRequest(
      'PUT',
      base.resolve(serverPath),
    )..contentLength = await file.length();

    final Future<http.StreamedResponse> responseFuture = client.send(request);
    await request.sink.addStream(file.openRead());
    await request.sink.close();

    final http.Response response = await http.Response.fromStream(
      await responseFuture,
    );

    Object? body;
    try {
      body = jsonDecode(response.body);
    } on FormatException {
      body = null;
    }

    if (response.statusCode >= 200 && response.statusCode < 300) return body;

    if (body is Map && body['error'] is String) {
      throw PurpleLogStartException(body['error']);
    }
    throw PurpleLogStartException('error ${response.statusCode}');
  }

  /// Stops purpleLog if Elastic started it.
  Future<void> stop() async {
    final Process? process = _process;
    _process = null;
    _url = null;
    _exePath = null;
    if (process != null) {
      logger.info('Stopping purpleLog');
      Process.killPid(process.pid);
    }
  }
}

class PurpleLogStartException implements Exception {
  final String message;
  final String output;

  PurpleLogStartException(this.message, [this.output = '']);

  @override
  String toString() => output.isEmpty ? message : '$message\n\n$output';
}
