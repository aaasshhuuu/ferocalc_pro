import '../../../../core/data/bank_rate_repository.dart';
import '../../../../core/models/bank.dart';
import '../../../../core/models/verified_fd_rate.dart';

/// Aggregated market benchmarks computed strictly from verified FD rates.
class FdMarketSnapshot {
  const FdMarketSnapshot({
    this.peakRegularRate,
    this.peakRegularBankShortName,
    this.peakSeniorRate,
    this.peakSeniorBankShortName,
    this.psuBankAvgRate,
    this.psuBankCount = 0,
    this.smallFinanceAvgRate,
    this.smallFinanceBankCount = 0,
    required this.verifiedBankCount,
  });

  final double? peakRegularRate;
  final String? peakRegularBankShortName;
  final double? peakSeniorRate;
  final String? peakSeniorBankShortName;
  final double? psuBankAvgRate;
  final int psuBankCount;
  final double? smallFinanceAvgRate;
  final int smallFinanceBankCount;
  final int verifiedBankCount;

  /// Builds an [FdMarketSnapshot] from verified [banks] and [rates].
  /// Returns `null` when no active verified rates are present so callers
  /// can hide the section cleanly instead of showing a dead error card.
  static FdMarketSnapshot? fromDataset({
    required List<Bank> banks,
    required List<VerifiedFdRate> rates,
  }) {
    if (rates.isEmpty) return null;

    final Map<String, Bank> bankById = {
      for (final b in banks)
        if (b.id.isNotEmpty) b.id: b,
    };

    double? peakRegularRate;
    String? peakRegularBankShortName;
    double? peakSeniorRate;
    String? peakSeniorBankShortName;

    final Map<String, double> peakRegularByBankKey = {};
    final Map<String, BankType> bankTypeByKey = {};
    final Set<String> distinctVerifiedBankKeys = {};

    for (final rate in rates) {
      if (rate.interestRate <= 0) continue;

      final bankKey = rate.bankId.isNotEmpty
          ? rate.bankId
          : (rate.bankShortName.isNotEmpty ? rate.bankShortName : rate.bankName);
      if (bankKey.isEmpty) continue;

      distinctVerifiedBankKeys.add(bankKey);

      final resolved = _resolveBankMeta(rate, bankById);
      bankTypeByKey[bankKey] = resolved.type;

      if (rate.customerType == VerifiedCustomerType.regular) {
        if (peakRegularRate == null || rate.interestRate > peakRegularRate) {
          peakRegularRate = rate.interestRate;
          peakRegularBankShortName = resolved.displayShortName;
        }
        final existingPeak = peakRegularByBankKey[bankKey];
        if (existingPeak == null || rate.interestRate > existingPeak) {
          peakRegularByBankKey[bankKey] = rate.interestRate;
        }
      } else if (rate.customerType == VerifiedCustomerType.seniorCitizen) {
        if (peakSeniorRate == null || rate.interestRate > peakSeniorRate) {
          peakSeniorRate = rate.interestRate;
          peakSeniorBankShortName = resolved.displayShortName;
        }
      }
    }

    if (distinctVerifiedBankKeys.isEmpty) return null;

    final psuStats = _computeCategoryAverage(
      peakRegularByBankKey: peakRegularByBankKey,
      bankTypeByKey: bankTypeByKey,
      targetType: BankType.public,
    );
    final sfbStats = _computeCategoryAverage(
      peakRegularByBankKey: peakRegularByBankKey,
      bankTypeByKey: bankTypeByKey,
      targetType: BankType.smallFinance,
    );

    return FdMarketSnapshot(
      peakRegularRate: peakRegularRate,
      peakRegularBankShortName: peakRegularBankShortName,
      peakSeniorRate: peakSeniorRate,
      peakSeniorBankShortName: peakSeniorBankShortName,
      psuBankAvgRate: psuStats.average,
      psuBankCount: psuStats.count,
      smallFinanceAvgRate: sfbStats.average,
      smallFinanceBankCount: sfbStats.count,
      verifiedBankCount: distinctVerifiedBankKeys.length,
    );
  }

  /// Formats a rate percentage as `7.80% p.a.` or `--` when absent.
  static String formatRate(double? rate) {
    if (rate == null) return '--';
    return '${rate.toStringAsFixed(2)}% p.a.';
  }

