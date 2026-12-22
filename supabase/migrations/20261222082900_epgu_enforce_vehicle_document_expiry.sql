-- Do not allow overlapping active vehicle documents or OSAGO policies.
CREATE OR REPLACE FUNCTION public.prepare_vehicle_document_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_plate text;
  v_vehicle_id bigint;
  v_vehicle public.documents%rowtype;
  v_existing public.documents%rowtype;
  v_day integer;
  v_end_day integer;
begin
  select current_day into v_day from public.app_settings where id = 1;
  v_day := coalesce(v_day, 1);

  if new.document_type in ('Договор аренды ТС', 'Паспорт ТС') then
    v_plate := upper(regexp_replace(trim(coalesce(new.metadata->>'plate', new.metadata->>'vehicle_plate', '')), '\s+', '', 'g'));
    if v_plate = '' then
      raise exception 'У документа на ТС должен быть указан государственный номер.';
    end if;
    if new.document_type = 'Паспорт ТС' and new.patient_id is null then
      raise exception 'ПТС должен быть привязан к гражданину.';
    end if;

    for v_existing in
      select d.*
        from public.documents d
       where d.document_type in ('Договор аренды ТС', 'Паспорт ТС')
         and d.status = 'active'
         and upper(regexp_replace(trim(coalesce(d.metadata->>'plate', d.metadata->>'vehicle_plate', '')), '\s+', '', 'g')) = v_plate
       for update
    loop
      v_end_day := null;
      if coalesce(v_existing.metadata->>'end_day', '') ~ '^[0-9]+$' then
        v_end_day := (v_existing.metadata->>'end_day')::integer;
      end if;

      if v_end_day is null or v_end_day <= 0 or v_day <= v_end_day then
        raise exception 'У этого ТС уже есть действующий документ. Новый документ можно оформить после окончания его срока.';
      end if;

      update public.documents set status = 'expired' where id = v_existing.id;
    end loop;

  elsif new.document_type in ('Страховой полис ОСАГО', 'ОСАГО') then
    v_vehicle_id := nullif(new.metadata->>'vehicle_document_id', '')::bigint;
    if v_vehicle_id is null then
      raise exception 'Для оформления ОСАГО необходимо выбрать действительный ПТС.';
    end if;

    select * into v_vehicle
      from public.documents
     where id = v_vehicle_id
       and document_type = 'Паспорт ТС'
       and patient_id = new.patient_id
       and status = 'active'
     for update;

    if not found then
      raise exception 'ОСАГО можно оформить только на действительный ПТС выбранного гражданина.';
    end if;

    v_end_day := null;
    if coalesce(v_vehicle.metadata->>'end_day', '') ~ '^[0-9]+$' then
      v_end_day := (v_vehicle.metadata->>'end_day')::integer;
    end if;
    if v_end_day is not null and v_end_day > 0 and v_day > v_end_day then
      raise exception 'Срок действия ПТС истёк. Оформить ОСАГО нельзя.';
    end if;

    for v_existing in
      select d.*
        from public.documents d
       where d.document_type in ('Страховой полис ОСАГО', 'ОСАГО')
         and d.status = 'active'
         and d.metadata->>'vehicle_document_id' = v_vehicle.id::text
       for update
    loop
      v_end_day := null;
      if coalesce(v_existing.metadata->>'end_day', '') ~ '^[0-9]+$' then
        v_end_day := (v_existing.metadata->>'end_day')::integer;
      end if;

      if v_end_day is null or v_end_day <= 0 or v_day <= v_end_day then
        raise exception 'У этого ПТС уже есть действующий полис ОСАГО. Новый полис можно оформить после окончания срока.';
      end if;

      update public.documents set status = 'expired' where id = v_existing.id;
    end loop;

    new.metadata := coalesce(new.metadata, '{}'::jsonb) || jsonb_build_object(
      'vehicle_document_id', v_vehicle.id,
      'vehicle_doc_number', v_vehicle.doc_number,
      'plate', coalesce(v_vehicle.metadata->>'plate', ''),
      'vehicle_name', coalesce(v_vehicle.metadata->>'vehicle_name', '')
    );
  end if;

  return new;
end;
$function$;
