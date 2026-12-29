import 'monthly_budget.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'expense_filters.dart';
import 'intelligence_engine.dart';
import 'ivy_theme.dart';
import 'store.dart';

typedef DashboardRow = Map<String, Object?>;

String dashboardDay(DateTime d) => d.toIso8601String().substring(0, 10);
int _sum(Iterable<DashboardRow> rows, String column) =>
    rows.fold(0, (total, r) => total + ((r[column] as num?)?.toInt() ?? 0));

/// Each amount stays in its original currency. Wallets follow their company
/// assignment; expenses and plans follow their explicit workspace.
class DashboardBudget {
  final DashboardRow row;
  final BudgetUsage usage;
  const DashboardBudget(this.row, this.usage);
}

class HomeDashboardData {
  final String scope, preferredCurrency;
  final DateTime month, today;
  final List<DashboardRow> expenses, todayExpenses, wallets, credits, plans, limits;
  final List<DashboardBudget> budgets;
  final MonthlyBudgetSnapshot? monthlyBudget;

  const HomeDashboardData({
    required this.scope,
    required this.month,
    required this.today,
    this.preferredCurrency = 'USD',
    this.expenses = const [],
    this.todayExpenses = const [],
    this.wallets = const [],
    this.credits = const [],
    this.plans = const [],
    this.limits = const [],
    this.budgets = const [],
    this.monthlyBudget,
  });

  static Future<HomeDashboardData> load(
    ExpenseRepository repo, String scope, DateTime month, {DateTime? at}
  ) async {
    final today = at ?? DateTime.now();
    final day = dashboardDay(today);
    final first = dashboardDay(DateTime(month.year, month.month, 1));
    final last = dashboardDay(DateTime(month.year, month.month + 1, 0));
    if (repo is! SqliteRepository) {
      final rows = await repo.list(scope == 'all' ? 'work' : scope);
      return HomeDashboardData(scope: scope, month: month, today: today,
        expenses: rows.where((r) =>
          (r['date'] as String).compareTo(first) >= 0 &&
          (r['date'] as String).compareTo(last) <= 0).toList(),
        todayExpenses: rows.where((r) => r['date'] == day).toList());
    }
    final db = repo.db;
    final workspace = scope == 'all' ? null : scope;
    final expenses = await joinedExpenses(repo, workspace: workspace, from: first, to: last);
    final todayExpenses = first.compareTo(day) <= 0 && last.compareTo(day) >= 0
        ? expenses.where((r) => r['date'] == day).toList()
        : await joinedExpenses(repo, workspace: workspace, from: day, to: day);
    const walletScope = "(?='all' OR (?='personal' AND w.company_id IS NULL) OR (?='work' AND w.company_id IS NOT NULL))";
    final wallets = await db.rawQuery(
      'SELECT w.*,c.name AS company FROM wallets w LEFT JOIN companies c ON c.id=w.company_id WHERE $walletScope ORDER BY w.sort_order,w.name,w.id',
      [scope, scope, scope]);
    final credits = await db.rawQuery(
      'SELECT w.currency,SUM(f.amount_minor) AS amount_minor FROM wallet_funds f JOIN wallets w ON w.id=f.wallet_id WHERE $walletScope AND substr(f.date,1,10)>=? AND substr(f.date,1,10)<=? GROUP BY w.currency',
      [scope, scope, scope, first, last]);
    final horizon = dashboardDay(DateTime(today.year,today.month,today.day+7));
    final plans = await db.rawQuery(
      'SELECT p.*,w.name AS wallet_name FROM planned_transactions p LEFT JOIN wallets w ON p.wallet_id=w.id WHERE p.enabled=1 AND (? IS NULL OR p.workspace=?) AND p.due_date<=? ORDER BY p.due_date,p.id',
      [workspace,workspace,horizon]);
    final limits = await db.query('daily_limits',
      where:'day=? AND (? IS NULL OR workspace=?)',whereArgs:[day,workspace,workspace]);
    final budgetRows = await db.query('budgets',
      where:'start_date<=? AND end_date>=? AND (? IS NULL OR workspace=?)',
      whereArgs:[day,day,workspace,workspace],orderBy:'end_date,id',limit:2);
    final engine = IntelligenceEngine(repo);
    final budgets = <DashboardBudget>[];
    for (final budget in budgetRows) {
      budgets.add(DashboardBudget(budget, await engine.usage(budget,day)));
    }
    return HomeDashboardData(scope:scope,month:month,today:today,
      expenses:expenses,todayExpenses:todayExpenses,wallets:wallets,credits:credits,
      plans:plans,limits:limits,budgets:budgets,
      monthlyBudget:scope=='all'?null:await MonthlyBudgetService(repo).load(scope,month),
      preferredCurrency:await engine.preference('default_currency')??'USD');
  }

