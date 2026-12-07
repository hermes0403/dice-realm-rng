export const AUTH_REQUEST_TIMEOUT_MS = 15000;

const AUTH_REQUEST_TIMEOUT_MESSAGE = '登入請求逾時，請檢查網路後再試。';

function isAuthRequest(input) {
  const rawUrl = typeof input === 'string' ? input : input?.url;
  if (!rawUrl) return false;
  try {
    const url = new URL(rawUrl, globalThis.location?.href || 'https://dice-realm.invalid');
    return url.pathname.includes('/auth/v1/')
      || url.pathname.endsWith('/functions/v1/dice-rng-auth');
  } catch {
    return false;
  }
}

/**
 * Abort stalled Supabase Auth and username-auth Edge Function requests.
 * Other game requests retain the Supabase client's existing fetch behavior.
 */
export function createAuthTimeoutFetch({
  fetchImpl = globalThis.fetch,
  timeoutMs = AUTH_REQUEST_TIMEOUT_MS,
  setTimeoutImpl = globalThis.setTimeout,
  clearTimeoutImpl = globalThis.clearTimeout
} = {}) {
  if (typeof fetchImpl !== 'function') throw new TypeError('A fetch implementation is required.');

  return async (input, init = {}) => {
    if (!isAuthRequest(input) || typeof globalThis.AbortController !== 'function') {
      return fetchImpl(input, init);
    }

    const controller = new AbortController();
    const callerSignal = init?.signal || input?.signal || null;
    let timedOut = false;
    let timeoutId = null;
    const abortFromCaller = () => controller.abort(callerSignal?.reason);

    if (callerSignal?.aborted) {
      abortFromCaller();
    } else {
      callerSignal?.addEventListener?.('abort', abortFromCaller, { once: true });
    }

    timeoutId = setTimeoutImpl(() => {
      timedOut = true;
      controller.abort();
    }, Math.max(1, Number(timeoutMs) || AUTH_REQUEST_TIMEOUT_MS));

    try {
      return await fetchImpl(input, { ...init, signal: controller.signal });
    } catch (error) {
      if (timedOut) {
        const timeoutError = new Error(AUTH_REQUEST_TIMEOUT_MESSAGE);
        timeoutError.code = 'AUTH_REQUEST_TIMEOUT';
        timeoutError.cause = error;
        throw timeoutError;
      }
      throw error;
    } finally {
      if (timeoutId !== null) clearTimeoutImpl(timeoutId);
      callerSignal?.removeEventListener?.('abort', abortFromCaller);
    }
  };
}
