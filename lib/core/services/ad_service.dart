import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

typedef AdShowCallback = void Function({
  required VoidCallback onShowed,
  required VoidCallback onDismissed,
  required void Function(Object error) onFailedToShow,
});

typedef FullScreenAdLoader = Future<void> Function({
  required String adUnitId,
  required void Function(TestableFullScreenAd ad) onLoaded,
  required void Function(Object error) onFailedToLoad,
});

/// Lightweight wrapper around a loaded full-screen ad so production GMA ads
/// and unit-test doubles share the exact same lifecycle and gating logic.
@visibleForTesting
class TestableFullScreenAd {
  TestableFullScreenAd({
    required this.onShow,
    required this.onDispose,
  });

  final AdShowCallback onShow;
  final VoidCallback onDispose;
}

class _LoadedFullScreenAd {
  _LoadedFullScreenAd({
    required this.loadedAt,
    required this.show,
    required this.dispose,
  });

  final DateTime loadedAt;
  final AdShowCallback show;
  final VoidCallback dispose;
}

/// Centralized, policy-safe AdMob manager for FeroCalc.
class AdService {
  factory AdService() => instance;

  AdService._internal();

  static final AdService instance = AdService._internal();

  // Production AdMob Unit IDs
  static const String _prodBannerAdUnitId =
      'ca-app-pub-6265679606207808/1405598858';
  static const String _prodInterstitialAdUnitId =
      'ca-app-pub-6265679606207808/7076335691';
  static const String _prodNativeAdUnitId =
      'ca-app-pub-6265679606207808/7309491177';
  static const String _prodAppOpenAdUnitId =
      'ca-app-pub-6265679606207808/6831299824';

  // Google Official Sample / Test AdMob Unit IDs
  static const String _testBannerAdUnitId =
      'ca-app-pub-3940256099942544/6300978111';
  static const String _testInterstitialAdUnitId =
      'ca-app-pub-3940256099942544/1033173712';
  static const String _testNativeAdUnitId =
      'ca-app-pub-3940256099942544/2247696110';
  static const String _testAppOpenAdUnitId =
      'ca-app-pub-3940256099942544/9257395921';

  // Policy & frequency-capping limits
  static const Duration interstitialCooldown = Duration(seconds: 150);
  static const int maxSessionInterstitials = 6;
  static const int maxInterstitialLoadRetries = 3;
  static const Duration appOpenBackgroundThreshold = Duration(minutes: 20);
  static const Duration appOpenFullScreenCooldown = Duration(minutes: 3);
  static const Duration appOpenMaxCacheAge = Duration(hours: 4);
  static const int maxAppOpenLoadRetries = 3;

  /// Explicit test-mode disable flag so automated tests never touch platform channels.
  static bool testModeDisableAds = false;

  @visibleForTesting
  static bool? debugReleaseModeOverride;

  @visibleForTesting
  static bool? debugPlatformSupportedOverride;

  static bool get _effectiveReleaseMode =>
      debugReleaseModeOverride ?? kReleaseMode;

  static String get bannerAdUnitId =>
      _effectiveReleaseMode ? _prodBannerAdUnitId : _testBannerAdUnitId;

  static String get interstitialAdUnitId => _effectiveReleaseMode
      ? _prodInterstitialAdUnitId
      : _testInterstitialAdUnitId;

  static String get nativeAdUnitId =>
      _effectiveReleaseMode ? _prodNativeAdUnitId : _testNativeAdUnitId;

  static String get appOpenAdUnitId =>
      _effectiveReleaseMode ? _prodAppOpenAdUnitId : _testAppOpenAdUnitId;

  static bool get _isFlutterTestEnvironment =>
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  /// True only on Android/iOS outside web and test harnesses unless explicitly
  /// overridden for unit testing with mock loaders.
  bool get isSupportedPlatform {
    if (testModeDisableAds || kIsWeb) return false;
    if (debugPlatformSupportedOverride != null) {
      return debugPlatformSupportedOverride!;
    }
    if (_isFlutterTestEnvironment) return false;
    return Platform.isAndroid || Platform.isIOS;
  }

  bool get isAdsEnabled => isSupportedPlatform;

  // Shared full-screen ad tracker (Interstitial + App Open)
  bool _isShowingFullScreenAd = false;
  DateTime? _lastFullScreenAdShownAt;

