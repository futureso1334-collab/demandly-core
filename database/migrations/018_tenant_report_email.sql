create or replace function public._get_verified_report_email(p_user_id uuid)
returns text language sql security definer
set search_path to 'pg_catalog', 'public', 'auth'
as $$
  select nullif(btrim(u.email), '')
    from auth.users u
   where u.id = p_user_id and u.email is not null
     and u.email_confirmed_at is not null and u.deleted_at is null
   limit 1;
$$;
revoke all on function public._get_verified_report_email(uuid) from public;

create or replace function public.get_brand_report_email(p_brand_id uuid)
returns text language sql security definer
set search_path to 'pg_catalog', 'public'
as $$
  select public._get_verified_report_email(b.user_id) from public.brands b where b.id = p_brand_id limit 1;
$$;
revoke all on function public.get_brand_report_email(uuid) from public;
grant execute on function public.get_brand_report_email(uuid) to demandly_api;

create or replace function public.get_retailer_report_email(p_retailer_id uuid)
returns text language sql security definer
set search_path to 'pg_catalog', 'public'
as $$
  select public._get_verified_report_email(r.user_id) from public.retailers r where r.id = p_retailer_id limit 1;
$$;
revoke all on function public.get_retailer_report_email(uuid) from public;
grant execute on function public.get_retailer_report_email(uuid) to demandly_api;

create or replace function public.get_user_report_email(p_user_id uuid)
returns text language sql security definer
set search_path to 'pg_catalog', 'public'
as $$
  select public._get_verified_report_email(u.id) from public.users u
   where u.id = p_user_id and u.role::text = 'admin' limit 1;
$$;
revoke all on function public.get_user_report_email(uuid) from public;
grant execute on function public.get_user_report_email(uuid) to demandly_api;
