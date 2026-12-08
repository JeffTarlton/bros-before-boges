// Key dates the organizers change in Admin → Key dates (dates_2027.sql), in place of trip-config.js's.
// Load it right after trip-config.js, before anything that reads window.BBB. It:
//   1. puts this browser's last-seen dates into window.BBB straight away, so pages draw with them;
//   2. asks Supabase for the current ones (trip_dates, public) and, if any changed, puts those in,
//      remembers them, and fires a 'bbb:dates' event on window so open pages redraw what shows them.
// A date with nothing saved in Admin keeps trip-config.js's value. Before dates_2027.sql has run, or
// offline, trip-config.js's dates stand. window.BBBDates is the same machinery for Admin's tab.
(function () {
    'use strict';
    const B = window.BBB;
    if (!B || !B.trip) return;

    const SUPABASE_URL = 'https://gxpwgrdyizruzfczzqwn.supabase.co';
    const SUPABASE_KEY = 'sb_publishable_uo20KpEYmGXAIB9JGL1CnQ_wIxT8GX4';
    const YEAR = Number(B.trip.year) || new Date().getFullYear();
    const STORE = `bbb-trip-dates-${YEAR}`;
    const DAY = /^\d{4}-\d{2}-\d{2}$/;

    // Where each date lives in trip-config.js. Add one here (and to Admin's DATE_FIELDS) to make
    // another date editable; dates_2027.sql takes any key.
    const pay = () => (B.trip.cost && B.trip.cost.payment && typeof B.trip.cost.payment === 'object' ? B.trip.cost.payment : null);
    const FIELDS = {
        rsvp_by: {
            get: () => (B.rsvp ? B.rsvp.lockBy : null),
            set: v => { B.rsvp = B.rsvp || {}; B.rsvp.lockBy = v; }
        },
        deposit_due: {
            get: () => (pay() ? pay().due : null),
            set: v => { if (pay()) pay().due = v; }
        }
    };
    // trip-config.js's own dates, before anything here changes them
    const defaults = {};
    Object.keys(FIELDS).forEach(k => { defaults[k] = FIELDS[k].get() || null; });

    let saved = {};
    const clean = data => {
        const out = {};
        if (data && typeof data === 'object' && !Array.isArray(data)) {
            Object.keys(data).forEach(k => { if (typeof data[k] === 'string' && DAY.test(data[k])) out[k] = data[k]; });
        }
        return out;
    };
    // Saved dates win; a date with none saved goes back to trip-config.js's
    function apply(data) {
        saved = clean(data);
        Object.keys(FIELDS).forEach(k => FIELDS[k].set(saved[k] || defaults[k]));
    }
    // A fresh answer: apply and remember it, and tell the page when anything it shows changed
    function take(data) {
        const before = JSON.stringify(current());
        apply(data);
        try { localStorage.setItem(STORE, JSON.stringify(saved)); } catch (e) { /* private mode: fine */ }
        const now = current();
        if (JSON.stringify(now) !== before) {
            try { window.dispatchEvent(new CustomEvent('bbb:dates', { detail: now })); } catch (e) { /* very old browser */ }
        }
    }
    function current() {
        const out = {};
        Object.keys(FIELDS).forEach(k => { out[k] = FIELDS[k].get() || null; });
        return out;
    }

    // 1. What this browser saw last time
    try { apply(JSON.parse(localStorage.getItem(STORE) || '{}')); } catch (e) { apply({}); }

    // 2. What's saved now. Quietly keeps the dates above if it can't tell (no network, script not run)
    function refresh() {
        if (typeof fetch !== 'function') return Promise.resolve(null);
        return fetch(`${SUPABASE_URL}/rest/v1/rpc/trip_dates`, {
            method: 'POST',
            headers: { apikey: SUPABASE_KEY, 'Content-Type': 'application/json' },
            body: JSON.stringify({ p_trip_year: YEAR }),
            cache: 'no-store'
        }).then(res => (res.ok ? res.json() : null))
            .then(data => { if (data && typeof data === 'object' && !Array.isArray(data)) take(data); return data; })
            .catch(() => null);
    }
    refresh();

    window.BBBDates = {
        year: YEAR,
        keys: Object.keys(FIELDS),
        defaults,
        current,
        saved: () => Object.assign({}, saved),
        // Admin, after saving: use these now on this page too
        take,
        refresh
    };
})();