  /// Formats raw backend bank codes (e.g. `UNITY_SFB`, `AU_SMALL_FINANCE`) into
  /// clean, compact display names suitable for narrow grid tiles.
  static String formatDisplayShortName(
    String rawShortName,
    String fallbackName,
  ) {
    final trimmed = rawShortName.trim();
    if (trimmed.isEmpty) {
      return fallbackName.trim();
    }
    final upper = trimmed.toUpperCase();
    const prettyNames = <String, String>{
      'UNITY_SFB': 'Unity SFB',
      'UNITYSFB': 'Unity SFB',
      'AU_SMALL_FINANCE': 'AU SFB',
      'AU_SFB': 'AU SFB',
      'IDFC_FIRST': 'IDFC First',
      'UNION_BANK': 'Union Bank',
      'CENTRAL_BANK': 'Central Bank',
      'INDIAN_BANK': 'Indian Bank',
    };
    if (prettyNames.containsKey(upper)) {
      return prettyNames[upper]!;
    }
    if (trimmed.contains('_')) {
      return trimmed.replaceAll('_', ' ');
    }
    return trimmed;
  }

  /// Infers [BankType] from bank name/shortName when `/verified-rates/banks`
  /// metadata is not available in partial responses or fallback states.
  static BankType inferBankType(String bankName, String bankShortName) {
    final combined =
        '${bankName.toLowerCase()} ${bankShortName.toLowerCase()}';
    if (combined.contains('small finance') ||
        combined.contains('sfb') ||
        combined.contains('ujjivan') ||
        combined.contains('equitas') ||
        combined.contains('suryoday') ||
        combined.contains('esaf') ||
        combined.contains('jana') ||
        combined.contains('unity') ||
        RegExp(r'\bau\b').hasMatch(combined)) {
      return BankType.smallFinance;
    }
    if (combined.contains('public') ||
        combined.contains('psu') ||
        combined.contains('state bank') ||
        RegExp(r'\bsbi\b').hasMatch(combined) ||
        combined.contains('punjab national') ||
        RegExp(r'\bpnb\b').hasMatch(combined) ||
        combined.contains('bank of baroda') ||
        RegExp(r'\bbob\b').hasMatch(combined) ||
        combined.contains('canara') ||
        combined.contains('union bank') ||
        combined.contains('indian bank') ||
        combined.contains('central bank') ||
        RegExp(r'\buco\b').hasMatch(combined) ||
        combined.contains('bank of india') ||
        combined.contains('indian overseas')) {
      return BankType.public;
    }
    if (combined.contains('citi') ||
        combined.contains('hsbc') ||
        combined.contains('standard chartered') ||
        combined.contains('deutsche') ||
        combined.contains('dbs')) {
      return BankType.foreign;
    }
    if (combined.contains('cooperative') || combined.contains('co-operative')) {
      return BankType.cooperativeBank;
    }
    if (combined.contains('payment')) {
      return BankType.paymentBank;
    }
    return BankType.private;
  }

  static ({BankType type, String displayShortName}) _resolveBankMeta(
    VerifiedFdRate rate,
    Map<String, Bank> bankById,
  ) {
    final directBank = bankById[rate.bankId];
    if (directBank != null) {
      final rawShort = directBank.shortName.isNotEmpty
          ? directBank.shortName
          : rate.bankShortName;
      return (
        type: directBank.type,
        displayShortName: formatDisplayShortName(rawShort, directBank.name),
      );
    }

    final repoBank = BankRateRepository.getBankById(rate.bankId) ??
        (rate.bankShortName.isNotEmpty
            ? BankRateRepository.getBankById(rate.bankShortName)
            : null) ??
        (rate.bankName.isNotEmpty
            ? BankRateRepository.getBankById(rate.bankName)
            : null);

    final resolvedType =
        repoBank?.type ?? inferBankType(rate.bankName, rate.bankShortName);
    final rawShort = rate.bankShortName.isNotEmpty
        ? rate.bankShortName
        : (repoBank?.shortName ?? rate.bankName);

    return (
      type: resolvedType,
      displayShortName: formatDisplayShortName(rawShort, rate.bankName),
    );
  }

  static ({double? average, int count}) _computeCategoryAverage({
    required Map<String, double> peakRegularByBankKey,
    required Map<String, BankType> bankTypeByKey,
    required BankType targetType,
  }) {
    double sum = 0;
    int count = 0;
    for (final entry in peakRegularByBankKey.entries) {
      if (bankTypeByKey[entry.key] == targetType) {
        sum += entry.value;
        count++;
      }
    }
    if (count == 0) {
      return (average: null, count: 0);
    }
    return (average: sum / count, count: count);
  }
}