  Map<String,int> get balances {
    final result = <String,int>{};
    for(final w in wallets.where((w)=>w['excluded']==0)){
      final c=w['currency'] as String;
      result.update(c,(n)=>n+(w['balance_minor'] as int),ifAbsent:()=>w['balance_minor'] as int);
    }
    return result;
  }

  List<String> get currencies {
    final codes = <String>{
      ...balances.keys,
      for(final r in [...expenses,...todayExpenses,...credits,...plans,...limits,...wallets])
        if(r['currency'] is String) r['currency'] as String,
    };
    if(codes.isEmpty)codes.add(preferredCurrency);
    final sorted=codes.toList()..sort();
    if(sorted.remove(preferredCurrency))sorted.insert(0,preferredCurrency);
    return sorted;
  }

  String selectCurrency(String? requested) {
    final codes=currencies;
    if(requested!=null&&codes.contains(requested))return requested;
    if(balances.containsKey(preferredCurrency))return preferredCurrency;
    if(balances.isNotEmpty)return balances.keys.first;
    return codes.first;
  }

  int spent(String c)=>_sum(expenses.where((r)=>r['currency']==c),'amount_minor');
  int received(String c)=>_sum(credits.where((r)=>r['currency']==c),'amount_minor');
  int todaySpent(String c)=>_sum(todayExpenses.where((r)=>r['currency']==c),'amount_minor');
  int dueSpending(String c)=>_sum(plans.where((r)=>r['currency']==c&&r['direction']=='spend'&&r['due_date']==dashboardDay(today)),'amount_minor');
  int? allowance(String c){
    // Avoid interpreting one workspace's allowance as a combined limit.
    if(scope=='all')return null;
    final matches=limits.where((r)=>r['currency']==c&&r['workspace']==scope);
    return matches.isEmpty?null:matches.first['amount_minor'] as int;
  }
  int get overdue=>plans.where((r)=>(r['due_date'] as String).compareTo(dashboardDay(today))<0).length;
  int get dueToday=>plans.where((r)=>r['due_date']==dashboardDay(today)).length;

  List<int> dailySpending(String c){
    final days=List<int>.filled(DateTime(month.year,month.month+1,0).day,0);
    for(final r in expenses.where((r)=>r['currency']==c)){
      final date=DateTime.tryParse(r['date'] as String);
      if(date!=null&&date.year==month.year&&date.month==month.month){
        days[date.day-1]+=r['amount_minor'] as int;
      }
    }
    return days;
  }

  String? topCategory(String c){
    final values=<String,int>{};
    for(final r in expenses.where((r)=>r['currency']==c)){
      final category=(r['category'] as String?)??'Other';
      values.update(category,(v)=>v+(r['amount_minor'] as int),ifAbsent:()=>r['amount_minor'] as int);
    }
    if(values.isEmpty)return null;
    return values.entries.reduce((a,b)=>a.value>=b.value?a:b).key;
  }
}

String dashboardAmount(BuildContext context,int amount,{bool hide=false}){
  if(hide)return '••••';
  final value=amount.abs();
  return '${amount<0?'−':''}${MaterialLocalizations.of(context).formatDecimal(value~/100)}.${(value%100).toString().padLeft(2,'0')}';
}

