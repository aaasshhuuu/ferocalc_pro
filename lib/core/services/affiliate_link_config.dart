import 'dart:convert';
import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'verified_rate_service.dart';

/// Immutable configuration entry describing how a bank FD action CTA resolves.
class AffiliateLinkEntry {
  const AffiliateLinkEntry({
    required this.bankCode,
    required this.applyUrl,
    required this.isAffiliate,
    required this.ctaLabel,
  });

  final String bankCode;
  final String applyUrl;
  final bool isAffiliate;
  final String ctaLabel;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'bankCode': bankCode,
        'applyUrl': applyUrl,
        'isAffiliate': isAffiliate,
        'ctaLabel': ctaLabel,
      };

  /// Parses an entry only when [applyUrl] is a strictly valid `https://` URI.
  static AffiliateLinkEntry? tryFromJson(
    String bankCode,
    Map<String, dynamic> json,
  ) {
    final String? rawUrl = json['applyUrl']?.toString();
    final Uri? parsedUri = AffiliateLinkConfig.parseHttpsUri(rawUrl);
    if (parsedUri == null) {
      return null;
    }

    final bool isAffiliate = json['isAffiliate'] == true;
    final String rawLabel = json['ctaLabel']?.toString().trim() ?? '';
    final String ctaLabel = rawLabel.isNotEmpty
        ? rawLabel
        : (isAffiliate
            ? AffiliateLinkConfig.defaultAffiliateCtaLabel
            : AffiliateLinkConfig.defaultOfficialCtaLabel);

    return AffiliateLinkEntry(
      bankCode: bankCode,
      applyUrl: parsedUri.toString(),
      isAffiliate: isAffiliate,
      ctaLabel: ctaLabel,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AffiliateLinkEntry &&
        other.bankCode == bankCode &&
        other.applyUrl == applyUrl &&
        other.isAffiliate == isAffiliate &&
        other.ctaLabel == ctaLabel;
  }

  @override
  int get hashCode => Object.hash(bankCode, applyUrl, isAffiliate, ctaLabel);
}

/// Config-driven, Google Play policy-safe FD affiliate & official bank link
/// resolver with strict `https://`-only validation, local verified official
/// bank FD fallbacks, and optional remote JSON overrides.
class AffiliateLinkConfig {
  factory AffiliateLinkConfig() => instance;

  AffiliateLinkConfig._internal();

  static final AffiliateLinkConfig instance = AffiliateLinkConfig._internal();

  static const String defaultOfficialCtaLabel = 'Check Official FD Page';
  static const String defaultAffiliateCtaLabel = 'Open FD on Bank Website';
  static const String affiliateDisclosureCaption =
      'Opens partner/bank page. FeroCalc may earn a referral fee at no extra cost to you.';

  static const String _prefsCacheKey = 'ferocalc_affiliate_link_overrides_v1';
  static const String _envConfigUrl = String.fromEnvironment(
    'AFFILIATE_CONFIG_URL',
    defaultValue: '',
  );

