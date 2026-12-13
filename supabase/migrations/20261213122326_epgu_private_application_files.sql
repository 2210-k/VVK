UPDATE storage.buckets SET public = false WHERE id = 'applications';

CREATE POLICY "Authenticated users can read authorized application files"
ON storage.objects FOR SELECT TO authenticated
USING (
  bucket_id = 'applications'
  AND (
    public.is_admin()
    OR EXISTS (
      SELECT 1
      FROM public.app_requests AS r
      WHERE r.patient_id = (SELECT auth.uid())
        AND (r.pdf_path = name OR r.response_pdf_path = name)
    )
  )
);

CREATE POLICY "Users can upload their own application files"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'applications'
  AND (
    public.is_admin()
    OR (storage.foldername(name))[1] = (SELECT auth.uid())::text
  )
);

CREATE POLICY "Admins can update application files"
ON storage.objects FOR UPDATE TO authenticated
USING (bucket_id = 'applications' AND public.is_admin())
WITH CHECK (bucket_id = 'applications' AND public.is_admin());

CREATE POLICY "Admins can delete application files"
ON storage.objects FOR DELETE TO authenticated
USING (bucket_id = 'applications' AND public.is_admin());
