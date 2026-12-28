import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:go_router/go_router.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../../../../core/data/bank_data.dart';
import '../../../../core/data/bank_rate_repository.dart';
import '../../../../core/models/verified_fd_rate.dart';
import '../../../../core/services/ad_service.dart';
import '../../../../core/services/bank_rate_api_service.dart';
import '../../../../core/services/rate_display_config.dart';
import '../../../../core/services/verified_rate_service.dart';
import '../../../../core/widgets/fd_rate_card.dart';
import '../../../../core/widgets/official_rates_notice_card.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({Key? key}) : super(key: key);

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _isLoading = false;
  Timer? _refreshTimer;
  BannerAd? _bannerAd;
  AdSize? _bannerAdSize;
  bool _isBannerAdReady = false;
  bool _bannerLoadStarted = false;
  List<VerifiedFdRate> _verifiedRates = [];

  @override
  void initState() {
    super.initState();
    _fetchData();
    _refreshTimer = Timer.periodic(const Duration(minutes: 5), (_) => _fetchData());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_bannerLoadStarted) {
      _bannerLoadStarted = true;
      unawaited(_loadBannerAd());
    }
  }

  Future<void> _loadBannerAd() async {
    if (!AdService.instance.isAdsEnabled) {
      return;
    }

    final int screenWidth = MediaQuery.sizeOf(context).width.truncate();
    final int adWidth = screenWidth > 0 ? screenWidth : AdSize.banner.width;

    AdSize bannerSize = AdSize.banner;
    try {
      final AnchoredAdaptiveBannerAdSize? adaptiveSize =
          await AdSize.getLargeAnchoredAdaptiveBannerAdSize(adWidth);
      if (adaptiveSize != null) {
        bannerSize = adaptiveSize;
      }
    } catch (e) {
      debugPrint('Adaptive banner size lookup failed, falling back: $e');
    }

    if (!mounted) {
      return;
    }

    final bannerAd = BannerAd(
      adUnitId: AdService.bannerAdUnitId,
      // Standard anchored banner (no collapsible overlay) so the ad stays
      // strictly inside its dedicated bottom container and never overlaps FD cards.
      request: const AdRequest(),
      size: bannerSize,
      listener: BannerAdListener(
        onAdLoaded: (ad) async {
          final loadedBanner = ad as BannerAd;
          AdSize? resolvedSize;
          try {
            resolvedSize = await loadedBanner.getPlatformAdSize();
          } catch (_) {}
          if (!mounted) {
            loadedBanner.dispose();
            return;
          }
          setState(() {
            _bannerAd = loadedBanner;
            _bannerAdSize = resolvedSize ?? bannerSize;
            _isBannerAdReady = true;
          });
        },
        onAdFailedToLoad: (ad, error) {
          ad.dispose();
          if (identical(_bannerAd, ad)) {
            _bannerAd = null;
            _bannerAdSize = null;
          }
          if (mounted && _isBannerAdReady) {
            setState(() {
              _isBannerAdReady = false;
            });
          }
          debugPrint('Banner ad failed to load: $error');
        },
      ),
    );

    _bannerAd = bannerAd;
    await bannerAd.load();
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _bannerAd?.dispose();
    _bannerAd = null;
    _bannerAdSize = null;
    super.dispose();
  }

  Future<void> _fetchData() async {
    if (mounted) setState(() => _isLoading = true);
    try {
      final vRates = await VerifiedRateService.fetchTopVerified(tenureDays: 365, limit: 5);
      if (mounted) {
        _verifiedRates = vRates;
      }
    } catch (_) {
      // Graceful fallback to unverified rates if network fails or backend unavailable
    }
    await BankDataService.fetchAllBanks();
    if (mounted) {
      setState(() {
        _isLoading = false;
      });
    }
  }


  String _getGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good Morning';
    if (hour < 17) return 'Good Afternoon';
    return 'Good Evening';
  }

  @override
  Widget build(BuildContext context) {
    final double bannerHeight = (_isBannerAdReady && _bannerAd != null)
        ? (_bannerAdSize?.height ?? _bannerAd!.size.height).toDouble()
        : 0.0;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor, // Themed background
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ClipRect(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final isDesktop = constraints.maxWidth > 1024;
                    final isTablet = constraints.maxWidth >= 600 && constraints.maxWidth <= 1024;
                    final double horizontalPadding = isDesktop
                        ? 48
                        : (isTablet ? 32 : (constraints.maxWidth <= 340 ? 10 : 16));

                    int crossAxisCount = 3;
                    if (isTablet) crossAxisCount = 4;
                    if (isDesktop) crossAxisCount = 6;

                    return Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1200),
                        child: RefreshIndicator(
                          onRefresh: _fetchData,
                          color: const Color(0xFFC9A96E),
                          child: ListView(
                            padding: EdgeInsets.fromLTRB(
                              horizontalPadding,
                              24,
                              horizontalPadding,
                              bannerHeight > 0 ? bannerHeight + 16 : 24,
                            ),
                            children: [
                            // Welcome Header
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${_getGreeting()} 👋',
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: Theme.of(context).textTheme.bodySmall?.color,
                                    ),
                                  ).animate().fade(duration: 300.ms, ),
                                  const SizedBox(height: 4),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'FeroCalc',
                                        style: TextStyle(
                                          fontSize: 32,
                                          fontWeight: FontWeight.bold,
                                          letterSpacing: 1.2,
                                          foreground: Paint()
                                            ..shader = LinearGradient(
                                              colors: [const Color(0xFFC9A96E), Theme.of(context).colorScheme.secondary],
                                            ).createShader(const Rect.fromLTWH(0, 0, 150, 40)),
                                        ),
                                      ),
                                      Container(
                                        margin: const EdgeInsets.only(top: 4),
                                        height: 2,
                                        width: 40,
                                        decoration: BoxDecoration(
                                          gradient: const LinearGradient(
                                            colors: [Color(0xFFC9A96E), Colors.transparent],
                                          ),
                                          borderRadius: BorderRadius.circular(1),
                                        ),
                                      ),
                                    ],
                                  ).animate().fade(delay: 200.ms, duration: 300.ms, ),
                                ],
                              ),
                              Semantics(
                                button: true,
                                label: 'Notifications',
                                child: Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    key: const ValueKey('home_notification_button'),
                                    onTap: () => context.push('/notifications'),
                                    borderRadius: BorderRadius.circular(24),
                                    child: CircleAvatar(
                                      radius: 24,
                                      backgroundColor:
                                          const Color(0xFFC9A96E).withValues(alpha: 0.1),
                                      child: const Icon(
                                        Icons.notifications_outlined,
                                        color: Color(0xFFC9A96E),
                                      ),
                                    ),
                                  ),
                                ),
                              ).animate(),
                            ],
                          ),
                          const SizedBox(height: 32),

                    // Quick Search - Glassmorphic
                    ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                        child: Container(
                          decoration: BoxDecoration(
                            color: Theme.of(context).cardColor.withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: Theme.of(context).dividerColor),
                          ),
                          child: TextField(
                            style: TextStyle(color: Theme.of(context).textTheme.bodyLarge?.color),
                            decoration: InputDecoration(
                              hintText: 'Search calculators, banks...',
                              hintStyle: TextStyle(color: Theme.of(context).textTheme.bodyMedium?.color),
                              prefixIcon: Icon(Icons.search_rounded, color: Theme.of(context).colorScheme.secondary),
                              border: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                            ),
                            onTap: () => context.go('/calculators'),
                            readOnly: true,
                          ),
                        ),
                      ),
                    ).animate().fade(delay: 300.ms),
                    const SizedBox(height: 32),

                    // Popular Calculators
                    _SectionHeader(title: 'Popular Calculators', onSeeAll: () => context.go('/calculators')).animate().fade(),
                    const SizedBox(height: 16),
                    SizedBox(
                      height: 120,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          _CalculatorChip(icon: Icons.account_balance, label: 'EMI', color: const Color(0xFFC9A96E), onTap: () => context.push('/calculator/emi')),
                          _CalculatorChip(icon: Icons.savings, label: 'FD', color: Theme.of(context).colorScheme.secondary, onTap: () => context.push('/calculator/fd')),
                          _CalculatorChip(icon: Icons.trending_up, label: 'SIP', color: Theme.of(context).colorScheme.primary, onTap: () => context.push('/calculator/sip')),
                          _CalculatorChip(icon: Icons.account_balance_wallet, label: 'PPF', color: const Color(0xFFC9A96E), onTap: () => context.push('/calculator/ppf')),
                          _CalculatorChip(icon: Icons.receipt_long, label: 'Tax', color: Theme.of(context).colorScheme.secondary, onTap: () => context.push('/calculator/income_tax')),
                          _CalculatorChip(icon: Icons.currency_rupee, label: 'GST', color: Theme.of(context).colorScheme.primary, onTap: () => context.push('/calculator/gst')),
                          _CalculatorChip(icon: Icons.show_chart, label: 'Stock', color: const Color(0xFFC9A96E), onTap: () => context.push('/calculator/stock_return')),
                        ].animate(interval: 100.ms).fade(),
                      ),
                    ),
                    const SizedBox(height: 32),

                    Builder(
                      builder: (context) {
                        const ratesTitle = 'Official Bank FD Rates';
                        void ratesOnSeeAll() => context.go('/compare');

                        if (isDesktop) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                flex: 1,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _SectionHeader(title: ratesTitle, onSeeAll: ratesOnSeeAll),
                                    const SizedBox(height: 16),
                                    _buildTopRates(),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 32),
                              Expanded(
                                flex: 1,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _SectionHeader(title: 'Trending Investment Tools', onSeeAll: () => context.go('/calculators')),
                                    const SizedBox(height: 16),
                                    _buildTrendingTools(context, isDesktop: true),
                                  ],
                                ),
                              ),
                            ],
                          );
                        } else {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _SectionHeader(title: ratesTitle, onSeeAll: ratesOnSeeAll).animate().fade(),
                              const SizedBox(height: 16),
                              _buildTopRates().animate().fade(),
                              const SizedBox(height: 32),

                              // Trending Tools
                              _SectionHeader(title: 'Trending Investment Tools', onSeeAll: () => context.go('/calculators')).animate().fade(),
                              const SizedBox(height: 16),
                              _buildTrendingTools(context, isDesktop: false).animate().fade(),
                            ],
                          );
                        }
                      },
                    ),

                    const SizedBox(height: 32),

                    // All Calculators Quick Grid
                    _SectionHeader(title: 'Quick Tools', onSeeAll: () => context.go('/calculators')).animate().fade(),
                    const SizedBox(height: 16),
                    GridView.count(
                      crossAxisCount: crossAxisCount,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      childAspectRatio: isDesktop ? 1.5 : (isTablet ? 1.2 : 1.0),
                      crossAxisSpacing: 16,
                      mainAxisSpacing: 16,
                      children: [
                        _MiniCalcButton(icon: Icons.account_balance, label: 'EMI', onTap: () => context.push('/calculator/emi')),
                        _MiniCalcButton(icon: Icons.savings, label: 'FD', onTap: () => context.push('/calculator/fd')),
                        _MiniCalcButton(icon: Icons.calendar_month, label: 'RD', onTap: () => context.push('/calculator/rd')),
                        _MiniCalcButton(icon: Icons.trending_up, label: 'SIP', onTap: () => context.push('/calculator/sip')),
                        _MiniCalcButton(icon: Icons.money_off, label: 'SWP', onTap: () => context.push('/calculator/swp')),
                        _MiniCalcButton(icon: Icons.attach_money, label: 'Lumpsum', onTap: () => context.push('/calculator/lumpsum')),
                        _MiniCalcButton(icon: Icons.account_balance_wallet, label: 'PPF', onTap: () => context.push('/calculator/ppf')),
                        _MiniCalcButton(icon: Icons.work, label: 'EPF', onTap: () => context.push('/calculator/epf')),
                        _MiniCalcButton(icon: Icons.elderly, label: 'NPS', onTap: () => context.push('/calculator/nps')),
                        _MiniCalcButton(icon: Icons.receipt, label: 'GST', onTap: () => context.push('/calculator/gst')),
                        _MiniCalcButton(icon: Icons.receipt_long, label: 'Tax', onTap: () => context.push('/calculator/income_tax')),
                        _MiniCalcButton(icon: Icons.show_chart, label: 'CAGR', onTap: () => context.push('/calculator/cagr')),
                      ].animate(interval: 50.ms).fade(),
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
              ),
            );
            },
        ),
              ),
            ),
            _buildBottomBannerAd(context),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBannerAd(BuildContext context) {
    if (!_isBannerAdReady || _bannerAd == null) {
      return const SizedBox.shrink();
    }

    final AdSize effectiveSize = _bannerAdSize ?? _bannerAd!.size;

    return SafeArea(
      top: false,
      child: Semantics(
        label: 'Sponsored advertisement banner',
        child: Container(
          key: const ValueKey('home_bottom_banner_container'),
          width: double.infinity,
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          decoration: BoxDecoration(
            color: Theme.of(context).scaffoldBackgroundColor,
            border: Border(
              top: BorderSide(
                color: Theme.of(context).dividerColor.withValues(alpha: 0.25),
              ),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                    color: Theme.of(context).dividerColor.withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  'ADVERTISEMENT',
                  style: TextStyle(
                    fontSize: 9,
                    letterSpacing: 0.8,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.color
                        ?.withValues(alpha: 0.7),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Center(
                child: ClipRect(
                  child: SizedBox(
                    width: effectiveSize.width.toDouble(),
                    height: effectiveSize.height.toDouble(),
                    child: AdWidget(ad: _bannerAd!),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopRates() {
    if (!RateDisplayConfig.isLiveRateDisplayEnabled) {
      return const OfficialRatesNoticeCard(
        compact: true,
        title: 'Verification in Progress',
      );
    }

    if (_isLoading) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFC9A96E)));
    }

    if (_verifiedRates.isNotEmpty) {
      return Column(
        children: [
          ..._verifiedRates.map((vRate) {
            final bank = BankRateRepository.getBankById(vRate.bankId) ?? vRate.toBank();
            final rate = vRate.toFdRate();
            return FdRateCard(
              bank: bank,
              rate: rate,
              onTap: () => context.go('/compare?source=verified'),
            );
          }),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xFF10B981),
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'Official Bank Rates \u2022 Manually Verified',
                style: TextStyle(
                  color: Color(0xFF10B981),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      );
    }

    final topRates = BankRateRepository.getTopRates(tenureDays: 365, limit: 5);

    if (topRates.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('No rate data available', style: TextStyle(color: Colors.grey)),
      );
    }

    return Column(
      children: [
        ...topRates.map((rate) {
          final bank = BankRateRepository.getBankById(rate.bankId);
          if (bank == null) return const SizedBox.shrink();
          return FdRateCard(
            bank: bank,
            rate: rate,
            onTap: () => context.go('/compare'),
          );
        }),
        const SizedBox(height: 8),
        Builder(
          builder: (context) {
            final isDark = Theme.of(context).brightness == Brightness.dark;
            final isCached = BankRateApiService.isLastResponseFromCache;
            return Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isCached ? const Color(0xFFF59E0B) : const Color(0xFF10B981),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  isCached
                      ? 'Cached offline data \u2022 Rates pending verification'
                      : 'API synced \u2022 Rates pending verification',
                  style: TextStyle(
                    color: isCached
                        ? const Color(0xFFF59E0B)
                        : (isDark ? Colors.white70 : Colors.black54),
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildTrendingTools(BuildContext context, {required bool isDesktop}) {
    final items = [
      _TrendingCard(title: 'Retirement\nPlanner', subtitle: 'Plan your future', gradient: const LinearGradient(colors: [Color(0xFFC9A96E), Color(0xFFA67C00)]), icon: Icons.elderly, onTap: () => context.push('/calculator/retirement')),
      _TrendingCard(title: 'Goal\nPlanner', subtitle: 'Achieve your dreams', gradient: LinearGradient(colors: [Theme.of(context).colorScheme.secondary, Theme.of(context).colorScheme.primary]), icon: Icons.flag_rounded, onTap: () => context.push('/calculator/goal')),
      _TrendingCard(title: 'CAGR\nCalculator', subtitle: 'Measure growth', gradient: LinearGradient(colors: [Theme.of(context).colorScheme.primary, Theme.of(context).colorScheme.secondary]), icon: Icons.show_chart, onTap: () => context.push('/calculator/cagr')),
      _TrendingCard(title: 'Compare\nBanks', subtitle: 'Compare bank rates', gradient: LinearGradient(colors: [Theme.of(context).colorScheme.surface, Theme.of(context).cardColor]), icon: Icons.compare_arrows, onTap: () => context.go('/compare')),
    ];

    if (isDesktop) {
      return GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        childAspectRatio: 1.5,
        crossAxisSpacing: 16,
        mainAxisSpacing: 16,
        children: items,
      );
    } else {
      return SizedBox(
        height: 160,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: items,
        ),
      );
    }
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.onSeeAll});
  final String title;
  final VoidCallback onSeeAll;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Theme.of(context).textTheme.bodyLarge?.color,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Semantics(
          button: true,
          label: 'See all $title',
          child: InkWell(
            onTap: onSeeAll,
            borderRadius: BorderRadius.circular(8),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              child: Text(
                'See All',
                style: TextStyle(
                  color: Color(0xFFC9A96E),
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CalculatorChip extends StatefulWidget {
  const _CalculatorChip({required this.icon, required this.label, required this.color, required this.onTap});
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  State<_CalculatorChip> createState() => _CalculatorChipState();
}

class _CalculatorChipState extends State<_CalculatorChip> {
  bool isHovered = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${widget.label} Calculator',
      child: MouseRegion(
        onEnter: (_) => setState(() => isHovered = true),
        onExit: (_) => setState(() => isHovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 85,
            margin: const EdgeInsets.only(right: 16),
            child: Column(
              children: [
                Container(
                  width: 65,
                  height: 65,
                  decoration: BoxDecoration(
                    color: isHovered ? widget.color.withValues(alpha: 0.15) : (Theme.of(context).textTheme.bodyLarge?.color ?? Colors.white).withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isHovered ? const Color(0xFFC9A96E) : (Theme.of(context).textTheme.bodyLarge?.color ?? Colors.white).withValues(alpha: 0.1),
                      width: isHovered ? 1.5 : 1,
                    ),
                  ),
                  child: Icon(widget.icon, color: widget.color, size: 28),
                ),
                const SizedBox(height: 12),
                Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: Theme.of(context).textTheme.bodySmall?.color,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TrendingCard extends StatelessWidget {
  const _TrendingCard({required this.title, required this.subtitle, required this.gradient, required this.icon, required this.onTap});
  final String title;
  final String subtitle;
  final Gradient gradient;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$title, $subtitle',
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 170,
          margin: const EdgeInsets.only(right: 16),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            gradient: gradient,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.2),
                blurRadius: 10,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: (Theme.of(context).textTheme.bodyLarge?.color ?? Colors.white).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: Theme.of(context).textTheme.bodyLarge?.color ?? Colors.white, size: 24),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(color: Theme.of(context).textTheme.bodyLarge?.color ?? (Theme.of(context).textTheme.bodyLarge?.color ?? Colors.white), fontWeight: FontWeight.bold, fontSize: 15, height: 1.2)),
                  const SizedBox(height: 4),
                  Text(subtitle, style: TextStyle(color: (Theme.of(context).textTheme.bodyLarge?.color ?? Colors.white).withValues(alpha: 0.8), fontSize: 11)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniCalcButton extends StatefulWidget {
  const _MiniCalcButton({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  State<_MiniCalcButton> createState() => _MiniCalcButtonState();
}

class _MiniCalcButtonState extends State<_MiniCalcButton> {
  bool isHovered = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${widget.label} Calculator',
      child: MouseRegion(
        onEnter: (_) => setState(() => isHovered = true),
        onExit: (_) => setState(() => isHovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            decoration: BoxDecoration(
              color: isHovered ? (Theme.of(context).textTheme.bodyLarge?.color ?? Colors.white).withValues(alpha: 0.08) : (Theme.of(context).textTheme.bodyLarge?.color ?? Colors.white).withValues(alpha: 0.03),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isHovered ? const Color(0xFFC9A96E).withValues(alpha: 0.5) : (Theme.of(context).textTheme.bodyLarge?.color ?? Colors.white).withValues(alpha: 0.05),
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(widget.icon, size: 28, color: isHovered ? const Color(0xFFC9A96E) : Theme.of(context).colorScheme.secondary),
                const SizedBox(height: 12),
                Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Theme.of(context).textTheme.bodySmall?.color),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
