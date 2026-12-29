import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fincalc_pro/config/routes/app_router.dart';
import 'package:fincalc_pro/core/models/bank.dart';
import 'package:fincalc_pro/core/models/verified_fd_rate.dart';
import 'package:fincalc_pro/core/services/verified_rate_service.dart';
import 'package:fincalc_pro/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:fincalc_pro/features/compare/presentation/screens/compare_screen.dart';
import 'package:fincalc_pro/features/insights/domain/models/fd_market_snapshot.dart';
import 'package:fincalc_pro/features/insights/presentation/screens/insights_screen.dart';
import 'package:fincalc_pro/features/theme/bloc/theme_bloc.dart';
import 'package:fincalc_pro/injection_container.dart' as di;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<Map<String, dynamic>> _sixteenBanksPayload() => [
      {'id': 'b-sbi', 'name': 'State Bank of India', 'short_name': 'SBI', 'type': 'PUBLIC'},
      {'id': 'b-pnb', 'name': 'Punjab National Bank', 'short_name': 'PNB', 'type': 'PUBLIC'},
      {'id': 'b-bob', 'name': 'Bank of Baroda', 'short_name': 'BOB', 'type': 'PUBLIC'},
      {'id': 'b-canara', 'name': 'Canara Bank', 'short_name': 'CANARA', 'type': 'PUBLIC'},
      {'id': 'b-union', 'name': 'Union Bank of India', 'short_name': 'UNION_BANK', 'type': 'PUBLIC'},
      {'id': 'b-indian', 'name': 'Indian Bank', 'short_name': 'INDIAN_BANK', 'type': 'PUBLIC'},
      {'id': 'b-central', 'name': 'Central Bank of India', 'short_name': 'CENTRAL_BANK', 'type': 'PUBLIC'},
      {'id': 'b-uco', 'name': 'UCO Bank', 'short_name': 'UCO', 'type': 'PUBLIC'},
      {'id': 'b-hdfc', 'name': 'HDFC Bank', 'short_name': 'HDFC', 'type': 'PRIVATE'},
      {'id': 'b-icici', 'name': 'ICICI Bank', 'short_name': 'ICICI', 'type': 'PRIVATE'},
      {'id': 'b-axis', 'name': 'Axis Bank', 'short_name': 'AXIS', 'type': 'PRIVATE'},
      {'id': 'b-kotak', 'name': 'Kotak Mahindra Bank', 'short_name': 'KOTAK', 'type': 'PRIVATE'},
      {'id': 'b-indusind', 'name': 'IndusInd Bank', 'short_name': 'INDUSIND', 'type': 'PRIVATE'},
      {'id': 'b-idfc', 'name': 'IDFC FIRST Bank', 'short_name': 'IDFC_FIRST', 'type': 'PRIVATE'},
      {'id': 'b-au', 'name': 'AU Small Finance Bank', 'short_name': 'AU_SMALL_FINANCE', 'type': 'SMALL_FINANCE'},
      {'id': 'b-unity', 'name': 'Unity Small Finance Bank', 'short_name': 'UNITY_SFB', 'type': 'SMALL_FINANCE'},
    ];

