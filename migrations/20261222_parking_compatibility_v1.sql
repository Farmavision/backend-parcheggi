-- Migrazione idempotente: Compatibilità dimensioni parcheggio, PIN dinamici e testi Admin (app_settings)

ALTER TABLE public.vehicles
  ADD COLUMN IF NOT EXISTS make_model_catalog_id TEXT,
  ADD COLUMN IF NOT EXISTS custom_make_model TEXT,
  ADD COLUMN IF NOT EXISTS length_band SMALLINT;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'vehicles_length_band_check'
  ) THEN
    ALTER TABLE public.vehicles
      ADD CONSTRAINT vehicles_length_band_check
      CHECK (length_band IS NULL OR (length_band >= 1 AND length_band <= 5));
  END IF;
END $$;

ALTER TABLE public.parking_spots
  ADD COLUMN IF NOT EXISTS vacated_length_band SMALLINT,
  ADD COLUMN IF NOT EXISTS released_at TIMESTAMPTZ;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'parking_spots_vacated_length_band_check'
  ) THEN
    ALTER TABLE public.parking_spots
      ADD CONSTRAINT parking_spots_vacated_length_band_check
      CHECK (vacated_length_band IS NULL OR (vacated_length_band >= 1 AND vacated_length_band <= 5));
  END IF;
END $$;

ALTER TABLE public.user_audit_logs
  ADD COLUMN IF NOT EXISTS vacated_length_band SMALLINT;

CREATE TABLE IF NOT EXISTS public.app_settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO public.app_settings (key, value) VALUES
  ('parking_cds_disclaimer_text', 'Le indicazioni di parcheggio sono fornite dalla community e vanno sempre verificate sul posto nel rispetto del Codice della Strada e della segnaletica vigente.'),
  ('parking_size_warning_yellow', 'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto (spazio al limite).'),
  ('parking_size_warning_red', 'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto (stallo stretto per il tuo mezzo).'),
  ('parking_size_warning_text', 'Attenzione: il parcheggio potrebbe non essere idoneo alle dimensioni della tua auto.')
ON CONFLICT (key) DO NOTHING;
