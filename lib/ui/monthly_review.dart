import 'package:material_ui/material_ui.dart';

import '../domain/ledger.dart';
import '../domain/ledger_values.dart';
import 'common.dart';
import 'copy.dart';
import 'ledger_controller.dart';

class MonthlyReviewPage extends StatefulWidget {
  const MonthlyReviewPage(this.controller, {super.key});
  final LedgerController controller;

  @override
  State<MonthlyReviewPage> createState() => _MonthlyReviewPageState();
}

class _MonthlyReviewPageState extends State<MonthlyReviewPage> {
  late var _period =
      widget.controller.scope.period ??
      LedgerPeriod(
        BusinessDate.fromLocalDate(DateTime.now()).iso.substring(0, 7),
      );
  late var _appliedMerchant = widget.controller.scope.merchant;
  late Future<List<CategoryTotal>> _review = _loadReview();
  late final _month = TextEditingController(text: _period.month);
  late final _merchant = TextEditingController(text: _appliedMerchant);
  final _form = GlobalKey<FormState>();

  Future<List<CategoryTotal>> _loadReview() =>
      widget.controller.review(_period, merchant: _appliedMerchant);

  void _load() {
    if (!_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _period = LedgerPeriod(_month.text);
      _appliedMerchant = _merchant.text.trim();
      _review = _loadReview();
    });
  }

  void _drillDown([Category? category, Currency? currency]) =>
      Navigator.pop<LedgerFilter>(
        context,
        LedgerFilter(
          period: _period,
          category: category,
          currency: currency,
          merchant: _appliedMerchant,
        ),
      );

  @override
  void dispose() {
    _month.dispose();
    _merchant.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.text(Copy.monthlyReview))),
    body: SafeArea(
      child: ReadingWidth(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Form(
              key: _form,
              child: Column(
                children: [
                  TextFormField(
                    controller: _month,
                    decoration: InputDecoration(
                      labelText: context.text(Copy.month),
                      hintText: context.text(Copy.monthFormat),
                    ),
                    textInputAction: TextInputAction.next,
                    validator: (value) =>
                        validateField(context, () => LedgerPeriod(value ?? '')),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _merchant,
                    maxLength: maxMerchantLength,
                    decoration: InputDecoration(
                      labelText: context.text(Copy.merchantFilter),
                      helperText: context.text(Copy.merchantFilterHelp),
                      counterText: '',
                    ),
                    onFieldSubmitted: (_) => _load(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _load,
              child: Text(context.text(Copy.applyReviewFilters)),
            ),
            Text(
              context.text(Copy.reviewMonthFilter, {'month': _period.month}),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (_appliedMerchant.isNotEmpty)
              Text(
                context.text(Copy.reviewMerchantFilter, {
                  'merchant': _appliedMerchant,
                }),
              ),
            FutureBuilder<List<CategoryTotal>>(
              future: _review,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const LinearProgressIndicator();
                }
                if (snapshot.hasError) {
                  return IssueNotice(context.text(Copy.listError));
                }
                final rows = snapshot.data!;
                if (rows.isEmpty) {
                  return Text(
                    context.text(
                      _appliedMerchant.isEmpty
                          ? Copy.noMonthExpenses
                          : Copy.filteredEmpty,
                    ),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    OutlinedButton(
                      onPressed: _drillDown,
                      child: Text(context.text(Copy.viewMonth)),
                    ),
                    for (final currency in Currency.values)
                      if (rows.any((row) => row.currency == currency))
                        _currency(
                          context,
                          currency,
                          rows.where((row) => row.currency == currency),
                        ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    ),
  );

  Widget _currency(
    BuildContext context,
    Currency currency,
    Iterable<CategoryTotal> rows,
  ) {
    final total = rows.fold(0, (minor, row) => minor + row.minorUnits);
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '${currency.code} ${decimalMinorUnits(currency, total)}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          TextButton(
            onPressed: () => _drillDown(null, currency),
            child: Text(
              context.text(Copy.viewCurrencyExpenses, {
                'currency': currency.code,
              }),
            ),
          ),
          for (final row in rows)
            ListTile(
              title: Text(row.category.name),
              subtitle: Text(
                '${currency.code} ${decimalMinorUnits(currency, row.minorUnits)}\n'
                '${context.text(Copy.categoryReviewCount, {'count': '${row.count}'})}',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _drillDown(row.category, currency),
            ),
        ],
      ),
    );
  }
}
