import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../data/repo.dart';
import '../l10n/l10n.dart';
import '../models/models.dart';
import '../security/amount_privacy.dart';
import '../settings/manage_accounts_screen.dart';
import '../settings/app_settings.dart';
import '../utils/format.dart';
import '../widgets/amount_field.dart';
import '../widgets/data_aware.dart';
import '../widgets/state_views.dart';
import '../settings/app_style.dart';
import 'settings_screen.dart';
import 'sync_screen.dart';
import 'transactions_screen.dart';

/// An account's icon and color by kind. Savings is a vault, never a piggy bank.
(IconData, Color) accountLook(String kind) => switch (kind) {
      'bank' => (Icons.account_balance_outlined, Colors.indigo),
      'savings' => (Icons.lock_outline, Colors.amber.shade800),
      'card' => (Icons.credit_card, Colors.pink),
      'ewallet' => (Icons.account_balance_wallet_outlined, Colors.teal),
      _ => (Icons.payments_outlined, Colors.green),
    };

Widget accountAvatar(String kind, {double radius = 20}) {
  final (icon, color) = accountLook(kind);
  return CircleAvatar(radius: radius, backgroundColor: color.withValues(alpha: 0.15), child: Icon(icon, color: color, size: radius));
}

/// Home → Accounts: every open account with its balance. Transfer moves
/// money between them; Manage (Settings → Accounts) adds and edits them.
class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key, this.tab = false});

  /// A desktop rail tab rather than a page pushed from Home: it gets the
  /// other tabs' app bar buttons.
  final bool tab;

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> with DataAware {
  List<Account>? _accounts;

  @override
  void onDataChanged() => _load();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final a = await FinanceRepo().accounts();
    if (mounted) setState(() => _accounts = a);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final accounts = _accounts;
    final open = [for (final a in accounts ?? const <Account>[]) if (!a.closed) a];
    return Scaffold(
      appBar: AppBar(title: Text(l.accounts), actions: widget.tab ? const [AmountsButton(), SyncButton(), SettingsButton()] : null),
      body: accounts == null
          ? const LoadingView()
          : ListView(padding: const EdgeInsets.all(16), children: [
              Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: AccountBars(accounts: accounts, allowDelete: true)),
              const SizedBox(height: 8),
              Text(l.transferNotIncome, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 16),
              Row(children: [
                if (open.length > 1) ...[
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => showTransferSheet(context),
                      icon: const Icon(Icons.swap_horiz),
                      label: Text(l.transfer),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ManageAccountsScreen())),
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(l.manageAccounts),
                  ),
                ),
              ]),
            ]),
    );
  }
}

class AccountBars extends StatelessWidget {
  const AccountBars({super.key, required this.accounts, this.allowDelete = false});

  final List<Account> accounts;
  final bool allowDelete;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final open = accounts.where((a) => !a.closed).toList();
    final hasHistory = accounts.any((a) => a.closed && a.historyTarget == Account.totalHistory);
    void history() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AccountScreen.total()));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final a in open) ...[
        if (a != open.first) const Divider(height: 1, indent: 16, endIndent: 16),
        AccountTile(
          account: a,
          onDelete: allowDelete && open.length > 1 ? () => removeAccount(context, a, accounts) : null,
        ),
      ],
      if (open.length > 1 || hasHistory) ...[
        const Divider(height: 1, indent: 16, endIndent: 16),
        ValueListenableBuilder(
          valueListenable: AppSettings.balanceAccounts,
          builder: (context, chosen, _) {
            final total = AppSettings.selectedBalance(open);
            void edit() => chooseBalanceAccounts(context, open);
            if (total == null) {
              return Wrap(alignment: WrapAlignment.center, children: [
                if (open.length > 1)
                  TextButton.icon(onPressed: edit, icon: const Icon(Icons.calculate_outlined), label: Text('${l.totalBalance} · ${l.chooseBalanceAccounts}')),
                if (hasHistory) TextButton.icon(onPressed: history, icon: const Icon(Icons.history), label: Text(l.totalHistory)),
              ]);
            }
            final colors = Theme.of(context).colorScheme;
            return _BalanceRow(
              leading: CircleAvatar(
                radius: 20,
                backgroundColor: colors.primaryContainer,
                child: Icon(Icons.calculate_outlined, size: 20, color: colors.onPrimaryContainer),
              ),
              label: l.totalBalance,
              amount: total,
              detail: open.where((a) => chosen.contains(a.uid)).map((a) => a.name).join(' · '),
              onTap: history,
              trailing: IconButton(tooltip: l.chooseBalanceAccounts, onPressed: edit, icon: const Icon(Icons.tune, size: 20)),
            );
          },
        ),
      ],
    ]);
  }
}

