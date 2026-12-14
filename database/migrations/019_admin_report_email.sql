drop function if exists public.get_admin_report_emails();

create or replace function public.get_admin_report_emails()
returns table (admin_id uuid, email text)
language sql security definer
set search_path to 'pg_catalog', 'public'
as $$
  select u.id as admin_id, public._get_verified_report_email(u.id) as email
    from public.users u
   where u.role::text = 'admin'
     and public._get_verified_report_email(u.id) is not null;
$$;
revoke all on function public.get_admin_report_emails() from public;
grant execute on function public.get_admin_report_emails() to demandly_api;
