import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:fincalc_pro/core/models/bank.dart';
import 'package:fincalc_pro/core/models/fd_rate.dart';
import 'package:fincalc_pro/core/models/verified_fd_rate.dart';
import 'package:fincalc_pro/core/services/affiliate_link_config.dart';
import 'package:fincalc_pro/core/services/verified_rate_service.dart';
import 'package:fincalc_pro/core/widgets/verification_detail_sheet.dart';
import 'package:fincalc_pro/core/widgets/verified_rate_badge.dart';
import 'package:fincalc_pro/features/compare/presentation/screens/bank_detail_screen.dart';
import 'package:fincalc_pro/features/compare/presentation/screens/compare_screen.dart';
import 'package:fincalc_pro/features/discovery/presentation/screens/smart_fd_discovery_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel urlLauncherChannel =
      MethodChannel('plugins.flutter.io/url_launcher');
  final List<MethodCall> launcherLog = <MethodCall>[];

  setUp(() {
    AffiliateLinkConfig.instance.resetForTesting();
    VerifiedRateService.setDioForTesting(null);
    launcherLog.clear();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      urlLauncherChannel,
      (MethodCall call) async {
        launcherLog.add(call);
        if (call.method == 'canLaunch') return true;
        if (call.method == 'launch') return true;
        return null;
      },
    );
  });

  tearDown(() {
    AffiliateLinkConfig.instance.resetForTesting();
    VerifiedRateService.setDioForTesting(null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(urlLauncherChannel, null);
  });

  group('AffiliateLinkConfig HTTPS-Only Validation', () {
    test('accepts valid https:// URLs and trims surrounding whitespace', () {
      expect(
        AffiliateLinkConfig.isValidHttpsUrl('https://sbi.co.in/web/rates'),
        isTrue,
      );
      expect(
        AffiliateLinkConfig.isValidHttpsUrl(
          '  https://www.hdfc.bank.in/fixed-deposit/fd-interest-rate?src=app  ',
        ),
        isTrue,
      );
      expect(
        AffiliateLinkConfig.parseHttpsUri('https://unity.bank.in/fd')?.host,
        'unity.bank.in',
      );
    });

    test('strictly rejects http://, non-http schemes, empty, and malformed URLs', () {
      expect(AffiliateLinkConfig.isValidHttpsUrl('http://sbi.co.in'), isFalse);
      expect(AffiliateLinkConfig.isValidHttpsUrl('HTTP://hdfcbank.com'), isFalse);
      expect(
        AffiliateLinkConfig.isValidHttpsUrl('javascript:alert(1)'),
        isFalse,
      );
      expect(
        AffiliateLinkConfig.isValidHttpsUrl('data:text/html,<script></script>'),
        isFalse,
      );
      expect(
        AffiliateLinkConfig.isValidHttpsUrl('file:///etc/passwd'),
        isFalse,
      );
      expect(AffiliateLinkConfig.isValidHttpsUrl('sbi.co.in'), isFalse);
      expect(AffiliateLinkConfig.isValidHttpsUrl('https://'), isFalse);
      expect(
        AffiliateLinkConfig.isValidHttpsUrl('https://user:pass@sbi.co.in'),
        isFalse,
      );
      expect(
        AffiliateLinkConfig.isValidHttpsUrl('https://sbi.co.in/bad path'),
        isFalse,
      );
      expect(AffiliateLinkConfig.isValidHttpsUrl(''), isFalse);
      expect(AffiliateLinkConfig.isValidHttpsUrl('   '), isFalse);
      expect(AffiliateLinkConfig.isValidHttpsUrl(null), isFalse);
    });
  });

  group('AffiliateLinkConfig Resolution & Remote Override', () {
    test('resolves all core bank codes to official verified https FD pages by default', () {
      const List<String> requiredCodes = <String>[
        'UNITY_SFB',
        'IDFC_FIRST',
        'INDUSIND',
        'HDFC',
        'ICICI',
        'AXIS',
        'SBI',
        'BOB',
        'PNB',
        'CANARA',
        'UNION',
      ];

      for (final String code in requiredCodes) {
        final AffiliateLinkEntry? entry =
            AffiliateLinkConfig.instance.resolveOrNull(bankCode: code);
        expect(entry, isNotNull, reason: 'Missing default mapping for $code');
        expect(entry!.bankCode, code);
        expect(entry.isAffiliate, isFalse);
        expect(entry.ctaLabel, AffiliateLinkConfig.defaultOfficialCtaLabel);
        expect(entry.applyUrl.startsWith('https://'), isTrue);
      }

      // Verify alias normalization from full names and short codes
      expect(
        AffiliateLinkConfig.instance
            .resolveOrNull(bankName: 'Unity Small Finance Bank')
            ?.bankCode,
        'UNITY_SFB',
      );
      expect(
        AffiliateLinkConfig.instance
            .resolveOrNull(bankName: 'Union Bank of India')
            ?.bankCode,
        'UNION',
      );
      expect(
        AffiliateLinkConfig.instance.resolveOrNull(bankCode: 'UBI')?.bankCode,
        'UNION',
      );
      expect(
        AffiliateLinkConfig.instance
            .resolveOrNull(bankName: 'State Bank of India')
            ?.bankCode,
        'SBI',
      );
    });

    test('applies valid https affiliate override and sets disclosure flag', () {
      final int applied = AffiliateLinkConfig.instance.applyRemoteConfigPayload(
        <String, dynamic>{
          'status': 'ok',
          'data': <String, dynamic>{
            'UNITY_SFB': <String, dynamic>{
              'applyUrl': 'https://partners.ferocalc.app/unity-fd?ref=v130',
              'isAffiliate': true,
              'ctaLabel': 'Open FD on Bank Website',
            },
            'IDFC_FIRST': <String, dynamic>{
              'applyUrl': 'https://partners.ferocalc.app/idfc-fd',
              'isAffiliate': true,
            },
          },
        },
      );

      expect(applied, 2);

      final AffiliateLinkEntry? unity = AffiliateLinkConfig.instance
          .resolveOrNull(bankCode: 'UNITY_SFB');
      expect(unity, isNotNull);
      expect(
        unity!.applyUrl,
        'https://partners.ferocalc.app/unity-fd?ref=v130',
      );
      expect(unity.isAffiliate, isTrue);
      expect(unity.ctaLabel, 'Open FD on Bank Website');

      // Empty ctaLabel defaults to Open FD on Bank Website when isAffiliate=true
      final AffiliateLinkEntry? idfc = AffiliateLinkConfig.instance
          .resolveOrNull(bankCode: 'IDFC_FIRST');
      expect(idfc, isNotNull);
      expect(idfc!.isAffiliate, isTrue);
      expect(idfc.ctaLabel, AffiliateLinkConfig.defaultAffiliateCtaLabel);

      // Unconfigured bank still resolves safely to official page with isAffiliate=false
      final AffiliateLinkEntry? sbi =
          AffiliateLinkConfig.instance.resolveOrNull(bankCode: 'SBI');
      expect(sbi, isNotNull);
      expect(sbi!.isAffiliate, isFalse);
      expect(sbi.ctaLabel, AffiliateLinkConfig.defaultOfficialCtaLabel);
    });

    test('rejects insecure http:// or malformed remote overrides and falls back to official FD page', () {
      final int applied = AffiliateLinkConfig.instance.applyRemoteConfigPayload(
        <String, dynamic>{
          'SBI': <String, dynamic>{
            'applyUrl': 'http://insecure-partner.example.com/sbi',
            'isAffiliate': true,
            'ctaLabel': 'Open FD on Bank Website',
          },
          'HDFC': <String, dynamic>{
            'applyUrl': 'javascript:alert(1)',
            'isAffiliate': true,
          },
          'ICICI': <String, dynamic>{
            'applyUrl': 'https://partners.ferocalc.app/icici-fd',
            'isAffiliate': true,
            'ctaLabel': 'Open FD on Bank Website',
          },
        },
      );

      expect(applied, 1);

      final AffiliateLinkEntry? sbi =
          AffiliateLinkConfig.instance.resolveOrNull(bankCode: 'SBI');
      expect(sbi, isNotNull);
      expect(sbi!.isAffiliate, isFalse);
      expect(sbi.applyUrl.startsWith('https://sbi.co.in'), isTrue);
      expect(sbi.ctaLabel, AffiliateLinkConfig.defaultOfficialCtaLabel);

      final AffiliateLinkEntry? hdfc =
          AffiliateLinkConfig.instance.resolveOrNull(bankCode: 'HDFC');
      expect(hdfc, isNotNull);
      expect(hdfc!.isAffiliate, isFalse);
      expect(hdfc.applyUrl.startsWith('https://www.hdfc.bank.in'), isTrue);

      final AffiliateLinkEntry? icici =
          AffiliateLinkConfig.instance.resolveOrNull(bankCode: 'ICICI');
      expect(icici, isNotNull);
      expect(icici!.isAffiliate, isTrue);
      expect(icici.applyUrl, 'https://partners.ferocalc.app/icici-fd');
    });

    test('rejects insecure caller fallback URLs for unknown banks and accepts valid https fallback', () {
      expect(
        AffiliateLinkConfig.instance.resolveOrNull(
          bankCode: 'UNKNOWN_BANK',
          officialFdUrl: 'http://unknownbank.in/fd',
          fallbackWebsiteUrl: 'http://unknownbank.in',
        ),
        isNull,
      );

      final AffiliateLinkEntry? validUnknown =
          AffiliateLinkConfig.instance.resolveOrNull(
        bankCode: 'UNKNOWN_BANK',
        officialFdUrl: 'https://unknownbank.in/fd',
      );
      expect(validUnknown, isNotNull);
      expect(validUnknown!.isAffiliate, isFalse);
      expect(validUnknown.applyUrl, 'https://unknownbank.in/fd');
    });

    test('refreshFromRemote fetches remote JSON, caches to SharedPreferences, and handles 404 safely', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();

      bool return404 = false;
      final Dio mockDio = Dio();
      mockDio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (RequestOptions options, RequestInterceptorHandler handler) {
            if (return404) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  response: Response<dynamic>(
                    requestOptions: options,
                    statusCode: 404,
                  ),
                ),
              );
              return;
            }
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: <String, dynamic>{
                  'status': 'ok',
                  'data': <String, dynamic>{
                    'INDUSIND': <String, dynamic>{
                      'applyUrl': 'https://partners.ferocalc.app/indusind',
                      'isAffiliate': true,
                      'ctaLabel': 'Open FD on Bank Website',
                    },
                  },
                },
              ),
            );
          },
        ),
      );

      AffiliateLinkConfig.instance.setDioForTesting(mockDio);

      final bool ok = await AffiliateLinkConfig.instance.refreshFromRemote(
        endpointUrl: 'https://backend-ten-livid-14.vercel.app/api/config/affiliate-links',
        preferences: prefs,
      );
      expect(ok, isTrue);

      final AffiliateLinkEntry? indus =
          AffiliateLinkConfig.instance.resolveOrNull(bankCode: 'INDUSIND');
      expect(indus, isNotNull);
      expect(indus!.isAffiliate, isTrue);
      expect(indus.applyUrl, 'https://partners.ferocalc.app/indusind');

      // Simulate fresh launch loading from cached SharedPreferences while remote returns 404
      AffiliateLinkConfig.instance.resetForTesting();
      await AffiliateLinkConfig.instance.loadCachedOverrides(prefs);
      return404 = true;
      AffiliateLinkConfig.instance.setDioForTesting(mockDio);
      final bool failedRefresh =
          await AffiliateLinkConfig.instance.refreshFromRemote(
        endpointUrl: 'https://backend-ten-livid-14.vercel.app/api/config/affiliate-links',
        preferences: prefs,
      );
      expect(failedRefresh, isFalse);

      final AffiliateLinkEntry? cachedIndus =
          AffiliateLinkConfig.instance.resolveOrNull(bankCode: 'INDUSIND');
      expect(cachedIndus, isNotNull);
      expect(cachedIndus!.isAffiliate, isTrue);
      expect(cachedIndus.applyUrl, 'https://partners.ferocalc.app/indusind');
    });

    test('loadCachedOverrides safely ignores corrupted JSON', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'ferocalc_affiliate_link_overrides_v1': jsonEncode('not-a-map'),
      });
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await AffiliateLinkConfig.instance.loadCachedOverrides(prefs);
      expect(AffiliateLinkConfig.instance.remoteOverrides, isEmpty);
      expect(
        AffiliateLinkConfig.instance
            .resolveOrNull(bankCode: 'SBI')
            ?.isAffiliate,
        isFalse,
      );
    });

    test('refreshFromRemote cleanly handles default 200 empty links envelope from backend', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();

      AffiliateLinkConfig.instance.setOverridesForTesting(
        <String, AffiliateLinkEntry>{
          'SBI': const AffiliateLinkEntry(
            bankCode: 'SBI',
            applyUrl: 'https://partners.ferocalc.app/sbi',
            isAffiliate: true,
            ctaLabel: 'Open FD on Bank Website',
          ),
        },
      );

      final Dio mockDio = Dio();
      mockDio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (RequestOptions options, RequestInterceptorHandler handler) {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: <String, dynamic>{
                  'version': 1,
                  'updatedAt': '2026-12-28T12:00:00.000Z',
                  'links': <String, dynamic>{},
                },
              ),
            );
          },
        ),
      );
      AffiliateLinkConfig.instance.setDioForTesting(mockDio);

      final bool ok = await AffiliateLinkConfig.instance.refreshFromRemote(
        endpointUrl: 'https://backend-ten-livid-14.vercel.app/api/config/affiliate-links',
        preferences: prefs,
      );
      expect(ok, isTrue);
      expect(AffiliateLinkConfig.instance.remoteOverrides, isEmpty);
      final AffiliateLinkEntry? sbi =
          AffiliateLinkConfig.instance.resolveOrNull(bankCode: 'SBI');
      expect(sbi, isNotNull);
      expect(sbi!.isAffiliate, isFalse);
      expect(sbi.ctaLabel, AffiliateLinkConfig.defaultOfficialCtaLabel);
    });
  });

  group('FD CTA & Affiliate Disclosure UI Widget Tests', () {
    testWidgets('BankDetailScreen renders CTA above the fold before rate tables and toggles disclosure only on isAffiliate', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // Official fallback state — visible above the fold WITHOUT scrolling
      await tester.pumpWidget(
        const MaterialApp(
          home: BankDetailScreen(bankName: 'State Bank of India'),
        ),
      );
      await tester.pumpAndSettle();

      final Finder officialBtn = find.byKey(const ValueKey('fd_apply_cta_SBI'));
      expect(officialBtn, findsOneWidget);
      expect(tester.getBottomRight(officialBtn).dy, lessThanOrEqualTo(640.0));

      final Finder headerBadge = find.text('Public Sector Bank');
      expect(headerBadge, findsOneWidget);
      expect(
        tester.getTopLeft(officialBtn).dy,
        greaterThanOrEqualTo(tester.getBottomRight(headerBadge).dy),
      );

      final Finder rateTableHeader = find.text('FD Rates — Regular');
      await tester.scrollUntilVisible(
        rateTableHeader,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(rateTableHeader, findsOneWidget);

      // Scroll back to top and tap above-the-fold CTA
      await tester.scrollUntilVisible(
        officialBtn,
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Check Official FD Page'), findsOneWidget);
      expect(
        find.text(AffiliateLinkConfig.affiliateDisclosureCaption),
        findsNothing,
      );

      await tester.tap(officialBtn);
      await tester.pumpAndSettle();
      final MethodCall launchCall =
          launcherLog.firstWhere((MethodCall c) => c.method == 'launch');
      expect(
        launchCall.arguments['url'],
        'https://sbi.co.in/web/interest-rates/deposit-rates/retail-domestic-term-deposits',
      );
      expect(launchCall.arguments['useWebView'], isFalse);

      // Partner/Affiliate override state — visible above the fold with disclosure
      launcherLog.clear();
      AffiliateLinkConfig.instance.setOverridesForTesting(
        <String, AffiliateLinkEntry>{
          'SBI': const AffiliateLinkEntry(
            bankCode: 'SBI',
            applyUrl: 'https://partners.ferocalc.app/sbi-fd',
            isAffiliate: true,
            ctaLabel: 'Open FD on Bank Website',
          ),
        },
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: BankDetailScreen(
            key: ValueKey('sbi_affiliate_test'),
            bankName: 'State Bank of India',
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Finder affiliateBtn =
          find.byKey(const ValueKey('fd_apply_cta_SBI'));
      expect(affiliateBtn, findsOneWidget);
      expect(tester.getBottomRight(affiliateBtn).dy, lessThanOrEqualTo(640.0));
      expect(find.text('Open FD on Bank Website'), findsOneWidget);
      expect(
        find.text(AffiliateLinkConfig.affiliateDisclosureCaption),
        findsOneWidget,
      );

      await tester.tap(affiliateBtn);
      await tester.pumpAndSettle();
      final MethodCall partnerCall =
          launcherLog.firstWhere((MethodCall c) => c.method == 'launch');
      expect(
        partnerCall.arguments['url'],
        'https://partners.ferocalc.app/sbi-fd',
      );
      expect(partnerCall.arguments['useWebView'], isFalse);
    });

    testWidgets('VerifiedRateBadge preserves non-tappable default and opens VerificationDetailSheet when rate/onTap is provided', (WidgetTester tester) async {
      final SemanticsHandle semanticsHandle = tester.ensureSemantics();
      try {
        bool callbackCalled = false;
        final VerifiedFdRate calRate = VerifiedFdRate(
          id: 'hdfc-cal-1',
          bankId: 'uuid-hdfc',
          bankName: 'HDFC Bank',
          bankShortName: 'HDFC',
          bankSourceDomain: 'hdfc.bank.in',
          customerType: VerifiedCustomerType.regular,
          tenureDomain: TenureDomain.calendar,
          sourceTenureText: '1 Year to < 2 Years',
          minYears: 1,
          maxYears: 2,
          minDeposit: 5000,
          interestRate: 7.10,
          isCallable: true,
          compoundingFrequency: CompoundingFrequency.quarterly,
          effectiveFrom: DateTime.utc(2026, 11, 27),
          sourceUrl: 'https://www.hdfc.bank.in/fixed-deposit/fd-interest-rate',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: <Widget>[
                  const VerifiedRateBadge(key: ValueKey('badge_plain')),
                  VerifiedRateBadge(
                    key: const ValueKey('badge_callback'),
                    onTap: () => callbackCalled = true,
                  ),
                  VerifiedRateBadge(
                    key: const ValueKey('badge_with_rate'),
                    rate: calRate,
                    bankName: 'HDFC Bank',
                    bankCode: 'HDFC',
                  ),
                ],
              ),
            ),
          ),
        );

        // Plain badge without callback/rate has no InkWell and is not a button
        final Finder plainBadge = find.byKey(const ValueKey('badge_plain'));
        expect(
          find.descendant(of: plainBadge, matching: find.byType(InkWell)),
          findsNothing,
        );
        expect(
          tester.getSemantics(plainBadge).flagsCollection.isButton,
          isFalse,
        );

        // Callback badge triggers callback
        await tester.tap(find.byKey(const ValueKey('badge_callback')));
        await tester.pump();
        expect(callbackCalled, isTrue);

        // Rate-bound badge opens VerificationDetailSheet with calendar tenure & CTA
        await tester.tap(find.byKey(const ValueKey('badge_with_rate')));
        await tester.pumpAndSettle();

        expect(find.text('Rate Verification Details'), findsOneWidget);
        expect(find.text('7.10% p.a.'), findsOneWidget);
        expect(find.text('1 Year to < 2 Years'), findsOneWidget);
        expect(find.byKey(const ValueKey('fd_apply_cta_HDFC')), findsOneWidget);
        expect(find.text('Check Official FD Page'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('fd_affiliate_disclosure_HDFC')),
          findsNothing,
        );
      } finally {
        semanticsHandle.dispose();
      }
    });

    testWidgets('CompareScreen Verified cards & BankDetailScreen open VerificationDetailSheet with FdApplyCtaButton when VerifiedRateBadge is tapped', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final Dio mockDio = Dio();
      mockDio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (RequestOptions options, RequestInterceptorHandler handler) {
            if (options.path.endsWith('/verified-rates/banks')) {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 200,
                  data: <String, dynamic>{
                    'status': 'ok',
                    'data': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'id': 'uuid-unity',
                        'name': 'Unity Small Finance Bank',
                        'short_name': 'UNITY_SFB',
                        'type': 'SMALL_FINANCE',
                        'official_website': 'https://unity.bank.in',
                      },
                    ],
                  },
                ),
              );
              return;
            }
            if (options.path.contains('/verified-rates/history/')) {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 200,
                  data: <String, dynamic>{
                    'status': 'ok',
                    'data': <dynamic>[],
                    'meta': <String, dynamic>{'hasHistoricalChanges': false},
                  },
                ),
              );
              return;
            }
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: <String, dynamic>{
                  'status': 'ok',
                  'data': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'id': 'u-reg-1',
                      'bank_id': 'uuid-unity',
                      'bank_name': 'Unity Small Finance Bank',
                      'bank_short_name': 'UNITY_SFB',
                      'bank_source_domain': 'unity.bank.in',
                      'customer_type': 'REGULAR',
                      'tenure_domain': 'DAYS',
                      'min_tenure_days': 365,
                      'max_tenure_days': 730,
                      'min_deposit': 1000,
                      'interest_rate': 7.80,
                      'is_callable': true,
                      'compounding_frequency': 'QUARTERLY',
                      'effective_from': '2026-11-01T00:00:00Z',
                      'verified_at': '2026-11-27T10:00:00Z',
                      'source_url': 'https://unity.bank.in/personal-banking/deposits/fixed-deposit',
                    },
                    <String, dynamic>{
                      'id': 'u-sr-1',
                      'bank_id': 'uuid-unity',
                      'bank_name': 'Unity Small Finance Bank',
                      'bank_short_name': 'UNITY_SFB',
                      'bank_source_domain': 'unity.bank.in',
                      'customer_type': 'SENIOR_CITIZEN',
                      'tenure_domain': 'DAYS',
                      'min_tenure_days': 501,
                      'max_tenure_days': 501,
                      'min_deposit': 1000,
                      'interest_rate': 8.30,
                      'is_callable': true,
                      'compounding_frequency': 'QUARTERLY',
                      'effective_from': '2026-11-01T00:00:00Z',
                      'verified_at': '2026-11-27T10:00:00Z',
                      'source_url': 'https://unity.bank.in/personal-banking/deposits/fixed-deposit',
                    },
                  ],
                  'meta': <String, dynamic>{'source': 'verified'},
                },
              ),
            );
          },
        ),
      );
      VerifiedRateService.setDioForTesting(mockDio);

      // 1. CompareScreen: tapping VerifiedRateBadge on Unity card opens sheet
      await tester.pumpWidget(const MaterialApp(home: CompareScreen()));
      await tester.pumpAndSettle();

      final Finder compareCardBadge =
          find.byKey(const ValueKey('verified_rate_badge_uuid-unity'));
      expect(compareCardBadge, findsOneWidget);
      await tester.tap(compareCardBadge);
      await tester.pumpAndSettle();

      expect(find.byType(CompareScreen), findsOneWidget);
      expect(find.text('Rate Verification Details'), findsOneWidget);
      expect(find.text('8.30% p.a.'), findsWidgets);
      expect(find.byKey(const ValueKey('fd_apply_cta_UNITY_SFB')), findsOneWidget);
      expect(find.text('Check Official FD Page'), findsOneWidget);

      // Close sheet
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // 2. BankDetailScreen (Verified mode): CTA above the fold & tappable badge
      await tester.pumpWidget(
        const MaterialApp(
          home: BankDetailScreen(
            bankName: 'Unity Small Finance Bank',
            bankId: 'uuid-unity',
            bank: Bank(
              id: 'uuid-unity',
              name: 'Unity Small Finance Bank',
              shortName: 'UNITY_SFB',
              type: BankType.smallFinance,
              officialWebsite: 'https://unity.bank.in',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Finder detailCta =
          find.byKey(const ValueKey('fd_apply_cta_UNITY_SFB'));
      final Finder verifiedHeading = find.text('Verified FD Rates');
      expect(detailCta, findsOneWidget);
      expect(verifiedHeading, findsOneWidget);
      expect(tester.getBottomRight(detailCta).dy, lessThanOrEqualTo(915.0));
      expect(
        tester.getTopLeft(detailCta).dy,
        lessThan(tester.getTopLeft(verifiedHeading).dy),
      );

      final Finder detailBadge =
          find.byKey(const ValueKey('bank_detail_verified_badge'));
      expect(detailBadge, findsOneWidget);
      await tester.tap(detailBadge);
      await tester.pumpAndSettle();

      expect(find.text('Rate Verification Details'), findsOneWidget);
      expect(find.byKey(const ValueKey('fd_apply_cta_UNITY_SFB')), findsNWidgets(2));
    });

    testWidgets('VerificationDetailSheet displays CTA and conditional affiliate disclosure', (WidgetTester tester) async {
      AffiliateLinkConfig.instance.setOverridesForTesting(
        <String, AffiliateLinkEntry>{
          'UNITY_SFB': const AffiliateLinkEntry(
            bankCode: 'UNITY_SFB',
            applyUrl: 'https://partners.ferocalc.app/unity-fd',
            isAffiliate: true,
            ctaLabel: 'Open FD on Bank Website',
          ),
        },
      );

      const FdRate rate = FdRate(
        rateId: 'r-unity-1',
        bankId: 'unity_sfb',
        customerType: CustomerType.regular,
        minTenureDays: 365,
        maxTenureDays: 730,
        minDeposit: 1000,
        interestRate: 8.50,
        verificationStatus: VerificationStatus.verified,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) {
                return ElevatedButton(
                  onPressed: () => VerificationDetailSheet.show(
                    context,
                    rate,
                    bankName: 'Unity SFB',
                  ),
                  child: const Text('Open Sheet'),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Sheet'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('fd_apply_cta_UNITY_SFB')),
        findsOneWidget,
      );
      expect(find.text('Open FD on Bank Website'), findsOneWidget);
      expect(
        find.text(AffiliateLinkConfig.affiliateDisclosureCaption),
        findsOneWidget,
      );
    });

    testWidgets('SmartFdDiscoveryScreen result cards show CTA button and inline disclosure only when isAffiliate is true', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final Dio mockDio = Dio();
      mockDio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (RequestOptions options, RequestInterceptorHandler handler) {
            if (options.path.contains('verified-rates/banks')) {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 200,
                  data: <String, dynamic>{
                    'status': 'ok',
                    'data': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'id': 'b-unity',
                        'name': 'Unity Small Finance Bank',
                        'short_name': 'UNITY_SFB',
                        'type': 'SMALL_FINANCE',
                        'official_website': 'https://unity.bank.in',
                      },
                      <String, dynamic>{
                        'id': 'b-sbi',
                        'name': 'State Bank of India',
                        'short_name': 'SBI',
                        'type': 'PUBLIC',
                        'official_website': 'https://sbi.co.in',
                      },
                    ],
                  },
                ),
              );
            } else {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 200,
                  data: <String, dynamic>{
                    'status': 'ok',
                    'data': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'id': 'r-unity',
                        'bank_id': 'b-unity',
                        'bank_name': 'Unity Small Finance Bank',
                        'bank_short_name': 'UNITY_SFB',
                        'customer_type': 'REGULAR',
                        'tenure_domain': 'DAYS',
                        'min_tenure_days': 365,
                        'max_tenure_days': 730,
                        'min_deposit': 1000,
                        'interest_rate': 8.50,
                        'is_callable': true,
                        'compounding_frequency': 'QUARTERLY',
                        'effective_from': '2026-01-01T00:00:00.000Z',
                        'source_url': 'https://unity.bank.in/fd',
                      },
                      <String, dynamic>{
                        'id': 'r-sbi',
                        'bank_id': 'b-sbi',
                        'bank_name': 'State Bank of India',
                        'bank_short_name': 'SBI',
                        'customer_type': 'REGULAR',
                        'tenure_domain': 'DAYS',
                        'min_tenure_days': 365,
                        'max_tenure_days': 730,
                        'min_deposit': 1000,
                        'interest_rate': 6.80,
                        'is_callable': true,
                        'compounding_frequency': 'QUARTERLY',
                        'effective_from': '2026-01-01T00:00:00.000Z',
                        'source_url': 'https://sbi.co.in/fd',
                      },
                    ],
                    'meta': <String, dynamic>{'source': 'verified'},
                  },
                ),
              );
            }
          },
        ),
      );
      VerifiedRateService.setDioForTesting(mockDio);

      AffiliateLinkConfig.instance.setOverridesForTesting(
        <String, AffiliateLinkEntry>{
          'UNITY_SFB': const AffiliateLinkEntry(
            bankCode: 'UNITY_SFB',
            applyUrl: 'https://partners.ferocalc.app/unity-fd',
            isAffiliate: true,
            ctaLabel: 'Open FD on Bank Website',
          ),
        },
      );

      await tester.pumpWidget(const MaterialApp(home: SmartFdDiscoveryScreen()));
      await tester.pumpAndSettle();

      // Unity card shows affiliate CTA + disclosure
      final Finder unityCta =
          find.byKey(const ValueKey('fd_apply_cta_UNITY_SFB'));
      await tester.scrollUntilVisible(
        unityCta,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(unityCta, findsOneWidget);
      expect(find.text('Open FD on Bank Website'), findsOneWidget);
      expect(
        find.text(AffiliateLinkConfig.affiliateDisclosureCaption),
        findsOneWidget,
      );

      await tester.tap(unityCta);
      await tester.pumpAndSettle();
      final MethodCall launchCall =
          launcherLog.firstWhere((MethodCall c) => c.method == 'launch');
      expect(
        launchCall.arguments['url'],
        'https://partners.ferocalc.app/unity-fd',
      );
      expect(launchCall.arguments['useWebView'], isFalse);

      // Scroll further to SBI card (official fallback, no disclosure)
      final Finder sbiCta = find.byKey(const ValueKey('fd_apply_cta_SBI'));
      await tester.scrollUntilVisible(
        sbiCta,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(sbiCta, findsOneWidget);
      expect(find.text('Check Official FD Page'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('fd_affiliate_disclosure_SBI')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