List<Map<String, dynamic>> _sixteenRatesPayload() {
  final List<({String id, String name, String short, double reg, double sen})> specs = [
    (id: 'b-sbi', name: 'State Bank of India', short: 'SBI', reg: 7.00, sen: 7.50),
    (id: 'b-pnb', name: 'Punjab National Bank', short: 'PNB', reg: 7.25, sen: 7.75),
    (id: 'b-bob', name: 'Bank of Baroda', short: 'BOB', reg: 7.25, sen: 7.75),
    (id: 'b-canara', name: 'Canara Bank', short: 'CANARA', reg: 7.40, sen: 7.90),
    (id: 'b-union', name: 'Union Bank of India', short: 'UNION_BANK', reg: 7.30, sen: 7.80),
    (id: 'b-indian', name: 'Indian Bank', short: 'INDIAN_BANK', reg: 7.30, sen: 7.80),
    (id: 'b-central', name: 'Central Bank of India', short: 'CENTRAL_BANK', reg: 7.25, sen: 7.75),
    (id: 'b-uco', name: 'UCO Bank', short: 'UCO', reg: 7.30, sen: 7.80),
    (id: 'b-hdfc', name: 'HDFC Bank', short: 'HDFC', reg: 7.10, sen: 7.60),
    (id: 'b-icici', name: 'ICICI Bank', short: 'ICICI', reg: 7.10, sen: 7.60),
    (id: 'b-axis', name: 'Axis Bank', short: 'AXIS', reg: 7.25, sen: 7.75),
    (id: 'b-kotak', name: 'Kotak Mahindra Bank', short: 'KOTAK', reg: 7.15, sen: 7.65),
    (id: 'b-indusind', name: 'IndusInd Bank', short: 'INDUSIND', reg: 7.75, sen: 8.25),
    (id: 'b-idfc', name: 'IDFC FIRST Bank', short: 'IDFC_FIRST', reg: 7.50, sen: 8.00),
    (id: 'b-au', name: 'AU Small Finance Bank', short: 'AU_SMALL_FINANCE', reg: 7.50, sen: 8.00),
    (id: 'b-unity', name: 'Unity Small Finance Bank', short: 'UNITY_SFB', reg: 7.80, sen: 8.30),
  ];

  final List<Map<String, dynamic>> rows = [];
  for (final s in specs) {
    // Include an extra lower-rate regular slab per bank to verify per-bank peak aggregation
    rows.add({
      'id': '${s.id}-reg-low',
      'bank_id': s.id,
      'bank_name': s.name,
      'bank_short_name': s.short,
      'customer_type': 'REGULAR',
      'tenure_domain': 'DAYS',
      'min_tenure_days': 180,
      'max_tenure_days': 364,
      'min_deposit': 1000,
      'interest_rate': s.reg - 1.0,
      'is_callable': true,
      'compounding_frequency': 'QUARTERLY',
      'effective_from': '2026-10-01T00:00:00Z',
    });
    rows.add({
      'id': '${s.id}-reg-peak',
      'bank_id': s.id,
      'bank_name': s.name,
      'bank_short_name': s.short,
      'customer_type': 'REGULAR',
      'tenure_domain': 'DAYS',
      'min_tenure_days': 365,
      'max_tenure_days': 730,
      'min_deposit': 1000,
      'interest_rate': s.reg,
      'is_callable': true,
      'compounding_frequency': 'QUARTERLY',
      'effective_from': '2026-10-01T00:00:00Z',
    });
    rows.add({
      'id': '${s.id}-sen-peak',
      'bank_id': s.id,
      'bank_name': s.name,
      'bank_short_name': s.short,
      'customer_type': 'SENIOR_CITIZEN',
      'tenure_domain': 'DAYS',
      'min_tenure_days': 365,
      'max_tenure_days': 730,
      'min_deposit': 1000,
      'interest_rate': s.sen,
      'is_callable': true,
      'compounding_frequency': 'QUARTERLY',
      'effective_from': '2026-10-01T00:00:00Z',
    });
  }
  return rows;
}

Dio _createMock16BankDio({
  bool simulateOffline = false,
  Completer<void>? gateCompleter,
}) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) async {
        if (gateCompleter != null) {
          await gateCompleter.future;
        }
        if (simulateOffline) {
          handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.connectionError,
              message: 'Offline',
            ),
          );
          return;
        }
        if (options.path.contains('verified-rates/banks')) {
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: {
                'status': 'ok',
                'data': _sixteenBanksPayload(),
              },
            ),
          );
        } else {
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: {
                'status': 'ok',
                'data': _sixteenRatesPayload(),
                'meta': {'source': 'verified'},
              },
            ),
          );
        }
      },
    ),
  );
  return dio;
}

Widget _wrapWithRouter() {
  return MultiBlocProvider(
    providers: [
      BlocProvider<ThemeBloc>(create: (_) => di.sl<ThemeBloc>()),
      BlocProvider<AuthBloc>(create: (_) => di.sl<AuthBloc>()),
    ],
    child: MaterialApp.router(routerConfig: appRouter),
  );
}

