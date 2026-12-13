CREATE UNIQUE INDEX IF NOT EXISTS bank_credits_one_active_per_user_idx
ON public.bank_credits(user_id)
WHERE user_id IS NOT NULL AND status IN ('active','overdue');