class AccountTile extends StatelessWidget {
  const AccountTile({super.key, required this.account, this.onDelete});
  final Account account;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final a = account;
    return _BalanceRow(
      leading: accountAvatar(a.kind),
      label: a.name,
      amount: a.balanceFils,
      detail: '${l.accountKind(a.kind)} · ${l.accountEntries(a.entries)}',
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AccountScreen(accountId: a.id))),
      trailing: onDelete == null
          ? const Icon(Icons.chevron_right, size: 20)
          : IconButton(tooltip: l.deleteAccount, onPressed: onDelete, icon: const Icon(Icons.delete_outline)),
    );
  }
}

class _BalanceRow extends StatelessWidget {
  const _BalanceRow({required this.leading, required this.label, required this.amount, required this.detail, required this.onTap, required this.trailing});

  final Widget leading;
  final String label;
  final int amount;
  final String detail;
  final VoidCallback onTap;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 12),
        child: Row(children: [
          leading,
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(formatMoney(amount), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
              ),
              const SizedBox(height: 4),
              Text(detail, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ]),
          ),
          const SizedBox(width: 8),
          SizedBox.square(dimension: 48, child: trailing),
        ]),
      ),
    );
  }
}

/// One account: its balance, this month's money in and out, and its entries
/// and transfers, newest first. Tapping a transfer edits it.
class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key, required this.accountId});
  const AccountScreen.total({super.key}) : accountId = null;
  final int? accountId;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> with DataAware {
  Account? _account;
  Map<int, String> _names = const {};
  Set<int> _closed = const {};
  List<Transaction> _entries = const [];
  List<Transfer> _transfers = const [];
  ({int income, int expense}) _month = (income: 0, expense: 0);
  bool _loading = true;

  @override
  void onDataChanged() => _load();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = FinanceRepo();
    final id = widget.accountId;
    final now = DateTime.now();
    final accounts = await repo.accounts();
    final current = accounts.where((a) => a.id == id).firstOrNull;
    final target = id == null ? Account.totalHistory : current?.uid;
    final selected = AppSettings.balanceAccounts.value;
    final sources = accounts.where((a) {
      if (a.id == id) return true;
      if (a.closed) return current?.closed != true && target != null && a.historyTarget == target;
      return id == null && selected.contains(a.uid);
    });
    // Read each ledger once. Both ends of a transfer can appear in the same view.
    final entries = <Transaction>[];
    final transfers = <int, Transfer>{};
    for (final source in sources) {
      entries.addAll(await repo.transactions(accountId: source.id, limit: 1 << 30));
      for (final t in await repo.transfers(accountId: source.id)) {
        transfers[t.id] = t;
      }
    }
    final month = id == null ? (income: 0, expense: 0) : await repo.totals(DateTime(now.year, now.month), now, accountId: id);
    if (!mounted) return;
    setState(() {
      _account = current;
      _closed = {for (final a in accounts) if (a.closed) a.id};
      _names = {for (final a in accounts) a.id: a.name};
      _entries = entries;
      _transfers = transfers.values.toList();
      _month = month;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final a = _account;
    if (_loading) return Scaffold(appBar: AppBar(), body: const LoadingView());
    // Deleted meanwhile, maybe on another device.
    if (a == null && widget.accountId != null) return Scaffold(appBar: AppBar(), body: Center(child: Text(l.accountGone)));

    String sourceName(int? id) {
      final name = _names[id] ?? '—';
      return _closed.contains(id) ? l.accountClosedName(name) : name;
    }

    // Entries and transfers in one list, newest first.
    final rows = <({DateTime date, Widget tile})>[
      for (final t in _entries)
        (
          date: t.date,
          tile: ListTile(
            leading: CircleAvatar(
              backgroundColor: t.type == 'income' ? Theme.of(context).income.withValues(alpha: 0.15) : theme.colorScheme.surfaceContainerHighest,
              child: Icon(t.type == 'income' ? Icons.arrow_upward : Icons.arrow_downward, size: 18, color: t.type == 'income' ? Theme.of(context).income : null),
            ),
            title: Text(t.description.isEmpty ? (t.merchant ?? (t.type == 'income' ? l.income : l.expense)) : t.description),
            subtitle: Text([if (a == null || t.accountId != a.id) sourceName(t.accountId), ?t.merchant, DateFormat.MMMd().format(t.date)].join(' · ')),
            trailing: Text(formatMoney(t.type == 'income' ? t.amountFils : -t.amountFils, showSign: t.type == 'income'),
                style: TextStyle(fontWeight: FontWeight.w600, color: t.type == 'income' ? Theme.of(context).income : null)),
          ),
        ),
      for (final t in _transfers)
        (
          date: t.date,
          tile: ListTile(
            leading: CircleAvatar(backgroundColor: theme.colorScheme.primaryContainer, child: Icon(Icons.swap_horiz, size: 18, color: theme.colorScheme.onPrimaryContainer)),
            title: Text(a != null && t.fromId == a.id
                ? l.transferToAccount(sourceName(t.toId))
                : a != null && t.toId == a.id
                    ? l.transferFromAccount(sourceName(t.fromId))
                    : '${sourceName(t.fromId)} → ${sourceName(t.toId)}'),
            subtitle: Text([l.transfer, ?t.note, DateFormat.MMMd().format(t.date)].join(' · ')),
            trailing: Text(formatMoney(t.fromId == a?.id ? -t.amountFils : t.amountFils, showSign: t.toId == a?.id),
                style: TextStyle(fontWeight: FontWeight.w600, color: theme.colorScheme.primary)),
            onTap: a != null && !a.closed && (t.fromId == a.id || t.toId == a.id) ? () => showTransferSheet(context, existing: t) : null,
          ),
        ),
    ]..sort((x, y) => y.date.compareTo(x.date));

    if (a == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l.totalHistory)),
        body: rows.isEmpty ? Center(child: Text(l.noTransactionsYet)) : ListView.builder(itemCount: rows.length, itemBuilder: (_, i) => rows[i].tile),
      );
    }

    final open = !a.closed;
    return Scaffold(
      appBar: AppBar(title: Text(a.closed ? l.accountClosedName(a.name) : a.name)),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.balance, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.outline)),
              Text(formatMoney(a.balanceFils), style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: _figure(theme, l.incomeThisMonth, formatMoney(_month.income), Theme.of(context).income)),
                Expanded(child: _figure(theme, l.spentThisMonth, formatMoney(_month.expense), null)),
              ]),
              if (open) ...[
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: FilledButton(onPressed: () => addTransaction(context, accountId: a.id), child: Text(l.addEntry))),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => showTransferSheet(context, fromId: a.id),
                      icon: const Icon(Icons.swap_horiz),
                      label: Text(l.transfer),
                    ),
                  ),
                ]),
              ],
            ]),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (final r in rows) r.tile,
            ListTile(
              leading: CircleAvatar(backgroundColor: theme.colorScheme.surfaceContainerHighest, child: const Icon(Icons.horizontal_rule, size: 18)),
              title: Text(l.openingBalance, style: TextStyle(color: theme.colorScheme.outline)),
              trailing: Text(formatMoney(a.openingFils), style: TextStyle(color: theme.colorScheme.outline)),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _figure(ThemeData theme, String label, String value, Color? color) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline)),
        Text(value, style: TextStyle(fontWeight: FontWeight.w600, color: color)),
      ]);
}

