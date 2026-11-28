import 'package:material_ui/material_ui.dart';

import '../domain/ledger.dart';
import '../domain/ledger_values.dart';
import 'common.dart';
import 'copy.dart';
import 'ledger_controller.dart';

class SetupPage extends StatefulWidget {
  const SetupPage({
    required this.controller,
    required this.onRecovery,
    super.key,
  });
  final LedgerController controller;
  final VoidCallback onRecovery;

  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  final _form = GlobalKey<FormState>();
  final _nameField = GlobalKey<FormFieldState<String>>();
  final _name = TextEditingController();
  final _category = TextEditingController();
  final _nameFocus = FocusNode();
  final _categoryFocus = FocusNode();
  Currency _currency = Currency.usd;
  LedgerIssue? _issue;
  bool _saving = false;

  Future<void> _submit() async {
    if (_saving) return;
    if (!_form.currentState!.validate()) {
      (_nameField.currentState!.hasError ? _nameFocus : _categoryFocus)
          .requestFocus();
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _issue = null;
    });
    try {
      await widget.controller.createBook(
        BookSetup(
          name: _name.text,
          currency: _currency,
          categoryName: _category.text,
        ),
      );
    } on LedgerIssue catch (issue) {
      if (mounted) setState(() => _issue = issue);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _category.dispose();
    _nameFocus.dispose();
    _categoryFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(context.text(Copy.appName))),
      body: SafeArea(
        child: ReadingWidth(
          child: Form(
            key: _form,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    Icons.menu_book_outlined,
                    size: 40,
                    color: theme.colorScheme.primary,
                    semanticLabel: context.text(Copy.deviceLabel),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    context.text(Copy.setupTitle),
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(context.text(Copy.setupIntro)),
                  const SizedBox(height: 24),
                  TextFormField(
                    key: _nameField,
                    enabled: !_saving,
                    controller: _name,
                    focusNode: _nameFocus,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: context.text(Copy.bookName),
                    ),
                    validator: (value) => validateField(
                      context,
                      () => requiredText(value ?? '', maxBookNameLength),
                    ),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<Currency>(
                    initialValue: _currency,
                    decoration: InputDecoration(
                      labelText: context.text(Copy.defaultCurrency),
                    ),
                    items: [
                      for (final currency in Currency.values)
                        DropdownMenuItem(
                          value: currency,
                          child: Text(currency.code),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _currency = value!),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    enabled: !_saving,
                    controller: _category,
                    focusNode: _categoryFocus,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: context.text(Copy.categoryName),
                    ),
                    validator: (value) => validateField(
                      context,
                      () => requiredText(value ?? '', maxCategoryNameLength),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    context.text(Copy.setupPrivacy),
                    style: theme.textTheme.bodySmall,
                  ),
                  if (_issue case final issue?) ...[
                    const SizedBox(height: 16),
                    IssueNotice(issueText(context, issue)),
                  ],
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: _saving ? null : _submit,
                    child: Text(
                      context.text(
                        _saving ? Copy.creatingBook : Copy.createBook,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _saving ? null : widget.onRecovery,
                    child: Text(context.text(Copy.recovery)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
