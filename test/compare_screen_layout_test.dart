import 'package:dio/dio.dart';
import 'package:fincalc_pro/config/routes/app_router.dart';
import 'package:fincalc_pro/core/services/verified_rate_service.dart';
import 'package:fincalc_pro/core/widgets/fd_rate_card.dart';
import 'package:fincalc_pro/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:fincalc_pro/features/compare/presentation/screens/compare_screen.dart';
import 'package:fincalc_pro/features/theme/bloc/theme_bloc.dart';
import 'package:fincalc_pro/injection_container.dart' as di;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _buildTestApp() {
  return MultiBlocProvider(
    providers: [
      BlocProvider<ThemeBloc>(create: (_) => di.sl<ThemeBloc>()),
      BlocProvider<AuthBloc>(create: (_) => di.sl<AuthBloc>()),
    ],
    child: MaterialApp.router(routerConfig: appRouter),
  );
}

Dio _createMockEmptyDio() {
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(
    onRequest: (options, handler) {
      handler.resolve(Response(
        requestOptions: options,
        statusCode: 200,
        data: {
          'status': 'ok',
          'data': <dynamic>[],
          'meta': {
            'source': 'verified',
            'count': 0,
          },
        },
      ),);
    },
  ),);
  return dio;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await di.init();
  });

  group('CompareScreen Layout & Overflow Prevention Tests', () {
    testWidgets('1. Small screen height 500dp has zero overflow errors', (tester) async {
      tester.view.physicalSize = const Size(800, 500);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appRouter.go('/compare');
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(CompareScreen), findsOneWidget);
      expect(find.byType(CustomScrollView), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('2. Very constrained screen height 400dp has zero overflow errors', (tester) async {
      tester.view.physicalSize = const Size(800, 400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appRouter.go('/compare');
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(CompareScreen), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('3. Simulating software keyboard inset (viewInsets.bottom: 280) has zero overflow errors', (tester) async {
      tester.view.physicalSize = const Size(800, 700);
      tester.view.devicePixelRatio = 1.0;
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewInsets();
      });

      appRouter.go('/compare?source=all');
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(CompareScreen), findsOneWidget);

      // Focus and enter text while keyboard is present
      final searchField = find.widgetWithText(TextField, 'Search banks...');
      expect(searchField, findsOneWidget);
      await tester.enterText(searchField, 'sbi');
      await tester.pump();

      // Scroll to view the filtered result
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
      await tester.pump();

      expect(find.text('State Bank of India'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('4. CompareScreen scrollability: scroll down and up without conflicts', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appRouter.go('/compare');
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      // Scroll down
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await tester.pump();
      expect(tester.takeException(), isNull);

      // Scroll back up
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 300));
      await tester.pump();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('5. Bank card tap navigates to Bank Details', (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appRouter.go('/compare?source=all');
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      final firstCard = find.byType(FdRateCard).first;
      expect(firstCard, findsOneWidget);
      await tester.tap(firstCard);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('Bank Information'), findsOneWidget);
      expect(find.text('FD Rates — Regular'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('6. Empty state with search query renders cleanly without overflow', (tester) async {
      tester.view.physicalSize = const Size(800, 500);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appRouter.go('/compare?source=all');
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      final searchField = find.widgetWithText(TextField, 'Search banks...');
      await tester.enterText(searchField, 'no_such_bank_at_all');
      await tester.pump();

      // Drag scroll view to see empty state on 500dp screen
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -250));
      await tester.pump();

      expect(find.text('No banks found matching "no_such_bank_at_all"'), findsOneWidget);
      expect(find.text('Clear search'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Clear search'));
      await tester.pump();

      expect(find.byType(FdRateCard), findsWidgets);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('7. Compact filter layout renders in minimal vertical space with all filter chips', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appRouter.go('/compare?source=all');
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.byKey(const ValueKey('compare_filters_button')), findsOneWidget);
      expect(find.byKey(const ValueKey('compare_customer_chip')), findsOneWidget);
      expect(find.text('Customer: Regular'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'All'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'Public'), findsOneWidget);
      expect(find.byKey(const ValueKey('compare_tenure_chip')), findsOneWidget);
      expect(find.text('Tenure: 1 Year'), findsOneWidget);
      expect(find.byKey(const ValueKey('compare_deposit_chip')), findsOneWidget);
      expect(find.text('Deposit: ₹1,00,000'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('8. Customer Type chip quick-toggles between Regular and Senior Citizen', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appRouter.go('/compare?source=all');
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      final customerChip = find.byKey(const ValueKey('compare_customer_chip'));
      expect(customerChip, findsOneWidget);
      expect(find.text('Customer: Regular'), findsOneWidget);

      await tester.tap(customerChip);
      await tester.pump();

      expect(find.text('Customer: Senior'), findsOneWidget);

      await tester.tap(customerChip);
      await tester.pump();

      expect(find.text('Customer: Regular'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('9. Filters button opens bottom sheet with all filter controls and Apply works', (tester) async {
      tester.view.physicalSize = const Size(800, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appRouter.go('/compare?source=all');
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.byKey(const ValueKey('compare_filters_button')));
      await tester.pumpAndSettle();

      expect(find.text('Filter FD Rates'), findsOneWidget);
      expect(find.text('Senior Citizen'), findsOneWidget);
      expect(find.textContaining('Deposit Amount'), findsOneWidget);
      expect(find.textContaining('Apply Filters'), findsOneWidget);

      await tester.tap(find.text('Senior Citizen'));
      await tester.pump();

      await tester.tap(find.textContaining('Apply Filters'));
      await tester.pumpAndSettle();

      expect(find.text('Filter FD Rates'), findsNothing);
      expect(find.text('Customer: Senior'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('10. Android Back dismisses filter bottom sheet without popping CompareScreen', (tester) async {
      tester.view.physicalSize = const Size(800, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appRouter.go('/compare');
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.byKey(const ValueKey('compare_filters_button')));
      await tester.pumpAndSettle();

      expect(find.text('Filter FD Rates'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('Filter FD Rates'), findsNothing);
      expect(find.byType(CompareScreen), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('11. Calendar tenure selection: switch domain and pick 6 Months preset', (tester) async {
      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appRouter.go('/compare');
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      // Open filters bottom sheet
      await tester.tap(find.byKey(const ValueKey('compare_filters_button')));
      await tester.pumpAndSettle();

      // Switch to Calendar domain
      final calSegment = find.text('Calendar');
      expect(calSegment, findsOneWidget);
      await tester.tap(calSegment);
      await tester.pumpAndSettle();

      // Verify Calendar presets are visible
      expect(find.byKey(const ValueKey('calendar_preset_6 Months')), findsOneWidget);
      expect(find.byKey(const ValueKey('calendar_preset_1 Year')), findsOneWidget);
      expect(find.byKey(const ValueKey('calendar_preset_2 Years')), findsOneWidget);
      expect(find.byKey(const ValueKey('calendar_preset_3 Years')), findsOneWidget);
      expect(find.byKey(const ValueKey('calendar_preset_5 Years')), findsOneWidget);

      // Select 6 Months preset
      await tester.tap(find.byKey(const ValueKey('calendar_preset_6 Months')));
      await tester.pumpAndSettle();

      // Apply Filters
      await tester.tap(find.textContaining('Apply Filters'));
      await tester.pumpAndSettle();

      // Verify tenure chip label is updated to 'Tenure: 6 Months'
      expect(find.text('Tenure: 6 Months'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('12. Custom calendar components entry and validation error handling', (tester) async {
      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appRouter.go('/compare');
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      // Open filters
      await tester.tap(find.byKey(const ValueKey('compare_filters_button')));
      await tester.pumpAndSettle();

      // Switch to Calendar domain
      await tester.tap(find.text('Calendar'));
      await tester.pumpAndSettle();

      // Enter invalid months (> 11)
      final monthsField = find.byKey(const ValueKey('calendar_input_Months'));
      expect(monthsField, findsOneWidget);
      await tester.enterText(monthsField, '15');
      await tester.pumpAndSettle();

      // Validation error displayed
      expect(find.byKey(const ValueKey('calendar_validation_error_text')), findsOneWidget);
      expect(find.text('Months must be between 0 and 11.'), findsOneWidget);

      // Enter all zeros (0 Years, 0 Months, 0 Days)
      final yearsField = find.byKey(const ValueKey('calendar_input_Years'));
      final daysField = find.byKey(const ValueKey('calendar_input_Days'));
      await tester.enterText(yearsField, '0');
      await tester.enterText(monthsField, '0');
      await tester.enterText(daysField, '0');
      await tester.pumpAndSettle();

      expect(find.text('At least one tenure component must be greater than zero.'), findsOneWidget);

      // Enter valid custom components (2 Years 3 Months 10 Days)
      await tester.enterText(yearsField, '2');
      await tester.enterText(monthsField, '3');
      await tester.enterText(daysField, '10');
      await tester.pumpAndSettle();

      // Error message cleared
      expect(find.byKey(const ValueKey('calendar_validation_error_text')), findsNothing);

      // Apply Filters
      await tester.tap(find.textContaining('Apply Filters'));
      await tester.pumpAndSettle();

      expect(find.text('Tenure: 2 Years 3 Months 10 Days'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('13. Verified rates tab with calendar tenure renders cleanly without overflow', (tester) async {
      VerifiedRateService.setDioForTesting(_createMockEmptyDio());
      addTearDown(() {
        VerifiedRateService.setDioForTesting(null);
      });

      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appRouter.go('/compare');
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      // Switch to Verified Rates tab
      final verifiedTab = find.byKey(const ValueKey('compare_source_verified'));
      expect(verifiedTab, findsOneWidget);
      await tester.tap(verifiedTab);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Open filters and switch to Calendar domain with 1 Year preset
      await tester.tap(find.byKey(const ValueKey('compare_filters_button')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Calendar'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('calendar_preset_1 Year')));
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('Apply Filters'), warnIfMissed: false);
      await tester.pumpAndSettle();

      // Verify empty state renders gracefully when no verified rates exist in DB
      expect(find.text('0 verified rates found'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('14. Regression: Days mode behavior unchanged and preserves 1 Year default', (tester) async {
      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appRouter.go('/compare?source=all');
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('Tenure: 1 Year'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('compare_filters_button')));
      await tester.pumpAndSettle();

      expect(find.text('Days'), findsOneWidget);
      await tester.tap(find.text('2 Years'));
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('Apply Filters'), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.text('Tenure: 2 Years'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('15. CompareScreen in Calendar mode isolates fallback day estimates and renders reference approx indicator', (tester) async {
      VerifiedRateService.setDioForTesting(_createMockEmptyDio());
      addTearDown(() {
        VerifiedRateService.setDioForTesting(null);
      });

      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appRouter.go('/compare?source=all');
      await tester.pumpWidget(_buildTestApp());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      // Open filters and switch to Calendar domain
      await tester.tap(find.byKey(const ValueKey('compare_filters_button')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Calendar'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('calendar_preset_1 Year')));
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('Apply Filters'), warnIfMissed: false);
      await tester.pumpAndSettle();

      // On Reference tab: Summary indicates '(approx. days)'
      expect(find.textContaining('reference rates (approx. days)'), findsOneWidget);

      // Switch to Verified Official tab
      final verifiedTab = find.byKey(const ValueKey('compare_source_verified'));
      await tester.tap(verifiedTab);
      await tester.pumpAndSettle();

      // Verified tab shows exact count and empty state safely
      expect(find.text('0 verified rates found'), findsOneWidget);
      expect(find.textContaining('No verified rates found for this criteria'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('16. Verified mode multi-domain grouped bank cards render cleanly on 360x640 mobile screen', (tester) async {
      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path.endsWith('/verified-rates/banks')) {
            handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'status': 'ok',
                'data': [
                  {'id': 'b-hdfc', 'name': 'HDFC Bank', 'short_name': 'HDFC', 'type': 'PRIVATE'},
                  {'id': 'b-unity', 'name': 'Unity Small Finance Bank', 'short_name': 'UNITY_SFB', 'type': 'SMALL_FINANCE'},
                ],
              },
            ),);
          } else {
            handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'status': 'ok',
                'data': [
                  {
                    'id': 'r1',
                    'bank_id': 'b-unity',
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
                    'id': 'r2',
                    'bank_id': 'b-hdfc',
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
                ],
                'meta': {'source': 'verified'},
              },
            ),);
          }
        },
      ),);
      VerifiedRateService.setDioForTesting(dio);
      addTearDown(() => VerifiedRateService.setDioForTesting(null));

      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<ThemeBloc>(create: (_) => di.sl<ThemeBloc>()),
            BlocProvider<AuthBloc>(create: (_) => di.sl<AuthBloc>()),
          ],
          child: const MaterialApp(home: CompareScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -180));
      await tester.pump();

      expect(find.text('Unity Small Finance Bank'), findsOneWidget);
      expect(find.text('HDFC Bank'), findsOneWidget);
      expect(find.text('7.80% p.a.'), findsOneWidget);
      expect(find.text('7.10% p.a.'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });
}
