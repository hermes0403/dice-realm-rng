import { SUPABASE_URL, SUPABASE_KEY } from '../config.js';
import { createAuthTimeoutFetch } from './auth-fetch.js';

// Keep the existing CDN-provided Supabase client and options unchanged.
export const supabaseClient = window.supabase?.createClient(SUPABASE_URL, SUPABASE_KEY, {
  global: { fetch: createAuthTimeoutFetch() },
  auth: {
    persistSession: true,
    autoRefreshToken: true,
    detectSessionInUrl: true,
    storage: window.localStorage
  }
});