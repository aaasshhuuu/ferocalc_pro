/// Production-grade FD rate model
/// Supports: customer types, tenure ranges, deposit ranges, product types,
/// verification status, source tracking, and freshness

enum CustomerType { regular, seniorCitizen, superSeniorCitizen, staff, nre, nro }
enum FdProductType { callable, nonCallable, cumulative, nonCumulative, taxSaver, flexi }
enum VerificationStatus { verified, pendingReview, stale, suspicious, rejected, archived }

class FdRate {

  const FdRate({
    required this.rateId,
    required this.bankId,
    required this.customerType,
    required this.minTenureDays,
    required this.maxTenureDays,
    this.minDeposit,
    this.maxDeposit,
    required this.interestRate,
    this.productType,
    this.effectiveFrom,
    this.effectiveUntil,
    this.verificationStatus = VerificationStatus.pendingReview,
    this.verifiedAt,
    this.updatedAt,
    this.sourceUrl,
    this.sourceName,
    this.sourceDocument,
    this.prematureWithdrawalAllowed = true,
    this.prematureWithdrawalPenalty,
    this.rateCategory,
    this.schemeName,
    this.qualificationNotes,
    this.compoundingLabel,
  });

  factory FdRate.fromJson(Map<String, dynamic> json) => FdRate(
    rateId: json['rateId']?.toString() ?? '',
    bankId: json['bankId']?.toString() ?? '',
    customerType: CustomerType.values.firstWhere(
      (e) => e.name == json['customerType']?.toString(),
      orElse: () => CustomerType.regular,
    ),
    minTenureDays: (json['minTenureDays'] as int?) ?? 0,
    maxTenureDays: (json['maxTenureDays'] as int?) ?? 0,
    minDeposit: (json['minDeposit'] as num?)?.toDouble(),
    maxDeposit: (json['maxDeposit'] as num?)?.toDouble(),
    interestRate: ((json['interestRate'] as num?) ?? 0).toDouble(),
    productType: json['productType'] != null
      ? FdProductType.values.firstWhere(
          (e) => e.name == json['productType']?.toString(),
          orElse: () => FdProductType.callable,
        )
      : null,
    effectiveFrom: json['effectiveFrom'] != null ? DateTime.tryParse(json['effectiveFrom'].toString()) : null,
    effectiveUntil: json['effectiveUntil'] != null ? DateTime.tryParse(json['effectiveUntil'].toString()) : null,
    verificationStatus: VerificationStatus.values.firstWhere(
      (e) => e.name == json['verificationStatus']?.toString(),
      orElse: () => VerificationStatus.pendingReview,
    ),
    verifiedAt: json['verifiedAt'] != null
        ? DateTime.tryParse(json['verifiedAt'].toString())
        : (json['lastVerifiedAt'] != null
            ? DateTime.tryParse(json['lastVerifiedAt'].toString())
            : null),
    updatedAt: json['updatedAt'] != null
        ? DateTime.tryParse(json['updatedAt'].toString())
        : (json['updated_at'] != null
            ? DateTime.tryParse(json['updated_at'].toString())
            : null),
    sourceUrl: json['sourceUrl']?.toString(),
    sourceName: json['sourceName']?.toString(),
    sourceDocument: json['sourceDocument']?.toString(),
    prematureWithdrawalAllowed: (json['prematureWithdrawalAllowed'] as bool?) ?? true,
    prematureWithdrawalPenalty: (json['prematureWithdrawalPenalty'] as num?)?.toDouble(),
    rateCategory: json['rateCategory']?.toString() ?? json['rate_category']?.toString(),
    schemeName: json['schemeName']?.toString() ?? json['scheme_name']?.toString(),
    qualificationNotes: json['qualificationNotes']?.toString() ?? json['qualification_notes']?.toString() ?? json['review_notes']?.toString(),
    compoundingLabel: json['compoundingLabel']?.toString(),
  );
  final String rateId;
  final String bankId;
  final CustomerType customerType;
  final int minTenureDays;
  final int maxTenureDays;
  final double? minDeposit;
  final double? maxDeposit;
  final double interestRate; // annual percentage
  final FdProductType? productType;
  final DateTime? effectiveFrom;
  final DateTime? effectiveUntil;
  final VerificationStatus verificationStatus;
  final DateTime? verifiedAt;
  final DateTime? updatedAt;
  final String? sourceUrl;
  final String? sourceName;
  final String? sourceDocument;
  final bool prematureWithdrawalAllowed;
  final double? prematureWithdrawalPenalty; // percentage points
  final String? rateCategory;
  final String? schemeName;
  final String? qualificationNotes;
  final String? compoundingLabel;

