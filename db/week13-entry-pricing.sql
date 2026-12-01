begin;
alter table public.cts_weeks
  add column if not exists weekly_entry_fee_cents integer,
  add column if not exists weekly_pot_contribution_cents integer;

update public.cts_weeks
set weekly_entry_fee_cents = 500, weekly_pot_contribution_cents = 400
where season = 2026 and week = 13;

create or replace function public.cts_register_week13(
  p_team text, p_email text, p_straight boolean, p_spread boolean, p_request uuid
) returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  target_week uuid;
  fee_cents integer;
  pool_cents integer;
  contest_count integer := p_straight::integer + p_spread::integer;
  clean_team text := btrim(p_team);
  clean_email text := lower(btrim(p_email));
  entry_id uuid;
  conflict_name text;
begin
  if clean_team is null or length(clean_team) not between 2 and 50 or clean_team ~ '[[:cntrl:]]'
     or clean_email is null or length(clean_email) > 254 or clean_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
     or p_straight is null or p_spread is null or not (p_straight or p_spread) or p_request is null then
    return jsonb_build_object('status', 'invalid');
  end if;
  select w.id, w.weekly_entry_fee_cents, w.weekly_pot_contribution_cents into target_week, fee_cents, pool_cents from public.cts_weeks w
  where w.season = 2026 and w.week = 13 and w.status in ('open','in_progress')
    and exists (select from public.cts_games g where g.week_id = w.id and g.kickoff_at > statement_timestamp());
  if target_week is null then return jsonb_build_object('status', 'closed'); end if;

  -- A retry of exactly the same signed-up details gets the same receipt without reading private entries.
  entry_id := left(encode(sha256(convert_to(jsonb_build_array(
    p_request, target_week, clean_team, clean_email, p_straight, p_spread
  )::text, 'UTF8')), 'hex'),32)::uuid;
  begin
    insert into public.cts_public_entries (id, week_id, display_name, email, weekly_straight_up, weekly_ats)
    values (entry_id, target_week, clean_team, clean_email, p_straight, p_spread);
  exception when unique_violation then
    get stacked diagnostics conflict_name = CONSTRAINT_NAME;
    if conflict_name = 'cts_public_entries_week_email' then
      return jsonb_build_object('status', 'already_registered');
    elsif conflict_name <> 'cts_public_entries_pkey' then
      raise;
    end if;
  end;
  return jsonb_build_object('status','registered',
    'fee_cents', fee_cents * contest_count,
    'pool_cents', pool_cents * contest_count,
    'receipt','W13-' || upper(left(replace(entry_id::text,'-',''),12)));
end;
$$;
commit;
