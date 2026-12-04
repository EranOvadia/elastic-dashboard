import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_windows/webview_windows.dart';

import 'package:material_ui/material_ui.dart';

import 'package:elastic_dashboard/services/log.dart';
import 'package:elastic_dashboard/services/purplelog/purplelog_routes.dart';
import 'package:elastic_dashboard/services/purplelog/purplelog_server.dart';
import 'package:elastic_dashboard/services/settings.dart';
import 'package:elastic_dashboard/util/test_utils.dart';

/// purpleLog's purple, used for the page's own bar.
const Color purpleLogPurple = Color(0xFF8E44AD);

/// Stops the purpleLog that Elastic started, when Elastic closes.
Future<void> shutdownPurpleLog() => PurpleLogServer.instance.stop();

enum _Status { unsupported, missingExe, starting, error, ready }

/// Shows the purpleLog app (pit check reports, competitions, games,
/// batteries, .purplelog sharing) inside Elastic.
///
/// The page is purpleLog's own: Elastic runs purpleLog.exe in the
/// background and shows its page in an embedded browser (WebView2).
class PurpleLogPage extends StatefulWidget {
  final SharedPreferences preferences;

  const PurpleLogPage({super.key, required this.preferences});

  @override
  State<PurpleLogPage> createState() => _PurpleLogPageState();
}

class _PurpleLogPageState extends State<PurpleLogPage> {
  _Status _status = _Status.starting;
  String _startingText = '';
  String _error = '';
  String? _exePath;
  Uri? _url;

  WebviewController? _controller;
  StreamSubscription? _messageSubscription;

  bool _dragging = false;
  String? _uploadStatus;

  SharedPreferences get _prefs => widget.preferences;

  @override
  void initState() {
    super.initState();
    if (!Platform.isWindows) {
      _status = _Status.unsupported;
      return;
    }
    _start();
  }

