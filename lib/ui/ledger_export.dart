import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/device_documents.dart';
import '../data/ledger_csv.dart';
import '../data/private_path.dart';
import '../domain/ledger.dart';
import '../domain/ledger_values.dart';
import 'copy.dart';
import 'ledger_controller.dart';

Future<Copy> exportLedgerCsv(
  BuildContext context,
  LedgerController controller,
  String ledgerPath, {
  required bool manual,
  DeviceDocuments documents = const DeviceDocuments(),
}) async {
  final scope = controller.scope;
  final directory = await privateTransferDirectory(ledgerPath);
  try {
    final name = manual
        ? 'selection'
        : '${scope.period!.month}-${scope.currency!.code}';
    final file = File('${directory.path}/expenseflow-$name.csv');
    final preview = await prepareLedgerCsv(
      file,
      manual
          ? (visit) async => visit(await controller.readSelection())
          : (visit) => controller.visitPeriod(scope, visit),
      visibleScope: manual ? scope : null,
    );
    if (preview.count == 0) return Copy.filteredEmpty;
    if (!context.mounted ||
        !await _confirmExport(context, preview, scope, manual)) {
      return Copy.transferCanceled;
    }
    final saved = await documents.save(file, mime: 'text/csv');
    return saved ? Copy.csvSaved : Copy.transferCanceled;
  } finally {
    await directory.delete(recursive: true);
  }
}

String ledgerScopeLabel(BuildContext context, LedgerFilter scope) => [
  if (scope.period case final period?)
    context.text(Copy.reviewMonthFilter, {'month': period.month}),
  if (scope.currency case final currency?) currency.code,
  if (scope.category case final category?) category.name,
  if (scope.merchant.isNotEmpty)
    context.text(Copy.reviewMerchantFilter, {'merchant': scope.merchant}),
].join(' · ');

Future<bool> _confirmExport(
  BuildContext context,
  LedgerCsvPreview preview,
  LedgerFilter scope,
  bool manual,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.text(manual ? Copy.csvTitle : Copy.periodCsvTitle)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (scope.period != null) Text(ledgerScopeLabel(context, scope)),
              Text(
                context.text(Copy.csvConsent, {'count': '${preview.count}'}),
              ),
              const SizedBox(height: 8),
              Text('${preview.firstDate} – ${preview.lastDate}'),
              for (final currency in Currency.values)
                if (preview.totals[currency] case final total?)
                  Text(
                    '${currency.code} ${decimalMinorUnits(currency, total)}',
                  ),
              if (manual && scope.period != null) ...[
                const SizedBox(height: 8),
                Text(
                  context.text(Copy.csvOutsideScope, {
                    'count':
                        '${preview.outside.values.fold(0, (a, b) => a + b)}',
                  }),
                ),
                for (final currency in Currency.values)
                  if (preview.outside[currency] case final count?)
                    Text(
                      context.text(Copy.csvOutsideCurrency, {
                        'currency': currency.code,
                        'count': '$count',
                      }),
                    ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.text(Copy.cancel)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.text(Copy.chooseDestination)),
          ),
        ],
      ),
    ) ==
    true;
