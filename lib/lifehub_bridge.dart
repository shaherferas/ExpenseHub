import 'dart:convert';

List<Map<String,dynamic>> rows(dynamic value) {
  if(value is! List || value.length>100000) throw const FormatException('Invalid financial records');
  return value.map((r)=>Map<String,dynamic>.from(r as Map)).toList();
}
String dateOnly(dynamic value) {
  final s=value as String;
  if(s.length<10 || DateTime.tryParse(s)==null) throw const FormatException('Invalid financial date');
  return s.substring(0,10);
}
String _currency(dynamic value) {
  final s=value as String;
  if(!RegExp(r'^[A-Z]{3}$').hasMatch(s)) throw const FormatException('Invalid currency');
  return s;
}
int _minor(dynamic value) {
  if(value is! int || value.abs()>9000000000000000) throw const FormatException('Invalid financial amount');
  return value;
}

Map<String,Object?> buildLifeHubSnapshot(Map<String,List<Map<String,Object?>>> tables,String scope,String created) {
    if(!['all','personal','work'].contains(scope))throw const FormatException('Invalid workspace');
    List<Map<String,dynamic>> table(String name)=>rows(tables[name]??[]);
    bool accepts(dynamic workspace)=>scope=='all'||scope==workspace;
    final expenses=table('expenses').where((r)=>accepts(r['workspace']) && r['owner_id']=='local').toList();
    final selectedWallets=table('wallets').where((r)=>accepts(r['company_id']==null?'personal':'work')).toList();
    final ids=selectedWallets.map((w)=>w['id']).toSet();
    final walletById={for(final w in selectedWallets)w['id']:w};
    final pocket={for(final p in table('pocket_money').where((p)=>p['enabled']==1))p['wallet_id']:p['threshold_minor']};
    final groups=<String,Map<String,dynamic>>{};
    final projects=<String>{};
    for(final e in expenses){
      final month=dateOnly(e['date']).substring(0,7),currency=_currency(e['currency']),project=(e['project'] as String?)??'',category=(e['category'] as String?)??'Other';
      if(project.isNotEmpty)projects.add(project);
      final key=jsonEncode([month,currency,project,category,e['workspace']]);
      final row=groups.putIfAbsent(key,()=>{'month':month,'currency':currency,'project':project,'category':category,'workspace':e['workspace'],'amount_minor':0,'count':0});
      row['amount_minor']=(row['amount_minor'] as int)+_minor(e['amount_minor']);
      row['count']=(row['count'] as int)+1;
    }
    final budgets=<Map<String,dynamic>>[];
    for(final b in table('budgets').where((r)=>accepts(r['workspace']))){
      final project=(b['project'] as String?)??'',currency=_currency(b['currency']),start=dateOnly(b['start_date']),end=dateOnly(b['end_date']);
      if(project.isNotEmpty)projects.add(project);
      final spent=expenses.where((e)=>e['workspace']==b['workspace']&&e['currency']==currency&&(project.isEmpty||e['project']==project)&&dateOnly(e['date']).compareTo(start)>=0&&dateOnly(e['date']).compareTo(end)<=0)
        .fold<int>(0,(sum,e)=>sum+_minor(e['amount_minor']));
      budgets.add({'name':b['name'],'currency':currency,'amount_minor':_minor(b['amount_minor']),
        'spent_minor':spent,'project':project,'workspace':b['workspace'],'start_date':start,'end_date':end});
    }
    final linkedProjects=table('projects').where((p)=>p['lifehub_id']!=null&&accepts(p['lifehub_scope']??(p['company_id']==null?'personal':'work'))).toList();
    final projectLinks=[for(final p in linkedProjects){'id':p['lifehub_id'],'name':p['name'],'title':p['lifehub_title']??p['name'],'scope':p['lifehub_scope']??(p['company_id']==null?'personal':'work'),'status':p['lifehub_status']??0}];
    projects.addAll(linkedProjects.map((p)=>p['name'] as String));
    final projectByName={for(final p in projectLinks)p['name']:p};
    final projectReserves=<String,Map<String,Object?>>{};
    final savingTotals=<String,int>{};
    for(final s in table('savings').where((s)=>ids.contains(s['wallet_id']))){
      final c=_currency(walletById[s['wallet_id']]!['currency']);
      savingTotals.update(c,(n)=>n+_minor(s['amount_minor']),ifAbsent:()=>_minor(s['amount_minor']));
      final p=projectByName[s['project']];
      if(p!=null&&p['scope']==(walletById[s['wallet_id']]!['company_id']==null?'personal':'work')){
        final key=jsonEncode([p['id'],c]);
        final r=projectReserves.putIfAbsent(key,()=>{'id':p['id'],'project':p['name'],'currency':c,'amount_minor':0});
        r['amount_minor']=(r['amount_minor'] as int)+_minor(s['amount_minor']);
      }
    }
    final wallets=[for(final w in selectedWallets) {'name':w['name'],'currency':_currency(w['currency']),
      'amount_minor':_minor(w['balance_minor']),'threshold_minor':pocket[w['id']]}];
    final upcoming=[for(final p in table('planned_transactions').where((p)=>p['enabled']==1&&accepts(p['workspace'])))
      {'name':p['name'],'currency':_currency(p['currency']),'amount_minor':_minor(p['amount_minor']),
       'direction':p['direction'],'due_date':dateOnly(p['due_date']),'recurrence':p['recurrence']}];
    final result={'format':'ExpenseHub.finance','version':1,'created':created,'scope':scope,
      'spending':groups.values.toList(),'wallets':wallets,'budgets':budgets,
      'savings':[for(final s in savingTotals.entries){'currency':s.key,'amount_minor':s.value}],
      'upcoming':upcoming,'project_links':projectLinks,'project_savings':projectReserves.values.toList(),'projects':projects.toList()..sort()};
    return result;
  }

