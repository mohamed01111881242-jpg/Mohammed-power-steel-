
do $$
declare r record; v_def text;
begin
  for r in
    select p.oid
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname in ('create_support_case','support_transfer_case','support_escalate_overdue_cases')
  loop
    v_def:=pg_get_functiondef(r.oid);
    v_def:=replace(v_def,'''support_case'',''تذكرة دعم جديدة تم إسنادها إليك''','''system'',''تذكرة دعم جديدة تم إسنادها إليك''');
    v_def:=replace(v_def,'''support_case'',''تم تحويل تذكرة دعم إليك''','''system'',''تم تحويل تذكرة دعم إليك''');
    v_def:=replace(v_def,'''support_case'',''تذكرة دعم تجاوزت وقت الاستجابة''','''system'',''تذكرة دعم تجاوزت وقت الاستجابة''');
    execute v_def;
  end loop;
end $$;