Widget _wrapInsights({bool dark = true}) {
  return MultiBlocProvider(
    providers: [
      BlocProvider<ThemeBloc>(create: (_) => di.sl<ThemeBloc>()),
      BlocProvider<AuthBloc>(create: (_) => di.sl<AuthBloc>()),
    ],
    child: MaterialApp(
      theme: dark
          ? ThemeData.dark().copyWith(
              scaffoldBackgroundColor: const Color(0xFF0A1628),
              cardColor: const Color(0xFF0F1F35),
            )
          : ThemeData.light(),
      home: const InsightsScreen(),
    ),
  );
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await di.init();
  });

  tearDown(() async {
    VerifiedRateService.setDioForTesting(null);
    await VerifiedRateService.clearCacheForTesting();
  });

  group('FdMarketSnapshot Unit Tests', () {
    test('Computes Peak Regular, Peak Senior, PSU Avg, SFB Avg & bank count across 16 banks', () {
      final banks = _sixteenBanksPayload().map((j) {
        return Bank(
          id: j['id'] as String,
          name: j['name'] as String,
          shortName: j['short_name'] as String,
          type: VerifiedRateService.parseBankType(j['type'] as String),
        );
      }).toList();
      final rates = _sixteenRatesPayload().map(VerifiedFdRate.fromJson).toList();

      final snapshot = FdMarketSnapshot.fromDataset(banks: banks, rates: rates);
      expect(snapshot, isNotNull);
      expect(snapshot!.peakRegularRate, equals(7.80));
      expect(snapshot.peakRegularBankShortName, equals('Unity SFB'));
      expect(snapshot.peakSeniorRate, equals(8.30));
      expect(snapshot.peakSeniorBankShortName, equals('Unity SFB'));
      // PSU peak regular rates: (7.00+7.25+7.25+7.40+7.30+7.30+7.25+7.30)/8 = 58.05/8 = 7.25625
      expect(snapshot.psuBankAvgRate, closeTo(7.25625, 0.0001));
      expect(snapshot.psuBankCount, equals(8));
      // Small Finance peak regular rates: (7.50+7.80)/2 = 7.65
      expect(snapshot.smallFinanceAvgRate, closeTo(7.65, 0.0001));
      expect(snapshot.smallFinanceBankCount, equals(2));
      expect(snapshot.verifiedBankCount, equals(16));
    });

    test('Returns null when verified rates list is empty', () {
      expect(
        FdMarketSnapshot.fromDataset(banks: const [], rates: const []),
        isNull,
      );
    });

    test('VerifiedFdRate toJson/fromJson preserves SENIOR_CITIZEN and HALF_YEARLY', () {
      final rate = VerifiedFdRate(
        id: 'r-senior-1',
        bankId: 'b-unity',
        bankName: 'Unity Small Finance Bank',
        bankShortName: 'UNITY_SFB',
        customerType: VerifiedCustomerType.seniorCitizen,
        minTenureDays: 365,
        maxTenureDays: 365,
        minDeposit: 1000,
        interestRate: 8.30,
        isCallable: true,
        compoundingFrequency: CompoundingFrequency.halfYearly,
        effectiveFrom: DateTime.utc(2026, 10, 1),
      );

      final roundTripped = VerifiedFdRate.fromJson(rate.toJson());
      expect(roundTripped.customerType, VerifiedCustomerType.seniorCitizen);
      expect(roundTripped.compoundingFrequency, CompoundingFrequency.halfYearly);
    });

    test('Infers PSU and Small Finance bank types when /banks metadata is empty and formats missing metrics as --', () {
      final rates = [
        VerifiedFdRate(
          id: 'r-sbi',
          bankId: 'uuid-sbi',
          bankName: 'State Bank of India',
          bankShortName: 'SBI',
          customerType: VerifiedCustomerType.regular,
          minTenureDays: 365,
          maxTenureDays: 365,
          minDeposit: 1000,
          interestRate: 7.00,
          isCallable: true,
          compoundingFrequency: CompoundingFrequency.quarterly,
          effectiveFrom: DateTime.utc(2026, 10, 1),
        ),
        VerifiedFdRate(
          id: 'r-unity',
          bankId: 'uuid-unity',
          bankName: 'Unity Small Finance Bank',
          bankShortName: 'UNITY_SFB',
          customerType: VerifiedCustomerType.regular,
          minTenureDays: 501,
          maxTenureDays: 501,
          minDeposit: 1000,
          interestRate: 7.80,
          isCallable: true,
          compoundingFrequency: CompoundingFrequency.quarterly,
          effectiveFrom: DateTime.utc(2026, 10, 1),
        ),
      ];

      final snapshot = FdMarketSnapshot.fromDataset(
        banks: const [],
        rates: rates,
      );
      expect(snapshot, isNotNull);
      expect(snapshot!.peakRegularRate, equals(7.80));
      expect(snapshot.peakRegularBankShortName, equals('Unity SFB'));
      expect(snapshot.peakSeniorRate, isNull);
      expect(FdMarketSnapshot.formatRate(snapshot.peakSeniorRate), equals('--'));
      expect(snapshot.psuBankAvgRate, equals(7.00));
      expect(snapshot.psuBankCount, equals(1));
      expect(snapshot.smallFinanceAvgRate, equals(7.80));
      expect(snapshot.smallFinanceBankCount, equals(1));
      expect(snapshot.verifiedBankCount, equals(2));
    });
  });

  group('InsightsScreen FD Market Snapshot Widget Tests', () {
    testWidgets('Displays 2x2 dark-navy/gold snapshot and never shows Market Data Unavailable when verified rates exist', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      VerifiedRateService.setDioForTesting(_createMock16BankDio());

      await tester.pumpWidget(_wrapInsights(dark: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Market Data Unavailable'), findsNothing);
      expect(find.text('Market Overview'), findsNothing);
      expect(find.text('FD Market Snapshot'), findsOneWidget);
      expect(find.byKey(const ValueKey('insights_fd_snapshot_card')), findsOneWidget);

      // 4 metric tiles
      expect(find.text('Peak Regular FD'), findsOneWidget);
      expect(find.text('7.80% p.a.'), findsOneWidget);
      expect(find.text('Peak Senior FD'), findsOneWidget);
      expect(find.text('8.30% p.a.'), findsOneWidget);
      expect(find.text('Unity SFB'), findsNWidgets(2));

      expect(find.text('PSU Bank Avg'), findsOneWidget);
      expect(find.text('7.26% p.a.'), findsOneWidget);
      expect(find.text('Across 8 PSU banks'), findsOneWidget);

      expect(find.text('Small Finance Avg'), findsOneWidget);
      expect(find.text('7.65% p.a.'), findsOneWidget);
      expect(find.text('Across 2 SFBs'), findsOneWidget);

      // Footer
      expect(
        find.text('Based on 16 verified Indian banks • Tap to Compare'),
        findsOneWidget,
      );

      // Untouched existing Insights widgets remain intact
      expect(find.text('Personalized Financial Dashboard'), findsOneWidget);
      expect(find.text('Tip of the Day'), findsOneWidget);
      expect(find.text('Financial Literacy'), findsOneWidget);
      expect(find.text('Financial Literacy Hub'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('Shows shimmer skeleton while loading, then renders snapshot once loaded', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final gate = Completer<void>();
      VerifiedRateService.setDioForTesting(
        _createMock16BankDio(gateCompleter: gate),
      );

      await tester.pumpWidget(_wrapInsights(dark: true));
      await tester.pump();

      expect(find.byKey(const ValueKey('insights_fd_snapshot_shimmer')), findsOneWidget);
      expect(find.text('Market Data Unavailable'), findsNothing);

      gate.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const ValueKey('insights_fd_snapshot_shimmer')), findsNothing);
      expect(find.byKey(const ValueKey('insights_fd_snapshot_card')), findsOneWidget);
      expect(find.text('7.80% p.a.'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('Hides FD Market Snapshot gracefully when offline with no cached rates', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      VerifiedRateService.setDioForTesting(
        _createMock16BankDio(simulateOffline: true),
      );

      await tester.pumpWidget(_wrapInsights(dark: true));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('insights_fd_snapshot_card')), findsNothing);
      expect(find.byKey(const ValueKey('insights_fd_snapshot_shimmer')), findsNothing);
      expect(find.text('FD Market Snapshot'), findsNothing);
      expect(find.text('Market Data Unavailable'), findsNothing);
      expect(find.text('Market Overview'), findsNothing);

      // Existing Insights widgets remain intact
      expect(find.text('Personalized Financial Dashboard'), findsOneWidget);
      expect(find.text('Tip of the Day'), findsOneWidget);
      expect(find.text('Financial Literacy'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('Uses cached verified rates when subsequently offline', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      bool offline = false;
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (offline) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.connectionError,
                ),
              );
              return;
            }
            if (options.path.contains('verified-rates/banks')) {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 200,
                  data: {'status': 'ok', 'data': _sixteenBanksPayload()},
                ),
              );
            } else {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'status': 'ok',
                    'data': _sixteenRatesPayload(),
                    'meta': {'source': 'verified'},
                  },
                ),
              );
            }
          },
        ),
      );
      VerifiedRateService.setDioForTesting(dio);

      // First online fetch populates cache (runAsync avoids FakeAsync Dio stall)
      await tester.runAsync(() async {
        await VerifiedRateService.fetchBanks();
        await VerifiedRateService.fetchAll(isCallable: null);
      });

      // Go offline without resetting Dio
      offline = true;

      await tester.pumpWidget(_wrapInsights(dark: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('insights_fd_snapshot_card')), findsOneWidget);
      expect(find.text('7.80% p.a.'), findsOneWidget);
      expect(find.text('8.30% p.a.'), findsOneWidget);
      expect(find.text('Based on 16 verified Indian banks • Tap to Compare'), findsOneWidget);
      expect(find.text('Market Data Unavailable'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('Tapping footer navigates directly to Compare tab', (tester) async {
      tester.view.physicalSize = const Size(1080, 2240);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      VerifiedRateService.setDioForTesting(_createMock16BankDio());

      appRouter.go('/insights');
      await tester.pumpWidget(_wrapWithRouter());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      final footer = find.byKey(const ValueKey('fd_snapshot_footer_compare'));
      expect(footer, findsOneWidget);
      await tester.ensureVisible(footer);
      await tester.tap(footer);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.byType(CompareScreen), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('Renders cleanly on 360x640 compact viewport in light and dark mode without overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      VerifiedRateService.setDioForTesting(_createMock16BankDio());

      for (final isDark in [true, false]) {
        await tester.pumpWidget(_wrapInsights(dark: isDark));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(find.text('FD Market Snapshot'), findsOneWidget);
        expect(find.text('7.80% p.a.'), findsOneWidget);
        expect(find.text('Market Data Unavailable'), findsNothing);
        expect(tester.takeException(), isNull);
      }

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });
}
