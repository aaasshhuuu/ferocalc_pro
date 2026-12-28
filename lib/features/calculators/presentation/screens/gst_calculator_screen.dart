import 'package:fincalc_pro/config/themes/app_text_styles.dart';
import 'package:fincalc_pro/core/utils/financial_math.dart';
import 'package:fincalc_pro/core/widgets/calculator_purpose_card.dart';
import 'package:fincalc_pro/core/widgets/custom_app_bar.dart';
import 'package:fincalc_pro/core/widgets/glassmorphic_card.dart';
import 'package:fincalc_pro/core/widgets/gradient_button.dart';
import 'package:fincalc_pro/core/widgets/result_display_card.dart';
import 'package:fincalc_pro/features/history/presentation/helper/calculation_history_saver.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../core/utils/calculator_share_helper.dart';
import '../../../../core/utils/indian_number_input_formatter.dart';
import '../../../../core/utils/responsive.dart';

class GstCalculatorScreen extends StatefulWidget {
  const GstCalculatorScreen({Key? key}) : super(key: key);

  @override
  State<GstCalculatorScreen> createState() => _GstCalculatorScreenState();
}

class _GstCalculatorScreenState extends State<GstCalculatorScreen> {
  final TextEditingController _amountController = TextEditingController(text: '1,000');
  double _gstRate = 18.0;
  bool _isExclusive = true;

  double _originalAmount = 0;
  double _gstAmount = 0;
  double _totalAmount = 0;
  double _cgst = 0;
  double _sgst = 0;

  final NumberFormat _currencyFormat = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
  final List<double> _gstSlabs = [3.0, 5.0, 12.0, 18.0, 28.0];

  @override
  void initState() {
    super.initState();
    _calculateGst();
  }

  void _calculateGst() {
    final double amount = IndianNumberInputFormatter.tryParse(_amountController.text) ?? 0;
    final result = FinancialMath.calculateGST(
      amount: amount,
      gstRate: _gstRate,
      isInclusive: !_isExclusive,
      isInterState: false,
    );
    _originalAmount = result['originalAmount']!;
    _gstAmount = result['gstAmount']!;
    _totalAmount = result['totalAmount']!;
    _cgst = result['cgst']!;
    _sgst = result['sgst']!;
    setState(() {});
  }

  void _calculateAndSave() {
    _calculateGst();
    CalculationHistorySaver.save(
      context: context,
      calculatorId: 'gst',
      calculatorName: 'GST Calculator',
      inputs: _getInputs(),
      results: _getResults(),
      primaryResultLabel: 'Total Amount',
      primaryResultValue: _currencyFormat.format(_totalAmount),
      category: 'Tax & GST',
    );
  }

  Map<String, String> _getInputs() => {
    'Initial Amount': '₹${_amountController.text}',
    'GST Rate': '${_gstRate.toStringAsFixed(1)}%',
    'Tax Type': _isExclusive ? 'GST Exclusive (Added)' : 'GST Inclusive (Extracted)',
  };

  Map<String, String> _getResults() => {
    'Net Amount': _currencyFormat.format(_originalAmount),
    'Total GST': _currencyFormat.format(_gstAmount),
    'CGST': _currencyFormat.format(_cgst),
    'SGST': _currencyFormat.format(_sgst),
    'Total Amount': _currencyFormat.format(_totalAmount),
  };

  void _shareResult(BuildContext context) {
    CalculatorShareHelper.shareText(
      context: context,
      title: 'GST Calculator',
      inputs: _getInputs(),
      results: _getResults(),
    );
  }

  void _exportPdf(BuildContext context) {
    CalculatorShareHelper.exportPdf(
      context: context,
      title: 'GST Calculator',
      inputs: _getInputs(),
      results: _getResults(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: CustomAppBar(
        title: 'GST Calculator',
        actions: [
          IconButton(
            icon: const Icon(Icons.picture_as_pdf, color: Colors.white),
            onPressed: () => _exportPdf(context),
          ),
          const SizedBox(width: 16),
          IconButton(
            icon: const Icon(Icons.share, color: Colors.white),
            onPressed: () => _shareResult(context),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: Responsive.maxContentWidth(context)),
          child: SingleChildScrollView(
            padding: Responsive.screenPadding(context),
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GlassmorphicCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Amount (₹)', style: AppTextStyles.bodyText),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _amountController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      IndianNumberInputFormatter(allowDecimals: true),
                    ],
                    decoration: InputDecoration(
                      prefixText: '₹ ',
                      filled: true,
                      fillColor: Theme.of(context).cardColor,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onChanged: (val) => _calculateGst(),
                  ),
                  const SizedBox(height: 24),
                  Text('GST Rate Slab', style: AppTextStyles.bodyText),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: _gstSlabs.map((rate) {
                      return ChoiceChip(
                        label: Text('${rate.toInt()}%'),
                        selected: _gstRate == rate,
                        onSelected: (selected) {
                          if (selected) {
                            setState(() => _gstRate = rate);
                            _calculateGst();
                          }
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            setState(() => _isExclusive = true);
                            _calculateGst();
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            decoration: BoxDecoration(
                              color: _isExclusive ? const Color(0xFF6C63FF) : Colors.transparent,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFF6C63FF)),
                            ),
                            alignment: Alignment.center,
                            child: Text('Exclusive (+GST)', style: TextStyle(color: _isExclusive ? Colors.white : const Color(0xFF6C63FF))),
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            setState(() => _isExclusive = false);
                            _calculateGst();
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            decoration: BoxDecoration(
                              color: !_isExclusive ? const Color(0xFF6C63FF) : Colors.transparent,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFF6C63FF)),
                            ),
                            alignment: Alignment.center,
                            child: Text('Inclusive (-GST)', style: TextStyle(color: !_isExclusive ? Colors.white : const Color(0xFF6C63FF))),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            GradientButton(
              key: const ValueKey('calculate_button'),
              text: 'Calculate',
              onPressed: _calculateAndSave,
            ),
            const SizedBox(height: 24),
            ResultDisplayCard(
              mainLabel: 'Total Amount',
              mainValue: _currencyFormat.format(_totalAmount),
              subResults: [
                SubResult(label: 'Original Amount', value: _currencyFormat.format(_originalAmount)),
                SubResult(label: 'Total GST Amount', value: _currencyFormat.format(_gstAmount)),
              ],
            ),
            const SizedBox(height: 24),
            GlassmorphicCard(
              child: Column(
                children: [
                  Text('GST Breakdown', style: AppTextStyles.heading3),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('CGST (${(_gstRate / 2).toStringAsFixed(1)}%)', style: AppTextStyles.bodyText),
                      Text(_currencyFormat.format(_cgst), style: AppTextStyles.heading3),
                    ],
                  ),
                  const Divider(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('SGST (${(_gstRate / 2).toStringAsFixed(1)}%)', style: AppTextStyles.bodyText),
                      Text(_currencyFormat.format(_sgst), style: AppTextStyles.heading3),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            const CalculatorPurposeCard(calculatorId: 'gst'),
            const SizedBox(height: 24),
          ],
        ),
      ),
        ),
      ),
    );
  }
}