class HomeDashboardOverview extends StatelessWidget {
  final HomeDashboardData data;
  final String currency;
  final bool hidden;
  final ValueChanged<String> onCurrency;
  final VoidCallback onVisibility, onWallets,onExpense,onScan,onTransfer,onPlanner,onAnalytics,onBudgets,onMore,onPrevious,onNext;
  final ValueChanged<DashboardRow> onOpenWallet;
  final VoidCallback? onMonthlyBudget;

  const HomeDashboardOverview({
    super.key,required this.data,required this.currency,required this.hidden,
    required this.onCurrency,required this.onVisibility,required this.onWallets,
    required this.onExpense,required this.onScan,required this.onTransfer,required this.onPlanner,
    required this.onAnalytics,required this.onBudgets,required this.onMore,
    required this.onPrevious,required this.onNext,required this.onOpenWallet,this.onMonthlyBudget,
  });

  String amount(BuildContext context,int minor)=>dashboardAmount(context,minor,hide:hidden);

  @override
  Widget build(BuildContext context){
    final theme=Theme.of(context),cs=theme.colorScheme;
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      _balance(context),
      const SizedBox(height:14),
      _actions(context),
      const SizedBox(height:18),
      _today(context),
      if(onMonthlyBudget!=null)...[const SizedBox(height:14),_monthlyBudget(context)],
      if(data.plans.isNotEmpty)...[const SizedBox(height:14),_upcoming(context)],
      const SizedBox(height:20),
      _month(context),
      if(data.wallets.isNotEmpty)...[const SizedBox(height:18),_wallets(context)],
      if(data.budgets.isNotEmpty)...[
        const SizedBox(height:18),
        _section(context,'Budget watch','Budgets',onBudgets),
        for(final budget in data.budgets)Padding(
          padding:const EdgeInsets.only(top:8),child:_budget(context,budget)),
      ],
      const SizedBox(height:12),
      Wrap(alignment:WrapAlignment.center,spacing:4,children:[
        TextButton.icon(onPressed:onBudgets,icon:Icon(Icons.track_changes,color:cs.primary),label:const Text('Budgets')),
        TextButton.icon(onPressed:onMore,icon:Icon(Icons.grid_view,color:cs.primary),label:const Text('More tools')),
      ]),
    ]);
  }

  Widget _monthlyBudget(BuildContext context){
    final b=data.monthlyBudget,cs=Theme.of(context).colorScheme,t=Theme.of(context).textTheme;
    final value=b?.total;
    final sameMonth=b!=null&&budgetMonth(b.month)==budgetMonth(data.today);
    return _panel(context,child:InkWell(onTap:onMonthlyBudget,borderRadius:BorderRadius.circular(20),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Icon(Icons.calendar_month,color:cs.primary),const SizedBox(width:8),Expanded(child:Text('Monthly budget',style:t.titleMedium?.copyWith(fontWeight:FontWeight.bold))),const Icon(Icons.chevron_right)]),
      const SizedBox(height:8),
      if(b==null)Text(data.scope=='all'?'Open a personal or work budget.':'Set category limits and workdays for this month.'),
      if(b!=null&&value!=null)...[
        Text('${b.currency} ${amount(context,value.remaining)} remaining',style:t.titleLarge?.copyWith(fontWeight:FontWeight.bold,color:value.remaining<0?cs.error:cs.primary)),
        const SizedBox(height:6),
        LinearProgressIndicator(value:value.limit>0?(value.spent/value.limit).clamp(0,1).toDouble():0,color:value.spent>value.limit?cs.error:cs.primary),
        const SizedBox(height:6),Text('Recorded ${amount(context,value.spent)} / ${amount(context,value.limit)} · ${b.currency}'),
        if(sameMonth)Text('Today: ${b.currency} ${amount(context,b.day(data.today).remaining)} left · Week: ${amount(context,b.weekAmounts(data.today).remaining)} left',style:t.bodySmall),
        if(!value.complete)Text('Some amounts lack exchange rates.',style:t.bodySmall?.copyWith(color:cs.error)),
      ],
    ])));
  }

  Widget _balance(BuildContext context){
    final balances=data.balances;
    final scope=switch(data.scope){'work'=>'Company wallets','personal'=>'Personal / unassigned wallets',_=>'All included wallets'};
    final others=balances.entries.where((e)=>e.key!=currency).toList();
    const ink=Color(0xfff8f6ff);
    return Container(
      clipBehavior:Clip.antiAlias,
      decoration:BoxDecoration(
        borderRadius:BorderRadius.circular(26),
        gradient:const LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,
          colors:[Color(0xff4832ac),Color(0xff30216d),Color(0xff17163b)]),
        border:Border.all(color:const Color(0xffaa98ff).withOpacity(.32)),
      ),
      child:Stack(children:[
        const Positioned.fill(child:IgnorePointer(child:CustomPaint(painter:_BalanceArt()))),
        Padding(padding:const EdgeInsets.fromLTRB(17,12,17,15),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Row(children:[
            Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              const Text('Wallet balance',style:TextStyle(color:ink,fontWeight:FontWeight.w600,fontSize:13)),
              Text(scope,style:const TextStyle(color:Color(0xffd0c8f2),fontSize:11),maxLines:2),
            ])),
            IconButton(tooltip:hidden?'Show financial amounts':'Hide financial amounts',
              visualDensity:VisualDensity.compact,onPressed:onVisibility,icon:Icon(hidden?Icons.visibility_off_outlined:Icons.visibility_outlined,color:ink,size:19)),
            PopupMenuButton<String>(
              tooltip:'Choose dashboard currency',
              onSelected:onCurrency,
              itemBuilder:(_)=>[for(final code in data.currencies)CheckedPopupMenuItem(value:code,checked:code==currency,child:Text(code))],
              child:Container(padding:const EdgeInsets.symmetric(horizontal:10,vertical:7),
                decoration:BoxDecoration(color:Colors.white.withOpacity(.14),borderRadius:BorderRadius.circular(14)),
                child:Row(mainAxisSize:MainAxisSize.min,children:[Text(currency,style:const TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.bold)),const Icon(Icons.keyboard_arrow_down,color:ink,size:16)])),
            ),
          ]),
          const SizedBox(height:9),
          if(balances.containsKey(currency))
            SizedBox(width:double.infinity,child:FittedBox(fit:BoxFit.scaleDown,alignment:Alignment.centerLeft,
              child:Text(amount(context,balances[currency]!),style:const TextStyle(color:ink,fontSize:37,fontWeight:FontWeight.w800,letterSpacing:-1.1,height:1.04))))
          else
            const Text('No included balance',style:TextStyle(color:ink,fontSize:22,fontWeight:FontWeight.w700)),
          if(others.isNotEmpty)...[
            const SizedBox(height:11),
            Wrap(spacing:7,runSpacing:6,children:[
              for(final entry in others.take(2))InkWell(onTap:()=>onCurrency(entry.key),borderRadius:BorderRadius.circular(12),
                child:Container(padding:const EdgeInsets.symmetric(horizontal:9,vertical:6),decoration:BoxDecoration(
                  color:Colors.white.withOpacity(.10),borderRadius:BorderRadius.circular(12)),
                  child:Text('${entry.key}  ${amount(context,entry.value)}',style:const TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w600)))),
              if(others.length>2)Text('+${others.length-2} currencies',style:const TextStyle(color:Color(0xffded8ff),fontSize:12)),
            ]),
          ],
          const SizedBox(height:6),
          Row(children:[
            Icon(Icons.account_balance_wallet_outlined,size:16,color:ink.withOpacity(.75)),
            const SizedBox(width:6),
            Expanded(child:Text('${data.wallets.where((w)=>w['excluded']==0).length} included wallets',style:const TextStyle(color:Color(0xffd0c8f2),fontSize:12))),
            TextButton(onPressed:onWallets,style:TextButton.styleFrom(foregroundColor:ink,visualDensity:VisualDensity.compact,padding:const EdgeInsets.symmetric(horizontal:7)),child:const Row(mainAxisSize:MainAxisSize.min,children:[Text('Wallets'),Icon(Icons.arrow_forward_rounded,size:15)]))
          ]),
        ])),
      ]),
    );
  }

  Widget _actions(BuildContext context){
    final cs=Theme.of(context).colorScheme;
    final actions=<(IconData,String,Color,VoidCallback)>[
      (Icons.add_rounded,'Expense',cs.primary,onExpense),
      (Icons.document_scanner_outlined,'Scan',cs.secondary,onScan),
      (Icons.swap_horiz_rounded,'Transfer',const Color(0xff4294e9),onTransfer),
      (Icons.calendar_today_outlined,'Plan',const Color(0xffd18c39),onPlanner),
    ];
    return LayoutBuilder(builder:(context,box){
      final large=MediaQuery.textScalerOf(context).scale(12)>17;
      final cols=box.maxWidth<270||large?2:4;
      final width=(box.maxWidth-(cols-1)*8)/cols;
      return Wrap(spacing:8,runSpacing:8,children:[
        for(final action in actions)SizedBox(width:width,child:Material(
          color:cs.surface,borderRadius:BorderRadius.circular(17),child:InkWell(
            onTap:action.$4,borderRadius:BorderRadius.circular(17),
            child:Padding(padding:const EdgeInsets.symmetric(horizontal:4,vertical:9),child:Column(children:[
              Container(width:34,height:34,decoration:BoxDecoration(color:action.$3.withOpacity(.16),borderRadius:BorderRadius.circular(12)),
                child:Icon(action.$1,color:action.$3,size:22)),
              const SizedBox(height:6),
              Text(action.$2,textAlign:TextAlign.center,style:Theme.of(context).textTheme.labelMedium?.copyWith(fontWeight:FontWeight.w600),maxLines:2,overflow:TextOverflow.ellipsis),
            ])),
          ))),
      ]);
    });
  }

  Widget _today(BuildContext context){
    final cs=Theme.of(context).colorScheme,t=Theme.of(context).textTheme;
    final spent=data.todaySpent(currency),pending=data.dueSpending(currency),limit=data.allowance(currency);
    final remaining=limit==null?null:limit-spent-pending;
    final alert=remaining!=null&&remaining<0;
    final progress=limit==null||limit==0?0.0:((spent+pending)/limit).clamp(0,1).toDouble();
    return _panel(context,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[
        _iconTile(context,Icons.today_rounded,cs.secondary),
        const SizedBox(width:10),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('Today',style:t.titleMedium?.copyWith(fontWeight:FontWeight.w700)),
          Text(MaterialLocalizations.of(context).formatMediumDate(data.today),style:t.bodySmall?.copyWith(color:cs.onSurfaceVariant)),
        ])),
        IconButton(onPressed:onPlanner,tooltip:'Open daily planner',icon:const Icon(Icons.chevron_right_rounded)),
      ]),
      const SizedBox(height:12),
      Text(limit==null?'Spent today':remaining!<0?'Over daily plan':'Remaining after today’s plans',style:t.bodySmall?.copyWith(color:cs.onSurfaceVariant)),
      const SizedBox(height:3),
      Row(crossAxisAlignment:CrossAxisAlignment.end,children:[
        Expanded(child:Text('$currency ${amount(context,remaining==null?spent:remaining.abs())}',style:t.headlineSmall?.copyWith(color:alert?cs.error:cs.secondary,fontWeight:FontWeight.w800))),
        if(limit==null)TextButton(onPressed:onPlanner,child:Text(data.scope=='all'?'Planner':'Set limit')),
      ]),
      if(limit!=null&&!hidden)...[
        const SizedBox(height:10),
        ClipRRect(borderRadius:BorderRadius.circular(8),child:LinearProgressIndicator(value:limit==0?(spent+pending>0?1:0):progress,minHeight:7,color:alert?cs.error:cs.secondary,backgroundColor:cs.surfaceContainerHighest)),
        const SizedBox(height:8),
      ],
      Wrap(spacing:12,runSpacing:4,children:[
        if(limit!=null)Text('Limit ${amount(context,limit)}',style:t.bodySmall),
        if(limit!=null)Text('Spent ${amount(context,spent)}',style:t.bodySmall),
        Text('Planned today ${amount(context,pending)}',style:t.bodySmall?.copyWith(color:cs.onSurfaceVariant)),
      ]),
      if(data.scope=='all')Padding(padding:const EdgeInsets.only(top:5),child:Text('Daily limits are set per workspace.',style:t.bodySmall?.copyWith(color:cs.onSurfaceVariant))),
    ]));
  }

  Widget _upcoming(BuildContext context){
    final cs=Theme.of(context).colorScheme,t=Theme.of(context).textTheme;
    final overdue=data.overdue;
    final first=data.plans.first;
    final due=first['due_date'] as String;
    final today=dashboardDay(data.today);
    return _panel(context,child:InkWell(onTap:onPlanner,borderRadius:BorderRadius.circular(20),child:Row(children:[
      _iconTile(context,overdue>0?Icons.warning_amber_rounded:Icons.event_available_outlined,overdue>0?cs.error:cs.primary),
      const SizedBox(width:11),
      Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(overdue>0?'$overdue overdue · ${data.dueToday} due today':'${data.plans.length} upcoming',style:t.titleSmall?.copyWith(fontWeight:FontWeight.w700,color:overdue>0?cs.error:null)),
        const SizedBox(height:4),
        Text('${first['name']} · ${due==today?'Today':due}',style:t.bodySmall?.copyWith(color:cs.onSurfaceVariant),maxLines:2,overflow:TextOverflow.ellipsis),
      ])),
      const SizedBox(width:8),
      Flexible(child:Column(crossAxisAlignment:CrossAxisAlignment.end,children:[
        Text('${first['currency']} ${amount(context,first['amount_minor'] as int)}',style:t.labelLarge?.copyWith(fontWeight:FontWeight.bold),textAlign:TextAlign.end),
        Text(first['direction']=='receive'?'Expected receipt':'Payment',style:t.labelSmall?.copyWith(color:cs.onSurfaceVariant),textAlign:TextAlign.end),
      ])),
      const Icon(Icons.chevron_right_rounded,size:18),
    ])));
  }

  Widget _month(BuildContext context){
    final cs=Theme.of(context).colorScheme,t=Theme.of(context).textTheme;
    final days=data.dailySpending(currency),spent=data.spent(currency);
    final top=data.topCategory(currency);
    return _panel(context,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[
        Expanded(child:Text('Monthly cash flow',style:t.titleMedium?.copyWith(fontWeight:FontWeight.w700))),
        IconButton(onPressed:onAnalytics,tooltip:'Open analytics',icon:Icon(Icons.insights_rounded,color:cs.primary)),
      ]),
      Row(children:[
        IconButton(onPressed:onPrevious,tooltip:'Previous month',visualDensity:VisualDensity.compact,icon:const Icon(Icons.chevron_left_rounded)),
        Expanded(child:Text(MaterialLocalizations.of(context).formatMonthYear(data.month),textAlign:TextAlign.center,style:t.titleSmall)),
        IconButton(onPressed:onNext,tooltip:'Next month',visualDensity:VisualDensity.compact,icon:const Icon(Icons.chevron_right_rounded)),
      ]),
      const SizedBox(height:8),
      Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Expanded(child:_metric(context,'Expenses',spent,Icons.arrow_upward_rounded,cs.error)),
        const SizedBox(width:10),
        Expanded(child:_metric(context,'Wallet credits',data.received(currency),Icons.arrow_downward_rounded,cs.secondary)),
      ]),
      const SizedBox(height:17),
      Text('Daily spending · $currency',style:t.labelMedium?.copyWith(color:cs.onSurfaceVariant)),
      const SizedBox(height:10),
      if(hidden)const SizedBox(height:62,child:Center(child:Text('Chart hidden')))
      else if(spent==0)const SizedBox(height:62,child:Center(child:Text('No recorded spending')))
      else Semantics(label:'Daily expense chart in $currency. Total ${amount(context,spent)}.',child:RepaintBoundary(
        child:SizedBox(height:66,width:double.infinity,child:CustomPaint(painter:_DayBars(days,cs.primary,cs.surfaceContainerHighest,data.month.year==data.today.year&&data.month.month==data.today.month?data.today.day:0))))),
      if(!hidden&&spent>0)...[
        const SizedBox(height:4),
        Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[
          for(final day in [1,8,15,22,days.length])Text('$day',style:t.labelSmall?.copyWith(color:cs.onSurfaceVariant)),
        ]),
      ],
      if(top!=null&&!hidden)Padding(padding:const EdgeInsets.only(top:12),child:Row(children:[
        Icon(Icons.donut_large_rounded,size:17,color:cs.primary),
        const SizedBox(width:7),
        Expanded(child:Text('Top category: $top',style:t.bodySmall?.copyWith(color:cs.onSurfaceVariant),maxLines:2)),
        TextButton(onPressed:onAnalytics,child:const Text('Breakdown'))
      ])),
    ]));
  }

  Widget _metric(BuildContext context,String title,int value,IconData icon,Color tone){
    final t=Theme.of(context).textTheme;
    return Container(padding:const EdgeInsets.all(11),decoration:BoxDecoration(color:tone.withOpacity(.10),borderRadius:BorderRadius.circular(16)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Icon(icon,color:tone,size:16),const SizedBox(width:5),Expanded(child:Text(title,style:t.labelSmall?.copyWith(fontWeight:FontWeight.w600)))]),
      const SizedBox(height:7),
      Text(currency,style:t.labelSmall?.copyWith(color:tone)),
      const SizedBox(height:2),
      FittedBox(fit:BoxFit.scaleDown,alignment:Alignment.centerLeft,child:Text(amount(context,value),style:TextStyle(fontWeight:FontWeight.w800,fontSize:20,color:tone))),
    ]));
  }

  Widget _wallets(BuildContext context){
    final t=Theme.of(context).textTheme;
    final items=[...data.wallets.where((w)=>w['currency']==currency),...data.wallets.where((w)=>w['currency']!=currency)];
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      _section(context,'Your wallets','View all',onWallets),
      const SizedBox(height:7),
      for(final wallet in items.take(2))Padding(padding:const EdgeInsets.only(bottom:7),child:_panel(context,padding:const EdgeInsets.symmetric(horizontal:12,vertical:8),child:InkWell(onTap:()=>onOpenWallet(wallet),borderRadius:BorderRadius.circular(18),child:Row(children:[
        Container(width:37,height:37,decoration:BoxDecoration(
          gradient:LinearGradient(colors:[Color(wallet['color'] as int? ?? 0xff4832ac),Color.lerp(Color(wallet['color'] as int? ?? 0xff4832ac),Colors.black,.38)!]),
          borderRadius:BorderRadius.circular(12)),child:const Icon(Icons.wallet_outlined,size:20,color:Colors.white)),
        const SizedBox(width:10),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('${wallet['name']}',style:t.titleSmall?.copyWith(fontWeight:FontWeight.w700),maxLines:1,overflow:TextOverflow.ellipsis),
          Text(wallet['excluded']==1?'Excluded from balance':'${wallet['company']??'Personal / unassigned'}',style:t.bodySmall,maxLines:1,overflow:TextOverflow.ellipsis),
        ])),
        const SizedBox(width:8),
        Flexible(child:Text('${wallet['currency']} ${amount(context,wallet['balance_minor'] as int)}',style:t.labelLarge?.copyWith(fontWeight:FontWeight.bold),textAlign:TextAlign.end)),
        const SizedBox(width:4),const Icon(Icons.chevron_right_rounded,size:18),
      ])))),
    ]);
  }
  Widget _budget(BuildContext context,DashboardBudget budget){
    final cs=Theme.of(context).colorScheme,t=Theme.of(context).textTheme;
    final limit=(budget.row['amount_minor'] as int)/100;
    final used=budget.usage.spent,ratio=limit>0?(used/limit).clamp(0,1).toDouble():0.0;
    final tone=used>=limit?cs.error:cs.primary;
    return _panel(context,child:InkWell(onTap:onBudgets,borderRadius:BorderRadius.circular(20),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Expanded(child:Text('${budget.row['name']}',style:t.titleSmall?.copyWith(fontWeight:FontWeight.bold))),if(!hidden)Text('${(used/limit*100).round()}%',style:t.labelLarge?.copyWith(color:tone))]),
      if(!hidden)...[
        const SizedBox(height:9),ClipRRect(borderRadius:BorderRadius.circular(5),child:LinearProgressIndicator(value:ratio,minHeight:6,color:tone,backgroundColor:cs.surfaceContainerHighest)),
        const SizedBox(height:7),Text('${budget.row['currency']} ${amount(context,(used*100).round())} / ${amount(context,budget.row['amount_minor'] as int)}',style:t.bodySmall),
      ],
      if(budget.usage.missing>0)Text('${budget.usage.missing} expenses missing exchange rates',style:t.bodySmall?.copyWith(color:cs.error)),
    ])));
  }
  Widget _section(BuildContext context,String title,String action,VoidCallback onTap)=>Row(children:[
    Expanded(child:Text(title,style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.w800))),
    TextButton(onPressed:onTap,child:Text(action)),
  ]);
  Widget _iconTile(BuildContext context,IconData icon,Color tone)=>Container(width:40,height:40,decoration:BoxDecoration(color:tone.withOpacity(.13),borderRadius:BorderRadius.circular(13)),child:Icon(icon,color:tone,size:22));
  Widget _panel(BuildContext context,{required Widget child,EdgeInsets padding=const EdgeInsets.all(15)}){
    final cs=Theme.of(context).colorScheme;
    return Material(color:cs.surface,borderRadius:BorderRadius.circular(22),child:Container(
      decoration:BoxDecoration(borderRadius:BorderRadius.circular(22),border:Border.all(color:cs.outlineVariant.withOpacity(.42))),
      padding:padding,child:child));
  }
}

