alter function public.customer_cancel_service_request(uuid) security invoker;
alter function public.customer_update_service_request(uuid,text,text,numeric,numeric) security invoker;