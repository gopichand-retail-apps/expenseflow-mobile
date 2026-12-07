import 'package:material_ui/material_ui.dart';

import '../domain/ledger.dart';
import '../domain/ledger_values.dart';
import 'common.dart';
import 'copy.dart';
import 'ledger_controller.dart';

class CategoriesPage extends StatefulWidget {
  const CategoriesPage(
    this.controller, {
    this.resumeRecording = false,
    super.key,
  });
  final LedgerController controller;
  final bool resumeRecording;

  @override
  State<CategoriesPage> createState() => _CategoriesPageState();
}

class _CategoriesPageState extends State<CategoriesPage> {
  late Future<List<Category>> _categories = widget.controller.readCategories();
  bool _changing = false;
  LedgerIssue? _issue;

  void _refresh() {
    final categories = widget.controller.readCategories();
    setState(() {
      _categories = categories;
    });
  }

  Future<void> _name([Category? category]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _CategoryName(widget.controller, category),
    );
    if (saved == true && mounted) _refresh();
  }

  Future<void> _archive(Category category) async {
    if (_changing) return;
    setState(() {
      _changing = true;
      _issue = null;
    });
    try {
      if (!category.archived &&
          !await confirmAction(
            context,
            title: Copy.archiveCategory,
            message: Copy.archiveCategoryText,
            action: Copy.archiveCategory,
          )) {
        return;
      }
      await widget.controller.saveCategory(
        category.name,
        previous: category,
        archived: !category.archived,
      );
      if (mounted) _refresh();
    } on LedgerIssue catch (issue) {
      if (mounted) setState(() => _issue = issue);
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: !_changing,
    child: Scaffold(
      appBar: AppBar(title: Text(context.text(Copy.categories))),
      body: SafeArea(
        child: ReadingWidth(
          child: FutureBuilder<List<Category>>(
            future: _categories,
            builder: (context, snapshot) => ListView(
              padding: const EdgeInsets.all(16),
              children: [
                FilledButton(
                  onPressed: _changing ? null : _name,
                  child: Text(context.text(Copy.addCategory)),
                ),
                if (widget.resumeRecording &&
                    (widget.controller.setup?.categories.isNotEmpty ?? false))
                  OutlinedButton(
                    onPressed: _changing
                        ? null
                        : () => Navigator.pop(context, true),
                    child: Text(context.text(Copy.continueRecording)),
                  ),
                if (_issue case final issue?)
                  IssueNotice(issueText(context, issue)),
                if (snapshot.connectionState != ConnectionState.done)
                  const LinearProgressIndicator(),
                if (snapshot.hasError) ...[
                  IssueNotice(context.text(Copy.listError)),
                  TextButton(
                    onPressed: _refresh,
                    child: Text(context.text(Copy.retry)),
                  ),
                ],
                for (final category in snapshot.data ?? const <Category>[])
                  ListTile(
                    enabled: !_changing,
                    title: Text(category.name),
                    subtitle: Text(
                      context.text(Copy.categoryUsage, {
                        'count': '${category.usage}',
                      }),
                    ),
                    onTap: () => _name(category),
                    trailing: IconButton(
                      onPressed: _changing ? null : () => _archive(category),
                      tooltip: context.text(
                        category.archived
                            ? Copy.reactivateCategory
                            : Copy.archiveCategory,
                      ),
                      icon: Icon(
                        category.archived
                            ? Icons.unarchive_outlined
                            : Icons.archive_outlined,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _CategoryName extends StatefulWidget {
  const _CategoryName(this.controller, this.category);
  final LedgerController controller;
  final Category? category;

  @override
  State<_CategoryName> createState() => _CategoryNameState();
}

class _CategoryNameState extends State<_CategoryName> {
  late final _name = TextEditingController(text: widget.category?.name);
  bool _saving = false;
  LedgerIssue? _issue;

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _issue = null;
    });
    try {
      await widget.controller.saveCategory(
        _name.text,
        previous: widget.category,
        archived: widget.category?.archived ?? false,
      );
      if (mounted) Navigator.pop(context, true);
    } on LedgerIssue catch (issue) {
      if (mounted) setState(() => _issue = issue);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(
        context.text(
          widget.category == null ? Copy.addCategory : Copy.renameCategory,
        ),
      ),
      content: SingleChildScrollView(
        child: TextField(
          controller: _name,
          autofocus: true,
          enabled: !_saving,
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(
            labelText: context.text(Copy.categoryLabel),
            errorText: _issue == null ? null : issueText(context, _issue!),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: Text(context.text(Copy.cancel)),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(context.text(Copy.save)),
        ),
      ],
    ),
  );
}
