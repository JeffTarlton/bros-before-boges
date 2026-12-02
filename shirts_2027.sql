-- ============================================================
-- Bros Before Boges — shirt sizes in the golf profile (2027)
-- Run this entire script once in the Supabase SQL Editor, after the matching site update is
-- live (until then the site's Shirt size row says "Shirt sizes are being set up." and stays off;
-- everything else works as before). Needs privacy_2027.sql, which has already run.
-- Safe to run again: every shirt size already saved is kept.
-- If privacy_2027.sql is ever run again, run this script again after it (that script rebuilds
-- my_player() without the shirt size). The check at the end says so.
-- ============================================================
-- What it does:
--   1. players.shirt_size: S, M, L, XL, 2XL or 3XL, or empty. One size per player, kept from
--      year to year like the handicap.
--   2. Private: only the player himself and admins see it. Nobody can read the column straight
--      from the table with the site's key (signed out or signed in), the same as emails.
--        my_player()        your own roster row now includes your shirt size (only when the row is
--                           yours by payments_2027.sql's rule, like your GHIN and email).
--        admin_players()    already returns every column, so Admin's roster and RSVP tabs see it
--                           without any change here.
--   3. set_my_shirt_size(size): a player sets or clears their own size from the golf profile. A
--      name someone picked that is still waiting for the commissioner's OK can't (the same rule
--      as GHIN and handicap). Admins change anyone's from Admin → Roster (a normal roster save:
--      players_guard already lets only admins edit roster rows).
--   Nothing else changes. The SQL editor and the table editor still see and change everything.

-- 0. Checks first. If one fails the script stops here, before changing anything ---------------
DO $$
BEGIN
  IF to_regprocedure('public.payments_my_player()') IS NULL OR to_regprocedure('public.is_trip_admin()') IS NULL THEN
    RAISE EXCEPTION 'Run rsvp_accounts.sql and payments_2027.sql first, then run this again. Nothing was changed.';
  END IF;
  -- privacy_2027.sql turned the table-wide read into column-by-column reads. Without that, a new
  -- column would be readable by everyone.
  IF to_regprocedure('public.my_player()') IS NULL OR to_regprocedure('public.admin_players()') IS NULL
     OR has_table_privilege('anon', 'public.players', 'SELECT')
     OR has_table_privilege('authenticated', 'public.players', 'SELECT') THEN
    RAISE EXCEPTION 'Run privacy_2027.sql first (it makes the players table readable column by column), then run this again. Nothing was changed.';
  END IF;
END $$;

-- 1. The column -------------------------------------------------------------------------------
ALTER TABLE public.players ADD COLUMN IF NOT EXISTS shirt_size text;
ALTER TABLE public.players DROP CONSTRAINT IF EXISTS players_shirt_size_check;
ALTER TABLE public.players ADD CONSTRAINT players_shirt_size_check
  CHECK (shirt_size IS NULL OR shirt_size IN ('S', 'M', 'L', 'XL', '2XL', '3XL'));
COMMENT ON COLUMN public.players.shirt_size IS 'Trip shirt size (S to 3XL). Private: the player (my_player) and admins (admin_players) only.';

-- 2. Private ------------------------------------------------------------------------------------
-- A new column gets no column grant, so the site's key can't read it already. Said out loud here
-- in case anyone granted it by hand. (Writing is not touched: players_guard lets only admins
-- change roster rows from the browser, and keeps a non-admin's unreadable columns as they were.)
REVOKE SELECT (shirt_size) ON public.players FROM PUBLIC, anon, authenticated;

-- Your own roster row: privacy_2027.sql's my_player(), plus your shirt size. Like email and GHIN,
-- only when the row is yours by payments_2027.sql's rule (a confirmed name, or a sign-up's own row).
CREATE OR REPLACE FUNCTION public.my_player()
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT jsonb_build_object(
           'id', p.id, 'name', p.name, 'status', p.status, 'team_id', p.team_id,
           'handicap', p.handicap, 'user_id', p.user_id, 'is_admin', COALESCE(p.is_admin, false),
           'own_ok', x.own,
           'email', CASE WHEN x.own THEN p.email END,
           'ghin', CASE WHEN x.own THEN p.ghin END,
           'shirt_size', CASE WHEN x.own THEN p.shirt_size END)
  FROM public.players p
  CROSS JOIN LATERAL (SELECT COALESCE(p.id = public.payments_my_player(), false) AS own) x
  WHERE auth.uid() IS NOT NULL AND p.user_id = auth.uid()
  ORDER BY p.id
  LIMIT 1;
$$;
COMMENT ON FUNCTION public.my_player() IS 'The signed-in login''s own roster row; email, GHIN and shirt size only when it is the login''s own (payments_my_player). Null when not linked.';

