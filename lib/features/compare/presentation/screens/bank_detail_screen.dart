import 'dart:math';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/data/bank_data.dart';
import '../../../../core/data/bank_rate_repository.dart';
import '../../../../core/models/bank.dart';
import '../../../../core/models/fd_rate.dart';
import '../../../../core/models/verified_fd_rate.dart';
import '../../../../core/services/affiliate_link_config.dart';
import '../../../../core/services/rate_display_config.dart';
import '../../../../core/services/verified_rate_service.dart';
import '../../../../core/utils/responsive.dart';
import '../../../../core/widgets/custom_app_bar.dart';
import '../../../../core/widgets/fd_apply_cta_button.dart';
import '../../../../core/widgets/glassmorphic_card.dart';
import '../../../../core/widgets/official_rates_notice_card.dart';
import '../../../../core/widgets/verification_badge.dart';
import '../../../../core/widgets/verified_rate_badge.dart';

class BankDetailScreen extends StatefulWidget {

  const BankDetailScreen({
    Key? key,
    required this.bankName,
    this.bankId,
    this.bank,
  }) : super(key: key);

  final String bankName;
  final String? bankId;
  final Bank? bank;

  /// Safely normalizes a bank website URL into a valid Uri.
  static Uri? normalizeWebsiteUri(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return null;
    final String trimmed = rawUrl.trim();
    final String withScheme = (!trimmed.startsWith('http://') && !trimmed.startsWith('https://'))
        ? 'https://$trimmed'
        : trimmed;
    final uri = Uri.tryParse(withScheme);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    return uri;
  }

