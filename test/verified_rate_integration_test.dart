import 'package:dio/dio.dart';
import 'package:fincalc_pro/config/routes/app_router.dart';
import 'package:fincalc_pro/core/data/bank_rate_repository.dart';
import 'package:fincalc_pro/core/models/bank.dart';
import 'package:fincalc_pro/core/models/fd_rate.dart';
import 'package:fincalc_pro/core/models/verified_fd_rate.dart';
import 'package:fincalc_pro/core/services/verified_rate_service.dart';
import 'package:fincalc_pro/core/widgets/fd_rate_card.dart';
import 'package:fincalc_pro/core/widgets/verified_rate_badge.dart';
import 'package:fincalc_pro/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:fincalc_pro/features/compare/presentation/screens/bank_detail_screen.dart';
import 'package:fincalc_pro/features/compare/presentation/screens/compare_screen.dart';
import 'package:fincalc_pro/features/theme/bloc/theme_bloc.dart';
import 'package:fincalc_pro/injection_container.dart' as di;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _buildTestApp({required Widget child}) {
  return MultiBlocProvider(
    providers: [
      BlocProvider<ThemeBloc>(create: (_) => di.sl<ThemeBloc>()),
      BlocProvider<AuthBloc>(create: (_) => di.sl<AuthBloc>()),
    ],
    child: MaterialApp(
      home: child,
    ),
  );
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await di.init();
  });

  group('VerifiedFdRate Model Extensions & Converter Tests', () {
    test('toFdRate converts VerifiedFdRate to FdRate preserving verified provenance', () {
      final verifiedRate = VerifiedFdRate(
        id: 'sbi-verified-01',
        bankId: 'bank-sbi',
        bankName: 'State Bank of India',
        bankShortName: 'SBI',
        bankSourceDomain: 'sbi.co.in',
        customerType: VerifiedCustomerType.regular,
        minTenureDays: 365,
        maxTenureDays: 730,
        minDeposit: 1000,
        maxDeposit: 10000000,
        interestRate: 6.80,
        isCallable: true,
        compoundingFrequency: CompoundingFrequency.quarterly,
        effectiveFrom: DateTime(2026, 9, 6),
        sourceUrl: 'https://sbi.co.in/web/interest-rates/deposit-rates',
        verifiedAt: DateTime(2026, 9, 6, 12, 0),
      );

      final fdRate = verifiedRate.toFdRate();
      expect(fdRate.rateId, 'sbi-verified-01');
      expect(fdRate.bankId, 'bank-sbi');
      expect(fdRate.customerType, CustomerType.regular);
      expect(fdRate.minTenureDays, 365);
      expect(fdRate.maxTenureDays, 730);
      expect(fdRate.interestRate, 6.80);
      expect(fdRate.verificationStatus, VerificationStatus.verified);
      expect(fdRate.verifiedAt, DateTime(2026, 9, 6, 12, 0));
      expect(fdRate.sourceUrl, 'https://sbi.co.in/web/interest-rates/deposit-rates');
      expect(fdRate.sourceName, 'Official sbi.co.in');
      expect(fdRate.prematureWithdrawalAllowed, isTrue);

      final bank = verifiedRate.toBank();
      expect(bank.id, 'bank-sbi');
      expect(bank.name, 'State Bank of India');
      expect(bank.shortName, 'SBI');
      expect(bank.status, BankStatus.active);
      expect(bank.officialWebsite, 'https://sbi.co.in/web/interest-rates/deposit-rates');
    });

    test('toFdRate correctly maps senior citizen customer type', () {
      final verifiedRate = VerifiedFdRate(
        id: 'icici-verified-senior',
        bankId: 'bank-icici',
        bankName: 'ICICI Bank',
        bankShortName: 'ICICI',
        customerType: VerifiedCustomerType.seniorCitizen,
        minTenureDays: 365,
        maxTenureDays: 365,
        minDeposit: 10000,
        interestRate: 7.25,
        isCallable: false,
        compoundingFrequency: CompoundingFrequency.quarterly,
        effectiveFrom: DateTime(2026, 9, 8),
      );

      final fdRate = verifiedRate.toFdRate();
      expect(fdRate.customerType, CustomerType.seniorCitizen);
      expect(fdRate.prematureWithdrawalAllowed, isFalse);
      expect(fdRate.productType, FdProductType.nonCallable);
    });

    test('fromJson is resilient against integer vs num types and null strings', () {
      final json = {
        'id': 'rate-dyn-01',
        'bank_id': 'bank-hdfc',
        'bank_name': 'HDFC Bank',
        'bank_short_name': 'HDFC',
        'customer_type': 'REGULAR',
        'min_tenure_days': 365.0, // double in json
        'max_tenure_days': 730,
        'min_deposit': 5000,
        'interest_rate': 7.1,
        'is_callable': true,
        'compounding_frequency': 'QUARTERLY',
        'effective_from': '2026-09-01T00:00:00Z',
      };

      final rate = VerifiedFdRate.fromJson(json);
      expect(rate.minTenureDays, 365);
      expect(rate.maxTenureDays, 730);
      expect(rate.effectiveFrom.year, 2026);
    });
  });

  group('BankRateRepository Flexible Lookup Tests', () {
    test('getBankById matches by ID, shortName, and full name (case-insensitive)', () {
      // Lookup by ID
      final sbiById = BankRateRepository.getBankById('state_bank_of_india');
      expect(sbiById, isNotNull);
      expect(sbiById!.shortName, 'SBI');

      // Lookup by short name lowercase
      final sbiByShort = BankRateRepository.getBankById('sbi');
      expect(sbiByShort, isNotNull);
      expect(sbiByShort!.name, 'State Bank of India');

      // Lookup by short name uppercase
      final sbiByUpper = BankRateRepository.getBankById('SBI');
      expect(sbiByUpper, isNotNull);
      expect(sbiByUpper!.name, 'State Bank of India');

      // Lookup with bank- prefix
      final sbiWithPrefix = BankRateRepository.getBankById('bank-sbi');
      expect(sbiWithPrefix, isNotNull);
      expect(sbiWithPrefix!.shortName, 'SBI');

      // Lookup ICICI
      final icici = BankRateRepository.getBankById('icici');
      expect(icici, isNotNull);
      expect(icici!.name, 'ICICI Bank');

      // Lookup HDFC
      final hdfc = BankRateRepository.getBankById('hdfc');
      expect(hdfc, isNotNull);
      expect(hdfc!.name, 'HDFC Bank');
    });

    test('getBankById redirects Fincare queries to AU SFB', () {
      final fincare = BankRateRepository.getBankById('fincare');
      expect(fincare, isNotNull);
      expect(fincare!.id, 'au_sfb');
      expect(fincare.shortName, 'AU');
      expect(fincare.name, 'AU SFB');
    });
  });

  group('CompareScreen Source Partition Tests', () {
    testWidgets('renders source switcher and defaults to verified official rates, switching to reference shows FdRateCard', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(_buildTestApp(child: const CompareScreen()));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      // Both segments rendered
      expect(find.byKey(const ValueKey('compare_source_unverified')), findsOneWidget);
      expect(find.byKey(const ValueKey('compare_source_verified')), findsOneWidget);

      // Default view is Verified Rates (Trust Center + VerifiedRateBadge rendered)
      expect(find.text('Trust Center'), findsOneWidget);
      expect(find.byType(VerifiedRateBadge), findsWidgets);

      // Switch to All Banks (Reference) and verify reference cards render
      await tester.tap(find.byKey(const ValueKey('compare_source_unverified')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(FdRateCard), findsWidgets);
    });

    testWidgets('tapping Verified Official Rates switches view and shows verified badge', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(_buildTestApp(child: const CompareScreen(initialSource: 'all')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      // Tap Verified Official Rates
      await tester.tap(find.byKey(const ValueKey('compare_source_verified')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      // Verified rate badge is visible
      expect(find.byType(VerifiedRateBadge), findsWidgets);
    });

    testWidgets('initialSource=verified preselects Verified Official Rates tab', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(_buildTestApp(child: const CompareScreen(initialSource: 'verified')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      // Verified rate badge is present immediately
      expect(find.byType(VerifiedRateBadge), findsWidgets);
    });
  });

  group('CompareScreen Live Verified Grouping & BankDetailScreen Fallback Tests', () {
    Dio createLiveCompareDio({List<String>? capturedByBankQueries}) {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path.endsWith('/verified-rates/banks')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'status': 'ok',
                    'data': [
                      {
                        'id': 'uuid-sbi',
                        'name': 'State Bank of India',
                        'short_name': 'SBI',
                        'type': 'PUBLIC',
                        'official_website': 'https://sbi.co.in',
                      },
                      {
                        'id': 'uuid-hdfc',
                        'name': 'HDFC Bank',
                        'short_name': 'HDFC',
                        'type': 'PRIVATE',
                        'official_website': 'https://hdfcbank.com',
                      },
                      {
                        'id': 'uuid-unity',
                        'name': 'Unity Small Finance Bank',
                        'short_name': 'UNITY_SFB',
                        'type': 'SMALL_FINANCE',
                        'official_website': 'https://theunitybank.com',
                      },
                      {
                        'id': 'uuid-pending',
                        'name': 'Pending Small Finance Bank',
                        'short_name': 'PENDING_SFB',
                        'type': 'SMALL_FINANCE',
                      },
                    ],
                  },
                ),
              );
              return;
            }

            if (options.path.contains('/verified-rates/bank/')) {
              capturedByBankQueries?.add(
                '${options.path}?isCallable=${options.queryParameters['isCallable']}',
              );
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'status': 'ok',
                    'data': [
                      {
                        'id': 'u-reg-cal',
                        'bank_id': 'uuid-unity',
                        'bank_name': 'Unity Small Finance Bank',
                        'bank_short_name': 'UNITY_SFB',
                        'bank_source_domain': 'unity.bank.in',
                        'customer_type': 'REGULAR',
                        'tenure_domain': 'CALENDAR',
                        'source_tenure_text': '> 6 Months - 201 Days',
                        'min_years': 0,
                        'min_months': 6,
                        'min_days_cal': 1,
                        'min_operator': 'GTE',
                        'max_years': 0,
                        'max_months': 6,
                        'max_days_cal': 17,
                        'max_operator': 'LTE',
                        'min_deposit': 1000,
                        'interest_rate': 6.25,
                        'is_callable': true,
                        'compounding_frequency': 'QUARTERLY',
                        'effective_from': '2026-06-11T00:00:00Z',
                        'verified_at': '2026-11-27T10:00:00Z',
                        'source_url': 'https://unity.bank.in/fd',
                      },
                      {
                        'id': 'u-sr-special',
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
                        'rate_category': 'SPECIAL_SCHEME',
                        'scheme_name': 'UNITY_501',
                        'effective_from': '2026-06-11T00:00:00Z',
                        'verified_at': '2026-11-27T10:00:00Z',
                        'source_url': 'https://unity.bank.in/fd',
                      },
                      {
                        'id': 'u-super-nc',
                        'bank_id': 'uuid-unity',
                        'bank_name': 'Unity Small Finance Bank',
                        'bank_short_name': 'UNITY_SFB',
                        'bank_source_domain': 'unity.bank.in',
                        'customer_type': 'SUPER_SENIOR_CITIZEN',
                        'tenure_domain': 'DAYS',
                        'min_tenure_days': 701,
                        'max_tenure_days': 701,
                        'min_deposit': 1000,
                        'interest_rate': 8.50,
                        'is_callable': false,
                        'compounding_frequency': 'MONTHLY',
                        'effective_from': '2026-06-11T00:00:00Z',
                        'verified_at': '2026-11-27T10:00:00Z',
                        'source_url': 'https://unity.bank.in/fd',
                      },
                    ],
                    'meta': {'source': 'verified'},
                  },
                ),
              );
              return;
            }

            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'status': 'ok',
                  'data': [
                    {
                      'id': 'sbi-1',
                      'bank_id': 'uuid-sbi',
                      'bank_name': 'State Bank of India',
                      'bank_short_name': 'SBI',
                      'customer_type': 'REGULAR',
                      'tenure_domain': 'DAYS',
                      'min_tenure_days': 365,
                      'max_tenure_days': 729,
                      'min_deposit': 1000,
                      'interest_rate': 6.80,
                      'is_callable': true,
                      'compounding_frequency': 'QUARTERLY',
                      'effective_from': '2026-11-01T00:00:00Z',
                    },
                    {
                      'id': 'hdfc-1',
                      'bank_id': 'uuid-hdfc',
                      'bank_name': 'HDFC Bank',
                      'bank_short_name': 'HDFC',
                      'customer_type': 'REGULAR',
                      'tenure_domain': 'CALENDAR',
                      'source_tenure_text': '1 Year to < 2 Years',
                      'min_years': 1,
                      'min_months': 0,
                      'min_days_cal': 0,
                      'min_operator': 'GTE',
                      'max_years': 2,
                      'max_months': 0,
                      'max_days_cal': 0,
                      'max_operator': 'LT',
                      'min_deposit': 5000,
                      'interest_rate': 6.60,
                      'is_callable': true,
                      'compounding_frequency': 'QUARTERLY',
                      'effective_from': '2026-11-27T00:00:00Z',
                    },
                    {
                      'id': 'hdfc-2',
                      'bank_id': 'uuid-hdfc',
                      'bank_name': 'HDFC Bank',
                      'bank_short_name': 'HDFC',
                      'customer_type': 'SENIOR_CITIZEN',
                      'tenure_domain': 'CALENDAR',
                      'source_tenure_text': '1 Year to < 2 Years',
                      'min_years': 1,
                      'min_months': 0,
                      'min_days_cal': 0,
                      'min_operator': 'GTE',
                      'max_years': 2,
                      'max_months': 0,
                      'max_days_cal': 0,
                      'max_operator': 'LT',
                      'min_deposit': 5000,
                      'interest_rate': 7.10,
                      'is_callable': true,
                      'compounding_frequency': 'QUARTERLY',
                      'effective_from': '2026-11-27T00:00:00Z',
                    },
                    {
                      'id': 'unity-1',
                      'bank_id': 'uuid-unity',
                      'bank_name': 'Unity Small Finance Bank',
                      'bank_short_name': 'UNITY_SFB',
                      'customer_type': 'REGULAR',
                      'tenure_domain': 'DAYS',
                      'min_tenure_days': 501,
                      'max_tenure_days': 501,
                      'min_deposit': 1000,
                      'interest_rate': 7.80,
                      'is_callable': true,
                      'compounding_frequency': 'QUARTERLY',
                      'effective_from': '2026-06-11T00:00:00Z',
                    },
                    {
                      'id': 'unity-2',
                      'bank_id': 'uuid-unity',
                      'bank_name': 'Unity Small Finance Bank',
                      'bank_short_name': 'UNITY_SFB',
                      'customer_type': 'SENIOR_CITIZEN',
                      'tenure_domain': 'DAYS',
                      'min_tenure_days': 501,
                      'max_tenure_days': 501,
                      'min_deposit': 1000,
                      'interest_rate': 8.30,
                      'is_callable': true,
                      'compounding_frequency': 'QUARTERLY',
                      'effective_from': '2026-06-11T00:00:00Z',
                    },
                  ],
                  'meta': {'source': 'verified'},
                },
              ),
            );
          },
        ),
      );
      return dio;
    }

    testWidgets('CompareScreen groups DAYS and CALENDAR slabs by bank, filters accurately via coversDomainTenure, and navigates to BankDetailScreen', (tester) async {
      final byBankQueries = <String>[];
      VerifiedRateService.setDioForTesting(createLiveCompareDio(capturedByBankQueries: byBankQueries));
      addTearDown(() => VerifiedRateService.setDioForTesting(null));

      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final routerWidget = MultiBlocProvider(
        providers: [
          BlocProvider<ThemeBloc>(create: (_) => di.sl<ThemeBloc>()),
          BlocProvider<AuthBloc>(create: (_) => di.sl<AuthBloc>()),
        ],
        child: MaterialApp.router(routerConfig: appRouter),
      );
      appRouter.go('/compare');
      await tester.pumpWidget(routerWidget);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      // Every active bank renders: Public (SBI), Private (HDFC CALENDAR), Small Finance (Unity + Awaiting Pending)
      expect(find.text('Unity Small Finance Bank'), findsOneWidget);
      expect(find.text('HDFC Bank'), findsOneWidget);
      expect(find.text('State Bank of India'), findsOneWidget);
      expect(find.text('Pending Small Finance Bank'), findsOneWidget);
      expect(find.text('Awaiting Slabs'), findsOneWidget);
      expect(find.text('7.80% p.a.'), findsOneWidget);
      expect(find.text('8.30% p.a.'), findsOneWidget);
      expect(find.text('2 verified slabs • Tap to view all tenures'), findsNWidgets(2));

      // Filter by '1 Year' quick tenure chip -> matches both DAYS (SBI) & CALENDAR (HDFC), excludes 501d-only Unity
      await tester.tap(find.byKey(const ValueKey('verified_tenure_1 Year')));
      await tester.pump();
      expect(find.text('HDFC Bank'), findsOneWidget);
      expect(find.text('State Bank of India'), findsOneWidget);
      expect(find.text('Unity Small Finance Bank'), findsNothing);

      // Reset back to All Tenures and tap Unity Small Finance Bank card
      await tester.tap(find.byKey(const ValueKey('verified_tenure_ALL')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('verified_bank_card_uuid-unity')));
      await tester.pumpAndSettle();

      // BankDetailScreen opened without "Bank Not Found" and fetched with isCallable=all
      expect(find.text('Bank Not Found'), findsNothing);
      expect(find.text('Unity Small Finance Bank'), findsWidgets);
      expect(byBankQueries, contains(endsWith('/verified-rates/bank/uuid-unity?isCallable=all')));
      expect(find.text('> 6 Months - 201 Days'), findsOneWidget);
      expect(find.text('Special: UNITY_501'), findsOneWidget);
      expect(find.text('8.50% p.a.'), findsOneWidget);
      expect(find.text('Monthly'), findsOneWidget);

      // Filter by Non-Callable
      await tester.tap(find.byKey(const ValueKey('bank_detail_callable_NON_CALLABLE')));
      await tester.pump();
      expect(find.text('8.50% p.a.'), findsOneWidget);
      expect(find.text('6.25% p.a.'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('BankDetailScreen opens previously unlisted banks safely without Bank Not Found', (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const targetBanks = [
        'IDFC FIRST Bank',
        'AU Small Finance Bank',
        'Union Bank of India',
        'Central Bank of India',
        'Kotak Mahindra Bank',
        'Unity Small Finance Bank',
      ];

      for (final name in targetBanks) {
        await tester.pumpWidget(
          _buildTestApp(
            child: BankDetailScreen(
              bankName: name,
              bankId: name.toLowerCase().replaceAll(' ', '_'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Bank Not Found'), findsNothing, reason: '$name should not fail with Bank Not Found');
        expect(find.text(name), findsWidgets);
      }

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });
}
