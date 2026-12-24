import '../core/bridge/api/codes.dart';
import '../core/net/client.dart';

/// Opens a short link (`maps.app.goo.gl`, `goo.gl/maps`, `w3w`…) and reads where it leads. Only the short address itself is
/// asked, step by step, and never the page that it leads to. Null when it leads nowhere that yfgo can read.
Future<YfLink?> openShortLink(YfClient client, String link) async {
  var at = Uri.tryParse(link);
  for (var i = 0; i < 5 && at != null; i++) {
    if (at.scheme == 'http') at = at.replace(scheme: 'https');
    final a = await client.get(at, why: Why.link, follow: false, limit: const Duration(seconds: 10));
    final to = a.headers['location'];
    if (to == null) return null;
    final next = at.resolve(to);
    final l = yfReadLink(text: next.toString()) ?? yfReadLink(text: Uri.decodeFull(next.toString()));
    if (l != null && l.what != 'short') return l;
    at = next;
  }
  return null;
}