  /// Opens the bank's official website in the external browser.
  static Future<bool> launchBankWebsite(BuildContext context, String? rawUrl) async {
    final uri = normalizeWebsiteUri(rawUrl);
    if (uri == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Invalid or unavailable bank website URL'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
      return false;
    }

    try {
      bool launched = false;
      try {
        if (await canLaunchUrl(uri)) {
          launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
      } catch (_) {}

      if (!launched) {
        try {
          launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
        } catch (_) {}
      }

      if (!launched && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open bank website'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
      return launched;
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error opening website: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
      return false;
    }
  }

  @override
  State<BankDetailScreen> createState() => _BankDetailScreenState();
}

class _BankDetailScreenState extends State<BankDetailScreen> {
  List<VerifiedFdRate> _verifiedRates = [];
  Bank? _fetchedBank;
  bool _isLoadingVerified = true;
  String? _verifiedError;

  String _selectedTierFilter = 'ALL'; // 'ALL', 'REGULAR', 'SENIOR_CITIZEN', 'SUPER_SENIOR_CITIZEN'
  String _selectedCallableFilter = 'ALL'; // 'ALL', 'CALLABLE', 'NON_CALLABLE'

  static const List<String> _monthAbbr = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  @override
  void initState() {
    super.initState();
    _loadVerifiedRates();
  }

  String _normalizeKey(String input) =>
      input.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  bool _matchesBankQuery(String candidateName, String candidateShortName, String query) {
    final normQuery = _normalizeKey(query);
    if (normQuery.isEmpty) return false;
    final normName = _normalizeKey(candidateName);
    final normShort = _normalizeKey(candidateShortName);
    return normName == normQuery ||
        normShort == normQuery ||
        (normShort.isNotEmpty && normQuery.contains(normShort)) ||
        (normName.isNotEmpty && normQuery.contains(normName)) ||
        (normQuery.isNotEmpty && normName.contains(normQuery));
  }

  Future<void> _loadVerifiedRates() async {
    if (mounted) {
      setState(() {
        _isLoadingVerified = true;
        _verifiedError = null;
      });
    }

    try {
      String? resolvedBankId = widget.bankId?.trim().isNotEmpty == true
          ? widget.bankId!.trim()
          : (widget.bank?.id.trim().isNotEmpty == true ? widget.bank!.id.trim() : null);

      Bank? matchedBank = widget.bank;

      // Always resolve bank metadata if missing so deep links like /bank/Unity%20Small%20Finance%20Bank
      // without ?bankId=... still look up the exact backend UUID for fetchByBank(bankId, isCallable: null).
      if (resolvedBankId == null || matchedBank == null) {
        final banks = await VerifiedRateService.fetchBanks();
        if (banks.isNotEmpty) {
          for (final b in banks) {
            if (resolvedBankId != null && b.id == resolvedBankId) {
              matchedBank = b;
              break;
            }
            if (_matchesBankQuery(b.name, b.shortName, widget.bankName)) {
              matchedBank = b;
              resolvedBankId ??= b.id;
              break;
            }
          }
        }
      }

      List<VerifiedFdRate> loadedRates = [];
      String? errMessage;

      if (resolvedBankId != null && resolvedBankId.isNotEmpty) {
        final byBankRes = await VerifiedRateService.fetchByBank(
          resolvedBankId,
          isCallable: null,
        );
        if (!byBankRes.hasError) {
          loadedRates = byBankRes.rates;
        } else {
          errMessage = byBankRes.errorMessage ?? byBankRes.note;
        }
      }

      // If no bankId was available (or offline/test fallback) and no error blocked the request,
      // check fetchAll(isCallable: null) by name/shortName match as secondary lookup.
      if (loadedRates.isEmpty && (resolvedBankId == null || resolvedBankId.isEmpty)) {
        final allRes = await VerifiedRateService.fetchAll(isCallable: null);
        if (!allRes.hasError) {
          loadedRates = allRes.rates
              .where((r) => _matchesBankQuery(r.bankName, r.bankShortName, widget.bankName))
              .toList();
          if (matchedBank == null && loadedRates.isNotEmpty) {
            matchedBank = loadedRates.first.toBank();
          }
        } else {
          errMessage ??= allRes.errorMessage ?? allRes.note;
        }
      }

      if (mounted) {
        setState(() {
          _fetchedBank = matchedBank ?? _fetchedBank;
          _verifiedRates = loadedRates;
          _isLoadingVerified = false;
          _verifiedError = loadedRates.isEmpty ? errMessage : null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoadingVerified = false;
          _verifiedError = 'Could not load verified schedule for ${widget.bankName}.';
        });
      }
    }
  }

  BankType _inferBankType(String name, BankInfo? legacyBank) {
    final raw = '${legacyBank?.type ?? ''} $name'.toLowerCase();
    if (raw.contains('small finance') || raw.contains('sfb')) {
      return BankType.smallFinance;
    }
    if (raw.contains('public') ||
        raw.contains('state bank') ||
        raw.contains('union bank') ||
        raw.contains('central bank') ||
        raw.contains('punjab national') ||
        raw.contains('bank of baroda') ||
        raw.contains('canara bank') ||
        raw.contains('indian bank') ||
        raw.contains('uco bank')) {
      return BankType.public;
    }
    if (raw.contains('foreign')) return BankType.foreign;
    if (raw.contains('cooperative') || raw.contains('co-operative')) {
      return BankType.cooperativeBank;
    }
    if (raw.contains('payment')) return BankType.paymentBank;
    return BankType.private;
  }

  String _deriveShortName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return 'BANK';
    final parts = trimmed.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.length == 1) return parts.first.toUpperCase();
    return parts.first.toUpperCase();
  }