  /// Curated official verified bank FD pages keyed by canonical bank code.
  static const Map<String, String> _defaultOfficialFdUrls = <String, String>{
    'UNITY_SFB': 'https://unity.bank.in/personal-banking/deposits/fixed-deposit',
    'IDFC_FIRST':
        'https://www.idfcfirst.bank.in/personal-banking/deposits/fixed-deposit/fd-interest-rates',
    'INDUSIND':
        'https://www.indusind.bank.in/in/en/personal/fixed-deposit-interest-rate.html',
    'HDFC': 'https://www.hdfc.bank.in/fixed-deposit/fd-interest-rate',
    'ICICI':
        'https://www.icicibank.com/personal-banking/deposits/fixed-deposit/fd-interest-rates',
    'AXIS': 'https://www.axis.bank.in/deposits/fixed-deposits/fd-interest-rates',
    'SBI':
        'https://sbi.co.in/web/interest-rates/deposit-rates/retail-domestic-term-deposits',
    'BOB':
        'https://bankofbaroda.bank.in/interest-rate-and-service-charges/deposits-interest-rates/fixed-deposits-callable-and-non-callable-upto-ten-crores',
    'PNB': 'https://www.pnb.bank.in/Interest-Rates-Deposit.html',
    'CANARA':
        'https://www.canarabank.bank.in/term-deposits-rate-of-interest-p.a.',
    'UNION': 'https://www.unionbankofindia.bank.in/en/details/rate-of-interest',
    'KOTAK':
        'https://www.kotak.com/en/personal-banking/deposits/fixed-deposit/fixed-deposit-interest-rates.html',
    'AU_SFB':
        'https://www.au.bank.in/interest-rates/fixed-deposit-interest-rates',
    'INDIAN_BANK': 'https://indianbank.bank.in/en/deposit-rates',
    'CENTRAL_BANK':
        'https://www.centralbank.bank.in/en/interest-rates-on-deposit',
    'UCO': 'https://uco.bank.in/web/guest/interest-rates-on-deposit-schemes',
    'BOI': 'https://bankofindia.co.in',
    'IOB': 'https://iob.in',
    'YES': 'https://yesbank.in',
    'FEDERAL': 'https://federalbank.co.in',
    'IDBI': 'https://idbibank.in',
    'BANDHAN': 'https://bandhanbank.com',
    'RBL': 'https://rblbank.com',
    'UJJIVAN': 'https://ujjivansfb.in',
    'EQUITAS': 'https://equitasbank.com',
    'JANA': 'https://janabank.com',
    'SURYODAY': 'https://suryodaybank.com',
    'ESAF': 'https://esafbank.com',
    'CITI': 'https://citibank.co.in',
    'HSBC': 'https://hsbc.co.in',
    'SC': 'https://sc.com/in',
    'DB': 'https://deutschebank.co.in',
    'DBS': 'https://dbs.com/in',
  };

  /// Alias map normalizing backend short names, slugs, and full bank names
  /// into canonical bank codes.
  static const Map<String, String> _bankCodeAliases = <String, String>{
    'UNITY_SFB': 'UNITY_SFB',
    'UNITY': 'UNITY_SFB',
    'UNITYSFB': 'UNITY_SFB',
    'UNITY_SMALL_FINANCE': 'UNITY_SFB',
    'UNITY_SMALL_FINANCE_BANK': 'UNITY_SFB',
    'IDFC_FIRST': 'IDFC_FIRST',
    'IDFCFIRST': 'IDFC_FIRST',
    'IDFC_FIRST_BANK': 'IDFC_FIRST',
    'IDFC': 'IDFC_FIRST',
    'INDUSIND': 'INDUSIND',
    'INDUSIND_BANK': 'INDUSIND',
    'HDFC': 'HDFC',
    'HDFC_BANK': 'HDFC',
    'ICICI': 'ICICI',
    'ICICI_BANK': 'ICICI',
    'AXIS': 'AXIS',
    'AXIS_BANK': 'AXIS',
    'SBI': 'SBI',
    'STATE_BANK_OF_INDIA': 'SBI',
    'BOB': 'BOB',
    'BANK_OF_BARODA': 'BOB',
    'PNB': 'PNB',
    'PUNJAB_NATIONAL_BANK': 'PNB',
    'CANARA': 'CANARA',
    'CANARA_BANK': 'CANARA',
    'UNION': 'UNION',
    'UNION_BANK': 'UNION',
    'UNION_BANK_OF_INDIA': 'UNION',
    'UBI': 'UNION',
    'KOTAK': 'KOTAK',
    'KOTAK_MAHINDRA': 'KOTAK',
    'KOTAK_MAHINDRA_BANK': 'KOTAK',
    'AU_SFB': 'AU_SFB',
    'AU_SMALL_FINANCE': 'AU_SFB',
    'AU_SMALL_FINANCE_BANK': 'AU_SFB',
    'AU': 'AU_SFB',
    'FINCARE': 'AU_SFB',
    'FINCARE_SFB': 'AU_SFB',
    'FINCARE_SMALL_FINANCE_BANK': 'AU_SFB',
    'INDIAN_BANK': 'INDIAN_BANK',
    'INDIAN': 'INDIAN_BANK',
    'CENTRAL_BANK': 'CENTRAL_BANK',
    'CENTRAL_BANK_OF_INDIA': 'CENTRAL_BANK',
    'CBI': 'CENTRAL_BANK',
    'UCO': 'UCO',
    'UCO_BANK': 'UCO',
    'BOI': 'BOI',
    'BANK_OF_INDIA': 'BOI',
    'IOB': 'IOB',
    'INDIAN_OVERSEAS_BANK': 'IOB',
    'YES': 'YES',
    'YES_BANK': 'YES',
    'FEDERAL': 'FEDERAL',
    'FEDERAL_BANK': 'FEDERAL',
    'IDBI': 'IDBI',
    'IDBI_BANK': 'IDBI',
    'BANDHAN': 'BANDHAN',
    'BANDHAN_BANK': 'BANDHAN',
    'RBL': 'RBL',
    'RBL_BANK': 'RBL',
    'UJJIVAN': 'UJJIVAN',
    'UJJIVAN_SFB': 'UJJIVAN',
    'UJJIVAN_SMALL_FINANCE_BANK': 'UJJIVAN',
    'EQUITAS': 'EQUITAS',
    'EQUITAS_SFB': 'EQUITAS',
    'EQUITAS_SMALL_FINANCE_BANK': 'EQUITAS',
    'JANA': 'JANA',
    'JANA_SFB': 'JANA',
    'JANA_SMALL_FINANCE_BANK': 'JANA',
    'SURYODAY': 'SURYODAY',
    'SURYODAY_SFB': 'SURYODAY',
    'SURYODAY_SMALL_FINANCE_BANK': 'SURYODAY',
    'ESAF': 'ESAF',
    'ESAF_SFB': 'ESAF',
    'ESAF_SMALL_FINANCE_BANK': 'ESAF',
    'CITI': 'CITI',
    'CITIBANK': 'CITI',
    'HSBC': 'HSBC',
    'SC': 'SC',
    'STANDARD_CHARTERED': 'SC',
    'DB': 'DB',
    'DEUTSCHE_BANK': 'DB',
    'DBS': 'DBS',
    'DBS_BANK': 'DBS',
  };