  // Interstitial state
  _LoadedFullScreenAd? _interstitialAd;
  bool _isLoadingInterstitial = false;
  int _interstitialRetryAttempt = 0;
  Timer? _interstitialRetryTimer;
  int _highIntentActionCount = 0;
  int _sessionInterstitialCount = 0;

  // App Open state
  _LoadedFullScreenAd? _appOpenAd;
  bool _isLoadingAppOpen = false;
  int _appOpenRetryAttempt = 0;
  Timer? _appOpenRetryTimer;
  DateTime? _backgroundedAt;

  bool _isInitialized = false;

  // Testing hooks
  DateTime Function() _clock = DateTime.now;
  Future<void> Function()? _mobileAdsInitializerOverride;
  Future<InitializationStatus> Function()? _mobileAdsStatusInitializerOverride;
  void Function(String message)? _debugLogOverride;
  bool? _debugModeOverride;
  Map<String, AdapterStatus> _lastAdapterStatuses =
      const <String, AdapterStatus>{};
  FullScreenAdLoader? _interstitialLoaderOverride;
  FullScreenAdLoader? _appOpenLoaderOverride;

  bool get isShowingFullScreenAd => _isShowingFullScreenAd;
  DateTime? get lastFullScreenAdShownAt => _lastFullScreenAdShownAt;

  @visibleForTesting
  Map<String, AdapterStatus> get lastAdapterStatuses => _lastAdapterStatuses;

  @visibleForTesting
  int get highIntentActionCount => _highIntentActionCount;

  @visibleForTesting
  int get sessionInterstitialCount => _sessionInterstitialCount;

  @visibleForTesting
  int get interstitialRetryAttempts => _interstitialRetryAttempt;

  @visibleForTesting
  int get appOpenRetryAttempts => _appOpenRetryAttempt;

  @visibleForTesting
  bool get hasLoadedInterstitial => _interstitialAd != null;

  @visibleForTesting
  bool get hasLoadedAppOpenAd => _appOpenAd != null;

  @visibleForTesting
  DateTime? get backgroundedAt => _backgroundedAt;

  DateTime _now() => _clock();

  @visibleForTesting
  void configureForTesting({
    DateTime Function()? clock,
    bool? platformSupportedOverride,
    Future<void> Function()? mobileAdsInitializerOverride,
    Future<InitializationStatus> Function()? mobileAdsStatusInitializerOverride,
    void Function(String message)? debugLogOverride,
    bool? debugModeOverride,
    FullScreenAdLoader? interstitialLoaderOverride,
    FullScreenAdLoader? appOpenLoaderOverride,
  }) {
    _clock = clock ?? DateTime.now;
    debugPlatformSupportedOverride = platformSupportedOverride;
    _mobileAdsInitializerOverride = mobileAdsInitializerOverride;
    _mobileAdsStatusInitializerOverride = mobileAdsStatusInitializerOverride;
    _debugLogOverride = debugLogOverride;
    _debugModeOverride = debugModeOverride;
    _interstitialLoaderOverride = interstitialLoaderOverride;
    _appOpenLoaderOverride = appOpenLoaderOverride;
  }

  @visibleForTesting
  void resetForTesting() {
    _interstitialRetryTimer?.cancel();
    _interstitialRetryTimer = null;
    _appOpenRetryTimer?.cancel();
    _appOpenRetryTimer = null;

    _interstitialAd?.dispose();
    _interstitialAd = null;
    _appOpenAd?.dispose();
    _appOpenAd = null;

    _isShowingFullScreenAd = false;
    _lastFullScreenAdShownAt = null;
    _isLoadingInterstitial = false;
    _isLoadingAppOpen = false;
    _interstitialRetryAttempt = 0;
    _appOpenRetryAttempt = 0;
    _highIntentActionCount = 0;
    _sessionInterstitialCount = 0;
    _backgroundedAt = null;
    _isInitialized = false;

    _clock = DateTime.now;
    _mobileAdsInitializerOverride = null;
    _mobileAdsStatusInitializerOverride = null;
    _debugLogOverride = null;
    _debugModeOverride = null;
    _lastAdapterStatuses = const <String, AdapterStatus>{};
    _interstitialLoaderOverride = null;
    _appOpenLoaderOverride = null;
    debugReleaseModeOverride = null;
    debugPlatformSupportedOverride = null;
    testModeDisableAds = false;
  }

  void _logDebug(String message) {
    final bool isDebug = _debugModeOverride ?? kDebugMode;
    if (!isDebug) return;
    if (_debugLogOverride != null) {
      _debugLogOverride!(message);
    } else {
      debugPrint(message);
    }
  }

