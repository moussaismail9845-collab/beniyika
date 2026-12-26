ALTER TABLE public.daily_closings
ADD COLUMN IF NOT EXISTS closing_day date;

CREATE UNIQUE INDEX IF NOT EXISTS daily_closings_one_per_wash_day
ON public.daily_closings (wash_id, closing_day)
WHERE closing_day IS NOT NULL;
