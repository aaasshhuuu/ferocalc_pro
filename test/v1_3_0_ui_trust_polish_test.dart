import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fincalc_pro/core/models/bank.dart';
import 'package:fincalc_pro/core/models/fd_rate.dart';
import 'package:fincalc_pro/core/models/verified_fd_rate.dart';
import 'package:fincalc_pro/core/services/verified_rate_service.dart';
import 'package:fincalc_pro/core/utils/date_formatter.dart';
import 'package:fincalc_pro/core/utils/indian_number_input_formatter.dart';
import 'package:fincalc_pro/core/widgets/fd_rate_card.dart';
import 'package:fincalc_pro/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:fincalc_pro/features/calculators/data/services/calculator_preferences_service.dart';
import 'package:fincalc_pro/features/calculators/presentation/screens/calculators_hub_screen.dart';
import 'package:fincalc_pro/features/calculators/presentation/screens/emi_calculator_screen.dart';
import 'package:fincalc_pro/features/calculators/presentation/screens/fd_calculator_screen.dart';
import 'package:fincalc_pro/features/calculators/presentation/screens/rd_calculator_screen.dart';
import 'package:fincalc_pro/features/calculators/presentation/screens/sip_calculator_screen.dart';
import 'package:fincalc_pro/features/compare/presentation/screens/compare_screen.dart';
import 'package:fincalc_pro/features/compare/presentation/screens/two_bank_comparison_screen.dart';
import 'package:fincalc_pro/features/discovery/presentation/screens/smart_fd_discovery_screen.dart';
import 'package:fincalc_pro/features/home/presentation/screens/home_screen.dart';
import 'package:fincalc_pro/features/profile/presentation/screens/profile_screen.dart';
import 'package:fincalc_pro/features/theme/bloc/theme_bloc.dart';
import 'package:fincalc_pro/injection_container.dart' as di;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrapWithProviders(Widget child) {
  return MultiBlocProvider(
    providers: [
      BlocProvider<ThemeBloc>(create: (_) => di.sl<ThemeBloc>()),
      BlocProvider<AuthBloc>(create: (_) => di.sl<AuthBloc>()),
    ],
    child: MaterialApp(
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF091422),
        cardColor: const Color(0xFF132235),
      ),
      home: child,
    ),
  );
}

