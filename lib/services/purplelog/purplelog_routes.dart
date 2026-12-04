/// Platform-neutral helpers for hosting the purpleLog app inside Elastic.
///
/// purpleLog is a separate offline tool (`purpleLog.exe`): a pit-check report
/// for `.wpilog` files plus a competitions/games archive, served as a local
/// web page. Elastic runs that exe in the background and shows its page.
library;

/// Competition id the purpleLog page uses for games that aren't in a competition.
const String purpleLogUnsortedCompetition = 'unsorted';

const Set<String> _videoExtensions = {
  '.mp4',
  '.m4v',
  '.mov',
  '.webm',
  '.mkv',
  '.avi',
};

/// Where the user currently is inside the purpleLog page, read from the
/// page's own `state` object.
class PurpleLogLocation {
  /// 'home', 'comp', 'game', 'import', ... (the page's `state.view`)
  final String view;
  final String? competitionId;
  final String? gameId;

  const PurpleLogLocation({
    this.view = 'home',
    this.competitionId,
    this.gameId,
  });

  factory PurpleLogLocation.fromJson(Map<String, dynamic> json) =>
      PurpleLogLocation(
        view: json['view'] is String ? json['view'] : 'home',
        competitionId: json['compId'] is String ? json['compId'] : null,
        gameId: json['gameId'] is String ? json['gameId'] : null,
      );

  bool get inCompetition =>
      view == 'comp' &&
      competitionId != null &&
      competitionId != purpleLogUnsortedCompetition;

  bool get inGame => view == 'game' && gameId != null;
}

enum PurpleLogUploadKind {
  /// A `.wpilog` that becomes a new game (sorted into a competition).
  log,

  /// A `.wpilog` attached to the game that is open.
  gameLog,

  /// A video attached to the game that is open.
  gameVideo,

  /// A teammate's `.purplelog` competition file.
  competitionArchive,

  /// Any other file attached to the competition that is open.
  competitionFile,
}

class PurpleLogUpload {
  final PurpleLogUploadKind kind;

  /// Server path without the `name` query parameter.
  final String path;

  const PurpleLogUpload(this.kind, this.path);

  /// Full path including the file name, as the purpleLog page sends it.
  String pathFor(String fileName) =>
      '$path${path.contains('?') ? '&' : '?'}name=${Uri.encodeQueryComponent(fileName)}';

  @override
  String toString() => 'PurpleLogUpload($kind, $path)';
}

String _extension(String fileName) {
  final int dot = fileName.lastIndexOf('.');
  if (dot < 0) return '';
  return fileName.substring(dot).toLowerCase();
}

/// Picks the purpleLog upload route for a file dropped on the page, doing
/// what the page's own drop zone at [location] would do. Returns null when
/// the page has nowhere to put that file.
///
/// [singleLog] is whether exactly one `.wpilog` was dropped: only then does
/// a log dropped on an open game replace that game's log, like the page's
/// single-file "Drop the .wpilog here" box.
PurpleLogUpload? purpleLogUploadFor(
  String fileName,
  PurpleLogLocation location, {
  bool singleLog = true,
}) {
  final String ext = _extension(fileName);

  if (ext == '.purplelog') {
    return const PurpleLogUpload(
      PurpleLogUploadKind.competitionArchive,
      '/api/competitions/import',
    );
  }

  if (ext == '.wpilog') {
    if (location.inGame && singleLog) {
      return PurpleLogUpload(
        PurpleLogUploadKind.gameLog,
        '/api/games/${Uri.encodeComponent(location.gameId!)}/log',
      );
    }
    if (location.inCompetition) {
      return PurpleLogUpload(
        PurpleLogUploadKind.log,
        '/api/import?competitionId=${Uri.encodeQueryComponent(location.competitionId!)}',
      );
    }
    return const PurpleLogUpload(PurpleLogUploadKind.log, '/api/import');
  }

  if (_videoExtensions.contains(ext) && location.inGame) {
    return PurpleLogUpload(
      PurpleLogUploadKind.gameVideo,
      '/api/games/${Uri.encodeComponent(location.gameId!)}/video',
    );
  }

  if (location.inCompetition) {
    return PurpleLogUpload(
      PurpleLogUploadKind.competitionFile,
      '/api/competitions/${Uri.encodeComponent(location.competitionId!)}/files',
    );
  }

  return null;
}

final RegExp _serverUrlPattern = RegExp(
  r'running at (http://127\.0\.0\.1:\d+)/?',
);

/// Reads the app address from purpleLog's startup line,
/// e.g. `purpleLog games app running at http://127.0.0.1:4747/`.
Uri? parsePurpleLogServerUrl(String line) {
  final match = _serverUrlPattern.firstMatch(line);
  if (match == null) return null;
  return Uri.parse('${match.group(1)}/');
}

/// File name from a `Content-Disposition` header, if it has one.
String? filenameFromContentDisposition(String? header) {
  if (header == null) return null;

  final encoded = RegExp(
    r"filename\*\s*=\s*(?:UTF-8|utf-8)''([^;]+)",
  ).firstMatch(header);
  if (encoded != null) {
    try {
      return Uri.decodeComponent(encoded.group(1)!.trim());
    } on ArgumentError {
      // fall through to the plain filename
    }
  }

  final plain =
      RegExp(r'filename\s*=\s*"([^"]*)"').firstMatch(header) ??
      RegExp(r'filename\s*=\s*([^;]+)').firstMatch(header);
  final name = plain?.group(1)?.trim();
  return (name == null || name.isEmpty) ? null : name;
}

/// Script added to every purpleLog page load. The embedded browser can't
/// show save dialogs or new windows, so download links and new-window links
/// are sent to Elastic instead, which saves or opens them.
const String purpleLogLinkBridgeScript = r'''
(function () {
  if (window.__elasticBridge) return;
  window.__elasticBridge = true;
  document.addEventListener('click', function (e) {
    var a = e.target && e.target.closest ? e.target.closest('a[href]') : null;
    if (!a || !window.chrome || !window.chrome.webview) return;
    var url = new URL(a.getAttribute('href'), location.href);
    var isDownload = a.hasAttribute('download') || url.searchParams.has('download');
    var isNewWindow = (a.getAttribute('target') || '') === '_blank';
    if (!isDownload && !isNewWindow) return;
    e.preventDefault();
    e.stopPropagation();
    window.chrome.webview.postMessage(JSON.stringify({
      type: isDownload ? 'download' : 'open',
      url: url.href,
      name: a.getAttribute('download') || ''
    }));
  }, true);
})();
''';

/// Script that returns where the user is in the page as JSON.
const String purpleLogLocationScript =
    'JSON.stringify(typeof state === "object" ? '
    '{view: state.view, compId: state.compId, gameId: state.gameId} : {})';

/// Script that reloads the page's data after Elastic uploaded files.
const String purpleLogReloadScript =
    'typeof load === "function" ? (load(), true) : (location.reload(), false)';
