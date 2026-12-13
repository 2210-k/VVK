CREATE SCHEMA IF NOT EXISTS private;
REVOKE ALL ON SCHEMA private FROM PUBLIC, anon;
GRANT USAGE ON SCHEMA private TO authenticated;

ALTER FUNCTION public.is_admin() SET SCHEMA private;
ALTER FUNCTION public.handle_new_user() SET SCHEMA private;
ALTER FUNCTION public.prevent_profile_role_escalation() SET SCHEMA private;
ALTER FUNCTION public.get_citizen_directory() SET SCHEMA private;
ALTER FUNCTION public.mark_own_documents_read() SET SCHEMA private;
ALTER FUNCTION public.bank_issue_credit(numeric,numeric,text,text) SET SCHEMA private;
ALTER FUNCTION public.bank_pay_fine(uuid) SET SCHEMA private;
ALTER FUNCTION public.bank_repay_credit(uuid,numeric) SET SCHEMA private;
ALTER FUNCTION public.bank_transfer(uuid,numeric,text) SET SCHEMA private;

CREATE OR REPLACE FUNCTION private.is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles AS p
    WHERE p.id = (SELECT auth.uid()) AND p.role = 'admin'
  );
$$;

CREATE OR REPLACE FUNCTION private.handle_new_user()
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

CREATE OR REPLACE FUNCTION private.prevent_profile_role_escalation()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  IF NEW.role IS DISTINCT FROM OLD.role
     AND NOT private.is_admin() THEN
    RAISE EXCEPTION 'Изменять роль пользователя может только администратор'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_citizen_directory()
RETURNS TABLE (id uuid, last_name text, first_name text, patronymic text)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT * FROM private.get_citizen_directory();
$$;

CREATE OR REPLACE FUNCTION public.mark_own_documents_read()
RETURNS integer
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT private.mark_own_documents_read();
$$;

CREATE OR REPLACE FUNCTION public.bank_issue_credit(
  p_amount numeric, p_rate numeric, p_doc_number text, p_file_path text
)
RETURNS uuid
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT private.bank_issue_credit(p_amount, p_rate, p_doc_number, p_file_path);
$$;

CREATE OR REPLACE FUNCTION public.bank_pay_fine(p_fine_id uuid)
RETURNS void
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT private.bank_pay_fine(p_fine_id);
$$;

CREATE OR REPLACE FUNCTION public.bank_repay_credit(p_credit_id uuid, p_amount numeric)
RETURNS numeric
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT private.bank_repay_credit(p_credit_id, p_amount);
$$;

CREATE OR REPLACE FUNCTION public.bank_transfer(
  p_recipient_id uuid, p_amount numeric, p_description text DEFAULT 'Перевод средств'
)
RETURNS void
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT private.bank_transfer(p_recipient_id, p_amount, p_description);
$$;

