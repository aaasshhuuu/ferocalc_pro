import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../../../../core/services/ad_service.dart';

/// Reusable Native Advanced Ad card styled to blend cleanly with FeroCalc's
/// light/dark Compare bank cards, collapsing to [SizedBox.shrink] until loaded.
class CompareNativeAdCard extends StatefulWidget {
  const CompareNativeAdCard({
    super.key,
    this.adUnitId,
  });

  final String? adUnitId;

  @override
  State<CompareNativeAdCard> createState() => _CompareNativeAdCardState();
}

class _CompareNativeAdCardState extends State<CompareNativeAdCard> {
  NativeAd? _nativeAd;
  bool _isLoaded = false;
  bool _loadStarted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loadStarted) {
      _loadStarted = true;
      unawaited(_loadNativeAd());
    }
  }

  Future<void> _loadNativeAd() async {
    if (!AdService.instance.isAdsEnabled) {
      return;
    }

    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color cardBg = isDark ? const Color(0xFF0F1D2E) : Colors.white;
    const Color gold = Color(0xFFC9A96E);

    final NativeAd nativeAd = NativeAd(
      adUnitId: widget.adUnitId ?? AdService.nativeAdUnitId,
      request: const AdRequest(),
      listener: NativeAdListener(
        onAdLoaded: (Ad ad) {
          if (!mounted) {
            ad.dispose();
            return;
          }
          setState(() {
            _nativeAd = ad as NativeAd;
            _isLoaded = true;
          });
        },
        onAdFailedToLoad: (Ad ad, LoadAdError error) {
          ad.dispose();
          if (identical(_nativeAd, ad)) {
            _nativeAd = null;
          }
          if (mounted && _isLoaded) {
            setState(() {
              _isLoaded = false;
            });
          }
          debugPrint('Compare native ad failed to load: $error');
        },
      ),
      nativeTemplateStyle: NativeTemplateStyle(
        templateType: TemplateType.small,
        mainBackgroundColor: cardBg,
        cornerRadius: 14.0,
        callToActionTextStyle: NativeTemplateTextStyle(
          textColor: isDark ? const Color(0xFF0A1628) : Colors.white,
          backgroundColor: gold,
          style: NativeTemplateFontStyle.bold,
          size: 13.0,
        ),
        primaryTextStyle: NativeTemplateTextStyle(
          textColor: isDark ? Colors.white : Colors.black87,
          backgroundColor: cardBg,
          style: NativeTemplateFontStyle.bold,
          size: 14.0,
        ),
        secondaryTextStyle: NativeTemplateTextStyle(
          textColor: isDark ? Colors.white70 : Colors.black54,
          backgroundColor: cardBg,
          style: NativeTemplateFontStyle.normal,
          size: 12.0,
        ),
        tertiaryTextStyle: NativeTemplateTextStyle(
          textColor: isDark ? Colors.white54 : Colors.black45,
          backgroundColor: cardBg,
          style: NativeTemplateFontStyle.normal,
          size: 11.0,
        ),
      ),
    );

    _nativeAd = nativeAd;
    await nativeAd.load();
  }

  @override
  void dispose() {
    _nativeAd?.dispose();
    _nativeAd = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isLoaded || _nativeAd == null) {
      return const SizedBox.shrink();
    }

    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color cardBg = isDark ? const Color(0xFF0F1D2E) : Colors.white;

    return Semantics(
      container: true,
      label: 'Sponsored native advertisement',
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isDark ? Colors.white12 : Colors.black12,
          ),
          boxShadow: [
            if (!isDark)
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: double.infinity,
            height: 112,
            child: AdWidget(ad: _nativeAd!),
          ),
        ),
      ),
    );
  }
}
