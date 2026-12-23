-- Prevent anonymous execution of the privileged restaurant request-creation RPC.
revoke all on function public.create_external_delivery_request(
 uuid,text,text,text,double precision,double precision,timestamptz,text,text,text,double precision,double precision,text,text
) from public,anon;
grant execute on function public.create_external_delivery_request(
 uuid,text,text,text,double precision,double precision,timestamptz,text,text,text,double precision,double precision,text,text
) to authenticated;