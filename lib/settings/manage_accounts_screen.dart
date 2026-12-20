import 'package:material_ui/material_ui.dart';

import '../data/repo.dart';
import 'app_settings.dart';
import '../l10n/l10n.dart';
import '../models/models.dart';
import '../screens/accounts_screen.dart';
import '../utils/format.dart';
import '../widgets/data_aware.dart';
import '../widgets/state_views.dart';

/// Settings → Data → Accounts: add, edit, close, reopen and delete them.
class ManageAccountsScreen extends StatefulWidget {
  const ManageAccountsScreen({super.key});

  @override
  State<ManageAccountsScreen> createState() => _ManageAccountsScreenState();
}

class _ManageAccountsScreenState extends State<ManageAccountsScreen> with DataAware {
  List<Account>? _accounts;
  int? _default;
  bool _showClosed = false;

  @override
  void onDataChanged() => _load();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = FinanceRepo();
    final accounts = await repo.accounts();
    final def = await repo.defaultAccountId();
    if (mounted) {
      setState(() {
        _accounts = accounts;
        _default = def;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final accounts = _accounts;
    if (accounts == null) return Scaffold(appBar: AppBar(title: Text(l.accounts)), body: const LoadingView());
    final open = [for (final a in accounts) if (!a.closed) a];
    final closed = [for (final a in accounts) if (a.closed) a];
    return Scaffold(
      appBar: AppBar(title: Text(l.accounts)),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (final a in open)
              ListTile(
                leading: accountAvatar(a.kind),
                title: Row(children: [
                  Flexible(child: Text(a.name)),
                  if (a.id == _default) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: theme.colorScheme.primaryContainer, borderRadius: BorderRadius.circular(6)),
                      child: Text(l.defaultBadge, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onPrimaryContainer)),
                    ),
                  ],
                ]),
                subtitle: Text('${l.accountKind(a.kind)} · ${formatMoney(a.balanceFils)}'),
                trailing: open.length > 1
                    ? IconButton(tooltip: l.deleteAccount, icon: const Icon(Icons.delete_outline), onPressed: () => removeAccount(context, a, accounts))
                    : const Icon(Icons.chevron_right),
                onTap: () => showAccountForm(context, existing: a),
              ),
          ]),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(onPressed: () => showAccountForm(context), icon: const Icon(Icons.add), label: Text(l.newAccount)),
        if (closed.isNotEmpty) ...[
          const SizedBox(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l.closedAccounts(closed.length), style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.outline)),
            trailing: Icon(_showClosed ? Icons.expand_less : Icons.expand_more),
            onTap: () => setState(() => _showClosed = !_showClosed),
          ),
          if (_showClosed)
            for (final a in closed)
              ListTile(
                leading: accountAvatar(a.kind),
                title: Text(a.name),
                subtitle: Text(l.accountEntries(a.entries)),
                trailing: OutlinedButton(onPressed: () => FinanceRepo().reopenAccount(a.id), child: Text(l.reopen)),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AccountScreen(accountId: a.id))),
              ),
        ],
        if (_showClosed && closed.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(l.closedAccountsNote, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ),
      ]),
    );
  }
}

/// New account, or edit [existing] (where Close and Delete live).
Future<void> showAccountForm(BuildContext context, {Account? existing}) async {
  final repo = FinanceRepo();
  final accounts = await repo.accounts();
  final def = await repo.defaultAccountId();
  if (!context.mounted) return;
  final action = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _AccountForm(existing: existing, accounts: accounts, isDefault: existing?.id == def),
  );
  // Close and Delete run from here, not from the sheet: it's gone by the
  // time their dialogs answer, and a failure could no longer be shown.
  if (!context.mounted) return;
  if (existing == null) {
    if (action == 'created') {
      final updated = await repo.accounts();
      if (context.mounted) await chooseBalanceAccounts(context, updated);
    }
    return;
  }
  switch (action) {
    case 'close':
      await _closeAccount(context, existing, accounts);
    case 'delete':
      await removeAccount(context, existing, accounts);
  }
}

class _AccountForm extends StatefulWidget {
  const _AccountForm({this.existing, required this.accounts, required this.isDefault});
  final Account? existing;
  final List<Account> accounts;
  final bool isDefault;

