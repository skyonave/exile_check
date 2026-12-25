import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

bool openSource(Uri uri) {
  const hosts = {'www.pathofexile2.com', 'pathofexile2.com'};
  if (uri.scheme != 'https' || !hosts.contains(uri.host)) return false;
  return using((arena) {
    final url = uri.toString().toPcwstr(allocator: arena);
    return ShellExecute(null, null, url, null, null, SW_SHOWNORMAL).address >
        32;
  });
}
