import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'data/device_documents.dart';
import 'data/private_path.dart';
import 'data/ledger_backup.dart';
import 'data/sqlite_ledger.dart';
import 'ui/common.dart';
import 'ui/copy.dart';
import 'ui/ledger_controller.dart';
import 'ui/ledger_page.dart';
import 'ui/recovery_page.dart';
import 'ui/setup_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final catalog = await rootBundle.loadString('public/expenseflow.model.json');
  runApp(
    CopyScope(copy: LedgerCopy.decode(catalog), child: const ExpenseFlow()),
  );
}

class ExpenseFlow extends StatefulWidget {
  const ExpenseFlow({super.key});

  @override
  State<ExpenseFlow> createState() => _ExpenseFlowState();
}

class _ExpenseFlowState extends State<ExpenseFlow> {
  late final AppLifecycleListener _lifecycle;
  late Future<void> _opening;
  SqliteLedger? _ledger;
  LedgerController? _controller;
  LedgerBackup? _backup;
  bool _hidden = false;
  bool _interruptedTransfer = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        final hidden = state != AppLifecycleState.resumed;
        if (_hidden != hidden) setState(() => _hidden = hidden);
      },
    );
    _opening = _open();
  }

  Future<void> _open() async {
    final path = await privateLedgerPath();
    await clearAbandonedTransfers(path);
    final ledger = await SqliteLedger.open(path);
    if (!mounted) {
      await ledger.close();
      return;
    }
    final controller = LedgerController(ledger);
    try {
      await controller.start();
      _interruptedTransfer = await const DeviceDocuments()
          .consumeInterruption();
    } catch (_) {
      controller.dispose();
      await ledger.close();
      rethrow;
    }
    if (!mounted) {
      controller.dispose();
      await ledger.close();
      return;
    }
    _ledger = ledger;
    _controller = controller;
    _backup = LedgerBackup(ledger, path);
  }

  void _announceInterruption(BuildContext context) {
    if (!_interruptedTransfer || _hidden) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted || !_interruptedTransfer || _hidden) return;
      _interruptedTransfer = false;
      unawaited(
        showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(context.text(Copy.transferInterruptedTitle)),
            content: Text(context.text(Copy.transferInterrupted)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(context.text(Copy.dismissNotice)),
              ),
            ],
          ),
        ),
      );
    });
  }

  Future<void> _recovery(
    BuildContext context,
    LedgerController controller,
  ) async {
    final restored = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            RecoveryPage(backup: _backup!, hasBook: controller.setup != null),
      ),
    );
    if (restored != true || !context.mounted) return;
    await controller.start();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.text(Copy.restoreComplete))),
      );
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _controller?.dispose();
    if (_ledger case final ledger?) unawaited(ledger.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: context.text(Copy.appName),
    locale: const Locale('en', 'US'),
    theme: ledgerTheme(Brightness.light),
    darkTheme: ledgerTheme(Brightness.dark),
    debugShowCheckedModeBanner: false,
    builder: (context, child) => Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(excluding: _hidden, child: child!),
        if (_hidden)
          ColoredBox(
            color: Theme.of(context).colorScheme.surface,
            child: Center(child: Text(context.text(Copy.hidden))),
          ),
      ],
    ),
    home: FutureBuilder<void>(
      future: _opening,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Scaffold(
            body: SafeArea(
              child: ReadingWidth(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IssueNotice(context.text(Copy.startupError)),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () => setState(() => _opening = _open()),
                        child: Text(context.text(Copy.retry)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }
        final controller = _controller;
        if (controller == null) {
          return Scaffold(
            body: Center(
              child: CircularProgressIndicator(
                semanticsLabel: context.text(Copy.loading),
              ),
            ),
          );
        }
        _announceInterruption(context);
        return ListenableBuilder(
          listenable: controller,
          builder: (context, _) => controller.setup == null
              ? SetupPage(
                  controller: controller,
                  onRecovery: () => _recovery(context, controller),
                )
              : LedgerPage(
                  controller,
                  ledgerPath: _backup!.ledgerPath,
                  onRecovery: () => _recovery(context, controller),
                ),
        );
      },
    ),
  );
}