GRANT EXECUTE ON FUNCTION private.is_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION private.get_citizen_directory() TO authenticated;
GRANT EXECUTE ON FUNCTION private.mark_own_documents_read() TO authenticated;
GRANT EXECUTE ON FUNCTION private.bank_issue_credit(numeric,numeric,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION private.bank_pay_fine(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION private.bank_repay_credit(uuid,numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION private.bank_transfer(uuid,numeric,text) TO authenticated;

REVOKE ALL ON FUNCTION private.handle_new_user() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.prevent_profile_role_escalation() FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.get_citizen_directory() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_citizen_directory() TO authenticated;
REVOKE ALL ON FUNCTION public.mark_own_documents_read() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_own_documents_read() TO authenticated;
REVOKE ALL ON FUNCTION public.bank_issue_credit(numeric,numeric,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bank_issue_credit(numeric,numeric,text,text) TO authenticated;
REVOKE ALL ON FUNCTION public.bank_pay_fine(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bank_pay_fine(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.bank_repay_credit(uuid,numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bank_repay_credit(uuid,numeric) TO authenticated;
REVOKE ALL ON FUNCTION public.bank_transfer(uuid,numeric,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bank_transfer(uuid,numeric,text) TO authenticated;

DROP POLICY IF EXISTS "Admin full access to profiles" ON public.profiles;
CREATE POLICY "Admin full access to profiles" ON public.profiles
FOR ALL TO authenticated USING (private.is_admin()) WITH CHECK (private.is_admin());

DROP POLICY IF EXISTS "Admin full access to app settings" ON public.app_settings;
CREATE POLICY "Admin full access to app settings" ON public.app_settings
FOR ALL TO authenticated USING (private.is_admin()) WITH CHECK (private.is_admin());

DROP POLICY IF EXISTS "Admin full access to app templates" ON public.app_templates;
CREATE POLICY "Admin full access to app templates" ON public.app_templates
FOR ALL TO authenticated USING (private.is_admin()) WITH CHECK (private.is_admin());

DROP POLICY IF EXISTS "Admin full access to document templates" ON public.document_templates;
CREATE POLICY "Admin full access to document templates" ON public.document_templates
FOR ALL TO authenticated USING (private.is_admin()) WITH CHECK (private.is_admin());

DROP POLICY IF EXISTS "Admin full access to organizations" ON public.organizations;
CREATE POLICY "Admin full access to organizations" ON public.organizations
FOR ALL TO authenticated USING (private.is_admin()) WITH CHECK (private.is_admin());

DROP POLICY IF EXISTS "Admin full access to documents" ON public.documents;
CREATE POLICY "Admin full access to documents" ON public.documents
FOR ALL TO authenticated USING (private.is_admin()) WITH CHECK (private.is_admin());

DROP POLICY IF EXISTS "Admin full access to bank accounts" ON public.bank_accounts;
CREATE POLICY "Admin full access to bank accounts" ON public.bank_accounts
FOR ALL TO authenticated USING (private.is_admin()) WITH CHECK (private.is_admin());

DROP POLICY IF EXISTS "Admin full access to bank credits" ON public.bank_credits;
CREATE POLICY "Admin full access to bank credits" ON public.bank_credits
FOR ALL TO authenticated USING (private.is_admin()) WITH CHECK (private.is_admin());

DROP POLICY IF EXISTS "Admin full access to bank fines" ON public.bank_fines;
CREATE POLICY "Admin full access to bank fines" ON public.bank_fines
FOR ALL TO authenticated USING (private.is_admin()) WITH CHECK (private.is_admin());

DROP POLICY IF EXISTS "Admin full access to bank transactions" ON public.bank_transactions;
CREATE POLICY "Admin full access to bank transactions" ON public.bank_transactions
FOR ALL TO authenticated USING (private.is_admin()) WITH CHECK (private.is_admin());

DROP POLICY IF EXISTS "Admin full access to employment records" ON public.employment_records;
CREATE POLICY "Admin full access to employment records" ON public.employment_records
FOR ALL TO authenticated USING (private.is_admin()) WITH CHECK (private.is_admin());

DROP POLICY IF EXISTS "Admin full access to MVD stops" ON public.mvd_stops;
CREATE POLICY "Admin full access to MVD stops" ON public.mvd_stops
FOR ALL TO authenticated USING (private.is_admin()) WITH CHECK (private.is_admin());

DROP POLICY IF EXISTS "Admin full access to app requests" ON public.app_requests;
CREATE POLICY "Admin full access to app requests" ON public.app_requests
FOR ALL TO authenticated USING (private.is_admin()) WITH CHECK (private.is_admin());

DROP POLICY IF EXISTS "Authenticated users can read authorized documents" ON storage.objects;
CREATE POLICY "Authenticated users can read authorized documents"
ON storage.objects FOR SELECT TO authenticated
USING (
  bucket_id = 'documents'
  AND (
    private.is_admin()
    OR EXISTS (
      SELECT 1 FROM public.documents AS d
      WHERE d.file_path = name AND d.patient_id = (SELECT auth.uid())
    )
  )
);

DROP POLICY IF EXISTS "Users can upload their own documents" ON storage.objects;
CREATE POLICY "Users can upload their own documents"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'documents'
  AND (
    private.is_admin()
    OR (storage.foldername(name))[1] = (SELECT auth.uid())::text
  )
);

DROP POLICY IF EXISTS "Admins can update document files" ON storage.objects;
CREATE POLICY "Admins can update document files"
ON storage.objects FOR UPDATE TO authenticated
USING (bucket_id = 'documents' AND private.is_admin())
WITH CHECK (bucket_id = 'documents' AND private.is_admin());

DROP POLICY IF EXISTS "Admins can delete document files" ON storage.objects;
CREATE POLICY "Admins can delete document files"
ON storage.objects FOR DELETE TO authenticated
USING (bucket_id = 'documents' AND private.is_admin());

DROP POLICY IF EXISTS "Authenticated users can read authorized application files" ON storage.objects;
CREATE POLICY "Authenticated users can read authorized application files"
ON storage.objects FOR SELECT TO authenticated
USING (
  bucket_id = 'applications'
  AND (
    private.is_admin()
    OR EXISTS (
      SELECT 1 FROM public.app_requests AS r
      WHERE r.patient_id = (SELECT auth.uid())
        AND (r.pdf_path = name OR r.response_pdf_path = name)
    )
  )
);

DROP POLICY IF EXISTS "Users can upload their own application files" ON storage.objects;
CREATE POLICY "Users can upload their own application files"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'applications'
  AND (
    private.is_admin()
    OR (storage.foldername(name))[1] = (SELECT auth.uid())::text
  )
);

DROP POLICY IF EXISTS "Admins can update application files" ON storage.objects;
CREATE POLICY "Admins can update application files"
ON storage.objects FOR UPDATE TO authenticated
USING (bucket_id = 'applications' AND private.is_admin())
WITH CHECK (bucket_id = 'applications' AND private.is_admin());

DROP POLICY IF EXISTS "Admins can delete application files" ON storage.objects;
CREATE POLICY "Admins can delete application files"
ON storage.objects FOR DELETE TO authenticated
USING (bucket_id = 'applications' AND private.is_admin());