Dio _createMockDiscoveryDio() {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        if (options.path.contains('verified-rates/banks')) {
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'status': 'ok',
                'data': [
                  {
                    'id': 'b-indusind',
                    'name': 'IndusInd Bank',
                    'short_name': 'INDUSIND',
                    'type': 'PRIVATE',
                    'official_website': 'https://indusind.com',
                  },
                ],
              },
            ),
          );
        } else {
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'status': 'ok',
                'data': [
                  {
                    'id': 'r-indus-1',
                    'bank_id': 'b-indusind',
                    'bank_name': 'IndusInd Bank',
                    'bank_short_name': 'INDUSIND',
                    'customer_type': 'REGULAR',
                    'tenure_domain': 'DAYS',
                    'min_tenure_days': 365,
                    'max_tenure_days': 729,
                    'min_deposit': 0,
                    'interest_rate': 7.75,
                    'is_callable': true,
                    'compounding_frequency': 'QUARTERLY',
                    'effective_from': DateTime.now()
                        .subtract(const Duration(days: 5))
                        .toIso8601String(),
                    'verified_at': DateTime.now()
                        .subtract(const Duration(days: 2))
                        .toIso8601String(),
                  },
                ],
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

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await di.init();
  });

  tearDown(() {
    VerifiedRateService.setDioForTesting(null);
  });

  group('1. ProfileScreen Admin & Reviewer Console Gating', () {
    testWidgets('Completely hides Admin & Reviewer Console in public release mode even after 7 taps on version', (tester) async {
      await tester.pumpWidget(
        _wrapWithProviders(
          const ProfileScreen(
            debugModeOverride: false,
            adminFlagOverride: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final versionTile = find.byKey(const ValueKey('profile_version_tile'));
      await tester.scrollUntilVisible(
        versionTile,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      // Tap version tile 10 times — must NEVER unlock in public release mode
      for (int i = 0; i < 10; i++) {
        await tester.tap(versionTile);
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('profile_admin_console_tile')), findsNothing);
      expect(find.text('Admin & Reviewer Console'), findsNothing);
      expect(find.text('ADMINISTRATION'), findsNothing);
    });

    testWidgets('7-tap easter egg unlocks admin console only when admin flag is present', (tester) async {
      await tester.pumpWidget(
        _wrapWithProviders(
          const ProfileScreen(
            debugModeOverride: false,
            adminFlagOverride: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Admin & Reviewer Console'), findsNothing);

      final versionTile = find.byKey(const ValueKey('profile_version_tile'));
      await tester.scrollUntilVisible(
        versionTile,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      for (int i = 0; i < 6; i++) {
        await tester.tap(versionTile);
        await tester.pump();
      }
      expect(find.text('Admin & Reviewer Console'), findsNothing);

      await tester.tap(versionTile);
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('profile_admin_console_tile')),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Admin & Reviewer Console'), findsOneWidget);
    });

    testWidgets('Shows Admin & Reviewer Console in debug mode', (tester) async {
      await tester.pumpWidget(
        _wrapWithProviders(
          const ProfileScreen(
            debugModeOverride: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final adminTile = find.byKey(const ValueKey('profile_admin_console_tile'));
      await tester.scrollUntilVisible(
        adminTile,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(adminTile, findsOneWidget);
      expect(find.text('Admin & Reviewer Console'), findsOneWidget);
    });
  });

  group('2 & 3. FD Rate Card Freshness Dates & Min Deposit Formatting', () {
    const sampleBank = Bank(
      id: 'indusind',
      name: 'IndusInd Bank',
      shortName: 'INDUSIND',
      type: BankType.private,
    );

    testWidgets('Displays "Updated on DD MMM YYYY" and omits "Older data" for records <= 45 days old', (tester) async {
      final verifiedTenDaysAgo = DateTime.now().subtract(const Duration(days: 10));
      final expectedLabel = 'Updated on ${DateFormatter.formatStandardDate(verifiedTenDaysAgo)}';

      final rate = FdRate(
        rateId: 'r1',
        bankId: 'indusind',
        customerType: CustomerType.regular,
        minTenureDays: 365,
        maxTenureDays: 729,
        minDeposit: 10000,
        interestRate: 7.75,
        verificationStatus: VerificationStatus.verified,
        verifiedAt: verifiedTenDaysAgo,
      );

      await tester.pumpWidget(
        _wrapWithProviders(
          Scaffold(body: FdRateCard(bank: sampleBank, rate: rate)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(expectedLabel), findsOneWidget);
      expect(find.textContaining('Older data'), findsNothing);
      expect(find.text('Verify latest rate with bank'), findsNothing);
      expect(find.text('Min. Deposit: ₹10,000'), findsOneWidget);
    });

    testWidgets('Shows neutral "Verify latest rate with bank" only when record is > 45 days old', (tester) async {
      final verified46DaysAgo = DateTime.now().subtract(const Duration(days: 46));
      final expectedLabel = 'Updated on ${DateFormatter.formatStandardDate(verified46DaysAgo)}';

      final rate = FdRate(
        rateId: 'r2',
        bankId: 'indusind',
        customerType: CustomerType.regular,
        minTenureDays: 365,
        maxTenureDays: 729,
        minDeposit: 100000,
        interestRate: 7.75,
        verificationStatus: VerificationStatus.verified,
        verifiedAt: verified46DaysAgo,
      );

      await tester.pumpWidget(
        _wrapWithProviders(
          Scaffold(body: FdRateCard(bank: sampleBank, rate: rate)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(expectedLabel), findsOneWidget);
      expect(find.text('Verify latest rate with bank'), findsOneWidget);
      expect(find.textContaining('Older data'), findsNothing);
      expect(find.text('Min. Deposit: ₹1,00,000'), findsOneWidget);
    });

    testWidgets('Never displays "Min. Deposit: ₹0" when minDeposit is 0 or null', (tester) async {
      final zeroFromApi = VerifiedFdRate.fromJson({
        'id': 'r-zero',
        'bank_id': 'indusind',
        'bank_name': 'IndusInd Bank',
        'bank_short_name': 'INDUSIND',
        'customer_type': 'REGULAR',
        'tenure_domain': 'DAYS',
        'min_tenure_days': 365,
        'max_tenure_days': 365,
        'min_deposit': 0,
        'interest_rate': 7.75,
        'is_callable': true,
        'compounding_frequency': 'QUARTERLY',
        'effective_from': '2026-12-20T00:00:00Z',
        'verified_at': '2026-12-26T00:00:00Z',
      }).toFdRate();

      await tester.pumpWidget(
        _wrapWithProviders(
          Scaffold(
            body: Column(
              children: [
                FdRateCard(bank: sampleBank, rate: zeroFromApi),
                const FdRateCard(
                  bank: sampleBank,
                  rate: FdRate(
                    rateId: 'r-null',
                    bankId: 'indusind',
                    customerType: CustomerType.regular,
                    minTenureDays: 365,
                    maxTenureDays: 365,
                    minDeposit: null,
                    interestRate: 7.50,
                    verificationStatus: VerificationStatus.verified,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('₹0'), findsNothing);
      expect(find.textContaining('Min. Deposit'), findsNothing);
    });
  });

  group('4 & 5. Home Layout & 360dp Responsive Text Clipping/Wrapping Fixes', () {
    testWidgets('HomeScreen renders FD cards cleanly on 360x640 without overflow or collapsible ad overlay', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      VerifiedRateService.setDioForTesting(_createMockDiscoveryDio());

      await tester.pumpWidget(_wrapWithProviders(const HomeScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.text('IndusInd Bank'), findsOneWidget);
      expect(find.textContaining('₹0'), findsNothing);
      expect(find.textContaining('Older data'), findsNothing);
      expect(tester.takeException(), isNull);

      final homeSource =
          File('lib/features/home/presentation/screens/home_screen.dart')
              .readAsStringSync();
      expect(homeSource.contains("'collapsible'"), isFalse);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('Best for Me FD Finder Days/Months/Years toggle fits cleanly on 1 horizontal line at 360dp', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      VerifiedRateService.setDioForTesting(_createMockDiscoveryDio());

      await tester.pumpWidget(_wrapWithProviders(const SmartFdDiscoveryScreen()));
      await tester.pumpAndSettle();

      for (final label in ['Days', 'Months', 'Years']) {
        final textFinder = find.text(label);
        expect(textFinder, findsOneWidget);
        final renderObj = tester.renderObject<RenderParagraph>(textFinder);
        final lines = renderObj.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: label.length),
        );
        // Single-line rendering: all characters stay on one horizontal baseline.
        final distinctTops = lines.map((b) => b.top.round()).toSet();
        expect(
          distinctTops.length,
          equals(1),
          reason: '"$label" must render on a single horizontal line at 360dp',
        );
      }

      await tester.tap(find.byKey(const ValueKey('tenure_unit_months')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tenure_unit_years')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('CalculatorsHubScreen renders Financial Insights + DASHBOARD cleanly at 360dp without clipping', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final service = CalculatorPreferencesService(preferences: prefs);

      await tester.pumpWidget(
        _wrapWithProviders(CalculatorsHubScreen(preferencesService: service)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Financial Insights'), findsOneWidget);
      expect(find.text('DASHBOARD'), findsOneWidget);
      expect(find.textContaining('Personalized Financial Insi'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('CompareScreen & TwoBankComparisonScreen render segmented toggles cleanly at 360dp', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      VerifiedRateService.setDioForTesting(_createMockDiscoveryDio());

      await tester.pumpWidget(_wrapWithProviders(const CompareScreen()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(_wrapWithProviders(const TwoBankComparisonScreen()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('6. IndianNumberInputFormatter & Calculator Currency Inputs', () {
    test('Formats edge case numbers using Indian lakh/crore grouping', () {
      expect(IndianNumberInputFormatter.format(0), equals('0'));
      expect(IndianNumberInputFormatter.format(1000), equals('1,000'));
      expect(IndianNumberInputFormatter.format(10000), equals('10,000'));
      expect(IndianNumberInputFormatter.format(100000), equals('1,00,000'));
      expect(IndianNumberInputFormatter.format(1000000), equals('10,00,000'));
      expect(IndianNumberInputFormatter.format(10000000), equals('1,00,00,000'));
      expect(IndianNumberInputFormatter.format(100000000), equals('10,00,00,000'));
      expect(
        IndianNumberInputFormatter.format(1000000.5, allowDecimals: true),
        equals('10,00,000.5'),
      );
      expect(
        IndianNumberInputFormatter.formatString('.5', allowDecimals: true),
        equals('0.5'),
      );
    });

    test('Parses formatted and unformatted currency strings accurately', () {
      expect(IndianNumberInputFormatter.tryParse('0'), equals(0.0));
      expect(IndianNumberInputFormatter.tryParse('1,000'), equals(1000.0));
      expect(IndianNumberInputFormatter.tryParse('1,00,000'), equals(100000.0));
      expect(IndianNumberInputFormatter.tryParse('10,00,000'), equals(1000000.0));
      expect(IndianNumberInputFormatter.tryParse('₹ 1,00,00,000'), equals(10000000.0));
      expect(IndianNumberInputFormatter.tryParse(''), isNull);
      expect(IndianNumberInputFormatter.parseOrZero(''), equals(0.0));
    });

    test('Preserves cursor position during mid-string insertion and backspace edits', () {
      final formatter = IndianNumberInputFormatter(allowDecimals: false);

      // Typing '0' at end of '1,00,000' -> '10,00,000' with cursor at end (9)
      final appendRes = formatter.formatEditUpdate(
        const TextEditingValue(
          text: '1,00,000',
          selection: TextSelection.collapsed(offset: 8),
        ),
        const TextEditingValue(
          text: '1,00,0000',
          selection: TextSelection.collapsed(offset: 9),
        ),
      );
      expect(appendRes.text, equals('10,00,000'));
      expect(appendRes.selection.baseOffset, equals(9));

      // Inserting '5' inside '1,00,000' -> '1,05,000' with cursor right after '5'
      final insertRes = formatter.formatEditUpdate(
        const TextEditingValue(
          text: '1,00,000',
          selection: TextSelection.collapsed(offset: 4),
        ),
        const TextEditingValue(
          text: '1,005,000',
          selection: TextSelection.collapsed(offset: 5),
        ),
      );
      expect(insertRes.text, equals('10,05,000'));
      expect(insertRes.selection.baseOffset, equals(5));

      // Backspace at end of '10,00,000' -> '1,00,000' with cursor at end (8)
      final backspaceEnd = formatter.formatEditUpdate(
        const TextEditingValue(
          text: '10,00,000',
          selection: TextSelection.collapsed(offset: 9),
        ),
        const TextEditingValue(
          text: '10,00,00',
          selection: TextSelection.collapsed(offset: 8),
        ),
      );
      expect(backspaceEnd.text, equals('1,00,000'));
      expect(backspaceEnd.selection.baseOffset, equals(8));

      // Backspace directly on comma in '10,|00,000' -> removes preceding '0' -> '1,00,000', cursor after '1'
      final backspaceComma = formatter.formatEditUpdate(
        const TextEditingValue(
          text: '10,00,000',
          selection: TextSelection.collapsed(offset: 3),
        ),
        const TextEditingValue(
          text: '1000,000',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      expect(backspaceComma.text, equals('1,00,000'));
      expect(backspaceComma.selection.baseOffset, equals(1));
    });

    testWidgets('EMI, FD, RD, SIP, and Best for Me FD Finder display Indian-formatted currency inputs', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // EMI Calculator shows 10,00,000 and updates calculation when edited
      await tester.pumpWidget(_wrapWithProviders(const EmiCalculatorScreen()));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, '10,00,000'), findsOneWidget);

      final emiLoanField = find.widgetWithText(TextFormField, '10,00,000');
      await tester.enterText(emiLoanField, '2500000');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, '25,00,000'), findsOneWidget);

      // FD Calculator shows 1,00,000
      await tester.pumpWidget(_wrapWithProviders(const FdCalculatorScreen()));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, '1,00,000'), findsOneWidget);

      // RD Calculator shows 5,000
      await tester.pumpWidget(_wrapWithProviders(const RdCalculatorScreen()));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, '5,000'), findsOneWidget);

      // SIP Calculator shows 5,000
      await tester.pumpWidget(_wrapWithProviders(const SipCalculatorScreen()));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, '5,000'), findsOneWidget);

      // SmartFdDiscoveryScreen shows 1,00,000
      VerifiedRateService.setDioForTesting(_createMockDiscoveryDio());
      await tester.pumpWidget(_wrapWithProviders(const SmartFdDiscoveryScreen()));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, '1,00,000'), findsOneWidget);
    });
  });

  group('7. GitHub Actions Rate Pipeline 12-Hour Schedule', () {
    test('rate-update-pipeline.yml uses 12-hour cron 0 2,14 * * * and preserves dispatch', () {
      final workflowFile = File('.github/workflows/rate-update-pipeline.yml');
      expect(workflowFile.existsSync(), isTrue);
      final content = workflowFile.readAsStringSync();

      expect(content.contains("cron: '0 2,14 * * *'"), isTrue);
      expect(content.contains("cron: '17 * * * *'"), isFalse);
      expect(content.contains('12-Hour'), isTrue);
      expect(content.contains('Hourly'), isFalse);
      expect(content.contains('workflow_dispatch:'), isTrue);
      expect(content.contains('dryRun'), isTrue);
      expect(content.contains('Authorization: Bearer'), isTrue);
    });
  });
}
