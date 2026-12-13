DROP POLICY IF EXISTS "Citizens can create their own app requests" ON public.app_requests;

CREATE POLICY "Citizens can create their own app requests"
ON public.app_requests FOR INSERT TO authenticated
WITH CHECK (
  patient_id = (SELECT auth.uid())
  AND status = 'new'
  AND admin_comment IS NULL
  AND response_pdf_path IS NULL
  AND is_read = false
  AND (
    pdf_path IS NULL
    OR (storage.foldername(pdf_path))[1] = (SELECT auth.uid())::text
  )
);
