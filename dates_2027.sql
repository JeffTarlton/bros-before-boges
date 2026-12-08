-- ============================================================
-- Bros Before Boges — key dates (RSVPs due, deposit due), set in Admin instead of trip-config.js (2027)
-- Order: 1. push the site update first. Admin's Key dates tab then says "Key dates aren't set up
--           yet", which is how you know the new site is live.
--        2. then run this entire script once in the Supabase SQL Editor (it needs
--           rsvp_accounts.sql, which has already run). Safe to run again.
-- ============================================================
-- What it does:
--   1. A small table, trip_dates: one day per named date of a trip ('rsvp_by', 'deposit_due').
--      Nobody reads or writes it directly with the site's key, signed in or not.
--   2. trip_dates(year), for everyone: the year's dates. Every page (trip-dates.js) uses them in
--      place of the ones in trip-config.js: the homepage, Your checklist, help and Admin. The
--      homepage shows them to everyone anyway, so they're public.
--   3. admin_set_trip_date(year, key, day), admins only (Admin's Key dates tab): saves a date, or
--      removes it when the day is blank (the site then goes back to trip-config.js's date).
--   4. Starts 2027 with the dates the site shows today: RSVPs due Mar 1, deposit due Jan 31. Only
--      where nothing is saved yet, so running it again never undoes a date set in Admin.
--   Nothing else changes.

-- 0. Checks first. If one fails the script stops here, before changing anything ---------------
DO $$
BEGIN
  IF to_regprocedure('public.is_trip_admin()') IS NULL THEN
    RAISE EXCEPTION 'Run rsvp_accounts.sql first, then run this again. Nothing was changed.';
  END IF;
END $$;

-- 1. The table ---------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.trip_dates (
  trip_year integer NOT NULL CHECK (trip_year BETWEEN 2000 AND 2100),
  date_key text NOT NULL CHECK (date_key ~ '^[a-z][a-z0-9_]{0,29}$'),
  day date NOT NULL CHECK (day BETWEEN DATE '2000-01-01' AND DATE '2100-12-31'),
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid,
  PRIMARY KEY (trip_year, date_key)
);
COMMENT ON TABLE public.trip_dates IS 'A trip''s key dates (rsvp_by, deposit_due). Read through trip_dates(), written through admin_set_trip_date().';

-- Row security on with no rules, and no table rights for the site's roles: only the two functions
-- below (which run as the owner) touch it. (Supabase gives new tables to anon and authenticated.)
ALTER TABLE public.trip_dates ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.trip_dates FROM PUBLIC, anon, authenticated;

-- 2. Everyone reads them ------------------------------------------------------------------------
-- { "rsvp_by": "2027-03-01", "deposit_due": "2027-01-31" } ({} when none are set)
CREATE OR REPLACE FUNCTION public.trip_dates(p_trip_year integer)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(jsonb_object_agg(d.date_key, to_char(d.day, 'YYYY-MM-DD')), '{}'::jsonb)
  FROM public.trip_dates d
  WHERE d.trip_year = p_trip_year;
$$;
COMMENT ON FUNCTION public.trip_dates(integer) IS 'A trip''s key dates by name, YYYY-MM-DD, for every page.';

-- 3. Admins set or remove one ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_set_trip_date(p_trip_year integer, p_key text, p_day text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE
  v_key text := lower(btrim(COALESCE(p_key, '')));
  v_text text := NULLIF(btrim(COALESCE(p_day, '')), '');
  v_day date;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Log in first.' USING ERRCODE = '28000';
  END IF;
  IF NOT public.is_trip_admin() THEN
    RAISE EXCEPTION 'Admins only.' USING ERRCODE = '42501';
  END IF;
  IF p_trip_year IS NULL OR p_trip_year NOT BETWEEN 2000 AND 2100 THEN
    RAISE EXCEPTION 'Which trip year is this date for?' USING ERRCODE = '22023';
  END IF;
  IF v_key !~ '^[a-z][a-z0-9_]{0,29}$' THEN
    RAISE EXCEPTION 'Which date is this?' USING ERRCODE = '22023';
  END IF;
  IF v_text IS NULL THEN
    DELETE FROM public.trip_dates WHERE trip_year = p_trip_year AND date_key = v_key;
  ELSE
    IF v_text !~ '^\d{4}-\d{2}-\d{2}$' THEN
      RAISE EXCEPTION 'Pick the day from the date box.' USING ERRCODE = '22023';
    END IF;
    BEGIN
      v_day := v_text::date;
    EXCEPTION WHEN others THEN
      RAISE EXCEPTION 'That isn''t a real date. Pick the day from the date box.' USING ERRCODE = '22023';
    END;
    IF v_day NOT BETWEEN DATE '2000-01-01' AND DATE '2100-12-31' THEN
      RAISE EXCEPTION 'Pick a day between 2000 and 2100.' USING ERRCODE = '22023';
    END IF;
    INSERT INTO public.trip_dates (trip_year, date_key, day, updated_at, updated_by)
    VALUES (p_trip_year, v_key, v_day, now(), auth.uid())
    ON CONFLICT (trip_year, date_key) DO UPDATE
      SET day = EXCLUDED.day, updated_at = now(), updated_by = EXCLUDED.updated_by;
  END IF;
  RETURN public.trip_dates(p_trip_year);
END;
$$;
COMMENT ON FUNCTION public.admin_set_trip_date(integer, text, text) IS 'Admins only: saves one of a trip''s key dates (YYYY-MM-DD), or removes it when the day is blank.';

-- Everyone may read them; only signed-in users may try to set one (admins only, above)
REVOKE ALL ON FUNCTION public.trip_dates(integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_set_trip_date(integer, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.trip_dates(integer) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_set_trip_date(integer, text, text) TO authenticated;

-- 4. 2027 starts with today's dates (never over one saved in Admin) -------------------------------
INSERT INTO public.trip_dates (trip_year, date_key, day)
VALUES (2027, 'rsvp_by', DATE '2027-03-01'),
       (2027, 'deposit_due', DATE '2027-01-31')
ON CONFLICT (trip_year, date_key) DO NOTHING;

-- 5. Tell the API about the new functions right away ----------------------------------------------
NOTIFY pgrst, 'reload schema';

-- 6. Check (read-only; the SQL editor shows this last result). Every row should say ok = true. ----
SELECT 'table trip_dates' AS check_name,
       COALESCE((SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = to_regclass('public.trip_dates')), false) AS ok,
       'exists, row security on' AS detail
UNION ALL
SELECT 'nobody reads or writes it directly',
       NOT (has_table_privilege('anon', 'public.trip_dates', 'SELECT') OR has_table_privilege('authenticated', 'public.trip_dates', 'SELECT')
            OR has_table_privilege('anon', 'public.trip_dates', 'INSERT') OR has_table_privilege('authenticated', 'public.trip_dates', 'INSERT')
            OR has_table_privilege('anon', 'public.trip_dates', 'UPDATE') OR has_table_privilege('authenticated', 'public.trip_dates', 'UPDATE')
            OR has_table_privilege('anon', 'public.trip_dates', 'DELETE') OR has_table_privilege('authenticated', 'public.trip_dates', 'DELETE')),
       'only through trip_dates() and admin_set_trip_date()'
UNION ALL
SELECT 'function trip_dates',
       COALESCE((SELECT p.prosecdef AND has_function_privilege('anon', p.oid, 'EXECUTE') AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
                 FROM pg_proc p WHERE p.oid = to_regprocedure('public.trip_dates(integer)')), false),
       'everyone may read them'
UNION ALL
SELECT 'function admin_set_trip_date',
       COALESCE((SELECT p.prosecdef AND NOT has_function_privilege('anon', p.oid, 'EXECUTE') AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
                 FROM pg_proc p WHERE p.oid = to_regprocedure('public.admin_set_trip_date(integer,text,text)')), false),
       'signed in only, and it refuses anyone who isn''t an admin'
UNION ALL
SELECT '2027 dates',
       EXISTS (SELECT 1 FROM public.trip_dates WHERE trip_year = 2027 AND date_key = 'rsvp_by')
         AND EXISTS (SELECT 1 FROM public.trip_dates WHERE trip_year = 2027 AND date_key = 'deposit_due'),
       (SELECT 'RSVPs due ' || COALESCE((SELECT to_char(day, 'Mon FMDD, YYYY') FROM public.trip_dates WHERE trip_year = 2027 AND date_key = 'rsvp_by'), '(none)')
               || ' · deposit due ' || COALESCE((SELECT to_char(day, 'Mon FMDD, YYYY') FROM public.trip_dates WHERE trip_year = 2027 AND date_key = 'deposit_due'), '(none)'))
UNION ALL
SELECT 'who can change them (admins)',
       EXISTS (SELECT 1 FROM public.players WHERE is_admin),
       COALESCE((SELECT string_agg(name, ', ' ORDER BY name) FROM public.players WHERE is_admin), 'nobody is an admin yet');
