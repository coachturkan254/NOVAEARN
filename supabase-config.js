/* NOVAEARN Supabase client configuration.
   The publishable key is intended for browser use. Never put a service-role key here. */
(function () {
  const SUPABASE_URL = "https://llzpssjhswbclabxctqw.supabase.co";
  const SUPABASE_PUBLISHABLE_KEY = "sb_publishable_HBrrsvhrVj81KohQ3m8Fyw_L9AKc6ck";

  if (!window.supabase || !window.supabase.createClient) {
    console.error("Supabase library did not load.");
    return;
  }

  window.novaearnSupabase = window.supabase.createClient(
    SUPABASE_URL,
    SUPABASE_PUBLISHABLE_KEY
  );
})();