  final Map<String, AffiliateLinkEntry> _remoteOverrides =
      <String, AffiliateLinkEntry>{};

  Dio? _dioOverride;
  Dio _defaultDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 4),
    ),
  );

  static bool get _isFlutterTestEnvironment =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  /// Strictly validates that [rawUrl] is a non-empty `https://` URL with a
  /// valid host and without whitespace or embedded credentials.
  static Uri? parseHttpsUri(String? rawUrl) {
    if (rawUrl == null) return null;
    final String trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    if (RegExp(r'[\s\x00-\x1F\x7F]').hasMatch(trimmed)) return null;

    final Uri? uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    if (uri.scheme.toLowerCase() != 'https') return null;
    if (!uri.hasAuthority || uri.host.trim().isEmpty) return null;
    if (uri.userInfo.isNotEmpty) return null;
    return uri;
  }

  static bool isValidHttpsUrl(String? rawUrl) => parseHttpsUri(rawUrl) != null;

  /// Normalizes a bank code, short name, or full bank name into a canonical
  /// uppercase code (e.g. `'Unity Small Finance Bank'` -> `'UNITY_SFB'`).
  static String normalizeBankCode(String? rawCodeOrName) {
    if (rawCodeOrName == null) return '';
    final String upper = rawCodeOrName
        .trim()
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (upper.isEmpty) return '';
    return _bankCodeAliases[upper] ?? upper;
  }

  /// Resolves the canonical bank code given optional code/name inputs,
  /// preferring recognized aliases in [_defaultOfficialFdUrls] or
  /// [_remoteOverrides].
  String? _resolveCanonicalCode({String? bankCode, String? bankName}) {
    final String normalizedCode = normalizeBankCode(bankCode);
    final String normalizedName = normalizeBankCode(bankName);

    if (normalizedCode.isNotEmpty &&
        (_remoteOverrides.containsKey(normalizedCode) ||
            _defaultOfficialFdUrls.containsKey(normalizedCode))) {
      return normalizedCode;
    }
    if (normalizedName.isNotEmpty &&
        (_remoteOverrides.containsKey(normalizedName) ||
            _defaultOfficialFdUrls.containsKey(normalizedName))) {
      return normalizedName;
    }
    if (normalizedCode.isNotEmpty) return normalizedCode;
    if (normalizedName.isNotEmpty) return normalizedName;
    return null;
  }

  /// Resolves the effective FD action link for a bank.
  ///
  /// Resolution order (all URLs strictly validated for `https://`):
  /// 1. Validated remote JSON override for the bank code (affiliate or custom).
  /// 2. Curated local official verified FD page for the bank code.
  /// 3. Caller-provided [officialFdUrl] if strictly `https://`.
  /// 4. Caller-provided [fallbackWebsiteUrl] if strictly `https://`.
  AffiliateLinkEntry? resolveOrNull({
    String? bankCode,
    String? bankName,
    String? officialFdUrl,
    String? fallbackWebsiteUrl,
  }) {
    final String? canonicalCode = _resolveCanonicalCode(
      bankCode: bankCode,
      bankName: bankName,
    );

    if (canonicalCode != null) {
      final AffiliateLinkEntry? remoteEntry = _remoteOverrides[canonicalCode];
      if (remoteEntry != null && isValidHttpsUrl(remoteEntry.applyUrl)) {
        return remoteEntry;
      }

      final String? defaultUrl = _defaultOfficialFdUrls[canonicalCode];
      if (isValidHttpsUrl(defaultUrl)) {
        return AffiliateLinkEntry(
          bankCode: canonicalCode,
          applyUrl: parseHttpsUri(defaultUrl)!.toString(),
          isAffiliate: false,
          ctaLabel: defaultOfficialCtaLabel,
        );
      }
    }

    final Uri? officialUri = parseHttpsUri(officialFdUrl);
    if (officialUri != null) {
      return AffiliateLinkEntry(
        bankCode: canonicalCode ?? 'BANK',
        applyUrl: officialUri.toString(),
        isAffiliate: false,
        ctaLabel: defaultOfficialCtaLabel,
      );
    }

    final Uri? fallbackUri = parseHttpsUri(fallbackWebsiteUrl);
    if (fallbackUri != null) {
      return AffiliateLinkEntry(
        bankCode: canonicalCode ?? 'BANK',
        applyUrl: fallbackUri.toString(),
        isAffiliate: false,
        ctaLabel: defaultOfficialCtaLabel,
      );
    }

    return null;
  }

  /// Returns an unmodifiable snapshot of the local default official FD links.
  Map<String, AffiliateLinkEntry> get localDefaultEntries {
    return Map<String, AffiliateLinkEntry>.unmodifiable(
      _defaultOfficialFdUrls.map(
        (String code, String url) => MapEntry<String, AffiliateLinkEntry>(
          code,
          AffiliateLinkEntry(
            bankCode: code,
            applyUrl: url,
            isAffiliate: false,
            ctaLabel: defaultOfficialCtaLabel,
          ),
        ),
      ),
    );
  }

  /// Returns an unmodifiable snapshot of currently active remote overrides.
  Map<String, AffiliateLinkEntry> get remoteOverrides =>
      Map<String, AffiliateLinkEntry>.unmodifiable(_remoteOverrides);

  /// Parses and applies remote JSON overrides from a decoded JSON payload.
  ///
  /// Supports `{ "data": { ... } }`, `{ "links": { ... } }`, `{ "banks": { ... } }`,
  /// or a flat `{ "UNITY_SFB": { ... } }` map. Any entry whose `applyUrl` is
  /// missing or not strictly `https://` is rejected so resolution falls back
  /// safely to the bank's official verified FD page.
  int applyRemoteConfigPayload(dynamic decoded) {
    final Map<String, dynamic>? rawMap = _extractBankMap(decoded);
    if (rawMap == null) {
      return 0;
    }

    final Map<String, AffiliateLinkEntry> parsed = <String, AffiliateLinkEntry>{};
    for (final MapEntry<String, dynamic> entry in rawMap.entries) {
      final String code = normalizeBankCode(entry.key);
      if (code.isEmpty || entry.value is! Map) continue;
      final Map<String, dynamic> valueMap = Map<String, dynamic>.from(
        entry.value as Map<dynamic, dynamic>,
      );
      final AffiliateLinkEntry? link = AffiliateLinkEntry.tryFromJson(
        code,
        valueMap,
      );
      if (link != null) {
        parsed[code] = link;
      }
    }

    _remoteOverrides
      ..clear()
      ..addAll(parsed);
    return parsed.length;
  }

  Map<String, dynamic>? _extractBankMap(dynamic decoded) {
    if (decoded is! Map) return null;
    final Map<String, dynamic> map = Map<String, dynamic>.from(decoded);
    for (final String wrapperKey in const <String>['data', 'links', 'banks']) {
      final dynamic nested = map[wrapperKey];
      if (nested is Map) {
        return Map<String, dynamic>.from(nested);
      }
    }
    return map;
  }

  /// Loads previously cached remote overrides from [SharedPreferences].
  Future<void> loadCachedOverrides(SharedPreferences preferences) async {
    final String? cached = preferences.getString(_prefsCacheKey);
    if (cached == null || cached.trim().isEmpty) return;
    try {
      final dynamic decoded = jsonDecode(cached);
      applyRemoteConfigPayload(decoded);
    } catch (_) {
      // Ignore malformed cache and keep local defaults.
    }
  }

  /// Fetches optional remote affiliate overrides from the configured endpoint
  /// (or [VerifiedRateService] backend `/api/config/affiliate-links`).
  ///
  /// Fails silently back to cached/local default official FD links when the
  /// endpoint is unavailable or returns non-200 / invalid JSON.
  Future<bool> refreshFromRemote({
    String? endpointUrl,
    String? baseUrl,
    SharedPreferences? preferences,
  }) async {
    if (_dioOverride == null && _isFlutterTestEnvironment) {
      return false;
    }

    final String targetUrl = (endpointUrl != null && endpointUrl.trim().isNotEmpty)
        ? endpointUrl.trim()
        : (_envConfigUrl.trim().isNotEmpty
            ? _envConfigUrl.trim()
            : VerifiedRateService.buildEndpointUrl(
                'config/affiliate-links',
                baseUrl,
              ));

    if (!isValidHttpsUrl(targetUrl)) {
      return false;
    }

    try {
      final Dio client = _dioOverride ?? _defaultDio;
      final Response<dynamic> response = await client.get<dynamic>(targetUrl);
      if (response.statusCode == 200 && response.data != null) {
        final dynamic payload = response.data is String
            ? jsonDecode(response.data as String)
            : response.data;
        final int appliedCount = applyRemoteConfigPayload(payload);
        if (preferences != null) {
          final Map<String, dynamic> serializable = <String, dynamic>{
            for (final MapEntry<String, AffiliateLinkEntry> e
                in _remoteOverrides.entries)
              e.key: e.value.toJson(),
          };
          await preferences.setString(
            _prefsCacheKey,
            jsonEncode(serializable),
          );
        }
        return appliedCount > 0 || _remoteOverrides.isEmpty;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Launches an [AffiliateLinkEntry] in an external browser after strictly
  /// validating `https://`.
  static Future<bool> launchEntry(
    BuildContext context,
    AffiliateLinkEntry entry, {
    Future<bool> Function(Uri uri)? canLaunchOverride,
    Future<bool> Function(Uri uri, {LaunchMode mode})? launchOverride,
  }) async {
    final Uri? uri = parseHttpsUri(entry.applyUrl);
    if (uri == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Invalid or unavailable bank FD URL'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
      return false;
    }

    try {
      final Future<bool> Function(Uri) checkCanLaunch =
          canLaunchOverride ?? canLaunchUrl;
      final Future<bool> Function(Uri, {LaunchMode mode}) doLaunch =
          launchOverride ??
              (Uri target, {LaunchMode mode = LaunchMode.platformDefault}) =>
                  launchUrl(target, mode: mode);

      bool launched = false;
      try {
        if (await checkCanLaunch(uri)) {
          launched = await doLaunch(uri, mode: LaunchMode.externalApplication);
        }
      } catch (_) {}

      if (!launched) {
        try {
          launched = await doLaunch(uri, mode: LaunchMode.externalApplication);
        } catch (_) {}
      }

      if (!launched && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open bank FD page'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
      return launched;
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error opening link: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
      return false;
    }
  }

  @visibleForTesting
  void setDioForTesting(Dio? dio) {
    _dioOverride = dio;
    if (dio == null) {
      _defaultDio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 4),
        ),
      );
    }
  }

  @visibleForTesting
  void setOverridesForTesting(Map<String, AffiliateLinkEntry> overrides) {
    _remoteOverrides.clear();
    for (final MapEntry<String, AffiliateLinkEntry> e in overrides.entries) {
      final String code = normalizeBankCode(e.key);
      if (code.isEmpty || !isValidHttpsUrl(e.value.applyUrl)) continue;
      _remoteOverrides[code] = AffiliateLinkEntry(
        bankCode: code,
        applyUrl: parseHttpsUri(e.value.applyUrl)!.toString(),
        isAffiliate: e.value.isAffiliate,
        ctaLabel: e.value.ctaLabel.trim().isNotEmpty
            ? e.value.ctaLabel.trim()
            : (e.value.isAffiliate
                ? defaultAffiliateCtaLabel
                : defaultOfficialCtaLabel),
      );
    }
  }

  @visibleForTesting
  void resetForTesting() {
    _remoteOverrides.clear();
    _dioOverride = null;
  }
}
