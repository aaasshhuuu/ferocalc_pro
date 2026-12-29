import 'package:dio/dio.dart';
import 'package:fincalc_pro/core/services/ad_service.dart';
import 'package:fincalc_pro/core/services/verified_rate_service.dart';
import 'package:fincalc_pro/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:fincalc_pro/features/compare/presentation/screens/compare_screen.dart';
import 'package:fincalc_pro/features/compare/presentation/widgets/compare_native_ad_card.dart';
import 'package:fincalc_pro/features/theme/bloc/theme_bloc.dart';
import 'package:fincalc_pro/injection_container.dart' as di;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final AdService adService = AdService.instance;

  setUp(() {
    adService.resetForTesting();
  });

  tearDown(() {
    adService.resetForTesting();
  });

  group('AdService Unit ID Selection & Safety', () {
    test('returns Google test unit IDs in debug/test mode and production IDs in release mode', () {
      AdService.debugReleaseModeOverride = false;
      expect(
        AdService.bannerAdUnitId,
        'ca-app-pub-3940256099942544/6300978111',
      );
      expect(
        AdService.interstitialAdUnitId,
        'ca-app-pub-3940256099942544/1033173712',
      );
      expect(
        AdService.nativeAdUnitId,
        'ca-app-pub-3940256099942544/2247696110',
      );
      expect(
        AdService.appOpenAdUnitId,
        'ca-app-pub-3940256099942544/9257395921',
      );

      AdService.debugReleaseModeOverride = true;
      expect(
        AdService.bannerAdUnitId,
        'ca-app-pub-6265679606207808/1405598858',
      );
      expect(
        AdService.interstitialAdUnitId,
        'ca-app-pub-6265679606207808/7076335691',
      );
      expect(
        AdService.nativeAdUnitId,
        'ca-app-pub-6265679606207808/7309491177',
      );
      expect(
        AdService.appOpenAdUnitId,
        'ca-app-pub-6265679606207808/6831299824',
      );
    });

    test('disables ads in flutter test and when testModeDisableAds is true', () async {
      expect(adService.isAdsEnabled, isFalse);

      bool completed = false;
      adService.showInterstitialIfEligible(onComplete: () => completed = true);
      expect(completed, isTrue);

      adService.configureForTesting(platformSupportedOverride: true);
      expect(adService.isAdsEnabled, isTrue);

      AdService.testModeDisableAds = true;
      expect(adService.isAdsEnabled, isFalse);

      bool initialized = false;
      adService.configureForTesting(
        platformSupportedOverride: true,
        mobileAdsInitializerOverride: () async {
          initialized = true;
        },
      );
      await adService.initialize();
      expect(initialized, isFalse);
    });
  });

  group('AdService Interstitial Frequency & Policy Rules', () {
    test('enforces first-action-free, 2nd-subsequent cadence, 150s cooldown, session cap 6, and non-blocking fallback', () async {
      DateTime currentTime = DateTime(2026, 11, 28, 10, 0, 0);
      int interstitialLoads = 0;
      int interstitialShows = 0;
      int interstitialDisposes = 0;
      bool nextLoadShouldFail = false;

      adService.configureForTesting(
        clock: () => currentTime,
        platformSupportedOverride: true,
        mobileAdsInitializerOverride: () async {},
        interstitialLoaderOverride: ({
          required String adUnitId,
          required void Function(TestableFullScreenAd ad) onLoaded,
          required void Function(Object error) onFailedToLoad,
        }) async {
          interstitialLoads++;
          if (nextLoadShouldFail) {
            onFailedToLoad('simulated load error');
            return;
          }
          onLoaded(
            TestableFullScreenAd(
              onShow: ({
                required VoidCallback onShowed,
                required VoidCallback onDismissed,
                required void Function(Object error) onFailedToShow,
              }) {
                interstitialShows++;
                onShowed();
                onDismissed();
              },
              onDispose: () => interstitialDisposes++,
            ),
          );
        },
        appOpenLoaderOverride: ({
          required String adUnitId,
          required void Function(TestableFullScreenAd ad) onLoaded,
          required void Function(Object error) onFailedToLoad,
        }) async {},
      );

      await adService.initialize();
      expect(interstitialLoads, 1);
      expect(adService.hasLoadedInterstitial, isTrue);

      int completedCount = 0;

      // Action #1: ALWAYS free even though ad is preloaded
      adService.showInterstitialIfEligible(onComplete: () => completedCount++);
      expect(completedCount, 1);
      expect(interstitialShows, 0);

      // Action #2 (1st subsequent): does not show
      adService.showInterstitialIfEligible(onComplete: () => completedCount++);
      expect(completedCount, 2);
      expect(interstitialShows, 0);

      // Action #3 (2nd subsequent): eligible -> shows #1, reloads in background
      adService.showInterstitialIfEligible(onComplete: () => completedCount++);
      expect(completedCount, 3);
      expect(interstitialShows, 1);
      expect(interstitialDisposes, 1);
      expect(adService.sessionInterstitialCount, 1);
      expect(adService.hasLoadedInterstitial, isTrue);

      // Advance only 149 seconds (< 150s cooldown): Action #4 (not eligible) & Action #5 (eligible cadence, blocked by cooldown)
      currentTime = currentTime.add(const Duration(seconds: 149));
      adService.showInterstitialIfEligible(onComplete: () => completedCount++);
      adService.showInterstitialIfEligible(onComplete: () => completedCount++);
      expect(completedCount, 5);
      expect(interstitialShows, 1);

      // Advance 1 more second (total 150s): Action #6 (odd subsequent), Action #7 (shows #2!)
      currentTime = currentTime.add(const Duration(seconds: 1));
      adService.showInterstitialIfEligible(onComplete: () => completedCount++);
      expect(interstitialShows, 1);
      adService.showInterstitialIfEligible(onComplete: () => completedCount++);
      expect(completedCount, 7);
      expect(interstitialShows, 2);
      expect(adService.sessionInterstitialCount, 2);

      // Show 4 more interstitials (reaching session cap of 6)
      for (int i = 0; i < 4; i++) {
        currentTime = currentTime.add(const Duration(seconds: 150));
        adService.showInterstitialIfEligible(onComplete: () => completedCount++);
        adService.showInterstitialIfEligible(onComplete: () => completedCount++);
      }
      expect(adService.sessionInterstitialCount, 6);
      expect(interstitialShows, 6);

      // Further eligible actions after session cap of 6 never show
      currentTime = currentTime.add(const Duration(minutes: 10));
      adService.showInterstitialIfEligible(onComplete: () => completedCount++);
      adService.showInterstitialIfEligible(onComplete: () => completedCount++);
      expect(interstitialShows, 6);
      expect(completedCount, 17);

      // Reset and test immediate onComplete fallback when ad is NOT loaded
      adService.resetForTesting();
      nextLoadShouldFail = true;
      adService.configureForTesting(
        clock: () => currentTime,
        platformSupportedOverride: true,
        mobileAdsInitializerOverride: () async {},
        interstitialLoaderOverride: ({
          required String adUnitId,
          required void Function(TestableFullScreenAd ad) onLoaded,
          required void Function(Object error) onFailedToLoad,
        }) async {
          onFailedToLoad('offline');
        },
        appOpenLoaderOverride: ({
          required String adUnitId,
          required void Function(TestableFullScreenAd ad) onLoaded,
          required void Function(Object error) onFailedToLoad,
        }) async {},
      );
      await adService.initialize();
      expect(adService.hasLoadedInterstitial, isFalse);

      int fallbackCalls = 0;
      adService.showInterstitialIfEligible(onComplete: () => fallbackCalls++);
      adService.showInterstitialIfEligible(onComplete: () => fallbackCalls++);
      adService.showInterstitialIfEligible(onComplete: () => fallbackCalls++);
      expect(fallbackCalls, 3);
    });

    testWidgets('retries failed interstitial preload up to max 3 retries with backoff and recovers on failure-to-show', (WidgetTester tester) async {
      int loadAttempts = 0;
      bool shouldFailLoad = true;
      bool shouldFailShow = false;

      adService.configureForTesting(
        platformSupportedOverride: true,
        mobileAdsInitializerOverride: () async {},
        interstitialLoaderOverride: ({
          required String adUnitId,
          required void Function(TestableFullScreenAd ad) onLoaded,
          required void Function(Object error) onFailedToLoad,
        }) async {
          loadAttempts++;
          if (shouldFailLoad) {
            onFailedToLoad('network');
            return;
          }
          onLoaded(
            TestableFullScreenAd(
              onShow: ({
                required VoidCallback onShowed,
                required VoidCallback onDismissed,
                required void Function(Object error) onFailedToShow,
              }) {
                if (shouldFailShow) {
                  onFailedToShow('render error');
                } else {
                  onShowed();
                  onDismissed();
                }
              },
              onDispose: () {},
            ),
          );
        },
        appOpenLoaderOverride: ({
          required String adUnitId,
          required void Function(TestableFullScreenAd ad) onLoaded,
          required void Function(Object error) onFailedToLoad,
        }) async {},
      );

      await adService.initialize();
      await tester.pump();
      expect(loadAttempts, 1);
      expect(adService.interstitialRetryAttempts, 1);

      // Retry 1 at 2s, retry 2 at 4s, retry 3 at 8s -> total 4 attempts (initial + 3 retries)
      await tester.pump(const Duration(seconds: 2));
      expect(loadAttempts, 2);
      await tester.pump(const Duration(seconds: 4));
      expect(loadAttempts, 3);
      await tester.pump(const Duration(seconds: 8));
      expect(loadAttempts, 4);

      // No further automatic retries after max 3
      await tester.pump(const Duration(minutes: 5));
      expect(loadAttempts, 4);

      // Now allow loading and verify onFailedToShow still calls onComplete and does not consume cap
      shouldFailLoad = false;
      shouldFailShow = true;
      await adService.preloadInterstitialAd();
      await tester.pump();
      expect(adService.hasLoadedInterstitial, isTrue);

      int completed = 0;
      adService.showInterstitialIfEligible(onComplete: () => completed++); // #1 free
      adService.showInterstitialIfEligible(onComplete: () => completed++); // #2 skip
      adService.showInterstitialIfEligible(onComplete: () => completed++); // #3 fails to show
      expect(completed, 3);
      expect(adService.sessionInterstitialCount, 0);
      expect(adService.isShowingFullScreenAd, isFalse);
    });
  });

  group('AdService Warm-Start App Open Ad Rules', () {
    test('blocks cold launch, enforces 20-minute background threshold, 3-minute cooldown, and 4-hour expiry', () async {
      DateTime currentTime = DateTime(2026, 11, 28, 12, 0, 0);
      int appOpenLoads = 0;
      int appOpenShows = 0;
      int appOpenDisposes = 0;
      int interstitialShows = 0;

      adService.configureForTesting(
        clock: () => currentTime,
        platformSupportedOverride: true,
        mobileAdsInitializerOverride: () async {},
        interstitialLoaderOverride: ({
          required String adUnitId,
          required void Function(TestableFullScreenAd ad) onLoaded,
          required void Function(Object error) onFailedToLoad,
        }) async {
          onLoaded(
            TestableFullScreenAd(
              onShow: ({
                required VoidCallback onShowed,
                required VoidCallback onDismissed,
                required void Function(Object error) onFailedToShow,
              }) {
                interstitialShows++;
                onShowed();
                onDismissed();
              },
              onDispose: () {},
            ),
          );
        },
        appOpenLoaderOverride: ({
          required String adUnitId,
          required void Function(TestableFullScreenAd ad) onLoaded,
          required void Function(Object error) onFailedToLoad,
        }) async {
          appOpenLoads++;
          onLoaded(
            TestableFullScreenAd(
              onShow: ({
                required VoidCallback onShowed,
                required VoidCallback onDismissed,
                required void Function(Object error) onFailedToShow,
              }) {
                appOpenShows++;
                onShowed();
                onDismissed();
              },
              onDispose: () => appOpenDisposes++,
            ),
          );
        },
      );

      await adService.initialize();
      expect(appOpenLoads, 1);
      expect(adService.hasLoadedAppOpenAd, isTrue);

      // 1. Cold launch resume (no prior paused state) MUST NEVER show
      expect(adService.onAppResumed(), isFalse);
      expect(appOpenShows, 0);

      // 2. Background for 19m 59s (< 20 minutes) -> MUST NOT show
      adService.onAppPaused();
      currentTime = currentTime.add(const Duration(minutes: 19, seconds: 59));
      expect(adService.onAppResumed(), isFalse);
      expect(appOpenShows, 0);

      // 3. Background for 20 minutes -> SHOWS and reloads next ad
      adService.onAppPaused();
      currentTime = currentTime.add(const Duration(minutes: 20));
      expect(adService.onAppResumed(), isTrue);
      expect(appOpenShows, 1);
      expect(appOpenDisposes, 1);
      expect(appOpenLoads, 2);

      // 4. Shared full-screen cooldown: backgrounded for 20m, but a full-screen
      //    interstitial showed 2m before resume (< 3m cooldown) -> App Open blocked
      adService.onAppPaused();
      currentTime = currentTime.add(const Duration(minutes: 18));
      adService.showInterstitialIfEligible(onComplete: () {}); // #1 free
      adService.showInterstitialIfEligible(onComplete: () {}); // #2 skip
      adService.showInterstitialIfEligible(onComplete: () {}); // #3 shows at +18m
      expect(interstitialShows, 1);

      currentTime = currentTime.add(const Duration(minutes: 2)); // +20m paused, +2m since interstitial
      expect(adService.onAppResumed(), isFalse);
      expect(appOpenShows, 1);

      // Once >= 3 minutes have passed since last full-screen ad, warm resume shows App Open
      adService.onAppPaused();
      currentTime = currentTime.add(const Duration(minutes: 20));
      expect(adService.onAppResumed(), isTrue);
      expect(appOpenShows, 2);
      expect(appOpenLoads, 3);

      // 5. 4-hour AdMob expiry: ad loaded at currentTime; advance 4 hours while backgrounded
      adService.onAppPaused();
      currentTime = currentTime.add(const Duration(hours: 4));
      expect(adService.onAppResumed(), isFalse);
      expect(appOpenShows, 2); // Expired ad NOT shown
      expect(appOpenDisposes, 3); // Expired ad disposed
      expect(appOpenLoads, 4); // Fresh App Open ad preloaded

      // 6. Freshly reloaded ad shows when backgrounded < 4 hours (3h 59m >= 20m)
      adService.onAppPaused();
      currentTime = currentTime.add(const Duration(hours: 3, minutes: 59));
      expect(adService.onAppResumed(), isTrue);
      expect(appOpenShows, 3);
    });

    test('blocks App Open and Interstitial when another full-screen ad is currently showing', () async {
      DateTime currentTime = DateTime(2026, 11, 28, 12, 0, 0);
      VoidCallback? dismissActiveAd;
      int appOpenShows = 0;
      int interstitialShows = 0;

      adService.configureForTesting(
        clock: () => currentTime,
        platformSupportedOverride: true,
        mobileAdsInitializerOverride: () async {},
        interstitialLoaderOverride: ({
          required String adUnitId,
          required void Function(TestableFullScreenAd ad) onLoaded,
          required void Function(Object error) onFailedToLoad,
        }) async {
          onLoaded(
            TestableFullScreenAd(
              onShow: ({
                required VoidCallback onShowed,
                required VoidCallback onDismissed,
                required void Function(Object error) onFailedToShow,
              }) {
                interstitialShows++;
                onShowed();
                dismissActiveAd = onDismissed;
              },
              onDispose: () {},
            ),
          );
        },
        appOpenLoaderOverride: ({
          required String adUnitId,
          required void Function(TestableFullScreenAd ad) onLoaded,
          required void Function(Object error) onFailedToLoad,
        }) async {
          onLoaded(
            TestableFullScreenAd(
              onShow: ({
                required VoidCallback onShowed,
                required VoidCallback onDismissed,
                required void Function(Object error) onFailedToShow,
              }) {
                appOpenShows++;
                onShowed();
                dismissActiveAd = onDismissed;
              },
              onDispose: () {},
            ),
          );
        },
      );

      await adService.initialize();

      // Trigger interstitial #3 and hold it open (do not dismiss yet)
      int completions = 0;
      adService.showInterstitialIfEligible(onComplete: () => completions++); // #1 free
      adService.showInterstitialIfEligible(onComplete: () => completions++); // #2 skip
      adService.showInterstitialIfEligible(onComplete: () => completions++); // #3 opens!
      expect(interstitialShows, 1);
      expect(adService.isShowingFullScreenAd, isTrue);
      expect(completions, 2);

      // While interstitial is showing, App Open resume cannot overlap
      adService.onAppPaused(); // Ignored while full-screen ad is showing
      currentTime = currentTime.add(const Duration(minutes: 25));
      expect(adService.onAppResumed(), isFalse);
      expect(appOpenShows, 0);

      // Dismiss interstitial -> completes action #3 and clears _isShowingFullScreenAd
      dismissActiveAd?.call();
      expect(completions, 3);
      expect(adService.isShowingFullScreenAd, isFalse);

      // Now App Open can pause -> wait 20m -> show
      adService.onAppPaused();
      currentTime = currentTime.add(const Duration(minutes: 20));
      expect(adService.onAppResumed(), isTrue);
      expect(appOpenShows, 1);
      expect(adService.isShowingFullScreenAd, isTrue);

      // While App Open is open, interstitial call never blocks or overlaps
      adService.showInterstitialIfEligible(onComplete: () => completions++); // #4 skip
      adService.showInterstitialIfEligible(onComplete: () => completions++); // #5 blocked by active ad + cooldown
      expect(interstitialShows, 1);
      expect(completions, 5);

      dismissActiveAd?.call();
      expect(adService.isShowingFullScreenAd, isFalse);
    });
  });

  group('CompareScreen Native Ad Slot Placement & Widget Collapse', () {
    test('places native ad cards only after 4th (>=5 banks) and 10th (>=11 banks) verified banks', () {
      expect(CompareScreen.verifiedListItemCount(0), 0);
      expect(CompareScreen.verifiedListItemCount(4), 4);
      expect(CompareScreen.verifiedListItemCount(5), 6);
      expect(CompareScreen.verifiedListItemCount(10), 11);
      expect(CompareScreen.verifiedListItemCount(11), 13);
      expect(CompareScreen.verifiedListItemCount(16), 18);

      // 4 banks -> no ad slots
      for (int i = 0; i < 4; i++) {
        final item = CompareScreen.resolveVerifiedListItem(i, 4);
        expect(item.isAd, isFalse);
        expect(item.bankIndex, i);
      }

      // 5 banks -> slot 1 at index 4, 5th bank at index 5
      expect(CompareScreen.resolveVerifiedListItem(3, 5), (isAd: false, slotNumber: 0, bankIndex: 3));
      expect(CompareScreen.resolveVerifiedListItem(4, 5), (isAd: true, slotNumber: 1, bankIndex: -1));
      expect(CompareScreen.resolveVerifiedListItem(5, 5), (isAd: false, slotNumber: 0, bankIndex: 4));

      // 11 banks -> slot 1 at index 4, 10th bank at index 10, slot 2 at index 11, 11th bank at index 12
      expect(CompareScreen.resolveVerifiedListItem(4, 11), (isAd: true, slotNumber: 1, bankIndex: -1));
      expect(CompareScreen.resolveVerifiedListItem(10, 11), (isAd: false, slotNumber: 0, bankIndex: 9));
      expect(CompareScreen.resolveVerifiedListItem(11, 11), (isAd: true, slotNumber: 2, bankIndex: -1));
      expect(CompareScreen.resolveVerifiedListItem(12, 11), (isAd: false, slotNumber: 0, bankIndex: 10));
    });

    testWidgets('CompareNativeAdCard collapses to SizedBox.shrink in widget tests without empty gaps', (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      if (!GetIt.I.isRegistered<ThemeBloc>()) {
        await di.init();
      }

      final List<Map<String, dynamic>> mockBanks = List<Map<String, dynamic>>.generate(
        12,
        (int i) => <String, dynamic>{
          'id': 'bank-$i',
          'name': 'Bank ${i.toString().padLeft(2, '0')}',
          'short_name': 'B$i',
          'type': 'PRIVATE',
        },
      );
      final List<Map<String, dynamic>> mockRates = List<Map<String, dynamic>>.generate(
        12,
        (int i) => <String, dynamic>{
          'id': 'rate-$i',
          'bank_id': 'bank-$i',
          'bank_name': 'Bank ${i.toString().padLeft(2, '0')}',
          'bank_short_name': 'B$i',
          'customer_type': 'REGULAR',
          'tenure_domain': 'DAYS',
          'min_tenure_days': 365,
          'max_tenure_days': 365,
          'min_deposit': 1000,
          'interest_rate': 7.50 - (i * 0.1),
          'is_callable': true,
          'compounding_frequency': 'QUARTERLY',
          'effective_from': '2026-11-27T00:00:00Z',
        },
      );

      final Dio dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (RequestOptions options, RequestInterceptorHandler handler) {
            if (options.path.endsWith('/verified-rates/banks')) {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 200,
                  data: <String, dynamic>{'status': 'ok', 'data': mockBanks},
                ),
              );
            } else {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 200,
                  data: <String, dynamic>{
                    'status': 'ok',
                    'data': mockRates,
                    'meta': <String, dynamic>{'source': 'verified'},
                  },
                ),
              );
            }
          },
        ),
      );

      VerifiedRateService.setDioForTesting(dio);
      addTearDown(() => VerifiedRateService.setDioForTesting(null));

      tester.view.physicalSize = const Size(412, 915);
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

      // Scroll through the verified list so both slot 1 and slot 2 build
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
      await tester.pump();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
      await tester.pump();

      final Finder adCards = find.byType(CompareNativeAdCard);
      expect(adCards, findsAtLeastNWidgets(1));
      for (final Element element in adCards.evaluate()) {
        expect(element.size!.height, 0.0);
      }
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });

  group('AdService Mediation AdapterStatus Logging & Post-Frame Init', () {
    test('logs each AdapterStatus cleanly when debug mode is enabled and suppresses in release mode', () async {
      final List<String> logs = <String>[];
      final InitializationStatus mockStatus = InitializationStatus(
        <String, AdapterStatus>{
          'com.google.android.gms.ads.MobileAds': AdapterStatus(
            AdapterInitializationState.ready,
            'AdMob initialized',
            0.042,
          ),
          'com.google.ads.mediation.facebook.FacebookMediationAdapter':
              AdapterStatus(
            AdapterInitializationState.ready,
            'Meta Audience Network ready',
            0.125,
          ),
          'com.google.ads.mediation.unity.UnityMediationAdapter':
              AdapterStatus(
            AdapterInitializationState.notReady,
            'Unity Ads awaiting game ID from AdMob UI',
            0.015,
          ),
        },
      );

      // 1. Debug mode enabled -> logs every adapter status
      adService.configureForTesting(
        platformSupportedOverride: true,
        debugModeOverride: true,
        debugLogOverride: logs.add,
        mobileAdsStatusInitializerOverride: () async => mockStatus,
        interstitialLoaderOverride: ({
          required String adUnitId,
          required void Function(TestableFullScreenAd ad) onLoaded,
          required void Function(Object error) onFailedToLoad,
        }) async {},
        appOpenLoaderOverride: ({
          required String adUnitId,
          required void Function(TestableFullScreenAd ad) onLoaded,
          required void Function(Object error) onFailedToLoad,
        }) async {},
      );

      await adService.initialize();
      expect(adService.lastAdapterStatuses.length, 3);
      expect(logs.length, 3);
      expect(
        logs.any(
          (String m) =>
              m.contains('FacebookMediationAdapter') && m.contains('state=ready'),
        ),
        isTrue,
      );
      expect(
        logs.any(
          (String m) =>
              m.contains('UnityMediationAdapter') && m.contains('state=notReady'),
        ),
        isTrue,
      );

      // 2. Release mode (debugModeOverride: false) -> suppresses adapter status logs
      adService.resetForTesting();
      logs.clear();
      adService.configureForTesting(
        platformSupportedOverride: true,
        debugModeOverride: false,
        debugLogOverride: logs.add,
        mobileAdsStatusInitializerOverride: () async => mockStatus,
        interstitialLoaderOverride: ({
          required String adUnitId,
          required void Function(TestableFullScreenAd ad) onLoaded,
          required void Function(Object error) onFailedToLoad,
        }) async {},
        appOpenLoaderOverride: ({
          required String adUnitId,
          required void Function(TestableFullScreenAd ad) onLoaded,
          required void Function(Object error) onFailedToLoad,
        }) async {},
      );

      await adService.initialize();
      expect(adService.lastAdapterStatuses.length, 3);
      expect(logs, isEmpty);
    });

    testWidgets('scheduleInitializePostFrame initializes asynchronously after first frame without blocking', (WidgetTester tester) async {
      bool initStarted = false;
      adService.configureForTesting(
        platformSupportedOverride: true,
        debugModeOverride: false,
        mobileAdsStatusInitializerOverride: () async {
          initStarted = true;
          return InitializationStatus(<String, AdapterStatus>{});
        },
        interstitialLoaderOverride: ({
          required String adUnitId,
          required void Function(TestableFullScreenAd ad) onLoaded,
          required void Function(Object error) onFailedToLoad,
        }) async {},
        appOpenLoaderOverride: ({
          required String adUnitId,
          required void Function(TestableFullScreenAd ad) onLoaded,
          required void Function(Object error) onFailedToLoad,
        }) async {},
      );

      adService.scheduleInitializePostFrame();
      // Must NOT run synchronously before the post-frame callback fires
      expect(initStarted, isFalse);

      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      await tester.pump();

      expect(initStarted, isTrue);
    });
  });
}
