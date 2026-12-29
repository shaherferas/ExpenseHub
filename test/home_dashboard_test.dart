import 'package:expensehub/home_dashboard.dart';
import 'package:expensehub/ivy_theme.dart';
import 'package:expensehub/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'backup_restore_test.dart' show databaseAt;

final _day = DateTime(2026,12,27);
HomeDashboardData _example({String workspace='personal'}) => HomeDashboardData(
  scope:workspace,month:DateTime(2026,12),today:_day,preferredCurrency:'USD',
  wallets:[
    {'id':1,'name':'Personal cash','currency':'USD','balance_minor':60000,'excluded':0,'color':0xff4832ac},
    {'id':2,'name':'Cash SYP','currency':'SYP','balance_minor':440000,'excluded':0,'color':0xff17665e},
    {'id':3,'name':'Hidden reserve','currency':'USD','balance_minor':90000,'excluded':1,'color':0xff604574},
  ],
  expenses:[
    {'date':'2026-12-27','currency':'USD','amount_minor':2500,'category':'Food'},
    {'date':'2026-12-02','currency':'USD','amount_minor':7500,'category':'Transport'},
    {'date':'2026-12-27','currency':'SYP','amount_minor':1894500,'category':'Food'},
  ],
  todayExpenses:[{'date':'2026-12-27','currency':'USD','amount_minor':2500}],
  credits:[{'currency':'USD','amount_minor':180000},{'currency':'SYP','amount_minor':3240000}],
  limits:[{'workspace':'personal','currency':'USD','amount_minor':5000}],
  plans:[{'name':'Dinner','direction':'spend','currency':'USD','amount_minor':1500,'due_date':'2026-12-27'}],
);

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test('dashboard uses original currencies and respects included balances',(){
    final data=_example();
    expect(data.balances,{'USD':60000,'SYP':440000});
    expect(data.selectCurrency(null),'USD');
    expect(data.selectCurrency('SYP'),'SYP');
    expect(data.spent('USD'),10000);
    expect(data.spent('SYP'),1894500);
    expect(data.received('USD'),180000);
    expect(data.todaySpent('USD'),2500);
    expect(data.allowance('USD'),5000);
    expect(data.dueSpending('USD'),1500);
    expect(data.dailySpending('USD')[26],2500);
    expect(data.dailySpending('USD')[1],7500);
    expect(data.topCategory('USD'),'Transport');
    expect(_example(workspace:'all').allowance('USD'),isNull);
  });

  test('live dashboard reads workspace and month without cross-currency sums',()async{
    final db=await databaseAt(12);
    final repo=SqliteRepository(db);
    try{
      await db.insert('companies',{'id':7,'name':'Work'});
      await db.insert('wallets',{'id':1,'name':'Cash','currency':'USD','balance_minor':12000});
      await db.insert('wallets',{'id':2,'name':'Company cash','currency':'USD','balance_minor':80000,'company_id':7});
      await db.insert('wallets',{'id':3,'name':'Reserve','currency':'USD','balance_minor':1000,'excluded':1});
      await db.insert('wallet_funds',{'wallet_id':1,'amount_minor':5000,'date':'2026-12-01'});
      await db.insert('wallet_funds',{'wallet_id':2,'amount_minor':7000,'date':'2026-12-02'});
      for(final entry in [('personal',1,'2026-12-27',1500),('work',2,'2026-12-27',3000),('personal',1,'2026-11-15',2000)]){
        await db.insert('expenses',{'id':'${entry.$1}-${entry.$3}','workspace':entry.$1,'description':'Test','amount_minor':entry.$4,'currency':'USD','category':'Food','project':'','source':'Cash','date':entry.$3,'notes':'','updated_at':entry.$3,'wallet_id':entry.$2});
      }
      await db.insert('daily_limits',{'workspace':'personal','currency':'USD','day':'2026-12-27','amount_minor':5000});
      final personal=await HomeDashboardData.load(repo,'personal',DateTime(2026,12),at:_day);
      expect(personal.balances['USD'],12000);
      expect(personal.spent('USD'),1500);
      expect(personal.received('USD'),5000);
      expect(personal.allowance('USD'),5000);
      final work=await HomeDashboardData.load(repo,'work',DateTime(2026,12),at:_day);
      expect(work.balances['USD'],80000);
      expect(work.spent('USD'),3000);
      expect(work.received('USD'),7000);
      final nov=await HomeDashboardData.load(repo,'personal',DateTime(2026,11),at:_day);
      expect(nov.spent('USD'),2000);
      expect(nov.todaySpent('USD'),1500);
      final all=await HomeDashboardData.load(repo,'all',DateTime(2026,12),at:_day);
      expect(all.balances['USD'],92000);
      expect(all.allowance('USD'),isNull);
    }finally{await db.close();}
  });

  for(final themeMode in ['light','dark','amoled']){
    testWidgets('dashboard fits a narrow phone and routes shortcuts in $themeMode',(tester)async{
      tester.view.devicePixelRatio=1;
      tester.view.physicalSize=const Size(340,800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      var tapped='';
      var hidden=false;
      String selected='USD';
      await tester.pumpWidget(MaterialApp(
        theme:ivyTheme(themeMode=='light'?Brightness.light:Brightness.dark,amoled:themeMode=='amoled'),
        builder:(context,child)=>MediaQuery(data:MediaQuery.of(context).copyWith(textScaler:const TextScaler.linear(1.25)),child:child!),
        home:Scaffold(body:StatefulBuilder(builder:(context,set)=>ListView(padding:const EdgeInsets.all(14),children:[
          HomeDashboardOverview(data:_example(),currency:selected,hidden:hidden,
            onCurrency:(c)=>set(()=>selected=c),onVisibility:()=>set(()=>hidden=!hidden),
            onWallets:()=>tapped='wallets',onOpenWallet:(_)=>tapped='wallet',
            onExpense:()=>tapped='expense',onScan:()=>tapped='scan',
            onTransfer:()=>tapped='transfer',onPlanner:()=>tapped='planner',
            onAnalytics:()=>tapped='analytics',onBudgets:()=>tapped='budgets',
            onMore:()=>tapped='more',onPrevious:()=>tapped='previous',onNext:()=>tapped='next'),
        ]))),
      ));
      await tester.pumpAndSettle();
      expect(find.text('600.00'),findsOneWidget);
      await tester.tap(find.text('Scan'));await tester.pumpAndSettle();
      expect(tapped,'scan');
      await tester.tap(find.byTooltip('Hide financial amounts'));await tester.pumpAndSettle();
      expect(find.text('600.00'),findsNothing);
      await tester.tap(find.byTooltip('Show financial amounts'));await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Monthly cash flow'));await tester.pumpAndSettle();
      expect(tester.takeException(),isNull);
    });
  }
}
