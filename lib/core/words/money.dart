import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../settings.dart';
import 'amounts.dart';

/// Three letters such as `INR`. Empty: the money of the country where the person is.
const moneySetting = Setting('money.code', '');

/// Where the person was last, in two letters: `IN`. The page that knows it writes it, so prices are right without the net.
const countrySetting = Setting('me.country', '');

/// What prices are written in.
class Money {
  const Money(this.code);
  factory Money.of(String country) => Money(_byCountry[country] ?? (_euro.contains(country) ? 'EUR' : 'USD'));
  final String code;

  static const _euro = {
    'AT', 'BE', 'BG', 'HR', 'CY', 'EE', 'FI', 'FR', 'DE', 'GR', 'IE', 'IT', 'LV', 'LT', 'LU', 'MT', 'NL', 'PT', 'SK', //
    'SI', 'ES', 'AD', 'MC', 'SM', 'VA', 'ME', 'XK',
  };
  static const _byCountry = {
    'IN': 'INR',
    'US': 'USD',
    'GB': 'GBP',
    'JP': 'JPY',
    'CN': 'CNY',
    'KR': 'KRW',
    'CH': 'CHF',
    'LI': 'CHF',
    'CA': 'CAD', //
    'AU': 'AUD',
    'NZ': 'NZD',
    'SG': 'SGD',
    'HK': 'HKD',
    'TW': 'TWD',
    'TH': 'THB',
    'VN': 'VND',
    'ID': 'IDR',
    'MY': 'MYR', //
    'PH': 'PHP',
    'PK': 'PKR',
    'BD': 'BDT',
    'LK': 'LKR',
    'NP': 'NPR',
    'BT': 'BTN',
    'AE': 'AED',
    'SA': 'SAR',
    'QA': 'QAR', //
    'KW': 'KWD',
    'OM': 'OMR',
    'BH': 'BHD',
    'IL': 'ILS',
    'TR': 'TRY',
    'EG': 'EGP',
    'MA': 'MAD',
    'ZA': 'ZAR',
    'NG': 'NGN', //
    'KE': 'KES',
    'GH': 'GHS',
    'TZ': 'TZS',
    'UG': 'UGX',
    'ET': 'ETB',
    'RU': 'RUB',
    'UA': 'UAH',
    'PL': 'PLN',
    'CZ': 'CZK', //
    'HU': 'HUF',
    'RO': 'RON',
    'SE': 'SEK',
    'NO': 'NOK',
    'DK': 'DKK',
    'IS': 'ISK',
    'RS': 'RSD',
    'BR': 'BRL',
    'MX': 'MXN', //
    'AR': 'ARS',
    'CL': 'CLP',
    'CO': 'COP',
    'PE': 'PEN',
    'UY': 'UYU',
    'GE': 'GEL',
    'AM': 'AMD',
    'KZ': 'KZT',
    'UZ': 'UZS', //
  };
  static const _signs = {
    'INR': '₹', 'USD': r'$', 'GBP': '£', 'EUR': '€', 'JPY': '¥', 'CNY': '¥', 'KRW': '₩', 'VND': '₫', 'THB': '฿', //
    'PHP': '₱', 'ILS': '₪', 'TRY': '₺', 'UAH': '₴', 'NGN': '₦', 'KZT': '₸', 'GEL': '₾', 'BDT': '৳', 'CAD': r'CA$', //
    'AUD': r'A$', 'NZD': r'NZ$', 'SGD': r'S$', 'HKD': r'HK$', 'TWD': r'NT$', 'BRL': r'R$', 'MXN': r'MX$',
  };

  /// Money of which nobody uses the hundredths any more.
  static const _whole = {
    'INR',
    'JPY',
    'KRW',
    'VND',
    'IDR',
    'CLP',
    'COP',
    'HUF',
    'ISK',
    'PKR',
    'NPR',
    'LKR',
    'UGX',
    'TZS',
  };

  /// `INR` as it is shown: `₹`, or the letters when there is no sign for it.
  String get sign => _signs[code] ?? code;

  /// `₹35`, `€4.20`, `PLN 12.00`.
  String say(double v, Amounts a) {
    final n = a.number(v, _whole.contains(code) && v >= 10 ? 0 : 2);
    return sign.length > 2 && !sign.contains(r'$') ? '$sign $n' : '$sign$n';
  }

  @override
  bool operator ==(Object other) => other is Money && other.code == code;
  @override
  int get hashCode => code.hashCode;
}

final moneyProvider = Provider<Money>((ref) {
  final own = ref.watch(setting(moneySetting));
  return own.isNotEmpty ? Money(own) : Money.of(ref.watch(setting(countrySetting)));
});
