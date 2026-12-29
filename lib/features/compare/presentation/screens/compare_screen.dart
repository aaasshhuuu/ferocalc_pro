import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/data/bank_rate_repository.dart';
import '../../../../core/models/bank.dart';
import '../../../../core/models/fd_rate.dart';
import '../../../../core/models/verified_fd_rate.dart';
import '../../../../core/services/ad_service.dart';
import '../../../../core/services/rate_display_config.dart';
import '../../../../core/services/rate_freshness_service.dart';
import '../../../../core/services/verified_rate_service.dart';
import '../../../../core/utils/date_formatter.dart';
import '../../../../core/utils/financial_math.dart';
import '../../../../core/utils/responsive.dart';
import '../../../../core/widgets/custom_app_bar.dart';
import '../../../../core/widgets/fd_rate_card.dart';
import '../../../../core/widgets/official_rates_notice_card.dart';
import '../../../../core/widgets/verification_badge.dart';
import '../../../../core/widgets/verified_rate_badge.dart';
import '../widgets/compare_native_ad_card.dart';

class CompareScreen extends StatefulWidget {

  const CompareScreen({Key? key, this.initialSource}) : super(key: key);
  final String? initialSource;

  /// Returns the total item count for the verified bank list including
  /// native ad slots after the 4th bank (when >= 5) and 10th bank (when >= 11).
  static int verifiedListItemCount(int bankCount) {
    if (bankCount < 5) return bankCount;
    if (bankCount < 11) return bankCount + 1;
    return bankCount + 2;
  }

  /// Resolves whether a given [index] in the verified bank list is a native ad
  /// slot or maps to a bank summary at `bankIndex`.
  static ({bool isAd, int slotNumber, int bankIndex}) resolveVerifiedListItem(
    int index,
    int bankCount,
  ) {
    if (bankCount >= 5 && index == 4) {
      return (isAd: true, slotNumber: 1, bankIndex: -1);
    }
    if (bankCount >= 11 && index == 11) {
      return (isAd: true, slotNumber: 2, bankIndex: -1);
    }
    int bankIndex = index;
    if (bankCount >= 11 && index > 11) {
      bankIndex -= 2;
    } else if (bankCount >= 5 && index > 4) {
      bankIndex -= 1;
    }
    return (isAd: false, slotNumber: 0, bankIndex: bankIndex);
  }

  @override
  State<CompareScreen> createState() => _CompareScreenState();
}