  void _logAdapterStatuses(InitializationStatus status) {
    _lastAdapterStatuses = Map<String, AdapterStatus>.unmodifiable(
      status.adapterStatuses,
    );
    final bool isDebug = _debugModeOverride ?? kDebugMode;
    if (!isDebug) {
      return;
    }
    if (status.adapterStatuses.isEmpty) {
      _logDebug('AdMob mediation initialized (0 adapter statuses reported).');
      return;
    }
    for (final MapEntry<String, AdapterStatus> entry
        in status.adapterStatuses.entries) {
      final AdapterStatus adapter = entry.value;
      _logDebug(
        'AdMob adapter [${entry.key}] '
        'state=${adapter.state.name} '
        'latency=${adapter.latency.toStringAsFixed(3)}s '
        'description="${adapter.description}"',
      );
    }
  }

  /// Schedules non-blocking post-frame Mobile Ads initialization so app startup
  /// and first-frame rendering never wait on AdMob or mediation adapters.
  void scheduleInitializePostFrame() {
    if (!isAdsEnabled || _isInitialized) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(initialize());
    });
  }

  /// Initializes the Mobile Ads SDK safely and starts background preloading
  /// of one Interstitial and one App Open ad.
  Future<void> initialize() async {
    if (!isAdsEnabled || _isInitialized) return;
    _isInitialized = true;

    try {
      if (_mobileAdsStatusInitializerOverride != null) {
        final InitializationStatus status =
            await _mobileAdsStatusInitializerOverride!();
        _logAdapterStatuses(status);
      } else if (_mobileAdsInitializerOverride != null) {
        await _mobileAdsInitializerOverride!();
      } else {
        final InitializationStatus status =
            await MobileAds.instance.initialize();
        _logAdapterStatuses(status);
      }
    } catch (e) {
      _logDebug('AdMob initialization failed (non-fatal): $e');
      _isInitialized = false;
      return;
    }

    unawaited(preloadInterstitialAd());
    unawaited(preloadAppOpenAd());
  }

  /// Preloads an interstitial ad in the background with bounded retry backoff.
  Future<void> preloadInterstitialAd() async {
    if (!isAdsEnabled || _isLoadingInterstitial || _interstitialAd != null) {
      return;
    }

    _interstitialRetryTimer?.cancel();
    _interstitialRetryTimer = null;
    _isLoadingInterstitial = true;

    void handleLoaded(_LoadedFullScreenAd loadedAd) {
      if (!isAdsEnabled) {
        loadedAd.dispose();
        _isLoadingInterstitial = false;
        return;
      }
      _isLoadingInterstitial = false;
      _interstitialRetryAttempt = 0;
      _interstitialAd?.dispose();
      _interstitialAd = loadedAd;
    }

    void handleFailure(Object error) {
      _isLoadingInterstitial = false;
      _interstitialAd = null;
      debugPrint('Interstitial ad failed to load: $error');
      if (!isAdsEnabled) return;
      if (_interstitialRetryAttempt < maxInterstitialLoadRetries) {
        _interstitialRetryAttempt++;
        final retryDelay = Duration(seconds: 1 << _interstitialRetryAttempt);
        _interstitialRetryTimer?.cancel();
        _interstitialRetryTimer = Timer(retryDelay, () {
          unawaited(preloadInterstitialAd());
        });
      }
    }

    if (_interstitialLoaderOverride != null) {
      await _interstitialLoaderOverride!(
        adUnitId: interstitialAdUnitId,
        onLoaded: (testAd) {
          handleLoaded(
            _LoadedFullScreenAd(
              loadedAt: _now(),
              show: testAd.onShow,
              dispose: testAd.onDispose,
            ),
          );
        },
        onFailedToLoad: handleFailure,
      );
      return;
    }

    try {
      await InterstitialAd.load(
        adUnitId: interstitialAdUnitId,
        request: const AdRequest(),
        adLoadCallback: InterstitialAdLoadCallback(
          onAdLoaded: (InterstitialAd ad) {
            handleLoaded(
              _LoadedFullScreenAd(
                loadedAt: _now(),
                dispose: () => ad.dispose(),
                show: ({
                  required VoidCallback onShowed,
                  required VoidCallback onDismissed,
                  required void Function(Object error) onFailedToShow,
                }) {
                  ad.fullScreenContentCallback =
                      FullScreenContentCallback<InterstitialAd>(
                    onAdShowedFullScreenContent: (_) => onShowed(),
                    onAdDismissedFullScreenContent: (_) => onDismissed(),
                    onAdFailedToShowFullScreenContent: (_, error) =>
                        onFailedToShow(error),
                  );
                  ad.show();
                },
              ),
            );
          },
          onAdFailedToLoad: (LoadAdError error) => handleFailure(error),
        ),
      );
    } catch (e) {
      handleFailure(e);
    }
  }

  /// Shows a preloaded interstitial when policy & frequency caps allow, and
  /// guarantees [onComplete] is called without blocking if no ad is ready.
  void showInterstitialIfEligible({required VoidCallback onComplete}) {
    var completed = false;
    void completeOnce() {
      if (!completed) {
        completed = true;
        onComplete();
      }
    }

    if (!isAdsEnabled) {
      completeOnce();
      return;
    }

    _highIntentActionCount++;

    // First high-intent action in a session is ALWAYS free.
    if (_highIntentActionCount <= 1) {
      completeOnce();
      return;
    }

    // Eligible on every 2nd subsequent high-intent action (#3, #5, #7, ...).
    final int subsequentCount = _highIntentActionCount - 1;
    if (subsequentCount % 2 != 0) {
      completeOnce();
      return;
    }

    if (_isShowingFullScreenAd ||
        _sessionInterstitialCount >= maxSessionInterstitials) {
      completeOnce();
      return;
    }

    final DateTime now = _now();
    if (_lastFullScreenAdShownAt != null &&
        now.difference(_lastFullScreenAdShownAt!) < interstitialCooldown) {
      completeOnce();
      return;
    }

    final _LoadedFullScreenAd? ad = _interstitialAd;
    if (ad == null) {
      unawaited(preloadInterstitialAd());
      completeOnce();
      return;
    }

    _interstitialAd = null;
    _isShowingFullScreenAd = true;
    var countedInSession = false;

    try {
      ad.show(
        onShowed: () {
          _lastFullScreenAdShownAt = _now();
          if (!countedInSession) {
            countedInSession = true;
            _sessionInterstitialCount++;
          }
        },
        onDismissed: () {
          _isShowingFullScreenAd = false;
          _lastFullScreenAdShownAt = _now();
          ad.dispose();
          _interstitialRetryAttempt = 0;
          unawaited(preloadInterstitialAd());
          completeOnce();
        },
        onFailedToShow: (Object error) {
          debugPrint('Interstitial ad failed to show: $error');
          _isShowingFullScreenAd = false;
          ad.dispose();
          _interstitialRetryAttempt = 0;
          unawaited(preloadInterstitialAd());
          completeOnce();
        },
      );
    } catch (e) {
      debugPrint('Interstitial show threw unexpectedly: $e');
      _isShowingFullScreenAd = false;
      ad.dispose();
      _interstitialRetryAttempt = 0;
      unawaited(preloadInterstitialAd());
      completeOnce();
    }
  }

  /// Preloads an App Open ad in the background respecting AdMob's 4-hour cache window.
  Future<void> preloadAppOpenAd() async {
    _discardExpiredAppOpenAd(reloadAfterDiscard: false);

    if (!isAdsEnabled || _isLoadingAppOpen || _appOpenAd != null) {
      return;
    }

    _appOpenRetryTimer?.cancel();
    _appOpenRetryTimer = null;
    _isLoadingAppOpen = true;

    void handleLoaded(_LoadedFullScreenAd loadedAd) {
      if (!isAdsEnabled) {
        loadedAd.dispose();
        _isLoadingAppOpen = false;
        return;
      }
      _isLoadingAppOpen = false;
      _appOpenRetryAttempt = 0;
      _appOpenAd?.dispose();
      _appOpenAd = loadedAd;
    }

    void handleFailure(Object error) {
      _isLoadingAppOpen = false;
      _appOpenAd = null;
      debugPrint('App Open ad failed to load: $error');
      if (!isAdsEnabled) return;
      if (_appOpenRetryAttempt < maxAppOpenLoadRetries) {
        _appOpenRetryAttempt++;
        final retryDelay = Duration(seconds: 1 << _appOpenRetryAttempt);
        _appOpenRetryTimer?.cancel();
        _appOpenRetryTimer = Timer(retryDelay, () {
          unawaited(preloadAppOpenAd());
        });
      }
    }

    if (_appOpenLoaderOverride != null) {
      await _appOpenLoaderOverride!(
        adUnitId: appOpenAdUnitId,
        onLoaded: (testAd) {
          handleLoaded(
            _LoadedFullScreenAd(
              loadedAt: _now(),
              show: testAd.onShow,
              dispose: testAd.onDispose,
            ),
          );
        },
        onFailedToLoad: handleFailure,
      );
      return;
    }

    try {
      await AppOpenAd.load(
        adUnitId: appOpenAdUnitId,
        request: const AdRequest(),
        adLoadCallback: AppOpenAdLoadCallback(
          onAdLoaded: (AppOpenAd ad) {
            handleLoaded(
              _LoadedFullScreenAd(
                loadedAt: _now(),
                dispose: () => ad.dispose(),
                show: ({
                  required VoidCallback onShowed,
                  required VoidCallback onDismissed,
                  required void Function(Object error) onFailedToShow,
                }) {
                  ad.fullScreenContentCallback =
                      FullScreenContentCallback<AppOpenAd>(
                    onAdShowedFullScreenContent: (_) => onShowed(),
                    onAdDismissedFullScreenContent: (_) => onDismissed(),
                    onAdFailedToShowFullScreenContent: (_, error) =>
                        onFailedToShow(error),
                  );
                  ad.show();
                },
              ),
            );
          },
          onAdFailedToLoad: (LoadAdError error) => handleFailure(error),
        ),
      );
    } catch (e) {
      handleFailure(e);
    }
  }

  bool _isAppOpenAdExpired() {
    final _LoadedFullScreenAd? ad = _appOpenAd;
    if (ad == null) return false;
    return _now().difference(ad.loadedAt) >= appOpenMaxCacheAge;
  }

  void _discardExpiredAppOpenAd({bool reloadAfterDiscard = true}) {
    if (_appOpenAd != null && _isAppOpenAdExpired()) {
      _appOpenAd?.dispose();
      _appOpenAd = null;
      _appOpenRetryAttempt = 0;
      if (reloadAfterDiscard) {
        unawaited(preloadAppOpenAd());
      }
    }
  }

  /// Records when the app enters background so warm-start App Open eligibility
  /// can enforce the 20-minute minimum background duration.
  void onAppPaused() {
    if (!isAdsEnabled) return;
    if (_isShowingFullScreenAd) return;
    _backgroundedAt ??= _now();
  }

  /// Attempts to show a warm-start App Open ad on resume.
  /// Never shows on cold launch, enforces 20m background duration, 3m full-screen
  /// cooldown, no concurrent full-screen ad, and 4h AdMob expiry window.
  bool onAppResumed() {
    final DateTime? pausedAt = _backgroundedAt;
    _backgroundedAt = null;

    if (!isAdsEnabled) return false;
    if (pausedAt == null) return false;
    if (_isShowingFullScreenAd) return false;

    final DateTime now = _now();
    if (now.difference(pausedAt) < appOpenBackgroundThreshold) {
      _discardExpiredAppOpenAd();
      return false;
    }

    if (_lastFullScreenAdShownAt != null &&
        now.difference(_lastFullScreenAdShownAt!) < appOpenFullScreenCooldown) {
      _discardExpiredAppOpenAd();
      return false;
    }

    if (_isAppOpenAdExpired()) {
      _discardExpiredAppOpenAd();
      return false;
    }

    final _LoadedFullScreenAd? ad = _appOpenAd;
    if (ad == null) {
      unawaited(preloadAppOpenAd());
      return false;
    }

    _appOpenAd = null;
    _isShowingFullScreenAd = true;

    try {
      ad.show(
        onShowed: () {
          _lastFullScreenAdShownAt = _now();
        },
        onDismissed: () {
          _isShowingFullScreenAd = false;
          _lastFullScreenAdShownAt = _now();
          ad.dispose();
          _appOpenRetryAttempt = 0;
          unawaited(preloadAppOpenAd());
        },
        onFailedToShow: (Object error) {
          debugPrint('App Open ad failed to show: $error');
          _isShowingFullScreenAd = false;
          ad.dispose();
          _appOpenRetryAttempt = 0;
          unawaited(preloadAppOpenAd());
        },
      );
      return true;
    } catch (e) {
      debugPrint('App Open show threw unexpectedly: $e');
      _isShowingFullScreenAd = false;
      ad.dispose();
      _appOpenRetryAttempt = 0;
      unawaited(preloadAppOpenAd());
      return false;
    }
  }
}
