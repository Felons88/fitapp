-- nutrition_targets stays client-read-only; the computed values are written through this RPC
-- (caller args are trusted because they come from the server-side domain engine).
create or replace function public.save_nutrition_targets(
  p_status text, p_kcal int, p_protein int, p_fat int, p_carbs int, p_bmr int, p_tdee int, p_method text, p_inputs jsonb)
returns public.nutrition_targets
language plpgsql security definer set search_path = public as $$
declare v_row public.nutrition_targets;
begin
  if auth.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  insert into public.nutrition_targets (owner_id, status, kcal, protein_g, fat_g, carbs_g, bmr, tdee, method, inputs)
  values (auth.uid(), p_status, p_kcal, p_protein, p_fat, p_carbs, p_bmr, p_tdee, p_method, p_inputs)
  on conflict (owner_id) do update set status = $1, kcal = $2, protein_g = $3, fat_g = $4, carbs_g = $5, bmr = $6, tdee = $7, method = $8, inputs = $9
  returning * into v_row;
  return v_row;
end $$;
revoke all on function public.save_nutrition_targets(text,int,int,int,int,int,int,text,jsonb) from public, anon;
grant execute on function public.save_nutrition_targets(text,int,int,int,int,int,int,text,jsonb) to authenticated;
revoke insert on public.nutrition_targets from authenticated;
