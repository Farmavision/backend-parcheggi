-- ============================================================================
-- ParkNow! Multi-Auto Famiglia (P1 Principale + P2 Aggiuntiva Condivisa) - V1
-- Eseguire nel SQL Editor di Supabase (idempotente e retrocompatibile)
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.vehicles (
  id TEXT PRIMARY KEY,
  owner_user_id TEXT NOT NULL,
  brand TEXT,
  model TEXT,
  color TEXT,
  plate_normalized TEXT NOT NULL UNIQUE,
  plate_encrypted TEXT,
  plate_visible TEXT,
  owner_bt_mac TEXT,
  owner_bt_name TEXT,
  owner_use_charging BOOLEAN NOT NULL DEFAULT TRUE,
  billing_status TEXT NOT NULL DEFAULT 'ACTIVE',
  next_billing_at TIMESTAMPTZ,
  last_billed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_vehicles_owner_unique
  ON public.vehicles(owner_user_id);

CREATE TABLE IF NOT EXISTS public.vehicle_shares (
  id TEXT PRIMARY KEY,
  vehicle_id TEXT NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE,
  owner_user_id TEXT NOT NULL,
  guest_user_id TEXT NOT NULL,
  guest_display_name TEXT,
  status TEXT NOT NULL DEFAULT 'PENDING',
  guest_bt_mac TEXT,
  guest_bt_name TEXT,
  guest_use_charging BOOLEAN NOT NULL DEFAULT TRUE,
  next_billing_at TIMESTAMPTZ,
  last_billed_at TIMESTAMPTZ,
  approved_at TIMESTAMPTZ,
  revoked_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_vehicle_shares_guest
  ON public.vehicle_shares(guest_user_id, status);

CREATE INDEX IF NOT EXISTS idx_vehicle_shares_owner
  ON public.vehicle_shares(owner_user_id, status);

CREATE INDEX IF NOT EXISTS idx_vehicle_shares_vehicle
  ON public.vehicle_shares(vehicle_id, status);

-- Limite massimo 1 auto aggiuntiva (P2) attiva/in attesa/sospesa per ciascun utente
CREATE UNIQUE INDEX IF NOT EXISTS idx_vehicle_shares_one_p2_per_guest
  ON public.vehicle_shares(guest_user_id)
  WHERE status IN ('PENDING', 'ACTIVE', 'SUSPENDED');

ALTER TABLE public.parking_spots
  ADD COLUMN IF NOT EXISTS vehicle_id TEXT;

ALTER TABLE public.parking_spots
  ADD COLUMN IF NOT EXISTS releasing_user_id TEXT;

CREATE INDEX IF NOT EXISTS idx_parking_spots_vehicle_id
  ON public.parking_spots(vehicle_id);

-- Parametri Admin di default (non sovrascrivono eventuali modifiche future)
INSERT INTO public.system_settings (setting_key, setting_value)
VALUES
  ('monthly_credits_primary_car', 0),
  ('monthly_credits_secondary_car', 10),
  ('p_errata_auto', 10)
ON CONFLICT (setting_key) DO NOTHING;

-- Migrazione automatica e sicura delle auto gia presenti in public.users -> P1
DO $$
DECLARE
  r RECORD;
  decoded_raw TEXT;
  norm_plate TEXT;
  vis_plate TEXT;
  new_vid TEXT;
BEGIN
  FOR r IN
    SELECT external_user_id, car_brand, car_model, car_color,
           car_plate_encrypted, car_plate_visible, car_bluetooth_mac
    FROM public.users
    WHERE external_user_id IS NOT NULL
      AND external_user_id NOT LIKE '__SYSTEM_ADMIN_%'
      AND car_plate_encrypted IS NOT NULL
      AND LENGTH(TRIM(car_plate_encrypted)) > 0
  LOOP
    BEGIN
      decoded_raw := convert_from(decode(r.car_plate_encrypted, 'base64'), 'UTF8');
      norm_plate := UPPER(REGEXP_REPLACE(COALESCE(decoded_raw, ''), '[^A-Za-z0-9]', '', 'g'));
      IF LENGTH(norm_plate) >= 4 THEN
        vis_plate := RIGHT(norm_plate, 2);
        new_vid := 'VEH-' || r.external_user_id;
        INSERT INTO public.vehicles (
          id, owner_user_id, brand, model, color,
          plate_normalized, plate_encrypted, plate_visible,
          owner_bt_mac, owner_use_charging, billing_status, updated_at
        ) VALUES (
          new_vid, r.external_user_id, r.car_brand, r.car_model, r.car_color,
          norm_plate, r.car_plate_encrypted, vis_plate,
          r.car_bluetooth_mac, TRUE, 'ACTIVE', NOW()
        )
        ON CONFLICT DO NOTHING;

        UPDATE public.parking_spots
        SET vehicle_id = (SELECT id FROM public.vehicles WHERE owner_user_id = r.external_user_id LIMIT 1)
        WHERE user_id = r.external_user_id
          AND vehicle_id IS NULL;
      END IF;
    EXCEPTION WHEN OTHERS THEN
      CONTINUE;
    END;
  END LOOP;
END $$;
