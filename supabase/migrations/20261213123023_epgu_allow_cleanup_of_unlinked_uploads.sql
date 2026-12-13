CREATE POLICY "Users can delete unlinked own document uploads"
ON storage.objects FOR DELETE TO authenticated
USING (
  bucket_id = 'documents'
  AND (storage.foldername(name))[1] = (SELECT auth.uid())::text
  AND NOT EXISTS (
    SELECT 1
    FROM public.documents AS d
    WHERE d.file_path = name
      AND d.patient_id = (SELECT auth.uid())
  )
);
