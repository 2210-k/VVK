CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles AS p
    WHERE p.id = (SELECT auth.uid())
      AND p.role = 'admin'
  );
$$;

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  INSERT INTO public.profiles (id, role)
  VALUES (NEW.id, 'patient')
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.generate_vvk_number()
RETURNS text
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  next_val integer;
BEGIN
  SELECT COUNT(*) + 1
    INTO next_val
    FROM public.documents
   WHERE document_type = 'Заключение ВВК';
  RETURN '0433' || LPAD(next_val::text, 3, '0');
END;
$$;

CREATE OR REPLACE FUNCTION public.prevent_profile_role_escalation()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF NEW.role IS DISTINCT FROM OLD.role
     AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'Изменять роль пользователя может только администратор'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS prevent_profile_role_escalation ON public.profiles;
CREATE TRIGGER prevent_profile_role_escalation
BEFORE UPDATE OF role ON public.profiles
FOR EACH ROW
EXECUTE FUNCTION public.prevent_profile_role_escalation();

CREATE OR REPLACE FUNCTION public.get_citizen_directory()
RETURNS TABLE (
  id uuid,
  last_name text,
  first_name text,
  patronymic text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT p.id, p.last_name, p.first_name, p.patronymic
  FROM public.profiles AS p
  WHERE (SELECT auth.uid()) IS NOT NULL
    AND p.role = 'patient'
    AND p.id <> (SELECT auth.uid())
  ORDER BY p.last_name NULLS LAST, p.first_name NULLS LAST;
$$;

CREATE OR REPLACE FUNCTION public.mark_own_documents_read()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  changed_count integer;
BEGIN
  IF (SELECT auth.uid()) IS NULL THEN
    RAISE EXCEPTION 'Требуется авторизация' USING ERRCODE = '28000';
  END IF;

  UPDATE public.documents
     SET is_read = true
   WHERE patient_id = (SELECT auth.uid())
     AND is_read = false;

  GET DIAGNOSTICS changed_count = ROW_COUNT;
  RETURN changed_count;
END;
$$;

CREATE OR REPLACE FUNCTION public.bank_issue_credit(
  p_amount numeric,
  p_rate numeric,
  p_doc_number text,
  p_file_path text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user_id uuid := (SELECT auth.uid());
  v_role text;
  v_day integer;
  v_expected_rate numeric;
  v_total_due numeric;
  v_balance numeric;
  v_credit_id uuid;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Требуется авторизация' USING ERRCODE = '28000';
  END IF;

  SELECT role INTO v_role FROM public.profiles WHERE id = v_user_id;
  IF v_role <> 'patient' THEN
    RAISE EXCEPTION 'Операция доступна только гражданину' USING ERRCODE = '42501';
  END IF;

  IF p_amount IS NULL OR p_amount <= 0 OR p_amount > 1000000 THEN
    RAISE EXCEPTION 'Некорректная сумма кредита';
  END IF;

  v_expected_rate := CASE
    WHEN p_amount > 20000 THEN 35
    WHEN p_amount > 10000 THEN 25
    ELSE 15
  END;

  IF p_rate IS DISTINCT FROM v_expected_rate THEN
    RAISE EXCEPTION 'Некорректная ставка кредита';
  END IF;

  IF NULLIF(BTRIM(p_doc_number), '') IS NULL THEN
    RAISE EXCEPTION 'Не указан номер договора';
  END IF;

  IF p_file_path IS NULL
     OR (storage.foldername(p_file_path))[1] IS DISTINCT FROM v_user_id::text THEN
    RAISE EXCEPTION 'Недопустимый путь PDF-документа' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(current_day, 1)
    INTO v_day
    FROM public.app_settings
   WHERE id = 1;
  v_day := COALESCE(v_day, 1);

  IF EXISTS (
    SELECT 1 FROM public.bank_credits
    WHERE user_id = v_user_id AND status IN ('active', 'overdue')
  ) THEN
    RAISE EXCEPTION 'У вас уже есть активный кредит';
  END IF;

  INSERT INTO public.bank_accounts (user_id, balance)
  VALUES (v_user_id, 0)
  ON CONFLICT (user_id) DO NOTHING;

  SELECT COALESCE(balance, 0)
    INTO v_balance
    FROM public.bank_accounts
   WHERE user_id = v_user_id
   FOR UPDATE;

  v_total_due := p_amount + (p_amount * (v_expected_rate / 100));

  INSERT INTO public.bank_credits (
    user_id, doc_number, amount, rate, total_due, remaining_amount,
    issue_day, end_day, last_penalty_day, status
  )
  VALUES (
    v_user_id, BTRIM(p_doc_number), p_amount, v_expected_rate,
    v_total_due, v_total_due, v_day, v_day + 50, v_day, 'active'
  )
  RETURNING id INTO v_credit_id;

  UPDATE public.bank_accounts
     SET balance = COALESCE(balance, 0) + p_amount,
         updated_at = now()
   WHERE user_id = v_user_id;

  INSERT INTO public.bank_transactions (user_id, amount, type, description, game_day)
  VALUES (
    v_user_id, p_amount, 'credit_issue',
    format('Получение кредита №%s (%s%%)', BTRIM(p_doc_number), v_expected_rate),
    v_day
  );

  INSERT INTO public.documents (
    patient_id, organization_id, doc_number, document_type,
    file_path, status, is_read, metadata
  )
  VALUES (
    v_user_id, 3, BTRIM(p_doc_number), 'Договор кредита',
    p_file_path, 'active', false,
    jsonb_build_object('credit_id', v_credit_id, 'end_day', v_day + 50)
  );

  RETURN v_credit_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.bank_pay_fine(p_fine_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user_id uuid := (SELECT auth.uid());
  v_fine public.bank_fines%ROWTYPE;
  v_balance numeric;
  v_day integer;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Требуется авторизация' USING ERRCODE = '28000';
  END IF;

  SELECT * INTO v_fine
    FROM public.bank_fines
   WHERE id = p_fine_id AND user_id = v_user_id
   FOR UPDATE;

  IF NOT FOUND OR v_fine.status NOT IN ('unpaid', 'overdue') THEN
    RAISE EXCEPTION 'Штраф не найден или уже оплачен';
  END IF;

  INSERT INTO public.bank_accounts (user_id, balance)
  VALUES (v_user_id, 0)
  ON CONFLICT (user_id) DO NOTHING;

  SELECT COALESCE(balance, 0) INTO v_balance
    FROM public.bank_accounts WHERE user_id = v_user_id FOR UPDATE;

  IF v_balance < v_fine.amount THEN
    RAISE EXCEPTION 'Недостаточно средств на балансе';
  END IF;

  SELECT COALESCE(current_day, 1) INTO v_day
    FROM public.app_settings WHERE id = 1;
  v_day := COALESCE(v_day, 1);

  UPDATE public.bank_accounts
     SET balance = COALESCE(balance, 0) - v_fine.amount,
         updated_at = now()
   WHERE user_id = v_user_id;

  UPDATE public.bank_fines SET status = 'paid' WHERE id = p_fine_id;

  UPDATE public.documents
     SET status = 'paid'
   WHERE patient_id = v_user_id
     AND doc_number = v_fine.doc_number
     AND document_type = 'Постановление об адм. правонарушении';

  INSERT INTO public.bank_transactions (user_id, amount, type, description, game_day)
  VALUES (
    v_user_id, -v_fine.amount, 'fine_payment',
    format('Оплата штрафа №%s', v_fine.doc_number), v_day
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.bank_repay_credit(
  p_credit_id uuid,
  p_amount numeric
)
RETURNS numeric
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user_id uuid := (SELECT auth.uid());
  v_credit public.bank_credits%ROWTYPE;
  v_balance numeric;
  v_new_remaining numeric;
  v_new_status text;
  v_day integer;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Требуется авторизация' USING ERRCODE = '28000';
  END IF;

  IF p_amount IS NULL OR p_amount <= 0 THEN
    RAISE EXCEPTION 'Введите корректную сумму';
  END IF;

  SELECT * INTO v_credit
    FROM public.bank_credits
   WHERE id = p_credit_id AND user_id = v_user_id
   FOR UPDATE;

  IF NOT FOUND OR v_credit.status NOT IN ('active', 'overdue') THEN
    RAISE EXCEPTION 'Активный кредит не найден';
  END IF;

  INSERT INTO public.bank_accounts (user_id, balance)
  VALUES (v_user_id, 0)
  ON CONFLICT (user_id) DO NOTHING;

  SELECT COALESCE(balance, 0) INTO v_balance
    FROM public.bank_accounts WHERE user_id = v_user_id FOR UPDATE;

  IF v_balance < p_amount THEN
    RAISE EXCEPTION 'Недостаточно средств на балансе';
  END IF;

  v_new_remaining := GREATEST(0, v_credit.remaining_amount - p_amount);
  v_new_status := CASE WHEN v_new_remaining = 0 THEN 'paid' ELSE 'active' END;

  SELECT COALESCE(current_day, 1) INTO v_day
    FROM public.app_settings WHERE id = 1;
  v_day := COALESCE(v_day, 1);

  UPDATE public.bank_accounts
     SET balance = COALESCE(balance, 0) - p_amount,
         updated_at = now()
   WHERE user_id = v_user_id;

  UPDATE public.bank_credits
     SET remaining_amount = v_new_remaining, status = v_new_status
   WHERE id = p_credit_id;

  IF v_new_status = 'paid' THEN
    UPDATE public.documents
       SET status = 'paid'
     WHERE patient_id = v_user_id
       AND doc_number = v_credit.doc_number
       AND document_type = 'Договор кредита';
  END IF;

  INSERT INTO public.bank_transactions (user_id, amount, type, description, game_day)
  VALUES (
    v_user_id, -p_amount, 'credit_payment',
    format('Погашение кредита №%s', v_credit.doc_number), v_day
  );

  RETURN v_new_remaining;
END;
$$;

CREATE OR REPLACE FUNCTION public.bank_transfer(
  p_recipient_id uuid,
  p_amount numeric,
  p_description text DEFAULT 'Перевод средств'
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_sender_id uuid := (SELECT auth.uid());
  v_sender_role text;
  v_recipient_role text;
  v_sender_balance numeric;
  v_recipient_balance numeric;
  v_sender_name text;
  v_recipient_name text;
  v_description text := COALESCE(NULLIF(BTRIM(p_description), ''), 'Перевод средств');
  v_day integer;
BEGIN
  IF v_sender_id IS NULL THEN
    RAISE EXCEPTION 'Требуется авторизация' USING ERRCODE = '28000';
  END IF;

  IF p_recipient_id IS NULL OR p_recipient_id = v_sender_id THEN
    RAISE EXCEPTION 'Некорректный получатель';
  END IF;

  IF p_amount IS NULL OR p_amount <= 0 OR p_amount > 1000000 THEN
    RAISE EXCEPTION 'Некорректная сумма перевода';
  END IF;

  SELECT role INTO v_sender_role FROM public.profiles WHERE id = v_sender_id;
  SELECT role INTO v_recipient_role FROM public.profiles WHERE id = p_recipient_id;

  IF v_sender_role <> 'patient' OR v_recipient_role <> 'patient' THEN
    RAISE EXCEPTION 'Переводы доступны только между гражданами' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.bank_accounts (user_id, balance)
  VALUES (v_sender_id, 0), (p_recipient_id, 0)
  ON CONFLICT (user_id) DO NOTHING;

  PERFORM user_id
    FROM public.bank_accounts
   WHERE user_id IN (v_sender_id, p_recipient_id)
   ORDER BY user_id
   FOR UPDATE;

  SELECT COALESCE(balance, 0) INTO v_sender_balance
    FROM public.bank_accounts WHERE user_id = v_sender_id;
  SELECT COALESCE(balance, 0) INTO v_recipient_balance
    FROM public.bank_accounts WHERE user_id = p_recipient_id;

  IF v_sender_balance < p_amount THEN
    RAISE EXCEPTION 'Недостаточно средств на балансе';
  END IF;

  SELECT BTRIM(COALESCE(last_name, '') || ' ' || COALESCE(first_name, ''))
    INTO v_sender_name FROM public.profiles WHERE id = v_sender_id;
  SELECT BTRIM(COALESCE(last_name, '') || ' ' || COALESCE(first_name, ''))
    INTO v_recipient_name FROM public.profiles WHERE id = p_recipient_id;

  SELECT COALESCE(current_day, 1) INTO v_day
    FROM public.app_settings WHERE id = 1;
  v_day := COALESCE(v_day, 1);

  UPDATE public.bank_accounts
     SET balance = v_sender_balance - p_amount, updated_at = now()
   WHERE user_id = v_sender_id;
  UPDATE public.bank_accounts
     SET balance = v_recipient_balance + p_amount, updated_at = now()
   WHERE user_id = p_recipient_id;

  INSERT INTO public.bank_transactions (user_id, amount, type, description, game_day)
  VALUES
    (v_sender_id, -p_amount, 'transfer_out',
     format('Перевод для %s: %s', COALESCE(NULLIF(v_recipient_name, ''), 'гражданина'), LEFT(v_description, 200)), v_day),
    (p_recipient_id, p_amount, 'transfer_in',
     format('Перевод от %s: %s', COALESCE(NULLIF(v_sender_name, ''), 'гражданина'), LEFT(v_description, 200)), v_day);
END;
$$;

REVOKE ALL ON FUNCTION public.is_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated;

REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.prevent_profile_role_escalation() FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.generate_vvk_number() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.generate_vvk_number() TO authenticated;

REVOKE ALL ON FUNCTION public.get_citizen_directory() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_citizen_directory() TO authenticated;

REVOKE ALL ON FUNCTION public.mark_own_documents_read() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_own_documents_read() TO authenticated;

REVOKE ALL ON FUNCTION public.bank_issue_credit(numeric, numeric, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bank_issue_credit(numeric, numeric, text, text) TO authenticated;

REVOKE ALL ON FUNCTION public.bank_pay_fine(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bank_pay_fine(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.bank_repay_credit(uuid, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bank_repay_credit(uuid, numeric) TO authenticated;

REVOKE ALL ON FUNCTION public.bank_transfer(uuid, numeric, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bank_transfer(uuid, numeric, text) TO authenticated;
