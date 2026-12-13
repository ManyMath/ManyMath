import 'reload_io.dart'
    if (dart.library.js_interop) 'reload_web.dart'
    as platform;

/// Whether [reloadPage] can reload the page; false off the web.
bool get canReloadPage => platform.canReloadPage;

/// Reloads the web page, fetching the app and its engine again.
void reloadPage() => platform.reloadPage();