/// New transfer (from [fromId] if given), or edit [existing].
Future<void> showTransferSheet(BuildContext context, {Transfer? existing, int? fromId}) async {
  final accounts = await FinanceRepo().accounts();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _TransferSheet(accounts: accounts, existing: existing, fromId: fromId),
  );
}

class _TransferSheet extends StatefulWidget {
  const _TransferSheet({required this.accounts, this.existing, this.fromId});
  final List<Account> accounts;
  final Transfer? existing;
  final int? fromId;

  @override
  State<_TransferSheet> createState() => _TransferSheetState();
}

class _TransferSheetState extends State<_TransferSheet> {
  late final _open = [for (final a in widget.accounts) if (!a.closed || a.id == widget.existing?.fromId || a.id == widget.existing?.toId) a];
  late int? _from = widget.existing?.fromId ?? widget.fromId ?? _open.firstOrNull?.id;
  late int? _to = widget.existing?.toId ?? _open.where((a) => a.id != _from).firstOrNull?.id;
  late final _amountCtrl = TextEditingController(text: widget.existing == null ? '' : amountToInput(widget.existing!.amountFils));
  late final _noteCtrl = TextEditingController(text: widget.existing?.note ?? '');
  late DateTime _date = widget.existing?.date ?? DateTime.now();
  final _formKey = GlobalKey<FormState>();
  var _autovalidate = AutovalidateMode.disabled;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    // The preview follows the amount as it's typed.
    _amountCtrl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Account? _account(int? id) => widget.accounts.where((a) => a.id == id).firstOrNull;

