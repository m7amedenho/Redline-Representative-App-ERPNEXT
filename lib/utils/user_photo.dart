import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../services/auth_service.dart';
import '../services/cache_service.dart';
import '../services/erp_service.dart';

/// The signed-in user's own picture, from their User record or else their
/// Employee record. A small copy is kept with what is saved for the user, so
/// it shows without a connection and goes when they sign out.
class UserPhoto {
  static const _kind = 'UserPhoto';

  /// [onSaved] gets the copy on the phone first, when there is one. Null when
  /// the user has no picture.
  static Future<Uint8List?> load({
    required void Function(Uint8List saved) onSaved,
  }) async {
    final epoch = AuthService.sessionEpoch;
    final user = await AuthService.currentUserId();
    if (user == null || user.isEmpty) return null;
    final saved = (await CacheService.read(_kind, user))?.rows.firstOrNull;
    final kept = saved == null ? null : base64Decode(saved['data'] as String);
    if (epoch != AuthService.sessionEpoch) return null;
    if (kept != null) onSaved(kept);
    try {
      final url = await _url(user);
      if (url != null && url == saved?['url']) return kept;
      final photo = url == null
          ? null
          : await _small(await ErpService.fileBytes(url));
      // Somebody else may have signed in meanwhile.
      if (epoch != AuthService.sessionEpoch) return null;
      if (photo == null) {
        await CacheService.remove(_kind, user);
      } else {
        await CacheService.put(_kind, user, [
          {'url': url, 'data': base64Encode(photo)},
        ]);
      }
      return photo;
    } catch (_) {
      // Offline, or not a picture that can be shown.
      return epoch == AuthService.sessionEpoch ? kept : null;
    }
  }

  static Future<String?> _url(String user) async {
    for (final (doctype, key, field) in const [
      ('User', 'name', 'user_image'),
      ('Employee', 'user_id', 'image'),
    ]) {
      // A rep reads their own User record, but a list of users comes back to
      // them without its picture.
      final row = doctype == 'User'
          ? await ErpService.getDoc(doctype, user)
          : (await ErpService.getList(
              doctype,
              filters: [
                [key, '=', user],
              ],
              fields: [field],
              limit: 1,
            )).firstOrNull;
      final url = row?[field];
      // Only the site's own files: the request carries the user's session.
      if (url is String && url.startsWith('/') && !url.startsWith('//')) {
        return url;
      }
    }
    return null;
  }

  static Future<Uint8List> _small(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 256);
    final image = (await codec.getNextFrame()).image;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    } finally {
      image.dispose();
      codec.dispose();
    }
  }
}
