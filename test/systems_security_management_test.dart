import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/lgu_admin/systems/security_management_page.dart';

void main(){
  testWidgets('records and investigates an incident with a reason', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200,1000));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    final calls=<String>[];
    Map<String,dynamic>? incident;
    Map<String,dynamic>? transition;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:SecurityManagementPage(
      callRpc:(name,params)async{
        calls.add(name);
        switch(name){
          case 'kaisa_systems_incident_create':
            incident={
              'id':'fixture-id','title':params['p_title'],'description':params['p_description'],
              'category':params['p_category'],'severity':params['p_severity'],
              'status':'open','version':1,'created_at':'2026-12-16T00:00:00Z',
              'updated_at':'2026-12-16T00:00:00Z',
            };
            return 'fixture-id';
          case 'kaisa_systems_incident_transition':
            transition=Map<String,dynamic>.from(params);
            incident!['status']=params['p_status'];
            incident!['version']=2;
            incident!['latest_reason']=params['p_reason'];
            return null;
          case 'kaisa_systems_incident_list':
            return {
              'summary':{'open':incident?['status']=='open'?1:0,
                'investigating':incident?['status']=='investigating'?1:0,
                'critical_active':0,'resolved':0,'dismissed':0},
              'total':incident==null?0:1,'rows':[if(incident!=null)incident!],
            };
          default: throw StateError('Unexpected RPC');
        }
      },
    ))));
    await tester.pumpAndSettle();
    expect(find.text('No recorded incidents match these filters.'),findsOneWidget);
    await tester.tap(find.text('Record incident'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save incident'));
    await tester.pumpAndSettle();
    expect(find.text('Enter at least 5 characters.'),findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(0),'Test incident');
    await tester.enterText(find.byType(TextFormField).at(1),'Test incident description only.');
    await tester.tap(find.text('Save incident'));
    await tester.pumpAndSettle();
    expect(calls,contains('kaisa_systems_incident_create'));
    expect(find.text('Test incident'),findsOneWidget);
    await tester.tap(find.text('Test incident'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Start investigation'));
    await tester.tap(find.text('Start investigation'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField),'Reviewing recorded evidence.');
    await tester.tap(find.text('Confirm status change'));
    await tester.pumpAndSettle();
    expect(transition?['p_status'],'investigating');
    expect(transition?['p_expected_version'],1);
    expect(transition?['p_reason'],'Reviewing recorded evidence.');
  });

  testWidgets('denied read disables incident creation', (tester)async{
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:SecurityManagementPage(
      callRpc:(_,_)async=>throw StateError('Denied'),
    ))));
    await tester.pumpAndSettle();
    expect(find.text('Unable to load incidents. Check your Systems access and connection.'),findsOneWidget);
    final button=tester.widget<FilledButton>(find.ancestor(
      of:find.text('Record incident'),matching:find.byWidgetPredicate((w)=>w is FilledButton)));
    expect(button.onPressed,isNull);
  });
}