class _CompareScreenState extends State<CompareScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  String _selectedSource = 'verified'; // 'verified' (Official Verified) or 'all' (Unverified Reference)
  List<Bank> _verifiedBanks = [];
  List<VerifiedFdRate> _verifiedRates = [];
  bool _isLoadingVerified = false;
  String? _verifiedError;

  // Quick filters for Verified mode (ALL = unfiltered across DAYS & CALENDAR)
  String _verifiedCustomerFilter = 'ALL'; // 'ALL', 'REGULAR', 'SENIOR_CITIZEN'
  String _verifiedTenureFilter = 'ALL'; // 'ALL', '1 Year', '2 Years', '3 Years', '5 Years'
  bool _hasCustomVerifiedFilter = false;

  static const List<({String label, int days, int years})> _verifiedTenureQuickOptions = [
    (label: '1 Year', days: 365, years: 1),
    (label: '2 Years', days: 730, years: 2),
    (label: '3 Years', days: 1095, years: 3),
    (label: '5 Years', days: 1825, years: 5),
  ];

  @override
  void initState() {
    super.initState();
    if (widget.initialSource == 'all' || widget.initialSource == 'verified') {
      _selectedSource = widget.initialSource!;
    }
    _loadVerifiedRates();
  }

  Future<void> _loadVerifiedRates() async {
    setState(() {
      _isLoadingVerified = true;
      _verifiedError = null;
    });
    try {
      final results = await Future.wait<dynamic>([
        VerifiedRateService.fetchBanks(),
        VerifiedRateService.fetchAll(isCallable: null),
      ]);
      final banks = results[0] as List<Bank>;
      final res = results[1] as VerifiedRatesResponse;
      if (mounted) {
        setState(() {
          _verifiedBanks = banks;
          _verifiedRates = res.rates;
          _isLoadingVerified = false;
          if (res.hasError) {
            _verifiedError = res.errorMessage ?? res.note ?? 'Could not reach the verified rate service.';
          } else {
            _verifiedError = null;
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoadingVerified = false;
          _verifiedError = 'Could not reach the verified rate service.';
        });
      }
    }
  }

  // Filter state
  TenureDomain _tenureDomain = TenureDomain.days;
  int _tenureDays = 365;
  int _calYears = 1;
  int _calMonths = 0;
  int _calDays = 0;
  String? _calendarValidationError;

  static const List<Map<String, dynamic>> _calendarPresets = [
    {'label': '6 Months', 'years': 0, 'months': 6, 'days': 0},
    {'label': '1 Year',   'years': 1, 'months': 0, 'days': 0},
    {'label': '2 Years',  'years': 2, 'months': 0, 'days': 0},
    {'label': '3 Years',  'years': 3, 'months': 0, 'days': 0},
    {'label': '5 Years',  'years': 5, 'months': 0, 'days': 0},
  ];

  CustomerType _customerType = CustomerType.regular;
  double _depositAmount = 100000;
  String _selectedBankType = 'All';

  final Map<String, int> _tenureOptions = {
    '1 Year': 365,
    '2 Years': 730,
    '3 Years': 1095,
    '5 Years': 1825,
  };

  final List<String> _bankTypes = ['All', 'Public', 'Private', 'Small Finance', 'Foreign'];

  String? _validateCalendarInput(int y, int m, int d) {
    if (y < 0 || m < 0 || d < 0) {
      return 'Tenure components must be non-negative.';
    }
    if (m > 11) {
      return 'Months must be between 0 and 11.';
    }
    if (y == 0 && m == 0 && d == 0) {
      return 'At least one tenure component must be greater than zero.';
    }
    return null;
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool get _hasActiveFilters {
    if (_selectedSource == 'verified') {
      return _verifiedCustomerFilter != 'ALL' ||
          _verifiedTenureFilter != 'ALL' ||
          _hasCustomVerifiedFilter ||
          _selectedBankType != 'All';
    }
    return _tenureDomain != TenureDomain.days ||
        _tenureDays != 365 ||
        _calYears != 1 ||
        _calMonths != 0 ||
        _calDays != 0 ||
        _customerType != CustomerType.regular ||
        _selectedBankType != 'All' ||
        _depositAmount != 100000;
  }

  int get _activeFilterCount {
    if (_selectedSource == 'verified') {
      int count = 0;
      if (_verifiedCustomerFilter != 'ALL') count++;
      if (_verifiedTenureFilter != 'ALL' || _hasCustomVerifiedFilter) count++;
      if (_selectedBankType != 'All') count++;
      return count;
    }
    int count = 0;
    if (_tenureDomain == TenureDomain.calendar) {
      count++;
    } else if (_tenureDays != 365) {
      count++;
    }
    if (_customerType != CustomerType.regular) count++;
    if (_selectedBankType != 'All') count++;
    if (_depositAmount != 100000) count++;
    return count;
  }

  void _resetFilters() {
    setState(() {
      _tenureDomain = TenureDomain.days;
      _tenureDays = 365;
      _calYears = 1;
      _calMonths = 0;
      _calDays = 0;
      _calendarValidationError = null;
      _customerType = CustomerType.regular;
      _selectedBankType = 'All';
      _depositAmount = 100000;
      _verifiedCustomerFilter = 'ALL';
      _verifiedTenureFilter = 'ALL';
      _hasCustomVerifiedFilter = false;
    });
  }

  String get _currentTenureLabel {
    if (_tenureDomain == TenureDomain.calendar) {
      for (final p in _calendarPresets) {
        if (p['years'] == _calYears && p['months'] == _calMonths && p['days'] == _calDays) {
          return p['label'] as String;
        }
      }
      final parts = <String>[];
      if (_calYears > 0) parts.add('$_calYears ${_calYears == 1 ? 'Year' : 'Years'}');
      if (_calMonths > 0) parts.add('$_calMonths ${_calMonths == 1 ? 'Month' : 'Months'}');
      if (_calDays > 0) parts.add('$_calDays ${_calDays == 1 ? 'Day' : 'Days'}');
      return parts.isEmpty ? '0 Days' : parts.join(' ');
    }
    for (final entry in _tenureOptions.entries) {
      if (entry.value == _tenureDays) return entry.key;
    }
    return '${_tenureDays}d';
  }

  Widget _buildSourceSegmentedControl(BuildContext context, bool isDark, Color gold) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF132235) : Colors.grey[200],
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              key: const ValueKey('compare_source_unverified'),
              onTap: () => setState(() => _selectedSource = 'all'),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: _selectedSource == 'all'
                      ? (isDark ? const Color(0xFF1E3A5F) : Colors.white)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: _selectedSource == 'all' && !isDark
                      ? [const BoxShadow(color: Colors.black12, blurRadius: 4, offset: Offset(0, 1))]
                      : null,
                ),
                alignment: Alignment.center,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'All Banks (Reference)',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: _selectedSource == 'all' ? FontWeight.bold : FontWeight.w500,
                      color: _selectedSource == 'all'
                          ? (isDark ? Colors.white : Colors.black87)
                          : (isDark ? Colors.white60 : Colors.black54),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: InkWell(
              key: const ValueKey('compare_source_verified'),
              onTap: () {
                setState(() => _selectedSource = 'verified');
                _loadVerifiedRates();
              },
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: _selectedSource == 'verified'
                      ? const Color(0xFF052E16)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  border: _selectedSource == 'verified'
                      ? Border.all(color: const Color(0xFF16A34A), width: 1)
                      : null,
                ),
                alignment: Alignment.center,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.verified_rounded,
                      size: 14,
                      color: _selectedSource == 'verified' ? const Color(0xFF22C55E) : Colors.grey,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Verified Rates',
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: _selectedSource == 'verified' ? FontWeight.bold : FontWeight.w500,
                            color: _selectedSource == 'verified'
                                ? const Color(0xFF22C55E)
                                : (isDark ? Colors.white60 : Colors.black54),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFiltersButton(BuildContext context, bool isDark, Color gold) {
    final hasFilters = _hasActiveFilters;
    return InkWell(
      key: const ValueKey('compare_filters_button'),
      onTap: () => _showFilterBottomSheet(context),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: hasFilters ? gold.withValues(alpha: 0.15) : (isDark ? const Color(0xFF1A2634) : Colors.grey[100]),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: hasFilters ? gold : (isDark ? Colors.white12 : Colors.black12),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.tune, size: 16, color: hasFilters ? gold : (isDark ? Colors.white70 : Colors.black54)),
            const SizedBox(width: 4),
            Text(
              hasFilters ? 'Filters ($_activeFilterCount)' : 'Filters',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: hasFilters ? gold : (isDark ? Colors.white70 : Colors.black87),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCustomerTypeChip(BuildContext context, bool isDark, Color gold) {
    final bool isVerified = _selectedSource == 'verified';
    final bool isActive = isVerified
        ? _verifiedCustomerFilter != 'ALL'
        : _customerType == CustomerType.seniorCitizen;
    final String label = isVerified
        ? (_verifiedCustomerFilter == 'SENIOR_CITIZEN'
            ? 'Customer: Senior'
            : (_verifiedCustomerFilter == 'REGULAR' ? 'Customer: Regular' : 'Customer: All'))
        : (_customerType == CustomerType.seniorCitizen ? 'Customer: Senior' : 'Customer: Regular');

    return InkWell(
      key: const ValueKey('compare_customer_chip'),
      onTap: () {
        setState(() {
          if (isVerified) {
            if (_verifiedCustomerFilter == 'ALL') {
              _verifiedCustomerFilter = 'REGULAR';
            } else if (_verifiedCustomerFilter == 'REGULAR') {
              _verifiedCustomerFilter = 'SENIOR_CITIZEN';
            } else {
              _verifiedCustomerFilter = 'ALL';
            }
          } else {
            _customerType = _customerType == CustomerType.seniorCitizen
                ? CustomerType.regular
                : CustomerType.seniorCitizen;
          }
        });
      },
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: isActive ? gold.withValues(alpha: 0.15) : (isDark ? const Color(0xFF1A2634) : Colors.grey[100]),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isActive ? gold : (isDark ? Colors.white12 : Colors.black12),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.person, size: 14, color: isActive ? gold : (isDark ? Colors.white54 : Colors.black45)),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
                color: isActive ? gold : (isDark ? Colors.white70 : Colors.black87),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTenureChip(BuildContext context, bool isDark, Color gold) {
    final isVerified = _selectedSource == 'verified';
    final isCustom = isVerified
        ? (_verifiedTenureFilter != 'ALL' || _hasCustomVerifiedFilter)
        : (_tenureDomain == TenureDomain.calendar || _tenureDays != 365);
    final labelText = isVerified
        ? (_hasCustomVerifiedFilter
            ? _currentTenureLabel
            : (_verifiedTenureFilter == 'ALL' ? 'All Tenures' : _verifiedTenureFilter))
        : _currentTenureLabel;

    return InkWell(
      key: const ValueKey('compare_tenure_chip'),
      onTap: () => _showFilterBottomSheet(context),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: isCustom ? gold.withValues(alpha: 0.15) : (isDark ? const Color(0xFF1A2634) : Colors.grey[100]),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isCustom ? gold : (isDark ? Colors.white12 : Colors.black12),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.schedule, size: 14, color: isCustom ? gold : (isDark ? Colors.white54 : Colors.black45)),
            const SizedBox(width: 4),
            Text(
              'Tenure: $labelText',
              style: TextStyle(
                fontSize: 12,
                fontWeight: isCustom ? FontWeight.bold : FontWeight.normal,
                color: isCustom ? gold : (isDark ? Colors.white70 : Colors.black87),
              ),
            ),
            const SizedBox(width: 2),
            Icon(Icons.arrow_drop_down, size: 16, color: isCustom ? gold : (isDark ? Colors.white54 : Colors.black45)),
          ],
        ),
      ),
    );
  }

  Widget _buildDepositChip(BuildContext context, bool isDark, Color gold) {
    final isCustom = _depositAmount != 100000;
    return InkWell(
      key: const ValueKey('compare_deposit_chip'),
      onTap: () => _showFilterBottomSheet(context),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: isCustom ? gold.withValues(alpha: 0.15) : (isDark ? const Color(0xFF1A2634) : Colors.grey[100]),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isCustom ? gold : (isDark ? Colors.white12 : Colors.black12),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.currency_rupee, size: 14, color: isCustom ? gold : (isDark ? Colors.white54 : Colors.black45)),
            Text(
              'Deposit: ${FinancialMath.formatCurrencyRounded(_depositAmount)}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: isCustom ? FontWeight.bold : FontWeight.normal,
                color: isCustom ? gold : (isDark ? Colors.white70 : Colors.black87),
              ),
            ),
            const SizedBox(width: 2),
            Icon(Icons.arrow_drop_down, size: 16, color: isCustom ? gold : (isDark ? Colors.white54 : Colors.black45)),
          ],
        ),
      ),
    );
  }

  void _showFilterBottomSheet(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const Color gold = Color(0xFFC9A96E);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? Theme.of(context).cardColor : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            int count;
            if (_selectedSource == 'verified') {
              final matchingVerified = _verifiedRates.where((r) {
                if (_tenureDomain == TenureDomain.calendar) {
                  if (r.tenureDomain != TenureDomain.calendar) return false;
                  return r.coversCalendarTenure(years: _calYears, months: _calMonths, daysCal: _calDays) == true;
                } else {
                  if (r.tenureDomain != TenureDomain.days) return false;
                  return r.coverstenure(_tenureDays);
                }
              }).where((r) {
                if (_selectedBankType == 'All') return true;
                final bank = BankRateRepository.getBankById(r.bankId) ?? r.toBank();
                return bank.typeLabel.toLowerCase().contains(_selectedBankType.toLowerCase());
              });
              count = matchingVerified.length;
            } else {
              final effectiveTenureDays = _tenureDomain == TenureDomain.days
                  ? _tenureDays
                  : (_calYears * 365 + _calMonths * 30 + _calDays);
              final currentComparison = BankRateRepository.compareRates(
                tenureDays: effectiveTenureDays,
                customerType: _customerType,
              );
              final currentTypeFiltered = _selectedBankType == 'All'
                  ? currentComparison
                  : currentComparison.where((entry) {
                      final bank = entry['bank'] as Bank?;
                      if (bank == null) return false;
                      return bank.typeLabel.toLowerCase().contains(_selectedBankType.toLowerCase());
                    }).toList();
              count = currentTypeFiltered.length;
            }

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: 12,
                  bottom: MediaQuery.of(context).viewInsets.bottom + 16,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: isDark ? Colors.white24 : Colors.black12,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Filter FD Rates',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                          if (_hasActiveFilters)
                            TextButton(
                              onPressed: () {
                                _resetFilters();
                                setSheetState(() {});
                              },
                              child: const Text('Reset to default', style: TextStyle(color: gold)),
                            ),
                        ],
                      ),
                      const Divider(height: 20),

                      // Customer Type
                      Text(
                        'Customer Type',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<CustomerType>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: CustomerType.regular,
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('Regular', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 12)),
                            ),
                          ),
                          ButtonSegment(
                            value: CustomerType.seniorCitizen,
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('Senior Citizen', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 12)),
                            ),
                          ),
                        ],
                        selected: {_customerType},
                        onSelectionChanged: (v) {
                          setState(() => _customerType = v.first);
                          setSheetState(() {});
                        },
                        style: const ButtonStyle(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                          padding: WidgetStatePropertyAll(
                            EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Bank Type
                      Text(
                        'Bank Type',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _bankTypes.map((type) => ChoiceChip(
                          label: Text(type, style: const TextStyle(fontSize: 12)),
                          selected: _selectedBankType == type,
                          selectedColor: gold.withValues(alpha: 0.2),
                          labelStyle: TextStyle(
                            color: _selectedBankType == type ? gold : (isDark ? Colors.white70 : Colors.black87),
                            fontWeight: _selectedBankType == type ? FontWeight.bold : FontWeight.normal,
                          ),
                          onSelected: (_) {
                            setState(() => _selectedBankType = type);
                            setSheetState(() {});
                          },
                        ),).toList(),
                      ),
                      const SizedBox(height: 16),

                      // Tenure
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Tenure',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                          Text(
                            _tenureDomain == TenureDomain.calendar ? 'Calendar Domain' : 'Days Domain',
                            style: const TextStyle(fontSize: 11, color: gold, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      // Tenure Domain Switcher: Days vs Calendar
                      SegmentedButton<TenureDomain>(
                        key: const ValueKey('compare_tenure_domain_toggle'),
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: TenureDomain.days,
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('Days', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 12)),
                            ),
                            icon: Icon(Icons.calendar_today, size: 14),
                          ),
                          ButtonSegment(
                            value: TenureDomain.calendar,
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('Calendar', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 12)),
                            ),
                            icon: Icon(Icons.date_range, size: 14),
                          ),
                        ],
                        selected: {_tenureDomain},
                        onSelectionChanged: (v) {
                          setState(() {
                            _tenureDomain = v.first;
                            if (_tenureDomain == TenureDomain.calendar) {
                              _calendarValidationError = _validateCalendarInput(_calYears, _calMonths, _calDays);
                            } else {
                              _calendarValidationError = null;
                            }
                          });
                          setSheetState(() {});
                        },
                        style: const ButtonStyle(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                          padding: WidgetStatePropertyAll(
                            EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),

                      if (_tenureDomain == TenureDomain.days) ...[
                        Row(
                          children: _tenureOptions.entries.map((e) => Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 3),
                              child: InkWell(
                                onTap: () {
                                  setState(() => _tenureDays = e.value);
                                  setSheetState(() {});
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: _tenureDays == e.value ? gold : Colors.transparent,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: _tenureDays == e.value ? gold : (isDark ? Colors.white24 : Colors.black26),
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      e.key,
                                      maxLines: 1,
                                      softWrap: false,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: _tenureDays == e.value ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),).toList(),
                        ),
                      ] else ...[
                        // Calendar presets
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: _calendarPresets.map((p) {
                            final isPresetSelected = _calYears == p['years'] && _calMonths == p['months'] && _calDays == p['days'];
                            return ChoiceChip(
                              key: ValueKey('calendar_preset_${p['label']}'),
                              label: Text(p['label'] as String, style: const TextStyle(fontSize: 12)),
                              selected: isPresetSelected,
                              selectedColor: gold.withValues(alpha: 0.25),
                              labelStyle: TextStyle(
                                color: isPresetSelected ? gold : (isDark ? Colors.white70 : Colors.black87),
                                fontWeight: isPresetSelected ? FontWeight.bold : FontWeight.normal,
                              ),
                              onSelected: (_) {
                                setState(() {
                                  _calYears = p['years'] as int;
                                  _calMonths = p['months'] as int;
                                  _calDays = p['days'] as int;
                                  _calendarValidationError = null;
                                });
                                setSheetState(() {});
                              },
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 10),
                        // Custom Calendar Component Inputs
                        Row(
                          children: [
                            Expanded(
                              child: _buildComponentInput(
                                label: 'Years',
                                value: _calYears,
                                onChanged: (val) {
                                  final y = int.tryParse(val) ?? 0;
                                  setState(() {
                                    _calYears = y;
                                    _calendarValidationError = _validateCalendarInput(_calYears, _calMonths, _calDays);
                                  });
                                  setSheetState(() {});
                                },
                                isDark: isDark,
                                gold: gold,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _buildComponentInput(
                                label: 'Months',
                                value: _calMonths,
                                onChanged: (val) {
                                  final m = int.tryParse(val) ?? 0;
                                  setState(() {
                                    _calMonths = m;
                                    _calendarValidationError = _validateCalendarInput(_calYears, _calMonths, _calDays);
                                  });
                                  setSheetState(() {});
                                },
                                isDark: isDark,
                                gold: gold,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _buildComponentInput(
                                label: 'Days',
                                value: _calDays,
                                onChanged: (val) {
                                  final d = int.tryParse(val) ?? 0;
                                  setState(() {
                                    _calDays = d;
                                    _calendarValidationError = _validateCalendarInput(_calYears, _calMonths, _calDays);
                                  });
                                  setSheetState(() {});
                                },
                                isDark: isDark,
                                gold: gold,
                              ),
                            ),
                          ],
                        ),
                        if (_calendarValidationError != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            _calendarValidationError!,
                            key: const ValueKey('calendar_validation_error_text'),
                            style: const TextStyle(color: Colors.redAccent, fontSize: 11, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ],
                      const SizedBox(height: 16),

                      // Deposit Amount
                      Row(
                        children: [
                          Text(
                            'Deposit Amount: ',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                          Text(
                            FinancialMath.formatCurrencyRounded(_depositAmount),
                            style: const TextStyle(fontSize: 14, color: gold, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                      SliderTheme(
                        data: SliderThemeData(
                          activeTrackColor: gold,
                          thumbColor: gold,
                          inactiveTrackColor: gold.withValues(alpha: 0.2),
                        ),
                        child: Slider(
                          value: _depositAmount,
                          min: 10000,
                          max: 10000000,
                          divisions: 100,
                          onChanged: (v) {
                            setState(() => _depositAmount = v);
                            setSheetState(() {});
                          },
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Apply Button
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: gold,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: (_tenureDomain == TenureDomain.calendar && _calendarValidationError != null)
                              ? null
                              : () {
                                  Navigator.of(context).pop();
                                  if (_selectedSource == 'verified') {
                                    setState(() {
                                      _hasCustomVerifiedFilter = true;
                                      _verifiedTenureFilter = 'ALL';
                                      _verifiedCustomerFilter = _customerType == CustomerType.seniorCitizen
                                          ? 'SENIOR_CITIZEN'
                                          : 'REGULAR';
                                    });
                                  }
                                },
                          child: Text(
                            'Apply Filters ($count rates)',
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildComponentInput({
    required String label,
    required int value,
    required ValueChanged<String> onChanged,
    required bool isDark,
    required Color gold,
  }) {
    return TextFormField(
      key: ValueKey('calendar_input_$label'),
      initialValue: value.toString(),
      keyboardType: TextInputType.number,
      style: TextStyle(fontSize: 13, color: isDark ? Colors.white : Colors.black87),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(fontSize: 11, color: isDark ? Colors.white60 : Colors.black54),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: gold, width: 1.5),
        ),
      ),
      onChanged: onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    const Color gold = Color(0xFFC9A96E);

    final effectiveTenureDays = _tenureDomain == TenureDomain.days
        ? _tenureDays
        : (_calYears * 365 + _calMonths * 30 + _calDays);

    // Get filtered rates
    final comparison = BankRateRepository.compareRates(
      tenureDays: effectiveTenureDays,
      customerType: _customerType,
    );

    // Further filter by bank type
    final typeFiltered = _selectedBankType == 'All'
        ? comparison
        : comparison.where((entry) {
            final bank = entry['bank'] as Bank?;
            if (bank == null) return false;
            return bank.typeLabel.toLowerCase().contains(_selectedBankType.toLowerCase());
          }).toList();

    // Further filter by search query (case-insensitive, trimmed, partial match)
    final trimmedQuery = _searchQuery.trim().toLowerCase();
    final filtered = trimmedQuery.isEmpty
        ? typeFiltered
        : typeFiltered.where((entry) {
            final bank = entry['bank'] as Bank?;
            if (bank == null) return false;
            final name = bank.name.toLowerCase();
            final shortName = bank.shortName.toLowerCase();
            final id = bank.id.toLowerCase();
            final combined = '$name $shortName ${bank.typeLabel.toLowerCase()}';
            return name.contains(trimmedQuery) ||
                shortName.contains(trimmedQuery) ||
                id.contains(trimmedQuery) ||
                combined.contains(trimmedQuery);
          }).toList();

    // Group & filter live verified slabs by bankId across DAYS and CALENDAR domains
    final verifiedGrouped = _buildVerifiedBankSummaries(trimmedQuery);
    final verifiedSummaries = verifiedGrouped.summaries;
    final hasIndeterminateMatches = verifiedGrouped.hasIndeterminateMatches;
    final totalVerifiedSlabs = verifiedGrouped.totalMatchingSlabs;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        context.go('/home');
      },
      child: Scaffold(
        backgroundColor: isDark ? Theme.of(context).scaffoldBackgroundColor : Colors.grey[50],
        appBar: const CustomAppBar(title: 'Compare FD Rates', showBackButton: false),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1200),
              child: CustomScrollView(
                slivers: [
                  // Compact Filters
                  SliverToBoxAdapter(
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                      decoration: BoxDecoration(
                        color: isDark ? Theme.of(context).cardColor : Colors.white,
                        boxShadow: [
                          if (!isDark)
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.05),
                              blurRadius: 4,
                              offset: const Offset(0, 2),
                            ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Source Switcher: Unverified Reference vs Official Verified
                          _buildSourceSegmentedControl(context, isDark, gold),

                          if (_selectedSource == 'verified') ...[
                            // Best for Me FD Finder Banner
                            InkWell(
                              key: const ValueKey('open_smart_fd_discovery_button'),
                              onTap: () => context.push('/discovery/best-for-me'),
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: isDark
                                        ? [const Color(0xFF10B981).withValues(alpha: 0.25), const Color(0xFF10B981).withValues(alpha: 0.08)]
                                        : [const Color(0xFF10B981).withValues(alpha: 0.15), const Color(0xFF10B981).withValues(alpha: 0.05)],
                                  ),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.5)),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF10B981).withValues(alpha: 0.2),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(Icons.auto_awesome, color: Color(0xFF10B981), size: 18),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  'Best for Me FD Finder',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.bold,
                                                    color: isDark ? Colors.white : Colors.black87,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                                decoration: BoxDecoration(
                                                  color: gold.withValues(alpha: 0.2),
                                                  borderRadius: BorderRadius.circular(4),
                                                ),
                                                child: const Text(
                                                  'NEW',
                                                  style: TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: gold),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 1),
                                          Text(
                                            'Discover highest verified rates matching your exact amount & tenure',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: isDark ? Colors.white60 : Colors.black54,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const Icon(Icons.arrow_forward_ios_rounded, size: 14, color: Color(0xFF10B981)),
                                  ],
                                ),
                              ),
                            ),
                          ],

                          // Two-Bank Comparison Banner
                          Semantics(
                            button: true,
                            label: 'Compare Two Banks Side-by-Side. Direct like-for-like FD rates and terms comparison',
                            child: InkWell(
                              key: const ValueKey('open_two_bank_compare_button'),
                              onTap: () => context.push('/compare/two-banks'),
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 12),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: isDark
                                        ? [gold.withAlpha(45), gold.withAlpha(15)]
                                        : [gold.withAlpha(35), gold.withAlpha(15)],
                                  ),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: gold.withAlpha(80)),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: gold.withAlpha(40),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(Icons.compare_arrows_rounded, color: gold, size: 18),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Compare Two Banks Side-by-Side',
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.bold,
                                              color: isDark ? Colors.white : Colors.black87,
                                            ),
                                          ),
                                          const SizedBox(height: 1),
                                          Text(
                                            'Direct like-for-like FD rates & terms comparison',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: isDark ? Colors.white60 : Colors.black54,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const Icon(Icons.arrow_forward_ios_rounded, size: 14, color: gold),
                                  ],
                                ),
                              ),
                            ),
                          ),

                          if (!RateDisplayConfig.isLiveRateDisplayEnabled) ...[
                            const OfficialRatesNoticeCard(compact: true),
                            const SizedBox(height: 12),
                          ],

                          // Bank Search Field
                          TextField(
                            controller: _searchController,
                            style: TextStyle(
                              fontSize: 14,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                            decoration: InputDecoration(
                              hintText: 'Search banks...',
                              hintStyle: TextStyle(
                                fontSize: 14,
                                color: isDark ? Colors.white38 : Colors.black38,
                              ),
                              prefixIcon: Icon(
                                Icons.search,
                                color: isDark ? Colors.white54 : Colors.black45,
                                size: 20,
                              ),
                              suffixIcon: _searchQuery.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(
                                        Icons.clear,
                                        size: 18,
                                      ),
                                      onPressed: () {
                                        _searchController.clear();
                                        setState(() => _searchQuery = '');
                                      },
                                    )
                                  : null,
                              isDense: true,
                              filled: true,
                              fillColor: isDark ? const Color(0xFF1A2634) : Colors.grey[100],
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide(
                                  color: isDark ? Colors.white12 : Colors.black12,
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide(
                                  color: isDark ? Colors.white12 : Colors.black12,
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: gold, width: 1.5),
                              ),
                            ),
                            onChanged: (val) {
                              setState(() => _searchQuery = val);
                            },
                          ),
                          const SizedBox(height: 10),

                          // Compact Horizontally Scrollable Filter Bar
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                _buildFiltersButton(context, isDark, gold),
                                const SizedBox(width: 8),
                                _buildCustomerTypeChip(context, isDark, gold),
                                const SizedBox(width: 8),
                                ..._bankTypes.map((type) => Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ChoiceChip(
                                    label: Text(type, style: const TextStyle(fontSize: 12)),
                                    selected: _selectedBankType == type,
                                    selectedColor: gold.withValues(alpha: 0.2),
                                    labelStyle: TextStyle(
                                      color: _selectedBankType == type ? gold : (isDark ? Colors.white70 : Colors.black87),
                                      fontWeight: _selectedBankType == type ? FontWeight.bold : FontWeight.normal,
                                    ),
                                    onSelected: (_) => setState(() => _selectedBankType = type),
                                  ),
                                ),),
                                _buildTenureChip(context, isDark, gold),
                                const SizedBox(width: 8),
                                _buildDepositChip(context, isDark, gold),
                              ],
                            ),
                          ),
                          if (_selectedSource == 'verified') ...[
                            const SizedBox(height: 8),
                            _buildVerifiedQuickFilters(context, isDark, gold),
                          ],
                          const SizedBox(height: 10),

                          // Summary
                          Row(
                            children: [
                              Expanded(
                                child: Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        _selectedSource == 'verified'
                                            ? (_verifiedError != null
                                                ? 'Error loading verified rates'
                                                : (verifiedSummaries.isEmpty
                                                    ? '0 verified rates found'
                                                    : '${verifiedSummaries.length} ${verifiedSummaries.length == 1 ? 'bank' : 'banks'} \u2022 $totalVerifiedSlabs verified ${totalVerifiedSlabs == 1 ? 'slab' : 'slabs'}'))
                                            : (_tenureDomain == TenureDomain.calendar
                                                ? '${filtered.length} reference rates (approx. days)'
                                                : '${filtered.length} rates found'),
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 12, color: isDark ? Colors.white54 : Colors.black45),
                                      ),
                                    ),
                                    if (_hasActiveFilters) ...[
                                      const SizedBox(width: 8),
                                      GestureDetector(
                                        onTap: _resetFilters,
                                        child: const Text(
                                          'Reset all',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: gold,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (_selectedSource == 'verified') ...[
                                InkWell(
                                  onTap: () => context.push('/trust-center'),
                                  borderRadius: BorderRadius.circular(6),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: gold.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: gold.withValues(alpha: 0.3)),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.shield_outlined, size: 12, color: gold),
                                        SizedBox(width: 4),
                                        Text('Trust Center', style: TextStyle(fontSize: 10, color: gold, fontWeight: FontWeight.bold)),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                const VerifiedRateBadge(),
                              ] else
                                const VerificationBadge(status: VerificationStatus.pendingReview, compact: false),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),

                // Results
                if (_selectedSource == 'verified') ...[
                  if (_isLoadingVerified)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: CircularProgressIndicator(color: Color(0xFF10B981)),
                      ),
                    )
                  else if (verifiedSummaries.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24.0),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                _verifiedError != null ? Icons.cloud_off_rounded : Icons.search_off,
                                size: 48,
                                color: isDark ? Colors.white24 : Colors.black26,
                              ),
                              const SizedBox(height: 16),
                              Text(
                                _verifiedError != null
                                    ? '$_verifiedError\nSwitch to "All Banks (Reference)" for unverified bank estimates.'
                                    : (_searchQuery.trim().isNotEmpty
                                        ? 'No verified banks matching "${_searchQuery.trim()}"'
                                        : (hasIndeterminateMatches
                                            ? 'Exact calendar tenure coverage is unresolved without an anchor deposit date.\nNo confirmed verified rates available for this interval.'
                                            : 'No verified rates found for this criteria.\nSwitch to "All Banks (Reference)" for unverified bank estimates.')),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: isDark ? Colors.white38 : Colors.black38, fontSize: 14),
                              ),
                              if (_searchQuery.trim().isNotEmpty) ...[
                                const SizedBox(height: 12),
                                TextButton.icon(
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _searchQuery = '');
                                  },
                                  icon: const Icon(Icons.clear, size: 16, color: gold),
                                  label: const Text('Clear search', style: TextStyle(color: gold)),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: Responsive.screenPadding(context),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final resolved = CompareScreen.resolveVerifiedListItem(
                              index,
                              verifiedSummaries.length,
                            );
                            if (resolved.isAd) {
                              return CompareNativeAdCard(
                                key: ValueKey(
                                  'compare_native_ad_slot_${resolved.slotNumber}',
                                ),
                              );
                            }
                            return _buildVerifiedBankCard(
                              context,
                              verifiedSummaries[resolved.bankIndex],
                              isDark,
                              gold,
                            );
                          },
                          childCount: CompareScreen.verifiedListItemCount(
                            verifiedSummaries.length,
                          ),
                        ),
                      ),
                    ),
                ] else ...[
                  if (filtered.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24.0),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.search_off, size: 48, color: isDark ? Colors.white24 : Colors.black26),
                              const SizedBox(height: 16),
                              Text(
                                _searchQuery.trim().isNotEmpty
                                    ? 'No banks found matching "${_searchQuery.trim()}"'
                                    : 'No rates found for this criteria',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: isDark ? Colors.white38 : Colors.black38, fontSize: 14),
                              ),
                              if (_searchQuery.trim().isNotEmpty) ...[
                                const SizedBox(height: 12),
                                TextButton.icon(
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _searchQuery = '');
                                  },
                                  icon: const Icon(Icons.clear, size: 16, color: gold),
                                  label: const Text('Clear search', style: TextStyle(color: gold)),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: Responsive.screenPadding(context),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final entry = filtered[index];
                            final bank = entry['bank'] as Bank?;
                            final rate = entry['rate'] as FdRate;
                            if (bank == null) return const SizedBox.shrink();

                            return FdRateCard(
                              bank: bank,
                              rate: rate,
                              tenureLabel: _tenureDomain == TenureDomain.calendar
                                  ? 'Approx. ${FdRateCard.formatTenure(rate.minTenureDays, rate.maxTenureDays)}'
                                  : null,
                              onTap: () => _openBankDetail(bank),
                            );
                          },
                          childCount: filtered.length,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
  }

  ({
    List<_VerifiedBankSummary> summaries,
    bool hasIndeterminateMatches,
    int totalMatchingSlabs,
  }) _buildVerifiedBankSummaries(String trimmedQuery) {
    if (_verifiedError != null) {
      return (summaries: const [], hasIndeterminateMatches: false, totalMatchingSlabs: 0);
    }

    final Map<String, Bank> bankById = {
      for (final b in _verifiedBanks) b.id: b,
    };

    for (final r in _verifiedRates) {
      if (!bankById.containsKey(r.bankId)) {
        bankById[r.bankId] = BankRateRepository.getBankById(r.bankId) ?? r.toBank();
      }
    }

    final Map<String, List<VerifiedFdRate>> slabsByBankId = {};
    for (final r in _verifiedRates) {
      slabsByBankId.putIfAbsent(r.bankId, () => []).add(r);
    }

    bool hasIndeterminateMatches = false;
    final bool hasTenureOrCustomerFilter =
        _verifiedCustomerFilter != 'ALL' || _verifiedTenureFilter != 'ALL' || _hasCustomVerifiedFilter;

    final List<_VerifiedBankSummary> summaries = [];
    int totalMatchingSlabs = 0;

    for (final entry in bankById.entries) {
      final bank = entry.value;
      if (_selectedBankType != 'All' &&
          !bank.typeLabel.toLowerCase().contains(_selectedBankType.toLowerCase())) {
        continue;
      }

      final allBankSlabs = slabsByBankId[bank.id] ?? const <VerifiedFdRate>[];
      final List<VerifiedFdRate> matchingSlabs = [];

      for (final r in allBankSlabs) {
        if (_verifiedCustomerFilter == 'REGULAR' &&
            r.customerType != VerifiedCustomerType.regular) {
          continue;
        }
        if (_verifiedCustomerFilter == 'SENIOR_CITIZEN' &&
            r.customerType != VerifiedCustomerType.seniorCitizen) {
          continue;
        }

        if (_verifiedTenureFilter != 'ALL') {
          final spec = _verifiedTenureQuickOptions.firstWhere(
            (opt) => opt.label == _verifiedTenureFilter,
          );
          final matched = r.coversDomainTenure(
            tenureDays: spec.days,
            years: spec.years,
            months: 0,
            daysCal: 0,
          );
          if (matched == null) {
            hasIndeterminateMatches = true;
            continue;
          }
          if (!matched) continue;
        } else if (_hasCustomVerifiedFilter) {
          final bool? matched = _tenureDomain == TenureDomain.calendar
              ? r.coversDomainTenure(years: _calYears, months: _calMonths, daysCal: _calDays)
              : r.coversDomainTenure(tenureDays: _tenureDays);
          if (matched == null) {
            hasIndeterminateMatches = true;
            continue;
          }
          if (!matched) continue;
          if (_depositAmount != 100000 && !r.coversAmount(_depositAmount)) {
            continue;
          }
        }

        matchingSlabs.add(r);
      }

      if (trimmedQuery.isNotEmpty) {
        final name = bank.name.toLowerCase();
        final shortName = bank.shortName.toLowerCase();
        final id = bank.id.toLowerCase();
        final typeLabel = bank.typeLabel.toLowerCase();
        final matchesBank = name.contains(trimmedQuery) ||
            shortName.contains(trimmedQuery) ||
            id.contains(trimmedQuery) ||
            typeLabel.contains(trimmedQuery);
        final matchesSlabText = matchingSlabs.any((s) {
          final tenureTxt = s.sourceTenureText?.toLowerCase() ?? '';
          final schemeTxt = s.schemeName?.toLowerCase() ?? '';
          return tenureTxt.contains(trimmedQuery) || schemeTxt.contains(trimmedQuery);
        });
        if (!matchesBank && !matchesSlabText) {
          continue;
        }
      }

      if (hasTenureOrCustomerFilter && matchingSlabs.isEmpty) {
        continue;
      }

      double? peakRegular;
      double? peakSenior;
      double? peakOverall;
      DateTime? latestEffective;
      DateTime? latestVerified;

      for (final s in matchingSlabs) {
        if (peakOverall == null || s.interestRate > peakOverall) {
          peakOverall = s.interestRate;
        }
        if (s.customerType == VerifiedCustomerType.regular) {
          if (peakRegular == null || s.interestRate > peakRegular) {
            peakRegular = s.interestRate;
          }
        } else if (s.customerType == VerifiedCustomerType.seniorCitizen) {
          if (peakSenior == null || s.interestRate > peakSenior) {
            peakSenior = s.interestRate;
          }
        }
        if (latestEffective == null || s.effectiveFrom.isAfter(latestEffective)) {
          latestEffective = s.effectiveFrom;
        }
        if (s.verifiedAt != null &&
            (latestVerified == null || s.verifiedAt!.isAfter(latestVerified))) {
          latestVerified = s.verifiedAt;
        }
      }

      totalMatchingSlabs += matchingSlabs.length;
      summaries.add(
        _VerifiedBankSummary(
          bank: bank,
          matchingSlabs: matchingSlabs,
          totalAllSlabs: allBankSlabs.length,
          peakRegularRate: peakRegular,
          peakSeniorRate: peakSenior,
          peakOverallRate: peakOverall,
          latestEffectiveDate: latestEffective,
          latestVerifiedDate: latestVerified,
        ),
      );
    }

    summaries.sort((a, b) {
      final bool aHas = a.matchingSlabs.isNotEmpty;
      final bool bHas = b.matchingSlabs.isNotEmpty;
      if (aHas != bHas) return aHas ? -1 : 1;
      final double aRate = a.peakOverallRate ?? -1.0;
      final double bRate = b.peakOverallRate ?? -1.0;
      final rateCmp = bRate.compareTo(aRate);
      if (rateCmp != 0) return rateCmp;
      return a.bank.name.toLowerCase().compareTo(b.bank.name.toLowerCase());
    });

    return (
      summaries: summaries,
      hasIndeterminateMatches: hasIndeterminateMatches,
      totalMatchingSlabs: totalMatchingSlabs,
    );
  }

  Widget _buildVerifiedQuickFilters(BuildContext context, bool isDark, Color gold) {
    const List<({String label, String value})> customerChoices = [
      (label: 'All', value: 'ALL'),
      (label: 'Regular', value: 'REGULAR'),
      (label: 'Senior Citizen', value: 'SENIOR_CITIZEN'),
    ];

    final List<String> tenureChoices = [
      'All Tenures',
      ..._verifiedTenureQuickOptions.map((o) => o.label),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          ...customerChoices.map((c) {
            final selected = _verifiedCustomerFilter == c.value;
            return Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: ValueKey('verified_customer_${c.value}'),
                label: Text(c.label, style: const TextStyle(fontSize: 11.5)),
                visualDensity: VisualDensity.compact,
                selected: selected,
                selectedColor: const Color(0xFF10B981).withValues(alpha: 0.2),
                labelStyle: TextStyle(
                  color: selected
                      ? const Color(0xFF10B981)
                      : (isDark ? Colors.white70 : Colors.black87),
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                ),
                onSelected: (_) {
                  setState(() {
                    _verifiedCustomerFilter = c.value;
                    if (c.value == 'REGULAR') {
                      _customerType = CustomerType.regular;
                    } else if (c.value == 'SENIOR_CITIZEN') {
                      _customerType = CustomerType.seniorCitizen;
                    }
                  });
                },
              ),
            );
          }),
          Container(
            width: 1,
            height: 20,
            margin: const EdgeInsets.symmetric(horizontal: 6),
            color: isDark ? Colors.white12 : Colors.black12,
          ),
          ...tenureChoices.map((label) {
            final value = label == 'All Tenures' ? 'ALL' : label;
            final selected = !_hasCustomVerifiedFilter && _verifiedTenureFilter == value;
            return Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: ValueKey('verified_tenure_$value'),
                label: Text(label, style: const TextStyle(fontSize: 11.5)),
                visualDensity: VisualDensity.compact,
                selected: selected,
                selectedColor: gold.withValues(alpha: 0.2),
                labelStyle: TextStyle(
                  color: selected ? gold : (isDark ? Colors.white70 : Colors.black87),
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                ),
                onSelected: (_) {
                  setState(() {
                    _verifiedTenureFilter = value;
                    _hasCustomVerifiedFilter = false;
                  });
                },
              ),
            );
          }),
        ],
      ),
    );
  }

  void _openBankDetail(Bank bank) {
    AdService.instance.showInterstitialIfEligible(
      onComplete: () {
        if (!mounted) return;
        context.push(
          '/bank/${Uri.encodeComponent(bank.name)}?bankId=${Uri.encodeComponent(bank.id)}',
          extra: bank,
        );
      },
    );
  }

  Widget _buildVerifiedBankCard(
    BuildContext context,
    _VerifiedBankSummary summary,
    bool isDark,
    Color gold,
  ) {
    final bank = summary.bank;
    final categoryLabel = _shortBankCategory(bank.type);
    final hasSlabs = summary.matchingSlabs.isNotEmpty;
    final DateTime? displayDate = summary.latestVerifiedDate ?? summary.latestEffectiveDate;

    return Semantics(
      container: true,
      button: true,
      label: '${bank.name}, $categoryLabel, '
          '${summary.peakRegularRate != null ? 'Regular peak ${summary.peakRegularRate!.toStringAsFixed(2)} percent' : ''}, '
          '${summary.peakSeniorRate != null ? 'Senior peak ${summary.peakSeniorRate!.toStringAsFixed(2)} percent' : ''}, '
          '${summary.matchingSlabs.length} verified slabs',
      child: InkWell(
        key: ValueKey('verified_bank_card_${bank.id}'),
        onTap: () => _openBankDetail(bank),
        borderRadius: BorderRadius.circular(14),
        child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F1D2E) : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: hasSlabs
                  ? const Color(0xFF16A34A).withValues(alpha: isDark ? 0.35 : 0.25)
                  : (isDark ? Colors.white12 : Colors.black12),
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header: Bank Name + Category Badge + Verified/Awaiting Badge
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          bank.name,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: Theme.of(context).primaryColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: Theme.of(context).primaryColor.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Text(
                            categoryLabel,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: isDark ? Colors.lightBlueAccent : Theme.of(context).primaryColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (hasSlabs)
                        VerifiedRateBadge(
                          key: ValueKey('verified_rate_badge_${bank.id}'),
                          rate: VerifiedRateBadge.pickRepresentativeRate(
                            summary.matchingSlabs,
                          ),
                          bankName: bank.name,
                          bankCode: bank.shortName,
                          fallbackWebsiteUrl: bank.officialWebsite,
                        )
                      else
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.amber.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: Colors.amber.withValues(alpha: 0.4)),
                          ),
                          child: const Text(
                            'Awaiting Slabs',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Colors.amber,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
              if (displayDate != null) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Updated on ${DateFormatter.formatStandardDate(displayDate)}',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: isDark ? Colors.white54 : Colors.black54,
                      ),
                    ),
                    if (DateTime.now().difference(displayDate).inDays >
                        RateFreshnessService.staleVerifyThresholdDays)
                      Text(
                        '• Verify latest rate with bank',
                        style: TextStyle(
                          fontSize: 10,
                          color: isDark ? Colors.white38 : Colors.black45,
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 10),

              // Peak Regular & Peak Senior Citizen Rates
              if (hasSlabs)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF132235) : Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Peak Regular',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: isDark ? Colors.white54 : Colors.black54,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              summary.peakRegularRate != null
                                  ? '${summary.peakRegularRate!.toStringAsFixed(2)}% p.a.'
                                  : '--',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: isDark ? Colors.white : Colors.black87,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 28,
                        color: isDark ? Colors.white12 : Colors.black12,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Peak Senior Citizen',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: isDark ? Colors.white54 : Colors.black54,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              summary.peakSeniorRate != null
                                  ? '${summary.peakSeniorRate!.toStringAsFixed(2)}% p.a.'
                                  : '--',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: summary.peakSeniorRate != null
                                    ? const Color(0xFF10B981)
                                    : (isDark ? Colors.white54 : Colors.black54),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              else
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF132235) : Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'Official verified FD rate slabs for this bank are being published.',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ),
              const SizedBox(height: 10),

              // Footer: Total verified tenure slabs + CTA
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      hasSlabs
                          ? '${summary.matchingSlabs.length} verified ${summary.matchingSlabs.length == 1 ? 'slab' : 'slabs'} \u2022 Tap to view all tenures'
                          : 'Tap for bank details',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF10B981),
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 13,
                    color: Color(0xFF10B981),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _shortBankCategory(BankType type) {
    switch (type) {
      case BankType.public:
        return 'Public';
      case BankType.private:
        return 'Private';
      case BankType.smallFinance:
        return 'Small Finance';
      case BankType.foreign:
        return 'Foreign';
      case BankType.cooperativeBank:
        return 'Cooperative';
      case BankType.paymentBank:
        return 'Payment';
    }
  }
}

class _VerifiedBankSummary {
  const _VerifiedBankSummary({
    required this.bank,
    required this.matchingSlabs,
    required this.totalAllSlabs,
    this.peakRegularRate,
    this.peakSeniorRate,
    this.peakOverallRate,
    this.latestEffectiveDate,
    this.latestVerifiedDate,
  });

  final Bank bank;
  final List<VerifiedFdRate> matchingSlabs;
  final int totalAllSlabs;
  final double? peakRegularRate;
  final double? peakSeniorRate;
  final double? peakOverallRate;
  final DateTime? latestEffectiveDate;
  final DateTime? latestVerifiedDate;
}
