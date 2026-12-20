import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_sense/data/repo.dart';
import 'package:pocket_sense/models/models.dart' show Account;
import 'package:pocket_sense/screens/accounts_screen.dart';
import 'package:pocket_sense/screens/dashboard_screen.dart';
import 'package:pocket_sense/settings/app_settings.dart';
import 'package:pocket_sense/settings/manage_accounts_screen.dart';
import 'package:pocket_sense/utils/format.dart';
import 'package:pocket_sense/widgets/account_field.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'helpers/screen_with_db.dart';

void main() {
  final repo = FinanceRepo();
  final day = DateTime.now();

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    AppSettings.defaultAccount.value = null;
    AppSettings.balanceAccounts.value = {};
    await useSeededTestDb();
    addTearDown(() => maskAmounts = false);
  });

  Future<int> cashId(WidgetTester tester) async => (await tester.runAsync(() => repo.defaultAccountId()))!;

  testWidgets('balance rows fit compact, landscape and enlarged dark layouts', (tester) async {
    await tester.runAsync(() => repo.insertAccount(name: 'Everyday savings', kind: 'bank', openingFils: 123456789));
    final accounts = (await tester.runAsync(() => repo.accounts()))!;
    AppSettings.balanceAccounts.value = accounts.map((a) => a.uid).toSet();
    for (final (width, scale, dark) in [(375.0, 1.0, false), (760.0, 1.0, false), (360.0, 2.0, true)]) {
      await pumpScreenWithDb(tester, Scaffold(
        body: SingleChildScrollView(
          child: Theme(
            data: dark ? ThemeData.dark() : ThemeData.light(),
            child: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale), disableAnimations: true),
              child: Card(child: AccountBars(accounts: accounts, allowDelete: true)),
            ),
          ),
        ),
      ));
      tester.view.physicalSize = Size(width * 2.7, (width > 500 ? 375 : 800) * 2.7);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byTooltip('Delete account').first).width, greaterThanOrEqualTo(48));
      expect(tester.getTopLeft(find.text('Total balance')).dx, tester.getTopLeft(find.text('Cash')).dx);
    }
  });

  testWidgets('total history includes archived entries without counting the same transfer twice', (tester) async {
    await tester.runAsync(() async {
      final cash = await repo.defaultAccountId();
      final bank = await repo.insertAccount(name: 'Bank', kind: 'bank');
      final spare = await repo.insertAccount(name: 'Travel', kind: 'cash');
      await repo.insertTransaction(accountId: spare, type: 'income', amountFils: 3000, date: day, description: 'Refund');
      await repo.insertTransfer(fromId: cash, toId: bank, amountFils: 100, date: day, note: 'Once');
      await AppSettings.setBalanceAccounts((await repo.accounts()).map((a) => a.uid).toSet());
      await repo.closeAccount(spare, historyTarget: Account.totalHistory);
    });
    await pumpScreenWithDb(tester, const AccountsScreen());
    await tester.tap(find.text('Total balance'));
    await settleWithDb(tester);
    expect(find.text('Refund'), findsOneWidget);
    expect(find.textContaining('Travel (closed)'), findsOneWidget);
    expect(find.textContaining('Once'), findsOneWidget);
  });

  testWidgets('archived history remains reachable without a combined balance', (tester) async {
    await tester.runAsync(() async {
      final bank = await repo.insertAccount(name: 'Bank', kind: 'bank');
      await repo.closeAccount(bank, historyTarget: Account.totalHistory);
    });
    await pumpScreenWithDb(tester, const AccountsScreen());
    await tester.tap(find.text('Total balance history'));
    await settleWithDb(tester);
    expect(find.text('No transactions yet'), findsOneWidget);
  });

  testWidgets('adding a second account asks before combining and cancel keeps both separate', (tester) async {
    await pumpScreenWithDb(tester, const ManageAccountsScreen());
    await tester.tap(find.text('New account'));
    await settleWithDb(tester);
    await tester.enterText(find.byType(TextFormField).first, 'Bank');
    await tester.tap(find.text('Save'));
    await settleWithDb(tester);
    expect(find.byType(CheckboxListTile), findsNWidgets(2));
    await tester.tap(find.text('Cancel'));
    await settleWithDb(tester);
    expect(find.text('Bank'), findsOneWidget);
    expect(AppSettings.balanceAccounts.value, isEmpty);
  });

  testWidgets('account rows and total share a single card and align without moving money', (tester) async {
    await tester.runAsync(() => repo.insertAccount(name: 'Bank', kind: 'bank', openingFils: 42000));
    await pumpScreenWithDb(tester, const AccountsScreen());
    expect(find.byType(AccountTile), findsNWidgets(2));
    expect(find.text('Total balance'), findsNothing);
    await tester.tap(find.textContaining('Choose accounts'));
    await tester.pumpAndSettle();
    for (final tile in find.byType(CheckboxListTile).evaluate().toList()) {
      await tester.tap(find.byElementPredicate((e) => e == tile));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Save'));
    await settleWithDb(tester);
    expect(find.text('Total balance'), findsOneWidget);
    final group = find.ancestor(of: find.byType(AccountBars), matching: find.byType(Card));
    expect(group, findsOneWidget);
    expect(find.descendant(of: group, matching: find.text('Total balance')), findsOneWidget);
    final labels = ['Cash', 'Bank', 'Total balance'].map((s) => tester.getTopLeft(find.text(s))).toList();
    expect(labels.map((p) => p.dx).toSet(), hasLength(1));
    expect(labels[2].dy - labels[1].dy, closeTo(labels[1].dy - labels[0].dy, 1));
    expect((await tester.runAsync(() => repo.accounts()))!.map((a) => a.balanceFils), [0, 42000]);
  });

  testWidgets('direct delete confirms an empty account and protects the last account', (tester) async {
    await tester.runAsync(() => repo.insertAccount(name: 'Spare', kind: 'bank'));
    await pumpScreenWithDb(tester, const AccountsScreen());
    await tester.tap(find.byTooltip('Delete account').last);
    await settleWithDb(tester);
    expect(find.text('Move and delete'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
    await settleWithDb(tester);
    expect((await tester.runAsync(() => repo.accounts()))!.single.name, 'Cash');
    expect(find.byTooltip('Delete account'), findsNothing);
  });

  testWidgets('an account with money offers close or an explicit move', (tester) async {
    await tester.runAsync(() => repo.insertAccount(name: 'Bank', kind: 'bank', openingFils: 42000));
    await pumpScreenWithDb(tester, const AccountsScreen());
    await tester.tap(find.byTooltip('Delete account').last);
    await settleWithDb(tester);
    expect(find.text('Close account'), findsOneWidget);
    await tester.tap(find.text('Move and delete'));
    await settleWithDb(tester);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Move and delete')).onPressed, isNull);
    await tester.tap(find.text('Cancel'));
    await settleWithDb(tester);
    expect((await tester.runAsync(() => repo.accounts()))!.last.balanceFils, 42000);
  });

  testWidgets('with only Cash, entry forms show no account field', (tester) async {
    await pumpScreenWithDb(tester, Scaffold(body: AccountField(value: null, onChanged: (_) {})));
    expect(find.byType(DropdownButtonFormField<int>), findsNothing);
  });

  testWidgets("editing an entry in a closed account still shows that account, so saving doesn't move it", (tester) async {
    final visa = (await tester.runAsync(() async {
      final id = await repo.insertAccount(name: 'Visa card', kind: 'card');
      await repo.insertAccount(name: 'Arab Bank', kind: 'bank');
      await repo.closeAccount(id);
      return id;
    }))!;
    int? picked;
    await pumpScreenWithDb(tester, Scaffold(body: AccountField(value: visa, onChanged: (v) => picked = v)));
    expect(find.text('Visa card (closed)'), findsOneWidget, reason: 'selected, as it is');
    await tester.tap(find.text('Visa card (closed)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arab Bank').last);
    await tester.pumpAndSettle();
    expect(picked, isNot(visa));
  });

  testWidgets('Home masks account balances; closing warns and links history without moving money', (tester) async {
    final cash = await cashId(tester);
    await tester.runAsync(() async {
      await repo.insertAccount(name: 'Arab Bank', kind: 'bank');
      await repo.insertTransaction(amountFils: 185500, type: 'income', date: day, description: 'x', accountId: cash);
    });
    maskAmounts = true;
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await pumpScreenWithDb(tester, const DashboardScreen());
    expect(find.text('Accounts'), findsWidgets);
    expect(find.text(formatMoney(185500, showHidden: true)), findsNothing, reason: 'Home stays masked');

    await pumpScreenWithDb(tester, const ManageAccountsScreen());
    await tester.tap(find.text('Cash'));
    await settleWithDb(tester);
    await tester.ensureVisible(find.text('Close account'));
    await tester.tap(find.text('Close account'));
    await settleWithDb(tester);
    expect(find.textContaining('Cash still holds ${formatMoney(185500, showHidden: true)}'), findsOneWidget);
    await tester.tap(find.text('Arab Bank').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Close'));
    await settleWithDb(tester);

    final accounts = (await tester.runAsync(() => repo.accounts()))!;
    expect([for (final a in accounts) (a.name, a.closed, a.balanceFils)], [('Arab Bank', false, 0), ('Cash', true, 185500)]);
    expect((await tester.runAsync(() => repo.defaultAccountId())), accounts.first.id);
    await pumpScreenWithDb(tester, AccountScreen(accountId: accounts.first.id));
    expect(find.text('x'), findsOneWidget);
    expect(find.textContaining('Cash (closed)'), findsOneWidget);
  });

  testWidgets('a transfer from the Accounts screen moves money without touching the totals', (tester) async {
    final cash = await cashId(tester);
    await tester.runAsync(() async {
      await repo.insertAccount(name: 'Savings', kind: 'savings');
      await repo.insertTransaction(amountFils: 50000, type: 'income', date: day, description: 'x', accountId: cash);
    });
    await pumpScreenWithDb(tester, const AccountsScreen());
    await tester.tap(find.widgetWithText(FilledButton, 'Transfer'));
    await settleWithDb(tester);
    await tester.enterText(find.byType(TextFormField).first, '20');
    await tester.pumpAndSettle();
    expect(find.text('After this transfer'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await settleWithDb(tester);

    final balances = {for (final a in (await tester.runAsync(() => repo.accounts()))!) a.name: a.balanceFils};
    expect(balances, {'Cash': 30000, 'Savings': 20000});
    expect((await tester.runAsync(() => repo.totals(DateTime(2000), DateTime(2100))))!.income, 50000);
  });

  testWidgets('deleting a transfer asks first: Cancel keeps it', (tester) async {
    final cash = await cashId(tester);
    final transfer = (await tester.runAsync(() async {
      final savings = await repo.insertAccount(name: 'Savings', kind: 'savings');
      final id = await repo.insertTransfer(fromId: cash, toId: savings, amountFils: 20000, date: day);
      return (await repo.transfers()).firstWhere((t) => t.id == id);
    }))!;
    await pumpScreenWithDb(tester, Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => showTransferSheet(c, existing: transfer), child: const Text('open')))));
    Future<int> count() async => (await tester.runAsync(() => repo.transfers()))!.length;

    await tester.tap(find.text('open'));
    await settleWithDb(tester);
    await tester.tap(find.text('Delete transfer'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this transfer?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settleWithDb(tester);
    expect(await count(), 1);

    await tester.tap(find.text('Delete transfer'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settleWithDb(tester);
    expect(await count(), 0);
    expect(find.text('Delete transfer'), findsNothing, reason: 'the sheet closed');
  });

  testWidgets('tapping Save twice on a new account adds one account', (tester) async {
    await pumpScreenWithDb(tester, const ManageAccountsScreen());
    await tester.tap(find.text('New account'));
    await settleWithDb(tester);
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Wallet');
    final save = find.widgetWithText(FilledButton, 'Save');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.tap(save, warnIfMissed: false);
    await settleWithDb(tester);
    final names = [for (final a in (await tester.runAsync(() => repo.accounts()))!) a.name];
    expect(names.where((n) => n == 'Wallet'), hasLength(1));
  });

  testWidgets('a new account can be an e-wallet, and stays one', (tester) async {
    await pumpScreenWithDb(tester, const ManageAccountsScreen());
    await tester.tap(find.text('New account'));
    await settleWithDb(tester);
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Zain Cash');
    await tester.tap(find.text('Bank'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('E-Wallet').last);
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Save');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await settleWithDb(tester);
    // Read back through the repo, which shows an unknown type as cash.
    final accounts = (await tester.runAsync(() => repo.accounts()))!;
    expect(accounts.firstWhere((a) => a.name == 'Zain Cash').kind, 'ewallet');
  });
}
