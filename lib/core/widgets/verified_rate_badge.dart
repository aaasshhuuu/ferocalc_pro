/// FeroCalc Verified FD Rate Engine
/// Verification badge for Supabase-backed VerifiedFdRate objects — Phase K
///
/// This file supplements (does NOT replace) the existing verification_badge.dart.
/// The existing badge handles legacy FdRate / VerificationStatus enums.
/// This new badge handles the new VerifiedFdRate from Supabase.
///
/// RULE: VERIFIED and PENDING_REVIEW must never share the same visual treatment.

import 'package:flutter/material.dart';
import '../models/verified_fd_rate.dart';
import 'verification_detail_sheet.dart';

// ============================================================
// VerifiedRateBadge
// Compact chip for a VerifiedFdRate from Supabase.
// ============================================================

class VerifiedRateBadge extends StatelessWidget {

  const VerifiedRateBadge({
    super.key,
    this.showLabel = true,
    this.rate,
    this.bankName,
    this.bankCode,
    this.fallbackWebsiteUrl,
    this.onTap,
  });

  final bool showLabel;
  final VerifiedFdRate? rate;
  final String? bankName;
  final String? bankCode;
  final String? fallbackWebsiteUrl;
  final VoidCallback? onTap;

  /// Picks a representative verified slab (highest rate; ties prefer callable,
  /// then regular customer tier) for inspection in [VerificationDetailSheet].
  static VerifiedFdRate? pickRepresentativeRate(List<VerifiedFdRate> rates) {
    if (rates.isEmpty) return null;
    VerifiedFdRate best = rates.first;
    for (final VerifiedFdRate candidate in rates.skip(1)) {
      if (candidate.interestRate > best.interestRate) {
        best = candidate;
      } else if (candidate.interestRate == best.interestRate) {
        if (candidate.isCallable && !best.isCallable) {
          best = candidate;
        } else if (candidate.isCallable == best.isCallable &&
            candidate.customerType == VerifiedCustomerType.regular &&
            best.customerType != VerifiedCustomerType.regular) {
          best = candidate;
        }
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final Widget badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFF052E16),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF16A34A), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.verified_rounded, size: 12, color: Color(0xFF22C55E)),
          if (showLabel) ...[
            const SizedBox(width: 4),
            const Text(
              'Verified',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Color(0xFF22C55E),
                letterSpacing: 0.3,
              ),
            ),
          ],
        ],
      ),
    );

    final VoidCallback? effectiveOnTap = onTap ??
        (rate != null
            ? () {
                final String? resolvedName = bankName ??
                    (rate!.bankName.isNotEmpty ? rate!.bankName : null);
                final String? resolvedCode = bankCode ??
                    (rate!.bankShortName.isNotEmpty
                        ? rate!.bankShortName
                        : null);
                final String tenureDesc = rate!.tenureDescription.trim();
                VerificationDetailSheet.show(
                  context,
                  rate!.toFdRate(),
                  bankName: resolvedName,
                  bankCode: resolvedCode,
                  fallbackWebsiteUrl: fallbackWebsiteUrl,
                  tenureDescription: tenureDesc.isNotEmpty ? tenureDesc : null,
                );
              }
            : null);

    if (effectiveOnTap != null) {
      return Semantics(
        button: true,
        label: 'Verified official bank rate. Tap for verification details',
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: effectiveOnTap,
            borderRadius: BorderRadius.circular(20),
            child: badge,
          ),
        ),
      );
    }

    return Semantics(
      label: 'Verified official bank rate',
      child: badge,
    );
  }
}

// ============================================================
// PendingReviewRateBadge
// Shown for legacy / unverified rates.
// Intentionally distinct from VerifiedRateBadge in every visual dimension.
// ============================================================

class PendingReviewRateBadge extends StatelessWidget {
  const PendingReviewRateBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Rate pending official review',
      child: Tooltip(
        message:
            'This rate has not been verified against an official bank source. '
            'Do not use for financial decisions without independent verification.',
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: const Color(0xFF78350F).withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: const Color(0xFFF59E0B).withValues(alpha: 0.4),
            ),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.schedule_rounded, size: 12, color: Color(0xFFF59E0B)),
              SizedBox(width: 4),
              Text(
                'Pending Review',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFF59E0B),
                  letterSpacing: 0.3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================
// VerifiedRateDetailPanel
// Expanded verification info for the bank detail screen.
// ============================================================

class VerifiedRateDetailPanel extends StatelessWidget {

  const VerifiedRateDetailPanel({super.key, required this.rate});
  final VerifiedFdRate rate;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0D2137),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: const Color(0xFF22C55E).withValues(alpha: 0.3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.verified_rounded, size: 16, color: Color(0xFF22C55E)),
              SizedBox(width: 6),
              Text(
                '✓ Verified',
                style: TextStyle(
                  color: Color(0xFF22C55E),
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _row('Source', rate.bankName),
          if (rate.verifiedAt != null)
            _row('Verified', _formatDate(rate.verifiedAt!)),
          _row('Effective From', _formatDate(rate.effectiveFrom)),
          if (rate.effectiveUntil != null)
            _row('Valid Until', _formatDate(rate.effectiveUntil!)),
          _row('Compounding', rate.compoundingFrequency.displayLabel),
          _row(
            'Product Type',
            rate.isCallable
                ? 'Standard (premature withdrawal allowed)'
                : 'Non-callable (higher rate, no early exit)',
          ),
        ],
      ),
    );
  }

  static String _formatDate(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${dt.day} ${months[dt.month - 1]} ${dt.year}';
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 11,
                color: Color(0xFF9CA3AF),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 11,
                color: Color(0xFFE5E7EB),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
