// The purpleLog page runs purpleLog.exe, so the web build gets a stub.
export 'package:elastic_dashboard/pages/purplelog/purplelog_page_io.dart'
    if (dart.library.js_interop) 'package:elastic_dashboard/pages/purplelog/purplelog_page_stub.dart';