  /// Asks first, like every other delete; a failure says why.
  Future<void> _delete(Transfer t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(c.l10n.deleteTransferTitle),
        content: Text(formatMoney(t.amountFils)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(c.l10n.cancel)),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(c.l10n.delete)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await FinanceRepo().deleteTransfer(t.id);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.deleteFailed('$e'))));
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!_formKey.currentState!.validate() || _from == null || _to == null || _from == _to) {
      setState(() => _autovalidate = AutovalidateMode.onUserInteraction);
      return;
    }
    setState(() => _saving = true);
    final repo = FinanceRepo();
    final fils = parseAmount(_amountCtrl.text)!;
    final note = _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim();
    try {
      final e = widget.existing;
      if (e == null) {
        await repo.insertTransfer(fromId: _from!, toId: _to!, amountFils: fils, date: _date, note: note);
      } else {
        await repo.updateTransfer(e.id, fromId: _from!, toId: _to!, amountFils: fils, date: _date, note: note);
      }
      if (mounted) Navigator.pop(context);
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
    final fils = parseAmount(_amountCtrl.text) ?? 0;
    // An edit's old amount is already in the balances.
    final old = widget.existing;
    int before(Account a) =>
        a.balanceFils + (old == null ? 0 : (a.id == old.fromId ? old.amountFils : 0) - (a.id == old.toId ? old.amountFils : 0));
    final from = _account(_from), to = _account(_to);
    final same = _from != null && _from == _to;
    // Amounts show here even under Hide amounts: you can't move money blind.
    String money(int f) => formatMoney(f, showHidden: true);
    DropdownButtonFormField<int> picker(String label, int? value, ValueChanged<int?> onChanged) => DropdownButtonFormField<int>(
          initialValue: value,
          decoration: InputDecoration(labelText: label),
          items: [for (final a in _open) DropdownMenuItem(value: a.id, child: Text('${a.name} · ${money(a.balanceFils)}'))],
          onChanged: onChanged,
        );

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Form(
            key: _formKey,
            autovalidateMode: _autovalidate,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(old == null ? l.transfer : l.editTransfer, style: theme.textTheme.titleLarge),
              const SizedBox(height: 16),
              picker(l.transferFrom, _from, (v) => setState(() => _from = v)),
              Align(
                child: IconButton(
                  tooltip: l.transferSwap,
                  icon: const Icon(Icons.swap_vert),
                  onPressed: () => setState(() {
                    final from = _from;
                    _from = _to;
                    _to = from;
                  }),
                ),
              ),
              // Keyed: the swap changes what it shows.
              KeyedSubtree(key: ValueKey('to-$_to-$_from'), child: picker(l.transferTo, _to, (v) => setState(() => _to = v))),
              if (same) Padding(padding: const EdgeInsets.only(top: 8), child: Text(l.transferSame, style: TextStyle(color: theme.colorScheme.error))),
              const SizedBox(height: 12),
              AmountField(controller: _amountCtrl, label: l.amount),
              const SizedBox(height: 12),
              InkWell(
                onTap: () async {
                  final picked = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2000), lastDate: DateTime(2100));
                  if (picked != null) setState(() => _date = picked);
                },
                child: InputDecorator(
                  decoration: InputDecoration(labelText: l.date, suffixIcon: const Icon(Icons.calendar_today_outlined, size: 18)),
                  child: Text(DateFormat.yMMMd().format(_date)),
                ),
              ),
              const SizedBox(height: 12),
              TextField(controller: _noteCtrl, decoration: InputDecoration(labelText: l.notesOptional)),
              if (from != null && to != null && !same) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(12)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.transferAfter, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline)),
                    const SizedBox(height: 6),
                    for (final (a, delta) in [(from, -fils), (to, fils)])
                      Row(children: [
                        Expanded(child: Text(a.name)),
                        Text(money(before(a) + delta), style: const TextStyle(fontWeight: FontWeight.w600)),
                      ]),
                    const SizedBox(height: 6),
                    Text(l.transferNotIncome, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline)),
                    if (before(from) - fils < 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(l.transferBelowZero(from.name), style: TextStyle(color: Colors.orange.shade800)),
                      ),
                  ]),
                ),
              ],
              const SizedBox(height: 20),
              FilledButton(onPressed: _saving ? null : _save, child: Text(l.save)),
              if (old != null)
                TextButton(
                  onPressed: _saving ? null : () => _delete(old),
                  style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
                  child: Text(l.deleteTransfer),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
