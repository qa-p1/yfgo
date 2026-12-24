import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bridge/api/codes.dart';
import '../core/clock.dart';
import '../core/errors.dart';
import '../core/folder.dart';
import '../core/net/client.dart';
import '../core/spot.dart';
import '../core/words/words.dart';

/// An open review of Mangrove.
class Review {
  const Review({
    required this.stars,
    required this.text,
    required this.when,
    this.by = '',
    this.mine = false,
    this.id = '',
  });

  /// 0 to 5, null when only words were written.
  final double? stars;
  final String text, by, id;

  /// Unix seconds.
  final int when;
  final bool mine;
}

/// Reads and writes open reviews. There is no account: a key that is made on the device signs them.
class Mangrove {
  const Mangrove(this.client);
  final YfClient client;
  static const _host = 'api.mangrove.reviews';

  /// How Mangrove names a place: where it is and what it is called.
  static String subject(Spot s) => Uri(
    scheme: 'geo',
    path: '${s.at.$2.toStringAsFixed(5)},${s.at.$1.toStringAsFixed(5)}',
    queryParameters: {'q': s.name, 'u': '30'},
  ).toString();

  Future<List<Review>> read(Spot s) async {
    final web = s.about?.website ?? '';
    final own = await _publicKey();
    final a = await client.get(
      Uri.https(_host, '/reviews', {'sub': subject(s)}),
      why: Why.review,
      keep: const Duration(hours: 6),
    );
    if (a.status != 200) throw AppFailure('reviews', w('The reviews did not come.'));
    final out = parse(a.json, own);
    if (out.isEmpty && web.startsWith('http')) {
      final b = await client.get(
        Uri.https(_host, '/reviews', {'sub': 'https://${Uri.parse(web).host}'}),
        why: Why.review,
        keep: const Duration(hours: 6),
      );
      if (b.status == 200) return parse(b.json, own);
    }
    return out;
  }

  static List<Review> parse(Object? json, String own) {
    final l = json is Map ? json['reviews'] : null;
    if (l is! List) return const [];
    return [
      for (final r in l.whereType<Map>())
        if (r['payload'] case final Map p)
          Review(
            stars: p['rating'] is num ? ((p['rating'] as num) / 20).clamp(0, 5).toDouble() : null,
            text: '${p['opinion'] ?? ''}'.trim(),
            when: (p['iat'] as num?)?.toInt() ?? 0,
            by: '${(p['metadata'] as Map?)?['nickname'] ?? ''}',
            mine:
                own.isNotEmpty &&
                '${r['kid'] ?? ''}'.replaceAll(RegExp(r'\s'), '') == own.replaceAll(RegExp(r'\s'), ''),
            id: '${r['signature'] ?? ''}',
          ),
    ]..sort((a, b) => b.when.compareTo(a.when));
  }

  /// Sends a review. It is public and stays: the page says so before.
  Future<void> write(Spot s, {int? stars, String text = '', String name = ''}) async {
    final jwt = await token({
      'iat': Clock.unix,
      'sub': subject(s),
      if (stars != null) 'rating': stars * 20,
      if (text.trim().isNotEmpty) 'opinion': text.trim(),
      'metadata': {'client_id': 'https://github.com/qa-p1/yfgo', if (name.trim().isNotEmpty) 'nickname': name.trim()},
    });
    final a = await client.send('PUT', Uri.https(_host, '/submit/$jwt'), why: Why.review);
    if (a.status >= 300) throw AppFailure('review', w('The review was not taken. Try again later.'));
  }

  static File get _file => Folder.file('review.key');
  static Future<Uint8List> _secret() async {
    if (await _file.exists()) {
      final b = await _file.readAsBytes();
      if (b.length == 32) return b;
    }
    final r = Random.secure(), b = Uint8List.fromList([for (var i = 0; i < 32; i++) r.nextInt(256)]);
    await Folder.write(_file, b);
    return b;
  }

  static Future<String> _publicKey() async {
    if (!await _file.exists()) return '';
    return pem(await _secret());
  }

  /// The public half as Mangrove writes it: PEM of the key's SPKI form.
  static String pem(Uint8List secret) {
    final (x, y) = yfPublicKey(secret: secret);
    final head = [
      0x30,
      0x59,
      0x30,
      0x13,
      0x06,
      0x07,
      0x2a,
      0x86,
      0x48,
      0xce,
      0x3d,
      0x02,
      0x01,
      0x06,
      0x08,
      0x2a,
      0x86,
      0x48,
      0xce, //
      0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00, 0x04,
    ];
    return '-----BEGIN PUBLIC KEY-----${base64.encode([...head, ...x, ...y])}-----END PUBLIC KEY-----';
  }

  @visibleForTesting
  static Future<String> token(Map<String, Object?> payload) async {
    final secret = await _secret();
    final (x, y) = yfPublicKey(secret: secret);
    String b(List<int> l) => base64Url.encode(l).replaceAll('=', '');
    final head = {
      'alg': 'ES256',
      'typ': 'JWT',
      'kid': pem(secret),
      'jwk': jsonEncode({
        'crv': 'P-256',
        'ext': true,
        'key_ops': ['verify'],
        'kty': 'EC',
        'x': b(x),
        'y': b(y),
      }),
    };
    final words = '${b(utf8.encode(jsonEncode(head)))}.${b(utf8.encode(jsonEncode(payload)))}';
    return '$words.${b(yfSign(secret: secret, words: utf8.encode(words)))}';
  }
}

final reviewWriter = Provider<Mangrove>((ref) => Mangrove(ref.watch(clientProvider)));

final reviewsProvider = FutureProvider.autoDispose.family<List<Review>, Spot>(
  (ref, s) => ref.watch(reviewWriter).read(s),
);