  Bank _resolveEffectiveBank(BankInfo? legacyBank) {
    if (_fetchedBank != null) return _fetchedBank!;
    if (widget.bank != null) return widget.bank!;

    final slugId = widget.bankName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '_');
    final repoBank = (widget.bankId != null ? BankRateRepository.getBankById(widget.bankId!) : null) ??
        BankRateRepository.getBankById(slugId) ??
        (legacyBank != null
            ? BankRateRepository.getBankById(legacyBank.name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '_'))
            : null);
    if (repoBank != null) return repoBank;

    final fallbackName = (legacyBank != null && legacyBank.name.isNotEmpty)
        ? legacyBank.name
        : (widget.bankName.isNotEmpty ? widget.bankName : 'Bank Details');
    final resolvedId = (widget.bankId != null && widget.bankId!.trim().isNotEmpty)
        ? widget.bankId!.trim()
        : slugId;
    final fallbackSite = (legacyBank != null && legacyBank.website.isNotEmpty)
        ? legacyBank.website
        : (_verifiedRates.isNotEmpty
            ? (_verifiedRates.first.sourceUrl ??
                (_verifiedRates.first.bankSourceDomain != null
                    ? 'https://${_verifiedRates.first.bankSourceDomain}'
                    : null))
            : null);

    return Bank(
      id: resolvedId,
      name: fallbackName,
      shortName: _deriveShortName(fallbackName),
      type: _inferBankType(fallbackName, legacyBank),
      status: BankStatus.active,
      officialWebsite: fallbackSite,
    );
  }

  @override
  Widget build(BuildContext context) {
    final legacyBank = BankDataService.getBankByName(widget.bankName);
    final bank = _resolveEffectiveBank(legacyBank);
    const gold = Color(0xFFC9A96E);

    final repoBankId = (legacyBank?.name ?? widget.bankName)
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]'), '_');
    final repoBank = BankRateRepository.getBankById(repoBankId);
    final allLegacyRates = repoBank != null ? BankRateRepository.getRatesForBank(repoBankId) : <FdRate>[];
    final callableRates = allLegacyRates.where((r) => r.prematureWithdrawalAllowed).toList();
    final regularRates = callableRates.where((r) => r.customerType == CustomerType.regular).toList();
    final seniorRates = callableRates.where((r) => r.customerType == CustomerType.seniorCitizen).toList();
    final nonCallableRates = allLegacyRates.where((r) => !r.prematureWithdrawalAllowed).toList();
    final nonCallableRegularRates = nonCallableRates.where((r) => r.customerType == CustomerType.regular).toList();
    final nonCallableSeniorRates = nonCallableRates.where((r) => r.customerType == CustomerType.seniorCitizen).toList();

    final displayName = bank.name;
    final AffiliateLinkEntry? fdActionLink =
        AffiliateLinkConfig.instance.resolveOrNull(
      bankCode: bank.shortName,
      bankName: bank.name,
      officialFdUrl:
          _verifiedRates.isNotEmpty ? _verifiedRates.first.sourceUrl : null,
      fallbackWebsiteUrl: legacyBank?.website ?? bank.officialWebsite,
    );

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: CustomAppBar(title: displayName),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: ListView(
            padding: Responsive.screenPadding(context),
            children: [
              _buildHeader(context, legacyBank, bank, gold),
              if (fdActionLink != null) ...[
                const SizedBox(height: 18),
                FdApplyCtaButton(entry: fdActionLink),
              ],
              const SizedBox(height: 20),
              if (!RateDisplayConfig.isLiveRateDisplayEnabled) ...[
                OfficialRatesNoticeCard(
                  bankName: displayName,
                  officialWebsiteUrl: bank.officialWebsite ?? legacyBank?.website,
                  onOpenCalculator: () => context.push('/calculator/fd'),
                ),
              ] else ...[
                if (_isLoadingVerified && _verifiedRates.isEmpty) ...[
                  GlassmorphicCard(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Column(
                        children: [
                          const CircularProgressIndicator(color: Color(0xFF10B981)),
                          const SizedBox(height: 12),
                          Text(
                            'Loading official FD rate schedule...',
                            style: TextStyle(
                              fontSize: 13,
                              color: Theme.of(context).textTheme.bodySmall?.color,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                ] else if (_verifiedRates.isNotEmpty) ...[
                  _buildVerifiedRatesCard(
                    context,
                    _verifiedRates,
                    gold,
                    bank: bank,
                    legacyBank: legacyBank,
                  ),
                  const SizedBox(height: 24),
                ] else ...[
                  _buildVerifiedEmptyOrErrorBanner(context, bank, gold),
                  if (legacyBank != null && allLegacyRates.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Text(
                      'Reference Historical Rates (Unverified)',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).textTheme.bodyLarge?.color,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _buildRateTable(context, 'FD Rates — Regular', regularRates, gold),
                    const SizedBox(height: 16),
                    _buildRateTable(context, 'FD Rates — Senior Citizen', seniorRates, gold),
                    if (nonCallableRegularRates.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      _buildRateTable(context, 'FD Rates — Non-Callable (No Premature Withdrawal)', nonCallableRegularRates, gold),
                    ],
                    if (nonCallableSeniorRates.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _buildRateTable(context, 'FD Rates — Non-Callable Senior Citizen', nonCallableSeniorRates, gold),
                    ],
                    const SizedBox(height: 24),
                    _buildDataDisclaimer(context),
                  ],
                ],
              ],
              const SizedBox(height: 24),
              _buildBankInfo(context, legacyBank, bank, gold),
              const SizedBox(height: 24),
              _buildQuickActions(context, gold, bank),
              const SizedBox(height: 48),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, BankInfo? legacyBank, Bank bank, Color gold) {
    final established = legacyBank?.established ?? bank.established ?? '';
    final headquarters = legacyBank?.headquarters ?? bank.headquarters ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 80,
          height: 80,
          decoration: BoxDecoration(
            color: gold.withValues(alpha: 0.1),
            shape: BoxShape.circle,
            border: Border.all(color: gold, width: 2),
          ),
          child: Icon(Icons.account_balance, size: 40, color: gold),
        ),
        const SizedBox(height: 16),
        Semantics(
          header: true,
          child: Text(
            bank.name,
            style: TextStyle(
              fontSize: Responsive.isCompact(context) ? 22 : 28,
              fontWeight: FontWeight.bold,
              color: gold,
            ),
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            _buildBadge(bank.typeLabel, Theme.of(context).primaryColor),
            if (headquarters.isNotEmpty)
              _buildBadge(headquarters, Colors.blueGrey),
          ],
        ),
        const SizedBox(height: 8),
        if (established.isNotEmpty || headquarters.isNotEmpty)
          Text(
            [
              if (established.isNotEmpty) 'Est. $established',
              if (headquarters.isNotEmpty) headquarters,
            ].join(' \u2022 '),
            style: TextStyle(color: Theme.of(context).textTheme.bodySmall?.color),
          ),
      ],
    );
  }

  Widget _buildBadge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(text, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.bold)),
    );
  }

  Widget _buildRateTable(BuildContext context, String title, List<FdRate> rates, Color gold) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return GlassmorphicCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Theme.of(context).textTheme.bodyLarge?.color)),
              ),
              if (rates.isNotEmpty)
                VerificationBadge(status: rates.first.verificationStatus, rate: rates.first, bankName: widget.bankName),
            ],
          ),
          const SizedBox(height: 16),
          if (rates.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('No rate data available', style: TextStyle(color: isDark ? Colors.white38 : Colors.black38)),
            )
          else
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: Theme.of(context).dividerColor),
                borderRadius: BorderRadius.circular(12),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Table(
                  border: TableBorder(
                    horizontalInside: BorderSide(color: Theme.of(context).dividerColor),
                    verticalInside: BorderSide(color: Theme.of(context).dividerColor),
                  ),
                  columnWidths: const {
                    0: FlexColumnWidth(2),
                    1: FlexColumnWidth(1.5),
                    2: FlexColumnWidth(2),
                  },
                  children: [
                    TableRow(
                      decoration: BoxDecoration(color: Theme.of(context).primaryColor.withValues(alpha: 0.05)),
                      children: [
                        _buildTableCell(context, 'Tenure', isHeader: true),
                        _buildTableCell(context, 'Rate', isHeader: true),
                        _buildTableCell(context, 'Status', isHeader: true),
                      ],
                    ),
                    ...rates.map((rate) {
                      final maxRate = rates.map((r) => r.interestRate).reduce(max);
                      final isHighest = rate.interestRate == maxRate;
                      return TableRow(
                        decoration: isHighest ? BoxDecoration(color: gold.withValues(alpha: 0.05)) : null,
                        children: [
                          _buildTableCell(context, rate.tenureDescription, isHighlight: isHighest, gold: gold),
                          _buildTableCell(context, '${rate.interestRate.toStringAsFixed(2)}% p.a.', isHighlight: isHighest, gold: gold),
                          _buildTableCell(context, 'Pending review', isHighlight: false),
                        ],
                      );
                    }),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTableCell(BuildContext context, String text, {bool isHeader = false, bool isHighlight = false, Color? gold}) {
    return Semantics(
      header: isHeader,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Text(
          text,
          style: TextStyle(
            fontWeight: isHeader || isHighlight ? FontWeight.bold : FontWeight.normal,
            fontSize: isHeader ? 13 : 13,
            color: isHighlight ? gold : Theme.of(context).textTheme.bodyMedium?.color,
          ),
          textAlign: isHeader ? TextAlign.center : TextAlign.left,
        ),
      ),
    );
  }

  Widget _buildDataDisclaimer(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.08 : 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline, size: 18, color: Color(0xFFF59E0B)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'All rates shown are unverified and may not reflect current bank rates. '
              'Verify with the bank directly before making financial decisions. '
              'Senior citizen premiums are approximate and subject to change.',
              style: TextStyle(fontSize: 11, color: isDark ? Colors.white54 : Colors.black54, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime dt) =>
      '${dt.day.toString().padLeft(2, '0')} ${_monthAbbr[dt.month - 1]} ${dt.year}';

  int _tenureSortKey(VerifiedFdRate r) {
    if (r.tenureDomain == TenureDomain.days) {
      return r.minTenureDays ?? 0;
    }
    final minY = r.minYears ?? 0;
    final minM = r.minMonths ?? 0;
    final minD = r.minDaysCal ?? 0;
    return minY * 366 + minM * 31 + minD;
  }

  List<VerifiedFdRate> _sortVerifiedSlabs(List<VerifiedFdRate> slabs) {
    final sorted = [...slabs];
    sorted.sort((a, b) {
      final keyCmp = _tenureSortKey(a).compareTo(_tenureSortKey(b));
      if (keyCmp != 0) return keyCmp;
      return b.interestRate.compareTo(a.interestRate);
    });
    return sorted;
  }

  Widget _buildVerifiedEmptyOrErrorBanner(BuildContext context, Bank bank, Color gold) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GlassmorphicCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                _verifiedError != null ? Icons.cloud_off_rounded : Icons.schedule_rounded,
                color: _verifiedError != null ? Colors.orangeAccent : gold,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _verifiedError != null
                      ? 'Verified Schedule Temporarily Unavailable'
                      : 'Verified Schedule Awaiting Slabs',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
              ),
              TextButton.icon(
                onPressed: _loadVerifiedRates,
                icon: const Icon(Icons.refresh, size: 16, color: Color(0xFF10B981)),
                label: const Text('Retry', style: TextStyle(color: Color(0xFF10B981))),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _verifiedError ??
                'No active verified FD slabs have been published for ${bank.name} yet.',
            style: TextStyle(
              fontSize: 12.5,
              color: isDark ? Colors.white60 : Colors.black54,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVerifiedRatesCard(
    BuildContext context,
    List<VerifiedFdRate> allRates,
    Color gold, {
    required Bank bank,
    BankInfo? legacyBank,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final firstRate = allRates.first;
    final officialDomain = firstRate.bankSourceDomain ?? 'official bank website';
    final effectiveStr = _formatDate(firstRate.effectiveFrom);
    final verifiedStr = firstRate.verifiedAt != null ? _formatDate(firstRate.verifiedAt!) : null;

    final hasCallable = allRates.any((r) => r.isCallable);
    final hasNonCallable = allRates.any((r) => !r.isCallable);
    final hasSuperSenior = allRates.any((r) => r.customerType == VerifiedCustomerType.superSeniorCitizen);

    final filtered = allRates.where((r) {
      if (_selectedTierFilter == 'REGULAR' && r.customerType != VerifiedCustomerType.regular) {
        return false;
      }
      if (_selectedTierFilter == 'SENIOR_CITIZEN' && r.customerType != VerifiedCustomerType.seniorCitizen) {
        return false;
      }
      if (_selectedTierFilter == 'SUPER_SENIOR_CITIZEN' && r.customerType != VerifiedCustomerType.superSeniorCitizen) {
        return false;
      }
      if (_selectedCallableFilter == 'CALLABLE' && !r.isCallable) return false;
      if (_selectedCallableFilter == 'NON_CALLABLE' && r.isCallable) return false;
      return true;
    }).toList();

    final tierOrder = [
      VerifiedCustomerType.regular,
      VerifiedCustomerType.seniorCitizen,
      VerifiedCustomerType.superSeniorCitizen,
      VerifiedCustomerType.staff,
      VerifiedCustomerType.nre,
      VerifiedCustomerType.nro,
    ];

    final List<({String title, List<VerifiedFdRate> slabs})> groupedSections = [];
    for (final tier in tierOrder) {
      final tierRates = filtered.where((r) => r.customerType == tier).toList();
      if (tierRates.isEmpty) continue;
      final callableTier = _sortVerifiedSlabs(tierRates.where((r) => r.isCallable).toList());
      final nonCallableTier = _sortVerifiedSlabs(tierRates.where((r) => !r.isCallable).toList());
      if (callableTier.isNotEmpty) {
        groupedSections.add((
          title: '${tier.displayLabel} \u2022 Callable',
          slabs: callableTier,
        ),);
      }
      if (nonCallableTier.isNotEmpty) {
        groupedSections.add((
          title: '${tier.displayLabel} \u2022 Non-Callable',
          slabs: nonCallableTier,
        ),);
      }
    }

    final tierFilters = <({String label, String value})>[
      (label: 'All Tiers', value: 'ALL'),
      (label: 'Regular', value: 'REGULAR'),
      (label: 'Senior Citizen', value: 'SENIOR_CITIZEN'),
      if (hasSuperSenior || _selectedTierFilter == 'SUPER_SENIOR_CITIZEN')
        (label: 'Super Senior Citizen', value: 'SUPER_SENIOR_CITIZEN'),
    ];

    final callableFilters = <({String label, String value})>[
      (label: 'All Deposits', value: 'ALL'),
      (label: 'Callable', value: 'CALLABLE'),
      (label: 'Non-Callable', value: 'NON_CALLABLE'),
    ];
    final VerifiedFdRate? representativeRate =
        VerifiedRateBadge.pickRepresentativeRate(
      filtered.isNotEmpty ? filtered : allRates,
    );
    final String? fallbackWebsiteUrl =
        legacyBank?.website ?? bank.officialWebsite;

    return GlassmorphicCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        const Text(
                          'Verified FD Rates',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                        VerifiedRateBadge(
                          key: const ValueKey('bank_detail_verified_badge'),
                          rate: representativeRate,
                          bankName: bank.name,
                          bankCode: bank.shortName,
                          fallbackWebsiteUrl: fallbackWebsiteUrl,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      verifiedStr != null
                          ? 'Source: $officialDomain \u2022 Eff. $effectiveStr \u2022 Verified $verifiedStr'
                          : 'Source: $officialDomain \u2022 Eff. $effectiveStr',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF10B981),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              if (firstRate.sourceUrl != null && firstRate.sourceUrl!.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.open_in_new, size: 18, color: Color(0xFF10B981)),
                  tooltip: 'Open Official Source',
                  onPressed: () => BankDetailScreen.launchBankWebsite(context, firstRate.sourceUrl),
                ),
            ],
          ),
          const SizedBox(height: 12),

          // Customer Tier Filter Chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: tierFilters.map((f) {
                final selected = _selectedTierFilter == f.value;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: ValueKey('bank_detail_tier_${f.value}'),
                    label: Text(f.label, style: const TextStyle(fontSize: 11.5)),
                    visualDensity: VisualDensity.compact,
                    selected: selected,
                    selectedColor: const Color(0xFF10B981).withValues(alpha: 0.2),
                    labelStyle: TextStyle(
                      color: selected
                          ? const Color(0xFF10B981)
                          : (isDark ? Colors.white70 : Colors.black87),
                      fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                    ),
                    onSelected: (_) => setState(() => _selectedTierFilter = f.value),
                  ),
                );
              }).toList(),
            ),
          ),

          // Callable vs Non-Callable Filter Chips
          if (hasCallable || hasNonCallable) ...[
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: callableFilters.map((f) {
                  final selected = _selectedCallableFilter == f.value;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      key: ValueKey('bank_detail_callable_${f.value}'),
                      label: Text(f.label, style: const TextStyle(fontSize: 11.5)),
                      visualDensity: VisualDensity.compact,
                      selected: selected,
                      selectedColor: gold.withValues(alpha: 0.2),
                      labelStyle: TextStyle(
                        color: selected ? gold : (isDark ? Colors.white70 : Colors.black87),
                        fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                      ),
                      onSelected: (_) => setState(() => _selectedCallableFilter = f.value),
                    ),
                  );
                }).toList(),
              ),
            ),
          ],

          const SizedBox(height: 14),
          if (groupedSections.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: Text(
                  'No verified slabs match the selected customer tier or callability filter.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: isDark ? Colors.white54 : Colors.black54,
                  ),
                ),
              ),
            )
          else
            ...groupedSections.map((sec) => Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          sec.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white70 : Colors.black87,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${sec.slabs.length} ${sec.slabs.length == 1 ? 'slab' : 'slabs'}',
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark ? Colors.white54 : Colors.black54,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _buildVerifiedTable(context, sec.slabs, gold),
                ],
              ),
            ),),
        ],
      ),
    );
  }

  Widget _buildVerifiedTable(BuildContext context, List<VerifiedFdRate> rates, Color gold) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final maxRate = rates.map((r) => r.interestRate).reduce(max);
    final hasSpecialScheme = rates.any((r) =>
        r.rateCategory == RateCategory.specialScheme ||
        (r.schemeName != null && r.schemeName!.trim().isNotEmpty),);

    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFF16A34A).withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Table(
              border: TableBorder(
                horizontalInside: BorderSide(color: Theme.of(context).dividerColor),
                verticalInside: BorderSide(color: Theme.of(context).dividerColor),
              ),
              columnWidths: const {
                0: FlexColumnWidth(2.3),
                1: FlexColumnWidth(1.4),
                2: FlexColumnWidth(1.8),
              },
              children: [
                TableRow(
                  decoration: const BoxDecoration(color: Color(0xFF052E16)),
                  children: [
                    _buildTableCell(context, 'Tenure', isHeader: true),
                    _buildTableCell(context, 'Rate', isHeader: true),
                    _buildTableCell(context, 'Terms', isHeader: true),
                  ],
                ),
                ...rates.map((rate) {
                  final isHighest = rate.interestRate == maxRate;
                  final isSpecial = rate.rateCategory == RateCategory.specialScheme ||
                      (rate.schemeName != null && rate.schemeName!.trim().isNotEmpty);

                  return TableRow(
                    decoration: isHighest ? BoxDecoration(color: gold.withValues(alpha: 0.08)) : null,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              rate.tenureDescription,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: isHighest ? FontWeight.bold : FontWeight.w500,
                                color: isHighest ? gold : null,
                              ),
                            ),
                            if (isSpecial) ...[
                              const SizedBox(height: 3),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF8B5CF6).withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: const Color(0xFF8B5CF6).withValues(alpha: 0.4)),
                                ),
                                child: Text(
                                  'Special: ${rate.schemeName ?? 'Promotional'}',
                                  style: const TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF8B5CF6),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      _buildTableCell(context, '${rate.interestRate.toStringAsFixed(2)}% p.a.', isHighlight: isHighest, gold: gold),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              rate.compoundingFrequency.displayLabel,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white70 : Colors.black87,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              rate.isCallable ? 'Callable' : 'Non-Callable',
                              style: TextStyle(
                                fontSize: 10,
                                color: rate.isCallable
                                    ? const Color(0xFF10B981)
                                    : Colors.orangeAccent,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            if (rate.reviewNotes != null && rate.reviewNotes!.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                rate.reviewNotes!,
                                style: const TextStyle(
                                  fontSize: 8.5,
                                  fontStyle: FontStyle.italic,
                                  color: Color(0xFF8B5CF6),
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  );
                }),
              ],
            ),
          ),
          if (hasSpecialScheme) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
              child: Row(
                children: [
                  const Icon(Icons.info_outline, size: 12, color: Color(0xFF8B5CF6)),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'Special scheme rates are subject to specific bank eligibility criteria and terms.',
                      style: TextStyle(
                        fontSize: 10,
                        fontStyle: FontStyle.italic,
                        color: Theme.of(context).textTheme.bodySmall?.color ?? Colors.grey,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBankInfo(BuildContext context, BankInfo? legacyBank, Bank bank, Color gold) {
    final websiteUrl = (legacyBank != null && legacyBank.website.isNotEmpty)
        ? legacyBank.website
        : (bank.officialWebsite ?? '');

    return GlassmorphicCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Bank Information', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Theme.of(context).textTheme.bodyLarge?.color)),
          const SizedBox(height: 16),
          if (legacyBank != null && legacyBank.minFdAmount > 0)
            _buildInfoRow(context, Icons.money, 'Min FD Amount', '\u20B9${legacyBank.minFdAmount}'),
          if (legacyBank != null && legacyBank.maxFdTenure.isNotEmpty)
            _buildInfoRow(context, Icons.calendar_today, 'Max Tenure', legacyBank.maxFdTenure),
          if (legacyBank != null && legacyBank.customerCare.isNotEmpty)
            _buildInfoRow(context, Icons.support_agent, 'Customer Care', legacyBank.customerCare, color: gold),
          if (websiteUrl.isNotEmpty)
            _buildInfoRow(
              context,
              Icons.language,
              'Official Website',
              websiteUrl,
              isLink: true,
              color: gold,
              onTap: () => BankDetailScreen.launchBankWebsite(context, websiteUrl),
            ),
          if (legacyBank != null && legacyBank.totalBranches.isNotEmpty)
            _buildInfoRow(context, Icons.location_city, 'Branches', legacyBank.totalBranches),
          if (legacyBank != null && legacyBank.established.isNotEmpty)
            _buildInfoRow(context, Icons.history, 'Established', legacyBank.established),
        ],
      ),
    );
  }

  Widget _buildInfoRow(
    BuildContext context,
    IconData icon,
    String label,
    String value, {
    bool isLink = false,
    Color? color,
    VoidCallback? onTap,
  }) {
    final linkColor = color ?? Theme.of(context).primaryColor;
    final valueWidget = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13,
              color: isLink ? linkColor : Theme.of(context).textTheme.bodyMedium?.color,
              decoration: isLink ? TextDecoration.underline : null,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (isLink && onTap != null) ...[
          const SizedBox(width: 4),
          Icon(Icons.open_in_new, size: 14, color: linkColor),
        ],
      ],
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 12.0),
      child: Row(
        children: [
          Icon(icon, size: 20, color: Theme.of(context).textTheme.bodySmall?.color),
          const SizedBox(width: 12),
          Text(label, style: TextStyle(color: Theme.of(context).textTheme.bodySmall?.color)),
          const Spacer(),
          Flexible(
            child: onTap != null
                ? InkWell(
                    onTap: onTap,
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: valueWidget,
                    ),
                  )
                : valueWidget,
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActions(BuildContext context, Color gold, Bank? bank) {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      alignment: WrapAlignment.center,
      children: [
        Semantics(
          button: true,
          label: 'Calculate FD Returns',
          child: ElevatedButton.icon(
            onPressed: () => context.push('/calculator/fd'),
            icon: const Icon(Icons.calculate),
            label: const Text('Calculate FD Returns'),
            style: ElevatedButton.styleFrom(
              backgroundColor: gold,
              foregroundColor: Colors.white,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            ),
          ),
        ),
        Semantics(
          button: true,
          label: 'Calculate RD Returns',
          child: ElevatedButton.icon(
            onPressed: () => context.push('/calculator/rd'),
            icon: const Icon(Icons.calculate_outlined),
            label: const Text('Calculate RD Returns'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(context).primaryColor,
              foregroundColor: Colors.white,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            ),
          ),
        ),
        Semantics(
          button: true,
          label: 'Compare with Others',
          child: OutlinedButton.icon(
            onPressed: () => context.go('/compare'),
            icon: const Icon(Icons.list_alt),
            label: const Text('Compare with Others'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            ),
          ),
        ),
        Semantics(
          button: true,
          label: 'Compare Side-by-Side',
          child: OutlinedButton.icon(
            key: const ValueKey('bank_detail_compare_two_banks_button'),
            onPressed: () => context.push('/compare/two-banks?bankA=${Uri.encodeComponent(bank?.id ?? '')}'),
            icon: const Icon(Icons.compare_arrows),
            label: const Text('Compare Side-by-Side'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            ),
          ),
        ),
      ],
    );
  }
}
