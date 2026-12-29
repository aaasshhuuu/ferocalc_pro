import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

import '../../domain/models/fd_market_snapshot.dart';

/// Displays verified FD rate benchmarks in a 2x2 dark-navy/gold grid on Insights.
/// Shows a shimmer skeleton while loading and hides gracefully when offline
/// with no cached verified rates.
class FdMarketSnapshotSection extends StatelessWidget {
  const FdMarketSnapshotSection({
    super.key,
    required this.snapshot,
    required this.isLoading,
    required this.onTapCompare,
  });

  final FdMarketSnapshot? snapshot;
  final bool isLoading;
  final VoidCallback onTapCompare;

  static const Color _navyTop = Color(0xFF0F1F35);
  static const Color _navyBottom = Color(0xFF0A1628);
  static const Color _tileBg = Color(0xFF132235);
  static const Color _shimmerHighlight = Color(0xFF1E324B);
  static const Color _gold = Color(0xFFC9A96E);
  static const Color _emerald = Color(0xFF10B981);

  @override
  Widget build(BuildContext context) {
    final data = snapshot;
    if (!isLoading && data == null) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final headerColor = isDark ? Colors.white : Colors.black87;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                'FD Market Snapshot',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: headerColor,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (data != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _emerald.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: _emerald.withValues(alpha: 0.35),
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.verified_rounded,
                      size: 12,
                      color: _emerald,
                    ),
                    SizedBox(width: 4),
                    Text(
                      'Verified',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: _emerald,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (data != null)
          _buildSnapshotCard(context, data, isDark)
        else
          _buildLoadingSkeleton(context),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildSnapshotCard(
    BuildContext context,
    FdMarketSnapshot data,
    bool isDark,
  ) {
    final bankWord = data.verifiedBankCount == 1 ? 'bank' : 'banks';
    final footerText =
        'Based on ${data.verifiedBankCount} verified Indian $bankWord • Tap to Compare';

    final psuSubtitle = data.psuBankCount > 0
        ? 'Across ${data.psuBankCount} PSU ${data.psuBankCount == 1 ? 'bank' : 'banks'}'
        : 'Public Sector';
    final sfbSubtitle = data.smallFinanceBankCount > 0
        ? 'Across ${data.smallFinanceBankCount} SFB${data.smallFinanceBankCount == 1 ? '' : 's'}'
        : 'Small Finance';

    return Semantics(
      container: true,
      button: true,
      label:
          'FD Market Snapshot. Peak Regular FD ${FdMarketSnapshot.formatRate(data.peakRegularRate)} '
          '${data.peakRegularBankShortName ?? ''}. '
          'Peak Senior FD ${FdMarketSnapshot.formatRate(data.peakSeniorRate)} '
          '${data.peakSeniorBankShortName ?? ''}. '
          'PSU Bank Average ${FdMarketSnapshot.formatRate(data.psuBankAvgRate)}. '
          'Small Finance Average ${FdMarketSnapshot.formatRate(data.smallFinanceAvgRate)}. '
          '$footerText',
      child: Container(
        key: const ValueKey('insights_fd_snapshot_card'),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [_navyTop, _navyBottom],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _gold.withValues(alpha: 0.35)),
          boxShadow: isDark
              ? null
              : [
                  BoxShadow(
                    color: _navyBottom.withValues(alpha: 0.16),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: const ValueKey('insights_fd_snapshot_tap_area'),
            borderRadius: BorderRadius.circular(16),
            onTap: onTapCompare,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _SnapshotMetricTile(
                            key: const ValueKey('fd_snapshot_tile_peak_regular'),
                            icon: Icons.trending_up_rounded,
                            label: 'Peak Regular FD',
                            value: FdMarketSnapshot.formatRate(
                              data.peakRegularRate,
                            ),
                            subtitle: data.peakRegularBankShortName ?? 'Verified',
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _SnapshotMetricTile(
                            key: const ValueKey('fd_snapshot_tile_peak_senior'),
                            icon: Icons.elderly_rounded,
                            label: 'Peak Senior FD',
                            value: FdMarketSnapshot.formatRate(
                              data.peakSeniorRate,
                            ),
                            subtitle: data.peakSeniorBankShortName ?? 'Verified',
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _SnapshotMetricTile(
                            key: const ValueKey('fd_snapshot_tile_psu_avg'),
                            icon: Icons.account_balance_rounded,
                            label: 'PSU Bank Avg',
                            value: FdMarketSnapshot.formatRate(
                              data.psuBankAvgRate,
                            ),
                            subtitle: psuSubtitle,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _SnapshotMetricTile(
                            key: const ValueKey('fd_snapshot_tile_sfb_avg'),
                            icon: Icons.savings_rounded,
                            label: 'Small Finance Avg',
                            value: FdMarketSnapshot.formatRate(
                              data.smallFinanceAvgRate,
                            ),
                            subtitle: sfbSubtitle,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    key: const ValueKey('fd_snapshot_footer_compare'),
                    padding: const EdgeInsets.only(top: 10),
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(color: _gold.withValues(alpha: 0.2)),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.verified_outlined,
                          size: 14,
                          color: _gold.withValues(alpha: 0.9),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            footerText,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: Colors.white70,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.arrow_forward_ios_rounded,
                          size: 12,
                          color: _gold,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLoadingSkeleton(BuildContext context) {
    final prefersReducedMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    final gridPlaceholder = Column(
      children: [
        const Row(
          children: [
            Expanded(child: _SkeletonTile()),
            SizedBox(width: 10),
            Expanded(child: _SkeletonTile()),
          ],
        ),
        const SizedBox(height: 10),
        const Row(
          children: [
            Expanded(child: _SkeletonTile()),
            SizedBox(width: 10),
            Expanded(child: _SkeletonTile()),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          height: 14,
          width: double.infinity,
          decoration: BoxDecoration(
            color: _tileBg,
            borderRadius: BorderRadius.circular(6),
          ),
        ),
      ],
    );

    return Semantics(
      label: 'Loading FD Market Snapshot',
      child: Container(
        key: const ValueKey('insights_fd_snapshot_shimmer'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [_navyTop, _navyBottom],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _gold.withValues(alpha: 0.25)),
        ),
        child: prefersReducedMotion
            ? gridPlaceholder
            : Shimmer.fromColors(
                baseColor: _tileBg,
                highlightColor: _shimmerHighlight,
                child: gridPlaceholder,
              ),
      ),
    );
  }
}

class _SnapshotMetricTile extends StatelessWidget {
  const _SnapshotMetricTile({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.subtitle,
  });

  final IconData icon;
  final String label;
  final String value;
  final String subtitle;

  static const Color _tileBg = Color(0xFF132235);
  static const Color _gold = Color(0xFFC9A96E);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _tileBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _gold.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: _gold),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white70,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: _gold,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: Colors.white,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _SkeletonTile extends StatelessWidget {
  const _SkeletonTile();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 78,
      decoration: BoxDecoration(
        color: const Color(0xFF132235),
        borderRadius: BorderRadius.circular(12),
      ),
    );
  }
}
