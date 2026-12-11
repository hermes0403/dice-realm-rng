/** Signed-in player presence heartbeat. Profile statistics are written by the save RPC only. */
export function createPresenceService(dependencies) {
  const { supabaseClient, getCurrentUser, applyPendingGrants, scheduleSync } = dependencies;
  let heartbeatBusy = false;
  let lastHeartbeatAt = 0;
  const HEARTBEAT_INTERVAL = 60000;
  const RETRY_BASE_MS = 60000;
  const RETRY_MAX_MS = 300000;
  let nextRetryAt = 0;
  let retryDelayMs = RETRY_BASE_MS;

  async function heartbeat() {
    const now = Date.now();
    if (heartbeatBusy || !getCurrentUser() || !supabaseClient) return;
    if (now < nextRetryAt || now - lastHeartbeatAt < HEARTBEAT_INTERVAL) return;
    heartbeatBusy = true;
    const user = getCurrentUser();
    try {
      const { error } = await supabaseClient.rpc('touch_player_presence');
      if (error) throw error;
      if (getCurrentUser()?.id !== user.id) return;
      lastHeartbeatAt = Date.now();
      nextRetryAt = 0;
      retryDelayMs = RETRY_BASE_MS;
      const grantChanged = await applyPendingGrants();
      if (grantChanged) scheduleSync();
    } catch (error) {
      nextRetryAt = Date.now() + retryDelayMs;
      retryDelayMs = Math.min(retryDelayMs * 2, RETRY_MAX_MS);
      console.debug('Presence update skipped; retry delayed', error);
    } finally {
      heartbeatBusy = false;
    }
  }

  return { heartbeat };
}
