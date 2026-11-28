import 'package:material_ui/material_ui.dart';

import '../domain/ledger.dart';
import '../domain/ledger_values.dart';
import 'common.dart';
import 'copy.dart';

class ExpenseFormPage extends StatefulWidget {
  const ExpenseFormPage({
    required this.setup,
    required this.save,
    this.previous,
    super.key,
  });

  final LedgerSetup setup;
  final Future<Expense> Function(String id, ExpenseDraft draft) save;
  final Expense? previous;

  @override
  State<ExpenseFormPage> createState() => _ExpenseFormPageState();
}

class _ExpenseFormPageState extends State<ExpenseFormPage> {
  late final _id = widget.previous?.id ?? newRecordId();
  final _form = GlobalKey<FormState>();
  final _fields = List.generate(4, (_) => GlobalKey<FormFieldState<String>>());
  final _focus = List.generate(4, (_) => FocusNode());
  late final _amount = TextEditingController(
    text: widget.previous?.draft.amount.decimal,
  );
  late final _initialDate =
      widget.previous?.draft.date.iso ??
      BusinessDate.fromLocalDate(DateTime.now()).iso;
  late final _date = TextEditingController(text: _initialDate);
  late final _merchant = TextEditingController(
    text: widget.previous?.draft.merchant,
  );
  late final _note = TextEditingController(text: widget.previous?.draft.note);
  late Currency _currency =
      widget.previous?.draft.amount.currency ?? widget.setup.book.currency;
  late String _categoryId =
      widget.previous?.draft.categoryId ?? widget.setup.categories.first.id;
  List<Category> get _categories => [
    ...widget.setup.categories,
    if (widget.previous case final previous?)
      if (!widget.setup.categories.any(
        (category) => category.id == previous.draft.categoryId,
      ))
        Category(
          id: previous.draft.categoryId,
          name: previous.categoryName,
          archived: true,
        ),
  ];
  bool _dirty = false;
  bool _saving = false;
  bool _confirming = false;
  LedgerIssue? _issue;

  Future<void> _save() async {
    if (_saving || _confirming) return;
    if (!_form.currentState!.validate()) {
      final index = _fields.indexWhere((field) => field.currentState!.hasError);
      if (index >= 0) _focus[index].requestFocus();
      return;
    }

    final draft = ExpenseDraft(
      date: BusinessDate.parse(_date.text),
      amount: Money.parse(_currency, _amount.text),
      categoryId: _categoryId,
      merchant: _merchant.text,
      note: _note.text,
    );
    FocusScope.of(context).unfocus();
    if (widget.previous != null) {
      _confirming = true;
      final approved = await confirmAction(
        context,
        title: Copy.editConfirmTitle,
        message: Copy.editConfirmText,
        action: Copy.applyEdit,
      );
      _confirming = false;
      if (!approved || !mounted) return;
    }
    setState(() {
      _saving = true;
      _issue = null;
    });
    try {
      final expense = await widget.save(_id, draft);
      if (mounted) Navigator.of(context).pop(expense);
    } on LedgerIssue catch (issue) {
      if (mounted) setState(() => _issue = issue);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _confirmDiscard() async {
    if (_confirming || _saving) return;
    _confirming = true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.text(Copy.discardTitle)),
        content: Text(context.text(Copy.discardText)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.text(Copy.keepEditing)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.text(Copy.discard)),
          ),
        ],
      ),
    );
    _confirming = false;
    if (discard == true && mounted) Navigator.pop(context);
  }

  void _markDirty() {
    if (!_dirty) setState(() => _dirty = true);
  }

  @override
  void dispose() {
    for (final controller in [_amount, _date, _merchant, _note]) {
      controller.dispose();
    }
    for (final node in _focus) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<Expense>(
    canPop: !_dirty && !_saving,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _confirmDiscard();
    },
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          context.text(
            widget.previous == null ? Copy.entryTitle : Copy.editTitle,
          ),
        ),
      ),
      body: SafeArea(
        child: ReadingWidth(
          child: Column(
            children: [
              Expanded(child: _formFields(context)),
              if (_issue case final issue?)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: IssueNotice(issueText(context, issue)),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(
                      context.text(_saving ? Copy.saving : Copy.save),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _formFields(BuildContext context) {
    final currency = _currency;
    return Form(
      key: _form,
      onChanged: _markDirty,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              key: _fields[0],
              enabled: !_saving,
              controller: _amount,
              focusNode: _focus[0],
              keyboardType: TextInputType.numberWithOptions(
                decimal: currency.exponent > 0,
              ),
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: context.text(Copy.amount, {
                  'currency': currency.code,
                }),
                helperText: context.text(
                  currency.exponent > 0
                      ? Copy.amountFractionHelp
                      : Copy.amountWholeHelp,
                ),
                helperMaxLines: 3,
              ),
              validator: (value) => validateField(
                context,
                () => Money.parse(currency, value ?? ''),
              ),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<Currency>(
              initialValue: currency,
              decoration: InputDecoration(
                labelText: context.text(Copy.currency),
              ),
              items: [
                for (final currency in Currency.values)
                  DropdownMenuItem(value: currency, child: Text(currency.code)),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _currency = value!),
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: _fields[1],
              enabled: !_saving,
              controller: _date,
              focusNode: _focus[1],
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: context.text(Copy.date),
                hintText: context.text(Copy.dateHint),
              ),
              validator: (value) =>
                  validateField(context, () => BusinessDate.parse(value ?? '')),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _categoryId,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.text(Copy.category),
              ),
              items: [
                for (final category in _categories)
                  DropdownMenuItem(
                    value: category.id,
                    child: Text(category.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _categoryId = value!),
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: _fields[2],
              enabled: !_saving,
              controller: _merchant,
              focusNode: _focus[2],
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: context.text(Copy.merchant),
              ),
              validator: (value) => validateField(
                context,
                () => requiredText(value ?? '', maxMerchantLength),
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: _fields[3],
              enabled: !_saving,
              controller: _note,
              focusNode: _focus[3],
              minLines: 1,
              maxLines: 3,
              decoration: InputDecoration(labelText: context.text(Copy.note)),
              validator: (value) =>
                  validateField(context, () => optionalNote(value ?? '')),
            ),
          ],
        ),
      ),
    );
  }
}