  @override
  State<_AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends State<_AccountForm> {
  late final _nameCtrl = TextEditingController(text: widget.existing?.name ?? '');
  late final _openingCtrl = TextEditingController(text: _openingText(widget.existing?.openingFils ?? 0));
  late String _kind = widget.existing?.kind ?? 'bank';
  late bool _makeDefault = widget.isDefault;
  final _formKey = GlobalKey<FormState>();
  var _autovalidate = AutovalidateMode.disabled;
  // A second tap on Save while the first is saving would add a second account.
  bool _saving = false;

  static String _openingText(int fils) => fils == 0 ? '' : (fils < 0 ? '-${amountToInput(-fils)}' : amountToInput(fils));

  // Empty is 0; a leading minus is what a card owes.
  static int? _parseOpening(String text) {
    final t = text.trim();
    if (t.isEmpty) return 0;
    final negative = t.startsWith('-') || t.startsWith('−');
    final fils = parseAmount(negative ? t.substring(1) : t);
    return fils == null ? null : (negative ? -fils : fils);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _openingCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!_formKey.currentState!.validate()) {
      setState(() => _autovalidate = AutovalidateMode.onUserInteraction);
      return;
    }
    setState(() => _saving = true);
    final repo = FinanceRepo();
    final name = _nameCtrl.text.trim(), opening = _parseOpening(_openingCtrl.text)!;
    final e = widget.existing;
    try {
      final int id;
      if (e == null) {
        id = await repo.insertAccount(name: name, kind: _kind, openingFils: opening);
      } else {
        await repo.updateAccount(e.id, name: name, kind: _kind, openingFils: opening);
        id = e.id;
      }
      if (_makeDefault && !widget.isDefault) await repo.setDefaultAccount(id);
      if (mounted) Navigator.pop(context, e == null ? 'created' : null);
    } catch (err) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.saveFailed('$err'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final e = widget.existing;
    final openCount = widget.accounts.where((a) => !a.closed).length;
    // The last open account stays: something has to take new entries.
    final canGo = e != null && !e.closed && openCount > 1;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Form(
            key: _formKey,
            autovalidateMode: _autovalidate,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(e == null ? l.newAccount : l.editAccount, style: theme.textTheme.titleLarge),
              const SizedBox(height: 16),
              TextFormField(
                controller: _nameCtrl,
                autofocus: e == null,
                decoration: InputDecoration(labelText: l.accountName),
                validator: (v) => (v ?? '').trim().isEmpty ? l.enterDescription : null,
              ),
              const SizedBox(height: 16),
              // A dropdown, not a segmented row: five types don't fit across a phone.
              DropdownButtonFormField<String>(
                initialValue: _kind,
                decoration: InputDecoration(labelText: l.accountKindLabel),
                items: [for (final k in Account.kinds) DropdownMenuItem(value: k, child: Text(l.accountKind(k)))],
                onChanged: (k) => setState(() => _kind = k ?? _kind),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _openingCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: InputDecoration(labelText: l.openingBalance, helperText: l.openingBalanceHint, helperMaxLines: 3),
                validator: (v) => _parseOpening(v ?? '') == null ? l.enterAmount : null,
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l.useForNewEntries),
                subtitle: widget.isDefault ? Text(l.useForNewEntriesHint) : null,
                value: _makeDefault,
                // On is changed by turning another account on.
                onChanged: widget.isDefault ? null : (v) => setState(() => _makeDefault = v),
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: _saving ? null : _save, child: Text(l.save)),
              if (canGo) ...[
                const Divider(height: 32),
                OutlinedButton.icon(
                  onPressed: () => Navigator.pop(context, 'close'),
                  icon: const Icon(Icons.archive_outlined),
                  label: Text(l.closeAccount),
                ),
                const SizedBox(height: 4),
                Text(l.closeAccountHint, textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline)),
                TextButton(
                  onPressed: () => Navigator.pop(context, 'delete'),
                  style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
                  child: Text(l.deleteAccount),
                ),
              ] else if (e != null && !e.closed) ...[
                const SizedBox(height: 12),
                Text(l.lastAccountNote, textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline)),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

// Amounts show in these dialogs even under Hide amounts: you can't move
// money blind.
String _money(int fils) => formatMoney(fils, showHidden: true);

/// Closing only archives. Moving funds requires the separate move dialog.
Future<void> _closeAccount(BuildContext context, Account a, List<Account> accounts) async {
  final repo = FinanceRepo();
  final recurring = (await repo.recurring()).where((r) => r.accountId == a.id && r.active).length;
  if (!context.mounted) return;
  final l = context.l10n;
  var target = '';
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => AlertDialog(
        scrollable: true,
        title: Text(l.closeAccountTitle(a.name)),
        content: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          if (a.balanceFils != 0) ...[
            Text(a.balanceFils > 0 ? l.closeAccountMoney(a.name, _money(a.balanceFils)) : l.closeAccountOwes(a.name, _money(-a.balanceFils))),
            const SizedBox(height: 12),
          ],
          if (recurring > 0) ...[
            Text(l.closeAccountRecurring(recurring)),
            const SizedBox(height: 12),
          ],
          Text(l.closeAccountKeeps),
          const SizedBox(height: 16),
          Text(l.historyDestination, style: Theme.of(ctx).textTheme.titleSmall),
          RadioGroup<String>(
            groupValue: target,
            onChanged: (v) => update(() => target = v ?? ''),
            child: Column(children: [
              for (final item in [
                ('', l.closedOnly),
                (Account.totalHistory, l.totalHistory),
                for (final t in accounts) if (!t.closed && t.id != a.id) (t.uid, t.name),
              ])
                RadioListTile<String>(value: item.$1, title: Text(item.$2), contentPadding: EdgeInsets.zero),
            ]),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.closeAccountConfirm)),
        ],
      ),
    ),
  );
  if (confirmed != true) return;
  try {
    await repo.closeAccount(a.id, historyTarget: target.isEmpty ? null : target);
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.saveFailed('$e'))));
  }
}

