-- Snapshot license categories using the stop's own game day, including revocation dates.
CREATE OR REPLACE FUNCTION public.capture_mvd_stop_status_snapshot()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_day integer;
  v_current_day integer;
  v_profile public.profiles%rowtype;
  v_categories jsonb := '[]'::jsonb;
  v_active_categories integer := 0;
  v_revoked_categories integer := 0;
  v_expired_categories integer := 0;
  v_has_categories boolean := false;
  v_dl_status text;
  v_dl_label text;
  v_vehicle public.documents%rowtype;
  v_vehicle_found boolean := false;
  v_vehicle_status text := 'missing';
  v_vehicle_label text := 'Не найден';
  v_vehicle_end_day integer;
  v_insurance public.documents%rowtype;
  v_insurance_found boolean := false;
  v_insurance_status text := 'missing';
  v_insurance_label text := 'Не оформлен';
  v_insurance_end_day integer;
begin
  if new.status = 'open' and old.status is distinct from 'open' then
    new.status_snapshot := null;
    return new;
  end if;

  if new.status = 'closed' and old.status is distinct from 'closed' then
    select current_day into v_current_day from public.app_settings where id = 1;
    -- Статусы фиксируются на игровой день остановки, а не на день позднего закрытия протокола.
    v_day := coalesce(new.game_day, v_current_day, 1);

    select * into v_profile from public.profiles where id = new.patient_id;
    v_categories := coalesce(v_profile.driver_categories, '[]'::jsonb);
    if jsonb_typeof(v_categories) <> 'array' then v_categories := '[]'::jsonb; end if;
    if jsonb_array_length(v_categories) = 0 and nullif(v_profile.driver_license_category, '') is not null then
      v_categories := jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
        'cat', v_profile.driver_license_category,
        'end_day', v_profile.driver_license_end_day
      )));
    end if;
    v_has_categories := jsonb_array_length(v_categories) > 0;

    select
      count(*) filter (
        where nullif(item->>'cat', '') is not null
          and not (
            (coalesce(item->>'status', '') = 'revoked' or coalesce(item->>'revoked', 'false') = 'true')
            and (
              nullif(item->>'revoked_day', '') is null
              or (item->>'revoked_day') !~ '^[0-9]+$'
              or (item->>'revoked_day')::integer <= v_day
            )
          )
          and (
            nullif(item->>'end_day', '') is null
            or (item->>'end_day') !~ '^[0-9]+$'
            or (item->>'end_day')::integer <= 0
            or (item->>'end_day')::integer >= v_day
          )
      ),
      count(*) filter (
        where nullif(item->>'cat', '') is not null
          and (coalesce(item->>'status', '') = 'revoked' or coalesce(item->>'revoked', 'false') = 'true')
          and (
            nullif(item->>'revoked_day', '') is null
            or (item->>'revoked_day') !~ '^[0-9]+$'
            or (item->>'revoked_day')::integer <= v_day
          )
      ),
      count(*) filter (
        where nullif(item->>'cat', '') is not null
          and not (
            (coalesce(item->>'status', '') = 'revoked' or coalesce(item->>'revoked', 'false') = 'true')
            and (
              nullif(item->>'revoked_day', '') is null
              or (item->>'revoked_day') !~ '^[0-9]+$'
              or (item->>'revoked_day')::integer <= v_day
            )
          )
          and coalesce(item->>'end_day', '') ~ '^[0-9]+$'
          and (item->>'end_day')::integer > 0
          and (item->>'end_day')::integer < v_day
      )
    into v_active_categories, v_revoked_categories, v_expired_categories
    from jsonb_array_elements(v_categories) item;

    v_dl_status := coalesce(nullif(v_profile.driver_license_status, ''), '');
    if v_has_categories and v_active_categories > 0 then
      v_dl_label := 'Действительно';
      v_dl_status := 'active';
    elsif v_has_categories and v_revoked_categories > 0 and v_expired_categories = 0 then
      v_dl_label := 'Аннулировано';
      v_dl_status := 'revoked';
    elsif v_has_categories and v_expired_categories > 0 then
      v_dl_label := 'Недействительно';
      v_dl_status := 'expired';
    elsif v_dl_status = 'revoked' then
      v_dl_label := 'Аннулировано';
    elsif v_dl_status in ('invalid', 'expired') then
      v_dl_label := 'Недействительно';
    elsif v_dl_status = 'valid' and not v_has_categories then
      v_dl_label := 'Действительно';
      v_dl_status := 'active';
    else
      v_dl_label := 'Не указано';
      v_dl_status := 'unknown';
    end if;

    select * into v_vehicle
      from public.documents d
     where d.document_type in ('Договор аренды ТС', 'Паспорт ТС')
       and (
         (nullif(trim(coalesce(new.vehicle_doc_number, '')), '') is not null and d.doc_number = new.vehicle_doc_number)
         or (nullif(trim(coalesce(new.vehicle_plate, '')), '') is not null and d.metadata->>'plate' = new.vehicle_plate)
       )
     order by case when d.doc_number = new.vehicle_doc_number then 0 else 1 end,
              d.created_at desc
     limit 1;
    v_vehicle_found := found;

    if v_vehicle_found then
      v_vehicle_status := coalesce(v_vehicle.status, 'invalid');
      if v_vehicle_status = 'active'
         and coalesce(v_vehicle.metadata->>'end_day', '') ~ '^[0-9]+$' then
        v_vehicle_end_day := (v_vehicle.metadata->>'end_day')::integer;
        if v_day > v_vehicle_end_day then v_vehicle_status := 'expired'; end if;
      end if;
      v_vehicle_label := case v_vehicle_status
        when 'active' then 'Действителен'
        when 'expired' then 'Недействителен'
        when 'replaced' then 'Заменён'
        when 'revoked' then 'Аннулирован'
        else 'Недействителен'
      end;
    end if;

    if v_vehicle_found and v_vehicle.document_type = 'Договор аренды ТС' then
      v_insurance_status := 'not_required';
      v_insurance_label := 'Не требуется';
    elsif v_vehicle_found and v_vehicle.document_type = 'Паспорт ТС' then
      select * into v_insurance
        from public.documents d
       where d.document_type in ('Страховой полис ОСАГО', 'ОСАГО')
         and (
           d.metadata->>'vehicle_document_id' = v_vehicle.id::text
           or d.metadata->>'vehicle_doc_number' = v_vehicle.doc_number
         )
       order by d.created_at desc
       limit 1;
      v_insurance_found := found;
      if v_insurance_found then
        v_insurance_status := coalesce(v_insurance.status, 'invalid');
        if v_insurance_status = 'active'
           and coalesce(v_insurance.metadata->>'end_day', '') ~ '^[0-9]+$' then
          v_insurance_end_day := (v_insurance.metadata->>'end_day')::integer;
          if v_day > v_insurance_end_day then v_insurance_status := 'expired'; end if;
        end if;
        v_insurance_label := case v_insurance_status
          when 'active' then 'Действителен'
          when 'expired' then 'Недействителен'
          when 'replaced' then 'Заменён'
          when 'revoked' then 'Аннулирован'
          else 'Недействителен'
        end;
      else
        v_insurance_status := 'missing';
        v_insurance_label := 'Не оформлен';
      end if;
    end if;

    new.status_snapshot := jsonb_build_object(
      'game_day', v_day,
      'driver_license', jsonb_build_object(
        'status', v_dl_status,
        'label', v_dl_label,
        'categories', v_categories
      ),
      'vehicle_document', jsonb_build_object(
        'id', case when v_vehicle_found then v_vehicle.id else null end,
        'type', case when v_vehicle_found then v_vehicle.document_type else null end,
        'doc_number', case when v_vehicle_found then v_vehicle.doc_number else null end,
        'status', v_vehicle_status,
        'label', v_vehicle_label,
        'end_day', case when v_vehicle_found then v_vehicle.metadata->>'end_day' else null end
      ),
      'osago', jsonb_build_object(
        'id', case when v_insurance_found then v_insurance.id else null end,
        'doc_number', case when v_insurance_found then v_insurance.doc_number else null end,
        'status', v_insurance_status,
        'label', v_insurance_label,
        'end_day', case when v_insurance_found then v_insurance.metadata->>'end_day' else null end
      )
    );
  end if;

  return new;
end;
$function$;