-- 3. A player sets their own size ---------------------------------------------------------------
-- p_size: one of the sizes above, or null / '' to clear it. Returns the player's id, name and size.
CREATE OR REPLACE FUNCTION public.set_my_shirt_size(p_size text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE
  v_size text := NULLIF(upper(btrim(COALESCE(p_size, ''))), '');
  v_player public.players%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Log in first.' USING ERRCODE = '28000';
  END IF;
  IF v_size IS NOT NULL AND v_size <> ALL (ARRAY['S', 'M', 'L', 'XL', '2XL', '3XL']) THEN
    RAISE EXCEPTION 'Pick a shirt size: S, M, L, XL, 2XL or 3XL.' USING ERRCODE = '22023';
  END IF;
  IF EXISTS (SELECT 1 FROM public.players WHERE user_id = auth.uid()) AND public.payments_my_player() IS NULL THEN
    RAISE EXCEPTION 'Your roster name is waiting for the commissioner''s approval. You can add your shirt size once you''re approved.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.players
  SET shirt_size = v_size
  WHERE id = public.payments_my_player()
  RETURNING * INTO v_player;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Your login is not linked to a player yet.' USING ERRCODE = 'P0002';
  END IF;

  RETURN jsonb_build_object('id', v_player.id, 'name', v_player.name, 'shirt_size', v_player.shirt_size);
END;
$$;
COMMENT ON FUNCTION public.set_my_shirt_size(text) IS 'Sets or clears the signed-in player''s own shirt size (golf profile).';

-- Only signed-in users can call these (Supabase lets everyone run new functions unless told otherwise)
REVOKE ALL ON FUNCTION public.my_player() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.set_my_shirt_size(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_player() TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_my_shirt_size(text) TO authenticated;

-- So the site sees the new function right away
NOTIFY pgrst, 'reload schema';

-- 4. Check: every row should say ok = true -------------------------------------------------------
SELECT 'shirt_size column' AS check_name,
       EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = 'public.players'::regclass AND attname = 'shirt_size' AND NOT attisdropped)
         AND EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.players'::regclass AND conname = 'players_shirt_size_check') AS ok,
       'players.shirt_size, S to 3XL' AS detail
UNION ALL
SELECT 'shirt sizes are private',
       NOT (has_column_privilege('anon', 'public.players', 'shirt_size', 'SELECT')
            OR has_column_privilege('authenticated', 'public.players', 'shirt_size', 'SELECT')),
       CASE WHEN has_column_privilege('anon', 'public.players', 'shirt_size', 'SELECT')
                 OR has_column_privilege('authenticated', 'public.players', 'shirt_size', 'SELECT')
            THEN 'READABLE from the table by the site''s key: run this script again'
            ELSE 'only the player himself (my_player) and admins (admin_players)' END
UNION ALL
SELECT 'my_player() returns the shirt size',
       COALESCE((SELECT prosrc ~ 'shirt_size' FROM pg_proc WHERE oid = to_regprocedure('public.my_player()')), false),
       CASE WHEN COALESCE((SELECT prosrc ~ 'shirt_size' FROM pg_proc WHERE oid = to_regprocedure('public.my_player()')), false)
            THEN 'the golf profile can show each player his own size'
            ELSE 'MISSING (privacy_2027.sql was run again after this?): run this script again' END
UNION ALL
SELECT 'admin_players() returns every column',
       COALESCE((SELECT prosrc ~ 'p\.\*' FROM pg_proc WHERE oid = to_regprocedure('public.admin_players()')), false),
       'Admin''s roster and RSVP tabs see every size'
UNION ALL
SELECT 'set_my_shirt_size() for signed-in users only',
       to_regprocedure('public.set_my_shirt_size(text)') IS NOT NULL
         AND has_function_privilege('authenticated', 'public.set_my_shirt_size(text)', 'EXECUTE')
         AND NOT has_function_privilege('anon', 'public.set_my_shirt_size(text)', 'EXECUTE'),
       'players save their own size from the golf profile'
UNION ALL
SELECT 'sizes saved so far',
       true,
       (SELECT count(*) FILTER (WHERE shirt_size IS NOT NULL) || ' of ' || count(*) || ' confirmed players'
        FROM public.players WHERE COALESCE(status, 'confirmed') = 'confirmed');

-- Undo (only if you need to take it back out; this deletes every saved size): first run
-- privacy_2027.sql again (it puts my_player() back the way it was), then:
-- DROP FUNCTION IF EXISTS public.set_my_shirt_size(text);
-- ALTER TABLE public.players DROP COLUMN IF EXISTS shirt_size;
