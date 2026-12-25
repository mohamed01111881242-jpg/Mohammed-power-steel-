-- Count both resolved and closed cases in the support resolution-time metric.
do $$
declare v_def text;
begin
 select pg_get_functiondef('public.support_get_quality_metrics(timestamptz)'::regprocedure) into v_def;
 v_def:=replace(v_def,'(c.resolved_at-c.created_at)','(coalesce(c.resolved_at,c.closed_at)-c.created_at)');
 execute v_def;
end $$;