class _BalanceArt extends CustomPainter {
  const _BalanceArt();
  @override void paint(Canvas canvas,Size size){
    final center=Offset(size.width*.94,size.height*.17);
    final paint=Paint()..color=Colors.white.withOpacity(.065)..style=PaintingStyle.stroke..strokeWidth=1.5;
    for(final radius in [43.0,66.0,91.0,118.0])canvas.drawCircle(center,radius,paint);
    canvas.drawCircle(Offset(size.width*.83,size.height*.64),3,Paint()..color=const Color(0xffb39dff).withOpacity(.48));
  }
  @override bool shouldRepaint(covariant _BalanceArt oldDelegate)=>false;
}

class _DayBars extends CustomPainter {
  final List<int> days;final Color color,track;final int today;
  _DayBars(this.days,this.color,this.track,this.today);
  @override void paint(Canvas canvas,Size size){
    if(days.isEmpty||size.isEmpty)return;
    final max=days.fold<int>(0,math.max);if(max<=0)return;
    final step=size.width/days.length;
    final width=math.max(1.0,step*.63);
    for(var i=0;i<days.length;i++){
      final height=days[i]==0?2.0:math.max(3.0,days[i]/max*size.height);
      final rect=Rect.fromLTWH(i*step+(step-width)/2,size.height-height,width,height);
      canvas.drawRRect(RRect.fromRectAndRadius(rect,Radius.circular(math.min(3.0,width/2))),
        Paint()..color=days[i]==0?track:(i+1==today?color:color.withOpacity(.66)));
    }
  }
  @override bool shouldRepaint(covariant _DayBars oldDelegate)=>oldDelegate.days!=days||oldDelegate.color!=color||oldDelegate.today!=today||oldDelegate.track!=track;
}