Future<void> removeAccount(BuildContext context, Account a, List<Account> accounts) async {
  final repo = FinanceRepo();
  final empty = await repo.isEmptyAccount(a.id);
  if (!context.mounted) return;
  if (empty) {
    final confirmed = await showDialog<int>(
      context: context,
      builder: (ctx) => _TargetDialog(
        title: ctx.l10n.deleteAccountTitle(a.name),
        intro: ctx.l10n.emptyAccountWarning,
        notes: const [],
        targets: const [],
        delta: 0,
        confirm: ctx.l10n.deleteAccount,
      ),
    );
    if (confirmed == null) return;
    try {
      await repo.deleteEmptyAccount(a.id);
    } catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.saveFailed('$e'))));
    }
    return;
  }
  if (!a.closed) {
    final move = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.deleteAccountTitle(a.name)),
        content: Text(ctx.l10n.accountRemovalHint),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.l10n.cancel)),
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.l10n.closeAccount)),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.l10n.deleteAccountConfirm)),
        ],
      ),
    );
    if (!context.mounted || move == null) return;
    if (!move) return _closeAccount(context, a, accounts);
  }
  final targets = [for (final t in accounts) if (!t.closed && t.id != a.id) t];
  final into = await showDialog<int>(
    context: context,
    builder: (ctx) => _TargetDialog(
      title: ctx.l10n.deleteAccountTitle(a.name),
      intro: ctx.l10n.deleteAccountBody(a.entries),
      notes: [ctx.l10n.deleteAccountNoUndo],
      targets: targets,
      delta: a.balanceFils,
      confirm: ctx.l10n.deleteAccountConfirm,
    ),
  );
  if (into == null) return;
  try {
    await FinanceRepo().deleteAccount(a.id, intoId: into);
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.saveFailed('$e'))));
  }
}

/// Delete confirmation: pick where things go, with each target's
/// balance before and after. No [targets]: a plain confirm. Pops the
/// target's id, or 0 when there's none to pick.
class _TargetDialog extends StatefulWidget {
  const _TargetDialog({
    required this.title,
    required this.intro,
    required this.notes,
    required this.targets,
    required this.delta,
    required this.confirm,
  });
  final String title;
  final String? intro;
  final List<String> notes;
  final List<Account> targets;
  final int delta;
  final String confirm;

  @override
  State<_TargetDialog> createState() => _TargetDialogState();
}

class _TargetDialogState extends State<_TargetDialog> {
  int? _into;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final picked = widget.targets.where((t) => t.id == _into).firstOrNull;
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (widget.intro != null) Text(widget.intro!),
          if (widget.targets.isNotEmpty)
            RadioGroup<int>(
              groupValue: _into,
              onChanged: (v) => setState(() => _into = v),
              child: Column(children: [
                for (final t in widget.targets)
                  RadioListTile<int>(
                    contentPadding: EdgeInsets.zero,
                    value: t.id,
                    title: Text(t.name),
                    subtitle: Text('${_money(t.balanceFils)} → ${_money(t.balanceFils + widget.delta)}'),
                  ),
              ]),
            ),
          if (picked != null) Text(l.becomesDefaultIfDefault(picked.name), style: theme.textTheme.bodySmall),
          for (final n in widget.notes) Padding(padding: const EdgeInsets.only(top: 8), child: Text(n, style: theme.textTheme.bodySmall)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l.cancel)),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: theme.colorScheme.error, foregroundColor: theme.colorScheme.onError),
          onPressed: widget.targets.isEmpty ? () => Navigator.pop(context, 0) : (_into == null ? null : () => Navigator.pop(context, _into)),
          child: Text(widget.confirm),
        ),
      ],
    );
  }
}

Future<void> chooseBalanceAccounts(BuildContext context, List<Account> accounts) async {
  final open = accounts.where((a) => !a.closed).toList();
  if (open.length < 2) return;
  final chosen = open.map((a) => a.uid).where(AppSettings.balanceAccounts.value.contains).toSet();
  final l = context.l10n;
  final save = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => AlertDialog(
        title: Text(l.totalBalance),
        scrollable: true,
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(l.balanceSelectionHint),
          for (final a in open)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(a.name),
              subtitle: Text(formatMoney(a.balanceFils)),
              value: chosen.contains(a.uid),
              onChanged: (on) => update(() {
                if (on == true) {
                  chosen.add(a.uid);
                } else {
                  chosen.remove(a.uid);
                }
              }),
            ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.save)),
        ],
      ),
    ),
  );
  if (save == true) await AppSettings.setBalanceAccounts(chosen);
}
