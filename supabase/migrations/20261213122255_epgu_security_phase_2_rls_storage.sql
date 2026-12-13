DO $$
DECLARE
  t text;
  p record;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'app_requests','app_settings','app_templates','bank_accounts','bank_credits',
    'bank_fines','bank_transactions','document_templates','documents',
    'employment_records','mvd_stops','organizations','profiles'
  ] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    FOR p IN
      SELECT policyname FROM pg_policies
      WHERE schemaname = 'public' AND tablename = t
    LOOP
      EXECUTE format('DROP POLICY %I ON public.%I', p.policyname, t);
    END LOOP;
  END LOOP;
END
$$;

REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO authenticated;
GRANT SELECT ON public.app_templates TO anon;

REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon, authenticated;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;

CREATE POLICY "Admin full access to profiles"
ON public.profiles FOR ALL TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

CREATE POLICY "Users can read their own profile"
ON public.profiles FOR SELECT TO authenticated
USING (id = (SELECT auth.uid()));

CREATE POLICY "Admin full access to app settings"
ON public.app_settings FOR ALL TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

CREATE POLICY "Authenticated users can read app settings"
ON public.app_settings FOR SELECT TO authenticated
USING (true);

CREATE POLICY "Admin full access to app templates"
ON public.app_templates FOR ALL TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

CREATE POLICY "Public can read app templates"
ON public.app_templates FOR SELECT TO anon, authenticated
USING (true);

CREATE POLICY "Admin full access to document templates"
ON public.document_templates FOR ALL TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

CREATE POLICY "Authenticated users can read document templates"
ON public.document_templates FOR SELECT TO authenticated
USING (true);

CREATE POLICY "Admin full access to organizations"
ON public.organizations FOR ALL TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

CREATE POLICY "Authenticated users can read organizations"
ON public.organizations FOR SELECT TO authenticated
USING (true);

CREATE POLICY "Admin full access to documents"
ON public.documents FOR ALL TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

CREATE POLICY "Citizens can read their own documents"
ON public.documents FOR SELECT TO authenticated
USING (patient_id = (SELECT auth.uid()));

CREATE POLICY "Admin full access to bank accounts"
ON public.bank_accounts FOR ALL TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

CREATE POLICY "Citizens can read their own bank account"
ON public.bank_accounts FOR SELECT TO authenticated
USING (user_id = (SELECT auth.uid()));

CREATE POLICY "Admin full access to bank credits"
ON public.bank_credits FOR ALL TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

CREATE POLICY "Citizens can read their own credits"
ON public.bank_credits FOR SELECT TO authenticated
USING (user_id = (SELECT auth.uid()));

CREATE POLICY "Admin full access to bank fines"
ON public.bank_fines FOR ALL TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

CREATE POLICY "Citizens can read their own fines"
ON public.bank_fines FOR SELECT TO authenticated
USING (user_id = (SELECT auth.uid()));

CREATE POLICY "Admin full access to bank transactions"
ON public.bank_transactions FOR ALL TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

CREATE POLICY "Citizens can read their own transactions"
ON public.bank_transactions FOR SELECT TO authenticated
USING (user_id = (SELECT auth.uid()));

CREATE POLICY "Admin full access to employment records"
ON public.employment_records FOR ALL TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

CREATE POLICY "Citizens can read their own employment records"
ON public.employment_records FOR SELECT TO authenticated
USING (patient_id = (SELECT auth.uid()));

CREATE POLICY "Admin full access to MVD stops"
ON public.mvd_stops FOR ALL TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

CREATE POLICY "Citizens can read their own MVD stops"
ON public.mvd_stops FOR SELECT TO authenticated
USING (patient_id = (SELECT auth.uid()));

CREATE POLICY "Admin full access to app requests"
ON public.app_requests FOR ALL TO authenticated
USING (public.is_admin())
WITH CHECK (public.is_admin());

CREATE POLICY "Citizens can read their own app requests"
ON public.app_requests FOR SELECT TO authenticated
USING (patient_id = (SELECT auth.uid()));

CREATE POLICY "Citizens can create their own app requests"
ON public.app_requests FOR INSERT TO authenticated
WITH CHECK (patient_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS "Authenticated users can upload" ON storage.objects;
DROP POLICY IF EXISTS "Public Access" ON storage.objects;

UPDATE storage.buckets
   SET public = false
 WHERE id = 'documents';

CREATE POLICY "Authenticated users can read authorized documents"
ON storage.objects FOR SELECT TO authenticated
USING (
  bucket_id = 'documents'
  AND (
    public.is_admin()
    OR EXISTS (
      SELECT 1
      FROM public.documents AS d
      WHERE d.file_path = name
        AND d.patient_id = (SELECT auth.uid())
    )
  )
);

CREATE POLICY "Users can upload their own documents"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'documents'
  AND (
    public.is_admin()
    OR (storage.foldername(name))[1] = (SELECT auth.uid())::text
  )
);

CREATE POLICY "Admins can update document files"
ON storage.objects FOR UPDATE TO authenticated
USING (bucket_id = 'documents' AND public.is_admin())
WITH CHECK (bucket_id = 'documents' AND public.is_admin());

CREATE POLICY "Admins can delete document files"
ON storage.objects FOR DELETE TO authenticated
USING (bucket_id = 'documents' AND public.is_admin());