  @override
  void dispose() {
    _messageSubscription?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _status = _Status.starting;
      _startingText = 'Looking for purpleLog...';
    });

    final String? chosen = _prefs.getString(PrefKeys.purpleLogExePath);
    // Unit tests don't search the computer's folders.
    final String? exe = await PurpleLogServer.findExe(
      chosen,
      searchIn: isUnitTest ? const [] : null,
    );
    if (!mounted) return;
    if (exe == null) {
      setState(() => _status = _Status.missingExe);
      return;
    }
    if (exe != chosen && !isUnitTest) {
      // Remember it so the next start doesn't need to search.
      await _prefs.setString(PrefKeys.purpleLogExePath, exe);
    }

    setState(() {
      _exePath = exe;
      _startingText = 'Starting ${p.basename(exe)}...';
    });

    // Unit tests can't start processes or the native browser view.
    if (isUnitTest) return;

    try {
      final Uri url = await PurpleLogServer.instance.start(exe);
      _url = url;
      await _showPage(url);
      if (!mounted) return;
      setState(() => _status = _Status.ready);
    } catch (e) {
      logger.error('Could not start purpleLog', e);
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _status = _Status.error;
      });
    }
  }

  Future<void> _showPage(Uri url) async {
    WebviewController? controller = _controller;
    if (controller == null) {
      controller = WebviewController();
      try {
        await controller.initialize();
      } on MissingPluginException {
        throw PurpleLogStartException(
          'This copy of Elastic was built before the purpleLog page was '
          'added, so it is missing the part that shows web pages. Close '
          'Elastic and start it again (with "flutter run", a hot restart '
          'is not enough). purpleLog itself is running: use "Open in '
          'browser" meanwhile.',
        );
      } catch (e) {
        throw PurpleLogStartException(
          'The page needs the Microsoft Edge WebView2 Runtime, which comes '
          'with Windows 11. Install it from Microsoft if it is missing. '
          'purpleLog itself is running: use "Open in browser" meanwhile.',
          e.toString(),
        );
      }
      await controller.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      await controller.addScriptToExecuteOnDocumentCreated(
        purpleLogLinkBridgeScript,
      );
      _messageSubscription = controller.webMessage.listen(_onPageMessage);
      _controller = controller;
    }
    await controller.loadUrl(url.toString());
  }

  Future<void> _chooseExe() async {
    final XFile? file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'purpleLog', extensions: ['exe']),
      ],
      confirmButtonText: 'Use this purpleLog',
    );
    if (file == null) return;

    await _prefs.setString(PrefKeys.purpleLogExePath, file.path);
    await PurpleLogServer.instance.stop();
    _url = null;
    await _start();
  }

  Future<void> _openInBrowser() async {
    if (_url != null) await launchUrl(_url!);
  }

  Future<void> _openGamesFolder() async {
    if (_exePath == null) return;
    final String dir = PurpleLogServer.gamesDirFor(_exePath!);
    await Directory(dir).create(recursive: true);
    await launchUrl(Uri.file(dir));
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 5)),
      );
  }

  static Object? _decodeTwice(Object? value) {
    if (value is String) {
      try {
        return jsonDecode(value);
      } on FormatException {
        return value;
      }
    }
    return value;
  }

  // ---------- links the embedded browser can't handle itself ----------

  Future<void> _onPageMessage(dynamic message) async {
    final Object? data = _decodeTwice(message);
    if (data is! Map) return;

    final Uri? url = Uri.tryParse(data['url']?.toString() ?? '');
    if (url == null) return;

    if (data['type'] == 'open') {
      await launchUrl(url);
    } else if (data['type'] == 'download') {
      await _download(url, data['name']?.toString());
    }
  }

  Future<void> _download(Uri url, String? suggestedName) async {
    final http.Client client = http.Client();
    try {
      final http.StreamedResponse response = await client.send(
        http.Request('GET', url),
      );
      if (response.statusCode != 200) {
        await response.stream.drain<void>();
        _showMessage('Download failed (${response.statusCode})');
        return;
      }

      final String name =
          filenameFromContentDisposition(
            response.headers['content-disposition'],
          ) ??
          ((suggestedName?.isNotEmpty ?? false)
              ? suggestedName!
              : url.pathSegments.lastWhere(
                  (s) => s.isNotEmpty,
                  orElse: () => 'download',
                ));

      final FileSaveLocation? location = await getSaveLocation(
        suggestedName: name,
      );
      if (location == null) {
        await response.stream.drain<void>();
        return;
      }

      _setUploadStatus('Saving $name ...');
      final IOSink sink = File(location.path).openWrite();
      await response.stream.pipe(sink);
      _showMessage('Saved ${p.basename(location.path)}');
    } catch (e) {
      _showMessage('Download failed: $e');
    } finally {
      client.close();
      _setUploadStatus(null);
    }
  }

  // ---------- files dropped on the page ----------

  void _setUploadStatus(String? status) {
    if (mounted) setState(() => _uploadStatus = status);
  }

  static Future<List<String>> _expandDropped(List<DropItem> items) async {
    final List<String> files = [];
    Future<void> add(String path) async {
      if (await FileSystemEntity.isDirectory(path)) {
        await for (final entity in Directory(path).list(recursive: true)) {
          if (entity is File) files.add(entity.path);
        }
      } else if (await FileSystemEntity.isFile(path)) {
        files.add(path);
      }
    }

    for (final item in items) {
      await add(item.path);
    }
    return files;
  }

  Future<PurpleLogLocation> _pageLocation() async {
    try {
      final Object? result = _decodeTwice(
        await _controller?.executeScript(purpleLogLocationScript),
      );
      if (result is Map<String, dynamic>) {
        return PurpleLogLocation.fromJson(result);
      }
    } catch (e) {
      logger.debug('Could not read purpleLog page location: $e');
    }
    return const PurpleLogLocation();
  }

  Future<void> _onDrop(DropDoneDetails details) async {
    setState(() => _dragging = false);
    if (_url == null || _uploadStatus != null) return;

    final List<String> paths = await _expandDropped(details.files);
    if (paths.isEmpty) return;

    final PurpleLogLocation location = await _pageLocation();
    final bool singleLog =
        paths.where((f) => f.toLowerCase().endsWith('.wpilog')).length == 1;

    final List<(String, PurpleLogUpload)> uploads = [];
    final List<String> skipped = [];
    for (final path in paths) {
      final upload = purpleLogUploadFor(
        p.basename(path),
        location,
        singleLog: singleLog,
      );
      if (upload == null) {
        skipped.add(p.basename(path));
      } else {
        uploads.add((path, upload));
      }
    }

    int done = 0;
    final List<String> failed = [];
    final http.Client client = http.Client();
    try {
      for (final (path, upload) in uploads) {
        final String name = p.basename(path);
        _setUploadStatus(
          'Adding ${done + 1} of ${uploads.length}: $name',
        );
        try {
          await PurpleLogServer.upload(
            client,
            _url!,
            path,
            upload.pathFor(name),
          );
          done++;
        } catch (e) {
          failed.add('$name ($e)');
        }
      }
    } finally {
      client.close();
      _setUploadStatus(null);
    }

    try {
      await _controller?.executeScript(purpleLogReloadScript);
    } catch (_) {
      await _controller?.reload();
    }

    final List<String> parts = [
      if (done > 0) 'Added $done file${done == 1 ? '' : 's'} to purpleLog.',
      if (failed.isNotEmpty) 'Failed: ${failed.join(', ')}.',
      if (skipped.isNotEmpty)
        'Skipped ${skipped.join(', ')}: open a competition or game to add '
            'files there.',
    ];
    if (parts.isNotEmpty) _showMessage(parts.join(' '));
  }

  // ---------- layout ----------

  Widget _toolbar(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final String detail = switch (_status) {
      _Status.ready when _exePath != null =>
        'Games: ${PurpleLogServer.gamesDirFor(_exePath!)}',
      _Status.starting => 'Starting...',
      _ => '',
    };

    return Container(
      color: purpleLogPurple,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          const Icon(Icons.receipt_long, color: Colors.white, size: 20),
          const SizedBox(width: 8),
          Text(
            'purpleLog',
            style: text.titleMedium?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              detail,
              overflow: TextOverflow.ellipsis,
              style: text.bodySmall?.copyWith(color: Colors.white70),
            ),
          ),
          if (_status == _Status.ready) ...[
            _barButton(Icons.refresh, 'Reload', () => _controller?.reload()),
            _barButton(
              Icons.folder_open,
              'Open games folder',
              _openGamesFolder,
            ),
            _barButton(
              Icons.open_in_browser,
              'Open in browser',
              _openInBrowser,
            ),
          ],
          if (_status != _Status.unsupported)
            _barButton(Icons.settings, 'Choose purpleLog.exe', _chooseExe),
        ],
      ),
    );
  }

  Widget _barButton(IconData icon, String tooltip, VoidCallback onPressed) =>
      IconButton(
        icon: Icon(icon, color: Colors.white, size: 20),
        tooltip: tooltip,
        onPressed: onPressed,
        visualDensity: VisualDensity.compact,
      );

  Widget _message({
    required IconData icon,
    required String title,
    required String body,
    List<Widget> actions = const [],
  }) {
    final TextTheme text = Theme.of(context).textTheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 48, color: purpleLogPurple),
              const SizedBox(height: 12),
              Text(title, style: text.titleLarge, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text(body, style: text.bodyMedium, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              Wrap(spacing: 8, runSpacing: 8, children: actions),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) => switch (_status) {
    _Status.unsupported => _message(
      icon: Icons.desktop_windows_outlined,
      title: 'purpleLog runs on Windows',
      body:
          'purpleLog.exe is a Windows program, so this page works in '
          'the Windows version of Elastic.',
    ),
    _Status.missingExe => _message(
      icon: Icons.search,
      title: 'Where is purpleLog.exe?',
      body:
          'Elastic looked next to itself and in your Desktop, Documents, '
          'Downloads and OneDrive folders. Choose your purpleLog.exe once '
          'and Elastic will remember it. Its games stay in the "games" '
          'folder next to it, the same as when you open purpleLog by '
          'itself.\n\nTo ship it with Elastic, put it in a "purpleLog" '
          'folder next to elastic_dashboard.exe.',
      actions: [
        FilledButton.icon(
          onPressed: _chooseExe,
          icon: const Icon(Icons.folder_open),
          label: const Text('Choose purpleLog.exe'),
        ),
      ],
    ),
    _Status.starting => Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 12),
          Text(_startingText),
        ],
      ),
    ),
    _Status.error => _message(
      icon: Icons.error_outline,
      title: _url == null
          ? 'purpleLog did not start'
          : 'purpleLog is running, but Elastic can\'t show it',
      body: _error,
      actions: [
        FilledButton.icon(
          onPressed: _start,
          icon: const Icon(Icons.refresh),
          label: const Text('Try again'),
        ),
        if (_url != null)
          OutlinedButton.icon(
            onPressed: _openInBrowser,
            icon: const Icon(Icons.open_in_browser),
            label: const Text('Open in browser'),
          ),
        OutlinedButton.icon(
          onPressed: _chooseExe,
          icon: const Icon(Icons.folder_open),
          label: const Text('Choose purpleLog.exe'),
        ),
      ],
    ),
    _Status.ready => _pageView(),
  };

  Widget _pageView() => DropTarget(
    onDragEntered: (_) => setState(() => _dragging = true),
    onDragExited: (_) => setState(() => _dragging = false),
    onDragDone: _onDrop,
    child: Stack(
      children: [
        Positioned.fill(child: Webview(_controller!)),
        if (_dragging)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                color: purpleLogPurple.withValues(alpha: 0.35),
                alignment: Alignment.center,
                child: const Text(
                  'Drop logs, videos, files or a .purplelog here',
                  style: TextStyle(color: Colors.white, fontSize: 22),
                ),
              ),
            ),
          ),
        if (_uploadStatus != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              color: Colors.black87,
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _uploadStatus!,
                      style: const TextStyle(color: Colors.white),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _toolbar(context),
      Expanded(child: _body(context)),
    ],
  );
}
