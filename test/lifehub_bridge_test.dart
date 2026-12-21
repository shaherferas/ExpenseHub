import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:expensehub/lifehub_bridge.dart';
void main(){
 test('scope, currency, budget and private-field projection',(){
  final data=buildLifeHubSnapshot({
   'expenses':[
    {'owner_id':'local','workspace':'personal','currency':'USD','amount_minor':900,'date':'2026-12-01','project':'Trip','category':'Food','description':'secret'},
    {'owner_id':'local','workspace':'personal','currency':'EUR','amount_minor':300,'date':'2026-12-03','project':'Trip','category':'Food'},
    {'owner_id':'local','workspace':'work','currency':'USD','amount_minor':999,'date':'2026-12-03','project':'Trip','category':'Work'}],
   'wallets':[{'id':1,'name':'Personal','currency':'USD','balance_minor':50,'company_id':null},{'id':2,'name':'Work','currency':'USD','balance_minor':100,'company_id':1}],
   'pocket_money':[{'wallet_id':1,'threshold_minor':100,'enabled':1}],
   'budgets':[{'name':'Trip','workspace':'personal','currency':'USD','amount_minor':1000,'start_date':'2026-12-01','end_date':'2026-12-31','project':'Trip'}],
   'savings':[{'wallet_id':1,'amount_minor':25}],
  },'personal','2026-12-21T00:00:00Z');
  expect(data['format'],'ExpenseHub.finance');
  expect(data['scope'],'personal');
  expect(data['spending'],hasLength(2));
  expect((data['budgets'] as List).single['spent_minor'],900);
  expect(data['wallets'],hasLength(1));
  expect(jsonEncode(data),isNot(contains('secret')));
  expect((data['wallets'] as List).single['threshold_minor'],100);
 });
}