  /// Whether this rate is part of a named special promotional scheme (e.g. SBI We-Care)
  bool get isSpecialScheme =>
      (rateCategory?.toUpperCase() == 'SPECIAL_SCHEME') ||
      (schemeName != null && schemeName!.trim().isNotEmpty);

  /// Human-readable tenure description
  String get tenureDescription {
    if (minTenureDays == maxTenureDays) {
      return _formatDays(minTenureDays);
    }
    return '${_formatDays(minTenureDays)} to ${_formatDays(maxTenureDays)}';
  }

  static String _formatDays(int days) {
    if (days < 30) return '$days days';
    if (days < 365) {
      final months = days ~/ 30;
      final remainDays = days % 30;
      if (remainDays == 0) return '$months month${months > 1 ? 's' : ''}';
      return '$months month${months > 1 ? 's' : ''} $remainDays days';
    }
    final years = days ~/ 365;
    final remainDays = days % 365;
    if (remainDays == 0) return '$years year${years > 1 ? 's' : ''}';
    final remainMonths = remainDays ~/ 30;
    if (remainMonths > 0) return '$years year${years > 1 ? 's' : ''} $remainMonths month${remainMonths > 1 ? 's' : ''}';
    return '$years year${years > 1 ? 's' : ''} $remainDays days';
  }

  /// Whether this rate applies to a given tenure in days
  bool appliesToTenure(int tenureDays) {
    return tenureDays >= minTenureDays && tenureDays <= maxTenureDays;
  }

  /// Whether this rate applies to a given deposit amount
  bool appliesToAmount(double amount) {
    if (minDeposit != null && amount < minDeposit!) return false;
    if (maxDeposit != null && amount > maxDeposit!) return false;
    return true;
  }

  /// Whether this rate is currently effective
  bool get isCurrentlyEffective {
    final now = DateTime.now();
    if (effectiveFrom != null && now.isBefore(effectiveFrom!)) return false;
    if (effectiveUntil != null && now.isAfter(effectiveUntil!)) return false;
    return true;
  }

  Map<String, dynamic> toJson() => {
    'rateId': rateId,
    'bankId': bankId,
    'customerType': customerType.name,
    'minTenureDays': minTenureDays,
    'maxTenureDays': maxTenureDays,
    'minDeposit': minDeposit,
    'maxDeposit': maxDeposit,
    'interestRate': interestRate,
    'productType': productType?.name,
    'effectiveFrom': effectiveFrom?.toIso8601String(),
    'effectiveUntil': effectiveUntil?.toIso8601String(),
    'verificationStatus': verificationStatus.name,
    'verifiedAt': verifiedAt?.toIso8601String(),
    if (updatedAt != null) 'updatedAt': updatedAt?.toIso8601String(),
    'sourceUrl': sourceUrl,
    'sourceName': sourceName,
    'sourceDocument': sourceDocument,
    'prematureWithdrawalAllowed': prematureWithdrawalAllowed,
    'prematureWithdrawalPenalty': prematureWithdrawalPenalty,
    'rateCategory': rateCategory,
    'schemeName': schemeName,
    'qualificationNotes': qualificationNotes,
  };
}
