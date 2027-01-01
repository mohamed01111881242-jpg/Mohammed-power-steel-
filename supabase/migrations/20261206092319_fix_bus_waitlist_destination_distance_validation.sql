
do $migration$
declare v_def text;
begin
 v_def:=pg_get_functiondef('public.bus_join_waitlist(uuid,integer,double precision,double precision,text,double precision,double precision,text)'::regprocedure);
 if position('p_dropoff_lng-pickup_lng' in v_def)=0 then
  raise exception 'Expected waitlist distance expression was not found';
 end if;
 v_def:=replace(v_def,'p_dropoff_lng-pickup_lng','p_dropoff_lng-p_pickup_lng');
 execute v_def;
end
$migration$;
