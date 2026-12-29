import 'package:flutter/material.dart';

import '../services/affiliate_link_config.dart';

/// Google Play policy-safe CTA button for opening a bank's FD page or
/// configured partner link via external browser, showing a transparent inline
/// disclosure caption whenever `entry.isAffiliate == true`.
class FdApplyCtaButton extends StatelessWidget {
  const FdApplyCtaButton({
    super.key,
    required this.entry,
    this.compact = false,
  });

  final AffiliateLinkEntry entry;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    const Color gold = Color(0xFFC9A96E);
    const Color emerald = Color(0xFF10B981);
    final Color accent = entry.isAffiliate ? emerald : gold;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Semantics(
          button: true,
          label: entry.ctaLabel,
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: ValueKey<String>('fd_apply_cta_${entry.bankCode}'),
              onPressed: () => AffiliateLinkConfig.launchEntry(context, entry),
              icon: Icon(
                Icons.open_in_browser_rounded,
                size: compact ? 15 : 18,
                color: accent,
              ),
              label: Text(
                entry.ctaLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 11.5 : 13,
                  fontWeight: FontWeight.bold,
                  color: accent,
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: accent.withValues(alpha: 0.7)),
                backgroundColor: accent.withValues(alpha: isDark ? 0.08 : 0.05),
                minimumSize: Size(48, compact ? 38 : 46),
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 12 : 16,
                  vertical: compact ? 8 : 11,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(compact ? 8 : 10),
                ),
              ),
            ),
          ),
        ),
        if (entry.isAffiliate) ...<Widget>[
          const SizedBox(height: 5),
          Text(
            AffiliateLinkConfig.affiliateDisclosureCaption,
            key: ValueKey<String>('fd_affiliate_disclosure_${entry.bankCode}'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: compact ? 10 : 11,
              height: 1.3,
              color: isDark ? Colors.white60 : Colors.black54,
            ),
          ),
        ],
      ],
    );
  }
}
