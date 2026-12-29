import '../models/fd_rate.dart';

/// Configurable freshness rules for rate data.
/// Uses a 45-day threshold before showing a neutral bank-verification disclaimer
/// and never uses negative "Older data" copy on recently synced records.
class RateFreshnessService {
  /// Freshness thresholds in days
  static const int recentlyVerifiedDays = 2;
  static const int verifiedRecentlyDays = 45;
  static const int olderDataDays = 60;
  static const int staleVerifyThresholdDays = 45;

  /// Get freshness label for a verification timestamp
  static RateFreshness getFreshness(DateTime? verifiedAt, {DateTime? now}) {
    if (verifiedAt == null) {
      return RateFreshness.unverified;
    }
    final daysSince = (now ?? DateTime.now()).difference(verifiedAt).inDays;
    if (daysSince <= recentlyVerifiedDays) return RateFreshness.recentlyVerified;
    if (daysSince <= verifiedRecentlyDays) return RateFreshness.verifiedRecently;
    if (daysSince <= olderDataDays) return RateFreshness.olderData;
    return RateFreshness.verificationRequired;
  }

  /// Get freshness for an FdRate object
  static RateFreshness getRateFreshness(FdRate rate, {DateTime? now}) {
    if (rate.verificationStatus == VerificationStatus.verified) {
      return getFreshness(
        rate.verifiedAt ?? rate.updatedAt ?? rate.effectiveFrom,
        now: now,
      );
    }
    if (rate.verificationStatus == VerificationStatus.pendingReview) {
      return RateFreshness.pendingReview;
    }
    if (rate.verificationStatus == VerificationStatus.stale) {
      return RateFreshness.verificationRequired;
    }
    if (rate.verificationStatus == VerificationStatus.suspicious) {
      return RateFreshness.suspicious;
    }
    return RateFreshness.unverified;
  }
}

enum RateFreshness {
  recentlyVerified,    // 0-2 days
  verifiedRecently,    // 3-45 days
  olderData,           // 46-60 days
  verificationRequired, // > 60 days
  pendingReview,       // Not yet verified
  suspicious,          // Flagged for review
  unverified,          // No verification data
}

extension RateFreshnessDisplay on RateFreshness {
  String get label {
    switch (this) {
      case RateFreshness.recentlyVerified: return 'Recently verified';
      case RateFreshness.verifiedRecently: return 'Verified recently';
      case RateFreshness.olderData: return 'Verify latest rate with bank';
      case RateFreshness.verificationRequired: return 'Verify latest rate with bank';
      case RateFreshness.pendingReview: return 'Pending review';
      case RateFreshness.suspicious: return 'Under review';
      case RateFreshness.unverified: return 'Unverified';
    }
  }

  String get icon {
    switch (this) {
      case RateFreshness.recentlyVerified: return '✓';
      case RateFreshness.verifiedRecently: return '✓';
      case RateFreshness.olderData: return 'ℹ';
      case RateFreshness.verificationRequired: return 'ℹ';
      case RateFreshness.pendingReview: return '⏳';
      case RateFreshness.suspicious: return '⚠';
      case RateFreshness.unverified: return '—';
    }
  }
}
